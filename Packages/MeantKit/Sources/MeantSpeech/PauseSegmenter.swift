import Foundation

/// Decides where to cut a long dictation.
///
/// The recognizers work in windows of about 25 seconds and lose words at a hard window edge, so we cut
/// ourselves and only at pauses. The longer the segment has grown, the shorter a pause is enough.
public struct PauseSegmenter: Sendable {
    public struct Cut: Equatable, Sendable {
        /// The range of VAD frames in the segment.
        public var frames: Range<Int>
        public var speechFrames: Int
    }

    public struct Tuning: Sendable {
        /// (segment length in seconds, sufficient pause in seconds)
        public var ladder: [(length: Double, pause: Double)] = [(10, 0.7), (16, 0.4), (22, 0.2)]
        public var hardLimit: Double = 27
        public var speechThreshold: Float = 0.5
        public var silenceThreshold: Float = 0.35
        public init() {}
    }

    private let tuning: Tuning
    private var probabilities: [Float] = []
    private var segmentStart = 0
    private var silenceRun = 0
    private var isSpeaking = false
    private var speechFrames = 0

    public init(tuning: Tuning = Tuning()) { self.tuning = tuning }

    public var frameCount: Int { probabilities.count }
    public var pendingStart: Int { segmentStart }
    public var pendingSpeechFrames: Int { speechFrames }
    /// Silent frames since the last word.
    public var trailingSilence: Int { silenceRun }
    /// Speech frames since the start of the dictation.
    public private(set) var totalSpeechFrames = 0

    /// Adds speech probabilities and returns the finished segments.
    public mutating func append(_ newProbabilities: [Float]) -> [Cut] {
        var cuts: [Cut] = []
        for probability in newProbabilities {
            probabilities.append(probability)
            if probability >= tuning.speechThreshold {
                isSpeaking = true
            } else if probability < tuning.silenceThreshold {
                isSpeaking = false
            }
            if isSpeaking {
                speechFrames += 1
                totalSpeechFrames += 1
                silenceRun = 0
            } else {
                silenceRun += 1
            }
            if let cut = cutIfNeeded() { cuts.append(cut) }
        }
        return cuts
    }

    /// What is left after the end of the recording.
    public mutating func finish() -> Cut? {
        guard speechFrames > 0 else { return nil }
        let cut = Cut(frames: segmentStart..<probabilities.count, speechFrames: speechFrames)
        startSegment(at: probabilities.count)
        return cut
    }

    private mutating func cutIfNeeded() -> Cut? {
        // Silence before the first word is not collected: the start of the segment moves on.
        if speechFrames == 0 {
            let lead = Int(0.3 / VoiceActivityFrame.seconds)
            segmentStart = max(segmentStart, probabilities.count - lead)
            return nil
        }
        let length = Double(probabilities.count - segmentStart) * VoiceActivityFrame.seconds
        let silence = Double(silenceRun) * VoiceActivityFrame.seconds
        let pauseIsEnough = tuning.ladder.contains { length >= $0.length && silence >= $0.pause }
        if pauseIsEnough {
            // Cut in the middle of the pause: the edges of words stay whole.
            return cut(at: probabilities.count - silenceRun / 2)
        }
        if length >= tuning.hardLimit {
            return cut(at: quietestFrame(inLast: 7))
        }
        return nil
    }

    private mutating func cut(at end: Int) -> Cut {
        let tail = probabilities[end...].count { $0 >= tuning.speechThreshold }
        let result = Cut(frames: segmentStart..<end, speechFrames: max(1, speechFrames - tail))
        startSegment(at: end)
        speechFrames = tail
        return result
    }

    private mutating func startSegment(at frame: Int) {
        segmentStart = frame
        speechFrames = 0
        silenceRun = min(silenceRun, probabilities.count - frame)
    }

    /// The quietest place in the last seconds, smoothed over three frames.
    private func quietestFrame(inLast seconds: Double) -> Int {
        let window = Int(seconds / VoiceActivityFrame.seconds)
        let lower = max(segmentStart + 1, probabilities.count - window)
        let upper = probabilities.count - 1
        guard lower < upper else { return probabilities.count }
        var best = upper
        var bestScore = Float.greatestFiniteMagnitude
        for frame in lower..<upper {
            let score = probabilities[frame - 1] + probabilities[frame] + probabilities[frame + 1]
            if score <= bestScore {
                bestScore = score
                best = frame
            }
        }
        return best
    }
}
