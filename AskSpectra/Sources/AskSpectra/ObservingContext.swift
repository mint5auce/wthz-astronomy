import Foundation

public struct AskItem: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    let value: String
    let sensitive: Bool

    public init(_ label: String, _ value: String, sensitive: Bool = false) {
        id = label
        self.value = value
        self.sensitive = sensitive
    }

    var text: String { "\(id) · \(value)" }
}

extension Array where Element == AskItem {
    var inclusionSummary: String {
        let hasSummary = contains { $0.id == "Earlier discussion" }
        let turns = count - (hasSummary ? 1 : 0)
        let label = turns == 1 ? "1 previous exchange" : "\(turns) previous exchanges"
        if hasSummary && turns == 0 { return "Earlier summary included" }
        return label + (hasSummary ? " and summary included" : " included")
    }
}

public enum AskTopic: String, Codable, Sendable {
    case station = "Station status"
    case general = "Observing", plan = "Prediction", comparison = "Comparison"
    case interval = "Intervals", peak = "Peak", velocity = "Velocity"
    case warning = "Station warning", equipment = "Equipment", recording = "Recording"

    var action: String {
        switch self {
        case .plan, .comparison: "Explain this recommendation"
        case .interval: "Ask about this interval"
        case .peak: "Ask about this peak"
        case .velocity: "Explain this velocity"
        case .warning: "Help diagnose this"
        case .station: "Explain station status"
        case .equipment: "Explain this setting"
        case .recording: "Ask about this recording"
        case .general: "Ask about observing"
        }
    }

    var questions: [String] {
        switch self {
        case .plan: ["Why this recording window?", "What limits this prediction?", "How could I improve this scan?"]
        case .comparison: ["Why compare these intervals?", "What does the predicted contrast mean?", "How should I choose a reference?"]
        case .interval: ["Are these intervals comparable?", "What could bias the reference?", "Would more integration help?"]
        case .peak: ["What could cause this peak?", "Could this be interference?", "How can I check the baseline?"]
        case .velocity: ["What does this velocity mean?", "Why correct for Earth’s motion?", "How does frequency relate to speed?"]
        case .warning: ["What could cause this warning?", "What should I check first?", "Could this affect the recording?"]
        case .station: ["What does the station status mean?", "What should I check before recording?", "How can I tell if the station is healthy?", "How do I check the receiver?"]
        case .equipment: ["How do I check the receiver?", "What should I check before recording?", "How do I check the antenna?"]
        case .recording: ["How do I read this recording?", "Where should I look for interference?", "How can I compare scans?"]
        case .general: ["What can I observe with Spectra?", "Why is the hydrogen line interesting?", "How do I plan my first observation?",
                        "How does a drift scan work?", "What makes a good observing site?", "Why observe the Galactic plane?"]
        }
    }

    var followUp: String {
        switch self {
        case .interval, .comparison: "How do I check a reference interval?"
        case .peak, .velocity: "How can I verify a spectral feature?"
        case .plan: "How can I compare scans with predictions?"
        case .equipment, .warning, .station: "How can I rule out equipment problems?"
        default: "How should I compare repeated observations?"
        }
    }
}

/// Local identity and display labels never go into a provider request.
public struct AskSelection: Equatable, Sendable {
    public enum StationPrompt: String, Sendable {
        case setup = "What do I need to connect a station?"
        case connection = "How can I check the station connection?"
        case idle = "Is my idle station ready for a scan?"
        case waiting = "What should I check while waiting for the scan?"
        case recording = "How can I tell if spectra are being saved?"
        case complete = "How do I check the completed recording?"
    }
    public enum Setting: String, Sendable {
        case duration = "scan duration", mode = "start mode", start = "start time"
        case latitude = "site latitude", longitude = "site longitude"
    }
    public enum IntervalEdit: String, Sendable {
        case target = "Target updated", reference = "Reference updated", both = "Target and reference updated"
        var question: String {
            switch self {
            case .target: "How does the new target compare with the reference?"
            case .reference: "Is the new reference suitable for this target?"
            case .both: "Are the new target and reference intervals comparable?"
            }
        }
    }
    let setting: Setting?
    let stationPrompt: StationPrompt?
    let intervalEdit: IntervalEdit?
    public enum Screen: String, Sendable { case planner = "Planner", station = "Station", replay = "Replay" }
    let screen: Screen
    public let title: String
    let compactTitle: String?
    let topic: AskTopic
    let items: [AskItem]
    let links: [String]
    let actions: [AskTopic]

    // Ignore routine station counters and free-text edits. Never retain the
    // sensitive fields in the activity index, even while deduplicating events.
    var eventKey: [String] {
        let details = items.filter { !$0.sensitive && !["Spectra saved", "Report age", "Last report"].contains($0.id) }.map(\.text)
        return [topic.rawValue] + links + details
    }

    public init(_ screen: Screen, title: String, topic: AskTopic, items: [AskItem] = [],
                links: [String] = [], actions: [AskTopic] = [],
                setting: Setting? = nil, stationPrompt: StationPrompt? = nil, intervalEdit: IntervalEdit? = nil,
                compactTitle: String? = nil) {
        self.screen = screen
        self.title = title
        self.compactTitle = compactTitle
        self.topic = topic
        self.items = items
        self.links = links
        self.setting = setting
        self.stationPrompt = stationPrompt
        self.intervalEdit = intervalEdit
        var choices = actions.isEmpty ? [topic] : actions
        if screen == .station {
            choices.removeAll { $0 == .equipment }
            if setting != nil { choices.append(.equipment) }
        }
        self.actions = choices
    }

    func question(for action: AskTopic) -> String {
        if action == topic, let stationPrompt { return stationPrompt.rawValue }
        if action == .equipment, let setting { return "How does \(setting.rawValue) affect my scan?" }
        if action == .interval, let intervalEdit { return intervalEdit.question }
        return action.questions[0]
    }

    func suggestions(recent: [Activity], answered: Set<String>) -> [String] {
        let prior = recent.first { $0.topic != topic && $0.topic != .general }
        var eligible = [question(for: topic)]
        if screen == .station {
            if setting != nil { eligible.append(question(for: .equipment)) }
            if topic == .station && stationPrompt != nil {
                eligible += topic.questions.dropFirst()
            } else {
                eligible += topic.questions + AskTopic.station.questions
            }
        } else {
            eligible.append(topic.questions[1])
            if let prior { eligible.append(prior.topic.followUp) }
            eligible += topic.questions + AskTopic.general.questions
        }
        var seen = Set<String>()
        let unique = eligible.filter { seen.insert($0).inserted }
        return Array((unique.filter { !answered.contains($0) } + unique.filter(answered.contains)).prefix(3))
    }
}

struct Activity: Codable, Equatable {
    let topic: AskTopic
    let date: Date
}

struct Exchange: Codable, Identifiable, Equatable {
    var id = UUID()
    let question: String
    let answer: String
    let label: String
    let items: [AskItem]
    let provider: Provider
    let model: String
    let tokens: Int?
    let cost: Double?
    let interrupted: Bool
    let sensitive: Bool
    // Older chats have no timestamp. This local mark is never part of the transcript.
    var favouritedAt: Date?

    var canFavourite: Bool { answer.contains { !$0.isWhitespace } }
    var titleSuffix: String { " · " + String(question.prefix(58)) }

    var transcript: String {
        let evidence = items.map(\.text).joined(separator: "\n")
        return "Observer: \(question)\n\(evidence)\nAssistant: \(answer)"
    }
}

struct Conversation: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = ""
    var pinned = false
    var updated = Date()
    var links: [String] = []
    var exchanges: [Exchange] = []

    func matches(_ term: String) -> Bool {
        term.isEmpty || title.localizedCaseInsensitiveContains(term) ||
            exchanges.contains { $0.transcript.localizedCaseInsensitiveContains(term) }
    }

    // Only completed, non-sensitive turns can contribute to the extractive summary.
    // Don't recursively include summaries or older conversation context in a turn.
    func history(for provider: Provider) -> [AskItem] {
        let eligible = exchanges.filter { !$0.interrupted && !$0.sensitive && $0.provider == provider }
        let earlier = eligible.dropLast(3).suffix(5)
        var result: [AskItem] = []
        if !earlier.isEmpty {
            result.append(AskItem("Earlier discussion", earlier.map {
                "\(String($0.question.prefix(96))) · \(String($0.answer.prefix(128)))"
            }.joined(separator: "\n")))
        }
        for (offset, turn) in eligible.suffix(3).enumerated() {
            result.append(AskItem("Recent exchange \(offset + 1)", String(turn.transcript.prefix(3200))))
        }
        return result
    }
}

struct Submission {
    let selection: AskSelection
    let items: [AskItem]
    let history: [AskItem]
    let sensitive: Bool

    var context: String {
        (history + items).map(\.text).joined(separator: "\n")
    }
}
