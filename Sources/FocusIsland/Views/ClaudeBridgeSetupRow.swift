import AppKit
import SwiftUI
import TokenisleCore

/// Under the Claude row in Settings: whether Claude Code's status line hands its usage to
/// Tokenisle (`ClaudeStatusLineBridge`), and a button that prepares the helper script and copies
/// the `statusLine` setting to paste into `~/.claude/settings.json`. Nothing outside Tokenisle's
/// own folder is changed by the app.
struct ClaudeBridgeSetupRow: View {
    let language: ResolvedLanguage

    @State private var lastHandOver: Date?
    @State private var isSetUp = false
    @State private var copied = false
    @State private var failed = false

    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: language)
    }

    private static var claudeSettingsURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/settings.json")
    }

    private func reload() {
        lastHandOver = ClaudeStatusLineBridge.latestModificationDate(of: [ClaudeStatusLineBridge.defaultURL()] + (ClaudeStatusLineBridge.legacyDefaultURL().map { [$0] } ?? []))
        let command = ClaudeStatusLineBridge.currentStatusLineCommand(settingsURL: Self.claudeSettingsURL)
        let script = command
            .flatMap { ClaudeStatusLineBridge.scriptPath(in: $0) }
            .flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
        isSetUp = ClaudeStatusLineBridge.commandBridges(command, scriptText: script)
    }

    private func copySetup() {
        do {
            try ClaudeStatusLineBridge.installHelper()
            let current = ClaudeStatusLineBridge.currentStatusLineCommand(settingsURL: Self.claudeSettingsURL)
            let snippet = ClaudeStatusLineBridge.statusLineSettingsSnippet(wrapping: current)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(snippet, forType: .string)
            copied = true
            failed = false
        } catch {
            failed = true
        }
    }

    private var statusText: String {
        if let lastHandOver {
            let ago = RelativeDateTimeFormatter()
            ago.locale = Locale(identifier: StudyFormatting.localeIdentifier(for: language))
            let when = ago.localizedString(for: lastHandOver, relativeTo: Date())
            return t("Claude Code 状态栏最近一次交来用量：", "Claude Code's status line last handed over usage: ") + when
        }
        return isSetUp
            ? t("已设置，等 Claude Code 在终端机回复一次后生效。", "Set up; it takes effect after Claude Code replies once in Terminal.")
            : t("尚未连接 Claude Code 状态栏。", "Not connected to Claude Code's status line.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: lastHandOver != nil || isSetUp ? "checkmark.circle.fill" : "arrow.triangle.branch")
                    .foregroundStyle(lastHandOver != nil || isSetUp ? Color.green : Color.secondary)
                Text(statusText)
                    .font(.system(size: 11.5))
                Spacer(minLength: 8)
                if !isSetUp {
                    Button(copied ? t("已复制", "Copied") : t("复制设置", "Copy Setup")) { copySetup() }
                        .controlSize(.small)
                        .help(t("准备好辅助脚本，并把 statusLine 设置复制到剪贴板", "Prepare the helper script and copy the statusLine setting"))
                }
            }
            Text(t(
                "在终端机使用 Claude Code 时，用量会直接交给 Tokenisle，不再向 Anthropic 发请求，也就不会出现「请求太频繁」。只传 5 小时与 7 天用量百分比，不含 token 或对话内容。桌面版 Claude 不会执行状态栏，届时仍改用原本的方式读取。",
                "While you use Claude Code in Terminal, it hands its usage straight to Tokenisle: no request to Anthropic, so no \"too many requests\". Only the 5-hour and 7-day percentages are passed, never tokens or conversation content. The Claude desktop app does not run status lines; then the usual way is used."
            ))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            if copied {
                Text(t(
                    "已复制。打开 ~/.claude/settings.json，用它取代原本的 \"statusLine\"（没有就加在最外层的大括号里）。原本的状态栏会照常显示。",
                    "Copied. Open ~/.claude/settings.json and replace the \"statusLine\" entry with it (or add it inside the outer braces). Your status line keeps looking the same."
                ))
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
            if failed {
                Text(t("无法写入辅助脚本，请检查 Tokenisle 的资料夹权限。", "Could not write the helper script; check Tokenisle's folder permissions."))
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            }
        }
        .padding(.leading, 28)
        .onAppear(perform: reload)
    }
}
