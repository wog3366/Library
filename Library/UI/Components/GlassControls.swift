import SwiftUI

/// A round Liquid Glass button with an SF Symbol, used on top of photos.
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
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .glassEffect(.regular.interactive(), in: .circle)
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

/// Several related buttons sharing one glass capsule, like grouped toolbar items.
struct GlassButtonGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) {
            content
        }
        .padding(.horizontal, 4)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// A capsule-shaped Liquid Glass button with text.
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
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .foregroundStyle(prominent ? Color.white : Color.primary)
        .glassEffect(prominent ? .regular.tint(.libraryAccent).interactive() : .regular.interactive(), in: .capsule)
    }
}

/// A slider that snaps to a fixed number of steps, with a round Liquid Glass knob.
/// Used for the slideshow settings and at the top of a running slideshow.
struct StepSlider: View {
    @Binding var index: Int
    let count: Int
    let label: String
    let valueText: (Int) -> String
    /// Small captions under both ends of the track, such as "1秒" and "なし".
    var endLabels: (String, String)?
    var identifier: String
    var onEditingChanged: (Bool) -> Void = { _ in }
    @State private var dragging = false

    private let knob: CGFloat = 26

    private var clampedIndex: Int { min(max(index, 0), count - 1) }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let usable = max(proxy.size.width - knob, 1)
                let step = usable / CGFloat(max(count - 1, 1))
                let current = CGFloat(clampedIndex)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.secondary.opacity(0.25))
                        .frame(height: 6)
                        .padding(.horizontal, knob / 2)
                    Capsule()
                        .fill(Color.libraryAccent)
                        .frame(width: step * current, height: 6)
                        .padding(.leading, knob / 2)
                    Circle()
                        .fill(Color.white.opacity(dragging ? 0.35 : 1))
                        .frame(width: knob, height: knob)
                        .glassEffect(.regular.interactive(), in: .circle)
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
                            let raw = Int(((value.location.x - knob / 2) / step).rounded())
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

            if let endLabels {
                HStack {
                    Text(endLabels.0)
                    Spacer()
                    Text(endLabels.1)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            }
        }
        .sensoryFeedback(.selection, trigger: index)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(valueText(clampedIndex))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: index = min(clampedIndex + 1, count - 1)
            case .decrement: index = max(clampedIndex - 1, 0)
            @unknown default: break
            }
        }
        .accessibilityIdentifier(identifier)
    }
}

extension StepSlider {
    /// Seconds between slides, from 1 second to "no automatic advance".
    static func interval(index: Binding<Int>, showsEndLabels: Bool = true,
                         onEditingChanged: @escaping (Bool) -> Void = { _ in }) -> StepSlider {
        StepSlider(index: index, count: SlideshowInterval.options.count, label: "切り替えの間隔",
                   valueText: SlideshowInterval.label(at:),
                   endLabels: showsEndLabels ? ("1秒", "なし") : nil,
                   identifier: "interval.slider", onEditingChanged: onEditingChanged)
    }
}
