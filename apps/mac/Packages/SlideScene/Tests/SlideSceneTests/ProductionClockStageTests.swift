import Foundation
import PresenterCore
import Testing
@testable import SlideScene

private let now = Date(timeIntervalSince1970: 1_784_800_000)

private func stage(
    main: ProductionClockStage.Clock = .init(timerId: "main", colorHex: "#FF3B30FF"),
    aux: ProductionClockStage.Clock = .init(timerId: "aux"),
    infoHidden: Bool = false, infoTiming: Bool = false
) -> ProductionClockStage {
    ProductionClockStage(main: main, aux: aux, infoValue: "ALPHA", infoSubtitle: "Session 1",
                  infoHidden: infoHidden, infoTiming: infoTiming)
}

private func countdown(_ id: String, duration: TimeInterval, ranFor elapsed: TimeInterval) -> TimerSnapshot {
    TimerSnapshot(id: id, name: id, mode: .countdown, isRunning: true,
                  runningSince: now.addingTimeInterval(-elapsed), durationSeconds: duration)
}

private func link(_ field: ProductionClockStage.Field) -> TextLink {
    TextLink(source: .productionClock, sourceObjectName: field.rawValue)
}

@Test func digitsKeepALeadingZero() {
    #expect(ProductionClockStage.digits(90) == "01:30")
    #expect(ProductionClockStage.digits(1490) == "24:50")
    #expect(ProductionClockStage.digits(3900) == "1:05:00")
    #expect(ProductionClockStage.digits(-42) == "-00:42")
    #expect(ProductionClockStage.digits(0) == "00:00")
}

@Test func mainAndAuxReadTheirTimers() {
    var info = ConfidenceInfo(timers: [
        countdown("main", duration: 1500, ranFor: 10),
        TimerSnapshot(id: "aux", name: "aux", mode: .countUp, banked: 90),
    ])
    info.productionClock = stage()
    #expect(LinkedText.resolve(link(.main), info: info, at: now) == "24:50")
    #expect(LinkedText.resolve(link(.aux), info: info, at: now) == "01:30")
    #expect(LinkedText.resolve(link(.clockName), info: info, at: now) == "MASTER TIME")
    #expect(LinkedText.resolve(link(.infoValue), info: info, at: now) == "ALPHA")
    #expect(LinkedText.resolve(link(.infoSubtitle), info: info, at: now) == "(Session 1)")
}

@Test func bounceRunsPastZeroAndOffItHoldsAtZero() {
    var info = ConfidenceInfo(timers: [countdown("main", duration: 60, ranFor: 102)])
    info.productionClock = stage()
    #expect(LinkedText.resolve(link(.main), info: info, at: now) == "-00:42")
    info.productionClock = stage(main: .init(timerId: "main", bounce: false))
    #expect(LinkedText.resolve(link(.main), info: info, at: now) == "00:00")
}

@Test func hiddenPartsLeaveTheStageEmpty() {
    var info = ConfidenceInfo(timers: [countdown("main", duration: 60, ranFor: 0)])
    info.productionClock = stage(main: .init(timerId: "main", hidden: true), infoHidden: true)
    #expect(LinkedText.resolve(link(.main), info: info, at: now) == nil)
    #expect(LinkedText.resolve(link(.infoLabel), info: info, at: now) == nil)
    #expect(LinkedText.resolve(link(.infoSubtitle), info: info, at: now) == nil)
}

@Test func timingAddsTheMainTimeAfterTheSubtitle() {
    var info = ConfidenceInfo(timers: [countdown("main", duration: 600, ranFor: 0)])
    info.productionClock = stage(infoTiming: true)
    #expect(LinkedText.resolve(link(.infoSubtitle), info: info, at: now) == "(Session 1) 10:00")
}

@Test func flashAtZeroBlinksOnTheOffSecond() {
    var info = ConfidenceInfo(timers: [countdown("main", duration: 60, ranFor: 70)])
    info.productionClock = stage(main: .init(timerId: "main", flashAtZero: true))
    let on = LinkedText.resolve(link(.main), info: info, at: now)
    let off = LinkedText.resolve(link(.main), info: info, at: now.addingTimeInterval(1))
    #expect([on, off].contains(""))
    #expect([on, off].contains { $0?.hasPrefix("-00:") == true })
}

@Test func timerColorComesFromProductionClock() {
    var info = ConfidenceInfo(timers: [countdown("main", duration: 60, ranFor: 0)])
    info.productionClock = stage(main: .init(timerId: "main", colorHex: "#00FF00FF"))
    #expect(LinkedText.warningColorHex(for: link(.main), info: info, at: now) == "#00FF00FF")
    #expect(LinkedText.warningColorHex(for: link(.infoValue), info: info, at: now) == nil)
}

@Test func theProductionClockTemplateReadsEveryField() {
    let layout = ConfidenceLayoutTemplate.productionClock.make(name: "Production Clock")
    let fields = Set(layout.objects.compactMap { $0.textLink?.source == .productionClock ? $0.textLink?.sourceObjectName : nil })
    #expect(fields == Set(ProductionClockStage.Field.allCases.map(\.rawValue)))
}
