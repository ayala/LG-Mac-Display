import SwiftUI

/// What the app does on its own when the display sleeps or the Mac wakes.
struct AutomationSettingsPane: View {
    let controller: TVController

    var body: some View {
        Form {
            if controller.configuration == nil {
                Section {
                    InlineNotice(kind: .info, text: "Add your TV in the TV pane to set up automation.")
                }
            } else {
                if !controller.suspendedAutomation.isEmpty {
                    suspendedSection
                }
                powerSection
                inputSection
                wakeOnLANSection
            }
        }
        .settingsForm()
    }

    private var suspendedSection: some View {
        Section {
            SettingsRow {
                InlineNotice(
                    kind: .warning,
                    text: "Paused after too many repeats in ten minutes: \(controller.suspendedAutomation.map(\.displayName).joined(separator: ", ")). It resumes by itself in about fifteen minutes."
                )
                Button("Resume Now") {
                    controller.resetSuspendedAutomation()
                }
            }
        } header: {
            Text("Paused")
        }
    }

    private var powerSection: some View {
        Section {
            Toggle("Connect when the app opens", isOn: controller.configurationBinding(\.autoConnectOnLaunch, default: true))
            Toggle("Turn the TV on when the Mac wakes", isOn: controller.configurationBinding(\.wakeWithMac, default: true))
            Toggle("Only turn on TV and lights with this display connected", isOn: controller.configurationBinding(\.requireConnectedDisplay, default: false))
            Toggle("Sleep the TV with the Mac", isOn: controller.configurationBinding(\.sleepWithMac, default: true))
        } header: {
            Text("Power")
        } footer: {
            if controller.configuration?.requireConnectedDisplay == true {
                SectionFooter("Your Mac must detect the display selected in Display settings, even when it’s asleep. Disconnecting it leaves the TV and lights as they are. Manual controls still work.")
            }
            SectionFooter("Display sleep blanks the screen. Mac sleep turns the TV off. Other inputs and TV apps stay on.")
        }
    }

    private var inputSection: some View {
        Section {
            Toggle("Switch to the Mac's input after turning the TV on", isOn: controller.configurationBinding(\.switchInputOnWake, default: false))
            Toggle("Label the Mac's input as a PC", isOn: controller.configurationBinding(\.enablePCMode, default: false))
        } header: {
            Text("Input")
        } footer: {
            SectionFooter("The input stays put if the TV was already on.")
        }
    }

    private var wakeOnLANSection: some View {
        Section {
            CommittedTextField(
                title: "Broadcast address",
                prompt: "Automatic",
                value: controller.configuration?.wakeBroadcastAddress ?? "",
                validate: InputValidation.optionalHost
            ) { value in
                update { $0.wakeBroadcastAddress = value.isEmpty ? nil : value }
            }
            CommittedTextField(
                title: "Port",
                prompt: "9 and 7",
                value: controller.configuration?.wakePort.map(String.init) ?? "",
                validate: InputValidation.optionalPort
            ) { value in
                update { $0.wakePort = Int(value) }
            }
            CommittedTextField(
                title: "Give up after (seconds)",
                prompt: "90",
                value: controller.configuration?.wakeTimeoutSeconds.map { String(Int($0)) } ?? "",
                validate: { InputValidation.optionalSeconds($0, range: 10...600) }
            ) { value in
                update { $0.wakeTimeoutSeconds = Double(value) }
            }
        } header: {
            Text("Wake-on-LAN")
        } footer: {
            SectionFooter("Enable “Turn on via Wi-Fi” or “On with Mobile” on the TV.")
        }
    }

    private func update(_ mutate: (inout TVConfiguration) -> Void) {
        do {
            try controller.updateConfiguration(mutate)
        } catch {
            controller.diagnosticLogger.log(level: "error", category: "Settings", message: "Could not save automation setting", metadata: ["error": error.localizedDescription])
        }
    }
}
