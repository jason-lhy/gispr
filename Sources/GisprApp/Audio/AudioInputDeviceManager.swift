import CoreAudio
import Foundation
import Observation

struct AudioInputDevice: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let deviceID: AudioDeviceID
    let name: String
}

@MainActor
@Observable
final class AudioInputDeviceManager {
    private(set) var devices: [AudioInputDevice] = []

    init() {
        refresh()
    }

    func refresh() {
        devices = Self.enumerateInputDevices()
    }

    nonisolated static func enumerateInputDevices() -> [AudioInputDevice] {
        var propertySize: UInt32 = 0
        var devicesAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(systemObject, &devicesAddress, 0, nil, &propertySize) == noErr,
              propertySize > 0 else {
            return []
        }

        let count = Int(propertySize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(systemObject, &devicesAddress, 0, nil, &propertySize, &ids) == noErr else {
            return []
        }

        var result: [AudioInputDevice] = []
        for id in ids {
            guard hasInputChannels(deviceID: id) else { continue }
            guard let uid = stringProperty(deviceID: id, selector: kAudioDevicePropertyDeviceUID), !uid.isEmpty else {
                continue
            }
            let name = stringProperty(deviceID: id, selector: kAudioObjectPropertyName) ?? uid
            result.append(AudioInputDevice(id: uid, deviceID: id, name: name))
        }

        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    nonisolated static func deviceID(forUID uid: String) -> AudioDeviceID? {
        enumerateInputDevices().first { $0.id == uid }?.deviceID
    }

    private nonisolated static func hasInputChannels(deviceID: AudioDeviceID) -> Bool {
        var streamSize: UInt32 = 0
        var streamAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyDataSize(deviceID, &streamAddress, 0, nil, &streamSize) == noErr,
              streamSize > 0 else {
            return false
        }

        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(streamSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { raw.deallocate() }

        guard AudioObjectGetPropertyData(deviceID, &streamAddress, 0, nil, &streamSize, raw) == noErr else {
            return false
        }
        let bufferList = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        let totalChannels = bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
        return totalChannels > 0
    }

    private nonisolated static func stringProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var unmanaged: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<CFString?>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &unmanaged) == noErr else {
            return nil
        }
        return unmanaged?.takeRetainedValue() as String?
    }
}
