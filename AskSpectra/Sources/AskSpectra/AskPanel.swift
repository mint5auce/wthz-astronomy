import SwiftUI

#if os(macOS)
extension EnvironmentValues {
    @Entry var conversationBackground = Color(nsColor: .windowBackgroundColor)
    @Entry var conversationRow = Color(nsColor: .controlBackgroundColor)
}

public extension View {
    func askAppearance(background: Color, row: Color) -> some View {
        environment(\.conversationBackground, background).environment(\.conversationRow, row)
    }
}
#endif

public struct AskPanel: View {
    @Bindable private var hub: AskHub
    private let docked: Bool
    @FocusState private var editing: Bool
    @Environment(\.dismiss) private var dismiss
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @Environment(\.conversationBackground) private var background
    @Environment(\.openSettings) private var openSettings
    #else
    @State private var fullscreen = false
    #endif

    public init(hub: AskHub = .shared, docked: Bool = false) {
        self.hub = hub
        self.docked = docked
    }

    public var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 14).padding(.vertical, 12)
                #if os(iOS)
                .padding(.top, full ? 0 : 10)
                #endif
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    // Measure wrapped answers before positioning the viewport. A lazy
                    // estimate can put the bottom anchor beyond the last exchange.
                    VStack(alignment: .leading, spacing: 15) {
                        if hub.temporary {
                            Text("Temporary · Stays in memory until ended or replaced. Provider retention still applies.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if hub.current.exchanges.isEmpty {
                            if let earlier = hub.earlier, earlier.exchanges.last?.provider == hub.config.provider {
                                Button("Continue earlier conversation") { hub.replace(with: earlier) }
                                Text(earlier.title).font(.caption)
                            }
                            Text(hub.selection.title).font(.headline)
                            if hub.suggestionsEnabled {
                                Text("Choose a suggestion to edit it, then review the context before sending.")
                                    .foregroundStyle(.secondary)
                                if docked { Suggestions(hub: hub) }
                            }
                            if docked && !hub.submission.items.isEmpty {
                                VStack(alignment: .leading, spacing: 12) {
                                    ForEach(hub.submission.items) { item in
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(item.id).font(.caption).foregroundStyle(.secondary)
                                            Text(verbatim: item.value).monospacedDigit()
                                        }
                                    }
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.tint.opacity(0.07), in: .rect(cornerRadius: 12))
                            }
                        }
                        ForEach(hub.current.exchanges) { turn in
                            ExchangeView(turn: turn, toggleFavourite: hub.temporary ? nil : {
                                hub.toggleFavourite(turn.id, in: hub.current.id)
                            })
                            .overlay(alignment: .bottom) { Divider() }
                        }
                        if !hub.current.exchanges.isEmpty {
                            Button {
                                #if os(macOS)
                                openWindow(id: hub.selection.screen == .replay ? "replay" : "planner")
                                #endif
                                close()
                            } label: {
                                Label("Return to \(hub.selection.screen.rawValue)", systemImage: "arrow.turn.up.left")
                            }
                            .buttonStyle(.borderless)
                        }
                        if let pending = hub.pending {
                            Text(hub.engine.question).fontWeight(.semibold)
                            Text(pending.selection.title).font(.caption).foregroundStyle(.secondary)
                            if hub.engine.output.isEmpty { ProgressView("Waiting for answer…") }
                            else { Text(verbatim: hub.engine.output).textSelection(.enabled) }
                        }
                        if !hub.engine.message.isEmpty {
                            Text(hub.engine.message).font(.callout)
                            if hub.engine.retryable {
                                Button("Retry") { hub.send(hub.draft) }
                                    .disabled(hub.draft != hub.engine.question || hub.engine.busy)
                            }
                        }
                        if !hub.notice.isEmpty { Text(hub.notice).font(.callout).foregroundStyle(.orange) }
                        if let error = hub.archive.error { Text(error).foregroundStyle(.orange) }
                        if hub.config.warning > 0 && hub.settings.month.tokens >= hub.config.warning {
                            Label("Monthly token warning reached", systemImage: "exclamationmark.triangle")
                        }
                        if !hub.current.exchanges.isEmpty && !hub.engine.busy {
                            let count = hub.current.exchanges.compactMap(\.tokens).reduce(0, +)
                            if count > 0 { Text("\(count) reported tokens in this chat").font(.caption).foregroundStyle(.secondary) }
                            if docked { Suggestions(hub: hub) }
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(14)
                }
                .defaultScrollAnchor(hub.current.exchanges.isEmpty ? .top : .bottom, for: .initialOffset)
                .id(hub.current.id)
                .onChange(of: hub.pending != nil) { proxy.scrollTo("end", anchor: .bottom) }
                .scrollDismissesKeyboard(.interactively)
            }
            if !docked {
                Divider()
                composer.padding(12).layoutPriority(1)
            } else if hub.engine.busy {
                Divider()
                Button("Stop answer") { hub.engine.stop() }.padding()
            } else {
                Divider()
                DisclosureRow(hub: hub).padding(12)
            }
        }
        #if os(iOS)
        .background(Color(uiColor: .systemBackground))
        #else
        .background(docked ? Color.clear : background)
        #endif
        .sheet(isPresented: $hub.showHistory) { ChatHistory(hub: hub) }
        .sheet(isPresented: $hub.showReview) { ContextReview(hub: hub) }
        .onChange(of: hub.focus) { editing = !docked && !hub.draft.isEmpty }
        #if os(iOS)
        .fullScreenCover(isPresented: $fullscreen) { AskPanel(hub: hub).environment(\.askFullscreen, true) }
        #endif
    }

    #if os(iOS)
    @Environment(\.askFullscreen) private var full
    #endif

    private var header: some View {
        HStack(spacing: 12) {
            Text(hub.temporary ? "Temporary" : "Ask Spectra").font(.headline).lineLimit(1)
            Spacer()
            Button { hub.showHistory = true } label: { Image(systemName: "clock.arrow.circlepath") }
                .accessibilityLabel("Conversation history").accessibilityIdentifier("ask.history")
                .help("Conversation history and favourites")
            Menu {
                Button("New conversation") { hub.replace() }
                if hub.temporary {
                    Button("End temporary conversation") { hub.replace(); close() }
                } else {
                    Button("Temporary conversation") { hub.replace(temporary: true) }
                }
                Button("Ask Spectra settings…") {
                    #if os(macOS)
                    hub.showSetup = true
                    openSettings()
                    #else
                    hub.panel = nil
                    hub.showSetup = true
                    #endif
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .fixedSize().accessibilityLabel("Conversation options")
            #if os(macOS)
            Button {
                if hub.detached { hub.detached = false; dismiss() }
                else { hub.detached = true; openWindow(id: "ask") }
            } label: { Image(systemName: hub.detached ? "rectangle.righthalf.inset.filled" : "macwindow.badge.plus") }
            .accessibilityLabel(hub.detached ? "Attach to Spectra" : "Detach conversation")
            .help(hub.detached ? "Attach to Spectra" : "Detach conversation")
            #else
            Button {
                if full { dismiss() } else { fullscreen = true }
            } label: { Image(systemName: full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") }
            .accessibilityLabel(full ? "Return to sheet" : "Full screen")
            #endif
            Button { close() } label: { Image(systemName: "xmark") }
                .accessibilityLabel("Close Ask Spectra")
        }
        .buttonStyle(.borderless)
    }

    private func close() {
        hub.panel = nil
        hub.expanded = nil
        #if os(macOS)
        if hub.detached { hub.detached = false; dismiss() }
        #endif
    }

    private var composer: some View {
        VStack(spacing: 8) {
            DisclosureRow(hub: hub)
            HStack(alignment: .bottom) {
                TextField("Ask Spectra anything about your observation…", text: $hub.draft, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(2...4).focused($editing)
                    .accessibilityIdentifier("ask.chat.question")
                    .disabled(hub.engine.busy)
                if hub.engine.busy {
                    Button("Stop") { hub.engine.stop() }.buttonStyle(.bordered)
                } else {
                    Button {
                        editing = false
                        hub.send(hub.draft)
                    } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Send question").accessibilityIdentifier("ask.chat.send")
                    .disabled(hub.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(10)
            .background(.tint.opacity(0.09), in: .rect(cornerRadius: 14))
            if hub.suggestionsEnabled && !editing && hub.draft.isEmpty && hub.current.exchanges.isEmpty && !hub.engine.busy {
                ViewThatFits(in: .vertical) {
                    Suggestions(hub: hub).fixedSize(horizontal: false, vertical: true)
                    ScrollView { Suggestions(hub: hub) }.frame(maxHeight: 155)
                }
            }
        }
    }
}

#if os(iOS)
private extension EnvironmentValues {
    @Entry var askFullscreen = false
}
#endif

struct ContextReview: View {
    @Bindable var hub: AskHub
    #if os(macOS)
    @Environment(\.conversationBackground) private var background
    @Environment(\.conversationRow) private var row
    #endif
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section("Destination") {
                        Text(hub.destination).font(.headline)
                        if hub.config.provider == .openAI { Text(OpenAI.endpoint.absoluteString) }
                        else { Text("Scripted replies stay on this device.") }
                        if !hub.notice.isEmpty { Text(hub.notice).foregroundStyle(.orange) }
                    }
                    Section("Selection · \(hub.selection.title)") {
                        ForEach(hub.contextItems) { item in toggle(item) }
                        if hub.contextItems.isEmpty { Text("No selected data") }
                    }
                    if !hub.previous.isEmpty {
                        Section {
                            DisclosureGroup(hub.previous.filter(hub.included).inclusionSummary) {
                                ForEach(hub.previous) { item in toggle(item) }
                            }
                        }
                    }
                    Section("Question") {
                        if !hub.draft.isEmpty { Text(verbatim: hub.draft) }
                        Text("\(hub.config.style.rawValue) · \(hub.config.length.rawValue)")
                        if !hub.config.personal.isEmpty {
                            Toggle(isOn: $hub.includePreferences) {
                                VStack(alignment: .leading) {
                                    Text("Personal instructions").fontWeight(.medium)
                                    Text(verbatim: hub.config.personal)
                                }
                            }
                        }
                        Toggle("Keep this exchange out of follow-ups", isOn: $hub.privateTurn)
                        Text("Location, notes and private exchanges require permission each time. Labels and file identifiers stay on this device. Leave credentials out of questions and notes.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                #if os(macOS)
                .listRowBackground(row)
                #endif
            }
            .formStyle(.grouped)
            #if os(macOS)
            .scrollContentBackground(.hidden)
            .background(background)
            #endif
            .navigationTitle("Review context")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(width: 480, height: 500)
        .presentationBackground(background)
        #endif
    }

    private func toggle(_ item: AskItem) -> some View {
        Toggle(isOn: Binding(get: { hub.included(item) }, set: { hub.include(item, $0) })) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.sensitive ? "\(item.id) · This question only" : item.id).fontWeight(.medium)
                Text(verbatim: item.value).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct ExchangeView: View {
    let turn: Exchange
    let toggleFavourite: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                Text(verbatim: turn.question).fontWeight(.semibold).textSelection(.enabled)
                DisclosureGroup(turn.label) {
                    ForEach(turn.items) { item in Text(verbatim: item.text).frame(maxWidth: .infinity, alignment: .leading) }
                }.font(.caption).foregroundStyle(.secondary)
                if !turn.answer.isEmpty {
                    AnswerText(text: turn.answer).textSelection(.enabled).accessibilityIdentifier("ask.chat.answer")
                }
                if turn.interrupted { Text("Interrupted").font(.caption) }
            }
            HStack {
                Group {
                    Text(turn.model)
                    if let tokens = turn.tokens { Text("· \(tokens) tokens") }
                    if let cost = turn.cost { Text(cost.formatted(.currency(code: "GBP").precision(.fractionLength(2...6)))) }
                }.font(.caption).foregroundStyle(.secondary)
                if let toggleFavourite, turn.canFavourite {
                    Spacer(minLength: 4)
                    FavouriteButton(selected: turn.favouritedAt != nil, action: toggleFavourite)
                }
            }
            .frame(minHeight: 44)
        }
    }
}

private struct FavouriteButton: View {
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let label = selected ? "Remove from Favourites" : "Add to Favourites"
        Button(action: action) {
            Image(systemName: selected ? "star.fill" : "star")
                .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                #if os(iOS)
                .frame(minWidth: 44, minHeight: 44)
                #else
                .frame(minWidth: 24, minHeight: 24)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("ask.favourite")
        .accessibilityLabel(label)
        .help(label)
    }
}

/// Format text only. A provider cannot inject control links or load remote images.
private struct AnswerText: View {
    let text: String

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines.indices, id: \.self) { index in
                let line = lines[index]
                if line.hasPrefix("|") {
                    if index == 0 || !lines[index - 1].hasPrefix("|") {
                        table(lines[index...].prefix { $0.hasPrefix("|") })
                    }
                } else if line.hasPrefix("#") {
                    Text(String(line.drop(while: { $0 == "#" || $0 == " " }))).font(.headline)
                } else {
                    Text(inline(line.hasPrefix("- ") ? "• " + line.dropFirst(2) : line))
                }
            }
        }
    }

    @ViewBuilder private func table(_ lines: ArraySlice<String>) -> some View {
        let rows = lines.map { line in
            line.dropFirst().dropLast(line.hasSuffix("|") ? 1 : 0)
                .split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
        }.filter { !$0.allSatisfy { $0.contains("---") && $0.allSatisfy { "-: ".contains($0) } } }
        let columns = rows.map(\.count).max() ?? 0
        let content = VStack(alignment: .leading, spacing: 6) {
            ForEach(rows.indices, id: \.self) { i in
                if i > 0 { Divider() }
                HStack(alignment: .top, spacing: 8) {
                    ForEach(0..<columns, id: \.self) { j in
                        Text(inline(j < rows[i].count ? rows[i][j] : ""))
                            .fontWeight(i == 0 ? .semibold : .regular)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }.font(.callout).padding(6)
        if columns > 3 {
            ViewThatFits(in: .horizontal) {
                content.frame(minWidth: CGFloat(columns * 105))
                VStack(alignment: .leading) {
                    Label("Scroll for more columns", systemImage: "arrow.left.and.right")
                        .font(.caption).foregroundStyle(.secondary)
                    ScrollView(.horizontal) {
                        content.frame(width: CGFloat(columns * 125)).padding(.bottom, 8)
                    }.scrollIndicators(.visible)
                }
            }
        } else {
            content
        }
    }

    private func inline(_ text: String) -> AttributedString {
        var value = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        value.link = nil
        return value
    }
}
