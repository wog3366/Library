import SwiftUI

/// A Liquid Glass button with an SF Symbol (a rounded square), used on top of photos and in bars.
struct GlassIconButton: View {
    let title: String
    let systemImage: String
    var size: CGFloat = 48
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.38, weight: .semibold))
                .frame(width: size, height: size)
                .contentShape(.rect(cornerRadius: Corner.control))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: Corner.control))
        .accessibilityLabel(title)
    }
}

/// An icon button without its own glass, placed inside a `GlassButtonGroup`.
struct PlainIconButton: View {
    let title: String
    let systemImage: String
    var size: CGFloat = 48
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.38, weight: .semibold))
                .frame(width: size, height: size)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityLabel(title)
    }
}

/// Several related buttons sharing one glass background, like grouped toolbar items.
struct GlassButtonGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) {
            content
        }
        .padding(.horizontal, 4)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: Corner.control))
    }
}

/// A Liquid Glass button with text.
struct GlassTextButton: View {
    let title: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .padding(.horizontal, 18)
                .frame(height: 48)
                .contentShape(.rect(cornerRadius: Corner.control))
        }
        .buttonStyle(.plain)
        .foregroundStyle(prominent ? Color.white : Color.primary)
        .glassEffect(prominent ? .regular.tint(.libraryAccent).interactive() : .regular.interactive(),
                     in: .rect(cornerRadius: Corner.control))
    }
}

/// The slideshow interval control used in Settings and at the top of a running slideshow:
/// eleven fixed steps from 1 second to "no automatic advance".
struct IntervalSlider: View {
    @Binding var index: Int
    var onEditingChanged: (Bool) -> Void = { _ in }
    @State private var dragging = false

    private let count = SlideshowInterval.options.count
    private let knobWidth: CGFloat = 34
    private let knobHeight: CGFloat = 24

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let usable = max(proxy.size.width - knobWidth, 1)
                let step = usable / CGFloat(count - 1)
                let current = CGFloat(SlideshowInterval.clamped(index))
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.secondary.opacity(0.25))
                        .frame(height: 6)
                        .padding(.horizontal, knobWidth / 2)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.libraryAccent)
                        .frame(width: step * current, height: 6)
                        .padding(.leading, knobWidth / 2)
                    ForEach(0..<count, id: \.self) { tick in
                        Circle()
                            .fill(CGFloat(tick) <= current ? Color.white.opacity(0.9) : Color.secondary.opacity(0.6))
                            .frame(width: 4, height: 4)
                            .offset(x: knobWidth / 2 + step * CGFloat(tick) - 2)
                    }
                    RoundedRectangle(cornerRadius: Corner.small)
                        .fill(Color.white.opacity(dragging ? 0.35 : 1))
                        .frame(width: knobWidth, height: knobHeight)
                        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: Corner.small))
                        .shadow(color: .black.opacity(dragging ? 0 : 0.18), radius: 3, y: 1)
                        .scaleEffect(dragging ? 1.25 : 1)
                        .offset(x: step * current)
                        .animation(.snappy(duration: 0.2), value: index)
                        .animation(.snappy(duration: 0.2), value: dragging)
                }
                .frame(height: 30)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !dragging {
                                dragging = true
                                onEditingChanged(true)
                            }
                            let raw = Int(((value.location.x - knobWidth / 2) / step).rounded())
                            let clamped = min(max(raw, 0), count - 1)
                            if clamped != index { index = clamped }
                        }
                        .onEnded { _ in
                            dragging = false
                            onEditingChanged(false)
                        }
                )
            }
            .frame(height: 30)

            HStack {
                Text("1秒")
                Spacer()
                Text("なし")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
        .sensoryFeedback(.selection, trigger: index)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("切り替えの間隔")
        .accessibilityValue(SlideshowInterval.label(at: index))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: index = min(index + 1, count - 1)
            case .decrement: index = max(index - 1, 0)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("interval.slider")
    }
}
