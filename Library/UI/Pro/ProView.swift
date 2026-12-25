import SwiftUI

/// Library Pro: what it changes, what it costs, and buying it.
struct ProView: View {
    /// On its own it needs a button to close it; from the settings, one goes back.
    var isSheet = false
    @Environment(Pro.self) private var pro
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 32) {
                VStack(spacing: 16) {
                    ProMark(side: 92)
                    Text(verbatim: "Library Pro")
                        .font(.largeTitle.bold())
                }
                .padding(.top, 12)

                VStack(alignment: .leading, spacing: 0) {
                    feature("rectangle.badge.xmark", "広告なし") {
                        Text("フォルダと写真の一覧の下に、広告が出なくなります。")
                    }
                    Divider()
                        .padding(.leading, 66)
                    feature("infinity", "枚数の制限なし") {
                        if let limit = pro.photoLimit {
                            Text("無料版で保存できるのは\(limit)枚までです。いまは\(library.keptPhotos)枚あります。")
                        } else {
                            Text("写真と動画を、何枚でも保存できます。")
                        }
                    }
                }
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 28))
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color(.systemGroupedBackground))
        .safeAreaBar(edge: .bottom) { purchase }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                        .accessibilityIdentifier("pro.close")
                }
            }
        }
        .task { await pro.loadPrice() }
    }

    private func feature(_ symbol: String, _ title: LocalizedStringKey, @ViewBuilder detail: () -> some View) -> some View {
        HStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(Color.libraryAccent)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                detail()
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .accessibilityElement(children: .combine)
    }

    private var purchase: some View {
        VStack(spacing: 14) {
            if pro.isOn {
                Label("購入済み", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(Color.libraryAccent)
                    .frame(height: 52)
                    .accessibilityIdentifier("pro.owned")
            } else {
                if pro.price == nil, !pro.isLoadingPrice {
                    Text("App Store に接続できませんでした")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                button
                Button("購入を復元") { Task { await pro.restore() } }
                    .font(.subheadline)
                    .disabled(pro.isBusy)
                    .accessibilityIdentifier("pro.restore")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .animation(.smooth, value: pro.isOn)
    }

    /// The price once it is known; until then, or when the App Store does not answer, a tap asks for it.
    private var button: some View {
        Button {
            Task {
                if pro.price == nil { await pro.loadPrice() } else { await pro.buy() }
            }
        } label: {
            Group {
                if pro.isAwaitingApproval {
                    Text("購入の承認を待っています")
                } else if pro.isBusy || pro.isLoadingPrice {
                    ProgressView()
                        .tint(.white)
                } else if let price = pro.price {
                    Text("\(price)で購入（買い切り）")
                } else {
                    Text("もう一度試す")
                }
            }
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(.libraryAccent).interactive(), in: .capsule)
        .disabled(pro.isBusy || pro.isLoadingPrice || pro.isAwaitingApproval)
        .accessibilityIdentifier("pro.buy")
    }
}

extension View {
    /// Tells what came of buying Pro or restoring it. Once for a whole sheet, as both the settings and `ProView` do that.
    func proNotice(_ pro: Pro) -> some View {
        // What came after the last sheet was closed is old news.
        onAppear { pro.notice = nil }
            .alert(pro.notice?.title ?? "",
                   isPresented: Binding(get: { pro.notice != nil }, set: { if !$0 { pro.notice = nil } }),
                   presenting: pro.notice) { _ in
                Button("OK", role: .cancel) {}
            } message: { notice in
                if !notice.message.isEmpty { Text(notice.message) }
            }
    }
}

/// The strip below the folders and the photos of the free version. There is no ad network yet: it shows Library Pro,
/// as it still will when an ad network has nothing to show. Their banners are 50 points high, too.
struct BannerView: View {
    static let height: CGFloat = 50
    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.isShowingPro = true } label: {
            HStack(spacing: 12) {
                ProMark(side: 34)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(verbatim: "Library Pro")
                            .font(.subheadline.weight(.semibold))
                        Text("広告")
                            .font(.system(size: 9, weight: .medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .overlay { Capsule().stroke(lineWidth: 0.5) }
                            .foregroundStyle(.secondary)
                    }
                    Text("広告なし・枚数の制限なし")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Text("見る")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 30)
                    .background(Color.libraryAccent, in: .capsule)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(.bar)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("banner")
    }
}

/// Library Pro's sign.
struct ProMark: View {
    let side: CGFloat

    var body: some View {
        Image(systemName: "photo.stack.fill")
            .font(.system(size: side * 0.46, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(Color.libraryAccent.gradient, in: .rect(cornerRadius: side * 0.26))
            .accessibilityHidden(true)
    }
}
