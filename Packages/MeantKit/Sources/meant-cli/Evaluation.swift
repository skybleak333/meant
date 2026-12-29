import Foundation
import MeantCore
import MeantSpeech
import NaturalLanguage

struct EvalCase: Codable {
    var id: String
    var lang: String
    var voice: String?
    var mode: String
    var kind: String
    var outputLanguage: String?
    var input: String
    /// Regular expressions for the facts that must stay and for what must not appear.
    var must: [String]
    var mustNot: [String]
    var expectLanguage: String
    var notes: String
    /// For an addition: the message it is added to, and what is said after reading it.
    var message: String?
    var addition: String?
}

struct EvalOutcome: Codable {
    var id: String
    var mode: String
    var lang: String
    var transcript: String?
    var alternative: String?
    var wordErrorRate: Double?
    var output = ""
    var question: String?
    var keptFacts = 0
    var totalFacts: Int
    var missedFacts: [String] = []
    var violations: [String] = []
    var detectedLanguage: String?
    var languageOK = false
    var seconds = 0.0
    var firstTokenSeconds = 0.0
    var error: String?

    var passed: Bool { error == nil && missedFacts.isEmpty && violations.isEmpty && languageOK }
}

/// Runs a set of dictations with known facts and counts what was kept.
enum Evaluation {
    static func run(_ options: Options) async throws {
        guard let path = options.positional.first else { return CLI.usage() }
        let rewriter = Rewriter(model: try Environment.client())
        await rewriter.prepare()
        var outcomes: [EvalOutcome] = []
        try await each(path, options) { item, transcript, request in
            var outcome = EvalOutcome(id: item.id, mode: item.mode, lang: item.lang, transcript: transcript?.text, alternative: transcript?.alternative,
                                      wordErrorRate: transcript.map { wordErrorRate(reference: item.input, hypothesis: $0.text) }, totalFacts: item.must.count)
            do { score(try await rewriter.rewrite(request), item, into: &outcome) } catch { outcome.error = error.localizedDescription }
            outcomes.append(outcome)
            print(line(outcome))
            fflush(stdout)
            // Written after every case: a long run survives a break.
            if let out = options.values["out"] { try save(outcomes, to: out) }
        }
        print(summarize(outcomes))
    }

    /// Prints what the AI gets for every case: one line of JSON each.
    static func prompts(_ options: Options) async throws {
        struct Line: Encodable { var id, system, user: String; var transcript: String? }
        guard let path = options.positional.first else { return CLI.usage() }
        try await each(path, options) { item, transcript, request in
            let messages = Prompt.messages(for: request)
            print(String(decoding: try JSONEncoder().encode(Line(id: item.id, system: messages[0].content, user: messages[1].content, transcript: transcript?.text)), as: UTF8.self))
        }
    }

    /// Goes through the cases, by voice with `--audio`.
    private static func each(_ path: String, _ options: Options, _ body: (EvalCase, Transcript?, RewriteRequest) async throws -> Void) async throws {
        let file = URL(fileURLWithPath: path)
        var cases = try JSONDecoder().decode([EvalCase].self, from: Data(contentsOf: file))
        if let only = options.values["only"]?.split(separator: ",").map(String.init) { cases = cases.filter { only.contains($0.id) } }
        let vocabulary = options.values["vocab"]?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } ?? []
        let audio = options.values["audio-dir"].map { URL(fileURLWithPath: $0) } ?? file.deletingLastPathComponent().appending(path: "audio")
        let engine = options.flags.contains("audio") ? Environment.speechEngine() : nil
        try await engine?.load()
        for item in cases {
            var transcript: Transcript?
            if let engine, item.kind == "speech", let voice = item.voice {
                try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
                let samples = try AudioFile.load(try synthesize(item, voice: voice, into: audio))
                transcript = try await Commands.feed(samples, engine: engine, language: nil, realtime: false, vocabulary: vocabulary)
            }
            try await body(item, transcript, RewriteRequest(
                source: transcript?.text ?? item.input, alternative: transcript?.alternative, kind: item.kind == "text" ? .text : .speech,
                mode: TargetMode(rawValue: item.mode) ?? .universal, language: transcript?.language ?? item.lang, outputLanguage: item.outputLanguage, vocabulary: vocabulary,
                addition: item.addition.map { .init(message: item.message ?? "", text: $0) }))
        }
        await engine?.unload()
    }

    static func save(_ outcomes: [EvalOutcome], to path: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
        try encoder.encode(outcomes).write(to: URL(fileURLWithPath: path))
    }

    static func score(_ result: RewriteResult, _ item: EvalCase, into outcome: inout EvalOutcome) {
        outcome.output = result.text
        outcome.question = result.question.map { ([$0.text] + $0.options).joined(separator: " | ") }
        outcome.missedFacts = item.must.filter { !matches($0, result.text) }
        outcome.keptFacts = item.must.count - outcome.missedFacts.count
        outcome.violations = item.mustNot.filter { matches($0, result.text) }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(result.text)
        outcome.detectedLanguage = recognizer.dominantLanguage.map { String($0.rawValue.prefix(2)) }
        outcome.languageOK = outcome.detectedLanguage == item.expectLanguage
        outcome.seconds = result.totalSeconds
        outcome.firstTokenSeconds = result.firstTokenSeconds
    }

    static func matches(_ pattern: String, _ text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines]) else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static func synthesize(_ item: EvalCase, voice: String, into directory: URL) throws -> URL {
        let url = directory.appending(path: "\(item.id).aiff")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let process = Process()
        // Process splits accents off its arguments, and `say` answers "Mónica" in the default English voice without a word of
        // warning. The standard input keeps the bytes as they are.
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", #"IFS= read -r voice && exec /usr/bin/say -v "$voice" -r 185 -o "$0" -f -"#, url.path]
        let input = Pipe()
        process.standardInput = input
        try process.run()
        input.fileHandleForWriting.write(Data((voice + "\n" + item.input).utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SpeechError.captureFailed("say") }
        return url
    }

    static func wordErrorRate(reference: String, hypothesis: String) -> Double {
        func words(_ text: String) -> [String] {
            let lexed = text.lowercased().replacing("ё", with: "е")
            // Chinese and Japanese are counted by characters.
            if lexed.unicodeScalars.contains(where: { (0x3040...0x9FFF).contains($0.value) }) {
                return lexed.filter { $0.isLetter || $0.isNumber }.map(String.init)
            }
            return lexed.split { !($0.isLetter || $0.isNumber) }.map(String.init)
        }
        let r = words(reference), h = words(hypothesis)
        guard !r.isEmpty else { return 0 }
        var previous = Array(0...h.count)
        for i in 1...r.count {
            var current = [i] + Array(repeating: 0, count: h.count)
            for j in stride(from: 1, through: h.count, by: 1) {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (r[i - 1] == h[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return Double(previous[h.count]) / Double(r.count)
    }

    static func line(_ o: EvalOutcome) -> String {
        var parts = ["\(o.passed ? "PASS" : "FAIL") \(o.id) [\(o.mode)] facts \(o.keptFacts)/\(o.totalFacts)"]
        if !o.missedFacts.isEmpty { parts.append("missed \(o.missedFacts)") }
        if !o.violations.isEmpty { parts.append("violations \(o.violations)") }
        if !o.languageOK { parts.append("lang \(o.detectedLanguage ?? "?")") }
        if let question = o.question { parts.append("asks \(question)") }
        if let error = o.error { parts.append("ERROR \(error)") }
        return (parts + ["\(format(o.seconds)) s"]).joined(separator: "  ")
    }

    static func summarize(_ outcomes: [EvalOutcome]) -> String {
        func sum(_ value: (EvalOutcome) -> Int) -> Int { outcomes.reduce(0) { $0 + value($1) } }
        let times = outcomes.filter { $0.error == nil }.map(\.seconds).sorted()
        return """
        Clean \(outcomes.filter(\.passed).count) of \(outcomes.count). Facts \(sum(\.keptFacts)) of \(sum(\.totalFacts)). \
        Forbidden \(sum(\.violations.count)). Wrong language \(outcomes.filter { !$0.languageOK }.count). Errors \(outcomes.filter { $0.error != nil }.count). \
        Median \(format(times.isEmpty ? 0 : times[times.count / 2])) s.
        """
    }
}
