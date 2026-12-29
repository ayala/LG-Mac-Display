import SwiftUI
import AppKit

/// App-level behaviour: login item, keyboard volume keys, updates.
struct GeneralSettingsPane: View {
    @Bindable var controller: TVController
    let softwareUpdates: SoftwareUpdateController?

    #if UX_TESTING_APP
    var volumeScenario: TVController.UXScenario?
    #endif

    @State private var launchAtLogin = false
    @State private var launchAtLoginProblem: String?

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        return "\(version) (\(build))"
    }

    var body: some View {
        Form {
            Section {
                SettingsRow {
                    Toggle("Open at login", isOn: $launchAtLogin)
                        .onChange(of: launchAtLogin) { _, newValue in
                            setLaunchAtLogin(newValue)
                        }
                    if let launchAtLoginProblem {
                        InlineNotice(kind: .failure, text: launchAtLoginProblem)
                    }
                }
            }

            volumeKeys

            Section("Updates") {
                if let softwareUpdates, softwareUpdates.isEnabled {
                    Toggle("Check for updates automatically", isOn: Binding(
                        get: { softwareUpdates.automaticallyChecksForUpdates },
                        set: { softwareUpdates.automaticallyChecksForUpdates = $0 }
                    ))
                    Toggle("Download and install updates automatically", isOn: Binding(
                        get: { softwareUpdates.automaticallyDownloadsUpdates },
                        set: { softwareUpdates.automaticallyDownloadsUpdates = $0 }
                    ))
                    SettingsRow {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 12) {
                                updateButton(softwareUpdates)
                                Spacer(minLength: 0)
                                lastCheck(softwareUpdates).fixedSize(horizontal: true, vertical: false)
                            }
                            SettingsRow {
                                updateButton(softwareUpdates)
                                lastCheck(softwareUpdates)
                            }
                        }
                        updateStatus(softwareUpdates)
                    }
                } else {
                    InlineNotice(kind: .info, text: "This build does not update itself.")
                }
            }

            Section("About") {
                LabeledContent("LG Mac Display", value: appVersion)
            }
        }
        .settingsForm()
        .task {
            launchAtLogin = (try? await controller.isLaunchAtLoginEnabled()) ?? false
            controller.checkVolumeKeyPermission()
        }
    }

    private func updateButton(_ updates: SoftwareUpdateController) -> some View {
        Button("Check for Updates") { updates.checkForUpdates() }
            .disabled(!updates.canCheckForUpdates || updates.menu.sessionBusy ||
                      updates.menu.phase != nil || updates.menu.check == .checking)
            .fixedSize()
    }

    @ViewBuilder
    private func updateStatus(_ updates: SoftwareUpdateController) -> some View {
        let menu = updates.menu
        if let phase = menu.phase {
            HStack {
                ProgressView().controlSize(.small)
                Text(phase.rawValue)
                Spacer()
                if updates.canCancel { Button("Cancel") { updates.cancelUpdate() } }
            }
        } else if menu.check == .checking {
            HStack {
                ProgressView().controlSize(.small)
                Text("Checking for updates…")
            }
        } else {
            if case .failed(let problem) = menu.check {
                HStack {
                    InlineNotice(kind: .failure, text: problem)
                    if menu.offer == nil {
                        Spacer()
                        Button("Retry") { updates.checkForUpdates() }
                            .disabled(!updates.canCheckForUpdates || menu.sessionBusy)
                    }
                }
            }
            if let offer = menu.offer {
                HStack {
                    Text("Version \(offer.version) is available.")
                    Spacer()
                    Button("Update") { updates.installUpdate() }
                        .disabled(!updates.canCheckForUpdates || menu.sessionBusy)
                        .accessibilityHint("Installs the update and restarts LG Mac Display.")
                }
            } else if menu.check == .current {
                InlineNotice(kind: .success, text: "LG Mac Display is up to date.")
            }
        }
    }

    @ViewBuilder
    private func lastCheck(_ updates: SoftwareUpdateController) -> some View {
        if let date = updates.lastUpdateCheckDate {
            Text("Last checked \(date.formatted(date: .abbreviated, time: .shortened))")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var volumeKeys: some View {
        #if UX_TESTING_APP
        if let volumeScenario {
            let monitor = VolumeKeyAudioOutput(id: "lg", name: "LG TV SSCR2", isHDMI: true)
            let mac = VolumeKeyAudioOutput(id: "mac", name: "MacBook Pro Speakers")
            let missing = volumeScenario == .volumeDisconnected
            let routing = VolumeKeyRouting(outputs: missing ? [mac] : [monitor, mac],
                                           currentUID: missing || volumeScenario == .volumeMac ? mac.id : monitor.id,
                                           savedUID: monitor.id, savedName: monitor.name, follow: volumeScenario != .volumeAny)
            VolumeKeysSection(enabled: .constant(volumeScenario != .volumeDisabled), routing: routing,
                              permission: volumeScenario != .volumePermission, connected: volumeScenario != .volumeOffline,
                              capturing: true, speaker: nil, follow: { _ in }, select: { _ in }, openSettings: {})
        } else {
            liveVolumeKeys
        }
        #else
        liveVolumeKeys
        #endif
    }

    private var liveVolumeKeys: some View {
        VolumeKeysSection(enabled: $controller.isMediaKeyControlEnabled, routing: controller.volumeRouting,
                          permission: controller.volumeKeyPermission, connected: controller.volumeKeyTargetConnected,
                          capturing: controller.volumeKeyCaptureActive, speaker: speakerName,
                          follow: controller.setFollowMacOutput, select: controller.selectVolumeKeyOutput,
                          openSettings: requestAccessibilityPermission)
    }

    private var speakerName: String? {
        #if LOCAL_ARYLIC_BUILD
        if controller.controlsSpeaker { return controller.selectedSpeaker?.label ?? "Speaker" }
        #endif
        return nil
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginProblem = nil
        Task {
            do {
                guard (try? await controller.isLaunchAtLoginEnabled()) != enabled else { return }
                try await controller.setLaunchAtLogin(enabled)
            } catch {
                launchAtLoginProblem = error.localizedDescription
                launchAtLogin = (try? await controller.isLaunchAtLoginEnabled()) ?? false
            }
        }
    }

    private func requestAccessibilityPermission() {
        if !controller.requestAccessibilityPermission(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct VolumeKeysSection: View {
    @Binding var enabled: Bool
    let routing: VolumeKeyRouting
    let permission: Bool
    let connected: Bool
    let capturing: Bool
    let speaker: String?
    let follow: (Bool) -> Void
    let select: (String) -> Void
    let openSettings: () -> Void

    private enum Mode { case follow, always, off }
    private var mode: Binding<Mode> {
        Binding(get: {
            guard enabled else { return .off }
            return routing.followsMac(external: speaker != nil) ? .follow : .always
        }, set: { choice in
            if choice != .off { follow(choice == .follow) }
            if enabled != (choice != .off) { enabled = choice != .off }
        })
    }

    var body: some View {
        Section {
            Picker("Volume key behavior", selection: mode) {
                Text("Follow Mac audio output").tag(Mode.follow)
                Text(speaker == nil ? "Always control TV" : "Always control speaker").tag(Mode.always)
                Text("Off").tag(Mode.off)
            }
            .pickerStyle(.menu)
            if mode.wrappedValue == .follow {
                Picker(speaker == nil ? "TV audio output" : "Mac output for speaker",
                       selection: Binding(get: { routing.mapped?.id ?? "" }, set: { select($0) })) {
                    if routing.mapped == nil {
                        Text(routing.savedName.isEmpty ? "Choose an output…" : "\(routing.savedName) (disconnected)")
                            .tag("").disabled(true)
                    }
                    ForEach(routing.outputs) { output in Text(output.name).tag(output.id) }
                }
                .pickerStyle(.menu)
            }
            SettingsRow {
                LabeledContent("Volume keys now", value: routing.status(enabled: enabled, permission: permission,
                               connected: connected, capturing: capturing, speaker: speaker))
                if enabled && permission {
                    InlineNotice(kind: .success, text: "Accessibility granted")
                } else if enabled {
                    HStack {
                        InlineNotice(kind: .warning, text: "Accessibility permission required")
                        Spacer()
                        Button("Open Settings…", action: openSettings)
                            .accessibilityHint("Opens Accessibility in System Settings")
                    }
                }
            }
        } header: {
            Text("Volume Keys")
        } footer: {
            if mode.wrappedValue == .follow {
                SectionFooter(routing.mapped == nil
                    ? "Choose the matching output once. Until then, macOS handles the keys."
                    : "Switch outputs in Control Center or Sound. On other outputs, the volume keys control your Mac.")
            }
        }
    }
}
