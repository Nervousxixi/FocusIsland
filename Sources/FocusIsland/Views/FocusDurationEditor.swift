import SwiftUI
import FocusIslandCore

/// The custom focus length popover: hour / minute / second wheels and a field to type into,
/// kept in step with each other. Used for the focus length itself (click the time, "Custom") and
/// for a quick-length chip ("Set with Wheels…" in its right-click menu).
struct FocusDurationEditor: View {
    let title: String
    let accent: Color
    let language: ResolvedLanguage
    let onCommit: (Int) -> Void

    @State private var hours: Int
    @State private var minutes: Int
    @State private var seconds: Int
    @State private var input: String
    @State private var invalid = false

    init(title: String, seconds initial: Int, accent: Color, language: ResolvedLanguage, onCommit: @escaping (Int) -> Void) {
        self.title = title
        self.accent = accent
        self.language = language
        self.onCommit = onCommit
        let parts = TimerStore.durationWheelComponents(forSeconds: initial)
        _hours = State(initialValue: parts.hours)
        _minutes = State(initialValue: parts.minutes)
        _seconds = State(initialValue: parts.seconds)
        _input = State(initialValue: TimerStore.durationInputText(forSeconds: initial))
    }

    private func t(_ zh: String, _ en: String) -> String {
        L10n.t(zh, en, language: language)
    }

    private func commit() {
        guard let value = TimerStore.parseDurationInput(input) else {
            invalid = true
            return
        }
        onCommit(value)
    }

    /// A wheel moved: the field shows the new length, and a combination outside 1 s ... 5 h
    /// rolls the wheels back inside it.
    private func syncFieldFromWheels() {
        let total = TimerStore.durationWheelTotalSeconds(hours: hours, minutes: minutes, seconds: seconds)
        setWheels(to: total)
        if TimerStore.parseDurationInput(input) != total {
            input = TimerStore.durationInputText(forSeconds: total)
        }
        invalid = false
    }

    /// Typing a length the field understands turns the wheels to it.
    private func syncWheelsFromField() {
        guard let value = TimerStore.parseDurationInput(input) else { return }
        setWheels(to: value)
    }

    private func setWheels(to total: Int) {
        let parts = TimerStore.durationWheelComponents(forSeconds: total)
        if parts.hours != hours { hours = parts.hours }
        if parts.minutes != minutes { minutes = parts.minutes }
        if parts.seconds != seconds { seconds = parts.seconds }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
            DurationWheelPicker(
                hours: $hours,
                minutes: $minutes,
                seconds: $seconds,
                hourRange: TimerStore.durationWheelHourRange,
                minuteRange: TimerStore.durationWheelMinuteRange,
                secondRange: TimerStore.durationWheelSecondRange,
                hourUnit: t("时", "hr"),
                minuteUnit: t("分", "min"),
                secondUnit: t("秒", "sec"),
                accent: accent
            )
            .onChange(of: hours) { _, _ in syncFieldFromWheels() }
            .onChange(of: minutes) { _, _ in syncFieldFromWheels() }
            .onChange(of: seconds) { _, _ in syncFieldFromWheels() }
            HStack(spacing: 6) {
                TextField("25 / 1:30 / 1h30m", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commit() }
                    .onChange(of: input) { _, _ in
                        if invalid { invalid = false }
                        syncWheelsFromField()
                    }
                Button(t("确定", "OK")) { commit() }
                    .buttonStyle(.borderedProminent)
            }
            Text(invalid
                 ? t("无法识别，请输入如 25、1:30、1h30m 或 90s。", "Not a duration. Try 25, 1:30, 1h30m or 90s.")
                 : t("滚动或拖动选择时、分、秒，或直接输入：25（分）、1:30（分:秒）、1h30m 或 90s。范围 1 秒 – 5 小时。",
                     "Scroll or drag to pick hours, minutes and seconds, or type: 25 (min), 1:30 (min:sec), 1h30m or 90s. 1 sec – 5 hr."))
                .font(.system(size: 10))
                .foregroundStyle(invalid ? Color.red : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(width: 248)
    }
}

/// The quick focus lengths under the timer, shared by the full dashboard and the island's compact
/// card. Click a chip to use it; drag it sideways to reorder, or up / down out of the row to remove
/// it; ＋ adds a length (up to five); right-click a chip for the rest. Lengths are unique, so only
/// the chip matching the focus length lights up.
struct FocusPresetRow: View {
    enum Style {
        /// Under the ring on the full dashboard: chips as wide as their text.
        case dashboard
        /// The island's compact card: chips share the row's width equally.
        case island
    }

    @ObservedObject var timerStore: TimerStore
    let style: Style
    let accent: Color
    let isDark: Bool
    let language: ResolvedLanguage

    /// The chip whose wheels are open (by length; lengths are unique).
    @State private var editing: Int?
    @State private var adding = false
    /// The chip being dragged, the order while it is dragged, and where it floats.
    @State private var dragged: Int?
    @State private var order: [Int] = []
    @State private var dragStartMidX: CGFloat = 0
    @State private var dragTranslation: CGSize = .zero
    @State private var frames: [Int: CGRect] = [:]

    private static let space = "FocusPresetRow"
    /// How a new focus length is shown: the chip highlight slides over, and the ring's arc, knob
    /// and digits glide to it (`ProgressRingTimerView` uses the same spring).
    static let lengthChange = Animation.spring(response: 0.5, dampingFraction: 0.86)
    @Namespace private var selection
    /// Dragged this far up or down, a chip is removed when let go.
    static let removeDistance: CGFloat = 24

    private func t(_ zh: String, _ en: String) -> String {
        L10n.t(zh, en, language: language)
    }

    private var presets: [Int] { timerStore.settings.focusPresetSeconds }
    private var current: Int { timerStore.settings.effectiveFocusDurationSeconds }
    private var shown: [Int] { dragged == nil ? presets : order }
    private var removing: Bool {
        dragged != nil && abs(dragTranslation.height) > Self.removeDistance && presets.count > 1
    }
    private var ink: Color { style == .island ? .white : (isDark ? .white : .black) }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(shown, id: \.self) { seconds in
                chip(seconds)
            }
            if timerStore.canAddFocusPreset && dragged == nil {
                addButton
            }
        }
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(FocusPresetFramesKey.self) { frames = $0 }
        .overlay(alignment: .topLeading) { floatingChip }
    }

    // MARK: Chips

    private func chipLabel(_ seconds: Int, selected: Bool) -> some View {
        Text(TimerSettings.focusPresetLabel(seconds: seconds))
            .font(.system(size: style == .island ? 11 : 10.5, weight: selected ? .semibold : .medium))
            .foregroundStyle(style == .island ? Color.white.opacity(selected ? 1 : 0.72) : Color.primary)
            .lineLimit(1)
            .fixedSize()
    }

    private func chipBackground(selected: Bool) -> some View {
        Capsule(style: .continuous)
            .fill(ink.opacity(style == .island ? 0.09 : 0.06))
            .overlay {
                // One highlight that slides from chip to chip instead of jumping.
                if selected {
                    Capsule(style: .continuous)
                        .fill(accent.opacity(style == .island ? 0.55 : 0.24))
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(style == .dashboard ? accent.opacity(0.7) : .clear, lineWidth: 0.8)
                        )
                        .matchedGeometryEffect(id: "selectedChip", in: selection)
                }
            }
    }

    private func use(_ seconds: Int) {
        withAnimation(Self.lengthChange) {
            timerStore.setCustomFocusDuration(seconds: seconds)
        }
    }

    @ViewBuilder
    private func chipBody(_ seconds: Int, selected: Bool) -> some View {
        switch style {
        case .dashboard:
            chipLabel(seconds, selected: selected)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(chipBackground(selected: selected))
        case .island:
            chipLabel(seconds, selected: selected)
                .frame(maxWidth: .infinity)
                .frame(height: 22)
                .background(chipBackground(selected: selected))
        }
    }

    private func chip(_ seconds: Int) -> some View {
        let selected = current == seconds
        let isDragged = dragged == seconds
        return chipBody(seconds, selected: selected)
            // While dragged, the slot stays as a dashed outline where the chip will land.
            .opacity(isDragged ? 0 : 1)
            .background(
                Capsule(style: .continuous)
                    .strokeBorder(ink.opacity(isDragged ? 0.28 : 0), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            )
            .contentShape(Capsule(style: .continuous))
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: FocusPresetFramesKey.self, value: [seconds: proxy.frame(in: .named(Self.space))])
                }
            )
            .onTapGesture { use(seconds) }
            .gesture(dragGesture(for: seconds))
            .help(t("点一下使用 · 拖曳排序 · 往上或往下拖出即移除 · 右键更多",
                    "Click to use · drag to reorder · drag up or down out of the row to remove · right-click for more"))
            .contextMenu { menu(for: seconds) }
            .popover(
                isPresented: Binding(
                    get: { editing == seconds },
                    set: { if !$0, editing == seconds { editing = nil } }
                ),
                arrowEdge: .bottom
            ) {
                FocusDurationEditor(
                    title: focusPresetEditorTitle(index: presets.firstIndex(of: seconds) ?? 0, language: language),
                    seconds: seconds,
                    accent: accent,
                    language: language
                ) { newSeconds in
                    if let index = presets.firstIndex(of: seconds) {
                        timerStore.setFocusPreset(at: index, seconds: newSeconds)
                    }
                    use(newSeconds)
                    editing = nil
                }
            }
    }

    /// The dragged chip, drawn above the row where the pointer has it.
    @ViewBuilder
    private var floatingChip: some View {
        if let dragged, let frame = frames[dragged] {
            chipBody(dragged, selected: current == dragged)
                .frame(width: frame.width, height: frame.height)
                .overlay(alignment: .topTrailing) {
                    if removing {
                        Image(systemName: "minus.circle.fill")
                            .font(.system(size: 11, weight: .bold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .red)
                            .offset(x: 5, y: -5)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .scaleEffect(removing ? 0.9 : 1.06)
                .opacity(removing ? 0.55 : 1)
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                .position(x: dragStartMidX + dragTranslation.width, y: frame.midY + dragTranslation.height)
                .animation(.spring(response: 0.22, dampingFraction: 0.8), value: removing)
                .allowsHitTesting(false)
        }
    }

    private func dragGesture(for seconds: Int) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if dragged == nil {
                    order = presets
                    dragStartMidX = frames[seconds]?.midX ?? value.startLocation.x
                    dragged = seconds
                }
                dragTranslation = value.translation
                // Past a neighbour's middle, the two trade places.
                let center = dragStartMidX + value.translation.width
                guard let index = order.firstIndex(of: seconds) else { return }
                if index + 1 < order.count, let next = frames[order[index + 1]], center > next.midX {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { order.swapAt(index, index + 1) }
                } else if index > 0, let previous = frames[order[index - 1]], center < previous.midX {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { order.swapAt(index, index - 1) }
                }
            }
            .onEnded { _ in
                let remove = removing
                let finalOrder = remove ? order.filter { $0 != seconds } : order
                withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                    timerStore.setFocusPresets(finalOrder)
                    dragged = nil
                    dragTranslation = .zero
                }
            }
    }

    // MARK: Add

    private var addButton: some View {
        Button {
            adding.toggle()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(style == .island ? Color.white.opacity(0.72) : Color.secondary)
                .frame(width: style == .island ? 26 : 22, height: style == .island ? 22 : 19)
                .background(Capsule(style: .continuous).fill(ink.opacity(style == .island ? 0.09 : 0.06)))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .help(t("新增快捷时长（最多 5 个）", "Add a quick length (up to 5)"))
        .popover(isPresented: $adding, arrowEdge: .bottom) {
            FocusDurationEditor(
                title: t("新增快捷时长", "Add Quick Length"),
                seconds: current,
                accent: accent,
                language: language
            ) { seconds in
                withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                    timerStore.addFocusPreset(seconds: seconds)
                }
                use(seconds)
                adding = false
            }
        }
    }

    // MARK: Menu

    @ViewBuilder
    private func menu(for seconds: Int) -> some View {
        let currentLabel = TimerSettings.focusPresetLabel(seconds: current)
        let label = TimerSettings.focusPresetLabel(seconds: seconds)
        Button(
            L10nCatalog.Translations(
                ja: "現在の時間にする（\(currentLabel)）",
                fr: "Utiliser la durée actuelle (\(currentLabel))",
                es: "Usar la duración actual (\(currentLabel))",
                ko: "현재 시간으로 변경 (\(currentLabel))"
            ).text(for: language) ?? t("改成目前时长（\(currentLabel)）", "Use Current Length (\(currentLabel))")
        ) {
            if let index = presets.firstIndex(of: seconds) {
                timerStore.setFocusPreset(at: index, seconds: current)
            }
        }
        // A length already on a chip is not added twice.
        .disabled(presets.contains(current))
        Button(t("用滚轮设置…", "Set with Wheels…")) {
            // Let the menu close before the popover opens, or the popover can fail to show.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { editing = seconds }
        }
        Divider()
        Button(
            L10nCatalog.Translations(
                ja: "削除（\(label)）",
                fr: "Supprimer (\(label))",
                es: "Quitar (\(label))",
                ko: "삭제 (\(label))"
            ).text(for: language) ?? t("移除（\(label)）", "Remove (\(label))")
        ) {
            if let index = presets.firstIndex(of: seconds) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                    timerStore.removeFocusPreset(at: index)
                }
            }
        }
        .disabled(presets.count <= 1)
        Button(t("恢复默认快捷时长", "Restore Default Quick Lengths")) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                timerStore.resetFocusPresets()
            }
        }
        .disabled(presets == TimerSettings.defaultFocusPresetSeconds)
    }
}

/// Each chip's frame in the row, by length (for reordering by drag).
private struct FocusPresetFramesKey: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// Title of the wheels popover opened for quick length `index` (shown 1-based).
func focusPresetEditorTitle(index: Int, language: ResolvedLanguage) -> String {
    let n = index + 1
    return L10nCatalog.Translations(ja: "クイック時間 \(n)", fr: "Durée rapide \(n)", es: "Duración rápida \(n)", ko: "빠른 시간 \(n)")
        .text(for: language) ?? L10n.t("快捷时长 \(n)", "Quick Length \(n)", language: language)
}
