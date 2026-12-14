import Foundation
import Combine
import AppKit
import ServiceManagement

struct RateWindow: Codable {
    // Claude Code sometimes sends a fractional percentage (e.g. 14.0000001),
    // so this must be a Double — decoding into Int would fail and the whole
    // payload would be silently dropped.
    let used_percentage: Double
    let resets_at: TimeInterval

    /// Whole-number percentage for display.
    var pct: Int { Int(used_percentage.rounded()) }
}

struct RateLimits: Codable {
    let five_hour: RateWindow?
    let seven_day: RateWindow?
}

@MainActor
final class RateLimitsModel: ObservableObject {
    @Published var rateLimits: RateLimits?
    @Published var fileAge: TimeInterval = 0
    @Published var isOnboarded: Bool = false
    @Published var isDemo: Bool = false
    @Published var frameIndex: Int = 0
    @Published var lastLoaded: Date?

    /// Menu bar icon preferences, persisted in `UserDefaults`.
    @Published var animateIcon: Bool {
        didSet {
            UserDefaults.standard.set(animateIcon, forKey: Self.animateIconKey)
            applyAnimationSetting()
        }
    }
    @Published var useMonochromeIcon: Bool {
        didSet { UserDefaults.standard.set(useMonochromeIcon, forKey: Self.monochromeIconKey) }
    }

    @Published var history: [UsageSample] = UsageHistory.load()
    /// In-memory only, never saved.
    @Published private(set) var demoHistory: [UsageSample] = []
    var displayHistory: [UsageSample] { isDemo ? demoHistory : history }

    /// Which values the menu bar label shows.
    @Published var menuBarFormat: MenuBarFormat {
        didSet { UserDefaults.standard.set(menuBarFormat.rawValue, forKey: Self.menuBarFormatKey) }
    }

    @Published var notificationsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(notificationsEnabled, forKey: Self.notificationsKey)
            if !notificationsEnabled { UsageNotifier.disable() }
        }
    }

    @Published var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled

    private static let menuBarFormatKey = "menuBarFormat"
    private static let notificationsKey = "notificationsEnabled"
    private static let animateIconKey = "animateIcon"
    private static let monochromeIconKey = "useMonochromeIcon"

    private var fileWatcher: FileWatcher?
    private var animationTimer: Timer?
    private var ageTimer: Timer?

    init() {
        // First launch defaults to still if the system asks for reduced motion.
        // It must be written back, or `didSet` never runs for this assignment and
        // the setting would silently re-derive from System Settings every launch
        // instead of staying where the user left it.
        let defaults = UserDefaults.standard
        let storedAnimate = defaults.object(forKey: Self.animateIconKey) as? Bool
        animateIcon = storedAnimate ?? !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        useMonochromeIcon = defaults.bool(forKey: Self.monochromeIconKey)
        menuBarFormat = MenuBarFormat(rawValue: defaults.string(forKey: Self.menuBarFormatKey) ?? "") ?? .both
        notificationsEnabled = defaults.bool(forKey: Self.notificationsKey)
        UsageNotifier.installPresenter()
        if storedAnimate == nil {
            defaults.set(animateIcon, forKey: Self.animateIconKey)
        }

        // A security-scoped bookmark can resolve yet grant no working access, so
        // onboarding is gated on the folder being readable, not merely resolving.
        // Re-granting needs the open-panel gesture, so a broken grant falls back
        // to onboarding.
        if let claudeDir = BookmarkManager.shared.accessibleClaudeDirectoryURL() {
            HookInstaller.repair(in: claudeDir)
            isOnboarded = true
            startWatching()
        } else {
            BookmarkManager.shared.clearBookmark()
            isOnboarded = false
        }
        applyAnimationSetting()
        startAgeTimer()
    }

    /// Turning it on asks for permission; the switch falls back to off when denied.
    func setNotifications(_ on: Bool) {
        guard on else { notificationsEnabled = false; return }
        UsageNotifier.requestAuthorization { [weak self] granted in
            self?.notificationsEnabled = granted
            if granted, let rl = self?.rateLimits, self?.isDemo == false { UsageNotifier.update(rl) }
            guard !granted else { return }
            UsageNotifier.isDenied { denied in
                guard denied, let id = Bundle.main.bundleIdentifier,
                      let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") else { return }
                NSWorkspace.shared.open(url)
            }
        }
    }

    /// Re-read on menu open; the user can change it in System Settings meanwhile.
    func refreshLaunchAtLogin() {
        let on = SMAppService.mainApp.status == .enabled
        if launchAtLogin != on { launchAtLogin = on }
    }

    /// Reflects the real state afterwards — registration can fail or need approval.
    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {}
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func process(_ rl: RateLimits) {
        ReviewGate.noteRealData()
        history = UsageHistory.record(rl, into: history)
        if notificationsEnabled { UsageNotifier.update(rl) }
    }

    func onboardingCompleted() {
        isDemo = false
        isOnboarded = true
        startWatching()
    }

    /// Return to onboarding so the user can re-grant folder access. Recovers the
    /// case where access breaks after launch (Refresh silently stops working)
    /// and backs up the launch-time access check. Setting `fileWatcher` to nil
    /// runs its deinit, which cancels the source and releases scoped access.
    func resetToOnboarding() {
        fileWatcher = nil
        BookmarkManager.shared.clearBookmark()
        rateLimits = nil
        lastLoaded = nil
        isDemo = false
        isOnboarded = false
    }

    /// Re-read the rate limits file on demand (Refresh button).
    func refresh() {
        guard let url = rateLimitsURL() else { return }
        load(from: url)
    }

    /// Populate sample data so the UI can be evaluated without Claude Code
    /// installed (used by App Store reviewers and for a quick preview).
    func loadDemoData() {
        isDemo = true
        let now = Date().timeIntervalSince1970
        rateLimits = RateLimits(
            five_hour: RateWindow(used_percentage: 42, resets_at: now + 3 * 3600),
            seven_day: RateWindow(used_percentage: 18, resets_at: now + 4 * 24 * 3600)
        )
        demoHistory = DemoHistory.make(now: now, sessionReset: now + 3 * 3600, weekReset: now + 4 * 24 * 3600)
        fileAge = 0
        lastLoaded = Date()
    }

    /// Leave demo mode and return to the onboarding screen.
    func exitDemo() {
        isDemo = false
        demoHistory = []
        rateLimits = nil
        lastLoaded = nil
    }

    private func startWatching() {
        guard let url = rateLimitsURL() else { return }
        load(from: url)
        fileWatcher = FileWatcher(url: url) { [weak self] in
            Task { @MainActor in
                guard let self, let url = self.rateLimitsURL() else { return }
                self.load(from: url)
            }
        }
    }

    private func load(from url: URL) {
        BookmarkManager.shared.withAccess {
            guard let data = try? Data(contentsOf: url),
                  let rl = try? JSONDecoder().decode(RateLimits.self, from: data) else { return }
            DispatchQueue.main.async { [weak self] in
                self?.rateLimits = rl
                self?.process(rl)
                let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                self?.fileAge = Date().timeIntervalSince(modDate) / 60
                self?.lastLoaded = Date()
            }
        }
    }

    private func rateLimitsURL() -> URL? {
        BookmarkManager.shared.claudeDirectoryURL?
            .appendingPathComponent("widgets/rate_limits.json")
    }

    /// Start or stop the jump animation. With it off no timer runs at all, so the
    /// menu bar item stops being redrawn once a second.
    private func applyAnimationSetting() {
        animationTimer?.invalidate()
        animationTimer = nil
        guard animateIcon else {
            // Frame 0 is the grounded pose — the right one to rest on.
            frameIndex = 0
            return
        }
        animationTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                // A tick enqueued before the timer was invalidated must not land
                // after it and un-pin frame 0.
                guard let self, self.animateIcon else { return }
                self.frameIndex = (self.frameIndex + 1) % 4
            }
        }
    }

    private func startAgeTimer() {
        ageTimer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let url = self.rateLimitsURL() else { return }
                BookmarkManager.shared.withAccess {
                    let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                    DispatchQueue.main.async {
                        self.fileAge = Date().timeIntervalSince(mod) / 60
                    }
                }
            }
        }
    }
}

enum MenuBarFormat: String, CaseIterable {
    case both, session, week

    var title: String {
        switch self {
        case .both: return "Both"
        case .session: return "Session"
        case .week: return "Week"
        }
    }
}
