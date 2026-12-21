import AudioToolbox
import CoreAudio
import Foundation

enum CoreAudioHelper {
    static func bindInputDevice(audioUnit: AudioUnit?, deviceUID: String?) {
        guard let deviceUID,
              !deviceUID.isEmpty,
              let audioUnit,
              var targetDeviceID = AudioInputDeviceManager.deviceID(forUID: deviceUID) else {
            return
        }
        AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &targetDeviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
    }
}
