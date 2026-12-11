import SwiftUI

/// Hours, minutes and seconds on three scroll wheels, in the manner of the Clock app's timer:
/// scroll (trackpad or mouse wheel), drag, or click a number; the middle row is the value.
struct DurationWheelPicker: View {
    @Binding var hours: Int
    @Binding var minutes: Int
    @Binding var seconds: Int
    let hourRange: ClosedRange<Int>
    let minuteRange: ClosedRange<Int>
    let secondRange: ClosedRange<Int>
    let hourUnit: String
    let minuteUnit: String
    let secondUnit: String
    var accent: Color = .accentColor

    static let rowHeight: CGFloat = 24
    static let visibleRows = 5

    var body: some View {
        ZStack {
            // The selection band across all three wheels.
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.secondary.opacity(0.14))
                .frame(height: Self.rowHeight + 2)
            HStack(spacing: 0) {
                WheelColumn(selection: $hours, range: hourRange, unit: hourUnit, accent: accent, numberWidth: 26)
                WheelColumn(selection: $minutes, range: minuteRange, unit: minuteUnit, accent: accent, twoDigits: true)
                WheelColumn(selection: $seconds, range: secondRange, unit: secondUnit, accent: accent, twoDigits: true)
            }
        }
        .frame(height: Self.rowHeight * CGFloat(Self.visibleRows))
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.28),
                    .init(color: .black, location: 0.72),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}

/// One wheel. `scrollPosition(id:)` with view-aligned snapping keeps a whole row in the middle;
/// the content margins let the first and last values reach the middle too.
private struct WheelColumn: View {
    @Binding var selection: Int
    let range: ClosedRange<Int>
    let unit: String
    let accent: Color
    var twoDigits = false
    var numberWidth: CGFloat = 34

    @State private var position: Int?
    /// The value under the middle row when a mouse drag began.
    @State private var dragStart: Int?

    private var rowHeight: CGFloat { DurationWheelPicker.rowHeight }

    private func clamped(_ value: Int) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    var body: some View {
        HStack(spacing: 4) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(range), id: \.self) { value in
                            let distance = abs(value - (position ?? selection))
                            Text(twoDigits ? String(format: "%02d", value) : "\(value)")
                                .font(.system(size: distance == 0 ? 17 : 15, weight: distance == 0 ? .semibold : .regular, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(distance == 0 ? AnyShapeStyle(accent) : AnyShapeStyle(Color.primary.opacity(distance == 1 ? 0.55 : 0.3)))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .frame(height: rowHeight)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    withAnimation(.easeOut(duration: 0.2)) { position = value }
                                }
                                .id(value)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $position, anchor: .center)
                // A ScrollView on macOS only follows the scroll wheel and trackpad; a click-drag
                // with the mouse turns the wheel too, one row per row height, with a little
                // momentum when let go.
                .simultaneousGesture(
                    DragGesture(minimumDistance: 3)
                        .onChanged { drag in
                            let start = dragStart ?? (position ?? selection)
                            if dragStart == nil { dragStart = start }
                            let value = clamped(start - Int((drag.translation.height / rowHeight).rounded()))
                            if value != position {
                                withAnimation(.interactiveSpring(response: 0.18, dampingFraction: 0.9)) { position = value }
                            }
                        }
                        .onEnded { drag in
                            let start = dragStart ?? (position ?? selection)
                            dragStart = nil
                            let value = clamped(start - Int((drag.predictedEndTranslation.height / rowHeight).rounded()))
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { position = value }
                        }
                )
                .contentMargins(.vertical, rowHeight * CGFloat(DurationWheelPicker.visibleRows / 2), for: .scrollContent)
                .onAppear {
                    position = selection
                    proxy.scrollTo(selection, anchor: .center)
                }
                .onChange(of: position) { _, new in
                    if let new, new != selection, range.contains(new) { selection = new }
                }
                .onChange(of: selection) { _, new in
                    // Typed into the field, or clamped by the other wheel.
                    guard new != position else { return }
                    withAnimation(.easeOut(duration: 0.2)) { position = new }
                }
            }
            .frame(width: numberWidth)

            Text(unit)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
        .frame(maxWidth: .infinity)
    }
}
