import SwiftUI

struct PitchVisualizer: View {
    let history: [PitchSample]

    // Visible MIDI range (C2 = 36 to C6 = 84)
    private let midiMin: Double = 36
    private let midiMax: Double = 84

    private let noteNames = ["C","C#","D","D#","E","F","F#","G","G#","A","A#","B"]
    private let naturalNotes: Set<Int> = [0, 2, 4, 5, 7, 9, 11] // C D E F G A B

    var body: some View {
        Canvas { context, size in
            drawBackground(context: context, size: size)
            drawNoteLines(context: context, size: size)
            drawCurve(context: context, size: size)
            drawNoteLabels(context: context, size: size)
        }
        .background(Color(white: 0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Y mapping

    private func yForMidi(_ midi: Double, height: CGFloat) -> CGFloat {
        let clamped = min(max(midi, midiMin), midiMax)
        let fraction = (midiMax - clamped) / (midiMax - midiMin)
        return fraction * height
    }

    // MARK: - Drawing

    private func drawBackground(context: GraphicsContext, size: CGSize) {
        // Subtle alternating bands for natural vs sharp/flat rows
        for midi in Int(midiMin)..<Int(midiMax) {
            let noteIndex = ((midi % 12) + 12) % 12
            let isNatural = naturalNotes.contains(noteIndex)
            let y1 = yForMidi(Double(midi) + 1, height: size.height)
            let y2 = yForMidi(Double(midi), height: size.height)
            let rect = CGRect(x: 0, y: y1, width: size.width, height: y2 - y1)
            context.fill(
                Path(rect),
                with: .color(Color(white: isNatural ? 0.10 : 0.07))
            )
        }
    }

    private func drawNoteLines(context: GraphicsContext, size: CGSize) {
        for midi in Int(midiMin)...Int(midiMax) {
            let noteIndex = ((midi % 12) + 12) % 12
            let isC = noteIndex == 0
            let y = yForMidi(Double(midi), height: size.height)

            var line = Path()
            line.move(to: CGPoint(x: 0, y: y))
            line.addLine(to: CGPoint(x: size.width, y: y))

            context.stroke(
                line,
                with: .color(Color(white: isC ? 0.4 : 0.2)),
                lineWidth: isC ? 1.0 : 0.5
            )
        }
    }

    /// Fixed pixels per sample — controls scroll speed. Smaller = more history visible, larger = faster scroll.
    private let sampleWidth: CGFloat = 3.0
    /// Gaps of this many silent frames or fewer get interpolated rather than broken.
    private let maxGapToInterpolate = 10
    /// Max jump between consecutive samples (after octave correction) before treating as noise.
    private let maxJumpSemitones: Double = 5.0

    private func drawCurve(context: GraphicsContext, size: CGSize) {
        let visibleCount = Int(size.width / sampleWidth) + 1
        let displaySamples = Array(history.suffix(visibleCount))
        guard displaySamples.count > 1 else { return }

        // 1. Extract raw midi values (nil = silence / invalid)
        var midiValues: [Double?] = displaySamples.map { $0.midiNote }

        // 2. Correct octave errors — at register transitions the detector often jumps exactly
        //    ±12 semitones. For each sample, pick the octave transposition that minimizes
        //    the jump from the previous valid reading.
        applyOctaveCorrection(&midiValues)

        // 3. Fill short silent gaps by linear interpolation
        interpolateGaps(&midiValues)

        var path = Path()
        var prevMidi: Double? = nil

        for (i, midi) in midiValues.enumerated() {
            guard let midi = midi,
                  midi >= midiMin - 1,
                  midi <= midiMax + 1 else {
                prevMidi = nil
                continue
            }

            let x = size.width - CGFloat(displaySamples.count - 1 - i) * sampleWidth
            let y = yForMidi(midi, height: size.height)

            if let prev = prevMidi, abs(midi - prev) <= maxJumpSemitones {
                path.addLine(to: CGPoint(x: x, y: y))
            } else {
                path.move(to: CGPoint(x: x, y: y))
            }
            prevMidi = midi
        }

        context.stroke(path, with: .color(.cyan.opacity(0.3)), lineWidth: 10)
        context.stroke(path, with: .color(.cyan), lineWidth: 3)

        if let midi = midiValues.last ?? nil {
            let y = yForMidi(midi, height: size.height)
            let dot = Path(ellipseIn: CGRect(x: size.width - 7, y: y - 7, width: 14, height: 14))
            context.fill(dot, with: .color(.white))
        }
    }

    /// For each sample, choose the octave transposition (0, +12, or -12) closest to the
    /// previous valid reading. This corrects octave-error artifacts at register transitions
    /// without distorting genuine octave-interval exercises (which move gradually).
    private func applyOctaveCorrection(_ values: inout [Double?]) {
        var prevMidi: Double? = nil
        for i in 0..<values.count {
            guard let midi = values[i] else { prevMidi = nil; continue }
            if let prev = prevMidi {
                let candidates: [Double] = [midi - 12, midi, midi + 12]
                values[i] = candidates.min(by: { abs($0 - prev) < abs($1 - prev) })
            }
            prevMidi = values[i]
        }
    }

    /// Linearly interpolates across silent gaps of `maxGapToInterpolate` frames or fewer.
    private func interpolateGaps(_ values: inout [Double?]) {
        var i = 0
        while i < values.count {
            guard values[i] == nil else { i += 1; continue }
            var gapEnd = i
            while gapEnd < values.count && values[gapEnd] == nil { gapEnd += 1 }
            let gapLength = gapEnd - i
            if gapLength <= maxGapToInterpolate,
               i > 0, gapEnd < values.count,
               let startVal = values[i - 1],
               let endVal = values[gapEnd] {
                for j in 0..<gapLength {
                    let t = Double(j + 1) / Double(gapLength + 1)
                    values[i + j] = startVal + (endVal - startVal) * t
                }
            }
            i = gapEnd
        }
    }

    private func drawNoteLabels(context: GraphicsContext, size: CGSize) {
        let labelWidth: CGFloat = 32

        for midi in Int(midiMin)..<Int(midiMax) {
            let noteIndex = ((midi % 12) + 12) % 12
            guard naturalNotes.contains(noteIndex) else { continue }

            let noteName = noteNames[noteIndex]
            let octave = (midi / 12) - 1
            let label = noteIndex == 0 ? "\(noteName)\(octave)" : noteName

            let y = yForMidi(Double(midi) + 0.5, height: size.height)

            context.draw(
                Text(label)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.35)),
                at: CGPoint(x: labelWidth / 2, y: y)
            )
        }
    }
}
