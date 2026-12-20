import SwiftUI

#if os(iOS)
private let actionTint = Color(red: 0.02, green: 0.39, blue: 0.43)

private struct APIKeyPaste: ViewModifier {
    @Binding var entry: String
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading))
            : AnyLayout(HStackLayout())
        layout {
            content
            PasteButton(payloadType: String.self) { strings in
                guard let key = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !key.isEmpty else { return }
                entry = key
            }
            .labelStyle(.titleOnly)
            .buttonBorderShape(.capsule)
            .tint(actionTint)
            .fixedSize()
            .accessibilityLabel("Paste API key")
            .accessibilityIdentifier("ask.pasteKey")
        }
    }
}
#endif

/// Provider setup and a standalone sample, separate from observing conversations.
public struct AskSpectraView: View {
    private var hub: AskHub?
    @State private var session: Session
    @State private var confirmTest = false
    @State private var confirmRemoval = false
    @FocusState private var editing: Bool

    public init() {
        self.init(session: AskHub.shared.settings)
        hub = AskHub.shared
    }

    init(session: Session) { _session = State(initialValue: session) }

    public var body: some View {
        @Bindable var model = session
        Form {
            Section {
                Toggle("Enable Ask Spectra", isOn: $model.config.enabled)
                    .accessibilityIdentifier("ask.enable")
                    .disabled(session.updatingKey)
                if session.config.enabled {
                    Picker("Provider", selection: $model.config.provider) {
                        ForEach(Provider.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(session.busy || session.pending != nil)
                    .accessibilityIdentifier("ask.provider")
                }
            } footer: {
                if !session.config.enabled {
                    Text("Ask about your observations. Review what goes to the provider before sending. Recent activity stays on this device unless included with a question.")
                } else if session.config.provider == .scripted {
                    Text("A fixed sample answer plays on this device. No network requests or charges.")
                } else {
                    if session.config.savedKey && session.keyEntry.isEmpty {
                        if session.config.selectedModel.isEmpty {
                            Text("Choose or enter a model below to start using Ask Spectra.")
                        } else {
                            Text("Return to your observation to start a conversation or try a single question below.")
                        }
                    }
                    Text("OpenAI API usage is billed separately from ChatGPT. Spectra requests no saved responses. Provider retention rules still apply.")
                    Link("OpenAI data controls", destination: URL(string: "https://developers.openai.com/api/docs/guides/your-data")!)
                }
            }
            if session.config.enabled {
                if session.config.provider == .openAI { connection }
                if session.busy || session.pending != nil || !session.message.isEmpty { status }
                if session.ready || session.submitted != nil { composer }
                if session.config.provider == .openAI { preferences }
            }
            if let hub { ConversationPreferences(hub: hub) }
        }
        .formStyle(.grouped)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Ask Spectra")
        .onDisappear { session.stop(); session.keyEntry = "" }
        .alert("Test OpenAI connection?", isPresented: $confirmTest) {
            Button("Run test") { session.testConnection() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Up to three billable requests will test text, calculations and proposals with synthetic data. Each allows up to \(session.config.outputLimit(test: true)) output tokens including reasoning. No personal instructions or observing data are sent.")
        }
        .alert("Remove the API key from this device?", isPresented: $confirmRemoval) {
            Button("Remove", role: .destructive) { session.changeKey(remove: true) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var connection: some View {
        @Bindable var model = session
        return Section("Connection") {
            LabeledContent("Endpoint", value: OpenAI.endpoint.absoluteString)
                .font(.callout)
            SecureField(session.config.savedKey ? "Replace API key" : "OpenAI API key", text: $model.keyEntry)
                .privacySensitive()
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .modifier(APIKeyPaste(entry: $model.keyEntry))
                #endif
            if !session.keyEntry.isEmpty {
                Button("Save key to Keychain") { session.changeKey(remove: false) }
            } else if session.config.savedKey {
                Button("Remove saved key…", role: .destructive) { confirmRemoval = true }
                Button("Discover models") { session.discover() }
                if !session.choices.isEmpty {
                    Menu("Select model") {
                        ForEach(session.choices, id: \.self) { name in
                            Button(name) { session.config.model = name }
                        }
                    }
                }
                TextField("Model identifier", text: $model.config.model)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                if let profile = session.config.reasoning {
                    Picker("Reasoning effort", selection: $model.config.effort) {
                        ForEach(profile.options, id: \.self) { effort in
                            Text(effort.label).tag(Optional(effort))
                        }
                    }
                    .accessibilityIdentifier("ask.effort")
                    Text("Up to \(session.config.outputLimit(test: false)) tokens for reasoning and the answer together. Higher effort can take longer and cost more.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Test connection…") { confirmTest = true }
                    .disabled(session.config.selectedModel.isEmpty)
                if let capability = session.config.capability {
                    LabeledContent("Model capability", value: capability.rawValue)
                }
            }
        }
        .disabled(session.busy || session.pending != nil)
    }

    private var composer: some View {
        @Bindable var model = session
        return Section {
            if session.config.provider == .openAI && session.config.warning > 0 && session.month.tokens >= session.config.warning {
                Label("Monthly token warning reached", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            TextField("Ask about hydrogen-line observing…", text: $model.question, axis: .vertical)
                .lineLimit(2...6)
                .labelsHidden()
                .accessibilityLabel("Question")
                .focused($editing)
                .disabled(!session.ready)
                .accessibilityIdentifier("ask.question")
            HStack {
                if session.config.provider == .scripted {
                    Button("Try an example") { session.question = "How does a drift scan work?" }
                        .disabled(!session.ready)
                }
                Spacer()
                Button {
                    editing = false
                    session.send()
                } label: {
                    Label("Send", systemImage: "arrow.up.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                #if os(iOS)
                .tint(actionTint)
                #endif
                .disabled(!session.ready || session.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("ask.send")
            }
            .buttonStyle(.borderless)
            if !session.output.isEmpty {
                Text(verbatim: session.output)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("ask.answer")
            }
        } header: {
            Label("Test question", systemImage: "waveform")
        } footer: {
            if session.config.provider == .openAI {
                Text("Sends this question and your explanation preferences to OpenAI. Each question starts fresh. Leave private information out.")
                if let request = session.submitted {
                    let count = session.requests == 1 ? "1 request" : "\(session.requests) requests"
                    Text("\(request.configuration.selectedModel) · \(count) · \(session.tokens.map { $0.formatted() } ?? "Unknown") tokens")
                    if let cost = session.cost {
                        Text("Estimated cost \(cost.formatted(.currency(code: "GBP").precision(.fractionLength(2...6))))")
                    }
                }
            }
        }
    }

    private var status: some View {
        Section {
            if let pending = session.pending {
                Button(pending.rawValue) { session.approve() }
                Button("Cancel") { session.stop() }
            } else if session.updatingKey {
                ProgressView("Updating Keychain…")
            } else if session.busy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(session.submitted == nil ? "Checking connection…" : "Receiving answer…")
                    Spacer()
                    Button("Stop") { session.stop() }
                        .accessibilityIdentifier("ask.stop")
                }
                .buttonStyle(.borderless)
            }
            if !session.message.isEmpty {
                Text(session.message).foregroundStyle(session.problem ? .primary : .secondary)
            }
            if session.retryable, session.question.trimmingCharacters(in: .whitespacesAndNewlines) == session.submitted?.text {
                Button("Retry") { session.send() }.disabled(!session.ready)
            }
        }
    }

    private var preferences: some View {
        @Bindable var model = session
        return Group {
            Section("Answers") {
                Picker("Explanation style", selection: $model.config.style) {
                    ForEach(Style.allCases, id: \.self) { Text($0.rawValue) }
                }
                Picker("Response length", selection: $model.config.length) {
                    ForEach(Length.allCases, id: \.self) { Text($0.rawValue) }
                }
                Toggle("Stream answers", isOn: $model.config.stream)
                DisclosureGroup("Advanced") {
                    TextField("Personal instructions", text: $model.config.personal, axis: .vertical)
                        .lineLimit(2...6)
                    Text("Included with each OpenAI question. Use for explanation preferences only.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                LabeledContent("Reported tokens this month", value: session.month.tokens.formatted())
                if session.month.missing {
                    Text("Some responses had no usage report.").font(.footnote)
                }
                Picker("Monthly token warning", selection: $model.config.warning) {
                    Text("Off").tag(0)
                    ForEach([10_000, 50_000, 100_000, 500_000, 1_000_000], id: \.self) { Text($0.formatted()) }
                }
                if !session.config.selectedModel.isEmpty {
                    DisclosureGroup("Cost estimates") {
                        Text("Optional GBP prices per million tokens for \(session.config.selectedModel). Changing models resets these rates.")
                            .font(.footnote).foregroundStyle(.secondary)
                        rate("Input", value: $model.config.prices.input)
                        rate("Cached input", value: $model.config.prices.cached)
                        rate("Output", value: $model.config.prices.output)
                    }
                }
            } header: {
                Text("Usage on this device")
            } footer: {
                Text("Only reported tokens are counted. Costs are unknown unless you supply rates and the model reports a breakdown.")
            }
        }
        .disabled(session.busy || session.pending != nil)
    }

    private func rate(_ label: String, value: Binding<Double?>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("GBP", value: value, format: .number)
                .labelsHidden()
                .accessibilityLabel(label + " price in GBP")
                .multilineTextAlignment(.trailing)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
        }
    }
}
