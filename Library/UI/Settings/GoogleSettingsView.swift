import SwiftUI

/// Settings › Google: connecting the account, and which of its folders are on the home screen.
struct GoogleSettingsView: View {
    @Environment(OnlineLibrary.self) private var online
    @AppStorage(SettingsKeys.googleClientID) private var clientID = ""
    @AppStorage(SettingsKeys.onlineSpan) private var spanRaw = OnlineSpan.all.rawValue
    @State private var confirmingDisconnect = false

    /// How to make the client ID, step by step.
    private static let guide = URL(string: "https://wog3366.github.io/Library/connect.html")!

    var body: some View {
        Form {
            if online.scopes == nil { signIn } else { account }
        }
        .navigationTitle("Google")
        .navigationBarTitleDisplayMode(.inline)
        .task { await online.refresh() }
    }

    @ViewBuilder
    private var signIn: some View {
        Section("クライアントID") {
            TextField("000-xxxx.apps.googleusercontent.com", text: $clientID)
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .accessibilityIdentifier("google.clientID")
            Button {
                online.connect(clientID: clientID)
            } label: {
                HStack {
                    Text("連携する")
                    Spacer()
                    if online.isConnecting { ProgressView() }
                }
            }
            .disabled(clientID.isEmpty || online.isConnecting)
            .accessibilityIdentifier("google.connect")
        }
        Section {
            Link("準備の手順", destination: Self.guide)
                .accessibilityIdentifier("google.guide")
        }
    }

    @ViewBuilder
    private var account: some View {
        Section("有効にする項目") {
            ForEach(OnlineSource.google) { source in
                Toggle(isOn: isShown(source)) {
                    HStack {
                        Text(source.title ?? "")
                        Spacer()
                        if online.isUpdating(source) { ProgressView() }
                    }
                }
                .disabled(!online.canShow(source))
                .accessibilityIdentifier("google.source.\(source.rawValue)")
            }
        }
        Section("Googleドライブ") {
            Picker("さかのぼる期間", selection: $spanRaw) {
                ForEach(OnlineSpan.allCases) { span in
                    Text(span.title).tag(span.rawValue)
                }
            }
            .accessibilityIdentifier("google.span")
            .onChange(of: spanRaw) { online.spanChanged() }
        }
        Section {
            Button("連携を解除", role: .destructive) { confirmingDisconnect = true }
                .accessibilityIdentifier("google.disconnect")
                // Attached to the button, so that the dialog points at it.
                .confirmationDialog("Googleとの連携を解除しますか？", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
                    Button("連携を解除", role: .destructive) { online.disconnect() }
                    Button("キャンセル", role: .cancel) {}
                } message: {
                    Text("Googleのフォルダはなくなります。ほかのフォルダに移した写真は残ります。")
                }
        }
    }

    private func isShown(_ source: OnlineSource) -> Binding<Bool> {
        Binding(get: { online.isShown(source) }, set: { online.setShown($0, for: source) })
    }
}
