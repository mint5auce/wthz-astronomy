import Foundation
import Testing
@testable import AskSpectra

private actor Observer: AnswerProvider {
    var requests: [Question] = []
    func answer(_ question: Question, step: Int, receive: @escaping Delta) async throws -> Reply {
        requests.append(question)
        await receive("A measured result")
        try await Task.sleep(for: .milliseconds(10))
        await receive(" is different from a prediction.")
        return Reply(tokens: 25)
    }
}

@MainActor
private struct FixtureStore {
    let name = UUID().uuidString
    let defaults: UserDefaults
    let url: URL
    let provider = Observer()
    let hub: AskHub

    init() throws {
        defaults = try #require(UserDefaults(suiteName: name))
        url = URL.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
        hub = AskHub(defaults: defaults, directory: url, provider: provider)
    }

    func enable() {
        hub.settings.config.enabled = true
        hub.settings.config.savedKey = true
        hub.settings.config.model = "gpt-6.3-astra"
    }

    func clean() {
        defaults.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: url)
    }

    func replay(_ frequency: String, id: String = "digest") -> AskSelection {
        AskSelection(.replay, title: "Replay · local title · \(frequency)", topic: .velocity,
                     items: [AskItem("Marker", frequency), AskItem("Personal notes", "Hidden sample", sensitive: true),
                             AskItem("Location", "secret location", sensitive: true)], links: [id])
    }
}

#if os(macOS)
@MainActor @Test func collapsingTheBarKeepsDraftAndNeverStrandsADockedConversation() throws {
    let store = try FixtureStore()
    defer { store.clean() }
    store.enable()
    let hub = store.hub
    let selection = store.replay("1420.3711 MHz")
    #expect(hub.showsField(on: .replay))
    hub.activate(selection, edit: "My unsent question")
    hub.collapseBar(on: .replay)
    #expect(hub.panel == nil && hub.expanded == nil && !hub.showsField(on: .replay))
    #expect(hub.draft == "My unsent question")
    let restored = AskHub(defaults: store.defaults, directory: store.url, provider: store.provider)
    #expect(!restored.showsField(on: .planner))
    hub.activate(selection)
    hub.expanded = nil // Escape ends editing while the conversation remains open.
    #expect(hub.showsField(on: .replay) && !hub.showsField(on: .station))
    hub.prefill("Why is the line shifted?")
    #expect(hub.expanded == .replay && hub.pending == nil)
    hub.detached = true
    hub.collapseBar(on: .replay)
    #expect(hub.panel == .replay && !hub.showsField(on: .replay))
    #expect(hub.draft == "Why is the line shifted?")
}
#endif

@MainActor @Test func expandedFieldFollowsStationWithoutOpeningSidebar() throws {
    let store = try FixtureStore()
    defer { store.clean() }
    store.enable()
    let hub = store.hub
    hub.expanded = .planner
    hub.draft = "My question"
    hub.navigate(to: AskSelection(.station, title: "Idle", topic: .station))
    #expect(hub.expanded == .station)
    #expect(hub.panel == nil)
    #expect(hub.draft == "My question")
    hub.expanded = nil
    hub.navigate(to: AskSelection(.planner, title: "Planner", topic: .plan))
    #expect(hub.expanded == nil)
}

@MainActor @Test func choosingSuggestionPreservesReviewUntilExplicitSend() async throws {
    let store = try FixtureStore()
    defer { store.clean() }
    store.enable()
    let hub = store.hub
    let replay = store.replay("1420.33")
    hub.activate(replay)
    hub.include(replay.items[0], false)
    hub.include(replay.items[1], true)
    let question = hub.suggestions[0]
    hub.prefill(question)
    #expect(hub.draft == question && hub.pending == nil && !hub.engine.busy)
    #expect(hub.submission.items == [replay.items[1]])
    #expect(await store.provider.requests.isEmpty)
    hub.draft += " Please explain."
    hub.send(hub.draft)
    try await settle(hub.engine)
    #expect(await store.provider.requests.map(\.text) == [question + " Please explain."])
    #expect(hub.previous.filter(hub.included).inclusionSummary == "0 previous exchanges included")
    hub.include(try #require(hub.previous.first), true)
    #expect(hub.submission.history.inclusionSummary == "1 previous exchange included")
}

@Test func stationSuggestionsRequireAKnownControl() {
    let recent = [Activity(topic: .interval, date: .now)]
    let status = AskSelection(.station, title: "Idle", topic: .station, stationPrompt: .idle)
    let questions = status.suggestions(recent: recent, answered: [])
    #expect(questions.count == 3 && questions[0].contains("idle station"))
    let recording = AskSelection(.station, title: "Recording", topic: .station, stationPrompt: .recording)
    #expect(recording.suggestions(recent: recent, answered: [])[0].contains("being saved"))
    #expect(!status.actions.contains(.equipment))
    #expect(!questions.joined().contains("reference"))
    let warning = AskSelection(.station, title: "Problem", topic: .warning, setting: .duration)
    let diagnostics = warning.suggestions(recent: recent, answered: [])
    #expect(diagnostics[0].contains("warning"))
    #expect(diagnostics[1].contains("scan duration"))
    #expect(warning.actions.contains(.equipment))
    #expect(warning.question(for: .equipment) == diagnostics[1])
}

@Test func replaySuggestionsReflectEditsAndKeepPinnedVelocityFirst() {
    let changed = AskSelection(.replay, title: "Replay", topic: .interval, intervalEdit: .both)
    #expect(changed.suggestions(recent: [], answered: [])[0].contains("new target and reference"))
    let pinned = AskSelection(.replay, title: "Replay", topic: .velocity, intervalEdit: .both)
    #expect(pinned.suggestions(recent: [], answered: [])[0].contains("velocity"))
    #expect(pinned.question(for: .interval) == changed.question(for: .interval))
}

@MainActor @Test func dismissalAndDisabledActivity() async throws {
    let store = try FixtureStore()
    defer { store.clean() }
    let hub = store.hub
    #expect(hub.showInvitation)
    hub.invitationDismissed = true
    let reopened = AskHub(defaults: store.defaults, directory: store.url)
    #expect(!reopened.showInvitation)
    let marker = store.replay("1420.33")
    hub.observe(marker)
    #expect(hub.archive.recent.isEmpty)
    store.enable()
    hub.observe(marker)
    hub.observe(marker)
    hub.ask(.velocity, about: marker)
    #expect(hub.draft == AskTopic.velocity.questions.first)
    #expect(hub.archive.recent.count == 1)
    let before = hub.suggestions
    hub.draft = "A deliberate edit"
    #expect(before.count == 3 && Set(before).count == 3 && hub.suggestions == before)
    hub.select(AskSelection(.replay, title: "Interval", topic: .interval))
    #expect(hub.suggestions != before)
    #expect(await store.provider.requests.isEmpty)
    hub.invitationDismissed = false
    hub.settings.config.enabled = false
    #expect(!hub.showInvitation && hub.panel == nil)
    hub.observe(store.replay("1420.4"))
    #expect(hub.archive.recent.count == 1)
}

@MainActor @Test func frozenContextAndSingleUseConsent() async throws {
    let store = try FixtureStore()
    defer { store.clean() }
    store.enable()
    let hub = store.hub
    let marker = store.replay("1420.33")
    hub.activate(marker)
    hub.include(marker.items[1], true)
    hub.include(marker.items[0], false)
    hub.send("Explain this feature")
    hub.select(store.replay("1420.43"))
    try await settle(hub.engine)
    let turn = try #require(hub.current.exchanges.first)
    #expect(turn.label.contains("1420.33") && turn.sensitive)
    let first = try #require(await store.provider.requests.first)
    let context = try #require(first.context)
    #expect(context.contains("Hidden sample"))
    #expect(!context.contains("secret location") && !context.contains("1420.33") && !context.contains("local title"))
    #expect(!context.contains("digest"))
    #expect(hub.consent.isEmpty)
    hub.send("What about this one?")
    try await settle(hub.engine)
    let follow = try #require(await store.provider.requests.last?.context)
    #expect(follow.contains("1420.43") && !follow.contains("Hidden sample"))
    #expect(!follow.contains("Explain this feature") && !follow.contains("A measured result"))
    #expect(hub.settings.month.tokens == 50)
    hub.include(marker.items[2], true)
    hub.select(marker)
    #expect(hub.consent.isEmpty)
    hub.send("api_key: dummyCredential")
    #expect(!hub.engine.busy && !hub.notice.isEmpty)
    #expect(await store.provider.requests.count == 2)
}

@MainActor @Test func temporarySessionDoesNotWriteTranscriptsOrActivities() async throws {
    let store = try FixtureStore()
    defer { store.clean() }
    store.enable()
    let hub = store.hub
    hub.replace(temporary: true)
    hub.activate(store.replay("1420.33"))
    hub.observe(hub.selection)
    hub.send("unique temporary sample")
    hub.panel = nil
    hub.detached = true
    try await settle(hub.engine)
    hub.activate(AskSelection(.planner, title: "Planner", topic: .plan))
    #expect(hub.current.exchanges.count == 1 && hub.temporary)
    let turn = try #require(hub.current.exchanges.first)
    hub.toggleFavourite(turn.id, in: hub.current.id)
    #expect(hub.current.exchanges.first?.favouritedAt == nil)
    #expect(hub.archive.recent.isEmpty && hub.archive.saved.isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: store.url.path).isEmpty)
    let fresh = AskHub(defaults: store.defaults, directory: store.url)
    #expect(fresh.current.exchanges.isEmpty && fresh.archive.saved.isEmpty && fresh.settings.month.tokens == 25)
    hub.replace()
    #expect(hub.current.exchanges.isEmpty && hub.engine.output.isEmpty && hub.engine.submitted == nil)
}

@MainActor @Test func favouritesArePerResponseAndSurviveRelaunch() async throws {
    let store = try FixtureStore()
    defer { store.clean() }
    store.enable()
    let hub = store.hub
    hub.send("First window")
    try await settle(hub.engine)
    hub.send("Check the baseline")
    try await settle(hub.engine)
    var chat = hub.current
    chat.title = "Calibration"
    chat.pinned = true
    hub.update(chat)
    let first = try #require(chat.exchanges.first)
    let second = try #require(chat.exchanges.last)
    // An unmarked chat has the original JSON format.
    let original = try JSONEncoder().encode(chat)
    #expect(!String(decoding: original, as: UTF8.self).contains("favouritedAt"))
    #expect(try JSONDecoder().decode(Conversation.self, from: original) == chat)
    let before = hub.submission.context
    hub.draft = "Next question"
    hub.toggleFavourite(second.id, in: chat.id)
    #expect(hub.archive.favourites(matching: "first window").isEmpty)
    #expect(hub.archive.favourites(matching: "BASELINE").map(\.turn.id) == [second.id])
    #expect(hub.archive.favourites(matching: "measured result").map(\.turn.id) == [second.id])
    #expect(hub.current.exchanges.last?.favouritedAt != nil)
    #expect(hub.current.exchanges.first?.favouritedAt == nil)
    #expect(hub.current.updated == chat.updated && hub.current.pinned)
    #expect(hub.submission.context == before && hub.draft == "Next question")
    #expect(await store.provider.requests.count == 2)
    hub.toggleFavourite(first.id, in: chat.id)
    hub.send(hub.draft)
    try await settle(hub.engine)

    let restored = AskHub(defaults: store.defaults, directory: store.url)
    let matches = restored.archive.favourites(matching: "calibration")
    #expect(matches.map(\.turn.id) == [first.id, second.id])
    let active = restored.current
    restored.toggleFavourite(second.id, in: chat.id)
    #expect(restored.current == active)
    let saved = ConversationArchive(directory: store.url)
    #expect(saved.favourites(matching: "").map(\.turn.id) == [first.id])
    #expect(saved.saved.first?.exchanges.count == 3)
    restored.delete(chat.id)
    #expect(restored.archive.favourites(matching: "").isEmpty)
}

@MainActor @Test func favouritesRespectTemporaryFollowUpsAndExpiry() async throws {
    let store = try FixtureStore()
    defer { store.clean() }
    store.enable()
    let hub = store.hub
    hub.send("Keep this answer")
    try await settle(hub.engine)
    let chat = hub.current
    let first = try #require(chat.exchanges.first)
    hub.historyEnabled = false
    hub.replace(with: chat)
    hub.send("In memory only")
    try await settle(hub.engine)
    let last = try #require(hub.current.exchanges.last)
    hub.toggleFavourite(last.id, in: chat.id)
    #expect(hub.archive.favourites(matching: "").isEmpty)
    hub.toggleFavourite(first.id, in: chat.id)
    let saved = ConversationArchive(directory: store.url)
    #expect(saved.favourites(matching: "").map(\.turn.id) == [first.id])
    #expect(saved.saved.first?.exchanges.count == 1)
    saved.prune(activityDays: 30, historyDays: 7, now: chat.updated.addingTimeInterval(8 * 86400))
    #expect(saved.favourites(matching: "").isEmpty)
    #expect(ConversationArchive(directory: store.url).saved.isEmpty)
}

@MainActor @Test func searchableExportableHistoryAndVerifiedLinks() async throws {
    let store = try FixtureStore()
    defer { store.clean() }
    store.enable()
    let hub = store.hub
    hub.activate(store.replay("1420.33"))
    for index in 0...5 {
        hub.send("Question \(index)")
        try await settle(hub.engine)
    }
    #expect(hub.previous.count == 4)
    #expect(hub.previous.first?.id == "Earlier discussion")
    let restored = AskHub(defaults: store.defaults, directory: store.url)
    var chat = try #require(restored.archive.saved.first)
    #expect(chat.matches("measured result") && chat.matches("QUESTION 4"))
    #expect(hub.submission.history.inclusionSummary == "3 previous exchanges and summary included")
    chat.title = "Calibration"
    chat.pinned = true
    restored.update(chat)
    restored.activate(store.replay("1420.33", id: "different digest"))
    #expect(restored.earlier == nil)
    restored.activate(store.replay("1420.38"))
    #expect(restored.earlier?.title == "Calibration" && restored.earlier?.pinned == true)
    let markdown = try ChatExport(chat, pdf: false).data
    #expect(String(decoding: markdown, as: UTF8.self).contains("Question 5"))
    let pdf = try ChatExport(chat, pdf: true).data
    #expect(pdf.starts(with: Data("%PDF".utf8)))
    restored.delete(chat.id)
    #expect(ConversationArchive(directory: store.url).saved.isEmpty)
}

@MainActor @Test func activityRetentionAcrossRelaunch() throws {
    let store = try FixtureStore()
    defer { store.clean() }
    let archive = store.hub.archive
    let now = Date()
    for i in 0...110 { archive.record(.plan, days: 30, now: now.addingTimeInterval(Double(i))) }
    #expect(archive.recent.count == 100)
    let restored = ConversationArchive(directory: store.url)
    #expect(restored.recent.count == 100)
    restored.prune(activityDays: 30, historyDays: 0, now: now.addingTimeInterval(31 * 86400))
    #expect(restored.recent.isEmpty)
    restored.save(Conversation(updated: now))
    restored.prune(activityDays: 7, historyDays: 7, now: now.addingTimeInterval(8 * 86400))
    #expect(restored.saved.isEmpty)
}

@MainActor @Test func providerPayloadExcludesLocalFieldsAndRevokedContext() async throws {
    let store = try FixtureStore()
    defer { store.clean() }
    store.enable()
    let hub = store.hub
    hub.settings.config.personal = "Personal preference"
    let marker = store.replay("1420.33", id: "opaque-recording-link")
    hub.activate(marker)
    hub.include(marker.items[1], true)
    hub.select(store.replay("1420.42", id: "opaque-recording-link"))
    hub.includePreferences = false
    hub.send("Which frame?")
    try await settle(hub.engine)
    let sent = try #require(await store.provider.requests.first)
    let bytes = try #require(OpenAI(key: "synthetic").request(for: sent).httpBody)
    let body = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    let content = try #require(body["input"] as? String)
    #expect(body["store"] as? Bool == false)
    #expect(content.contains("1420.42") && content.contains("Which frame?"))
    for value in ["1420.33", "Personal preference", "Hidden sample", "secret location", "local title", "opaque-recording-link"] {
        #expect(!content.contains(value))
    }
    hub.settings.config.provider = .scripted
    #expect(hub.current.exchanges.isEmpty)
    let chat = try #require(hub.archive.saved.first)
    hub.replace(with: chat)
    #expect(hub.submission.history.isEmpty)
    let transfer = try #require(hub.previous.first)
    hub.include(transfer, true)
    #expect(hub.submission.history.count == 1 && hub.submission.sensitive)
}

@MainActor @Test func stoppedQuestionDoesNotRepeatConsentOrRetryAutomatically() async throws {
    let store = try FixtureStore()
    defer { store.clean() }
    store.enable()
    let hub = store.hub
    let marker = store.replay("1420.33")
    hub.activate(marker)
    hub.include(marker.items[1], true)
    hub.send("Keep my question")
    hub.engine.stop()
    #expect(hub.pending == nil && hub.draft == "Keep my question")
    #expect(hub.current.exchanges.last?.interrupted == true)
    let stopped = try #require(hub.current.exchanges.last)
    hub.toggleFavourite(stopped.id, in: hub.current.id)
    #expect(hub.archive.favourites(matching: "").isEmpty)
    #expect(!hub.submission.context.contains("Hidden sample"))
    hub.send(hub.draft)
    try await settle(hub.engine)
    let requests = await store.provider.requests
    #expect(requests.count == 1)
    #expect(requests.first?.context?.contains("Hidden sample") == false)
    hub.clearChats()
    #expect(hub.archive.saved.isEmpty)
}
