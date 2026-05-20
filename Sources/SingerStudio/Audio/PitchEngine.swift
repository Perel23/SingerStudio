import AVFoundation
import CoreML
import Accelerate
import SwiftUI

// ── PitchSample ──────────────────────────────────────────────────────────────

struct PitchSample {
    let hz: Float
    let amplitude: Float

    var midiNote: Double? {
        guard hz > 20 else { return nil }
        return 69.0 + 12.0 * log2(Double(hz) / 440.0)
    }
}

// ── PitchEngine (CREPE-backed) ────────────────────────────────────────────────

class PitchEngine: ObservableObject {
    @Published var pitch: Float = 0
    @Published var amplitude: Float = 0
    @Published var history: [PitchSample] = []

    // CREPE needs 1024 samples at 16 kHz.
    private let frameSize     = 1024
    private let hopSize       = 256
    private let historyLength = 400

    private var model: CREPE?
    private var avEngine     = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var sampleBuffer = [Float]()

    // Inference queue — keeps CREPE off the audio tap thread.
    private let inferenceQueue = DispatchQueue(
        label: "com.singerstudio.crepe", qos: .userInitiated)
    // If true, a frame is already being processed; drop the next one instead
    // of queueing up a backlog (which is what produces the "lag").
    private var inferenceInFlight = false
    private let inferenceLock = NSLock()

    // 360 frequency bins matching CREPE's output: C1 (32.7 Hz) → B6 (1975 Hz)
    // Formula from CREPE source: f = 10 * 2^((1997.38 + 20*i) / 1200)
    private let frequencyBins: [Float] = (0..<360).map {
        Float(10.0 * pow(2.0, (1997.3794084376191 + 20.0 * Double($0)) / 1200.0))
    }

    // ── Voicing / smoothing state (accessed only from inferenceQueue) ────────

    // Last *emitted* Hz (0 = unvoiced). Used for octave-continuity correction.
    private var lastEmittedHz: Float = 0
    // How many consecutive unvoiced frames since last voiced emission.
    private var unvoicedRun: Int = 0
    // Short median buffer of the most recent raw Hz candidates (non-zero only).
    private var medianBuf: [Float] = []
    private let medianWindow = 5

    // ── Lifecycle ─────────────────────────────────────────────────────────────

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement,
                                options: [.defaultToSpeaker, .allowBluetooth])
        try session.setPreferredIOBufferDuration(0.005)
        try session.setActive(true)

        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly   // audio tap runs on background thread; GPU not allowed there
        model = try CREPE(configuration: config)
        print("[PitchEngine] CREPE loaded ✓")

        let inputNode = avEngine.inputNode
        let hwFormat  = inputNode.outputFormat(forBus: 0)
        print("[PitchEngine] Hardware: \(hwFormat.sampleRate) Hz, \(hwFormat.channelCount) ch")

        let crepeFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                        sampleRate: 16000, channels: 1, interleaved: false)!
        converter = AVAudioConverter(from: hwFormat, to: crepeFormat)

        inputNode.installTap(onBus: 0, bufferSize: 4096, format: hwFormat) {
            [weak self] buffer, _ in
            self?.processTap(buffer: buffer)
        }

        try avEngine.start()
        print("[PitchEngine] Engine started ✓")
    }

    func stop() {
        avEngine.inputNode.removeTap(onBus: 0)
        avEngine.stop()
    }

    // Minimum RMS to run CREPE. Avoids false reads from ambient noise.
    private let silenceThreshold: Float = 0.010

    // Minimum peak confidence to treat a frame as voiced.
    // This CoreML-converted CREPE emits much lower peak confidences than
    // the reference Python CREPE; observed voiced frames land in the
    // ~0.02–0.15 range.
    private let voicingConfidence: Float = 0.005

    // Throttled diagnostic logging (one line per ~0.5 s, from the inference
    // queue — never from the audio tap thread).
    private var debugFrameCount = 0
    private let debugEveryN = 30

    // ── Audio tap ─────────────────────────────────────────────────────────────

    private func processTap(buffer: AVAudioPCMBuffer) {
        guard let converter = converter,
              let inData = buffer.floatChannelData?[0] else { return }
        let inFrameCount = Int(buffer.frameLength)
        guard inFrameCount > 0 else { return }

        // RMS on the raw hardware buffer (for silence gate)
        var rms: Float = 0
        vDSP_rmsqv(inData, 1, &rms, vDSP_Length(inFrameCount))

        // Resample 48 kHz → 16 kHz with proper anti-aliasing via AVAudioConverter
        let ratio = converter.outputFormat.sampleRate / buffer.format.sampleRate
        let outCapacity = AVAudioFrameCount(ceil(Double(inFrameCount) * ratio))
        guard let converted = AVAudioPCMBuffer(pcmFormat: converter.outputFormat,
                                               frameCapacity: outCapacity),
              let outData = converted.floatChannelData?[0] else { return }
        var inputConsumed = false
        converter.convert(to: converted, error: nil) { _, outStatus in
            if inputConsumed { outStatus.pointee = .noDataNow; return nil }
            inputConsumed = true
            outStatus.pointee = .haveData
            return buffer
        }
        let outFrameCount = Int(converted.frameLength)
        for i in 0..<outFrameCount { sampleBuffer.append(outData[i]) }

        // Below silence threshold: drain buffer and emit a silent sample so the
        // visualiser curve breaks cleanly.
        guard rms >= silenceThreshold else {
            if sampleBuffer.count >= frameSize { sampleBuffer.removeFirst(hopSize) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.pitch     = 0
                self.amplitude = rms
                self.history.append(PitchSample(hz: 0, amplitude: rms))
                if self.history.count > self.historyLength { self.history.removeFirst() }
            }
            // Reset smoother state when the singer goes quiet for a bit.
            inferenceQueue.async { [weak self] in
                guard let self else { return }
                self.unvoicedRun += 1
                if self.unvoicedRun > 4 {
                    self.lastEmittedHz = 0
                    self.medianBuf.removeAll(keepingCapacity: true)
                }
            }
            return
        }

        // Consume full 1024-sample frames. We hand them off to the inference
        // queue and drop any frames that arrive while inference is still
        // running — this keeps us real-time instead of building a backlog.
        while sampleBuffer.count >= frameSize {
            let frame = Array(sampleBuffer.prefix(frameSize))
            sampleBuffer.removeFirst(hopSize)

            inferenceLock.lock()
            let busy = inferenceInFlight
            if !busy { inferenceInFlight = true }
            inferenceLock.unlock()

            if busy { continue }

            let capturedAmp = rms
            inferenceQueue.async { [weak self] in
                self?.runInference(frame: frame, amplitude: capturedAmp)
                self?.inferenceLock.lock()
                self?.inferenceInFlight = false
                self?.inferenceLock.unlock()
            }
        }
    }

    // ── CREPE inference (runs on inferenceQueue) ─────────────────────────────

    private func runInference(frame: [Float], amplitude: Float) {
        guard let model else { return }

        // Normalise: subtract mean, divide by std — matches CREPE's training pipeline.
        // (The original model was NOT trained with peak-normalisation; using maxAbs
        //  puts every frame outside the training distribution → constant frozen output.)
        var normalised = [Float](repeating: 0, count: frameSize)
        var mean: Float = 0
        vDSP_meanv(frame, 1, &mean, vDSP_Length(frameSize))
        var negMean = -mean
        vDSP_vsadd(frame, 1, &negMean, &normalised, 1, vDSP_Length(frameSize))  // centre
        var rms: Float = 0
        vDSP_rmsqv(normalised, 1, &rms, vDSP_Length(frameSize))                 // rms == std when zero-mean
        if rms > 1e-6 {
            var invRms = 1.0 / rms
            vDSP_vsmul(normalised, 1, &invRms, &normalised, 1, vDSP_Length(frameSize))
        }

        guard let input = try? MLMultiArray(shape: [1, 1024], dataType: .float32) else { return }
        for i in 0..<frameSize { input[i] = NSNumber(value: normalised[i]) }

        guard let prediction = try? model.prediction(audioFrame: input) else { return }
        let conf = prediction.confidence

        var confidences = [Float](repeating: 0, count: 360)
        for i in 0..<360 { confidences[i] = conf[i].floatValue }

        // Global peak (purely for voicing decision).
        var maxConf: Float = 0
        var maxBinIdx: vDSP_Length = 0
        vDSP_maxvi(confidences, 1, &maxConf, &maxBinIdx, 360)

        debugFrameCount += 1
        let shouldLog = (debugFrameCount % debugEveryN == 0)
        if shouldLog {
            print(String(format: "[CREPE] amp=%.4f maxConf=%.4f bin=%d binHz=%.1f (gate=%.3f)",
                         amplitude, maxConf, Int(maxBinIdx),
                         frequencyBins[Int(maxBinIdx)], voicingConfidence))
        }

        // Unvoiced frame — emit silence and advance the unvoiced counter.
        if maxConf < voicingConfidence {
            emit(hz: 0, amplitude: amplitude, voiced: false)
            return
        }

        // ── Octave-continuity correction ─────────────────────────────────────
        //
        // CREPE frequently picks a neighbour an octave away from the true
        // fundamental (we saw bin 221 ≈ 2× and bin 112 ≈ ½×). If we have a
        // recent voiced pitch, evaluate the peak in a ±30-bin window around
        // (a) the raw argmax, (b) one octave down (-60 bins, since 20-cents
        // per bin × 60 = 1200 cents), and (c) one octave up (+60 bins). Pick
        // whichever candidate has the highest confidence that is *also*
        // within a reasonable distance of the last emitted pitch.
        //
        // 60 bins = exactly one octave in CREPE's 20-cent grid.
        let rawBin = Int(maxBinIdx)
        var candidateBins: [Int] = [rawBin]
        if lastEmittedHz > 0 {
            candidateBins.append(rawBin - 60) // octave down
            candidateBins.append(rawBin + 60) // octave up
        }

        var bestHz: Float = 0
        var bestScore: Float = -.infinity
        for centre in candidateBins {
            guard centre >= 0 && centre < 360 else { continue }
            let lo = max(0, centre - 30)
            let hi = min(359, centre + 30)
            var weightedSum: Float = 0
            var confSum: Float = 0
            for i in lo...hi {
                weightedSum += frequencyBins[i] * confidences[i]
                confSum     += confidences[i]
            }
            guard confSum > 0 else { continue }
            let candHz = weightedSum / confSum

            // Score = peak confidence in this window, with a bonus for being
            // near the previously emitted pitch (penalises octave jumps).
            let windowPeak = confidences[centre]
            var score = windowPeak
            if lastEmittedHz > 0 {
                let cents = 1200.0 * log2(candHz / lastEmittedHz)
                // Absolute distance in semitones.
                let semitoneDist = abs(cents) / 100.0
                // Strongly prefer staying within ~5 semitones of the last
                // pitch; heavily penalise ≥6 semitones (i.e. across the
                // tritone / toward an octave jump).
                if semitoneDist < 5  { score += 0.02 }
                if semitoneDist > 8  { score -= 0.04 }
                if semitoneDist > 11 { score -= 0.08 } // essentially kills octave flips
            }

            if score > bestScore {
                bestScore = score
                bestHz = candHz
            }
        }

        guard bestHz > 0 else {
            emit(hz: 0, amplitude: amplitude, voiced: false)
            return
        }

        // ── Median-of-N smoothing ────────────────────────────────────────────
        medianBuf.append(bestHz)
        if medianBuf.count > medianWindow { medianBuf.removeFirst() }
        let smoothed = median(medianBuf)

        emit(hz: smoothed, amplitude: amplitude, voiced: true)
    }

    /// Publish a pitch sample on the main thread. `voiced == false` emits 0 Hz.
    private func emit(hz: Float, amplitude: Float, voiced: Bool) {
        if voiced {
            lastEmittedHz = hz
            unvoicedRun = 0
        } else {
            unvoicedRun += 1
            if unvoicedRun > 4 {
                lastEmittedHz = 0
                medianBuf.removeAll(keepingCapacity: true)
            }
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pitch     = hz
            self.amplitude = amplitude
            let sample = PitchSample(hz: hz, amplitude: amplitude)
            self.history.append(sample)
            if self.history.count > self.historyLength { self.history.removeFirst() }
        }
    }

    private func median(_ xs: [Float]) -> Float {
        guard !xs.isEmpty else { return 0 }
        let sorted = xs.sorted()
        return sorted[sorted.count / 2]
    }
}

// ── Errors ────────────────────────────────────────────────────────────────────

enum PitchEngineError: Error {
    case audioFormatUnavailable
    case converterUnavailable
}
