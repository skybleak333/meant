import CTranscribe
import Foundation

/// A source of speech probability: one `Float` per window of 512 samples (32 ms).
public protocol VoiceActivityDetecting {
    mutating func probabilities(for samples: [Float]) -> [Float]
    mutating func reset()
}

public enum VoiceActivityFrame {
    public static let size = 512
    public static let seconds = Double(size) / Double(SpeechFormat.sampleRate)
}

/// Silero VAD through transcribe.cpp. Runs on the CPU and takes a fraction of a millisecond per window.
public final class SileroVAD: VoiceActivityDetecting {
    private let model: OpaquePointer
    private let session: OpaquePointer

    public init?() {
        guard let url = SpeechResources.url("ggml-silero-v5.1.2.bin") else { return nil }
        transcribe_log_set({ _, _, _ in }, nil)
        _ = transcribe_init_backends_default()
        var params = transcribe_model_load_params()
        transcribe_model_load_params_init(&params)
        params.backend = TRANSCRIBE_BACKEND_CPU
        var model: OpaquePointer?, session: OpaquePointer?
        guard transcribe_model_load_file(url.path, &params, &model) == TRANSCRIBE_OK, let model else { return nil }
        guard transcribe_vad_session_init(model, nil, &session) == TRANSCRIBE_OK, let session else {
            transcribe_model_free(model)
            return nil
        }
        self.model = model
        self.session = session
    }

    deinit {
        transcribe_vad_session_free(session)
        transcribe_model_free(model)
    }

    public func probabilities(for samples: [Float]) -> [Float] {
        guard transcribe_vad_stream_feed(session, samples, Int32(samples.count)) == TRANSCRIBE_OK else { return [] }
        var result = transcribe_vad_result()
        transcribe_vad_result_init(&result)
        guard transcribe_vad_get_result(session, &result) == TRANSCRIBE_OK, result.n_probs > 0,
              let probabilities = transcribe_vad_probs(session) else { return [] }
        return Array(UnsafeBufferPointer(start: probabilities, count: Int(result.n_probs)))
    }

    public func reset() { transcribe_vad_stream_reset(session) }
}

/// A spare detector by loudness, in case Silero does not load.
public struct EnergyVAD: VoiceActivityDetecting {
    private var noiseFloor: Float = 0.002
    public init() {}

    public mutating func probabilities(for samples: [Float]) -> [Float] {
        var result: [Float] = []
        var start = 0
        while start + VoiceActivityFrame.size <= samples.count {
            let frame = samples[start..<start + VoiceActivityFrame.size]
            let rms = (frame.reduce(Float(0)) { $0 + $1 * $1 } / Float(VoiceActivityFrame.size)).squareRoot()
            noiseFloor = rms < noiseFloor ? rms * 0.5 + noiseFloor * 0.5 : noiseFloor * 1.0005
            let ratio = rms / max(noiseFloor, 0.0005)
            result.append(min(1, max(0, (ratio - 2) / 4)))
            start += VoiceActivityFrame.size
        }
        return result
    }

    public mutating func reset() { noiseFloor = 0.002 }
}

/// Automatic gain for the speech detector: keeps speech at about −20 dB, amplifies up to 30 times.
public struct AutomaticGain: Sendable {
    /// Sound below this level (−55 dB) counts as real silence.
    public static let silenceLevel: Float = 0.0018
    private var peak: Float = 0.02
    public init() {}

    public mutating func apply(_ samples: [Float]) -> [Float] {
        let level = Self.rms(samples[...])
        // The peak rises fast and falls slowly, so that the gain does not "breathe" between words.
        peak = level > peak ? level : max(peak * 0.995, 0.003)
        let gain = min(30, max(1, 0.1 / peak))
        return gain == 1 ? samples : samples.map { max(-1, min(1, $0 * gain)) }
    }

    public static func rms(_ samples: ArraySlice<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
    }
}
