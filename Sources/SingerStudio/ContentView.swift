import SwiftUI
import AVFoundation

struct ContentView: View {
    @StateObject var pitchEngine = PitchEngine()
    @State private var errorMessage: String? = nil

    var pitchInfo: PitchInfo? {
        guard pitchEngine.amplitude > 0.01 else { return nil }
        return PitchConverter.convert(pitchEngine.pitch)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {

                // — Note name + cents readout —
                HStack(alignment: .lastTextBaseline, spacing: 12) {
                    if let err = errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    } else if let info = pitchInfo {
                        Text(info.fullNoteName)
                            .font(.system(size: 52, weight: .bold, design: .rounded))
                            .foregroundColor(.white)

                        Text(info.cents >= 0 ? "+\(info.cents)¢" : "\(info.cents)¢")
                            .font(.system(size: 26, weight: .light, design: .monospaced))
                            .foregroundColor(centsColor(info.cents))
                    } else {
                        Text("Sing something")
                            .font(.title2)
                            .foregroundColor(.white.opacity(0.35))
                    }
                }
                .frame(height: 80)
                .animation(.easeInOut(duration: 0.08), value: pitchInfo?.fullNoteName)

                // — Pitch visualizer —
                ZStack(alignment: .topLeading) {
                    PitchVisualizer(history: pitchEngine.history)

                    // DEBUG: remove once curve confirmed working
                    let nonZero = pitchEngine.history.filter { $0.hz > 20 }.count
                    Text("samples:\(pitchEngine.history.count)  pitched:\(nonZero)  cur:\(String(format:"%.0f",pitchEngine.pitch))Hz")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.yellow)
                        .padding(4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
        .onAppear { requestMicAndStart() }
        .onDisappear { pitchEngine.stop() }
    }

    private func requestMicAndStart() {
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
            DispatchQueue.main.async {
                if granted {
                    do {
                        try pitchEngine.start()
                    } catch {
                        errorMessage = "Engine error: \(error)"
                        print("PitchEngine start failed: \(error)")
                    }
                } else {
                    errorMessage = "Microphone access denied. Enable it in Settings."
                }
            }
        }
    }

    private func centsColor(_ cents: Int) -> Color {
        let abs = Swift.abs(cents)
        if abs <= 10 { return .green }
        if abs <= 25 { return .yellow }
        return .red
    }
}
