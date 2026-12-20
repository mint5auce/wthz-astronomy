import CoreText
import SwiftUI
import UniformTypeIdentifiers

struct ChatExport: FileDocument {
    static var readableContentTypes: [UTType] { [UTType(filenameExtension: "md") ?? .plainText, .pdf] }
    let data: Data

    init(configuration: ReadConfiguration) throws {
        guard let value = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = value
    }

    init(_ chat: Conversation, pdf: Bool) throws {
        var body = "# \(chat.title)\n"
        for turn in chat.exchanges {
            body += "\n## \(turn.label)\n\n**Observer**\n\n\(turn.question)\n\n"
            for item in turn.items { body += "- \(item.text)\n" }
            body += "\n**Ask Spectra · \(turn.model)**\n\n\(turn.answer)\n"
            if turn.interrupted { body += "\n*Interrupted*\n" }
        }
        data = try pdf ? Self.render(body) : Data(body.utf8)
    }

    private static func render(_ body: String) throws -> Data {
        let bytes = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(data: bytes),
              let context = CGContext(consumer: consumer, mediaBox: &page, nil) else { throw CocoaError(.fileWriteUnknown) }
        let text = NSAttributedString(string: body, attributes: [
            .init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let area = CGPath(rect: page.insetBy(dx: 42, dy: 42), transform: nil)
        var index = 0
        while index < text.length {
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: index, length: 0), area, nil)
            let count = CTFrameGetVisibleStringRange(frame).length
            guard count > 0 else { throw CocoaError(.fileWriteUnknown) }
            context.beginPDFPage(nil)
            CTFrameDraw(frame, context)
            context.endPDFPage()
            index += count
        }
        context.closePDF()
        return bytes as Data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct ChatHistory: View {
    let hub: AskHub
    #if os(macOS)
    @Environment(\.conversationBackground) private var background
    @Environment(\.conversationRow) private var rowBackground
    #endif
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var favouritesOnly = false
    @State private var edit: Conversation?
    @State private var title = ""
    @State private var deleting: Conversation?
    @State private var transfer: Conversation?
    @State private var export: ChatExport?
    @State private var pdf = false
    @State private var exporting = false
    @State private var failure = false

    private var results: [Conversation] {
        hub.archive.saved.filter { $0.matches(query) }.sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            return $0.updated > $1.updated
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Show", selection: $favouritesOnly) {
                    Text("Conversations").tag(false)
                    Text("Favourites").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal)
                .padding(.vertical, 8)
                if favouritesOnly { FavouriteList(hub: hub, query: query) }
                else { conversations }
            }
            #if os(macOS)
            .scrollContentBackground(.hidden)
            .background(background)
            #endif
            .navigationTitle("Ask Spectra history")
            .searchable(text: $query, prompt: favouritesOnly ? "Search favourites" : "Search conversations")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .alert("Rename conversation", isPresented: present($edit)) {
                TextField("Title", text: $title)
                Button("Save") {
                    if var chat = edit { chat.title = title; hub.update(chat) }
                }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel", role: .cancel) {}
            }
            .alert("Delete conversation?", isPresented: present($deleting)) {
                Button("Delete", role: .destructive) { if let deleting { hub.delete(deleting.id) } }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Continue with another provider?", isPresented: present($transfer)) {
                Button("Review context") {
                    if let transfer { hub.replace(with: transfer); hub.showReview = true }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Destination: \(hub.destination). Previous exchanges from other providers stay off unless you include them for this question.")
            }
            .fileExporter(isPresented: $exporting, document: export,
                          contentType: pdf ? .pdf : UTType(filenameExtension: "md") ?? .plainText,
                          defaultFilename: "Ask Spectra") { result in
                if case .failure = result { failure = true }
            }
            .alert("Couldn’t export the conversation", isPresented: $failure) { Button("OK") {} }
        }
        #if os(macOS)
        .frame(minWidth: 470, minHeight: 400)
        .presentationBackground(background)
        #endif
    }

    private var conversations: some View {
        let chats = results
        let links = Set(hub.selection.links)
        let linked = chats.filter { !links.isDisjoint(with: $0.links) }
        let others = chats.filter { links.isDisjoint(with: $0.links) }
        return List {
            if !linked.isEmpty {
                Section("This observation") { ForEach(linked) { row($0) } }
            }
            Section("Conversations") { ForEach(others) { row($0) } }
        }
        .overlay {
            if chats.isEmpty {
                ContentUnavailableView(query.isEmpty ? "No saved conversations" : "No matches", systemImage: "bubble.left.and.bubble.right")
            }
        }
    }

    private func present(_ item: Binding<Conversation?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    private func row(_ chat: Conversation) -> some View {
        HStack {
            Button {
                if chat.exchanges.last?.provider != hub.config.provider { transfer = chat }
                else { hub.replace(with: chat) }
            } label: {
                VStack(alignment: .leading) {
                    HStack {
                        if chat.pinned { Image(systemName: "pin.fill").accessibilityLabel("Pinned") }
                        Text(verbatim: chat.title).lineLimit(2)
                    }
                    Text(chat.updated, format: .dateTime.day().month().year().hour().minute())
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            Spacer()
            Menu {
                Button(chat.pinned ? "Unpin" : "Pin") {
                    var copy = chat
                    copy.pinned.toggle()
                    hub.update(copy)
                }
                Button("Rename…") { title = chat.title; edit = chat }
                Button("Export Markdown…") { prepare(chat, pdf: false) }
                Button("Export PDF…") { prepare(chat, pdf: true) }
                Button("Delete…", role: .destructive) { deleting = chat }
            } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityLabel("Conversation actions")
            .fixedSize()
        }
        #if os(macOS)
        .listRowBackground(rowBackground)
        #endif
    }

    private func prepare(_ chat: Conversation, pdf: Bool) {
        do {
            self.pdf = pdf
            export = try ChatExport(chat, pdf: pdf)
            exporting = true
        } catch { failure = true }
    }
}

struct FavouriteList: View {
    let hub: AskHub
    let query: String
    #if os(macOS)
    @Environment(\.conversationBackground) private var background
    @Environment(\.conversationRow) private var rowBackground
    #endif

    var body: some View {
        let favourites = hub.archive.favourites(matching: query)
        List(favourites) { favourite in
            NavigationLink(value: favourite.id) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: favourite.turn.question).fontWeight(.semibold).lineLimit(2)
                    Text(verbatim: String(favourite.turn.answer.prefix(300))).font(.callout).lineLimit(2)
                    HStack {
                        Text(verbatim: favourite.title).lineLimit(1)
                        Spacer()
                        Text(favourite.date, format: .dateTime.day().month().year()).fixedSize()
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                #if os(macOS)
                .padding(.trailing, 18)
                .overlay(alignment: .trailing) {
                    Image(systemName: "chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
                }
                #endif
            }
            .accessibilityIdentifier("ask.favourite.response")
            #if os(macOS)
            .listRowBackground(rowBackground)
            #endif
        }
        .overlay {
            if favourites.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView("No favourites yet", systemImage: "star",
                                           description: Text("Select the star below a response in a saved conversation to find it here."))
                } else {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
        .navigationDestination(for: Favourite.ID.self) { id in
            ScrollView {
                if let chat = hub.archive.saved.first(where: { $0.id == id.chat }),
                   let turn = chat.exchanges.first(where: { $0.id == id.turn }) {
                    VStack(alignment: .leading, spacing: 12) {
                        ExchangeView(turn: turn) { hub.toggleFavourite(id.turn, in: id.chat) }
                        if let error = hub.archive.error { Text(error).foregroundStyle(.orange) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                } else {
                    ContentUnavailableView("Conversation no longer available", systemImage: "bubble.left.and.bubble.right")
                }
            }
            #if os(macOS)
            .background(background)
            #else
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationTitle("Response")
        }
    }
}

struct ConversationPreferences: View {
    @Bindable var hub: AskHub
    @State private var deleting = false
    @State private var clearing = false

    var body: some View {
        Section {
            Toggle("Suggested questions", isOn: $hub.suggestionsEnabled)
            Toggle("Save conversation history", isOn: $hub.historyEnabled)
            Picker("Keep conversations", selection: $hub.historyDays) {
                Text("Until deleted").tag(0)
                ForEach([7, 30, 90, 365], id: \.self) { Text("\($0) days") }
            }
            Picker("Keep recent activity", selection: $hub.activityDays) {
                Text("Off").tag(0)
                ForEach([1, 7, 14, 30], id: \.self) { Text($0 == 1 ? "1 day" : "\($0) days") }
            }
            Button("Clear recent activity…", role: .destructive) { clearing = true }
            Button("Delete all conversations…", role: .destructive) { deleting = true }
            if let message = hub.archive.error { Text(message).foregroundStyle(.secondary) }
        } header: { Text("Conversations") } footer: {
            Text("History stays on this device. Turning history off starts a temporary conversation. Deleting a chat or letting it expire removes its favourites, even if the chat is pinned.")
        }
        .alert("Delete all saved conversations on this device?", isPresented: $deleting) {
            Button("Delete all", role: .destructive) { hub.clearChats() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Clear recent observing activity?", isPresented: $clearing) {
            Button("Clear", role: .destructive) { hub.archive.clearActivity() }
            Button("Cancel", role: .cancel) {}
        }
    }
}
