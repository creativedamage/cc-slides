import Foundation

/// What the Production Clock module puts on stage. Stage layouts read it through `.productionClock` text links, with the
/// link's `sourceObjectName` naming the field: `main`, `aux`, `clockName`, `infoLabel`, `infoValue` or
/// `infoSubtitle`. The clocks themselves are ordinary timers (`timerId`), so they also show in Timers.
public struct ProductionClockStage: Sendable, Equatable {

    public struct Clock: Sendable, Equatable {
        public var timerId: String
        public var hidden: Bool
        /// Shows the time of day instead of the timer.
        public var showsTimeOfDay: Bool
        public var colorHex: String
        /// Keeps counting past zero (-00:42); off, a countdown holds at 00:00.
        public var bounce: Bool
        public var flashAtZero: Bool

        public init(
            timerId: String, hidden: Bool = false, showsTimeOfDay: Bool = false,
            colorHex: String = "#FFFFFFFF", bounce: Bool = true, flashAtZero: Bool = false
        ) {
            self.timerId = timerId
            self.hidden = hidden
            self.showsTimeOfDay = showsTimeOfDay
            self.colorHex = colorHex
            self.bounce = bounce
            self.flashAtZero = flashAtZero
        }
    }

    public var clockName: String
    public var main: Clock
    public var aux: Clock
    public var infoLabel: String
    public var infoValue: String
    public var infoSubtitle: String
    public var infoHidden: Bool
    /// Adds the main time after the subtitle ("Timing (-T)").
    public var infoTiming: Bool

    public init(
        clockName: String = "MASTER TIME",
        main: Clock, aux: Clock,
        infoLabel: String = "INFORMATION", infoValue: String = "", infoSubtitle: String = "",
        infoHidden: Bool = false, infoTiming: Bool = false
    ) {
        self.clockName = clockName
        self.main = main
        self.aux = aux
        self.infoLabel = infoLabel
        self.infoValue = infoValue
        self.infoSubtitle = infoSubtitle
        self.infoHidden = infoHidden
        self.infoTiming = infoTiming
    }

    public enum Field: String, CaseIterable, Sendable {
        case main, aux, clockName, infoLabel, infoValue, infoSubtitle

        public var title: String {
            switch self {
            case .main: "Main Time"
            case .aux: "Aux Time"
            case .clockName: "Clock Name"
            case .infoLabel: "Information Label"
            case .infoValue: "Information Value"
            case .infoSubtitle: "Information Subtitle"
            }
        }
    }

    public func clock(_ field: Field) -> Clock? {
        switch field {
        case .main: main
        case .aux: aux
        default: nil
        }
    }

    /// The seconds a clock shows (nil for time of day), after bounce.
    public func seconds(_ clock: Clock, timers: [TimerSnapshot], at date: Date) -> TimeInterval? {
        guard !clock.showsTimeOfDay, let timer = timers.first(where: { $0.id == clock.timerId }) else { return nil }
        let value = timer.value(at: date)
        if !clock.bounce, timer.mode != .countUp, value < 0 { return 0 }
        return value
    }

    public func text(_ field: Field, timers: [TimerSnapshot], at date: Date) -> String? {
        switch field {
        case .clockName: return clockName.isEmpty ? nil : clockName
        case .infoLabel: return infoHidden || infoLabel.isEmpty ? nil : infoLabel
        case .infoValue: return infoHidden || infoValue.isEmpty ? nil : infoValue
        case .infoSubtitle:
            guard !infoHidden else { return nil }
            var parts: [String] = []
            if !infoSubtitle.isEmpty { parts.append("(\(infoSubtitle))") }
            if infoTiming, let seconds = seconds(main, timers: timers, at: date) {
                parts.append(Self.digits(seconds))
            }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        case .main, .aux:
            guard let clock = clock(field), !clock.hidden else { return nil }
            if clock.showsTimeOfDay { return Self.timeOfDay(date) }
            guard let timer = timers.first(where: { $0.id == clock.timerId }),
                  let seconds = seconds(clock, timers: timers, at: date) else { return nil }
            if clock.flashAtZero, !timer.isIdle, timer.mode != .countUp, seconds <= 0,
               Int(date.timeIntervalSince1970.rounded(.down)) % 2 == 1 {
                return ""
            }
            return Self.digits(seconds)
        }
    }

    /// The Production Clock's digits: 01:30, 1:05:00, -00:42.
    public static func digits(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.towardZero))
        let magnitude = abs(total)
        let sign = total < 0 ? "-" : ""
        if magnitude >= 3600 {
            return String(format: "%@%d:%02d:%02d", sign, magnitude / 3600, (magnitude / 60) % 60, magnitude % 60)
        }
        return String(format: "%@%02d:%02d", sign, magnitude / 60, magnitude % 60)
    }

    static func timeOfDay(_ date: Date) -> String {
        LinkedText.clockString(date, format: "h:mm:ss")
    }

    public static let preview = ProductionClockStage(
        main: Clock(timerId: "", colorHex: "#FF0000FF"),
        aux: Clock(timerId: ""),
        infoValue: "ALPHA", infoSubtitle: "Session 1"
    )
}
