import Foundation
import Testing
@testable import AskSpectra

private actor Script: AnswerProvider {
    enum Scenario { case budget, slow, test, textOnly, expansion, refusal, disconnect }
    let scenario: Scenario
    var calls: [Question] = []

    init(_ scenario: Scenario) { self.scenario = scenario }

    func answer(_ question: Question, step: Int, receive: @escaping Delta) async throws -> Reply {
        calls.append(question)
        switch scenario {
        case .budget:
            // Exercise the follow-up path with synthetic local calculations.
            await receive("\(step * 17) ")
            return Reply(tokens: 10, followUp: step < 4 ? .calculate : nil)
        case .expansion:
            return Reply(tokens: 10, followUp: step == 1 ? .additionalContext : nil)
        case .slow:
            await receive("first")
            try? await Task.sleep(for: .seconds(5))
            await receive("late")
        case .test, .textOnly:
            return Reply(tokens: 5, verified: scenario == .test)
        case .refusal: throw AskError.key
        case .disconnect:
            await receive("partial")
            throw URLError(.networkConnectionLost)
        }
        return Reply(tokens: 10)
    }
}

@MainActor
private func makeSession(_ script: Script) -> Session {
    let s = Session(defaults: nil, provider: script)
    s.config.enabled = true
    s.config.savedKey = true
    s.config.model = "example"
    s.question = "test"
    return s
}

@MainActor func settle(_ session: Session) async throws {
    for _ in 0..<500 where session.busy { try await Task.sleep(for: .milliseconds(5)) }
    try #require(!session.busy)
}

@MainActor @Test func perModelPreferencesAndExistingSettings() throws {
    let name = UUID().uuidString
    let store = try #require(UserDefaults(suiteName: name))
    defer { store.removePersistentDomain(forName: name) }
    var old = Configuration()
    old.enabled = true
    old.savedKey = true
    old.model = "gpt-6.3-astra"
    old.style = .technical
    let data = try JSONEncoder().encode(old)
    #expect(!String(decoding: data, as: UTF8.self).contains("effortByModel"))
    store.set(data, forKey: "askSpectra.phase1")
    let session = Session(defaults: store)
    #expect(session.config == old)
    #expect(session.config.effort == .medium)
    #expect(session.config.reasoning?.options == [.low, .medium, .high, .xhigh, .max])
    session.config.effort = ReasoningEffort.none
    #expect(session.config.effort == .medium)
    session.config.effort = .max
    session.config.model = "gpt-5.4-mini"
    session.config.effort = .max
    #expect(session.config.effort == ReasoningEffort.none)
    session.config.effort = .low
    let restored = Session(defaults: store)
    #expect(restored.config.effort == .low)
    restored.config.model = old.model
    #expect(restored.config.effort == .max)
    #expect(restored.config.savedKey && restored.config.style == .technical)
    restored.config.provider = .scripted
    #expect(restored.config.reasoning == nil && restored.config.effort == nil)
}

@Test func budgetsScaleWithEffortAndLength() throws {
    var config = Configuration()
    config.model = "gpt-6.3-astra"
    let options = try #require(config.reasoning?.options)
    for length in Length.allCases {
        config.length = length
        var last = length.tokens
        for effort in options {
            config.effort = effort
            let limit = config.outputLimit(test: false)
            #expect(limit > last && limit <= 36864)
            #expect(config.outputLimit(test: true) == 4096)
            last = limit
        }
    }
}

@MainActor @Test func fourthRequestRequiresApproval() async throws {
    let script = Script(.budget)
    let session = makeSession(script)
    #expect(await script.calls.isEmpty)
    session.send()
    try await settle(session)
    #expect(session.pending == .more)
    #expect(session.requests == 3)
    #expect(session.output == "17 34 51 ")
    #expect(session.tokens == 30)
    session.approve()
    try await settle(session)
    #expect(session.pending == nil)
    #expect(session.output == "17 34 51 68 ")
    #expect(session.month.tokens == 40)
    #expect(await Set(script.calls.map(\.id)).count == 1)
}

@MainActor @Test func cannotExpandSilently() async throws {
    let script = Script(.expansion)
    let session = makeSession(script)
    session.send()
    try await settle(session)
    #expect(session.pending == .context)
    session.stop()
    session.approve()
    #expect(await script.calls.count == 1)
}

@MainActor @Test func cancellationIgnoresLateDelta() async throws {
    let script = Script(.slow)
    let session = makeSession(script)
    session.send()
    for _ in 0..<200 where session.output.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
    try #require(session.output == "first")
    session.stop()
    try await Task.sleep(for: .milliseconds(30))
    #expect(session.output == "first")
    #expect(session.retryable)
    #expect(session.tokens == nil)
}

@MainActor @Test func explicitChecksAndModelChange() async throws {
    let script = Script(.test)
    let session = makeSession(script)
    session.testConnection()
    try await settle(session)
    #expect(session.config.capability == .full)
    #expect(await script.calls.count == 3)
    #expect(session.month.tokens == 15)
    session.config.model = "other"
    #expect(session.config.capability == nil)
    let basic = makeSession(Script(.textOnly))
    basic.testConnection()
    try await settle(basic)
    #expect(basic.config.capability == .conversation)
}

@MainActor @Test func failuresKeepQuestionWithoutRetry() async throws {
    for scenario in [Script.Scenario.refusal, .disconnect] {
        let script = Script(scenario)
        let session = makeSession(script)
        session.send()
        try await settle(session)
        #expect(session.problem && session.retryable)
        #expect(session.question == "test")
        #expect(await script.calls.count == 1)
        if scenario == .disconnect { #expect(session.output == "partial") }
    }
}

@MainActor @Test func defaultsNeverPersistQuestionOrKey() throws {
    let name = UUID().uuidString
    let store = try #require(UserDefaults(suiteName: name))
    defer { store.removePersistentDomain(forName: name) }
    let session = Session(defaults: store)
    #expect(!session.config.enabled && session.config.stream && session.config.style == .adaptive)
    session.keyEntry = "private"
    session.question = "sample"
    session.config.style = .technical
    let restored = Session(defaults: store)
    #expect(restored.config.style == .technical)
    #expect(restored.keyEntry.isEmpty && restored.question.isEmpty)
    var usage = MonthlyUsage()
    usage.add(12, at: .distantPast)
    usage.add(nil)
    #expect(usage.tokens == 0 && usage.missing)
}

@Test func estimatesNeedRatesAndCachedBreakdown() {
    var rates = TokenPrices(input: 2, output: 6)
    #expect(rates.estimate(inputCount: 1000, cachedCount: 100, outputCount: 100) == nil)
    rates.cached = 1
    #expect(rates.estimate(inputCount: 1000, cachedCount: 100, outputCount: 100) == 0.0025)
    #expect(rates.estimate(inputCount: 500, cachedCount: 1000, outputCount: 0) == nil)
}

@MainActor @Test func offByDefaultAndDisableCancels() async throws {
    let script = Script(.slow)
    let session = Session(defaults: nil, provider: script)
    session.question = "sample"
    session.send()
    #expect(!session.busy)
    session.config.provider = .scripted
    session.config.enabled = true
    session.send()
    try await Task.sleep(for: .milliseconds(15))
    session.config.enabled = false
    try await Task.sleep(for: .milliseconds(15))
    #expect(session.output.isEmpty)
    #expect(!session.busy && session.submitted == nil)
    #expect(await script.calls.count == 1)
}
