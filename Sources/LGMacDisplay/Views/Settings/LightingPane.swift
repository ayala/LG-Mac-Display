import SwiftUI

struct LightingPane: View {
    @Bindable var store: LightingStore
    @State private var adding = false
    @State private var removing = false
    @State private var brand: LightBrand

    init(store: LightingStore, adding brand: LightBrand? = nil) {
        self.store = store
        _adding = State(initialValue: brand != nil)
        _brand = State(initialValue: brand ?? .yeelight)
    }

    var body: some View {
        Form {
            if let light = store.selected {
                Section {
                    SettingsRow {
                        HStack {
                            Picker("Saved light", selection: $store.selectedID) {
                                ForEach(store.lights) { item in
                                    Text("\(item.settings.displayName) · \(item.settings.target?.brand.rawValue ?? "")")
                                        .tag(Optional(item.id))
                                }
                            }
                            Button(adding ? "Cancel" : "Add Light…") { adding.toggle(); removing = false }
                        }
                        if !adding {
                            HStack {
                                TextField("Local name", text: Bindable(light).settings.name, prompt: Text(light.settings.displayName))
                                Button("Remove…") { removing = true }
                            }
                            if removing {
                                HStack {
                                    Text("Remove this light and its automation?")
                                    Spacer()
                                    Button("Cancel") { removing = false }
                                    Button("Remove", role: .destructive) { store.remove(light); removing = false }
                                }
                            }
                        }
                    }
                } header: { Text("Lights") }
                if !adding {
                    DeskLightPane(light: light).id(light.id)
                }
            }
            if store.lights.isEmpty || adding {
                Section {
                    SettingsRow {
                        Picker("Brand", selection: $brand) {
                            ForEach(LightBrand.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        LightSetup(store: store, brand: brand) { adding = false }.id(brand)
                    }
                } header: { Text("Add Light") } footer: { SectionFooter(instructions) }
            }
        }
        .settingsForm()
        .onChange(of: store.selectedID) { removing = false; adding = false }
    }

    private var instructions: String {
        switch brand {
        case .yeelight: "Enable LAN Control in Yeelight. Discovery follows the strip’s ID. For manual setup, reserve its IPv4 address."
        case .govee: "Turn on LAN Control in Govee Home. Use a compatible RGB light on the same network. Govee LAN uses UDP port 4002 and doesn’t support configurable fades."
        case .hue: "Find a local Hue Bridge or enter its IPv4 address. Choose List Lights for a paired bridge. The first time, press the bridge link button, then choose Pair Bridge within 30 seconds. Reserve the bridge address."
        }
    }
}

private struct LightSetup: View {
    let store: LightingStore
    let brand: LightBrand
    let added: () -> Void
    @State private var host = ""
    @State private var results: [DeskTarget]?
    @State private var bridges: [String] = []
    @State private var problem: String?
    @State private var operation: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch brand {
            case .yeelight:
                HStack {
                    Button("Find Strips") { run { results = try await store.client.discover() } }
                    TextField("IPv4 address", text: $host, prompt: Text("IPv4 address")).labelsHidden().textFieldStyle(.roundedBorder)
                    Button("Use IP") { add(DeskTarget(host: host, deviceID: nil)) }
                        .disabled(!DeskTarget.validHost(host))
                }
            case .govee:
                Button("Find Lights") { run { results = try await store.client.govee.discover() } }
            case .hue:
                HStack {
                    Button("Find Bridges") {
                        run {
                            bridges = try await HueBrowser().discover()
                            if bridges.isEmpty { problem = "No Hue Bridge found. Enter the bridge address." }
                            if bridges.count == 1 { host = bridges[0] }
                        }
                    }
                    TextField("Bridge IPv4 address", text: $host, prompt: Text("Bridge IPv4 address")).labelsHidden().textFieldStyle(.roundedBorder)
                    Button("List Lights") { list(pair: false) }.disabled(!DeskTarget.local(host))
                    Button("Pair Bridge") { list(pair: true) }.disabled(!DeskTarget.local(host))
                }
                .onChange(of: host) { results = nil; problem = nil }
                if bridges.count > 1 {
                    ForEach(bridges, id: \.self) { ip in Button("Use \(ip)") { host = ip } }
                }
            }
            if operation != nil { ProgressView().controlSize(.small) }
            if let problem { InlineNotice(kind: .warning, text: problem) }
            if let results {
                if results.isEmpty { Text("No compatible lights found.").foregroundStyle(.secondary) }
                ForEach(results, id: \.deviceID) { device in
                    HStack {
                        Text(device.label ?? device.host)
                        Text(device.brand == .hue ? (device.supportsColor ? "Color" : "White") : device.deviceID ?? "")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Add") { add(device) }
                    }
                }
            }
        }
        .disabled(operation != nil)
        .onDisappear { operation?.cancel(); operation = nil }

    }

    private func add(_ device: DeskTarget) {
        run {
            // Validate model and state before saving a new manual or LAN target.
            _ = try await store.client.perform(device, change: nil, milliseconds: 0)
            try Task.checkCancellation()
            try store.add(device)
            added()
        }
    }

    private func list(pair: Bool) {
        run { results = try await store.client.hue.lights(host: host, pair: pair) }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard operation == nil else { return }
        problem = nil
        results = nil
        operation = Task { @MainActor in
            defer { operation = nil }
            do { try await action() }
            catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }
}
