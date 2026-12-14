import SwiftUI
import AppKit
import Charts
import StoreKit

struct MenuContentView: View {
    @EnvironmentObject var model: RateLimitsModel
    @State private var isRefreshing = false
    @Environment(\.requestReview) private var requestReview

    private let reconnectTitle = "Reconnect ~/.claude"

    var body: some View {
        if !model.isOnboarded && !model.isDemo {
            OnboardingView()
        } else {
            usageContent
                .onAppear { menuOpened() }
        }
    }

    /// Counts the open, then asks for a review only when the gate allows. The app
    /// has no windows of its own, so it must be activated for the prompt to show.
    private func menuOpened() {
        model.refreshLaunchAtLogin()
        ReviewGate.noteMenuOpen()
        guard ReviewGate.isEligible(rl: model.rateLimits, isDemo: model.isDemo) else { return }
        ReviewGate.markPrompted()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            NSApp.activate(ignoringOtherApps: true)
            requestReview()
        }
    }

    @ViewBuilder
    private var usageContent: some View {
        if model.rateLimits == nil {
            waitingForData
        } else {
            usageBody(rl: model.rateLimits)
        }
    }

    @ViewBuilder
    private var waitingForData: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 30))
                .foregroundStyle(.green)
            Text("Setup complete")
                .font(.headline)
            Text("Make a request in Claude Code to see your token usage here.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Divider().padding(.vertical, 4)

            Button("Refresh") {
                model.refresh()
            }
            .keyboardShortcut("r")

            // Recovery when access is broken: return to onboarding to re-grant.
            Button(reconnectTitle) {
                model.resetToOnboarding()
            }
            .buttonStyle(.link)
            .font(.caption)

            // The menu bar icon is already visible in this state, so its settings
            // have to be reachable here too — not only once data arrives.
            Divider().padding(.vertical, 4)

            VStack(spacing: 1) {
                settingToggle("Animate icon", isOn: $model.animateIcon)
                settingToggle("Monochrome icon", isOn: $model.useMonochromeIcon)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(width: 300)
    }

    @ViewBuilder
    private func usageBody(rl: RateLimits?) -> some View {
        // `fhExpired` is derived from the current time, so it needs its own tick.
        // It used to ride on the animation timer's 1s `frameIndex` publishes;
        // that timer is now off whenever the user turns the animation off.
        // A TimelineView also only runs while the dropdown is actually open.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            usageBodyContent(rl: rl, now: context.date)
        }
    }

    @ViewBuilder
    private func usageBodyContent(rl: RateLimits?, now: Date) -> some View {
        let fh = rl?.five_hour
        let sd = rl?.seven_day
        let nowTs = now.timeIntervalSince1970
        let fhExpired = fh.map { nowTs > $0.resets_at } ?? false

        VStack(alignment: .leading, spacing: 0) {
            // Top content is inset 14pt; footer rows span full width so their
            // highlight reaches the edges (native-menu look) while their text
            // still starts at the same 14pt as these section titles.
            VStack(alignment: .leading, spacing: 12) {
                if model.isDemo {
                    HStack(spacing: 6) {
                        Label("Demo data — not real usage", systemImage: "wand.and.stars")
                            .font(.caption)
                            .foregroundStyle(.purple)
                        Spacer()
                        Button("Exit") { model.exitDemo() }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
                if model.fileAge > 60 {
                    banner("Data is \(Int(model.fileAge)) min old", icon: "exclamationmark.triangle", color: .orange)
                }
                if fhExpired {
                    banner("5h bucket expired — refreshes after next response", icon: "exclamationmark.triangle", color: .orange)
                }

                usageSection(
                    title: "Current session",
                    pctText: fhExpired ? "0% used" : "\(fh?.pct ?? 0)% used",
                    barPct: fhExpired ? 0 : (fh?.used_percentage ?? 0),
                    subtitle: fhExpired ? "Next response will refresh" : fh.map { formatReset($0.resets_at) },
                    pace: fhExpired ? nil : paceText(.session)
                )

                Divider()

                usageSection(
                    title: "Current week (all models)",
                    pctText: "\(sd?.pct ?? 0)% used",
                    barPct: sd?.used_percentage ?? 0,
                    subtitle: sd.map { formatReset($0.resets_at) },
                    pace: paceText(.week)
                )

                dailyPeakChart
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            Divider()
                .padding(.horizontal, 5)
                .padding(.top, 10)
                .padding(.bottom, 4)

            // Footer actions — full-width rows with native-style hover highlight,
            // text flush-left at the same inset as the section titles above.
            VStack(spacing: 1) {
                Button {
                    model.refresh()
                    // Brief textual feedback so the click registers without an icon.
                    withAnimation(.easeOut(duration: 0.15)) { isRefreshing = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        withAnimation(.easeOut(duration: 0.15)) { isRefreshing = false }
                    }
                } label: {
                    HStack {
                        Text(isRefreshing ? "Refreshing…" : "Refresh")
                        Spacer()
                        if let t = model.lastLoaded {
                            // Clicking refreshes and updates this time in place.
                            Text("Updated \(timeString(t))")
                                .font(.system(size: 10, design: .monospaced))
                                .opacity(0.8)
                        }
                    }
                }
                .buttonStyle(MenuRowButtonStyle())
                .keyboardShortcut("r")

                // Surfaced only when data has gone stale — the state where a
                // silently-broken grant shows up — so a healthy setup can't
                // clear its working bookmark by an accidental click.
                if model.fileAge > 60 {
                    Divider()
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)

                    Button { model.resetToOnboarding() } label: {
                        HStack { Text(reconnectTitle); Spacer() }
                    }
                    .buttonStyle(MenuRowButtonStyle())
                }

                Divider()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)

                settingToggle("Animate icon", isOn: $model.animateIcon)
                    .padding(.horizontal, 14)
                settingToggle("Monochrome icon", isOn: $model.useMonochromeIcon)
                    .padding(.horizontal, 14)
                HStack {
                    Text("Menu bar")
                    Spacer()
                    Picker("", selection: $model.menuBarFormat) {
                        ForEach(MenuBarFormat.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.mini)
                    .labelsHidden()
                    .frame(width: 150)
                    .accessibilityLabel("Menu bar shows")
                }
                .padding(.vertical, 3)
                .padding(.horizontal, 14)
                settingToggle("Usage alerts", isOn: Binding(get: { model.notificationsEnabled }, set: { model.setNotifications($0) }))
                    .padding(.horizontal, 14)
                settingToggle("Launch at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                    .padding(.horizontal, 14)

                Divider()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)

                Button { showAbout() } label: {
                    HStack { Text("About"); Spacer() }
                }
                .buttonStyle(MenuRowButtonStyle())

                Divider()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)

                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    HStack { Text("Quit"); Spacer() }
                }
                .buttonStyle(MenuRowButtonStyle())
                .keyboardShortcut("q")
            }
            .padding(.bottom, 6)
        }
        .frame(width: 330, alignment: .leading)
    }

    /// Persistent setting, not a command — a switch rather than a highlighting
    /// menu row, matching how the Wi-Fi and Bluetooth menus present state.
    private func settingToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer()
            // Labelled by the Text above; the switch itself carries no label so
            // the title stays flush with whatever rows surround it.
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .accessibilityLabel(title)
        }
        .padding(.vertical, 3)
    }

    private func banner(_ text: String, icon: String, color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.caption)
            .foregroundStyle(color)
    }

    private func usageSection(title: String, pctText: String, barPct: Double, subtitle: String?, pace: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(.callout, design: .monospaced).weight(.semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                Text(pctText)
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            UsageBar(pct: barPct)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if let pace {
                Text(pace)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.orange)
            }
        }
    }

    /// "At this pace" line, shown only when the recent trend would hit the limit
    /// before the window resets.
    private func paceText(_ w: UsageWindow) -> String? {
        guard let rl = model.rateLimits,
              let eta = UsageProjection.limitTime(w, current: rl, history: model.displayHistory) else { return nil }
        return "At this pace: limit \(dayPhrase(eta, "around"))"
    }

    /// Highest session usage per day. Hidden until there are two days to compare.
    @ViewBuilder
    private var dailyPeakChart: some View {
        let peaks = UsageHistory.dailyPeaks(from: model.displayHistory)
        if peaks.count >= 2 {
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("Daily peak (session)")
                    .font(.system(.callout, design: .monospaced).weight(.semibold))
                Chart(peaks) { p in
                    BarMark(x: .value("Day", p.day, unit: .day), y: .value("Peak", p.peak))
                        .foregroundStyle(Color.blue)
                }
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(values: [0, 50, 100]) { _ in
                        AxisGridLine()
                        AxisValueLabel()
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.abbreviated))
                    }
                }
                .frame(height: 70)
            }
        }
    }

    private func timeString(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "h:mm:ss a"
        return f.string(from: d).lowercased()
    }

    private func showAbout() {
        AboutPanel.show()
    }

    private func formatReset(_ epoch: TimeInterval) -> String {
        // Use the user's local time zone (no hard-coded region) for an
        // internationalized, English-only display.
        let dt = Date(timeIntervalSince1970: epoch)
        if dt <= Date() { return "Reset \(dayPhrase(dt, "at"))" }
        return "Resets \(dayPhrase(dt, "at"))"
    }

    /// "today at 3:40pm", "tomorrow around 1:06am", "Dec 18 at 10:41pm".
    private func dayPhrase(_ dt: Date, _ joiner: String) -> String {
        let cal = Calendar.current
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US")
        fmt.dateFormat = "h:mma"
        let timeStr = fmt.string(from: dt).lowercased()
        if cal.isDateInToday(dt) || dt <= Date() { return "today \(joiner) \(timeStr)" }
        if cal.isDateInTomorrow(dt) { return "tomorrow \(joiner) \(timeStr)" }
        fmt.dateFormat = "MMM d"
        return "\(fmt.string(from: dt)) \(joiner) \(timeStr)"
    }
}

/// Menu-item-like button: full-width row that highlights on hover and
/// darkens while pressed, so clicks are obvious in a `.window` menu bar extra.
struct MenuRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovering = false

        private var highlighted: Bool { hovering || configuration.isPressed }

        var body: some View {
            configuration.label
                .foregroundStyle(highlighted ? Color.white : Color.primary)
                // Text starts at 14pt — same inset as the section titles above.
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    // Highlight spans full width minus a 5pt edge inset (native look).
                    RoundedRectangle(cornerRadius: 5)
                        .fill(highlighted ? Color.accentColor.opacity(configuration.isPressed ? 1.0 : 0.9) : .clear)
                        .padding(.horizontal, 5)
                )
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.1), value: highlighted)
        }
    }
}

struct UsageBar: View {
    let pct: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.blue.opacity(0.15))
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.blue)
                    .frame(width: geo.size.width * min(pct / 100, 1.0))
            }
        }
        .frame(height: 6)
    }
}
