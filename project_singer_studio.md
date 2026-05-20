# SingerStudio — Project Overview & Exercise Schema

## App Concept

A vocal training app inspired by Erol Singer's Studio, extended with:
- **AI-generated daily exercises** personalized to the user's weak spots, progress, and vocal range
- **Full-freedom exercise creator** (piano roll style — not just pattern + direction)
- **Real-time pitch visualization** as the core interaction
- **AI post-session feedback** with pattern detection and coaching insights
- **Community content** — browse, share, and fork user-created exercises
- **Subscription monetization**
- **iOS first**, Android later

---

## What Singer's Studio Does Well (Keep)
- Real-time pitch visualization — the killer feature
- Progressive lesson structure (beginner → advanced)
- Ear training exercises
- Serious/professional tone — no gamification gimmicks
- On-screen prompts during exercises that anticipate common mistakes
- Lip trill and tongue trill exercises with dedicated pitch-detection modes
- Breathing-focused lessons that develop natural vibrato over time

## What We're Improving
- Exercise creator: currently only lets you pick a pattern + direction (up/down/both). We want full freedom.
- No AI — no personalization, no adaptive learning, no feedback beyond visual
- "Over" when lessons end — no infinite content
- No riffs, runs, or song-inspired melodies
- No community features
- iOS only (Singer's Studio has no Android — we'll eventually add it)
- Dated UI

---

## Key Features

### 1. Real-Time Pitch Visualization
Core of the app. User sings, sees their pitch curve plotted against the target notes live. Latency target: <50ms.

### 2. AI Exercise Generator
- Reads user performance history (pitch accuracy per note, weak spots, vocal range)
- Generates daily personalized exercises as structured JSON matching the Exercise schema
- Exercise types: scales, arpeggios, riffs/runs, intervals, vowel drills, mixed
- Song-inspired melodies (sounds like real music, no actual song clips — avoids licensing issues)

### 3. Freedom Exercise Creator
- Piano roll UI — place notes on a grid, set durations, add syllables/vowels
- Full transposition control
- Tempo and time signature control
- Preview playback before saving
- Much more expressive than Singer's Studio's pattern model

### 4. AI Post-Session Feedback
- Accuracy breakdown per note and per phrase
- Pattern detection: "You consistently flatten the 5th", "Pitch drifts sharp on held vowels"
- Weekly trend analysis
- AI-generated next recommendation (Claude API)

### 5. Exercise Instructions & Live Prompts
Each exercise has written instructions explaining what to focus on. During the exercise, a banner at the top of the screen cycles through short coaching prompts — things like "support from the diaphragm", "keep the jaw relaxed", "don't push the chest voice". These prompts are authored per exercise and timed to appear at relevant moments. Inspired by Singer's Studio's approach of anticipating the mistakes users will make.

### 6. Audio Mix Screen
A dedicated menu (accessible during any session) with three sliders:
- **Piano volume** — the reference accompaniment track
- **Metronome volume** — click track
- **Monitor volume** — the user's own microphone fed back through headphones so they can hear themselves sing

### 7. Wired Headphone Detection
On session start, the app checks if wired headphones are connected. If yes — great. If no — a non-blocking notice appears: "Wired headphones recommended for best pitch accuracy and to avoid feedback." This matters because wireless headphones add latency that makes the real-time pitch visualization feel out of sync.

### 8. Exercise Difficulty Levels (4 Tiers)
Every exercise can be practiced at four levels. The user unlocks higher levels as they improve:
- **Level 1 — Standard**: Full pitch visualization, full piano accompaniment
- **Level 2 — Blind**: Piano accompaniment stays, but the real-time pitch graph is hidden. User only sees the target notes. Forces them to sing without relying on visual feedback.
- **Level 3 — Ear Training**: Like Level 2, but the piano volume fades to near-silent when the user is supposed to be singing. They have to hold the pitch from memory. Piano comes back between phrases.
- **Level 4 — A Cappella**: No piano at all, no pitch graph. Pure intonation training.

### 9. Exercise Mode Type (Vocal / Lip Trill / Tongue Trill)
Each exercise is tagged with one of three execution modes:
- **Vocal** — sung normally on a vowel or syllable
- **Lip Trill** — sung on a lip trill (brrr). Relaxes the voice, great for warming up and range extension.
- **Tongue Trill** — sung on a rolled R. Similar benefits to lip trill.

This affects:
- How pitch detection processes the signal (trills produce a noisier waveform — detection needs to be more tolerant of amplitude gaps and pitch wobble)
- What the UI shows (trill modes may show a smoother/averaged pitch curve rather than raw)
- Instructions shown to the user

Singer's Studio has two dedicated pitch-detection modes that auto-activate during trill exercises — we replicate and improve on this.

### 10. Community Content
- Share and browse user-created exercises
- Rating/voting system
- Categories: beginner, R&B, Broadway, classical, etc.
- Fork and modify others' exercises

---

## Exercise Schema (Final — v1)

```typescript
type Pitch = string  // "C4", "Eb4", "F#5"

type TimeSignature = {
  numerator: number    // 4 in "4/4", 3 in "3/4", 6 in "6/8"
  denominator: number  // 4 = quarter note, 8 = eighth note
}

type Note = {
  pitch: Pitch
  duration: number     // in beats (1.0 = quarter note)
  dynamic?: number     // 0.0–1.0, reserved for v2 (app ignores in v1)
}

type RestEntry = {
  kind: "rest"
  duration: number     // in beats — like notation, explicit silence
}

type SyllableGroup = {
  kind: "syllable"
  text: string         // "AH" | "EE" | "mah" | "nay" | "OO" etc
  notes: Note[]        // 1 note = straight tone, multiple = riff/run/melisma
}

type PhraseEntry = SyllableGroup | RestEntry

type ExerciseType =
  | "scale"
  | "arpeggio"
  | "riff"
  | "interval"
  | "vowel"
  | "mixed"

// How the exercise is physically executed — affects pitch detection mode and UI
type ExecutionMode =
  | "vocal"         // sung normally on a vowel/syllable
  | "lip_trill"     // sung on a lip trill (brrr) — noisier signal, detection is more tolerant
  | "tongue_trill"  // sung on a rolled R — similar to lip trill

// A timed coaching cue shown in the top banner during the exercise
type Prompt = {
  text: string        // e.g. "Support from the diaphragm", "Keep the jaw relaxed"
  atBeat?: number     // optional: show at this beat position (if omitted, cycles automatically)
}

type Exercise = {
  id: string
  title: string
  description: string
  type: ExerciseType
  executionMode: ExecutionMode             // vocal | lip_trill | tongue_trill
  difficulty: 1 | 2 | 3 | 4 | 5
  tempo: number                            // BPM
  timeSignature: TimeSignature
  rootNote: Pitch                          // starting/reference note
  transposeRange: { min: number; max: number }  // semitones from rootNote — app steps through this range so user practices across their vocal range
  tags: string[]                           // ["chest voice", "R&B", "belting", "head voice"]
  entries: PhraseEntry[]                   // flat list — syllables and rests
  prompts: Prompt[]                        // coaching cues shown in top banner during exercise
  aiGenerated: boolean
  inspiration?: string                     // e.g. "Whitney-style octave run" — display label only, not a song clip
}
```

### Schema Design Notes
- **Syllable is the container, not the note.** A riff = many notes under one syllable. A scale = one note per syllable.
- **Rests are first-class entries**, not a flag — same as music notation.
- **breathAfter removed** — a breath between phrases is just a rest entry.
- **transposeRange** is essential: app plays the exercise, then shifts up a semitone, repeats — user keeps going until they can't. This is standard vocal training practice.
- **dynamic field** reserved now (costs nothing), built in v2. Same audio pipeline that gives pitch gives amplitude.
- **Phrases removed (flattened)** — exercises are short patterns, not compositions. One flat `entries` array is cleaner.

---

## Schema Examples

### Major Scale (with rest between up and down)
```json
{
  "type": "scale",
  "tempo": 80,
  "timeSignature": { "numerator": 4, "denominator": 4 },
  "rootNote": "C4",
  "transposeRange": { "min": -4, "max": 6 },
  "entries": [
    { "kind": "syllable", "text": "AH", "notes": [{ "pitch": "C4", "duration": 1 }] },
    { "kind": "syllable", "text": "AH", "notes": [{ "pitch": "D4", "duration": 1 }] },
    { "kind": "syllable", "text": "AH", "notes": [{ "pitch": "E4", "duration": 1 }] },
    { "kind": "syllable", "text": "AH", "notes": [{ "pitch": "G4", "duration": 1 }] },
    { "kind": "rest", "duration": 1 },
    { "kind": "syllable", "text": "AH", "notes": [{ "pitch": "G4", "duration": 1 }] },
    { "kind": "syllable", "text": "AH", "notes": [{ "pitch": "E4", "duration": 1 }] },
    { "kind": "syllable", "text": "AH", "notes": [{ "pitch": "D4", "duration": 1 }] },
    { "kind": "syllable", "text": "AH", "notes": [{ "pitch": "C4", "duration": 2 }] }
  ]
}
```

### R&B Riff (full example)
```json
{
  "id": "ex_001",
  "title": "R&B Octave Run",
  "description": "Fast descending run landing on the root",
  "type": "riff",
  "difficulty": 3,
  "tempo": 92,
  "timeSignature": { "numerator": 4, "denominator": 4 },
  "rootNote": "G4",
  "transposeRange": { "min": -3, "max": 5 },
  "tags": ["chest voice", "R&B", "run"],
  "entries": [
    {
      "kind": "syllable",
      "text": "AH",
      "notes": [
        { "pitch": "G5", "duration": 0.25 },
        { "pitch": "F5", "duration": 0.25 },
        { "pitch": "Eb5", "duration": 0.25 },
        { "pitch": "D5", "duration": 0.25 },
        { "pitch": "C5", "duration": 0.25 },
        { "pitch": "Bb4", "duration": 0.25 },
        { "pitch": "A4", "duration": 0.25 }
      ]
    },
    { "kind": "rest", "duration": 0.25 },
    {
      "kind": "syllable",
      "text": "AH",
      "notes": [{ "pitch": "G4", "duration": 1.0 }]
    }
  ],
  "aiGenerated": false,
  "inspiration": "Whitney-style descending run"
}
```

### Vowel Drill
```json
{
  "type": "vowel",
  "tempo": 72,
  "timeSignature": { "numerator": 4, "denominator": 4 },
  "rootNote": "C4",
  "transposeRange": { "min": -3, "max": 4 },
  "entries": [
    { "kind": "syllable", "text": "mah", "notes": [{ "pitch": "C4", "duration": 1 }] },
    { "kind": "syllable", "text": "may", "notes": [{ "pitch": "D4", "duration": 1 }] },
    { "kind": "syllable", "text": "mee", "notes": [{ "pitch": "E4", "duration": 1 }] },
    { "kind": "syllable", "text": "moh", "notes": [{ "pitch": "F4", "duration": 1 }] },
    { "kind": "syllable", "text": "moo", "notes": [{ "pitch": "G4", "duration": 1 }] }
  ]
}
```

---

## User Entity (to design later)
- User sets their vocal range (like Singer's Studio does)
- Most exercises are calibrated to the user's range — could be their full range or a relative portion of it
- Vocal range feeds into AI exercise generation and transposeRange defaults

---

## Build Order (Next Steps)
1. ✅ Lock exercise schema
2. ✅ Xcode project setup (macOS 26, xcodegen, CREPE.mlpackage — see project_xcode_setup.md)
3. ✅ Pitch detection + live visualization (CREPE CoreML engine, Hz → note name, scrolling pitch curve, ContentView)
4. Exercise playback (render schema as audio reference + visual target) ← **next**
5. Piano roll exercise creator UI
6. AI exercise generation (Claude API + schema)
7. Backend (Supabase — auth, exercise storage, user stats)
8. Community layer (browse/share exercises)
9. v2: Dynamics visualization (amplitude channel), tone quality metrics (HNR, vibrato, jitter/shimmer)
