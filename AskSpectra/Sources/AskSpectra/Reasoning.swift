import Foundation

enum ReasoningEffort: String, Sendable {
    case none, minimal, low, medium, high, xhigh, max

    var label: String { self == .xhigh ? "Extra high" : rawValue.capitalized }

    // The Responses API has one ceiling for hidden reasoning and visible text.
    // These allowances are Spectra's cost/latency policy, not provider requirements.
    var allowance: Int {
        switch self {
        case .none: 0
        case .minimal: 1024
        case .low: 4096
        case .medium: 8192
        case .high: 16384
        case .xhigh: 24576
        case .max: 32768
        }
    }
}

/// Model discovery only supplies identifiers. Keep unknown variants on provider defaults.
/// https://developers.openai.com/api/docs/guides/reasoning
struct ReasoningProfile {
    let options: [ReasoningEffort]
    let initial: ReasoningEffort

    init?(model: String) {
        // A dated snapshot inherits its exact base model's capabilities.
        let base = model.replacingOccurrences(of: #"-[0-9]{4}-[0-9]{2}-[0-9]{2}$"#,
                                              with: "", options: .regularExpression)
        switch base {
        case "gpt-6.3-astra", "gpt-6.2-astra", "gpt-6-astra", "gpt-6.2-sol", "gpt-6.1-sol":
            options = [.low, .medium, .high, .xhigh, .max]
            initial = .medium
        case "gpt-6-sol", "gpt-6-luna", "gpt-6.1-terra", "gpt-5.6", "gpt-5.6-sol":
            options = [.none, .low, .medium, .high, .xhigh, .max]
            initial = .medium
        case "gpt-5.5", "gpt-5.4", "gpt-5.4-mini", "gpt-5.4-nano", "gpt-5.2":
            options = [.none, .low, .medium, .high, .xhigh]
            initial = base == "gpt-5.5" ? .medium : .none
        case "gpt-5.1":
            options = [.none, .low, .medium, .high]
            initial = .none
        case "gpt-5", "gpt-5-mini", "gpt-5-nano":
            options = [.minimal, .low, .medium, .high]
            initial = .medium
        case "o3", "o3-mini", "o4-mini":
            options = [.low, .medium, .high]
            initial = .medium
        default:
            return nil
        }
    }
}
