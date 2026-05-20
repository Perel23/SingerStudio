import SwiftUI
import AVFoundation
import AudioKit

@main
struct SingerStudioApp: App {
    init() {
        configureAudioSession()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord,
                                    mode: .measurement,
                                    options: [.defaultToSpeaker, .allowBluetooth])
            try session.setPreferredIOBufferDuration(0.005) // 5ms buffer = low latency
            try session.setActive(true)
        } catch {
            print("Audio session setup failed: \(error)")
        }
    }
}
