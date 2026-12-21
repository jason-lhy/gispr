import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation
import GisprCore
import os

private struct UncheckedBuffer: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}

final class MicrophoneAudioRecorder: AudioRecorderProtocol, @unchecked Sendable {
    private static let targetSampleRate: Double = 16_000
    private static let targetChannelCount: AVAudioChannelCount = 1

    private struct CaptureState: @unchecked Sendable {
        var pcmData = Data()
        var isRecording = false
        var onLevel: (@Sendable (Float) -> Void)?
        var startError: Error?
    }

    private let audioQueue = DispatchQueue(label: "com.gispr.microphone", qos: .userInteractive)
    private let stateLock = OSAllocatedUnfairLock(initialState: CaptureState())

    private var engine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private var configObserver: NSObjectProtocol?
    private var needsRebuildAfterStop = false
    private var preferredDeviceUID: String?

    deinit {
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func setPreferredDeviceUID(_ uid: String?) {
        audioQueue.async { [weak self] in
            guard let self else { return }
            guard self.preferredDeviceUID != uid else { return }
            self.preferredDeviceUID = uid
            self.needsRebuildAfterStop = true
            if !self.stateLock.withLock({ $0.isRecording }),
               AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
                self.teardownEngineOnAudioQueue()
                try? self.ensurePreparedEngineOnAudioQueue()
            }
        }
    }

    func prewarmIfAuthorized() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            return
        }
        audioQueue.async { [weak self] in
            guard let self else { return }
            guard !self.stateLock.withLock({ $0.isRecording }) else { return }
            try? self.ensurePreparedEngineOnAudioQueue()
        }
    }

    func startRecording(onLevel: @escaping @Sendable (Float) -> Void) throws {
        let authStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        if authStatus == .denied || authStatus == .restricted {
            throw RecorderError.permissionDenied
        }

        stateLock.withLock { state in
            state.pcmData.removeAll(keepingCapacity: true)
            state.isRecording = true
            state.onLevel = onLevel
            state.startError = nil
        }

        audioQueue.async { [weak self] in
            guard let self else { return }
            guard self.stateLock.withLock({ $0.isRecording }) else { return }

            do {
                try self.ensurePreparedEngineOnAudioQueue()
                self.converter?.reset()
                guard let engine = self.engine else {
                    throw RecorderError.noInputDevice
                }
                if !engine.isRunning {
                    try engine.start()
                }
            } catch {
                self.teardownEngineOnAudioQueue()
                do {
                    try self.ensurePreparedEngineOnAudioQueue()
                    self.converter?.reset()
                    guard let engine = self.engine else {
                        throw RecorderError.noInputDevice
                    }
                    try engine.start()
                } catch {
                    self.stateLock.withLock { state in
                        state.startError = error
                    }
                }
            }
        }
    }

    func stopRecording() throws -> AudioClip {
        stateLock.withLock { state in
            state.isRecording = false
            state.onLevel = nil
        }

        audioQueue.sync {
            engine?.stop()
            if needsRebuildAfterStop {
                teardownEngineOnAudioQueue()
            }
        }

        let (pcmBytes, startError) = stateLock.withLock { state -> (Data, Error?) in
            let data = state.pcmData
            let err = state.startError
            state.pcmData.removeAll(keepingCapacity: false)
            state.startError = nil
            return (data, err)
        }

        audioQueue.async { [weak self] in
            guard let self else { return }
            guard !self.stateLock.withLock({ $0.isRecording }) else { return }
            if let engine = self.engine, !self.needsRebuildAfterStop {
                if !engine.isRunning {
                    engine.prepare()
                }
            } else {
                try? self.ensurePreparedEngineOnAudioQueue()
            }
        }

        if pcmBytes.isEmpty, let startError {
            throw startError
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
        stateLock.withLock { state in
            state.isRecording = false
            state.onLevel = nil
            state.pcmData.removeAll(keepingCapacity: false)
            state.startError = nil
        }

        audioQueue.async { [weak self] in
            guard let self else { return }
            guard !self.stateLock.withLock({ $0.isRecording }) else { return }
            self.engine?.stop()
            if self.needsRebuildAfterStop {
                self.teardownEngineOnAudioQueue()
                try? self.ensurePreparedEngineOnAudioQueue()
            } else if let engine = self.engine, !engine.isRunning {
                engine.prepare()
            }
        }
    }

    private func ensurePreparedEngineOnAudioQueue() throws {
        if engine != nil, converter != nil, !needsRebuildAfterStop {
            return
        }

        teardownEngineOnAudioQueue()

        let newEngine = AVAudioEngine()
        let inputNode = newEngine.inputNode
        if let uid = preferredDeviceUID,
           var targetDeviceID = AudioInputDeviceManager.deviceID(forUID: uid),
           let audioUnit = inputNode.audioUnit {
            AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &targetDeviceID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
        }
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw RecorderError.noInputDevice
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: Self.targetSampleRate,
            channels: Self.targetChannelCount,
            interleaved: true
        ), let newConverter = AVAudioConverter(from: format, to: targetFormat) else {
            throw RecorderError.converterSetupFailed
        }

        let lock = stateLock
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            let activeCallback = lock.withLock { state -> (@Sendable (Float) -> Void)? in
                state.isRecording ? state.onLevel : nil
            }
            guard let activeCallback else { return }

            let ratio = targetFormat.sampleRate / format.sampleRate
            let estimatedFrames = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 16
            guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: estimatedFrames) else {
                return
            }

            let inputBox = UncheckedBuffer(buffer: buffer)
            let consumedFlag = OSAllocatedUnfairLock(initialState: false)
            var error: NSError?
            let status = newConverter.convert(to: converted, error: &error) { _, outStatus in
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
            activeCallback(displayLevel)
        }

        let observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: newEngine,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.audioQueue.async { [weak self] in
                guard let self else { return }
                self.needsRebuildAfterStop = true
                if !self.stateLock.withLock({ $0.isRecording }) {
                    self.teardownEngineOnAudioQueue()
                    try? self.ensurePreparedEngineOnAudioQueue()
                }
            }
        }

        newEngine.prepare()
        self.engine = newEngine
        self.converter = newConverter
        self.inputFormat = format
        self.configObserver = observer
        self.needsRebuildAfterStop = false
    }

    private func teardownEngineOnAudioQueue() {
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
            configObserver = nil
        }
        if let existing = engine {
            existing.inputNode.removeTap(onBus: 0)
            existing.stop()
            engine = nil
        }
        converter = nil
        inputFormat = nil
        needsRebuildAfterStop = false
    }
}

enum RecorderError: LocalizedError {
    case permissionDenied
    case noInputDevice
    case converterSetupFailed

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            "Microphone permission denied. Enable it in System Settings."
        case .noInputDevice:
            "No active microphone input device found."
        case .converterSetupFailed:
            "Failed to configure audio converter."
        }
    }
}
