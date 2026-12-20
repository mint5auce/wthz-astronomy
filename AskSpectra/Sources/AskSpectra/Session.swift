import Foundation
import Observation

/// A single in-memory question. Observation data and chat history are deliberately absent.
@MainActor @Observable
final class Session {
    var config: Configuration {
        didSet {
            if oldValue.model != config.model {
                config.capability = nil
                config.prices = TokenPrices()
            }
            if oldValue.provider != config.provider || oldValue.model != config.model || !config.enabled {
                reset()
                keyEntry = ""
            }
            defaults?.set(try? JSONEncoder().encode(config), forKey: Self.settingsKey)
            configChanged?(oldValue)
        }
    }

    var configChanged: ((Configuration) -> Void)?
    var finished: (() -> Void)?
    private(set) var updatingKey = false
    var question = ""
    var keyEntry = ""
    private(set) var choices: [String] = []
    private(set) var output = ""
    private(set) var message = ""
    private(set) var problem = false
    private(set) var retryable = false
    private(set) var pending: Approval?
    private(set) var busy = false
    private(set) var requests = 0
    private(set) var tokens: Int?
    private(set) var cost: Double?
    private(set) var submitted: Question?
    private static let settingsKey = "askSpectra.phase1"
    private let defaults: UserDefaults?
    private let credentials = CredentialStore()
    private let injected: (any AnswerProvider)?
    private var generation = UUID()
    private var task: Task<Void, Never>?
    private var provider: (any AnswerProvider)?
    private var allowed = 3
    private var missingUsage = false

    enum Approval: String {
        case more = "Allow one more request?"
        case context = "Share extra sample context?"
    }

    init(defaults: UserDefaults? = .standard, provider: (any AnswerProvider)? = nil) {
        self.defaults = defaults
        self.injected = provider
        config = defaults?.data(forKey: Self.settingsKey).flatMap { try? JSONDecoder().decode(Configuration.self, from: $0) } ?? Configuration()
    }

    var ready: Bool {
        config.enabled && !busy && pending == nil && (config.provider == .scripted ||
            (config.savedKey && keyEntry.isEmpty && !config.selectedModel.isEmpty))
    }

    var month: MonthlyUsage {
        config.monthly.month == MonthlyUsage.identifier(.now) ? config.monthly : MonthlyUsage()
    }

    func reset() {
        stop()
        provider = nil
        submitted = nil
        output = ""
        message = ""
        problem = false
        retryable = false
        requests = 0
        tokens = nil
        cost = nil
        missingUsage = false
        allowed = 3
    }

    func stop() {
        guard !updatingKey else { return }
        generation = UUID()
        task?.cancel()
        task = nil
        if busy || pending != nil {
            if busy && submitted != nil { tokens = nil; cost = nil }
            message = "Stopped. Usage for an unfinished request may be unavailable."
            retryable = submitted != nil
            provider = nil
            finished?()
        }
        pending = nil
        busy = false
    }

    private func start(_ action: @escaping @MainActor (UUID) async throws -> Void) {
        let id = UUID()
        generation = id
        busy = true
        message = ""
        problem = false
        retryable = false
        task = Task {
            guard generation == id else { return }
            defer {
                if generation == id {
                    busy = false
                    task = nil
                    if pending == nil {
                        provider = nil
                        finished?()
                    }
                }
            }
            do {
                try await action(id)
            } catch {
                guard generation == id else { return }
                problem = true
                tokens = nil
                cost = nil
                retryable = submitted != nil
                let reason = (error as? AskError)?.errorDescription ??
                    (error is URLError ? "Connection interrupted. Check your network." : "Could not read the provider’s response.")
                message = (output.isEmpty ? "" : "Partial reply. ") + reason
            }
        }
    }

    func changeKey(remove: Bool) {
        guard !busy, config.enabled, config.provider == .openAI else { return }
        reset()
        let value = keyEntry.trimmingCharacters(in: .whitespacesAndNewlines)
        updatingKey = true
        start { [self] id in
            defer { updatingKey = false }
            if remove { try await credentials.remove() } else { try await credentials.save(value) }
            guard generation == id else { return }
            keyEntry = ""
            choices = []
            config.savedKey = !remove
            config.capability = nil
            message = remove ? "Key removed." : "Saved to this device’s Keychain."
        }
    }

    func discover() {
        guard !busy, config.enabled, config.provider == .openAI, config.savedKey else { return }
        reset()
        start { [self] id in
            let service = try await OpenAI(key: credentials.read())
            try Task.checkCancellation()
            let names = try await service.models()
            guard generation == id else { return }
            choices = names
            if config.model.isEmpty, let best = Configuration.recommendation(names) {
                config.model = best
                message = "Suggested \(best). Test the connection to check compatibility."
            } else {
                message = "\(names.count) models listed. Availability varies by model."
            }
        }
    }

    private func client() async throws -> any AnswerProvider {
        if let injected { return injected }
        if config.provider == .scripted { return ScriptedProvider() }
        return try await OpenAI(key: credentials.read())
    }

    func testConnection() {
        guard ready, config.provider == .openAI else { return }
        reset()
        config.capability = nil
        let snapshot = config
        start { [self] id in
            let service = try await client()
            var level = Capability.conversation
            for probe in [nil, Probe.calculation, Probe.proposal] {
                try Task.checkCancellation()
                let prompt = probe == nil ? "Reply with OK." : "Call the supplied sample function for exactly 17 minutes."
                let sample = try Question(prompt, config: snapshot, test: true, probe: probe)
                do {
                    let reply = try await service.answer(sample, step: 1) { _ in }
                    guard generation == id else { return }
                    config.monthly.add(reply.tokens)
                    if let interruption = reply.interruption { throw interruption }
                    if probe == nil { config.capability = .conversation }
                    else if !reply.verified { break }
                    if probe == .proposal { level = .full }
                } catch AskError.model where probe != nil {
                    break
                }
            }
            guard generation == id else { return }
            config.capability = level
            message = level == .full ? "Both capability checks passed. Observing tools are not connected in this build."
                : "Text works. Calculation and proposal support could not both be verified."
        }
    }

    func send(context: String? = nil) {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ready, !text.isEmpty else { return }
        reset()
        guard !AskHub.containsCredential(text) && !AskHub.containsCredential(config.personal) else {
            problem = true
            message = "Remove possible credentials from your question or personal instructions."
            return
        }
        do {
            let request = try Question(text, config: config, context: context)
            submitted = request
            start { [self] id in
                let service = try await client()
                guard generation == id else { return }
                provider = service
                try await run(request, service, id)
            }
        } catch {
            problem = true
            message = error.localizedDescription
        }
    }

    private func run(_ request: Question, _ service: any AnswerProvider, _ id: UUID) async throws {
        while generation == id {
            guard requests < allowed else {
                pending = .more
                return
            }
            try Task.checkCancellation()
            requests += 1
            let reply = try await service.answer(request, step: requests) { [weak self] delta in
                guard let self, self.generation == id else { return }
                self.output += delta
            }
            guard generation == id else { return }
            if config.provider == .openAI {
                config.monthly.add(reply.tokens)
                if requests == 1 { cost = reply.cost }
                else if let previous = cost, let next = reply.cost { cost = previous + next }
                else { cost = nil }
                if let count = reply.tokens, !missingUsage { tokens = (tokens ?? 0) + count }
                else { missingUsage = true; tokens = nil }
            }
            if let interruption = reply.interruption {
                problem = true
                retryable = true
                message = (output.isEmpty ? "" : "Partial reply. ") + interruption.localizedDescription
                return
            }
            guard let step = reply.followUp else { return }
            if step == .additionalContext {
                pending = .context
                return
            }
        }
    }

    func approve() {
        guard let pending, let submitted, let provider, !busy else { return }
        if pending == .more { allowed += 1 }
        self.pending = nil
        start { [self] id in try await run(submitted, provider, id) }
    }
}
