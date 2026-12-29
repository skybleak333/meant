import MeantSpeech
import SwiftUI

/// Languages, named in the language of the interface.
enum Languages {
    /// The languages Meant understands by ear.
    static let spoken = LanguagePack.languages
    /// The languages tasks can be written in.
    static let all = [
        "en", "zh", "de", "es", "ru", "ko", "fr", "ja", "pt", "tr", "pl", "ca", "nl", "ar", "sv", "it", "id", "hi", "fi", "vi", "he", "uk", "el",
        "ms", "cs", "ro", "da", "hu", "ta", "no", "th", "ur", "hr", "bg", "lt", "la", "mi", "ml", "cy", "sk", "te", "fa", "lv", "bn", "sr", "az",
        "sl", "kn", "et", "mk", "br", "eu", "is", "hy", "ne", "mn", "bs", "kk", "sq", "sw", "gl", "mr", "pa", "si", "km", "sn", "yo", "so", "af",
        "oc", "ka", "be", "tg", "sd", "gu", "am", "yi", "lo", "uz", "fo", "ht", "ps", "tk", "nn", "mt", "sa", "lb", "my", "bo", "tl", "mg", "as",
        "tt", "haw", "ln", "ha", "ba", "jv", "su", "yue",
    ]

    static let system = Locale.preferredLanguages.map { tag in
        let code = String(tag.prefix { $0 != "-" })
        return ["nb", "nn"].contains(code) ? "no" : code
    }

    /// The languages of this Mac, then the most spoken ones.
    static let common: [String] = {
        var result: [String] = []
        for code in system + ["en", "zh", "es", "de", "fr", "pt", "ja", "ru"] where all.contains(code) && !result.contains(code) { result.append(code) }
        return Array(result.prefix(8))
    }()

    static let others = sorted(all.filter { !common.contains($0) })

    static func sorted(_ codes: [String]) -> [String] { codes.sorted { name($0).localizedCompare(name($1)) == .orderedAscending } }

    static func name(_ code: String) -> String {
        let name = Locale.current.localizedString(forLanguageCode: code) ?? code
        return name.prefix(1).localizedUppercase + name.dropFirst()
    }
}

/// The menu for adding a language one speaks.
struct LanguageOptions: View {
    var hidden: [String] = []
    let choose: (String) -> Void

    var body: some View {
        let codes = Languages.spoken.filter { !hidden.contains($0) }
        ForEach(Languages.common.filter(codes.contains), id: \.self, content: button)
        Divider()
        ForEach(Languages.sorted(codes.filter { !Languages.common.contains($0) }), id: \.self, content: button)
    }

    private func button(_ code: String) -> some View { Button(Languages.name(code)) { choose(code) } }
}

/// The language of the finished task. By default the one you spoke.
struct LanguagePicker: View {
    @Binding var selection: String?

    var body: some View {
        Picker("Write tasks in", selection: $selection) {
            Text("The language I speak").tag(String?.none)
            Divider()
            ForEach(Languages.common, id: \.self) { Text(Languages.name($0)).tag(Optional($0)) }
            Divider()
            ForEach(Languages.others, id: \.self) { Text(Languages.name($0)).tag(Optional($0)) }
        }
        .labelsHidden()
        .pickerStyle(.menu)
    }
}
