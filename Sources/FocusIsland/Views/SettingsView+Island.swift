import SwiftUI
import FocusIslandCore

// MARK: - 2. Dynamic Island

struct IslandSettingsPage: View, SettingsPageSupport {
    /// Not observed: only `triggerPreviewCompletionAlert()` is called on it.
    let timerStore: TimerStore
    @ObservedObject var themeManager: ThemeManager

    /// The display style is read from `NSScreen` once and again only when the screens change,
    /// instead of on every render of this page.
    private static var cachedDetectedStyle = DynamicIslandGeometry.detectedPresentationStyle()

    /// Also called by `SettingsView` on a screen change, so the cache is current while another
    /// page is showing.
    static func refreshDetectedStyle() {
        cachedDetectedStyle = DynamicIslandGeometry.detectedPresentationStyle()
    }

    @State private var detectedStyle = IslandSettingsPage.cachedDetectedStyle

    private var completionPreviewEnabled: Bool {
        themeManager.surfaces.completionPreviewEnabled
    }

    var body: some View {
        let surfaces = themeManager.surfaces
        return Form {
            if !surfaces.showDynamicIsland {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "eye.slash")
                            .foregroundStyle(.secondary)
                        Text(t("灵动岛当前已关闭，以下设置在开启后生效。", "Dynamic Island is off. Turn it on to use these settings."))
                            .font(.system(size: 12))
                        Spacer()
                        Button(t("开启", "Turn On")) {
                            themeManager.surfaces.showDynamicIsland = true
                        }
                        .controlSize(.small)
                    }
                }
            }

            Section(t("屏幕硬件形态", "Display Style")) {
                Picker(selection: $themeManager.surfaces.hardwareStyleOverride) {
                    ForEach(HardwareStyleOverride.allCases, id: \.self) { style in
                        Text(style.displayName(language: themeManager.resolvedLanguage)).tag(style)
                    }
                } label: {
                    titled(t("形态", "Style"), .legacyNotch)
                }
                .disabled(!surfaces.showDynamicIsland)
            }

            Section {
                Picker(selection: $themeManager.surfaces.islandSlotOverride) {
                    ForEach(IslandSlotOverride.allCases, id: \.self) { mode in
                        Text(mode.displayName(language: themeManager.resolvedLanguage)).tag(mode)
                    }
                } label: {
                    titled(t("位置", "Position"), .islandCoexistence)
                }
                .disabled(!surfaces.islandSlotControlEnabled(detectedStyle: detectedStyle))
            } header: {
                Text(t("位置与共存", "Position & Coexistence"))
            } footer: {
                // By the style in effect: "Detect display hardware" on a notched MacBook is the
                // classic notch too.
                if surfaces.effectivePresentationStyle(detectedStyle: detectedStyle) == .legacyNotch {
                    footnote(t(
                        "经典刘海屏形态固定贴顶居中，不会切换到侧边副岛。",
                        "Classic Notch stays centered at the top edge and doesn’t move to side bubbles."
                    ))
                } else if surfaces.islandSlotOverride == .forceCenter {
                    footnote(t(
                        "注意：受 macOS 系统保护限制，播放音乐或使用摄像头/麦克风时，系统自带灵动岛仍会浮在上方。",
                        "Note: Due to macOS system protections, the system Music/Camera island still appears on top while media or capture is active."
                    ))
                }
            }

            Section {
                Toggle(
                    t("单击直接展开全部信息（跳过小卡片）", "Expand Full Dashboard on First Click"),
                    isOn: $themeManager.surfaces.islandExpandDirectlyToFull
                )
                .disabled(!surfaces.showDynamicIsland)
                Toggle(isOn: $themeManager.surfaces.islandExpandOnHover) {
                    titled(t("鼠标悬停自动展开", "Hover to Expand"), .hoverToExpand)
                }
                .disabled(!surfaces.hoverToExpandControlEnabled)
                Toggle(
                    t("空闲时隐藏灵动岛（关闭则常驻药丸）", "Hide When Idle"),
                    isOn: $themeManager.surfaces.hideIslandWhenIdle
                )
                .disabled(!surfaces.hideIslandWhenIdleControlEnabled)
            } header: {
                Text(t("显示与展开", "Visibility & Behavior"))
            } footer: {
                if !surfaces.showTimerModule {
                    footnote(t(
                        "「空闲时隐藏」仅在开启「学习计时器」模块时生效。",
                        "Hide When Idle only applies while Study Timer is enabled."
                    ))
                } else if surfaces.enabledEntryCount <= 1 {
                    footnote(t(
                        "仅剩唯一入口时会自动禁用「空闲时隐藏」，避免找不到 App。",
                        "Hide When Idle is disabled while Dynamic Island is the only enabled entry point."
                    ))
                } else if surfaces.effectiveHideIslandWhenIdle {
                    footnote(t(
                        "已开启「空闲时隐藏」，「鼠标悬停自动展开」已自动互斥关闭。",
                        "Hover to Expand is disabled while Hide When Idle is active."
                    ))
                }
            }

            Section {
                Toggle(isOn: $themeManager.surfaces.expandIslandOnCompletion) {
                    titled(
                        t("计时结束时弹出完成卡片", "Show Completion Card When a Phase Ends"),
                        .completionAlert,
                        onLivePreview: completionPreviewEnabled
                            ? { timerStore.triggerPreviewCompletionAlert() }
                            : nil
                    )
                }
                .disabled(!surfaces.completionCardControlEnabled)
                HStack {
                    Text(t("在灵动岛上看一次效果", "Preview on Dynamic Island"))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(t("预览", "Preview")) { timerStore.triggerPreviewCompletionAlert() }
                        .controlSize(.small)
                        .disabled(!completionPreviewEnabled)
                }
            } header: {
                Text(t("完成卡片", "Completion Card"))
            } footer: {
                if !surfaces.showTimerModule {
                    footnote(t(
                        "需先在「通用与语言」开启「学习计时器」模块。",
                        "Enable Study Timer in General first."
                    ))
                }
            }

            Section(t("手势", "Gestures")) {
                HStack(spacing: 6) {
                    Text(t("交互手势", "Interaction Gestures"))
                    info(.islandGestures)
                    Spacer()
                    Text(t("单击 · 右键 · ⌥单击 · 上滑", "Click · Right-Click · ⌥Click · Swipe Up"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            Self.refreshDetectedStyle()
            detectedStyle = Self.cachedDetectedStyle
        }
    }
}
