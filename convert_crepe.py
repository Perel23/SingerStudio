#!/usr/bin/env python3
"""
Converts the bundled CREPE model (model.h5) to CoreML.
Uses ONLY h5py + numpy + coremltools MIL builder.
No PyTorch. No TensorFlow. No AVX crash.

Run once:
    python3 convert_crepe.py

Output: Sources/SingerStudio/CREPE.mlpackage
"""

import sys

# ── Block TensorFlow BEFORE anything else imports it ─────────────────────────
# coremltools probes for TF on import; that loads the .so, which triggers the
# AVX-instruction crash on machines that don't support AVX.
# Inserting None into sys.modules makes every subsequent "import tensorflow"
# raise ImportError immediately, so the .so is never touched.
for _mod in list(sys.modules.keys()):
    if 'tensorflow' in _mod or 'tf2onnx' in _mod:
        sys.modules[_mod] = None          # evict any already-loaded TF pieces

for _stub in [
    'tensorflow', 'tensorflow.compat', 'tensorflow.compat.v1',
    'tensorflow.compat.v2', 'tensorflow.python',
    'tf2onnx', 'keras',
]:
    sys.modules.setdefault(_stub, None)   # pre-stub so they're never loaded
# ─────────────────────────────────────────────────────────────────────────────

import os
import numpy as np
import h5py
import coremltools as ct
from coremltools.converters.mil import Builder as mb


# ── Architecture constants ────────────────────────────────────────────────────
#  conv1 : kernel=512  stride=4  filters=1024
#  conv2-6: kernel=64  stride=1  filters=[128,128,128,256,512]
#  MaxPool(2) after every conv block
#  After all 6 pools: spatial = 1024 →(÷4)→ 256 →(÷2)^6→ 4
#  Flatten: 512 ch × 4 = 2048  →  Dense 2048→360  →  sigmoid

FILTERS = [1024, 128, 128, 128, 256, 512]
KERNELS = [ 512,  64,  64,  64,  64,  64]
STRIDES = [   4,   1,   1,   1,   1,   1]

BN_EPS  = 1e-3   # Keras BatchNormalization default epsilon


# ── Weight loader ─────────────────────────────────────────────────────────────

def find_dataset(h5file, *keywords):
    """Return first h5 dataset whose full path contains ALL keywords (case-insensitive)."""
    result = []
    def visit(name, obj):
        if isinstance(obj, h5py.Dataset):
            if all(k.lower() in name.lower() for k in keywords):
                result.append(name)
    h5file.visititems(visit)
    return np.array(h5file[result[0]], dtype=np.float32) if result else None


def load_all_weights(h5_path):
    """
    Returns:
        conv_weights : list of 6 (w_ncw, b)  — w_ncw shape (out_ch, in_ch, kW)
        bn_params    : list of 6 (gamma, beta, mean, var)
        fc_w         : (360, 2048) float32
        fc_b         : (360,)      float32
    """
    conv_weights = []
    bn_params    = []

    with h5py.File(h5_path, 'r') as f:
        for i in range(6):
            n = i + 1

            # Keras Conv1D (stored as Conv2D): shape (kW, 1, in_ch, out_ch)
            w_keras = find_dataset(f, f'conv{n}', 'kernel')
            b       = find_dataset(f, f'conv{n}', 'bias')
            if w_keras is None or b is None:
                print(f"  ERROR: conv{n} weights not found"); sys.exit(1)

            # Reformat → CoreML/MIL Conv1D weight: (out_ch, in_ch, kW)
            w_ncw = w_keras[:, 0, :, :].transpose(2, 1, 0)
            conv_weights.append((w_ncw, b))

            gamma = find_dataset(f, f'conv{n}-BN', 'gamma')
            beta  = find_dataset(f, f'conv{n}-BN', 'beta')
            mean  = find_dataset(f, f'conv{n}-BN', 'moving_mean')
            var   = find_dataset(f, f'conv{n}-BN', 'moving_variance')
            if any(x is None for x in (gamma, beta, mean, var)):
                print(f"  ERROR: conv{n}-BN params not found"); sys.exit(1)
            bn_params.append((gamma, beta, mean, var))

            print(f"  conv{n}  w{list(w_ncw.shape)}  b{list(b.shape)}  "
                  f"γ{list(gamma.shape)}  μ_mean={mean.mean():.2f}  σ²_mean={var.mean():.2f}")

        fc_w_keras = find_dataset(f, 'classifier', 'kernel')  # (2048, 360)
        fc_b       = find_dataset(f, 'classifier', 'bias')    # (360,)
        if fc_w_keras is None or fc_b is None:
            print("  ERROR: classifier weights not found"); sys.exit(1)

        fc_w = fc_w_keras.T   # → (360, 2048)
        print(f"  fc    w{list(fc_w.shape)}  b{list(fc_b.shape)}")

    return conv_weights, bn_params, fc_w, fc_b


# ── MIL program builder ───────────────────────────────────────────────────────

def build_mil_program(conv_weights, bn_params, fc_w, fc_b):
    """
    Constructs the CREPE forward pass in CoreML's MIL IR:
        expand_dims
        [conv → relu → batch_norm → max_pool] × 6
        reshape → linear → sigmoid
    """

    # Capture weights in closures — MIL decorator runs immediately
    _cw = conv_weights
    _bn = bn_params
    _fw = fc_w
    _fb = fc_b

    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 1024))])
    def prog(audioFrame):
        # (1, 1024) → (1, 1, 1024)  [NCW layout]
        x = mb.expand_dims(x=audioFrame, axes=[1])

        for i in range(6):
            w, b               = _cw[i]
            gamma, beta, mean, var = _bn[i]

            # Keras order: Conv(activation='relu') → BN
            # i.e. Conv → ReLU → BN (NOT Conv → BN → ReLU)
            x = mb.conv(x=x, weight=w, bias=b,
                        strides=[STRIDES[i]], pad_type="same")
            x = mb.relu(x=x)
            x = mb.batch_norm(x=x,
                              mean=mean, variance=var,
                              gamma=gamma, beta=beta,
                              epsilon=BN_EPS)
            x = mb.max_pool(x=x, kernel_sizes=[2], strides=[2],
                            pad_type="valid")

        # Keras NHWC flatten order: channels vary fastest, then spatial (H).
        # CoreML NCW (1, C=512, W=4) direct reshape gives spatial-fastest — wrong.
        # Transpose to (1, W=4, C=512) first so reshape gives channels-fastest, matching Keras.
        x = mb.transpose(x=x, perm=[0, 2, 1])
        # Flatten: (1, 4, 512) → (1, 2048)
        x = mb.reshape(x=x, shape=[1, 2048])

        # Dense 2048 → 360
        x = mb.linear(x=x, weight=_fw, bias=_fb)

        # Final sigmoid, naming the output tensor "confidence"
        x = mb.sigmoid(x=x, name="confidence")
        return x

    return prog


# ── Main ──────────────────────────────────────────────────────────────────────

def main():
    script_dir = os.path.dirname(os.path.abspath(__file__))
    h5_path    = os.path.join(script_dir, 'model.h5')

    if not os.path.exists(h5_path):
        print(f"ERROR: model.h5 not found at {h5_path}")
        print("Copy it with:")
        print("  cp $(python3 -c \"import crepe, os; print(os.path.dirname(crepe.__file__))\")/model.h5 .")
        sys.exit(1)

    print("Loading weights from model.h5 ...")
    conv_weights, bn_params, fc_w, fc_b = load_all_weights(h5_path)

    print("\nBuilding MIL program ...")
    prog = build_mil_program(conv_weights, bn_params, fc_w, fc_b)
    print("  MIL program built ✓")

    print("\nConverting to CoreML ...")
    mlmodel = ct.convert(
        prog,
        minimum_deployment_target=ct.target.iOS16,
    )

    # Metadata
    mlmodel.short_description = "CREPE neural pitch detector"
    mlmodel.input_description["audioFrame"]  = \
        "1024 audio samples at 16 kHz, zero-mean / unit-std normalised"
    mlmodel.output_description["confidence"] = \
        "360 pitch-class confidences, C1 (32.7 Hz) to B6 (1975 Hz)"

    out_dir  = os.path.join(script_dir, "Sources", "SingerStudio")
    out_path = os.path.join(out_dir, "CREPE.mlpackage")
    os.makedirs(out_dir, exist_ok=True)
    mlmodel.save(out_path)

    print(f"\n✅  Saved: {out_path}")
    print("Next: Cmd+R in Xcode to rebuild with the new model.")


if __name__ == "__main__":
    main()
