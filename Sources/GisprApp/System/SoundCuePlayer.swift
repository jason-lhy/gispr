import AppKit
import Foundation
import GisprCore

final class SoundCuePlayer: SoundCuePlayerProtocol, @unchecked Sendable {
    private let startData: Data
    private let stopData: Data
    private let cancelData: Data

    init() {
        self.startData = Self.synthesizeTwoTone(startHz: 520, endHz: 720, durationMs: 60, amplitude: 0.11)
        self.stopData = Self.synthesizeTwoTone(startHz: 660, endHz: 460, durationMs: 60, amplitude: 0.10)
        self.cancelData = Self.synthesizeTwoTone(startHz: 320, endHz: 290, durationMs: 45, amplitude: 0.10)
    }

    func play(_ cue: SoundCue) {
        let data: Data = switch cue {
        case .recordingStarted: startData
        case .recordingStopped: stopData
        case .recordingCancelled: cancelData
        }
        Task { @MainActor in
            NSSound(data: data)?.play()
        }
    }

    private static func synthesizeTwoTone(
        startHz: Double,
        endHz: Double,
        durationMs: Int,
        amplitude: Double
    ) -> Data {
        let sampleRate = 44_100
        let totalSamples = max(1, (sampleRate * durationMs) / 1000)
        var samples: [Int16] = []
        samples.reserveCapacity(totalSamples)

        var phase = 0.0
        for index in 0..<totalSamples {
            let progress = Double(index) / Double(max(1, totalSamples - 1))
            let frequency = startHz + (endHz - startHz) * progress
            phase += (2.0 * Double.pi * frequency) / Double(sampleRate)

            let envelope = 0.5 * (1.0 - cos(2.0 * Double.pi * progress))
            let value = sin(phase) * envelope * amplitude
            let clamped = max(-1.0, min(1.0, value))
            samples.append(Int16(clamped * Double(Int16.max)))
        }

        return WAVEncoder.encodePCM16Mono(samples: samples, sampleRate: sampleRate)
    }
}
