import SwiftUI

struct DeskLightPane: View {
    @Bindable var light: DeskLightController
    @State private var screens: [WallpaperDisplay] = []

    var body: some View {
        Group {
            if let target = light.settings.target {
                Section {
                    SettingsRow {
                        DeskPowerRow(light: light)
                            .disabled(light.busy)
                        if let problem = light.problem { InlineNotice(kind: .failure, text: problem) }
                    }
                    if target.supportsColor {
                        RGBPicker(title: "Color", rgb: Binding(
                            get: { light.pendingManual?.rgb ?? light.state?.rgb ?? 0xffffff },
                            set: { light.adjustManual(rgb: $0) }
                        ))
                        .disabled(!light.canAdjustManually)
                    }
                    if target.supportsBrightness {
                        HStack {
                            BrightnessSlider(level: Binding(
                                get: { light.pendingManual?.brightness ?? light.state?.brightness ?? 100 },
                                set: { light.adjustManual(brightness: $0) }
                            ))
                        }
                        .disabled(!light.canAdjustManually)
                    }
                } header: {
                    Text(light.settings.displayName)
                } footer: {
                    SectionFooter("Changes apply while the light is on and leave wake settings unchanged.")
                }
                automation
            }
        }
        .onAppear {
            screens = WallpaperDisplay.available().map(\.display)
            light.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = WallpaperDisplay.available().map(\.display)
        }
    }

    @ViewBuilder
    private var wallpaperOptions: some View {
        let automatic = WallpaperDisplay.resolve(screens, selected: nil, automatic: light.automaticDisplay?())
        let selection = Binding<String?>(get: { light.settings.wallpaperDisplayUUID }, set: { uuid in
            light.settings.wallpaperDisplayName = screens.first { $0.id == uuid }?.name
            light.settings.wallpaperDisplayUUID = uuid
        })
        Picker("Wallpaper display", selection: selection) {
            Text(automatic.map { "Automatic · \($0.name)" } ?? "Automatic").tag(String?.none)
            ForEach(screens) { screen in
                Text(screen.label).tag(Optional(screen.id))
            }
            if let id = selection.wrappedValue, !screens.contains(where: { $0.id == id }) {
                Text("\(light.settings.wallpaperDisplayName ?? "Selected display") (Disconnected)").tag(Optional(id))
            }
        }
        Toggle("Follow wallpaper changes while awake", isOn: Binding(
            get: { light.settings.liveWallpaper ?? false }, set: { light.settings.liveWallpaper = $0 }
        ))
    }

    private var automation: some View {
        Section {
            Toggle("Turn on when this Mac or its display wakes", isOn: $light.settings.wake)
            if light.settings.target?.supportsColor == true {
                SettingsRow {
                    Picker("Wake color", selection: $light.settings.wakeColor) {
                        Text("Unchanged").tag(DeskLightSettings.WakeColor.unchanged)
                        Text("Fixed").tag(DeskLightSettings.WakeColor.fixed)
                        Text("Match wallpaper").tag(DeskLightSettings.WakeColor.wallpaper)
                    }
                    if light.settings.wakeColor == .wallpaper { wallpaperOptions }
                    if light.settings.wakeColor != .unchanged {
                        RGBPicker(title: light.settings.wakeColor == .wallpaper ? "Fallback color" : "Fixed color",
                                  rgb: $light.settings.rgb)
                        if light.settings.rgb == 0 {
                            InlineNotice(kind: .warning, text: LightError.black.localizedDescription)
                        }
                    }
                }
            }
            if light.settings.target?.supportsBrightness == true {
                LabeledContent("Set wake brightness") {
                    HStack {
                        BrightnessSlider(level: $light.settings.brightness, label: "Wake brightness")
                            .labelsHidden()
                            .disabled(!light.settings.overrideBrightness)
                            .opacity(light.settings.overrideBrightness ? 1 : 0.55)
                        Toggle("Set wake brightness", isOn: $light.settings.overrideBrightness)
                            .labelsHidden()
                    }
                }
            }
            Toggle("Turn off when this Mac or its display sleeps", isOn: $light.settings.sleep)
            if light.settings.target?.brand != .govee && light.settings.target?.supportsBrightness == true {
                Picker("Transition", selection: $light.settings.transitionMS) {
                    Text("Instant").tag(0)
                    Text("300 ms").tag(300)
                    Text("1 second").tag(1000)
                    Text("2 seconds").tag(2000)
                    Text("5 seconds").tag(5000)
                }
            }
        } header: {
            Text("Monitor Automation")
        } footer: {
            if light.settings.target?.brand == .govee {
                SectionFooter("Govee LAN applies changes without a configurable transition.")
            }
            if light.settings.target?.supportsColor == true && light.settings.wakeColor == .wallpaper {
                SectionFooter("Automatic uses the display chosen in Display settings or the only external LG. Wake uses the fallback color if needed. Live changes only affect lights that are on.")
            }
        }
    }
}

struct DeskPowerRow: View {
    let light: DeskLightController
    var openSettings: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            if let openSettings {
                Button(action: openSettings) {
                    HStack(spacing: 14) {
                        // Size the symbol itself to the two visible lines of text.
                        Image(systemName: light.settings.isStrip ? "light.ribbon" : "lightbulb")
                            .resizable()
                            .scaledToFit()
                            .fontWeight(.regular)
                            .foregroundStyle(.primary.opacity(0.75))
                            .frame(height: 28)
                            .padding(.leading, -3)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(light.settings.displayName).font(.headline).lineLimit(1)
                                Image(systemName: "chevron.right").font(.menuActionIcon).foregroundStyle(.secondary)
                            }
                            status.font(.callout)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help("Open Lighting Settings")
            } else {
                status
            }
            Spacer(minLength: 0)
            Button { light.refresh() } label: {
                Image(systemName: "arrow.clockwise")
                    .font(openSettings == nil ? .body : .menuActionIcon)
            }
            .buttonStyle(.borderless)
            .help("Refresh light status")
            .accessibilityLabel("Refresh light status")
            .disabled(light.busy)
            .opacity(light.busy ? 0 : 1)
            .accessibilityHidden(light.busy)
            .overlay {
                if light.busy {
                    ActivityRing(color: .primary)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Updating \(light.settings.displayName)")
                }
            }
            if let state = light.state {
                Toggle(light.settings.displayName, isOn: Binding(
                    get: { state.on }, set: { light.run(.init(power: $0)) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(light.busy)
            } else {
                // Keep both commands available when the strip hasn't reported its power.
                HStack {
                    Button("On") { light.run(.init(power: true)) }
                    Button("Off") { light.run(.init(power: false)) }
                }
                .disabled(light.busy)
            }
        }
    }

    private var status: some View {
        Text(light.state.map { $0.on ? (light.settings.target?.supportsBrightness == true ? "On · \($0.brightness)%" : "On") : "Off" } ?? "Unknown")
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }
}

private struct BrightnessSlider: View {
    @Binding var level: Int
    var label: LocalizedStringKey = "Brightness"
    @Environment(\.layoutDirection) private var direction

    private func adjust(by delta: Int) {
        level = min(100, max(1, level + delta))
    }

    var body: some View {
        // A stepped slider draws a tick for every percent. Round at the binding instead.
        Slider(value: Binding(get: { Double(level) }, set: { level = Int($0.rounded()) }), in: 1...100) {
            Text(label)
        }
        .accessibilityValue("\(level)%")
        .accessibilityAdjustableAction { action in
            adjust(by: action == .increment ? 1 : -1)
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            let forward: KeyEquivalent = direction == .leftToRight ? .rightArrow : .leftArrow
            adjust(by: press.key == .upArrow || press.key == forward ? 1 : -1)
            return .handled
        }
        Text("\(level)%").monospacedDigit().frame(width: 46)
    }
}

private struct RGBPicker: View {
    let title: String
    @Binding var rgb: Int

    var body: some View {
        ColorPicker(title, selection: Binding(get: {
            Color(.sRGB, red: Double(rgb >> 16 & 255) / 255,
                  green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
        }, set: { value in
            guard let color = NSColor(value).usingColorSpace(.sRGB) else { return }
            func byte(_ component: CGFloat) -> Int { Int((min(1, max(0, component)) * 255).rounded()) }
            rgb = byte(color.redComponent) << 16 | byte(color.greenComponent) << 8 | byte(color.blueComponent)
        }), supportsOpacity: false)
    }
}
