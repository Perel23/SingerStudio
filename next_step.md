# Next Step

## Last Session (2026-05-20) — CREPE Pitch Detection Debugging

### What We Did

**Goal:** Get CREPE pitch detection working on a real device.

**Fixes applied to `PitchEngine.swift`:**
1. Added audio session configuration in `start()` — was missing entirely, so iOS defaulted to `.soloAmbient` (output-only), giving near-zero mic amplitude. Added `.playAndRecord` + `.measurement` mode + `setPreferredIOBufferDuration(0.005)` + `setActive(true)`.
2. Lowered `voicingConfidence` from `0.02` → `0.005` — CoreML-converted CREPE emits lower peak confidences than the Python reference.
3. Replaced naive decimation (`every 3rd sample`) with `AVAudioConverter` for proper anti-aliased resampling from 48 kHz → 16 kHz.

**Root bug found in `convert_crepe.py`:**
Keras flattens `(N, H, W, C)` with channels-fastest order. Our CoreML NCW model had shape `(1, C=512, W=4)` and was reshaped directly to `(1, 2048)`, which flattens spatial-fastest — the opposite order. This scrambles the inputs to the Dense layer, causing completely wrong pitch output.

**Fix applied:** Added `mb.transpose(x=x, perm=[0, 2, 1])` before `mb.reshape` in `convert_crepe.py`.

---

## Pending Action — MUST DO FIRST

**The fix to `convert_crepe.py` is committed, but the model hasn't been regenerated yet.**

Run this to rebuild `CREPE.mlpackage`:
```bash
cd /path/to/SingerStudio
python3 convert_crepe.py
```

Then rebuild and test in Xcode (`Cmd+R`). Singing A4 should now show ~440 Hz (bin ~228) instead of ~262 Hz.

---

## Verify After Regenerating

- Sing C3 → expect ~130 Hz (bin ~123)
- Sing A4 → expect ~440 Hz (bin ~228)
- Sing C5 → expect ~523 Hz (bin ~240)
- Check that silence correctly shows 0 Hz (no ghost notes)
- Check that transitions between notes are smooth (median smoother working)

---

## Next Feature — Exercise Playback Engine

Build order position: step 4 of 9 (steps 1–3 done).

The exercise playback engine needs to:
1. Parse an `Exercise` JSON (schema defined in `project_singer_studio.md`)
2. Convert `entries` (SyllableGroups + Rests) to a timeline of target notes with onset/offset timestamps (based on `tempo` + `duration` in beats)
3. Play an audio reference — piano or synth tone per note via AudioKit Sampler + MIDI (AudioKit is already in `project.yml` as an SPM dependency)
4. Show target note lines in the pitch visualizer (overlay on the existing `PitchVisualizer` canvas)
5. Score accuracy: compare `pitchEngine.history` against the target timeline

**Start with:** a hard-coded exercise JSON and just getting the timeline + audio playback right before wiring up scoring.
