import Foundation

/// The saved mapping is independent of the device currently playing audio.
struct VolumeKeyRouting {
    typealias Output = VolumeKeyAudioOutput
    static let followKey = "volumeKeysFollowMacOutput"
    var outputs: [Output] = []
    var currentUID: String?
    var savedUID: String?
    var savedName = ""
    var follow: Bool?

    init(defaults: UserDefaults) {
        savedUID = defaults.string(forKey: Output.preferenceKey)
        savedName = defaults.string(forKey: Output.nameKey) ?? ""
        follow = defaults.object(forKey: Self.followKey) as? Bool
    }

    init(outputs: [Output], currentUID: String?, savedUID: String? = nil, savedName: String = "", follow: Bool? = nil) {
        self.outputs = outputs
        self.currentUID = currentUID
        self.savedUID = savedUID
        self.savedName = savedName
        self.follow = follow
    }

    func followsMac(external: Bool) -> Bool {
        // Older releases saved an empty string for an explicit "Any Mac output".
        // Unconfigured external speakers should keep working on every output.
        follow ?? (savedUID.map { !$0.isEmpty } ?? !external)
    }

    var mapped: Output? {
        if let saved = outputs.first(where: { $0.id == savedUID }) { return saved }
        let candidates = outputs.filter {
            let name = $0.name.uppercased()
            return $0.isHDMI && (name == "LG TV" || name.hasPrefix("LG TV "))
        }
        guard candidates.count == 1, let tv = candidates.first else { return nil }
        // Never replace a deliberate mapping to another device or a different LG model.
        guard savedName.isEmpty || savedName.caseInsensitiveCompare(tv.name) == .orderedSame else { return nil }
        return tv
    }

    func routesToTarget(current: String?, external: Bool) -> Bool {
        guard followsMac(external: external) else { return true }
        guard let mapped else { return false }
        return mapped.id == current
    }

    func status(enabled: Bool, permission: Bool, connected: Bool, capturing: Bool, speaker: String?) -> String {
        let mac = outputs.first { $0.id == currentUID }?.name ?? "Mac"
        guard enabled else { return "Off · macOS handles keys" }
        guard permission else { return "Mac · permission needed" }
        guard routesToTarget(current: currentUID, external: speaker != nil) else {
            return currentUID == nil ? "Mac output unavailable" : "macOS · \(mac)"
        }
        guard connected else { return "Mac · \(speaker ?? "TV") disconnected" }
        guard capturing else { return "Mac · key capture inactive" }
        if let speaker { return speaker }
        return followsMac(external: false) ? "TV · \(mapped?.name ?? "LG TV")" : "LG TV"
    }
}
