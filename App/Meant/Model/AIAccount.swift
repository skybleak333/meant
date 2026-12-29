import Foundation
import MeantCore
import Observation

/// The AI that writes the tasks: which service, with which key and model, and whether the key works.
@Observable
final class AIAccount {
    enum Status: Equatable { case disconnected, checking, ready, failed(String) }

    static let shared = AIAccount()

    private(set) var service: AIService
    private(set) var key: String
    /// The address of `.custom`.
    private(set) var address: String
    private(set) var status: Status = .disconnected
    /// What the service offers for this key.
    private(set) var models: [String] = []
    var model: String {
        get { chosenModels[service.rawValue] ?? service.defaultModel }
        set { chosenModels[service.rawValue] = newValue }
    }
    private var chosenModels: [String: String] { didSet { if !Demo.isOn { defaults.set(chosenModels, forKey: "chosenModels") } } }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var checking: Task<Void, Never>?

    private init() {
        let service = UserDefaults.standard.string(forKey: "provider").flatMap(AIService.init(rawValue:)) ?? .anthropic
        self.service = service
        key = Keychain.read(service)
        address = UserDefaults.standard.string(forKey: "remoteBaseURL") ?? ""
        chosenModels = UserDefaults.standard.dictionary(forKey: "chosenModels") as? [String: String] ?? [:]
    }

    /// Without it Meant is a plain dictation: it inserts the words as they were said.
    var isConnected: Bool { client != nil && (service == .custom || !key.isEmpty) }

    var client: APIClient? { APIClient(service: service, key: key, model: model, baseURL: Self.url(service, address)) }

    /// Enough of the key to tell it from another one.
    var maskedKey: String { key.count > 14 ? key.prefix(7) + "…" + key.suffix(4) : "…" }

    static func url(_ service: AIService, _ address: String) -> URL? {
        guard service == .custom, let url = URL(string: address), url.host() != nil else { return nil }
        return url
    }

    func connect(_ key: String, to service: AIService, at address: String = "") {
        self.service = service
        self.key = key
        self.address = address
        defaults.set(service.rawValue, forKey: "provider")
        defaults.set(address, forKey: "remoteBaseURL")
        Keychain.write(key, service)
        check()
    }

    func disconnect() {
        checking?.cancel()
        Keychain.write("", service)
        (key, address, models, status) = ("", "", [], .disconnected)
        defaults.removeObject(forKey: "remoteBaseURL")
    }

    /// Asks the service for its models. It is free of charge and shows at once whether the key works.
    func check() {
        checking?.cancel()
        guard isConnected, let client else { return status = .disconnected }
        status = .checking
        checking = Task {
            do {
                let found = try await client.models()
                try Task.checkCancellation()
                models = found
                if model.isEmpty, let first = found.first { model = first }
                status = .ready
            } catch LanguageModelError.http(404, _) where service == .custom {
                // Some services have no list of models: the first dictation will show.
                if !Task.isCancelled { status = .ready }
            } catch {
                if !Task.isCancelled { status = .failed(error.localizedDescription) }
            }
        }
    }

    /// For screenshots: looks connected or not, sends nothing and leaves the real key alone.
    func pretend(connected: Bool) {
        (service, key, address) = (.anthropic, connected ? "sk-ant-api03-example-7f3K" : "", "")
        status = connected ? .ready : .failed("")
        models = connected ? ["claude-opus-5-6", "claude-sonnet-5-6", "claude-haiku-5-5"] : []
        chosenModels = [:]
    }
}

/// API keys in the macOS keychain.
private enum Keychain {
    private static func query(_ service: AIService) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.meant.mac",
         kSecAttrAccount as String: service == .custom ? "openai-compatible" : service.rawValue]
    }

    static func read(_ service: AIService) -> String {
        var item: CFTypeRef?
        let query = query(service).merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func write(_ key: String, _ service: AIService) {
        SecItemDelete(query(service) as CFDictionary)
        guard !key.isEmpty else { return }
        SecItemAdd(query(service).merging([kSecValueData as String: Data(key.utf8)]) { $1 } as CFDictionary, nil)
    }
}
