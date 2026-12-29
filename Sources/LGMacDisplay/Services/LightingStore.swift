import Foundation
import Observation

/// A separate controller per device keeps network waits, automation and pending edits independent.
@MainActor @Observable
final class LightingStore {
    private static let key = "savedDeskLights"
    private let defaults: UserDefaults?
    let client: DeskLightClient
    private(set) var lights: [DeskLightController]
    var selectedID: UUID?
    var selected: DeskLightController? { lights.first { $0.id == selectedID } ?? lights.first }
    @ObservationIgnored var automaticDisplay: (@MainActor () -> String?)? {
        didSet { for light in lights { light.automaticDisplay = automaticDisplay } }
    }

    init(defaults: UserDefaults? = nil, initial: [DeskLightController] = [], client: DeskLightClient = DeskLightClient()) {
        self.defaults = defaults
        self.client = client
        lights = initial
        if let defaults {
            let saved: [DeskLightSettings]
            if let data = defaults.data(forKey: Self.key) {
                saved = (try? JSONDecoder().decode([DeskLightSettings].self, from: data)) ?? []
            } else {
                let legacy = DeskLightController(defaults: defaults, client: client).settings
                saved = legacy.target == nil ? [] : [legacy]
            }
            for settings in saved where settings.target != nil {
                let light = DeskLightController(defaults: nil, client: client)
                light.settings = settings
                lights.append(light)
            }
        }
        for light in lights { attach(light) }
        selectedID = lights.first?.id
    }

    private func attach(_ light: DeskLightController) {
        light.settingsChanged = { [weak self] in self?.save() }
        light.automaticDisplay = automaticDisplay
    }

    private func save() {
        guard let defaults, let data = try? JSONEncoder().encode(lights.map(\.settings)) else { return }
        defaults.set(data, forKey: Self.key)
    }

    func add(_ target: DeskTarget) throws {
        if let bridge = target.bridgeID, target.brand == .hue {
            for item in lights where item.settings.target?.bridgeID == bridge && item.settings.target?.host != target.host {
                if var updated = item.settings.target, !updated.matches(target) {
                    updated.host = target.host
                    item.settings.target = updated
                }
            }
        }
        if let existing = lights.first(where: { $0.settings.target?.matches(target) == true }) {
            selectedID = existing.id
            // Rediscovery can repair a changed address without losing the light's settings.
            if let old = existing.settings.target, old.deviceID != nil, old.deviceID == target.deviceID,
               old.host != target.host {
                existing.settings.target = target
                save()
                return
            }
            throw LightError.duplicate
        }
        let light = DeskLightController(defaults: nil, client: client)
        light.settings = DeskLightSettings(target: target)
        if lights.contains(where: { $0.settings.displayName == light.settings.displayName }) {
            let suffix = target.deviceID.map { String($0.suffix(6)) } ?? target.host
            light.settings.name = light.settings.displayName + " · " + suffix
        }
        attach(light)
        lights.append(light)
        selectedID = light.id
        save()
    }

    func remove(_ light: DeskLightController) {
        light.detach()
        lights.removeAll { $0 === light }
        if selectedID == light.id { selectedID = lights.first?.id }
        // A Hue credential belongs to the bridge, not to an individual light.
        save()
    }
}
