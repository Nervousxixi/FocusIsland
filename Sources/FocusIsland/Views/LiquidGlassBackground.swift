import SwiftUI
import AppKit
import FocusIslandCore

struct VisualEffectBlurView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

enum DashboardSurfaceStyle {
    /// Crystal translucent White-Blue (Light) / Black-Blue (Dark) Liquid Glass
    case liquidGlass
    /// Pure OLED #000000 Apple Dynamic Island look so hardware camera cutout blends seamlessly
    case appleIsland
}

struct LiquidGlassBackground: View {
    @ObservedObject var themeManager: ThemeManager
    var cornerRadius: CGFloat = 24
    var style: DashboardSurfaceStyle = .liquidGlass
    var drawsBorder: Bool = true

    var body: some View {
        let palette = themeManager.activePalette
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isDark = themeManager.effectiveIsDark

        ZStack {
            if style == .appleIsland {
                shape
                    .fill(Color.black)
                    .overlay(
                        Group {
                            if drawsBorder {
                                shape
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [
                                                Color.white.opacity(0.18),
                                                palette.accent.color.opacity(0.24 * palette.glowIntensity),
                                                Color.white.opacity(0.07)
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        lineWidth: 1
                                    )
                            }
                        }
                    )
            } else {
                VisualEffectBlurView(
                    material: isDark ? .hudWindow : .underWindowBackground,
                    blendingMode: .behindWindow
                )
                .clipShape(shape)

                // Translucent tint layer
                shape
                    .fill(palette.surfaceTint.color.opacity(palette.glassOpacity))

                // Crystal specular sheen from top-left
                shape
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.09 : 0.34),
                                palette.glow.color.opacity(isDark ? 0.06 : 0.09),
                                Color.clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                // Crisp Apple-style luminous glass rim
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.26 : 0.85),
                                palette.accent.color.opacity(0.40 + 0.30 * palette.glowIntensity),
                                palette.glow.color.opacity(0.24 * palette.glowIntensity)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            }
        }
    }
}
