import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - Palette

private enum Pastel {
    static let mint = Color(red: 0.43, green: 0.91, blue: 0.72)
    static let aqua = Color(red: 0.36, green: 0.84, blue: 0.93)
    static let sky = Color(red: 0.45, green: 0.74, blue: 1.00)
    static let blue = Color(red: 0.38, green: 0.57, blue: 1.00)
    static let indigo = Color(red: 0.56, green: 0.58, blue: 0.98)
    static let lavender = Color(red: 0.77, green: 0.71, blue: 0.99)
    static let periwinkle = Color(red: 0.60, green: 0.66, blue: 1.00)
    static let pink = Color(red: 1.00, green: 0.56, blue: 0.78)
    static let rose = Color(red: 0.99, green: 0.64, blue: 0.69)
    static let coral = Color(red: 1.00, green: 0.47, blue: 0.42)
    static let tangerine = Color(red: 1.00, green: 0.62, blue: 0.25)
    static let peach = Color(red: 0.99, green: 0.73, blue: 0.45)
    static let amber = Color(red: 1.00, green: 0.76, blue: 0.28)
    static let champagne = Color(red: 0.95, green: 0.84, blue: 0.56)
}

private func rounded(_ size: CGFloat, _ weight: Font.Weight) -> Font {
    .system(size: size, weight: weight, design: .rounded)
}

// MARK: - Motion

private extension View {
    /// One easing for everything that changes with the state, so the Island moves as a whole.
    func islandMotion(_ state: MacIslandAttributes.ContentState) -> some View {
        animation(.smooth(duration: 0.45), value: state.status)
            .animation(.smooth(duration: 0.45), value: state.items.map(\.id))
    }

    /// Cards fade and grow in rather than snapping into place.
    func cardTransition() -> some View {
        transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
}

// MARK: - Status tone

private struct IslandTone {
    let accent: Color
    let partner: Color
    let symbol: String
    let headline: String
    let label: String

    var gradient: LinearGradient {
        LinearGradient(colors: [accent, partner], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func forStatus(_ status: String) -> IslandTone {
        switch status {
        case "listening":
            return IslandTone(accent: Pastel.coral, partner: Pastel.pink, symbol: "waveform",
                              headline: "Listening…", label: "Listening")
        case "transcribing":
            return IslandTone(accent: Pastel.lavender, partner: Pastel.sky, symbol: "sparkles",
                              headline: "Transcribing…", label: "Transcribing")
        case "needs":
            return IslandTone(accent: Pastel.peach, partner: Pastel.coral, symbol: "bell.badge.fill",
                              headline: "Needs your call!", label: "Your turn")
        case "failed":
            return IslandTone(accent: Pastel.rose, partner: Pastel.coral, symbol: "bolt.trianglebadge.exclamationmark.fill",
                              headline: "Hit a snag", label: "Snag")
        case "done":
            return IslandTone(accent: Pastel.lavender, partner: Pastel.pink, symbol: "party.popper.fill",
                              headline: "All wrapped up!", label: "Done")
        case "focus":
            return IslandTone(accent: Pastel.amber, partner: Pastel.indigo, symbol: "timer",
                              headline: "In the zone", label: "Focus")
        default:
            return IslandTone(accent: Pastel.mint, partner: Pastel.aqua, symbol: "wand.and.stars",
                              headline: "Cooking away", label: "Cooking")
        }
    }
}

// MARK: - Project visuals

/// The host app chooses the icon and colour; this only turns them into pixels.
private struct ProjectVisual {
    let symbol: String
    let start: Color
    let end: Color

    var gradient: LinearGradient {
        LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private static let palette: [String: (Color, Color)] = [
        "mint": (Pastel.mint, Pastel.aqua),
        "aqua": (Pastel.aqua, Pastel.blue),
        "sky": (Pastel.sky, Pastel.periwinkle),
        "indigo": (Pastel.indigo, Pastel.lavender),
        "lavender": (Pastel.lavender, Pastel.pink),
        "pink": (Pastel.pink, Pastel.periwinkle),
        "rose": (Pastel.rose, Pastel.pink),
        "coral": (Pastel.coral, Pastel.pink),
        "peach": (Pastel.peach, Pastel.coral),
        "amber": (Pastel.amber, Pastel.tangerine),
        "gold": (Pastel.champagne, Pastel.amber),
    ]

    static func forItem(_ item: MacIslandItem) -> ProjectVisual {
        let colors = palette[item.colorKey] ?? (Pastel.mint, Pastel.aqua)
        return ProjectVisual(
            symbol: item.iconName.isEmpty ? "sparkle" : item.iconName,
            start: colors.0,
            end: colors.1
        )
    }
}

// MARK: - Router

private func islandURL(host: String, name: String, value: String) -> URL? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    var comps = URLComponents()
    comps.scheme = "macisland"
    comps.host = host
    comps.queryItems = [URLQueryItem(name: name, value: trimmed)]
    return comps.url
}

private func routerURL(for target: String) -> URL? {
    islandURL(host: "open", name: "target", value: target)
}

// MARK: - Timers

/// Timer text is greedy, so a hidden template fixes its width.
private struct FixedTimer<Content: View>: View {
    let template: String
    @ViewBuilder let content: Content

    var body: some View {
        Text(verbatim: template)
            .hidden()
            .overlay(alignment: .leading) {
                content.lineLimit(1)
            }
            .monospacedDigit()
    }
}

private struct Stopwatch: View {
    let since: Date
    var template = "0:00:00"

    var body: some View {
        FixedTimer(template: template) {
            Text(since, style: .timer)
                .contentTransition(.numericText())
        }
    }
}

/// Counts down and stops at zero.
private struct Countdown: View {
    let item: MacIslandItem
    let end: Date

    var body: some View {
        let start = min(item.startedAt ?? end.addingTimeInterval(-3600), end)

        FixedTimer(template: end.timeIntervalSince(start) >= 3600 ? "0:00:00" : "00:00") {
            Text(timerInterval: start...end, countsDown: true)
                .contentTransition(.numericText(countsDown: true))
        }
    }
}

// MARK: - Progress

private struct ProgressRingView: View {
    let progress: Double
    let tone: IslandTone
    let size: CGFloat

    var body: some View {
        let value = min(max(progress, 0), 1)
        let width = max(3, size * 0.12)

        ZStack {
            Circle()
                .stroke(tone.accent.opacity(0.22), lineWidth: width)
            Circle()
                .trim(from: 0, to: value)
                .stroke(
                    AngularGradient(colors: [tone.accent, tone.partner, tone.accent], center: .center),
                    style: StrokeStyle(lineWidth: width, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: tone.accent.opacity(0.7), radius: 3)
            if size >= 36 {
                Text("\(Int((value * 100).rounded()))%")
                    .font(rounded(size * 0.25, .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
            } else {
                Circle()
                    .fill(tone.accent)
                    .frame(width: size * 0.22, height: size * 0.22)
            }
        }
        .animation(.smooth(duration: 0.5), value: progress)
        .padding(width / 2)
        .frame(width: size, height: size)
    }
}

private struct ProgressTrack: View {
    let progress: Double
    let gradient: LinearGradient

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.14))
                Capsule()
                    .fill(gradient)
                    .frame(width: proxy.size.width * min(max(progress, 0), 1))
            }
        }
        .animation(.smooth(duration: 0.5), value: progress)
        .frame(height: 5)
    }
}

// MARK: - Building blocks

private struct IconTile: View {
    let visual: ProjectVisual
    let status: String
    let size: CGFloat
    let symbolSize: CGFloat

    var body: some View {
        let tone = IslandTone.forStatus(status)
        let shape = RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)

        Image(systemName: visual.symbol)
            .contentTransition(.symbolEffect(.replace))
            .font(.system(size: symbolSize, weight: .bold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.28), radius: 1, y: 1)
            .frame(width: size, height: size)
            .background(visual.gradient, in: shape)
            .overlay(shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom),
                lineWidth: 1
            ))
            .shadow(color: visual.start.opacity(0.55), radius: 7)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: tone.symbol)
                    .contentTransition(.symbolEffect(.replace))
                    .font(.system(size: size * 0.2, weight: .bold))
                    .foregroundStyle(.black.opacity(0.8))
                    .frame(width: size * 0.4, height: size * 0.4)
                    .background(tone.accent, in: Circle())
                    .overlay(Circle().strokeBorder(.black.opacity(0.6), lineWidth: 1.5))
                    .offset(x: 4, y: 4)
            }
    }
}

private struct Chip: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(rounded(13, .bold))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
    }
}

/// Live timer while running, otherwise a short status word.
private struct StatusStamp: View {
    let item: MacIslandItem

    var body: some View {
        let tone = IslandTone.forStatus(item.status)

        if item.status == "focus", let end = item.countdownEnd {
            Countdown(item: item, end: end)
                .font(rounded(13, .semibold))
                .foregroundStyle(tone.accent)
        } else if item.status == "working" || item.status == "listening", let startedAt = item.startedAt {
            Stopwatch(since: startedAt)
                .font(rounded(13, .semibold))
                .foregroundStyle(tone.accent)
        } else {
            Text(tone.label)
                .font(rounded(12, .semibold))
                .foregroundStyle(tone.accent)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

private struct MetaLine: View {
    let item: MacIslandItem
    let color: Color

    var body: some View {
        let agent = item.agentLabel.isEmpty ? (item.source == "T3" ? "" : item.source) : item.agentLabel

        HStack(spacing: 6) {
            Chip(text: item.projectName, color: color)
            if !agent.isEmpty && agent != item.projectName {
                Text(agent)
                    .font(rounded(12, .bold))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 1.5)
                    .background(.white.opacity(0.13), in: Capsule())
            }
            StatusStamp(item: item)
        }
    }
}

private struct OpenPill: View {
    let url: URL
    let visual: ProjectVisual

    var body: some View {
        Link(destination: url) {
            HStack(spacing: 4) {
                Text("Open")
                Image(systemName: "arrow.up.right")
            }
            .font(rounded(13, .bold))
            .foregroundStyle(.black.opacity(0.82))
            .fixedSize()
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(visual.gradient, in: Capsule())
            .overlay(Capsule().strokeBorder(
                LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom),
                lineWidth: 1
            ))
        }
    }
}

private struct CardActions: View {
    let item: MacIslandItem

    var body: some View {
        HStack(spacing: 8) {
            if let url = routerURL(for: item.deepLinkURL) {
                OpenPill(url: url, visual: ProjectVisual.forItem(item))
            }
            if item.dismissible, let url = islandURL(host: "dismiss", name: "id", value: item.id) {
                Link(destination: url) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.14), in: Circle())
                }
            }
        }
    }
}

private struct CardSurface: ViewModifier {
    let accent: Color

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        content
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                LinearGradient(
                    colors: [accent.opacity(0.22), accent.opacity(0.09), accent.opacity(0.14)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: shape
            )
            .overlay(shape.strokeBorder(
                LinearGradient(colors: [accent.opacity(0.38), accent.opacity(0.10)], startPoint: .top, endPoint: .bottom),
                lineWidth: 1
            ))
    }
}

// MARK: - Cards

/// Decorative equaliser. Widgets cannot run continuous animation, so the bars are fixed.
private struct WaveBars: View {
    let gradient: LinearGradient

    private let heights: [CGFloat] = [8, 15, 24, 13, 30, 20, 34, 17, 27, 12, 21, 9]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(heights.indices, id: \.self) { index in
                Capsule()
                    .fill(gradient)
                    .frame(width: 4, height: heights[index])
            }
        }
        .frame(height: 34)
    }
}

private struct VoiceCard: View {
    let item: MacIslandItem

    var body: some View {
        let tone = IslandTone.forStatus(item.status)
        let listening = item.status == "listening"
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)

        HStack(spacing: 14) {
            Image(systemName: listening ? "mic.fill" : "sparkles")
                .contentTransition(.symbolEffect(.replace))
                .font(.system(size: 23, weight: .bold))
                .foregroundStyle(.black.opacity(0.8))
                .frame(width: 52, height: 52)
                .background(tone.gradient, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.5), lineWidth: 1))
                .shadow(color: tone.accent.opacity(0.75), radius: 9)

            VStack(alignment: .leading, spacing: 4) {
                Text(tone.headline)
                    .font(rounded(18, .bold))
                    .foregroundStyle(.white)
                Text(item.subtitle)
                    .font(rounded(13, .semibold))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
            WaveBars(gradient: tone.gradient)
                .opacity(listening ? 1 : 0.45)

            if listening, let startedAt = item.startedAt {
                Stopwatch(since: startedAt, template: "00:00")
                    .font(rounded(18, .bold))
                    .foregroundStyle(tone.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardSurface(accent: tone.accent))
    }
}

private struct HeroCard: View {
    let item: MacIslandItem

    var body: some View {
        let visual = ProjectVisual.forItem(item)
        let tone = IslandTone.forStatus(item.status)

        HStack(alignment: .top, spacing: 14) {
            IconTile(visual: visual, status: item.status, size: 48, symbolSize: 22)

            VStack(alignment: .leading, spacing: 6) {
                MetaLine(item: item, color: visual.start)
                Text(item.title)
                    .font(rounded(17, .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let progress = item.progress {
                    ProgressTrack(progress: progress, gradient: visual.gradient)
                }
                HStack(spacing: 10) {
                    Text(item.subtitle.isEmpty ? tone.label : item.subtitle)
                        .font(rounded(13, .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    CardActions(item: item)
                }
            }

            if let progress = item.progress {
                ProgressRingView(progress: progress, tone: tone, size: 44)
            } else if item.status == "focus", let end = item.countdownEnd {
                Countdown(item: item, end: end)
                    .font(rounded(24, .bold))
                    .foregroundStyle(tone.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardSurface(accent: visual.start))
    }
}

private struct StackCard: View {
    let item: MacIslandItem

    var body: some View {
        let visual = ProjectVisual.forItem(item)

        HStack(spacing: 12) {
            IconTile(visual: visual, status: item.status, size: 38, symbolSize: 18)

            VStack(alignment: .leading, spacing: 3) {
                MetaLine(item: item, color: visual.start)
                Text(item.title)
                    .font(rounded(15, .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                if let progress = item.progress {
                    ProgressTrack(progress: progress, gradient: visual.gradient)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let progress = item.progress {
                ProgressRingView(progress: progress, tone: IslandTone.forStatus(item.status), size: 36)
            }
            CardActions(item: item)
        }
        .modifier(CardSurface(accent: visual.start))
    }
}

private struct SummaryPills: View {
    let state: MacIslandAttributes.ContentState

    var body: some View {
        HStack(spacing: 6) {
            if state.needsCount > 0 {
                pill("\(state.needsCount) waiting", symbol: "bell.badge.fill", status: "needs")
            }
            if state.failedCount > 0 {
                pill("\(state.failedCount) failed", symbol: "exclamationmark.triangle.fill", status: "failed")
            }
            if state.workingCount > 0 {
                pill("\(state.workingCount) cooking", symbol: "sparkles", status: "working")
            }
            if state.doneCount > 0 {
                pill("\(state.doneCount) done", symbol: "checkmark.seal.fill", status: "done")
            }
        }
    }

    private func pill(_ text: String, symbol: String, status: String) -> some View {
        let color = IslandTone.forStatus(status).accent

        return HStack(spacing: 4) {
            Image(systemName: symbol)
                .contentTransition(.symbolEffect(.replace))
            Text(text)
                .contentTransition(.numericText())
        }
        .font(rounded(12, .bold))
        .foregroundStyle(color)
        .fixedSize()
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(color.opacity(0.20), in: Capsule())
    }
}

private func isVoice(_ status: String) -> Bool {
    status == "listening" || status == "transcribing"
}

/// Headline, summary pills and cards. Shared by the expanded island and the banner.
private struct IslandBoard: View {
    let state: MacIslandAttributes.ContentState

    private var headline: String {
        // "done" outranks "working", so avoid claiming everything has finished while work continues.
        if state.status == "done" && state.items.first?.source == "Handy" { return "Got every word!" }
        if state.status == "done" && state.workingCount > 0 { return "One down, more cooking!" }
        return IslandTone.forStatus(state.status).headline
    }

    var body: some View {
        // The voice card is tall, so it leaves room for fewer cards beneath it.
        let voiceItem = isVoice(state.status) ? state.items.first : nil
        let others = voiceItem == nil ? state.items : Array(state.items.dropFirst())
        let rows = Array(others.prefix(voiceItem == nil ? 4 : 2))
        let hidden = state.extraCount + max(0, others.count - rows.count)

        VStack(alignment: .leading, spacing: 10) {
            if let voiceItem {
                VoiceCard(item: voiceItem)
                    .cardTransition()
            } else {
                header
            }

            if voiceItem == nil, rows.count == 1, let item = rows.first {
                HeroCard(item: item)
                    .id(item.id)
                    .cardTransition()
            } else {
                ForEach(rows) { item in
                    StackCard(item: item)
                        .cardTransition()
                }
            }

            if hidden > 0 {
                Text("+\(hidden) more on the go")
                    .font(rounded(12, .semibold))
                    .foregroundStyle(.white.opacity(0.65))
                    .contentTransition(.numericText())
                    .frame(maxWidth: .infinity)
            }
        }
        .islandMotion(state)
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                title
                Spacer(minLength: 0)
                SummaryPills(state: state)
            }
            VStack(alignment: .leading, spacing: 8) {
                title
                SummaryPills(state: state)
            }
        }
    }

    private var title: some View {
        Text(headline)
            .font(rounded(18, .bold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
    }
}

// MARK: - Notch-side elements

private func shortCount(_ state: MacIslandAttributes.ContentState) -> (text: String, status: String) {
    if state.needsCount > 0 { return ("\(state.needsCount)!", "needs") }
    if state.failedCount > 0 { return ("\(state.failedCount)!", "failed") }
    if state.workingCount > 0 { return ("\(state.workingCount)", "working") }
    return ("✓", "done")
}

private struct LeadingBadge: View {
    let tone: IslandTone
    var size: CGFloat = 32

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.34, style: .continuous)

        Image(systemName: tone.symbol)
            .contentTransition(.symbolEffect(.replace))
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundStyle(.black.opacity(0.8))
            .frame(width: size, height: size)
            .background(tone.gradient, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.45), lineWidth: 1))
            .shadow(color: tone.accent.opacity(0.6), radius: 6)
    }
}

private struct TrailingCount: View {
    let state: MacIslandAttributes.ContentState

    var body: some View {
        let summary = shortCount(state)
        let tone = IslandTone.forStatus(summary.status)
        let total = state.items.count + state.extraCount

        if isVoice(state.status) || state.status == "focus" {
            Image(systemName: state.status == "focus" ? "timer" : "mic.fill")
                .contentTransition(.symbolEffect(.replace))
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(IslandTone.forStatus(state.status).accent)
                .frame(width: 30, height: 30)
                .background(IslandTone.forStatus(state.status).accent.opacity(0.22), in: Circle())
        } else {
            HStack(spacing: 5) {
                Circle()
                    .fill(tone.accent)
                    .frame(width: 7, height: 7)
                    .shadow(color: tone.accent, radius: 4)
                // Show the total while everything is ticking along; flag urgent counts otherwise.
                Text(summary.status == "working" ? "\(max(total, 1))" : summary.text)
                    .font(rounded(14, .bold).monospacedDigit())
                    .foregroundStyle(tone.accent)
                    .contentTransition(.numericText())
            }
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tone.accent.opacity(0.20), in: Capsule())
            .overlay(Capsule().strokeBorder(tone.accent.opacity(0.40), lineWidth: 1))
        }
    }
}

private struct CompactLeading: View {
    let tone: IslandTone
    let status: String

    var body: some View {
        if status == "listening" {
            LeadingBadge(tone: tone, size: 24)
        } else {
            Image(systemName: tone.symbol)
                .contentTransition(.symbolEffect(.replace))
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(tone.accent)
                .frame(width: 22, height: 22)
                .background(tone.accent.opacity(0.24), in: Circle())
                .shadow(color: tone.accent.opacity(0.6), radius: 4)
        }
    }
}

private struct CompactTrailing: View {
    let state: MacIslandAttributes.ContentState

    var body: some View {
        let top = state.items.first
        let tone = IslandTone.forStatus(state.status)

        if state.status == "listening", let startedAt = top?.startedAt {
            Stopwatch(since: startedAt, template: "00:00")
                .font(rounded(14, .bold))
                .foregroundStyle(tone.accent)
        } else if state.status == "transcribing" {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(tone.accent)
        } else if state.status == "focus", let top, let end = top.countdownEnd {
            Countdown(item: top, end: end)
                .font(rounded(14, .bold))
                .foregroundStyle(tone.accent)
        } else if let progress = top?.progress, state.status != "done" {
            ProgressRingView(progress: progress, tone: tone, size: 22)
        } else {
            let summary = shortCount(state)
            let summaryTone = IslandTone.forStatus(summary.status)

            Text(summary.text)
                .font(rounded(14, .bold).monospacedDigit())
                .foregroundStyle(summaryTone.accent)
                .contentTransition(.numericText())
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(summaryTone.accent.opacity(0.22), in: Capsule())
        }
    }
}

// MARK: - Widget

@available(macOS 27.3, *)
struct MacIslandLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MacIslandAttributes.self) { context in
            IslandBoard(state: context.state)
                .padding(14)
                .background(Color.black.opacity(0.85))
                .widgetURL(routerURL(for: context.state.primaryURL))
        } dynamicIsland: { context in
            let state = context.state
            let tone = IslandTone.forStatus(state.status)

            return DynamicIsland {
                // Icon and badge only beside the webcam, so no text can be clipped by it.
                DynamicIslandExpandedRegion(.leading) {
                    LeadingBadge(tone: tone)
                        .islandMotion(state)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TrailingCount(state: state)
                        .islandMotion(state)
                        .padding(.trailing, 4)
                }
                // Everything readable sits below the webcam cutout.
                DynamicIslandExpandedRegion(.bottom) {
                    IslandBoard(state: state)
                        .padding(.top, 8)
                        .frame(minWidth: 390, maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                CompactLeading(tone: tone, status: state.status)
                    .islandMotion(state)
            } compactTrailing: {
                CompactTrailing(state: state)
                    .islandMotion(state)
            } minimal: {
                Image(systemName: tone.symbol)
                    .contentTransition(.symbolEffect(.replace))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(tone.accent)
                    .islandMotion(state)
            }
            .contentMargins(.all, 14, for: .expanded)
            .widgetURL(routerURL(for: state.primaryURL))
            .keylineTint(tone.accent)
        }
    }
}

@available(macOS 27.3, *)
@main
struct MacIslandWidgetBundle: WidgetBundle {
    var body: some Widget {
        MacIslandLiveActivity()
    }
}
