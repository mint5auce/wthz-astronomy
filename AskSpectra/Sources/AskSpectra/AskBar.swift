import SwiftUI

private let placeholder = "Ask Spectra anything about your observation…"

public struct AskBar: View {
    private let selection: AskSelection
    private let hub: AskHub
    @State private var dismissed = false
    @Environment(\.scenePhase) private var phase
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @FocusState private var editing: Bool
    @State private var compact = false
    #endif

    public init(_ selection: AskSelection, hub: AskHub = .shared) {
        self.selection = selection
        self.hub = hub
    }

    public var body: some View {
        VStack(spacing: 6) {
            if hub.showInvitation {
                invitation
            } else if hub.available {
                #if os(macOS)
                if hub.showsField(on: selection.screen) {
                    field
                } else {
                    collapsedEntry
                }
                #else
                field
                #endif
            }
        }
        #if os(macOS)
        .padding(.top, hub.available || hub.showInvitation ? 5 : 0)
        .onGeometryChange(for: Bool.self) { $0.size.width < 690 } action: { compact = $0 }
        .onExitCommand {
            if hub.expanded == selection.screen {
                editing = false
                hub.expanded = nil
            }
        }
        #endif
        .onChange(of: hub.available, initial: true) { hub.observe(selection) }
        .task(id: selection) {
            // Let continuous edits settle before logging an intentional selection.
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            hub.observe(selection)
        }
        .onChange(of: selection, initial: true) {
            if hub.available && hub.selection.screen == selection.screen { hub.select(selection) }
        }
        .onChange(of: phase) { if phase == .active { hub.prune() } }
        .alert("Ask Spectra", isPresented: $dismissed) {
            Button("OK") {}
        } message: {
            #if os(macOS)
            Text("You can set up Ask Spectra at any time in Settings → Ask Spectra.")
            #else
            Text("You can set up Ask Spectra at any time in Planner → Settings → Ask Spectra.")
            #endif
        }
        #if os(iOS)
        .sheet(isPresented: Binding(get: { hub.panel == selection.screen }, set: {
            if !$0 && hub.panel == selection.screen { hub.panel = nil }
        })) {
            AskPanel(hub: hub)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationDragIndicator(.visible)
        }
        #endif
    }

    private var invitation: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(.tint)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { invitationText }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 2) { invitationText }
            }
            Spacer(minLength: 0)
            Button("Set up") {
                hub.showSetup = true
                #if os(macOS)
                openSettings()
                #endif
            }
            .fontWeight(.semibold)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityIdentifier("ask.setup")
            Button {
                hub.invitationDismissed = true
                dismissed = true
            } label: { Image(systemName: "xmark").padding(5).contentShape(Rectangle()) }
                .foregroundStyle(.secondary)
                .accessibilityLabel("Dismiss Ask Spectra")
                .accessibilityIdentifier("ask.dismiss")
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(.tint.opacity(0.075), in: .rect(cornerRadius: 12))
    }

    @ViewBuilder private var invitationText: some View {
        Text("Ask Spectra").fontWeight(.semibold)
        Text("Get A.I. help with your observations").foregroundStyle(.secondary).font(.subheadline)
    }

    private func open(history: Bool = false) {
        hub.activate(selection)
        hub.showHistory = history
        #if os(macOS)
        if hub.detached { openWindow(id: "ask") }
        #endif
    }

    #if os(macOS)
    private var subject: some View {
        // Keep a precise value such as the pinned frequency intact even
        // when the context button takes some of the space in a wide bar.
        ViewThatFits(in: .horizontal) {
            if !compact, selection.compactTitle != nil {
                Text(verbatim: selection.title).fixedSize()
            }
            Text(verbatim: selection.compactTitle ?? selection.title)
        }
            .lineLimit(1).truncationMode(.middle).monospacedDigit()
            .font(.callout).foregroundStyle(Color.primary.opacity(0.78))
            .help(selection.title)
            .accessibilityLabel("Question subject")
            .accessibilityValue(selection.title)
            .accessibilityIdentifier("ask.subject")
    }

    private var collapsedEntry: some View {
        HStack(spacing: 10) {
            Button {
                hub.barCollapsed = false
                expandField()
                editing = true
            } label: {
                Label("Ask Spectra", systemImage: "sparkles").fontWeight(.medium)
                Image(systemName: "chevron.down").imageScale(.small)
            }.accessibilityLabel("Show Ask Spectra field").accessibilityIdentifier("ask.expand")
            subject
            Spacer(minLength: 0)
            if !hub.draft.isEmpty {
                Text("Draft").foregroundStyle(.secondary)
            }
        }.font(.callout).buttonStyle(.borderless).frame(minHeight: 20)
    }

    private var reviewButton: some View {
        Button {
            open()
            hub.showReview = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "checklist")
                if !compact {
                    Text("\(hub.destination) · Review context").font(.callout).lineLimit(1)
                }
            }
        }.fixedSize().accessibilityIdentifier("ask.review")
            .accessibilityLabel("Review context")
            .accessibilityValue(hub.destination)
            .help("Review what will be shared · " + hub.destination)
    }
    #endif

    private var field: some View {
        @Bindable var hub = hub
        return HStack(spacing: 10) {
            Button { open() } label: {
                #if os(macOS)
                if compact { Image(systemName: "sparkles") }
                else { Label("Ask Spectra", systemImage: "sparkles").fontWeight(.semibold).fixedSize() }
                #else
                Image(systemName: "sparkles").font(.title3)
                #endif
            }.accessibilityLabel("Open Ask Spectra")
                .help("Open the Ask Spectra conversation")
            #if os(macOS)
            TextField(compact ? "Ask a question…" : placeholder, text: $hub.draft)
                .textFieldStyle(.plain)
                .frame(minWidth: 105)
                .disabled(hub.engine.busy)
                .focused($editing)
                .onChange(of: hub.focus, initial: true) {
                    if hub.expanded == selection.screen && !hub.detached && !hub.draft.isEmpty { editing = true }
                }
                .onChange(of: hub.expanded) { if hub.expanded == nil { editing = false } }
                .onKeyPress(.escape) {
                    editing = false
                    hub.expanded = nil
                    return .handled
                }
                .onChange(of: editing) { if editing { expandField() } }
                .simultaneousGesture(TapGesture().onEnded { expandField() })
                .onSubmit {
                    if hub.expanded == selection.screen && hub.selection == selection && !hub.draft.isEmpty {
                        open()
                        hub.send(hub.draft)
                    } else { open() }
                }
                .accessibilityIdentifier("ask.bar")
            let reviewing = hub.expanded == selection.screen && hub.panel != selection.screen
            subject.frame(maxWidth: compact ? 155 : reviewing ? 310 : 340, alignment: .trailing)
            if reviewing { reviewButton }
            #else
            Button { open() } label: {
                Text(hub.draft.isEmpty ? placeholder : hub.draft)
                    .foregroundStyle(hub.draft.isEmpty ? .secondary : .primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.accessibilityIdentifier("ask.bar")
            #endif
            Menu {
                ForEach(selection.actions, id: \.self) { topic in
                    Button(topic.action) { open(); hub.ask(topic, about: selection) }
                }
                #if os(macOS)
                if hub.suggestionsEnabled && hub.selection == selection && !hub.engine.busy {
                    Divider()
                    ForEach(hub.suggestions, id: \.self) { question in
                        Button(question) { open(); hub.prefill(question) }
                    }
                }
                #endif
            } label: { Image(systemName: "ellipsis.circle") }
            .fixedSize()
            .accessibilityLabel("Ask about the selection")
            Button { open(history: true) } label: { Image(systemName: "clock.arrow.circlepath") }
                .accessibilityLabel("Conversation history")
                .help("Conversation history and favourites")
            Button {
                #if os(macOS)
                if hub.draft.isEmpty {
                    open()
                } else if hub.expanded == selection.screen && hub.selection == selection {
                    open()
                    hub.send(hub.draft)
                } else {
                    expandField()
                    editing = true
                }
                #else
                open()
                #endif
            } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title2)
            }
            .accessibilityLabel(controlLabel)
            .help(controlLabel)
            #if os(macOS)
            Button {
                editing = false
                hub.collapseBar(on: selection.screen)
            } label: { Image(systemName: "chevron.up").imageScale(.small) }
                .help("Collapse Ask Spectra and keep the draft")
                .accessibilityLabel("Collapse Ask Spectra")
                .accessibilityIdentifier("ask.collapse")
            #endif
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        #if os(macOS)
        .frame(minHeight: 30)
        .background(.tint.opacity(0.08), in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(.tint.opacity(0.36)) }
        #else
        .frame(minHeight: 34)
        .padding(.vertical, 2)
        .background(.tint.opacity(0.16), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).stroke(.tint.opacity(0.52)) }
        #endif
    }

    private func expandField() {
        hub.select(selection)
        hub.expanded = selection.screen
    }

    private var controlLabel: String {
        #if os(macOS)
        if hub.draft.isEmpty { return "Open conversation and suggestions" }
        if hub.expanded == selection.screen { return "Send question" }
        #endif
        return "Ask Spectra"
    }

}

struct Suggestions: View {
    let hub: AskHub

    var body: some View {
        if hub.suggestionsEnabled && !hub.engine.busy {
            VStack(spacing: 5) {
                ForEach(hub.suggestions, id: \.self) { question in
                    Button {
                        hub.prefill(question)
                    } label: {
                        Text(question).font(.callout).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 7).padding(.horizontal, 10)
                            .background(.tint.opacity(0.09), in: .rect(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Fills the question field for review and editing")
                    .help("Edit this question before sending")
                }
            }
        }
    }
}

struct DisclosureRow: View {
    let hub: AskHub

    var body: some View {
        let snapshot = hub.submission
        let labels = snapshot.items.map(\.id) + (snapshot.history.isEmpty ? [] : [snapshot.history.inclusionSummary]) +
            (hub.config.personal.isEmpty || !hub.includePreferences ? [] : ["Personal instructions"])
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                if let edit = hub.selection.intervalEdit {
                    Label(edit.rawValue, systemImage: "checkmark.circle").foregroundStyle(.tint)
                }
                Text(hub.config.provider == .scripted ? "Local sample · No data sent" :
                        "\(hub.destination) · \(labels.isEmpty ? "Question only" : labels.joined(separator: ", "))")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button { hub.showReview = true } label: {
                Label("Review context", systemImage: "checklist").font(.callout.weight(.semibold))
            }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityIdentifier("ask.review")
        }
        .font(.caption)
    }
}

public extension View {
    /// Attach only to native controls, never to model-supplied links.
    func askAbout(_ topic: AskTopic, selection: AskSelection) -> some View {
        modifier(AskContextAction(topic: topic, selection: selection))
    }
}

private struct AskContextAction: ViewModifier {
    let topic: AskTopic
    let selection: AskSelection
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    func body(content: Content) -> some View {
        content.contextMenu {
            if AskHub.shared.available && selection.actions.contains(topic) {
                Button(topic.action, systemImage: "sparkles") {
                    AskHub.shared.ask(topic, about: selection)
                    #if os(macOS)
                    if AskHub.shared.detached { openWindow(id: "ask") }
                    #endif
                }
            }
        }
    }
}
