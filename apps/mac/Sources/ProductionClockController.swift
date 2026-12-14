import AppKit
import Foundation
import Observation
import PresenterCore
import SlideScene

/// The Production Clock (main time, aux time, an overlay message and an information box) built on
/// the app's own pieces. Main and Aux are ordinary timers (they show in Timers too), the overlay goes out as a
/// stage message, and the stage look is a confidence layout made from the Production Clock template, whose texts read
/// `ConfidenceInfo.productionClock` through `.productionClock` links. So it shows on every confidence screen and output,
/// NDI included, through the normal render engine.
@MainActor
@Observable
final class ProductionClockController {

    enum Which: String, Codable, CaseIterable, Sendable {
        case main, aux

        var timerID: String { self == .main ? ProductionClockController.mainTimerID : ProductionClockController.auxTimerID }
        var title: String { self == .main ? "Main Time" : "Aux Time" }
    }

    nonisolated static let mainTimerID = "productionClock.main"
    nonisolated static let auxTimerID = "productionClock.aux"
    nonisolated static let overlayAlertID = "productionClock.overlay"

    struct ClockSettings: Codable, Equatable, Sendable {
        var countsUp = false
        var hidden = false
        var showsTimeOfDay = false
        var colorHex = "#FFFFFFFF"
        /// The last time typed and set, for Reset and presets.
        var setSeconds: TimeInterval = 0
        /// Count to Time's target, as typed ("11:15").
        var countTo: String?
    }

    struct Overlay: Codable, Equatable, Sendable {
        var text = ""
        var flash = false
        /// Also shows on the audience screens, not only on stage.
        var audience = false
    }

    struct Info: Codable, Equatable, Sendable {
        var label = "INFORMATION"
        var value = ""
        var subtitle = ""
        var hidden = false
        var timing = false
        /// Earlier values, newest first, for the ▲▼ steppers.
        var history: [String] = []
    }

    struct Preset: Codable, Equatable, Identifiable, Sendable {
        var id = UUID().uuidString
        var name: String
        var main: ClockSettings
        var overlayText: String
        var info: Info
    }

    struct Settings: Codable, Equatable, Sendable {
        var clockName = "MASTER TIME"
        var main = ClockSettings(colorHex: "#FF0000FF", setSeconds: 25 * 60)
        var aux = ClockSettings(setSeconds: 90)
        var bounce = true
        var flashAtZero = false
        var overlay = Overlay()
        var info = Info()
        var presets: [Preset] = []
        /// The library's Production Clock stage layout, made the first time it's needed.
        var layoutID: String?
    }

    private(set) var settings: Settings

    @ObservationIgnored weak var controls: ServiceControls?
    private let timers: TimersController
    private let render: RenderContext
    @ObservationIgnored private var tick: Timer?
    @ObservationIgnored private var overlayResend: Task<Void, Never>?

    private static let defaultsKey = "productionClock.settings"

    init(timers: TimersController, render: RenderContext) {
        self.timers = timers
        self.render = render
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode(Settings.self, from: data) {
            settings = saved
        } else {
            settings = Settings()
        }
        ensureTimers()
        publish()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.holdAtZero() }
        }
        RunLoop.main.add(timer, forMode: .common)
        tick = timer
    }

    // MARK: - Clocks

    func clock(_ which: Which) -> ClockSettings { which == .main ? settings.main : settings.aux }

    func snapshot(_ which: Which) -> TimerSnapshot? { timers.snapshot(id: which.timerID) }

    private func update(_ which: Which, _ change: (inout ClockSettings) -> Void) {
        if which == .main { change(&settings.main) } else { change(&settings.aux) }
        save()
    }

    /// Creates the Main and Aux timers if they're missing (first run, or someone deleted them in Timers).
    func ensureTimers() {
        for which in Which.allCases where timers.snapshot(id: which.timerID) == nil {
            let current = clock(which)
            timers.importTimer(
                id: which.timerID, name: "Production Clock \(which == .main ? "Main" : "Aux")",
                mode: current.countsUp ? .countUp : .countdown,
                durationSeconds: current.countsUp ? 0 : current.setSeconds)
            if current.countsUp { timers.setValue(id: which.timerID, seconds: current.setSeconds) }
        }
    }

    /// ▲ counts up, ▼ counts down. Keeps the time the clock shows.
    func setCountsUp(_ which: Which, _ up: Bool) {
        ensureTimers()
        let shown = snapshot(which).map { max(0, $0.value(at: Date())) } ?? clock(which).setSeconds
        update(which) { $0.countsUp = up; $0.countTo = nil }
        timers.configure(id: which.timerID, mode: up ? .countUp : .countdown)
        timers.setValue(id: which.timerID, seconds: shown)
        publish()
    }

    /// Sets the clock from what was typed: "24:50", "1:05:00", or "25" for 25 minutes.
    @discardableResult
    func set(_ which: Which, _ typed: String) -> Bool {
        guard let seconds = Self.parseDuration(typed) else { return false }
        ensureTimers()
        let countsUp = clock(which).countsUp
        update(which) { $0.setSeconds = seconds; $0.countTo = nil; $0.showsTimeOfDay = false }
        if snapshot(which)?.mode == .countdownToTime {
            timers.configure(id: which.timerID, mode: countsUp ? .countUp : .countdown)
        }
        timers.setValue(id: which.timerID, seconds: seconds)
        publish()
        return true
    }

    func startStop(_ which: Which) {
        ensureTimers()
        if clock(which).showsTimeOfDay { update(which) { $0.showsTimeOfDay = false } }
        timers.toggle(id: which.timerID)
        publish()
    }

    func reset(_ which: Which) {
        ensureTimers()
        let current = clock(which)
        if let countTo = current.countTo, let time = Self.parseTimeOfDay(countTo) {
            timers.configure(id: which.timerID, mode: .countdownToTime, hour: time.hour, minute: time.minute)
            return publish()
        }
        timers.reset(id: which.timerID)
        timers.setValue(id: which.timerID, seconds: current.setSeconds)
        publish()
    }

    func toggleHidden(_ which: Which) {
        update(which) { $0.hidden.toggle() }
        publish()
    }

    func toggleTimeOfDay(_ which: Which) {
        update(which) { $0.showsTimeOfDay.toggle() }
        publish()
    }

    /// Counts down to a time of day ("11:15", "11:15 am", "23:15").
    @discardableResult
    func countTo(_ which: Which, _ typed: String) -> Bool {
        guard let time = Self.parseTimeOfDay(typed) else { return false }
        ensureTimers()
        update(which) { $0.countTo = typed; $0.showsTimeOfDay = false; $0.countsUp = false }
        timers.configure(id: which.timerID, mode: .countdownToTime, hour: time.hour, minute: time.minute)
        publish()
        return true
    }

    func setColor(_ which: Which, _ hex: String) {
        update(which) { $0.colorHex = hex }
        publish()
    }

    /// Adjustments −/+: the typed amount, or one minute when it's empty.
    func adjust(_ which: Which, _ typed: String, sign: Double) {
        let amount = typed.trimmingCharacters(in: .whitespaces).isEmpty ? 60 : (Self.parseDuration(typed) ?? 0)
        guard amount > 0 else { return }
        ensureTimers()
        // On a count-up clock, + adds time shown; on a countdown, + adds time left. Either way the number goes up.
        timers.adjust(id: which.timerID, by: sign * amount)
        publish()
    }

    func setBounce(_ on: Bool) { settings.bounce = on; save(); publish() }
    func setFlashAtZero(_ on: Bool) { settings.flashAtZero = on; save(); publish() }

    func setClockName(_ name: String) {
        settings.clockName = name.trimmingCharacters(in: .whitespaces).uppercased()
        save()
        publish()
    }

    /// Without Bounce, a countdown stops at zero instead of running on into negative time.
    private func holdAtZero() {
        guard !settings.bounce, let main = snapshot(.main), main.isRunning, main.mode == .countdown,
              main.value(at: Date()) <= 0 else { return }
        timers.pause(id: Which.main.timerID)
        timers.setValue(id: Which.main.timerID, seconds: 0)
    }

    // MARK: - Overlay

    var overlayShowing: Bool { controls?.state.liveAlert?.id == Self.overlayAlertID }

    func setOverlay(_ change: (inout Overlay) -> Void) {
        let before = settings.overlay
        change(&settings.overlay)
        guard settings.overlay != before else { return }
        save()
        // Typing updates the stage while the overlay is showing (a beat after the last key).
        if overlayShowing {
            overlayResend?.cancel()
            overlayResend = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled, self.overlayShowing else { return }
                if self.settings.overlay.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.hideOverlay()
                } else {
                    self.showOverlay()
                }
            }
        }
    }

    func showOverlay() {
        controls?.fireAlert(
            id: Self.overlayAlertID, message: settings.overlay.text,
            behavior: settings.overlay.flash ? .flash : .persist,
            target: settings.overlay.audience ? .both : .confidence)
    }

    func hideOverlay() {
        guard overlayShowing else { return }
        controls?.dismissAlert()
    }

    // MARK: - Information

    func updateInfo(label: String, value: String, subtitle: String) {
        var info = settings.info
        let trimmedValue = value.trimmingCharacters(in: .whitespaces)
        if !info.value.isEmpty, info.value != trimmedValue {
            info.history.removeAll { $0 == info.value }
            info.history.insert(info.value, at: 0)
            info.history = Array(info.history.prefix(20))
        }
        info.label = label.trimmingCharacters(in: .whitespaces)
        info.value = trimmedValue
        info.subtitle = subtitle.trimmingCharacters(in: .whitespaces)
        settings.info = info
        save()
        publish()
    }

    func toggleInfoHidden() { settings.info.hidden.toggle(); save(); publish() }
    func setInfoTiming(_ on: Bool) { settings.info.timing = on; save(); publish() }

    // MARK: - Presets

    func storePreset(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        var main = settings.main
        if let shown = snapshot(.main), shown.mode != .countdownToTime {
            main.setSeconds = shown.mode == .countdown ? shown.durationSeconds : main.setSeconds
        }
        let preset = Preset(name: trimmed, main: main, overlayText: settings.overlay.text, info: settings.info)
        if let index = settings.presets.firstIndex(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            settings.presets[index] = Preset(id: settings.presets[index].id, name: trimmed, main: main,
                                             overlayText: preset.overlayText, info: preset.info)
        } else {
            settings.presets.append(preset)
        }
        save()
    }

    func restore(_ preset: Preset) {
        ensureTimers()
        timers.pause(id: Which.main.timerID)
        settings.main = ClockSettings(
            countsUp: preset.main.countsUp, hidden: preset.main.hidden, showsTimeOfDay: preset.main.showsTimeOfDay,
            colorHex: preset.main.colorHex, setSeconds: preset.main.setSeconds, countTo: preset.main.countTo)
        settings.overlay.text = preset.overlayText
        var info = preset.info
        info.history = settings.info.history
        settings.info = info
        save()
        if let countTo = preset.main.countTo, let time = Self.parseTimeOfDay(countTo) {
            timers.configure(id: Which.main.timerID, mode: .countdownToTime, hour: time.hour, minute: time.minute)
        } else {
            timers.configure(id: Which.main.timerID, mode: preset.main.countsUp ? .countUp : .countdown)
            timers.reset(id: Which.main.timerID)
            timers.setValue(id: Which.main.timerID, seconds: preset.main.setSeconds)
        }
        publish()
    }

    func deletePreset(_ id: String) {
        settings.presets.removeAll { $0.id == id }
        save()
    }

    // MARK: - Stage

    /// The library's Production Clock layout, made from the template the first time.
    func stageLayoutID(model: AppModel) -> String? {
        if let id = settings.layoutID, model.entries(in: .confidence).contains(where: { $0.id == id }) {
            return id
        }
        let id = model.createConfidenceLayout(from: .productionClock)
        settings.layoutID = id
        save()
        return id
    }

    // MARK: - Publishing

    var stage: ProductionClockStage {
        ProductionClockStage(
            clockName: settings.clockName,
            main: .init(timerId: Which.main.timerID, hidden: settings.main.hidden, showsTimeOfDay: settings.main.showsTimeOfDay,
                        colorHex: settings.main.colorHex, bounce: settings.bounce, flashAtZero: settings.flashAtZero),
            aux: .init(timerId: Which.aux.timerID, hidden: settings.aux.hidden, showsTimeOfDay: settings.aux.showsTimeOfDay,
                       colorHex: settings.aux.colorHex, bounce: false),
            infoLabel: settings.info.label, infoValue: settings.info.value, infoSubtitle: settings.info.subtitle,
            infoHidden: settings.info.hidden, infoTiming: settings.info.timing)
    }

    private func publish() {
        var info = render.confidenceInfo
        info.productionClock = stage
        render.confidenceInfo = info
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    // MARK: - Parsing

    /// "24:50" → 1490, "1:05:00" → 3900, "25" → 1500 (minutes), "90s" → 90.
    static func parseDuration(_ typed: String) -> TimeInterval? {
        let text = typed.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty else { return nil }
        if text.hasSuffix("s"), let seconds = Double(text.dropLast()) { return max(0, seconds) }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Double($0) }
        guard !parts.isEmpty, parts.count <= 3, parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        let values = parts.map { $0! }
        switch values.count {
        case 1: return values[0] * 60
        case 2: return values[0] * 60 + values[1]
        default: return values[0] * 3600 + values[1] * 60 + values[2]
        }
    }

    /// "11:15", "11:15 am", "7pm", "23:15" → hour (0–23) and minute.
    static func parseTimeOfDay(_ typed: String) -> (hour: Int, minute: Int)? {
        var text = typed.trimmingCharacters(in: .whitespaces).lowercased()
        var meridiem: String?
        for suffix in ["am", "pm", "a", "p"] where text.hasSuffix(suffix) {
            meridiem = String(suffix.prefix(1))
            text = String(text.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        let parts = text.split(separator: ":").map { Int($0) }
        guard (1...2).contains(parts.count), let hourValue = parts[0] else { return nil }
        let minute = parts.count == 2 ? (parts[1] ?? -1) : 0
        guard (0...59).contains(minute) else { return nil }
        var hour = hourValue
        if let meridiem {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (meridiem == "p" ? 12 : 0)
        }
        guard (0...23).contains(hour) else { return nil }
        return (hour: hour, minute: minute)
    }
}
