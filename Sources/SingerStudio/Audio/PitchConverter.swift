import Foundation

struct PitchInfo {
    let noteName: String   // e.g. "A"
    let octave: Int        // e.g. 4
    let cents: Int         // -50...+50 (deviation from the nearest note)

    var display: String {
        let sign = cents >= 0 ? "+" : ""
        return "\(noteName)\(octave) \(sign)\(cents)¢"
    }

    var fullNoteName: String { "\(noteName)\(octave)" }
}

struct PitchConverter {
    private static let noteNames = ["C","C#","D","D#","E","F","F#","G","G#","A","A#","B"]

    /// Converts a frequency in Hz to a PitchInfo (note name + octave + cents offset).
    /// Returns nil if the frequency is below a meaningful threshold (noise / silence).
    static func convert(_ hz: Float) -> PitchInfo? {
        guard hz > 20 else { return nil }

        // MIDI note number (continuous, not rounded)
        let midi = 69.0 + 12.0 * log2(Double(hz) / 440.0)

        // Nearest semitone
        let roundedMidi = midi.rounded()
        let midiInt = Int(roundedMidi)

        // Cents deviation from the nearest note (-50 to +50)
        let cents = Int(((midi - roundedMidi) * 100).rounded())

        // Note name and octave
        let noteIndex = ((midiInt % 12) + 12) % 12   // safe modulo for negative values
        let octave = (midiInt / 12) - 1
        let noteName = noteNames[noteIndex]

        return PitchInfo(noteName: noteName, octave: octave, cents: cents)
    }
}
