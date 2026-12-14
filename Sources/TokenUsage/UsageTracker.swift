import Foundation
import UserNotifications

/// One recorded reading of both rate-limit windows.
struct UsageSample: Codable {
    let t: TimeInterval
    let fh: Double?
    let sd: Double?
    let fhReset: TimeInterval?
    let sdReset: TimeInterval?
}

enum UsageWindow {
    case session, week

    var name: String { self == .session ? "5h" : "7d" }
    var title: String { self == .session ? "session" : "weekly" }
    /// How far back the burn rate is measured.
    var lookback: TimeInterval { self == .session ? 3600 : 86400 }

    func window(in rl: RateLimits) -> RateWindow? {
        self == .session ? rl.five_hour : rl.seven_day
    }

    func value(in s: UsageSample) -> Double? { self == .session ? s.fh : s.sd }
    func reset(in s: UsageSample) -> TimeInterval? { self == .session ? s.fhReset : s.sdReset }
}

struct DailyPeak: Identifiable {
    let day: Date
    let peak: Double
    var id: Date { day }
}

/// Local-only usage history (30 days) stored in the app container.
enum UsageHistory {
    static let retention: TimeInterval = 30 * 86400
    /// At most one sample per slot of this length; a later reading in the same
    /// slot and window replaces the earlier one, so the last reading before usage
    /// goes quiet is still kept.
    static let slot: TimeInterval = 300

    private static var fileURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("TokenUsage", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }

    static func load() -> [UsageSample] {
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let samples = try? JSONDecoder().decode([UsageSample].self, from: data) else { return [] }
        return samples
    }

    private static func save(_ samples: [UsageSample]) {
        guard let url = fileURL, let data = try? JSONEncoder().encode(samples) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Returns the updated history; unchanged when the reading adds nothing new.
    static func record(_ rl: RateLimits, into history: [UsageSample], now: Date = Date()) -> [UsageSample] {
        let sample = UsageSample(
            t: now.timeIntervalSince1970,
            fh: rl.five_hour?.used_percentage, sd: rl.seven_day?.used_percentage,
            fhReset: rl.five_hour?.resets_at, sdReset: rl.seven_day?.resets_at
        )
        let cutoff = sample.t - retention
        var updated = history.filter { $0.t >= cutoff }
        if let last = updated.last {
            let sameWindow = last.fhReset == sample.fhReset && last.sdReset == sample.sdReset
            if sameWindow && last.fh == sample.fh && last.sd == sample.sd { return history }
            // Replacing across a reset would lose the old window's final reading.
            if sameWindow && floor(last.t / slot) == floor(sample.t / slot) { updated.removeLast() }
        }
        updated.append(sample)
        save(updated)
        return updated
    }

    /// Highest session usage per calendar day for the last `days` days, oldest first.
    /// Days with no reading are omitted.
    static func dailyPeaks(from history: [UsageSample], days: Int = 7, now: Date = Date()) -> [DailyPeak] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: cal.date(byAdding: .day, value: -(days - 1), to: now) ?? now)
        var peaks: [Date: Double] = [:]
        for s in history {
            guard let fh = s.fh else { continue }
            let d = Date(timeIntervalSince1970: s.t)
            guard d >= start else { continue }
            let day = cal.startOfDay(for: d)
            peaks[day] = max(peaks[day] ?? 0, fh)
        }
        return peaks.keys.sorted().map { DailyPeak(day: $0, peak: peaks[$0] ?? 0) }
    }
}

/// Sample history for demo mode: six earlier days of peaks plus a climbing
/// current session, so the chart and the pace line can be previewed.
enum DemoHistory {
    static func make(now: TimeInterval, sessionReset: TimeInterval, weekReset: TimeInterval) -> [UsageSample] {
        var out: [UsageSample] = []
        for (i, peak) in [35.0, 62, 48, 80, 55, 70].enumerated() {
            let t = now - Double(6 - i) * 86400
            out.append(UsageSample(t: t, fh: peak, sd: 3 * Double(i), fhReset: t + 3600, sdReset: weekReset))
        }
        for (ago, fh) in [(3600.0, 18.0), (1800, 30)] {
            out.append(UsageSample(t: now - ago, fh: fh, sd: 18, fhReset: sessionReset, sdReset: weekReset))
        }
        return out
    }
}

enum UsageProjection {
    /// When the window would hit 100% at the recent pace, or nil when there is not
    /// enough data, usage is flat, or the window resets first.
    static func limitTime(_ w: UsageWindow, current rl: RateLimits, history: [UsageSample], now: Date = Date()) -> Date? {
        guard let cur = w.window(in: rl), cur.used_percentage < 100, cur.resets_at > now.timeIntervalSince1970 else { return nil }
        let nowTs = now.timeIntervalSince1970
        // Only readings from this same window; a new window starts from zero.
        let points = history.filter {
            guard let r = w.reset(in: $0), let v = w.value(in: $0) else { return false }
            return abs(r - cur.resets_at) < 1 && $0.t >= nowTs - w.lookback && v <= cur.used_percentage
        }
        guard let first = points.first, let firstValue = w.value(in: first) else { return nil }
        let dt = nowTs - first.t
        let delta = cur.used_percentage - firstValue
        guard dt >= 600, delta >= 0.5 else { return nil }
        let eta = nowTs + (100 - cur.used_percentage) / (delta / dt)
        return eta < cur.resets_at ? Date(timeIntervalSince1970: eta) : nil
    }
}

/// Local notifications for usage thresholds and window resets.
enum UsageNotifier {
    static let levels: [Double] = [80, 95]
    private static let defaults = UserDefaults.standard

    static func requestAuthorization(completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async { completion(granted) }
        }
    }

    /// Without a delegate, macOS drops alerts while the app is active (menu open).
    static func installPresenter() { UNUserNotificationCenter.current().delegate = Presenter.shared }

    private final class Presenter: NSObject, UNUserNotificationCenterDelegate {
        static let shared = Presenter()
        func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
            completionHandler([.banner, .sound])
        }
    }

    /// True when the user turned notifications off for this app in System Settings,
    /// where asking again shows nothing.
    static func isDenied(completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { s in
            DispatchQueue.main.async { completion(s.authorizationStatus == .denied) }
        }
    }

    static func disable() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["reset-5h", "reset-7d"])
    }

    static func update(_ rl: RateLimits, now: Date = Date()) {
        for w in [UsageWindow.session, .week] {
            guard let win = w.window(in: rl) else { continue }
            notifyIfCrossed(w, win)
            scheduleReset(w, win, now: now)
        }
    }

    private static func notifyIfCrossed(_ w: UsageWindow, _ win: RateWindow) {
        let key = "alert.\(w.name)"
        var state = defaults.dictionary(forKey: key) as? [String: Double] ?? [:]
        // A new window (different reset time) starts over with nothing alerted.
        if state["resets"] != win.resets_at { state = ["resets": win.resets_at, "level": 0] }
        let alerted = state["level"] ?? 0
        guard let level = levels.last(where: { win.used_percentage >= $0 }), level > alerted else {
            defaults.set(state, forKey: key)
            return
        }
        state["level"] = level
        defaults.set(state, forKey: key)

        let content = UNMutableNotificationContent()
        content.title = "Claude \(w.title) usage at \(Int(level))%"
        content.body = "\(win.pct)% of your \(w.title) limit is used."
        content.sound = .default
        let request = UNNotificationRequest(identifier: "level-\(w.name)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// Near the limit, tell the user when the window frees up again.
    private static func scheduleReset(_ w: UsageWindow, _ win: RateWindow, now: Date) {
        let id = "reset-\(w.name)"
        let center = UNUserNotificationCenter.current()
        let remaining = win.resets_at - now.timeIntervalSince1970
        guard win.used_percentage >= levels.last ?? 95, remaining > 1 else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "Claude \(w.title) limit reset"
        content.body = "Your \(w.title) usage window has reset."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: remaining, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}

/// Decides when asking for an App Store review is unlikely to annoy.
enum ReviewGate {
    private static let defaults = UserDefaults.standard
    private static let firstDataKey = "firstRealDataDate"
    private static let opensKey = "menuOpenCount"
    private static let versionKey = "lastReviewPromptVersion"

    static func noteRealData() {
        if defaults.object(forKey: firstDataKey) == nil { defaults.set(Date(), forKey: firstDataKey) }
    }

    static func noteMenuOpen() {
        defaults.set(defaults.integer(forKey: opensKey) + 1, forKey: opensKey)
    }

    /// Real data seen for 3+ days, 10+ menu opens, nowhere near a limit, once per version.
    static func isEligible(rl: RateLimits?, isDemo: Bool) -> Bool {
        guard !isDemo, let rl,
              let first = defaults.object(forKey: firstDataKey) as? Date,
              Date().timeIntervalSince(first) >= 3 * 86400,
              defaults.integer(forKey: opensKey) >= 10 else { return false }
        let peak = max(rl.five_hour?.used_percentage ?? 0, rl.seven_day?.used_percentage ?? 0)
        guard peak < 80 else { return false }
        return defaults.string(forKey: versionKey) != currentVersion
    }

    static func markPrompted() { defaults.set(currentVersion, forKey: versionKey) }

    private static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}
