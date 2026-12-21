import AVFoundation
import Foundation
import GisprCore
import os

private struct UncheckedBuffer: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}

final class MicrophoneAudioRecorder: AudioRecorderProtocol, @unchecked Sendable {
    private static let targetSampleRate: Double = 16_000
    private static let targetChannelCount: AVAudioChannelCount = 1

    private struct CaptureState: Sendable {
        var pcmData = Data()
        var isRecording = false
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: CaptureState())
    private var engine: AVAudioEngine?

    func startRecording(onLevel: @escaping @Sendable (Float) -> Void) throws {
        stopEngineIfRunning()

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw RecorderError.noInputDevice
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: Self.targetSampleRate,
            channels: Self.targetChannelCount,
            interleaved: true
        ), let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw RecorderError.converterSetupFailed
        }

        stateLock.withLock { state in
            state.pcmData.removeAll(keepingCapacity: true)
            state.isRecording = true
        }

        let lock = stateLock
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in
            guard lock.withLock({ $0.isRecording }) else { return }

            let ratio = targetFormat.sampleRate / inputFormat.sampleRate
            let estimatedFrames = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 16
            guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: estimatedFrames) else {
                return
            }

            let inputBox = UncheckedBuffer(buffer: buffer)
            let consumedFlag = OSAllocatedUnfairLock(initialState: false)
            var error: NSError?
            let status = converter.convert(to: converted, error: &error) { _, outStatus in
                let alreadyConsumed = consumedFlag.withLock { flag -> Bool in
                    if flag { return true }
                    flag = true
                    return false
                }
                if alreadyConsumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                outStatus.pointee = .haveData
                return inputBox.buffer
            }

            guard status != .error, error == nil, converted.frameLength > 0,
                  let int16Data = converted.int16ChannelData else {
                return
            }

            let sampleCount = Int(converted.frameLength)
            let samplesPointer = int16Data[0]
            let byteCount = sampleCount * MemoryLayout<Int16>.size

            var sumSquares: Double = 0
            for index in 0..<sampleCount {
                let normalized = Double(samplesPointer[index]) / Double(Int16.max)
                sumSquares += normalized * normalized
            }
            let rms = sqrt(sumSquares / Double(sampleCount))
            let displayLevel = min(1.0, max(0.0, Float(rms * 4.5)))

            let chunk = Data(bytes: samplesPointer, count: byteCount)
            lock.withLock { state in
                if state.isRecording {
                    state.pcmData.append(chunk)
                }
            }
            onLevel(displayLevel)
        }

        engine.prepare()
        try engine.start()
        self.engine = engine
    }

    func stopRecording() throws -> AudioClip {
        stopEngineIfRunning()
        let pcmBytes = stateLock.withLock { state -> Data in
            state.isRecording = false
            let data = state.pcmData
            state.pcmData.removeAll(keepingCapacity: false)
            return data
        }

        let bytesPerSecond = Self.targetSampleRate * Double(MemoryLayout<Int16>.size)
        let duration = Double(pcmBytes.count) / bytesPerSecond
        let wavData = WAVEncoder.encodePCM16Bytes(
            pcmBytes,
            sampleRate: Int(Self.targetSampleRate),
            channelCount: Int(Self.targetChannelCount)
        )
        return AudioClip(
            wavData: wavData,
            durationSeconds: duration,
            sampleRate: Int(Self.targetSampleRate),
            channelCount: Int(Self.targetChannelCount),
            source: .microphone
        )
    }

    func cancelRecording() {
        stopEngineIfRunning()
        stateLock.withLock { state in
            state.isRecording = false
            state.pcmData.removeAll(keepingCapacity: false)
        }
    }

    private func stopEngineIfRunning() {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
        }
    }
}

enum RecorderError: LocalizedError {
    case noInputDevice
    case converterSetupFailed

    var errorDescription: String? {
        switch self {
        case .noInputDevice:
            "No active microphone input device found."
        case .converterSetupFailed:
            "Failed to configure audio converter."
        }
    }
}
