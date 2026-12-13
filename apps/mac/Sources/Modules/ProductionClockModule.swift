import AppKit
import PresenterCore
import SlideScene
import SwiftUI

/// The Production Clock's control panel: Main and Aux time, the overlay message, the information box, presets and the stage
/// screens. Everything here drives ProductionClockController, which uses the app's own timers, stage messages and
/// confidence layouts.
struct ProductionClockModule: View {
    let model: AppModel
    let controls: ServiceControls

    @Environment(\.confidenceMonitor) private var confidence
    @Environment(\.runOnly) private var runOnly
    @AppStorage("appMode") private var appModeRaw = AppMode.edit.rawValue

    private var clock: ProductionClockController { controls.productionClock }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ProductionClockStagePreview(controller: clock, timers: controls.timers)
            stageScreens
            ProductionClockClockPanel(controller: clock, which: .main)
            ProductionClockClockPanel(controller: clock, which: .aux)
            ProductionClockOverlayPanel(controller: clock)
            ProductionClockInfoPanel(controller: clock)
            ProductionClockPresetsPanel(controller: clock)
        }
    }

    // MARK: Stage screens

    @ViewBuilder
    private var stageScreens: some View {
        VStack(alignment: .leading, spacing: 6) {
            ModuleHeaderBar {
                ModuleSectionLabel("Stage")
            } trailing: {
                if !runOnly, let id = clock.settings.layoutID,
                   model.entries(in: .confidence).contains(where: { $0.id == id }) {
                    Button("Edit Layout") {
                        model.openInEditor(entryID: id)
                        appModeRaw = AppMode.edit.rawValue
                    }
                    .controlSize(.small)
                    .help("Change the stage look: sizes, colors, fonts and boxes. The texts keep reading the Production Clock.")
                }
            }
            if let confidence, !confidence.confidenceScreens.isEmpty {
                ForEach(confidence.confidenceScreens, id: \.id) { screen in
                    let showing = clock.settings.layoutID != nil && confidence.assignments[screen.id] == clock.settings.layoutID
                    Toggle(isOn: Binding(
                        get: { showing },
                        set: { on in
                            if on {
                                if let id = clock.stageLayoutID(model: model) {
                                    confidence.setLayout(id, forScreen: screen.id)
                                }
                            } else {
                                confidence.setLayout(nil, forScreen: screen.id)
                            }
                        }
                    )) {
                        Text("Show the Production Clock on \(screen.name)")
                            .font(.system(size: 12))
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            } else {
                Text("No stage screens. Give a screen the Confidence Monitor role in Screen Configuration, then turn the Production Clock on for it here. NDI and other outputs can show it the same way.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            HStack(spacing: 6) {
                Text("Clock name")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ProductionClockCommitField(placeholder: "MASTER TIME", value: clock.settings.clockName) { clock.setClockName($0) }
            }
        }
    }
}

// MARK: - Preview

/// What the stage shows, drawn like the Production Clock layout: the clock name, Aux, the information box and Main.
struct ProductionClockStagePreview: View {
    let controller: ProductionClockController
    let timers: TimersController

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let stage = controller.stage
            let snapshots = timers.timers
            GeometryReader { geo in
                let unit = geo.size.width / 1920
                ZStack(alignment: .topLeading) {
                    Color(white: 0.17)
                    text(stage, .clockName, snapshots, context.date, size: 56 * unit, color: Color(white: 0.65), bold: true)
                        .frame(width: 1800 * unit, height: 76 * unit).offset(x: 60 * unit, y: 24 * unit)
                    box(unit, y: 112, height: 236)
                    text(stage, .aux, snapshots, context.date, size: 190 * unit, color: Color(productionClockHex: stage.aux.colorHex), mono: true)
                        .frame(width: 1720 * unit, height: 212 * unit).offset(x: 100 * unit, y: 124 * unit)
                    box(unit, y: 372, height: 262)
                    VStack(spacing: 0) {
                        text(stage, .infoLabel, snapshots, context.date, size: 58 * unit, color: .white, bold: true)
                            .frame(height: 70 * unit)
                        text(stage, .infoValue, snapshots, context.date, size: 92 * unit, color: Color(red: 1, green: 0.84, blue: 0.04), bold: true)
                            .frame(height: 104 * unit)
                        text(stage, .infoSubtitle, snapshots, context.date, size: 54 * unit, color: Color(red: 1, green: 0.62, blue: 0.04))
                            .frame(height: 66 * unit)
                    }
                    .frame(width: 1720 * unit).offset(x: 100 * unit, y: 384 * unit)
                    box(unit, y: 658, height: 398)
                    text(stage, .main, snapshots, context.date, size: 340 * unit, color: Color(productionClockHex: stage.main.colorHex), mono: true)
                        .frame(width: 1720 * unit, height: 370 * unit).offset(x: 100 * unit, y: 672 * unit)
                    if controller.overlayShowing, !controller.settings.overlay.text.isEmpty {
                        Text(controller.settings.overlay.text)
                            .font(.system(size: 64 * unit, weight: .bold))
                            .foregroundStyle(.black)
                            .lineLimit(2)
                            .minimumScaleFactor(0.4)
                            .padding(.horizontal, 30 * unit)
                            .frame(width: 1920 * unit, height: 120 * unit)
                            .background(Color.yellow)
                    }
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .accessibilityLabel("Stage preview")
    }

    private func box(_ unit: CGFloat, y: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 24 * unit)
            .stroke(Color(white: 0.85), lineWidth: max(1, 3 * unit))
            .frame(width: 1800 * unit, height: height * unit)
            .offset(x: 60 * unit, y: y * unit)
    }

    private func text(
        _ stage: ProductionClockStage, _ field: ProductionClockStage.Field, _ timers: [TimerSnapshot], _ date: Date,
        size: CGFloat, color: Color, bold: Bool = false, mono: Bool = false
    ) -> some View {
        Text(stage.text(field, timers: timers, at: date) ?? "")
            .font(.system(size: max(4, size), weight: bold ? .bold : .regular))
            .monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.3)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - Main / Aux

struct ProductionClockClockPanel: View {
    let controller: ProductionClockController
    let which: ProductionClockController.Which

    @State private var typed = ""
    @State private var adjustment = ""
    @State private var problem: String?

    var body: some View {
        let settings = controller.clock(which)
        let running = controller.snapshot(which)?.isRunning == true
        VStack(alignment: .leading, spacing: 6) {
            ModuleHeaderBar {
                ModuleSectionLabel(which.title)
            } trailing: {
                ColorPicker("Timer Color", selection: Binding(
                    get: { Color(productionClockHex: settings.colorHex) },
                    set: { controller.setColor(which, $0.productionClockHex) }
                ), supportsOpacity: false)
                .labelsHidden()
                .help("Timer Color on stage")
            }
            HStack(spacing: 6) {
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    Text(display(at: context.date))
                        .font(.system(size: which == .main ? 40 : 30, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color(productionClockHex: settings.colorHex).opacity(settings.hidden ? 0.35 : 1))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(Color.black, in: RoundedRectangle(cornerRadius: 5))
                }
                VStack(spacing: 2) {
                    directionButton("chevron.up", up: true, on: settings.countsUp && settings.countTo == nil)
                    directionButton("chevron.down", up: false, on: !settings.countsUp && settings.countTo == nil)
                }
            }
            HStack(spacing: 6) {
                TextField(which == .main ? "24:50" : "01:30", text: $typed)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(apply)
                    .help("A time like 24:50 or 1:05:00, or minutes (25). Return sets it.")
                Button("Set", action: apply)
                Button("Count to Time") {
                    problem = controller.countTo(which, typed) ? nil : "Type a time of day, like 11:15 or 7:30 pm."
                }
                .help("Counts down to the time of day typed in the field")
            }
            if let problem {
                Text(problem).font(.caption2).foregroundStyle(.orange)
            }
            HStack(spacing: 6) {
                Button(running ? "Stop" : "Start") { controller.startStop(which) }
                    .tint(running ? .red : .green)
                    .buttonStyle(.borderedProminent)
                Toggle("Hide", isOn: Binding(get: { settings.hidden }, set: { _ in controller.toggleHidden(which) }))
                    .toggleStyle(.button)
                Toggle("Current Time", isOn: Binding(get: { settings.showsTimeOfDay }, set: { _ in controller.toggleTimeOfDay(which) }))
                    .toggleStyle(.button)
                Button("Reset") { controller.reset(which) }
            }
            .controlSize(.small)
            HStack(spacing: 6) {
                Text("Adjustments")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("1:00", text: $adjustment)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 64)
                    .help("How much − and + change the clock. Empty means one minute.")
                Button { controller.adjust(which, adjustment, sign: -1) } label: { Image(systemName: "minus") }
                    .help("Take time off")
                Button { controller.adjust(which, adjustment, sign: 1) } label: { Image(systemName: "plus") }
                    .help("Add time")
                Spacer()
            }
            .controlSize(.small)
            if which == .main {
                HStack(spacing: 12) {
                    Toggle("Bounce", isOn: Binding(get: { controller.settings.bounce }, set: { controller.setBounce($0) }))
                        .help("Keeps counting past zero (-00:42). Off, the countdown stops at 00:00.")
                    Toggle("Flash at Zero", isOn: Binding(get: { controller.settings.flashAtZero }, set: { controller.setFlashAtZero($0) }))
                        .help("The main time blinks on stage once it reaches zero")
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
            }
        }
    }

    private func display(at date: Date) -> String {
        let stage = controller.stage
        var clock = which == .main ? stage.main : stage.aux
        clock.hidden = false
        clock.flashAtZero = false
        let field: ProductionClockStage.Field = which == .main ? .main : .aux
        var unhidden = stage
        if which == .main { unhidden.main = clock } else { unhidden.aux = clock }
        return unhidden.text(field, timers: controller.snapshot(which).map { [$0] } ?? [], at: date) ?? "--:--"
    }

    private func directionButton(_ symbol: String, up: Bool, on: Bool) -> some View {
        Button { controller.setCountsUp(which, up) } label: {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .frame(width: 18, height: 14)
                .foregroundStyle(on ? Color.accentColor : Color.secondary)
        }
        .buttonStyle(.plain)
        .help(up ? "Count up" : "Count down")
    }

    private func apply() {
        guard !typed.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        problem = controller.set(which, typed) ? nil : "Type a time like 24:50, 1:05:00 or 25."
    }
}

// MARK: - Overlay

struct ProductionClockOverlayPanel: View {
    let controller: ProductionClockController

    var body: some View {
        let overlay = controller.settings.overlay
        let showing = controller.overlayShowing
        VStack(alignment: .leading, spacing: 6) {
            ModuleSectionLabel("Overlay")
            TextEditor(text: Binding(
                get: { overlay.text },
                set: { value in controller.setOverlay { $0.text = value } }
            ))
            .font(.system(size: 13))
            .frame(minHeight: 54, maxHeight: 90)
            .scrollContentBackground(.hidden)
            .padding(4)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
            .help("The message for the stage. While it's showing, typing updates the stage.")
            HStack(spacing: 10) {
                Toggle("Flash", isOn: Binding(get: { overlay.flash }, set: { on in controller.setOverlay { $0.flash = on } }))
                Toggle("Audience too", isOn: Binding(get: { overlay.audience }, set: { on in controller.setOverlay { $0.audience = on } }))
                    .help("Also show the message on the audience screens")
                Spacer()
                Button(showing ? "Hide Overlay" : "Show Overlay") {
                    if showing { controller.hideOverlay() } else { controller.showOverlay() }
                }
                .buttonStyle(.borderedProminent)
                .tint(showing ? .orange : .accentColor)
                .disabled(!showing && overlay.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .toggleStyle(.checkbox)
            .controlSize(.small)
        }
    }
}

// MARK: - Information

struct ProductionClockInfoPanel: View {
    let controller: ProductionClockController

    @State private var label = ""
    @State private var value = ""
    @State private var subtitle = ""
    @State private var loaded = false

    var body: some View {
        let info = controller.settings.info
        VStack(alignment: .leading, spacing: 6) {
            ModuleHeaderBar {
                ModuleSectionLabel("Information")
            } trailing: {
                Toggle("Hide", isOn: Binding(get: { info.hidden }, set: { _ in controller.toggleInfoHidden() }))
                    .toggleStyle(.button)
                    .controlSize(.small)
            }
            TextField("INFORMATION", text: $label).textFieldStyle(.roundedBorder)
            HStack(spacing: 4) {
                TextField("ALPHA", text: $value).textFieldStyle(.roundedBorder)
                    .onSubmit(update)
                if !info.history.isEmpty {
                    Menu {
                        ForEach(info.history, id: \.self) { earlier in
                            Button(earlier) { value = earlier; update() }
                        }
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Earlier values")
                }
            }
            TextField("Subtitle (Session 1)", text: $subtitle).textFieldStyle(.roundedBorder)
                .onSubmit(update)
            HStack {
                Toggle("Timing (-T)", isOn: Binding(get: { info.timing }, set: { controller.setInfoTiming($0) }))
                    .toggleStyle(.checkbox)
                    .help("Adds the main time after the subtitle")
                Spacer()
                Button("Update", action: update)
                    .buttonStyle(.borderedProminent)
                    .disabled(label == info.label && value == info.value && subtitle == info.subtitle)
            }
            .controlSize(.small)
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            label = info.label
            value = info.value
            subtitle = info.subtitle
        }
    }

    private func update() {
        controller.updateInfo(label: label, value: value, subtitle: subtitle)
    }
}

// MARK: - Presets

struct ProductionClockPresetsPanel: View {
    let controller: ProductionClockController

    @State private var naming = false
    @State private var name = ""

    var body: some View {
        let presets = controller.settings.presets
        VStack(alignment: .leading, spacing: 6) {
            ModuleSectionLabel("Presets")
            HStack(spacing: 6) {
                Menu("Restore a Preset…") {
                    ForEach(presets) { preset in
                        Button(preset.name) { controller.restore(preset) }
                    }
                    if !presets.isEmpty {
                        Divider()
                        Menu("Delete") {
                            ForEach(presets) { preset in
                                Button(preset.name, role: .destructive) { controller.deletePreset(preset.id) }
                            }
                        }
                    }
                }
                .disabled(presets.isEmpty)
                .fixedSize()
                Button("Store Current as Preset…") { name = ""; naming = true }
            }
            .controlSize(.small)
            if naming {
                HStack(spacing: 6) {
                    TextField("Preset name", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(store)
                    Button("Save", action: store)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Cancel") { naming = false }
                }
                .controlSize(.small)
            }
            Text("A preset keeps the main time, the overlay text and the information box. Storing under an existing name replaces it.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private func store() {
        controller.storePreset(named: name)
        naming = false
    }
}

// MARK: - Helpers

/// A text field that saves when you press Return or leave it.
private struct ProductionClockCommitField: View {
    let placeholder: String
    let value: String
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.roundedBorder)
            .focused($focused)
            .onSubmit { commit(text) }
            .onChange(of: focused) { _, now in if !now, text != value { commit(text) } }
            .onAppear { text = value }
            .onChange(of: value) { _, now in if !focused { text = now } }
    }
}

extension Color {
    /// From "#RRGGBB" or "#RRGGBBAA".
    init(productionClockHex hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt64(digits, radix: 16) ?? 0xFFFFFFFF
        let rgba = digits.count == 6 ? (value << 8) | 0xFF : value
        self.init(
            .sRGB,
            red: Double((rgba >> 24) & 0xFF) / 255, green: Double((rgba >> 16) & 0xFF) / 255,
            blue: Double((rgba >> 8) & 0xFF) / 255, opacity: Double(rgba & 0xFF) / 255)
    }

    /// "#RRGGBBFF", the form layouts store.
    var productionClockHex: String {
        let color = NSColor(self).usingColorSpace(.sRGB) ?? .white
        return String(
            format: "#%02X%02X%02XFF",
            Int((color.redComponent * 255).rounded()), Int((color.greenComponent * 255).rounded()),
            Int((color.blueComponent * 255).rounded()))
    }
}
