import SwiftUI
import Combine
import FocusIslandCore

/// Study history & stats: how the recorded time splits across tags, and every session behind it.
struct StudyHistoryView: View {
    /// Not observed as a whole: the store publishes `elapsedSeconds` four times a second while a
    /// timer runs, which used to filter, summarize and re-render the whole history on every tick.
    /// Only `sessions` and `tags` matter here; see `dataRevision`.
    let timerStore: TimerStore
    @ObservedObject var themeManager: ThemeManager
    var embedded: Bool = false

    @State private var range: HistoryRange = .today
    @State private var confirmClearAll = false
    /// Bumped when `sessions` or `tags` change; `body` reads it so that change re-renders the view.
    @State private var dataRevision = 0

    private var lang: ResolvedLanguage { themeManager.resolvedLanguage }
    private var en: Bool { lang == .english }
    private func t(_ zh: String, _ english: String) -> String {
        L10n.t(zh, english, language: lang)
    }

    var body: some View {
        let _ = dataRevision
        let now = Date()
        let list = timerStore.sessions(in: range, now: now)
        let summaries = timerStore.tagSummaries(in: range, now: now)
        let totalSeconds = list.reduce(0) { $0 + $1.durationSeconds }

        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $range) {
                ForEach(HistoryRange.allCases, id: \.self) { option in
                    Text(option.displayName(language: lang)).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            header(totalSeconds: totalSeconds, count: list.count)

            if list.isEmpty {
                emptyState
            } else {
                stackedBar(summaries)
                tagChips(summaries)
                Divider()
                sessionList(list, now: now)
            }

            Divider()
            footer
        }
        .padding(16)
        .frame(
            minWidth: embedded ? 0 : 440,
            maxWidth: embedded ? .infinity : 440,
            minHeight: embedded ? 0 : 480,
            maxHeight: embedded ? .infinity : 480
        )
        .preferredColorScheme(themeManager.preferredColorScheme)
        // `dropFirst`: the value at subscription is the one `body` just read. Without it, each
        // re-subscription would bump the revision again and re-render in a loop.
        .onReceive(timerStore.$sessions.removeDuplicates().dropFirst()) { _ in
            dataRevision &+= 1
        }
        .onReceive(timerStore.$tags.removeDuplicates().dropFirst()) { _ in
            dataRevision &+= 1
        }
        .alert(t("清空全部学习记录？", "Clear all study history?"), isPresented: $confirmClearAll) {
            Button(t("清空全部记录", "Clear All"), role: .destructive) {
                timerStore.clearAllSessions()
            }
            Button(t("取消", "Cancel"), role: .cancel) {}
        } message: {
            let count = timerStore.sessions.count
            Text(t(
                "将永久删除全部 \(count) 段记录，无法恢复。",
                count == 1
                    ? "This will permanently delete your 1 recorded session. This action cannot be undone."
                    : "This will permanently delete all \(count) recorded sessions. This action cannot be undone."
            ))
        }
    }

    // MARK: - Header

    private func header(totalSeconds: Int, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(StudyFormatting.durationText(totalSeconds))
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(t("\(count) 段", "\(count) \(count == 1 ? "session" : "sessions")"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
            Text(range.displayName(language: lang))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Tag Breakdown

    private func stackedBar(_ summaries: [TagSummary]) -> some View {
        GeometryReader { proxy in
            let gap: CGFloat = 2
            let usable = max(0, proxy.size.width - gap * CGFloat(max(0, summaries.count - 1)))
            HStack(spacing: gap) {
                ForEach(summaries) { summary in
                    Rectangle()
                        .fill(Color(hex: summary.colorHex))
                        .frame(width: max(2, usable * summary.fraction))
                        .help("\(summary.tagName) · \(StudyFormatting.durationText(summary.totalSeconds))")
                }
            }
            .frame(width: proxy.size.width, alignment: .leading)
        }
        .frame(height: 12)
        .clipShape(Capsule())
        .animation(.easeOut(duration: 0.25), value: summaries)
    }

    private func tagChips(_ summaries: [TagSummary]) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 124), spacing: 6, alignment: .leading)],
            alignment: .leading,
            spacing: 6
        ) {
            ForEach(summaries) { summary in
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color(hex: summary.colorHex))
                        .frame(width: 7, height: 7)
                    Text(summary.tagName)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text("\(StudyFormatting.durationText(summary.totalSeconds)) · \(Int((summary.fraction * 100).rounded()))%")
                        .font(.system(size: 10.5, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
                .help(en
                      ? "\(summary.sessionCount) \(summary.sessionCount == 1 ? "session" : "sessions")"
                      : "\(summary.sessionCount) 段")
            }
        }
    }

    // MARK: - Session List

    private func sessionList(_ list: [CompletedSession], now: Date) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(list) { session in
                    sessionRow(session, now: now)
                    Divider().opacity(0.5)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func sessionRow(_ session: CompletedSession, now: Date) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color(hex: timerStore.tagColorHex(tagId: session.tagId, tagName: session.tagName)))
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.tagName)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Image(systemName: session.mode == .pomodoro ? "timer" : "stopwatch")
                        .font(.system(size: 9.5))
                    Text(session.mode.displayName(language: lang))
                    Text("·")
                    Text(StudyFormatting.endedAtText(session.endedAt, now: now, language: lang))
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(StudyFormatting.durationText(session.durationSeconds))
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    timerStore.deleteSession(id: session.id)
                }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(t("删除这段记录", "Delete this session"))
            .accessibilityLabel(t("删除这段记录", "Delete this session"))
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 2)
    }

    // MARK: - Empty State & Footer

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 30))
                .foregroundStyle(.tertiary)
            Text(range == .all
                 ? t("还没有学习记录", "No study sessions yet")
                 : t("这个时间段内没有记录", "No sessions in this period"))
                .font(.system(size: 13, weight: .semibold))
            Text(t(
                "完成一个专注时段，或在正计时满 1 分钟后重置 / 跳过，就会记录在这里。",
                "Complete a focus session, or finish or reset a stopwatch session of at least 1 minute, to see it here."
            ))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 300)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            Text(t(
                "累计 \(timerStore.sessions.count) 段记录",
                "\(timerStore.sessions.count) \(timerStore.sessions.count == 1 ? "session" : "sessions") total"
            ))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Button(role: .destructive) {
                confirmClearAll = true
            } label: {
                Text(t("清空全部记录", "Clear All"))
                    .font(.system(size: 11.5, weight: .medium))
            }
            .controlSize(.small)
            .disabled(timerStore.sessions.isEmpty)
        }
    }
}
