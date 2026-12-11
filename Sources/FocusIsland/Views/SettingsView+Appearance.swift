import SwiftUI
import FocusIslandCore

// MARK: - 5. Appearance

struct AppearanceSettingsPage: View, SettingsPageSupport {
    @ObservedObject var themeManager: ThemeManager

    var body: some View {
        Form {
            Section(t("外观模式", "Appearance")) {
                Picker(t("主题跟随", "Mode"), selection: $themeManager.theme.appearance) {
                    ForEach(AppearancePreference.allCases, id: \.self) { pref in
                        Text(pref.displayName(language: themeManager.resolvedLanguage)).tag(pref)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section {
                paletteEditors(forDark: false)
            } header: {
                Text(t("白天浅色主题（默认白蓝）", "Light Palette"))
            }

            Section {
                paletteEditors(forDark: true)
            } header: {
                Text(t("夜晚深色主题（默认黑蓝）", "Dark Palette"))
            } footer: {
                footnote(t(
                    "「玻璃底色」与「玻璃不透明度」用于菜单栏面板和屏幕边缘浮窗；专注岛保持纯黑以融合屏幕边框。",
                    "Glass tint and opacity apply to the menu bar popover and screen-edge panel; Dynamic Island stays pure black to blend with the display."
                ))
            }

            Section {
                Button(t("恢复全部默认白蓝 / 黑蓝配色", "Reset Both Palettes to Defaults")) {
                    themeManager.resetAllPalettesToDefault()
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func paletteEditors(forDark: Bool) -> some View {
        let binding = forDark ? $themeManager.theme.darkPalette : $themeManager.theme.lightPalette

        InlineColorPicker(title: t("主强调色", "Accent"), color: binding.accent, language: themeManager.resolvedLanguage)
        InlineColorPicker(title: t("光晕 / 进度微光", "Glow / Progress Shimmer"), color: binding.glow, language: themeManager.resolvedLanguage)
        InlineColorPicker(title: t("玻璃底色", "Glass Tint"), color: binding.surfaceTint, language: themeManager.resolvedLanguage)

        Slider(value: binding.glassOpacity, in: PaletteConfig.glassOpacitySliderRange) {
            Text(t("玻璃不透明度", "Glass Opacity") + " (\(Int(binding.wrappedValue.glassOpacity * 100))%)")
        }
        Slider(value: binding.glowIntensity, in: 0.0...1.0) {
            Text(t("光晕强度", "Glow Intensity") + " (\(Int(binding.wrappedValue.glowIntensity * 100))%)")
        }
    }
}
