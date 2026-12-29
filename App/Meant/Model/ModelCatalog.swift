import Foundation
import MeantSpeech

/// A speech model that Meant downloads.
struct ModelSpec: Identifiable, Hashable {
    var id: String
    var title: String
    var detail: String
    var fileName: String
    var url: URL
    var bytes: Int64
    var sha256: String?
}

enum ModelCatalog {
    static let gigaAM = ModelSpec(
        id: "gigaam-multilingual-v2-q4", title: "GigaAM Multilingual v2",
        detail: String(localized: "21 languages, the most accurate"),
        fileName: "gigaam-multilingual-v2-e2e-rnnt-Q4_K_M.gguf",
        url: URL(string: "https://huggingface.co/handy-computer/gigaam-multilingual-v2-e2e-rnnt-gguf/resolve/main/gigaam-multilingual-v2-e2e-rnnt-Q4_K_M.gguf")!,
        bytes: 465_101_952, sha256: "787de12c943d14c947376447260da75272e92a1ff3eb981203b3985fb82379b6")

    /// TinyASR, one small model per group of languages.
    static let packs = LanguagePack.all.map { spec(for: $0) }

    static func spec(for pack: LanguagePack) -> ModelSpec {
        ModelSpec(id: "tinyasr-\(pack.id)", title: "TinyASR",
                  detail: pack.languages.map { Languages.name($0) }.formatted(.list(type: .and, width: .narrow)),
                  fileName: pack.fileName, url: pack.url, bytes: pack.bytes, sha256: pack.sha256)
    }

    /// What it takes to understand these languages. GigaAM is left out when it knows none of them.
    static func speech(for languages: [String]) -> [ModelSpec] {
        var needed = languages.contains(where: GigaAMEngine.languages.contains) ? [gigaAM] : []
        for pack in languages.compactMap({ LanguagePack.pack(for: $0) }).map({ spec(for: $0) }) where !needed.contains(pack) { needed.append(pack) }
        return needed
    }

    static let all = [gigaAM] + packs

    /// Files of earlier versions of Meant that nothing uses any more, in its Application Support folder.
    static let obsolete = ["ggml-large-v3-turbo-q5_0.bin", "ggml-silero-v5.1.2.bin", "gigaam-v4-e2e-rnnt-Q8_0.gguf", "Qwen3.5-4B-Q4_K_M.gguf",
                           "qwen3.5-4b-dflash2-Q4_0-mix.gguf", "gemma-4-E2B-it-qat-UD-Q4_K_XL.gguf", "Qwen3-4B-Instruct-2507-UD-Q3_K_XL.gguf"]
        .map { "Models/" + $0 } + ["Logs/llama-server.log", "llama-server.pid"]
}
