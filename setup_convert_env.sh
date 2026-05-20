#!/usr/bin/env zsh
# Creates a tiny Python venv with ONLY h5py + numpy + coremltools.
# No crepe. No TensorFlow. No AVX crash.
#
# Usage (run once from the SingerStudio project root):
#   zsh setup_convert_env.sh

set -e
SCRIPT_DIR=${0:A:h}
VENV_DIR="$SCRIPT_DIR/.venv_convert"

echo "==> Creating clean venv at $VENV_DIR ..."
python3 -m venv "$VENV_DIR"

echo "==> Installing h5py, numpy, coremltools (no tensorflow) ..."
"$VENV_DIR/bin/pip" install --quiet --upgrade pip
"$VENV_DIR/bin/pip" install --quiet h5py numpy coremltools

echo ""
echo "==> Running conversion ..."
"$VENV_DIR/bin/python3" "$SCRIPT_DIR/convert_crepe.py"
