import AppKit
import CoreAudio
import CoreGraphics
import Foundation
import GisprCore
import IOKit.hidsystem
import os

final class SystemMediaController: MediaPlaybackControllerProtocol, @unchecked Sendable {
    private static let ignoredBundleIDs: Set<String> = [
        "com.gispr.app",
        "com.apple.systemsoundserver",
        "com.apple.coreaudiod",
        "com.apple.Siri",
        "com.apple.AccessibilityVisualsAgent",
        "com.apple.audio.AudioComponentRegistrar",
        "com.apple.FaceTime",
        "us.zoom.xos",
        "com.microsoft.teams2",
        "com.hnc.Discord"
    ]

    private let pausedAt = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)

    func pauseIfPlaying() async -> Bool {
        guard hasActiveMediaOutput() else { return false }
        pausedAt.withLock { $0 = ContinuousClock.now }
        await postPlayPauseMediaKey()
        return true
    }

    func resume() async {
        let recordedPause = pausedAt.withLock { value -> ContinuousClock.Instant? in
            let current = value
            value = nil
            return current
        }

        if let recordedPause,
           recordedPause.duration(to: ContinuousClock.now) >= .milliseconds(500),
           hasActiveMediaOutput() {
            return
        }

        await postPlayPauseMediaKey()
    }

    private func hasActiveMediaOutput() -> Bool {
        if let active = activeOutputBundleIDs() {
            return active.contains { !Self.ignoredBundleIDs.contains($0) }
        }
        return isDefaultOutputRunningSomewhere()
    }

    private func activeOutputBundleIDs() -> [String]? {
        var propertySize: UInt32 = 0
        var processListAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        let sizeStatus = AudioObjectGetPropertyDataSize(systemObject, &processListAddress, 0, nil, &propertySize)
        guard sizeStatus == noErr else { return nil }
        guard propertySize > 0 else { return [] }

        let count = Int(propertySize) / MemoryLayout<AudioObjectID>.size
        var processObjects = [AudioObjectID](repeating: 0, count: count)
        let listStatus = AudioObjectGetPropertyData(
            systemObject,
            &processListAddress,
            0,
            nil,
            &propertySize,
            &processObjects
        )
        guard listStatus == noErr else { return nil }

        var result: [String] = []
        var runningAddress = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var bundleIDAddress = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        for objectID in processObjects {
            var isRunningOutput: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            let runningStatus = AudioObjectGetPropertyData(
                objectID,
                &runningAddress,
                0,
                nil,
                &runningSize,
                &isRunningOutput
            )
            guard runningStatus == noErr, isRunningOutput != 0 else { continue }

            var unmanagedBundleID: Unmanaged<CFString>?
            var bundleSize = UInt32(MemoryLayout<CFString?>.size)
            let bundleStatus = AudioObjectGetPropertyData(
                objectID,
                &bundleIDAddress,
                0,
                nil,
                &bundleSize,
                &unmanagedBundleID
            )
            if bundleStatus == noErr, let cfBundleID = unmanagedBundleID?.takeRetainedValue() {
                result.append(cfBundleID as String)
            } else {
                result.append("unknown")
            }
        }

        return result
    }

    private func isDefaultOutputRunningSomewhere() -> Bool {
        var deviceID = AudioDeviceID(0)
        var deviceSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        var deviceAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyData(systemObject, &deviceAddress, 0, nil, &deviceSize, &deviceID) == noErr else {
            return false
        }

        var isRunning: UInt32 = 0
        var runningSize = UInt32(MemoryLayout<UInt32>.size)
        var runningAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &runningAddress, 0, nil, &runningSize, &isRunning) == noErr else {
            return false
        }
        return isRunning != 0
    }

    private func postPlayPauseMediaKey() async {
        await MainActor.run {
            let keyCode = Int(NX_KEYTYPE_PLAY)
            let events: [(modifierRaw: UInt, data1: Int)] = [
                (0x0A00, (keyCode << 16) | (0x0A << 8)),
                (0x0B00, (keyCode << 16) | (0x0B << 8))
            ]

            for spec in events {
                guard let nsEvent = NSEvent.otherEvent(
                    with: .systemDefined,
                    location: .zero,
                    modifierFlags: NSEvent.ModifierFlags(rawValue: spec.modifierRaw),
                    timestamp: 0,
                    windowNumber: 0,
                    context: nil,
                    subtype: 8,
                    data1: spec.data1,
                    data2: -1
                ),
                let cgEvent = nsEvent.cgEvent else {
                    continue
                }
                cgEvent.flags = []
                cgEvent.post(tap: .cghidEventTap)
            }
        }
    }
}
