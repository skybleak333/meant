import Foundation
import MeantCore
import MeantSpeech

@main
struct CLI {
    static func main() async {
        var arguments = Array(CommandLine.arguments.dropFirst())
        guard let command = arguments.first else { return usage() }
        arguments.removeFirst()
        do {
            switch command {
            case "rewrite": try await Commands.rewrite(Options(arguments))
            case "transcribe": try await Commands.transcribe(Options(arguments))
            case "pipeline": try await Commands.pipeline(Options(arguments))
            case "models": print(try await Environment.client().models().joined(separator: "\n"))
            case "eval": try await Evaluation.run(Options(arguments))
            case "prompts": try await Evaluation.prompts(Options(arguments))
            default: usage()
            }
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
        exit(0)
    }

    static func usage() {
        print("""
        meant-cli rewrite [--mode claudeCode] [--lang en] [--kind text] [--alternative "…"] (--text "…" | --file path)
        meant-cli transcribe <audio> [--lang ru] [--realtime]
        meant-cli transcribe <audio>… --json      one line of JSON per file: both transcripts
        meant-cli pipeline <audio> [--mode …] [--realtime]
        meant-cli eval <cases.json> [--audio [--audio-dir dir]] [--only id,id] [--vocab a,b] [--out results.json]
        meant-cli prompts <cases.json> [--audio]  what the AI gets for these cases, as lines of JSON
        meant-cli models                          models for the key

        Rewriting needs MEANT_API_KEY (Claude, OpenAI, Gemini, OpenRouter), or MEANT_URL and MEANT_MODEL.
        """)
    }
}

struct Options {
    var positional: [String] = []
    var values: [String: String] = [:]
    var flags: Set<String> = []

    init(_ arguments: [String]) {
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument.hasPrefix("--") {
                let key = String(argument.dropFirst(2))
                if index + 1 < arguments.count, !arguments[index + 1].hasPrefix("--") {
                    values[key] = arguments[index + 1]
                    index += 2
                } else {
                    flags.insert(key)
                    index += 1
                }
            } else {
                positional.append(argument)
                index += 1
            }
        }
    }

    var mode: TargetMode { values["mode"].flatMap(TargetMode.init(rawValue:)) ?? .universal }
}

enum Environment {
    static let models = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MEANT_MODELS"]
        ?? NSHomeDirectory() + "/Library/Application Support/Meant/Models")
    static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let gigaModel = ProcessInfo.processInfo.environment["MEANT_GIGAAM"].map { URL(fileURLWithPath: $0) }
        ?? models.appending(path: "gigaam-multilingual-v2-e2e-rnnt-Q4_K_M.gguf")

    /// As in the app: GigaAM and TinyASR together. `MEANT_ASR=gigaam` or `tinyasr` leaves one of them alone.
    /// `MEANT_OWN=ru,en` are the languages the speaker is known to use. The language packs have to be in the folder of the models already.
    static func speechEngine() -> any SpeechEngine {
        let tinyASR = TinyASREngine(own: ProcessInfo.processInfo.environment["MEANT_OWN"]?.split(separator: ",").map(String.init) ?? []) { pack in models.appending(path: pack.fileName) }
        switch ProcessInfo.processInfo.environment["MEANT_ASR"] {
        case "tinyasr": return tinyASR
        case "gigaam": return GigaAMEngine(modelURL: gigaModel)
        default: return RoutedEngine(main: GigaAMEngine(modelURL: gigaModel), second: tinyASR)
        }
    }

    /// `MEANT_API_KEY` is enough: the service is known by the key. `MEANT_SERVICE`, `MEANT_MODEL` and `MEANT_URL` (any address with the OpenAI API) choose another one.
    static func client() throws -> APIClient {
        let environment = ProcessInfo.processInfo.environment
        let key = environment["MEANT_API_KEY"] ?? "", url = environment["MEANT_URL"].flatMap(URL.init(string:))
        let service = environment["MEANT_SERVICE"].flatMap(AIService.init(rawValue:)) ?? (url == nil ? AIService.recognize(key) : .custom)
        guard let service, service.accepts(key), case let model = environment["MEANT_MODEL"] ?? service.defaultModel, !model.isEmpty,
              let client = APIClient(service: service, key: key, model: model, baseURL: url) else {
            throw LanguageModelError.notConfigured
        }
        return client
    }
}

enum Commands {
    static func rewrite(_ options: Options) async throws {
        let text: String
        if let inline = options.values["text"] { text = inline }
        else if let file = options.values["file"] { text = try String(contentsOfFile: file, encoding: .utf8) }
        else { text = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? "" }
        let rewriter = Rewriter(model: try Environment.client())
        await rewriter.prepare()
        printResult(try await rewriter.rewrite(RewriteRequest(
            source: text, alternative: options.values["alternative"], kind: options.values["kind"] == "text" ? .text : .speech,
            mode: options.mode, outputLanguage: options.values["lang"])))
    }

    private struct Heard: Codable {
        var file: String
        var text: String
        var alternative: String?
        var language: String?
    }

    static func transcribe(_ options: Options) async throws {
        guard let path = options.positional.first else { return CLI.usage() }
        if options.flags.contains("json") {
            let engine = Environment.speechEngine()
            try await engine.load()
            for path in options.positional {
                // A recording without words is skipped.
                guard let transcript = try? await feed(try AudioFile.load(URL(fileURLWithPath: path)), engine: engine, language: options.values["lang"],
                                                       realtime: false) else { continue }
                let heard = Heard(file: path, text: transcript.text, alternative: transcript.alternative, language: transcript.language)
                print(String(decoding: try JSONEncoder().encode(heard), as: UTF8.self))
            }
            return await engine.unload()
        }
        let samples = try AudioFile.load(URL(fileURLWithPath: path))
        let engine = Environment.speechEngine()
        try await engine.load()
        let transcript = try await feed(samples, engine: engine, language: options.values["lang"],
                                        realtime: options.flags.contains("realtime"), chunk: options.values["chunk"].flatMap(Int.init))
        await engine.unload()
        print(transcript.text)
        transcript.segmentLog.forEach { print("  segment", $0) }
        print("lang=\(transcript.language ?? "?") audio=\(format(transcript.audioSeconds))s segments=\(transcript.segments) "
            + "tail=\(format(transcript.tailSeconds))s compute=\(format(transcript.processingSeconds))s")
    }

    static func pipeline(_ options: Options) async throws {
        guard let path = options.positional.first else { return CLI.usage() }
        let samples = try AudioFile.load(URL(fileURLWithPath: path))
        let engine = Environment.speechEngine()
        let rewriter = Rewriter(model: try Environment.client())
        async let connection: Void = rewriter.prepare()
        try await engine.load()
        await connection
        let transcript = try await feed(samples, engine: engine, language: options.values["lang"],
                                        realtime: options.flags.contains("realtime"))
        print("TRANSCRIPT: \(transcript.text)")
        if let alternative = transcript.alternative { print("     SECOND: \(alternative)") }
        let result = try await rewriter.rewrite(RewriteRequest(source: transcript.text, alternative: transcript.alternative, mode: options.mode,
                                                               language: transcript.language))
        printResult(result)
        print("after stop: speech tail \(format(transcript.tailSeconds)) s + rewrite \(format(result.totalSeconds)) s")
        await engine.unload()
    }

    /// Feeds the sound in pieces of 100 ms, like a microphone.
    static func feed(_ samples: [Float], engine: any SpeechEngine, language: String?, realtime: Bool,
                     vocabulary: [String] = [], chunk custom: Int? = nil) async throws -> Transcript {
        let detector: any VoiceActivityDetecting = SileroVAD() ?? EnergyVAD()
        let session = DictationSession(engine: engine, detector: detector,
                                       options: DictationOptions(language: language, vocabulary: vocabulary, livePreview: realtime,
                                                                previewLanguage: ProcessInfo.processInfo.environment["MEANT_PREVIEW_LANG"]))
        let started = ContinuousClock.now
        let watcher = Task {
            for await text in session.live where realtime {
                let at = (ContinuousClock.now - started).seconds
                print(String(format: "  [%5.1fs] ", at) + text.confirmed.suffix(50) + " ‹" + text.tentative.suffix(60) + "›")
            }
        }
        // A microphone delivers pieces of ~341 samples (1024 at 48 kHz); `--chunk 341` repeats that.
        let chunk = custom ?? SpeechFormat.sampleRate / 10
        var offset = 0
        while offset < samples.count {
            let end = min(samples.count, offset + chunk)
            await session.ingest(Array(samples[offset..<end]))
            offset = end
            if realtime { try await Task.sleep(for: .milliseconds(100)) }
        }
        let transcript = try await session.finish()
        watcher.cancel()
        return transcript
    }

    static func printResult(_ result: RewriteResult) {
        print("-----\n\(result.text)\n-----")
        if let question = result.question { print("asks: \(([question.text] + question.options).joined(separator: " | "))") }
        print("first word \(format(result.firstTokenSeconds)) s, total \(format(result.totalSeconds)) s, out \(result.stats.outputTokens ?? 0) tokens, "
            + "in \(result.stats.promptTokens ?? 0), cached \(result.stats.cachedTokens ?? 0)")
    }
}

func format(_ value: Double) -> String { String(format: "%.2f", value) }
