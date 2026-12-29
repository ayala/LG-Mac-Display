import CoreAudio
import Foundation

struct VolumeKeyAudioOutput: Identifiable, Equatable {
    static let preferenceKey = "volumeKeyAudioOutputUID"
    static let nameKey = "volumeKeyAudioOutputName"
    let id: String
    let name: String

    var isHDMI = false

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func string(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var property = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    static func currentUID() -> String? {
        var property = address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        return string(device, kAudioDevicePropertyDeviceUID)
    }

    static func available() -> [Self] {
        var property = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr, size > 0 else { return [] }
        let stride = MemoryLayout<AudioDeviceID>.stride
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / stride)
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &size, &devices) == noErr else { return [] }
        return devices.prefix(Int(size) / stride).compactMap { device -> Self? in
            var output = address(kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: kAudioDevicePropertyScopeOutput)
            var selectable: UInt32 = 0
            var bytes = UInt32(MemoryLayout.size(ofValue: selectable))
            guard AudioObjectGetPropertyData(device, &output, 0, nil, &bytes, &selectable) == noErr, selectable != 0,
                  let id = string(device, kAudioDevicePropertyDeviceUID), !id.isEmpty,
                  let name = string(device, kAudioObjectPropertyName), !name.isEmpty else { return nil }
            var transport = address(kAudioDevicePropertyTransportType)
            var type: UInt32 = 0
            let hdmi = AudioObjectGetPropertyData(device, &transport, 0, nil, &bytes, &type) == noErr
                && type == kAudioDeviceTransportTypeHDMI
            return Self(id: id, name: name, isHDMI: hdmi)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @MainActor
    static func observe(_ update: ([Self]) -> Void) async {
        let (events, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let listener: AudioObjectPropertyListenerBlock = { _, _ in continuation.yield(()) }
        let properties = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice]
        for selector in properties {
            var property = address(selector)
            AudioObjectAddPropertyListenerBlock(system, &property, .main, listener)
        }
        defer {
            for selector in properties {
                var property = address(selector)
                AudioObjectRemovePropertyListenerBlock(system, &property, .main, listener)
            }
        }
        update(available())
        for await _ in events { update(available()) }
    }
}
