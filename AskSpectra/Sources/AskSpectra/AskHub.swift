import Foundation
import Observation

/// One owner across the app's windows. A view disappearing never ends a chat.
@MainActor @Observable
public final class AskHub {
    public static let shared = AskHub()
    public var showSetup = false
    public var detached = false
    public var panel: AskSelection.Screen?
    var expanded: AskSelection.Screen?
    var showHistory = false
    var showReview = false
    var focus = UUID()
    var selection = AskSelection(.planner, title: "Planner", topic: .general)
    var draft = ""
    var omitted = Set<String>()
    var consent = Set<String>()
    var privateTurn = false
    var includePreferences = true
    var notice = ""
    var invitationDismissed: Bool { didSet { defaults.set(invitationDismissed, forKey: "ask.dismissed") } }
    #if os(macOS)
    var barCollapsed: Bool { didSet { defaults.set(barCollapsed, forKey: "ask.barCollapsed") } }

    // A docked conversation uses the bar as its only question field.
    func showsField(on screen: AskSelection.Screen) -> Bool {
        !barCollapsed || expanded == screen || (panel == screen && !detached)
    }

    func collapseBar(on screen: AskSelection.Screen) {
        if expanded == screen { expanded = nil }
        if panel == screen && !detached { panel = nil }
        barCollapsed = true
    }
    #endif
    var suggestionsEnabled: Bool { didSet { defaults.set(!suggestionsEnabled, forKey: "ask.hideSuggestions") } }
    var historyEnabled: Bool {
        didSet {
            defaults.set(!historyEnabled, forKey: "ask.noHistory")
            if !historyEnabled { replace(temporary: true) }
            else if current.exchanges.isEmpty && !engine.busy { replace() }
        }
    }
    var historyDays: Int { didSet { defaults.set(historyDays, forKey: "ask.historyDays"); prune() } }
    var activityDays: Int { didSet { defaults.set(activityDays, forKey: "ask.activityDays"); prune() } }

    let settings: Session
    let engine: Session
    let archive: ConversationArchive
    private let defaults: UserDefaults
    private(set) var current = Conversation()
    private(set) var temporary: Bool
    private(set) var pending: Submission?
    private var lastEvent: [AskSelection.Screen: [String]] = [:]

    /// Isolated storage for native previews and layout tests.
    public convenience init(preferences: UserDefaults, storage: URL) {
        self.init(defaults: preferences, directory: storage, provider: nil)
    }

    init(defaults: UserDefaults = .standard, directory: URL = ConversationArchive.local,
         provider: (any AnswerProvider)? = nil) {
        self.defaults = defaults
        settings = Session(defaults: defaults)
        engine = Session(defaults: nil, provider: provider)
        archive = ConversationArchive(directory: directory)
        invitationDismissed = defaults.bool(forKey: "ask.dismissed")
        #if os(macOS)
        barCollapsed = defaults.bool(forKey: "ask.barCollapsed")
        #endif
        suggestionsEnabled = !defaults.bool(forKey: "ask.hideSuggestions")
        historyEnabled = !defaults.bool(forKey: "ask.noHistory")
        temporary = defaults.bool(forKey: "ask.noHistory")
        historyDays = defaults.integer(forKey: "ask.historyDays")
        activityDays = defaults.object(forKey: "ask.activityDays") as? Int ?? 30
        prune()
        settings.configChanged = { [weak self] old in self?.configurationChanged(old) }
        engine.finished = { [weak self] in self?.finish() }
    }

    var config: Configuration { settings.config }
    public var available: Bool {
        config.enabled && (config.provider == .scripted || (config.savedKey && !config.selectedModel.isEmpty))
    }
    var showInvitation: Bool { !available && !invitationDismissed }
    var destination: String { config.provider == .scripted ? "On this device" : "OpenAI · \(config.selectedModel)" }

    private func configurationChanged(_ old: Configuration) {
        if old.enabled && !config.enabled { invitationDismissed = true }
        if old.provider != config.provider || !available {
            if engine.busy || pending != nil || !current.exchanges.isEmpty || !draft.isEmpty { replace() }
            panel = nil
            expanded = nil
            detached = false
            lastEvent = [:]
            resetSharing()
        }
        if old.selectedModel != config.selectedModel { resetSharing() }
    }

    func prune() {
        archive.prune(activityDays: activityDays, historyDays: historyDays)
        if !temporary, !current.exchanges.isEmpty, historyDays > 0,
           current.updated < Date.now.addingTimeInterval(-Double(historyDays) * 86400) { replace() }
    }

    func observe(_ value: AskSelection) {
        guard available else { return }
        if !temporary, lastEvent[value.screen] != value.eventKey {
            lastEvent[value.screen] = value.eventKey
            archive.record(value.topic, days: activityDays)
        }
        if selection.screen == value.screen { select(value) }
    }

    func select(_ value: AskSelection) {
        guard value != selection else { return }
        if value.screen == .replay, !value.links.isEmpty, !temporary, pending == nil,
           draft.isEmpty, !current.links.isEmpty, Set(current.links).isDisjoint(with: value.links) {
            replace()
        }
        selection = value
        resetSharing()
        if showReview { notice = "Selection changed. Check the updated context before sending." }
    }

    func activate(_ value: AskSelection, edit: String? = nil) {
        guard available else { return }
        select(value)
        expanded = value.screen
        panel = value.screen
        if let edit { draft = edit }
        focus = UUID()
    }

    public func navigate(to value: AskSelection) {
        guard available else { return }
        let moving = panel == selection.screen && !detached
        let keepExpanded = expanded == selection.screen
        select(value)
        if keepExpanded { expanded = value.screen }
        if moving { panel = value.screen }
    }

    func prefill(_ question: String) {
        #if os(macOS)
        if panel == selection.screen && !detached { expanded = selection.screen }
        #endif
        draft = question
        focus = UUID()
    }

    public func ask(_ topic: AskTopic, about value: AskSelection) {
        var question = value.question(for: topic)
        if topic == .equipment && value.screen == .planner { question = "How does this beam width affect my scan?" }
        activate(value, edit: question)
    }

    func resetSharing() {
        omitted = []
        consent = []
        privateTurn = false
        includePreferences = true
        notice = ""
    }

    var earlier: Conversation? {
        archive.saved.filter {
            $0.id != current.id && !Set($0.links).isDisjoint(with: selection.links)
        }.max { $0.updated < $1.updated }
    }

    var contextItems: [AskItem] {
        var values = selection.items
        if let prior = archive.recent.first(where: { $0.topic != selection.topic }), !temporary {
            values.append(AskItem("Recent activity", prior.topic.rawValue))
        }
        return values
    }

    var previous: [AskItem] {
        var values = current.history(for: config.provider)
        for exchange in current.exchanges.filter({ $0.sensitive || $0.provider != config.provider }).suffix(3) {
            values.append(AskItem("Private exchange \(values.count + 1)", String(exchange.transcript.prefix(3200)), sensitive: true))
        }
        return values
    }

    func included(_ item: AskItem) -> Bool {
        item.sensitive ? consent.contains(item.id) : !omitted.contains(item.id)
    }

    func include(_ item: AskItem, _ enabled: Bool) {
        if item.sensitive {
            if enabled { consent.insert(item.id) } else { consent.remove(item.id) }
        } else {
            if enabled { omitted.remove(item.id) } else { omitted.insert(item.id) }
        }
    }

    var submission: Submission {
        Submission(selection: selection, items: contextItems.filter(included), history: previous.filter(included),
                   sensitive: privateTurn || !consent.isEmpty)
    }

    var suggestions: [String] {
        selection.suggestions(recent: archive.recent, answered: Set(current.exchanges.map(\.question)))
    }

    static func containsCredential(_ text: String) -> Bool {
        text.range(of: #"(?i)(?:\bsk-[a-z0-9_-]{12,}|bearer\s+\S+|-----BEGIN [^-]*PRIVATE KEY|(?:password|api[_ -]?key|authorization|access[_ -]?token)\s*[:=]\s*\S+)"#,
                   options: .regularExpression) != nil
    }

    func send(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard available, !engine.busy, pending == nil, !question.isEmpty else { return }
        let frozen = submission
        var requestConfig = config
        if !includePreferences { requestConfig.personal = "" }
        guard !Self.containsCredential([question, frozen.context, requestConfig.personal].joined(separator: "\n")) else {
            notice = "Remove possible credentials from your question, context or personal instructions."
            return
        }
        engine.reset()
        engine.config = requestConfig
        engine.question = question
        pending = frozen
        draft = ""
        resetSharing()
        showReview = false
        engine.send(context: frozen.context)
        if !engine.busy {
            pending = nil
            draft = question
            notice = engine.message
        }
    }

    private func finish() {
        guard let snapshot = pending, let request = engine.submitted else { return }
        pending = nil
        let interrupted = engine.problem || engine.retryable
        if request.configuration.provider == .openAI { settings.config.monthly.add(engine.tokens) }
        let entry = Exchange(question: request.text, answer: engine.output, label: snapshot.selection.title,
                             items: snapshot.items, provider: request.configuration.provider,
                             model: request.configuration.selectedModel, tokens: engine.tokens, cost: engine.cost,
                             interrupted: interrupted, sensitive: snapshot.sensitive)
        if current.exchanges.isEmpty {
            current.title = snapshot.selection.screen.rawValue + entry.titleSuffix
        }
        current.exchanges.append(entry)
        current.updated = .now
        for link in snapshot.selection.links where !current.links.contains(link) { current.links.append(link) }
        if interrupted { draft = request.text }
        if !temporary { archive.save(current) }
    }

    func replace(with chat: Conversation = Conversation(), temporary: Bool = false) {
        engine.stop()
        engine.reset()
        engine.question = ""
        pending = nil
        current = chat
        self.temporary = temporary || !historyEnabled
        draft = ""
        showReview = false
        showHistory = false
        resetSharing()
    }

    func update(_ chat: Conversation) {
        if !temporary && current.id == chat.id {
            current.pinned = chat.pinned
            current.title = chat.title
            archive.save(current)
        } else { archive.save(chat) }
    }

    func toggleFavourite(_ turnID: UUID, in chatID: UUID) {
        // Even a temporary session can start from a saved chat. Never persist its extra turns.
        guard var chat = archive.saved.first(where: { $0.id == chatID }),
              let index = chat.exchanges.firstIndex(where: { $0.id == turnID }),
              chat.exchanges[index].canFavourite else { return }
        let date: Date? = chat.exchanges[index].favouritedAt == nil ? .now : nil
        chat.exchanges[index].favouritedAt = date
        guard archive.save(chat) else { return }
        if current.id == chatID, let active = current.exchanges.firstIndex(where: { $0.id == turnID }) {
            current.exchanges[active].favouritedAt = date
        }
    }

    func delete(_ id: UUID) {
        if current.id == id { replace() }
        archive.delete(id)
    }

    func clearChats() {
        if !temporary { replace() }
        archive.clear()
    }
}
