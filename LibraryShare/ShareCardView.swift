import SwiftUI

/// A small square of glass over the app that shared the images; nothing else covers that app.
/// It closes by itself once the images are saved, and with a tap when something went wrong.
struct ShareCardView: View {
    let model: ShareModel
    let onClose: () -> Void
    @State private var appeared = false

    private static let side: CGFloat = 180

    var body: some View {
        ZStack {
            // Clear, but it still takes the taps around the square.
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture(perform: closeIfDone)
                .accessibilityHidden(true)

            card
                .scaleEffect(appeared ? 1 : 0.85)
                .opacity(appeared ? 1 : 0)
        }
        .onAppear {
            withAnimation(.spring(duration: 0.35, bounce: 0.25)) { appeared = true }
        }
    }

    private var card: some View {
        VStack(spacing: 8) {
            symbol
                .frame(height: 48)
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if !message.isEmpty {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(5)
                    .minimumScaleFactor(0.7)
            }
        }
        .padding(16)
        .frame(width: Self.side, height: Self.side)
        .glassEffect(.regular, in: .rect(cornerRadius: 38))
        .contentShape(.rect(cornerRadius: 38))
        .onTapGesture(perform: closeIfDone)
        .accessibilityElement(children: .combine)
        .accessibilityAction(.escape, closeIfDone)
        .accessibilityAction(named: Text(String(localized: "閉じる", bundle: AppLanguage.bundle)), closeIfDone)
    }

    private func closeIfDone() {
        if model.canClose { onClose() }
    }

    @ViewBuilder
    private var symbol: some View {
        switch model.phase {
        case .saving:
            ProgressView()
                .controlSize(.large)
        case .finished(_, let failed):
            Image(systemName: failed == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(failed == 0 ? Color.green : Color.orange)
                .symbolEffect(.bounce, value: model.phase)
        case .failed:
            Image(systemName: "xmark.octagon.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.red)
        }
    }

    private var title: String {
        switch model.phase {
        case .saving: return String(localized: "保存中", bundle: AppLanguage.bundle)
        case .finished(let saved, _):
            return saved == 1 ? String(localized: "保存しました", bundle: AppLanguage.bundle)
                : String(localized: "\(saved)枚を保存しました", bundle: AppLanguage.bundle)
        case .failed: return String(localized: "保存できませんでした", bundle: AppLanguage.bundle)
        }
    }

    private var message: String {
        switch model.phase {
        case .saving(let done, let total):
            return total > 1 ? "\(done) / \(total)" : ""
        case .finished(_, let failed):
            return failed == 0 ? "" : String(localized: "\(failed)枚は保存できませんでした。", bundle: AppLanguage.bundle)
        case .failed(let reason):
            return reason
        }
    }
}
