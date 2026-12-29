import SwiftUI

extension Font {
    static let menuActionIcon = Font.system(size: 14, weight: .regular)
}

/// The popover shown from the menu bar: status, the controls used every day, and a way into
/// Settings.
///
/// Only the footer buttons have their own glass on the panel.
struct MenuBarView: View {
    static let width: CGFloat = 340
    private static let wordmark = Bundle.main.url(forResource: "LGOLED", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }
    fileprivate static let contentInset: CGFloat = 18
    fileprivate static let actionGap: CGFloat = 12
    private static let footerInset: CGFloat = 8
    // Keep the panel and the footer controls concentric at both bottom corners.
    static let cornerRadius = MenuFooter.height / 2 + footerInset
    let controller: TVController
    let displayLock: DisplayLockController?
    let softwareUpdates: SoftwareUpdateController?
    let onOpenSettings: (SettingsWindowController.Pane?) -> Void

    @State private var actionProblem: String?

    init(
        controller: TVController,
        displayLock: DisplayLockController? = nil,
        softwareUpdates: SoftwareUpdateController? = nil,
        onOpenSettings: @escaping (SettingsWindowController.Pane?) -> Void = { _ in }
    ) {
        self.controller = controller
        self.displayLock = displayLock
        self.softwareUpdates = softwareUpdates
        self.onOpenSettings = onOpenSettings
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 0) {
                ConnectionStatusView(presentation: controller.connectionPresentation)
                if controller.configuration != nil, controller.capabilities?.reportsOLED == true,
                   let mark = Self.wordmark {
                    Image(nsImage: mark)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 20)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.top, 2.5)
                        .padding(.leading, 8)
                        .padding(.trailing, 0.5)
                        .accessibilityHidden(true)
                }
            }

            notices

            VStack(alignment: .leading, spacing: Self.actionGap) {
                #if LOCAL_ARYLIC_BUILD
                if !controller.speakers.isEmpty || controller.arylicSettings != nil || controller.controlsSpeaker {
                    VolumeTargetPicker(controller: controller, label: "Volume")
                        .menuField("Volume")
                }
                #endif
                if controller.connectionState.isConnected || controller.controlsSpeaker {
                    VolumeControls(controller: controller, iconFont: .menuActionIcon)
                        .id(controller.audioGeneration)
                }
                if controller.configuration == nil {
                    Button("Set Up TV…") { onOpenSettings(.tv) }
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if controller.connectionState.isConnected {
                    ConnectedControls(controller: controller)
                } else {
                    DisconnectedControls(controller: controller, report: { actionProblem = $0 })
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Self.actionGap)
            .background {
                Color.primary.opacity(0.085).padding(.horizontal, -Self.contentInset)
            }

            ForEach(controller.lighting.lights) { light in
                if light.id != controller.lighting.lights.first?.id { Divider() }
                DeskPowerRow(light: light, openSettings: {
                    controller.lighting.selectedID = light.id
                    onOpenSettings(.lighting)
                })
                    .onAppear { light.refresh() }
                if let problem = light.problem {
                    InlineNotice(kind: .failure, text: problem)
                }
            }

            if !controller.lighting.lights.isEmpty { Divider() }
            MenuFooter(softwareUpdates: softwareUpdates) { onOpenSettings(nil) }
                .padding(.horizontal, Self.footerInset - Self.contentInset)
        }
        .padding(.horizontal, Self.contentInset)
        .padding(.top, 16)
        .padding(.bottom, Self.footerInset)
        .frame(width: Self.width)
        .onChange(of: controller.connectionState.isConnected) { actionProblem = nil }
    }

    @ViewBuilder
    private var notices: some View {
        if let actionProblem {
            HStack(alignment: .top) {
                InlineNotice(kind: .failure, text: actionProblem)
                Spacer(minLength: 4)
                Button {
                    self.actionProblem = nil
                } label: {
                    Image(systemName: "xmark").font(.menuActionIcon)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Dismiss")
            }
        }

        if controller.pixelRefreshStartedAt != nil {
            InlineNotice(kind: .info, text: "The TV is off so its pixel refresh can run. It comes back by itself when you return, or in a few minutes.")
        }

        if !controller.suspendedAutomation.isEmpty {
            InlineNotice(kind: .warning, text: "Some automation is paused to stop a loop.")
            Button("Review in Settings…") { onOpenSettings(.automation) }
                .buttonStyle(.link)
        }

        if case .paused = displayLock?.status {
            InlineNotice(kind: .warning, text: "Display Lock is paused.")
            Button("Review in Settings…") { onOpenSettings(.display) }
                .buttonStyle(.link)
        }
    }

}

private extension View {
    func menuField(_ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).frame(width: 64, alignment: .leading)
            VStack(alignment: .leading) {
                self.labelsHidden().pickerStyle(.menu).buttonStyle(.borderless)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

private func powerTitle(_ text: String) -> some View {
    Text(text).frame(maxWidth: .infinity)
}

private struct MenuHover<Boundary: Shape>: ViewModifier {
    let boundary: Boundary
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func body(content: Content) -> some View {
        // Keep the bordered button's native focus, keyboard and pressed states.
        content
            .overlay {
                boundary
                    .fill(colorScheme == .dark ? Color.white : Color.black)
                    .opacity(enabled && hovering ? 0.12 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: hovering)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onHover { hovering = $0 }
    }
}

private extension View {
    // Measure the styled button so the symbol follows the native cap even if
    // the OS changes the control height or its internal label margins.
    func leadingPowerIcon(_ symbol: String, prominent: Bool = false) -> some View {
        overlay {
            GeometryReader { geometry in
                Image(systemName: symbol).font(.menuActionIcon)
                    .foregroundStyle(prominent ? Color.white : Color.primary.opacity(0.75))
                    .frame(width: geometry.size.height, height: geometry.size.height)
                    // The crescent carries its weight toward the lower left.
                    .offset(x: symbol == "moon.fill" ? 3.5 : 3, y: symbol == "moon.fill" ? -0.5 : 0)
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
        .modifier(MenuHover(boundary: RoundedRectangle(cornerRadius: 6, style: .continuous)))
    }
}

// MARK: - Disconnected

private struct DisconnectedControls: View {
    let controller: TVController
    let report: (String?) -> Void

    @State private var isWaking = false
    @State private var isConnecting = false

    var body: some View {
        HStack(spacing: 8) {
            Button {
                report(nil)
                isWaking = true
                Task {
                    defer { isWaking = false }
                    await controller.ensureTVAwake(reason: "manualWake", requiresWakePreference: false)
                    if !controller.connectionState.isConnected && !controller.connectionState.isTransitioning {
                        report("The TV did not answer after waking it. Check that it has power and that “Turn on via Wi-Fi” is on.")
                    }
                }
            } label: {
                powerTitle("Turn On")
            }
            .leadingPowerIcon("power", prominent: true)
            // The one tinted control in this state. On the system's glass popover, emphasis
            // comes from a single coloured background, not from colouring several controls.
            .buttonStyle(.borderedProminent)
            .disabled(isWaking || isConnecting)

            Button {
                report(nil)
                isConnecting = true
                Task {
                    defer { isConnecting = false }
                    do {
                        try await controller.connect()
                    } catch {
                        report(error.localizedDescription)
                    }
                }
            } label: {
                powerTitle("Connect")
            }
            .leadingPowerIcon("link")
            .disabled(isWaking || isConnecting || controller.connectionState.isTransitioning)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 6))
        .controlSize(.large)

        if isWaking {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Turning the TV on…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Connected

private struct ConnectedControls: View {
    let controller: TVController
    private enum Control { case input, power }
    @State private var pending: Control?
    @State private var failure: (control: Control, message: String)?
    @State private var confirming = false

    var body: some View {
        Picker("Input", selection: inputBinding) {
            if controller.currentInput == nil {
                Text("TV app").tag(TVInputType?.none)
            }
            ForEach(controller.inputChoices, id: \.input) { choice in
                Text(choice.title).tag(TVInputType?.some(choice.input))
            }
        }
        .menuField("Input")
        .disabled(pending != nil)
        notice(for: .input)

        TVOutputPicker(controller: controller)
            .menuField("TV audio")
            .disabled(pending != nil)
            .onChange(of: controller.soundOutput) { confirming = false }

        HStack(spacing: MenuBarView.actionGap) {
            if confirming {
                Button { confirming = false } label: { Text("Cancel").frame(maxWidth: .infinity) }
                Button(role: .destructive) {
                    perform(.power) { try await controller.powerOffFromMenu() }
                } label: { Text("Turn TV Off").frame(maxWidth: .infinity) }
            } else {
                Button { confirming = true } label: {
                    powerTitle("Turn TV Off")
                }
                .leadingPowerIcon("power")
                Button {
                    let turnOn = controller.isScreenOff
                    perform(.power) {
                        try await controller.setScreenFromMenu(on: turnOn)
                    }
                } label: {
                    powerTitle(controller.isScreenOff ? "Screen On" : "Screen Off")
                }
                .leadingPowerIcon(controller.isScreenOff ? "sun.max" : "moon.fill")
            }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 6))
        .controlSize(.large)
        .padding(.horizontal, MenuBarView.actionGap - MenuBarView.contentInset)
        // The TV audio picker already contributes one Retina pixel below the text.
        .padding(.top, -0.5)
        .disabled(pending != nil)
        .onDisappear { confirming = false }
        .onChange(of: controller.foreground) { confirming = false }
        notice(for: .power)
    }

    @ViewBuilder private func notice(for control: Control) -> some View {
        if let failure, failure.control == control {
            InlineNotice(kind: .failure, text: failure.message)
        }
    }

    private func perform(_ control: Control, _ action: @escaping () async throws -> Void) {
        failure = nil
        confirming = false
        pending = control
        Task {
            defer { pending = nil }
            do { try await action() }
            catch { failure = (control, error.localizedDescription) }
        }
    }

    private var inputBinding: Binding<TVInputType?> {
        Binding(
            get: { controller.currentInput },
            set: { newValue in
                guard let newValue, newValue != controller.currentInput else { return }
                perform(.input) { try await controller.switchInput(newValue) }
            }
        )
    }

}

struct TVOutputPicker: View {
    let controller: TVController
    @State private var pending = false
    @State private var problem: String?

    var body: some View {
        Picker("TV audio output", selection: soundBinding) {
            ForEach(soundOutputs, id: \.self) { output in
                Text(output.displayName).tag(output)
            }
        }
        .disabled(pending || !controller.connectionState.isConnected)
        if let problem { InlineNotice(kind: .failure, text: problem) }
    }

    private var soundOutputs: [TVSoundOutput] {
        var outputs: [TVSoundOutput] = [.tvSpeaker, .externalArc, .externalOptical, .headphone]
        if !outputs.contains(controller.soundOutput) {
            outputs.append(controller.soundOutput)
        }
        return outputs
    }

    private var soundBinding: Binding<TVSoundOutput> {
        Binding(get: { controller.soundOutput }, set: { output in
            guard output != controller.soundOutput, output != .unknown else { return }
            pending = true
            problem = nil
            Task {
                defer { pending = false }
                do { try await controller.setSoundOutput(output) }
                catch { problem = error.localizedDescription }
            }
        })
    }
}

// MARK: - Volume

struct VolumeControls: View {
    let controller: TVController
    var iconFont: Font?
    @State private var failure: String?
    @State private var retryLevel: Int?
    @State private var sending = false

    init(controller: TVController, iconFont: Font? = nil) {
        self.controller = controller
        self.iconFont = iconFont
        _sliderPosition = State(initialValue: VolumeCurve.volumeToSlider(controller.volume))
    }

    @State private var sliderPosition: Double
    @State private var isDragging = false

    var body: some View {
        Group {
            if !controller.hasVolumeReading {
                #if LOCAL_ARYLIC_BUILD
                if let problem = controller.speakerProblem {
                    HStack {
                        InlineNotice(kind: .failure, text: problem)
                        Button("Retry") { perform { await controller.refreshSpeakerStatus() } }
                    }
                } else {
                    ProgressView("Reading volume…").controlSize(.small)
                }
                #endif
            } else if controller.soundOutput.supportsVolumeSlider || controller.controlsSpeaker {
                sliderControl
            } else {
                stepControl
            }
        }
        .disabled(sending)
        .onChange(of: controller.volume) { _, newValue in
            if !isDragging { sliderPosition = VolumeCurve.volumeToSlider(newValue) }
        }
        .onChange(of: controller.soundOutput) { failure = nil; retryLevel = nil }
        if let failure {
            HStack {
                InlineNotice(kind: .failure, text: failure)
                if let retryLevel {
                    Button("Retry \(retryLevel)") { send(retryLevel) }.buttonStyle(.link)
                }
            }
        }
    }

    private func send(_ level: Int) {
        perform(level: level) { try await controller.setVolume(level) }
    }

    private func perform(level: Int? = nil, _ action: @escaping () async throws -> Void) {
        let generation = controller.audioGeneration
        let output = controller.soundOutput
        failure = nil
        retryLevel = nil
        sending = true
        Task {
            defer {
                sending = false
                sliderPosition = VolumeCurve.volumeToSlider(controller.volume)
            }
            guard generation == controller.audioGeneration, output == controller.soundOutput else { return }
            do { try await action() }
            catch {
                guard generation == controller.audioGeneration, output == controller.soundOutput else { return }
                failure = level == nil ? error.localizedDescription : "Last confirmed volume: \(controller.volume)."
                retryLevel = level
            }
        }
    }

    private var sliderControl: some View {
        HStack(spacing: 8) {
            muteButton
            Slider(value: $sliderPosition, in: 0...1) {
                Text("Volume")
            } onEditingChanged: { editing in
                isDragging = editing
                if !editing {
                    let volume = VolumeCurve.sliderToVolume(sliderPosition)
                    send(volume)
                }
            }
            .labelsHidden()
            .accessibilityLabel("Volume")
            .accessibilityValue("\(VolumeCurve.sliderToVolume(sliderPosition)) percent")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: perform { try await controller.volumeUp() }
                case .decrement: perform { try await controller.volumeDown() }
                @unknown default: break
                }
            }

            Text(sending ? "…" : "\(VolumeCurve.sliderToVolume(sliderPosition))")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 28, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    /// For ARC and optical the TV does not report a level, so only steps are offered.
    private var stepControl: some View {
        HStack(spacing: 8) {
            Button {
                perform { try await controller.volumeDown() }
            } label: {
                Image(systemName: "speaker.minus.fill").font(iconFont).frame(maxWidth: .infinity)
            }
            .help("Volume down")
            .accessibilityLabel("Volume down")

            Button {
                perform { try await controller.toggleMute() }
            } label: {
                Image(systemName: controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill").font(iconFont).frame(maxWidth: .infinity)
            }
            .help(controller.isMuted ? "Unmute" : "Mute")
            .accessibilityLabel(controller.isMuted ? "Unmute" : "Mute")

            Button {
                perform { try await controller.volumeUp() }
            } label: {
                Image(systemName: "speaker.plus.fill").font(iconFont).frame(maxWidth: .infinity)
            }
            .help("Volume up")
            .accessibilityLabel("Volume up")
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }

    private var muteButton: some View {
        Button {
            perform { try await controller.toggleMute() }
        } label: {
            Image(systemName: controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill").font(iconFont)
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .help(controller.isMuted ? "Unmute" : "Mute")
        .accessibilityLabel(controller.isMuted ? "Unmute" : "Mute")
    }
}

private struct FooterPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.overlay {
            Capsule()
                .fill(Color.black.opacity(configuration.isPressed ? 0.18 : 0))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct MenuFooter: View {
    static let height: CGFloat = 28
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(StatusPanel.Presentation.self) private var presentation: StatusPanel.Presentation?
    let softwareUpdates: SoftwareUpdateController?
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            Button(action: openSettings) {
                Image(systemName: "gearshape").font(.menuActionIcon)
                    .frame(width: Self.height, height: Self.height)
                    .footerSurface()
            }
            .buttonStyle(FooterPress())
            .modifier(MenuHover(boundary: Circle()))
            .accessibilityLabel("Settings")
            .help("Settings…")

            Button { NSApplication.shared.terminate(nil) } label: {
                Text("Quit")
                    .padding(.horizontal, 11)
                    .frame(height: Self.height)
                    .footerSurface()
            }
            .buttonStyle(FooterPress())
            .modifier(MenuHover(boundary: Capsule()))
            .keyboardShortcut("q")

            if let softwareUpdates {
                updatePill(softwareUpdates)
            } else {
                Spacer(minLength: 0)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .buttonStyle(.plain)
    }

    private func updatePill(_ updates: SoftwareUpdateController) -> some View {
        let menu = updates.menu
        let visible = menu.isVisible && (reduceMotion || presentation?.presented != false)
        let busy = menu.phase != nil
        // Keep the artwork mounted, including during removal of the offer.
        // Only its opacity changes. The action follows Sparkle immediately.
        return HStack(spacing: 0) {
            ZStack {
                Image(systemName: "arrow.down.circle").font(.menuActionIcon)
                    .opacity(busy ? 0 : 1)
                if busy {
                    ActivityRing(color: .white).transition(.opacity)
                }
            }
            .frame(width: Self.height, height: Self.height)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: busy)
            Text("Update")
                .padding(.leading, -1)
                .padding(.trailing, 8.5)
        }
        .foregroundStyle(.white)
        .background(Color(red: 0.0, green: 0.39, blue: 0.84), in: Capsule())
        .compositingGroup()
        .opacity(visible ? 1 : 0)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.30), value: visible)
        .accessibilityHidden(true)
        .overlay {
            if menu.isVisible, let offer = menu.offer {
                if let phase = menu.phase {
                    Color.clear
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Software update")
                        .accessibilityValue(phase.rawValue)
                        .help(phase.rawValue)
                } else {
                    Button { updates.installUpdate() } label: {
                        Color.clear.contentShape(Capsule())
                    }
                    .help("Install version \(offer.version) and restart LG Mac Display")
                    .accessibilityLabel("Install update \(offer.version)")
                    .accessibilityHint("Updates and restarts LG Mac Display.")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private extension View {
    @ViewBuilder func footerSurface() -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular.interactive(), in: Capsule())
                .contentShape(Capsule())
        } else {
            background(Color.secondary.opacity(0.16), in: Capsule())
                .contentShape(Capsule())
        }
    }
}
