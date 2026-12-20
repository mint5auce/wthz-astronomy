import Foundation

enum AskError: Error, LocalizedError {
    case key, keychain, limit, model, interrupted, outputLimit, invalid, failed, instructions, redirect
    var errorDescription: String? {
        switch self {
        case .key: "Check your OpenAI API key in Connection."
        case .keychain: "Could not access this device’s Keychain. Unlock the device or save the key again."
        case .limit: "OpenAI reached a rate or usage limit. Check your account before retrying."
        case .model: "Check the model identifier and access for this account."
        case .interrupted: "Incomplete answer. The response ended early."
        case .outputLimit: "Output token limit reached. Try a simpler question or reduce reasoning effort if available. A new request may incur charges."
        case .invalid: "Unexpected provider response. Check the selected model."
        case .failed: "The provider could not complete this request."
        case .instructions: "The specialist instructions are missing from this build."
        case .redirect: "Blocked a redirect to protect the API key."
        }
    }
}

enum Probe: String, CaseIterable {
    case calculation = "calculate_sample"
    case proposal = "propose_sample"
}

struct Question: Sendable {
    let id = UUID()
    let text: String
    let configuration: Configuration
    let instructions: String
    let probe: Probe?
    let isTest: Bool
    let context: String?

    init(_ text: String, config: Configuration, test: Bool = false, probe: Probe? = nil, context: String? = nil) throws {
        self.text = text
        configuration = config
        instructions = try test ? "This is a synthetic capability check. Follow the sample request exactly." :
            Specialist.instructions(config, conversation: context != nil)
        self.context = test ? nil : context
        self.probe = probe
        isTest = test
    }
}

struct Reply: Sendable {
    let tokens: Int?
    var cost: Double? = nil
    var interruption: AskError?
    var verified = false
    var followUp: SampleStep?
}

// Scripted calculation only. Network replies have no route to app actions.
enum SampleStep: Sendable, Equatable {
    case calculate, additionalContext
}

typealias Delta = @MainActor @Sendable (String) -> Void

protocol AnswerProvider: Sendable {
    func answer(_ question: Question, step: Int, receive: @escaping Delta) async throws -> Reply
}

struct ScriptedProvider: AnswerProvider {
    func answer(_ question: Question, step: Int, receive: @escaping Delta) async throws -> Reply {
        let reply = """
        In a drift scan, the dish stays still while Earth’s rotation carries the sky through its beam. \
        Try comparing a Galactic-plane crossing with a quieter interval to see which signals stand out.
        """
        for word in reply.split(separator: " ") {
            try await Task.sleep(for: .milliseconds(90))
            await receive(String(word) + " ")
        }
        return Reply(tokens: nil)
    }
}
