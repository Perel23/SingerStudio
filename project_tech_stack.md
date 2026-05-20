# SingerStudio — Tech Stack

## Chosen Stack

| Layer | Choice | Notes |
|---|---|---|
| UI | SwiftUI | Modern, declarative, iOS-native |
| Real-time visualization | SwiftUI Canvas → Metal if needed | Canvas runs on render thread, handles pitch curve at 60/120fps |
| Piano roll editor | UIKit (UIScrollView + CALayer), wrapped in SwiftUI | SwiftUI alone can't handle the gesture complexity and performance |
| Audio engine | Raw AVAudioEngine | AudioKit + SoundpipeAudioKit remain as SPM deps (fallback/future), but PitchEngine uses AVAudioEngine directly — avoids AudioKit threading constraints on the audio tap |
| Pitch detection | CREPE tiny via CoreML | See decision below. Converted from model.h5 via coremltools MIL builder (no TF/PyTorch). Running in production. |
| Amplitude | AVAudioEngine tap (RMS via vDSP) | Same tap as pitch detection, computed before decimation |
| Exercise audio playback | AudioKit Sampler + MIDI (planned) | Plays exercises dynamically in any key, no pre-rendering needed |
| Backend | Supabase (Postgres) | Auth, exercise storage, user stats, community content |
| AI | Claude API | Post-session feedback, daily exercise generation |
| Platform | iOS first | Android later |

---

## Key Decisions & Reasoning

### Audio Engine: Raw AVAudioEngine (not AudioKit)
AudioKit was the original plan but PitchEngine ended up using raw AVAudioEngine directly. The audio tap background thread has restrictions that made AudioKit's abstraction layer a friction point. AVAudioEngine gives full control with no wrapper overhead. AudioKit + SoundpipeAudioKit remain in the project as SPM dependencies — they'll be used for Exercise audio playback (Sampler + MIDI) in the next phase.

### Pitch Detection: CREPE tiny via CoreML
- CREPE is a neural network pitch detector — significantly more accurate than classical algorithms (YIN, MPM), especially on breathy voices, falsetto, and low notes
- Modern iPhones (A12+) have a Neural Engine built in — CREPE tiny runs in real-time on it without frame drops
- Classical alternative (AudioKit PitchTap / MPM) is faster but less accurate on edge cases
- **Decision**: Use CREPE tiny. If it causes issues on older devices, fall back to AudioKit PitchTap.

### Pitch Visualization: SwiftUI Canvas
- SwiftUI Charts: too slow for real-time streaming data
- SwiftUI Canvas: runs on render thread, more than capable for a pitch curve
- SpriteKit: great performance, more setup
- Metal: maximum performance, but overkill — only needed if rendering thousands of elements simultaneously
- **Decision**: Canvas first. Metal only if frame drops appear.

### Piano Roll: UIKit wrapped in SwiftUI
SwiftUI's gesture and layout system isn't suited to piano roll interactions (drag to resize notes, scroll + zoom simultaneously, etc.). UIKit's UIScrollView + CALayer drawing is the right tool. Wrap it in UIViewRepresentable for SwiftUI integration.

### Exercise Audio: AudioKit Sampler + MIDI
- AVMIDIPlayer: simple but limited sound quality control
- Pre-rendered audio: best quality but can't transpose dynamically
- AudioKit Sampler: load a piano or vocal sample, play exercises in any key dynamically
- **Decision**: AudioKit Sampler. No pre-rendering, full transposition support.

---

## Alternatives Considered

### React Native (rejected)
- Cross-platform appeal (iOS + Android in one codebase)
- Audio latency is harder to control — requires native modules anyway for audio
- Piano roll UI via RN Skia is possible but adds complexity
- **Rejected**: Performance is top priority. iOS-native wins for v1. Android comes later with its own native build.

### Web / PWA (rejected)
- WebAudio API + Tone.js can do real-time audio
- Latency is harder to control
- No App Store distribution
- **Rejected**: Not appropriate for a premium subscription app.

---

## v2 Audio Analysis (Tone Quality)
CREPE detects pitch more accurately — it does NOT detect tone quality. To reward good tone in v2:

- **Harmonics-to-Noise Ratio (HNR)** — measures how clean vs. breathy the voice is
- **Spectral centroid** — brightness/placement of the tone
- **Vibrato detection** — rate and depth of pitch oscillation
- **Jitter/Shimmer** — micro-variations in pitch and amplitude (classical voice quality metrics)

All of these run on the same audio signal, separate from pitch detection. The `dynamic` field on `Note` in the exercise schema is already reserved for v2 loudness scoring.

---

## Audio Session Configuration
```swift
import AVFoundation

func configureAudioSession() throws {
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playAndRecord,
                            mode: .measurement,
                            options: [.defaultToSpeaker, .allowBluetooth])
    try session.setPreferredIOBufferDuration(0.005) // 5ms buffer = low latency
    try session.setActive(true)
}
```

Mode `.measurement` is key — it disables audio processing (noise cancellation, AGC) that would interfere with accurate pitch detection.
