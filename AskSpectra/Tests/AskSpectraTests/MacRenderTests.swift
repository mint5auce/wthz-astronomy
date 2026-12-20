#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import AskSpectra

@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["SPECTRA_RENDER"] != nil))
func renderAskSpectra() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["SPECTRA_RENDER"])
    _ = NSApplication.shared
    let model = Session(defaults: nil)
    model.config.enabled = true
    let view = NSHostingView(rootView: AskSpectraView(session: model))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 500),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    defer { window.close() }
    for name in ["setup", "astra", "sample"] {
        window.appearance = NSAppearance(named: name == "setup" ? .aqua : .darkAqua)
        if name == "astra" {
            model.config.savedKey = true
            model.config.model = "gpt-6.3-astra"
        }
        if name == "sample" {
            model.config.provider = .scripted
            model.question = "How does a drift scan work?"
            model.send()
            for _ in 0..<100 where model.busy { try await Task.sleep(for: .milliseconds(70)) }
            #expect(model.output.contains("stand out"))
        }
        try await Task.sleep(for: .milliseconds(450))
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: path).appending(path: name + ".png"))
    }
}
#endif

#if os(macOS)
@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["SPECTRA_RENDER"] != nil))
func renderConversation() async throws {
    let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["SPECTRA_RENDER"]))
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let hub = AskHub(defaults: defaults, directory: root.appending(path: name))
    hub.settings.config.enabled = true
    hub.settings.config.provider = .scripted
    let selection = AskSelection(.planner, title: "Planner · Sky strip", topic: .plan,
                                 items: [AskItem("Target", "90 seconds")])
    _ = NSApplication.shared
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 616),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = .init(named: .darkAqua)
    defer { window.close() }
    hub.activate(selection)
    let background = Color(red: 14/255, green: 22/255, blue: 36/255)
    let panel = Color(red: 21/255, green: 32/255, blue: 52/255)
    for image in ["questions", "answer", "starred", "reopen", "review", "history", "favourites", "response", "field"] {
        if image == "reopen" {
            hub.panel = nil
            window.contentView = nil
            let rows = String(repeating: "| Reference interval | 30 minutes | Check the baseline for interference before comparing. |\n", count: 12)
            let turn = Exchange(question: "What do I need to check?",
                                answer: "| Parameter | Current plan | Assessment |\n| --- | --- | --- |\n" + rows + "End of assessment.",
                                label: "Planner", items: [], provider: .scripted, model: "Example",
                                tokens: nil, cost: nil, interrupted: false, sensitive: false)
            var second = turn
            second.id = UUID()
            hub.replace(with: Conversation(exchanges: [turn, second]))
            hub.activate(selection)
        }
        if image == "answer" {
            hub.send(hub.suggestions[0])
            for _ in 0..<100 where hub.engine.busy { try await Task.sleep(for: .milliseconds(70)) }
            try #require(!hub.current.exchanges.isEmpty)
        }
        if image == "starred" {
            let turn = try #require(hub.current.exchanges.first)
            hub.toggleFavourite(turn.id, in: hub.current.id)
        }
        if image == "field" {
            window.setContentSize(NSSize(width: 980, height: 138))
            window.contentView = NSHostingView(rootView: AskBar(selection, hub: hub).padding(8))
        } else if image == "review" {
            window.setContentSize(NSSize(width: 480, height: 500))
            window.contentView = NSHostingView(rootView: ContextReview(hub: hub)
                .askAppearance(background: background, row: panel))
        } else if image == "history" {
            window.contentView = NSHostingView(rootView: ChatHistory(hub: hub)
                .askAppearance(background: background, row: panel))
        } else if image == "favourites" || image == "response" {
            let favourite = try #require(hub.archive.favourites(matching: "").first)
            let path = image == "response" ? [favourite.id] : []
            window.contentView = NSHostingView(rootView: NavigationStack(path: .constant(path)) {
                FavouriteList(hub: hub, query: "").scrollContentBackground(.hidden).background(background)
            }.askAppearance(background: background, row: panel))
        } else {
            window.contentView = NSHostingView(rootView: AskPanel(hub: hub, docked: image == "reopen")
                .askAppearance(background: background, row: panel).background(panel))
        }
        let view = try #require(window.contentView)
        if image == "reopen" {
            view.layoutSubtreeIfNeeded()
            window.setContentSize(NSSize(width: 320, height: 740))
        }
        try await Task.sleep(for: .milliseconds(400))
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: root.appending(path: image + ".png"))
        if image == "reopen" {
            let scroll = try #require(view.verticalScroll)
            let document = try #require(scroll.documentView)
            #expect(abs(scroll.documentVisibleRect.maxY - document.bounds.maxY) < 20)
            let clipped = document.clipsTable
            #expect(!clipped)
            // A blank viewport can still have a scrollbar positioned at its end.
            let ink = stride(from: 100, to: bitmap.pixelsHigh - 100, by: 3).reduce(0) { total, y in
                total + stride(from: 40, to: bitmap.pixelsWide - 40, by: 3).filter {
                    (bitmap.colorAt(x: $0, y: y)?.usingColorSpace(.deviceRGB)?.redComponent ?? 0) > 0.5
                }.count
            }
            #expect(ink > 100)
        }
    }
}

private extension NSView {
    var clipsTable: Bool {
        if let scroll = self as? NSScrollView, let doc = scroll.documentView,
           doc.bounds.width > scroll.bounds.width + 1 { return true }
        return subviews.contains(where: \.clipsTable)
    }

    var verticalScroll: NSScrollView? {
        if let scroll = self as? NSScrollView { return scroll }
        return subviews.lazy.compactMap(\.verticalScroll).first
    }
}

@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["SPECTRA_RENDER"] != nil))
func escapeCollapsesFocusedQuestionWithoutLosingDraft() async throws {
    _ = NSApplication.shared
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let directory = URL.temporaryDirectory.appending(path: name)
    defer { try? FileManager.default.removeItem(at: directory) }
    let hub = AskHub(defaults: defaults, directory: directory)
    hub.settings.config.enabled = true
    hub.settings.config.provider = .scripted
    let selection = AskSelection(.planner, title: "Planner", topic: .plan)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 170),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let view = NSHostingView(rootView: AskBar(selection, hub: hub))
    window.contentView = view
    try await Task.sleep(for: .milliseconds(300))
    hub.activate(selection, edit: "My edited question")
    try await Task.sleep(for: .milliseconds(300))
    #expect(window.firstResponder is NSTextView)
    #expect(hub.expanded == .planner)
    let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "\u{1B}",
        charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
    window.sendEvent(event)
    try await Task.sleep(for: .milliseconds(300))
    #expect(hub.expanded == nil)
    #expect(hub.draft == "My edited question" && !hub.engine.busy)
}
#endif
