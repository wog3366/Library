import SwiftUI

/// A floating glass card shown over the app that shared the images.
struct ShareCardView: View {
    let model: ShareModel
    let onClose: () -> Void
    @State private var appeared = false

    var body: some View {
        ZStack {
            Color.black
                .opacity(appeared ? 0.22 : 0)
                .ignoresSafeArea()
                .onTapGesture {
                    if model.canClose { onClose() }
                }
                .accessibilityHidden(true)

            card
                .scaleEffect(appeared ? 1 : 0.9)
                .opacity(appeared ? 1 : 0)
        }
        .onAppear {
            withAnimation(.spring(duration: 0.4, bounce: 0.25)) { appeared = true }
        }
    }

    private var card: some View {
        VStack(spacing: 14) {
            symbol
                .frame(height: 52)
            VStack(spacing: 6) {
                Text(title)
                    .font(.headline)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showsCloseButton {
                Button("閉じる", action: onClose)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.roundedRectangle(radius: Corner.control))
                    .controlSize(.large)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 26)
        .frame(maxWidth: 320)
        .glassEffect(.regular, in: .rect(cornerRadius: Corner.panel))
        .padding(32)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var symbol: some View {
        switch model.phase {
        case .saving:
            ProgressView()
                .controlSize(.large)
        case .finished(_, let failed):
            Image(systemName: failed == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 46, weight: .semibold))
                .foregroundStyle(failed == 0 ? Color.green : Color.orange)
                .symbolEffect(.bounce, value: model.phase)
        case .failed:
            Image(systemName: "xmark.octagon.fill")
                .font(.system(size: 46, weight: .semibold))
                .foregroundStyle(.red)
        }
    }

    private var title: String {
        switch model.phase {
        case .saving: return "Library に保存中"
        case .finished(let saved, _): return "\(saved)枚を保存しました"
        case .failed: return "保存できませんでした"
        }
    }

    private var message: String {
        switch model.phase {
        case .saving(let done, let total):
            return total > 1 ? "\(done) / \(total)" : "しばらくお待ちください"
        case .finished(_, let failed):
            return failed == 0
                ? "次に Library を開くと「未分類」に入ります。"
                : "\(failed)枚は保存できませんでした。保存できた写真は次に Library を開くと「未分類」に入ります。"
        case .failed(let reason):
            return reason
        }
    }

    private var showsCloseButton: Bool {
        switch model.phase {
        case .saving: return false
        case .finished(_, let failed): return failed > 0
        case .failed: return true
        }
    }
}
