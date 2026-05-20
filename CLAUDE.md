# SingerStudio — Claude Instructions

## Rules

### Before every `git push`
**Updating `next_step.md` is mandatory.** It must reflect:
- What was done in the current session
- Any pending actions that must happen before the next session starts
- What the next feature to build is

This file is the handoff document between sessions. If it's stale, the next session starts blind.

---

## Project Summary

iOS vocal training app. Real-time pitch detection via CREPE (CoreML), exercise playback, AI-generated exercises, piano roll editor, community sharing.

See `project_singer_studio.md` for full feature list and exercise schema.  
See `project_tech_stack.md` for stack decisions and reasoning.  
See `next_step.md` for where we left off.

## Key Files

| File | Purpose |
|------|---------|
| `Sources/SingerStudio/Audio/PitchEngine.swift` | CREPE inference, AVAudioEngine tap, smoothing |
| `Sources/SingerStudio/Audio/PitchConverter.swift` | Hz → note name + cents |
| `Sources/SingerStudio/ContentView.swift` | Main UI |
| `convert_crepe.py` | Converts `model.h5` → `CREPE.mlpackage` (run once, or after architecture changes) |
| `project.yml` | xcodegen config — edit this, not the `.xcodeproj` directly |

## Important Notes

- `CREPE.mlpackage` is gitignored — regenerate it by running `python3 convert_crepe.py`
- `model.h5` is gitignored (85MB) — keep it locally, don't commit
- AudioKit + SoundpipeAudioKit are in `project.yml` SPM deps but not yet used — reserved for exercise audio playback
- `DEVELOPMENT_TEAM` in `project.yml` is blank — set it locally for device signing, don't commit it
