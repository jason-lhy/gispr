import AVFoundation
import CoreMedia
import Foundation
import GisprCore
import os
import ScreenCaptureKit

private struct UncheckedCMSampleBuffer: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}

private final class StreamAudioOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    private let targetSampleRate: Double
    private let onSamples: @Sendable ([Float]) -> Void

    init(targetSampleRate: Double = 16_000, onSamples: @escaping @Sendable ([Float]) -> Void) {
        self.targetSampleRate = targetSampleRate
        self.onSamples = onSamples
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid, CMSampleBufferDataIsReady(sampleBuffer) else {
            return
        }
        let samples = Self.extractMonoFloatSamples(from: sampleBuffer, targetSampleRate: targetSampleRate)
        guard !samples.isEmpty else { return }
        onSamples(samples)
    }

    private static func extractMonoFloatSamples(
        from sampleBuffer: CMSampleBuffer,
        targetSampleRate: Double
    ) -> [Float] {
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPointer = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription) else {
            return []
        }
        let asbd = asbdPointer.pointee
        guard asbd.mFormatID == kAudioFormatLinearPCM,
              asbd.mChannelsPerFrame > 0,
              asbd.mSampleRate > 0 else {
            return []
        }

        let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frameCount > 0 else { return [] }

        var bufferListSize = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &bufferListSize,
            bufferListOut: nil,
            bufferListSize: 0,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: nil
        )
        guard bufferListSize > 0 else { return [] }

        let rawList = UnsafeMutableRawPointer.allocate(byteCount: bufferListSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawList.deallocate() }
        let audioBufferList = rawList.bindMemory(to: AudioBufferList.self, capacity: 1)

        var blockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: audioBufferList,
            bufferListSize: bufferListSize,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return [] }

        let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let channelCount = Int(asbd.mChannelsPerFrame)

        var mono = [Float](repeating: 0, count: frameCount)
        if isFloat && asbd.mBitsPerChannel == 32 {
            if isNonInterleaved {
                let activeBuffers = max(1, buffers.count)
                for buffer in buffers {
                    guard let ptr = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                    let count = min(frameCount, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
                    for i in 0..<count {
                        mono[i] += ptr[i] / Float(activeBuffers)
                    }
                }
            } else if let first = buffers.first, let ptr = first.mData?.assumingMemoryBound(to: Float.self) {
                let totalFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
                let frames = min(frameCount, totalFloats / channelCount)
                for i in 0..<frames {
                    var sum: Float = 0
                    for c in 0..<channelCount {
                        sum += ptr[i * channelCount + c]
                    }
                    mono[i] = sum / Float(channelCount)
                }
            }
        } else if !isFloat && asbd.mBitsPerChannel == 16 {
            if isNonInterleaved {
                let activeBuffers = max(1, buffers.count)
                for buffer in buffers {
                    guard let ptr = buffer.mData?.assumingMemoryBound(to: Int16.self) else { continue }
                    let count = min(frameCount, Int(buffer.mDataByteSize) / MemoryLayout<Int16>.size)
                    for i in 0..<count {
                        mono[i] += (Float(ptr[i]) / 32768.0) / Float(activeBuffers)
                    }
                }
            } else if let first = buffers.first, let ptr = first.mData?.assumingMemoryBound(to: Int16.self) {
                let totalShorts = Int(first.mDataByteSize) / MemoryLayout<Int16>.size
                let frames = min(frameCount, totalShorts / channelCount)
                for i in 0..<frames {
                    var sum: Float = 0
                    for c in 0..<channelCount {
                        sum += Float(ptr[i * channelCount + c]) / 32768.0
                    }
                    mono[i] = sum / Float(channelCount)
                }
            }
        } else {
            return []
        }

        return resampleLinear(mono, fromRate: asbd.mSampleRate, toRate: targetSampleRate)
    }

    private static func resampleLinear(_ samples: [Float], fromRate: Double, toRate: Double) -> [Float] {
        guard !samples.isEmpty, fromRate > 0, toRate > 0 else { return [] }
        if abs(fromRate - toRate) < 1.0 {
            return samples
        }

        let ratio = fromRate / toRate
        let outputCount = max(1, Int(Double(samples.count) / ratio))
        var output = [Float]()
        output.reserveCapacity(outputCount)

        for i in 0..<outputCount {
            let sourceIndex = Double(i) * ratio
            let lower = min(samples.count - 1, Int(sourceIndex))
            let upper = min(samples.count - 1, lower + 1)
            let fraction = Float(sourceIndex - Double(lower))
            output.append(samples[lower] + (samples[upper] - samples[lower]) * fraction)
        }
        return output
    }
}

final class MeetingAudioCapture: MeetingAudioCaptureProtocol, @unchecked Sendable {
    private static let sampleRate: Double = 16_000
    private static let chunkDurationSeconds: TimeInterval = 600

    private struct AudioBuffers: Sendable {
        var mic: [Float] = []
        var system: [Float] = []
        var isActive = false
    }

    private let buffersLock = OSAllocatedUnfairLock(initialState: AudioBuffers())
    private let writerQueue = DispatchQueue(label: "com.gispr.meeting.writer")
    private let systemAudioQueue = DispatchQueue(label: "com.gispr.meeting.system-audio", qos: .userInitiated)

    private var audioEngine: AVAudioEngine?
    private var scStream: SCStream?
    private var streamOutput: StreamAudioOutput?
    private var mixTimer: DispatchSourceTimer?
    private var wavWriter: ChunkedWAVWriter?
    private var captureSeparateTracks = false

    func startCapture(
        outputDirectory: URL,
        captureSystemAudio: Bool,
        preferredDeviceUID: String?,
        onLevels: @escaping @Sendable (Float, Float) -> Void
    ) async throws {
        await stopEverything(finalizeWriter: false)

        captureSeparateTracks = captureSystemAudio
        let writer = try ChunkedWAVWriter(
            directory: outputDirectory,
            sampleRate: Int(Self.sampleRate),
            maxChunkDurationSeconds: Self.chunkDurationSeconds,
            recordSeparateTracks: captureSystemAudio
        )
        writerQueue.sync {
            self.wavWriter = writer
        }

        buffersLock.withLock { state in
            state.mic.removeAll(keepingCapacity: true)
            state.system.removeAll(keepingCapacity: true)
            state.isActive = true
        }

        do {
            try startMicrophone(preferredDeviceUID: preferredDeviceUID)
            if captureSystemAudio {
                try await startSystemAudio()
            }
            startMixTimer(onLevels: onLevels)
        } catch {
            await stopEverything(finalizeWriter: false)
            throw error
        }
    }

    func stopCapture() async throws -> [MeetingChunk] {
        await teardownSources()
        flushPendingBuffers()

        return try writerQueue.sync {
            guard let writer = self.wavWriter else { return [] }
            self.wavWriter = nil
            return try writer.finish()
        }
    }

    func cancelCapture() async {
        await stopEverything(finalizeWriter: false)
    }

    private func startMicrophone(preferredDeviceUID: String?) throws {
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        CoreAudioHelper.bindInputDevice(audioUnit: inputNode.audioUnit, deviceUID: preferredDeviceUID)
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw RecorderError.noInputDevice
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.sampleRate,
            channels: 1,
            interleaved: false
        ), let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw RecorderError.converterSetupFailed
        }

        let lock = buffersLock
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in
            guard lock.withLock({ $0.isActive }) else { return }

            let ratio = targetFormat.sampleRate / inputFormat.sampleRate
            let estimatedFrames = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 16
            guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: estimatedFrames) else {
                return
            }

            let box = UncheckedCMSampleBuffer(buffer: buffer)
            let consumed = OSAllocatedUnfairLock(initialState: false)
            var error: NSError?
            let status = converter.convert(to: converted, error: &error) { _, outStatus in
                let already = consumed.withLock { flag -> Bool in
                    if flag { return true }
                    flag = true
                    return false
                }
                if already {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                outStatus.pointee = .haveData
                return box.buffer
            }

            guard status != .error, error == nil, converted.frameLength > 0,
                  let floatChannel = converted.floatChannelData else {
                return
            }

            let count = Int(converted.frameLength)
            let samples = Array(UnsafeBufferPointer(start: floatChannel[0], count: count))
            lock.withLock { state in
                if state.isActive {
                    state.mic.append(contentsOf: samples)
                }
            }
        }

        engine.prepare()
        try engine.start()
        self.audioEngine = engine
    }

    private func startSystemAudio() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else {
            throw MeetingCaptureError.noDisplayAvailable
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = Int(Self.sampleRate)
        config.channelCount = 1
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let lock = buffersLock
        let output = StreamAudioOutput(targetSampleRate: Self.sampleRate) { samples in
            lock.withLock { state in
                if state.isActive {
                    state.system.append(contentsOf: samples)
                }
            }
        }

        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: systemAudioQueue)
        try await stream.startCapture()

        self.streamOutput = output
        self.scStream = stream
    }

    private func startMixTimer(onLevels: @escaping @Sendable (Float, Float) -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: writerQueue)
        timer.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100))
        timer.setEventHandler { [weak self] in
            self?.drainAndWrite(onLevels: onLevels)
        }
        timer.resume()
        self.mixTimer = timer
    }

    private func drainAndWrite(onLevels: (@Sendable (Float, Float) -> Void)?, flushAll: Bool = false) {
        if captureSeparateTracks {
            let (micLevel, sysLevel, aligned) = buffersLock.withLock { state -> (Float, Float, ([Int16], [Int16], [Int16])) in
                let mLevel = PCMMixer.rmsLevel(of: state.mic)
                let sLevel = PCMMixer.rmsLevel(of: state.system)
                let aligned = DualTrackAligner.drainAligned(
                    mic: &state.mic,
                    system: &state.system,
                    flushAll: flushAll
                )
                return (mLevel, sLevel, (aligned.mic, aligned.system, aligned.mixed))
            }

            guard !aligned.2.isEmpty || !aligned.0.isEmpty || !aligned.1.isEmpty else {
                onLevels?(0, 0)
                return
            }

            onLevels?(micLevel, sysLevel)
            try? wavWriter?.appendDualTrack(mic: aligned.0, system: aligned.1, mixed: aligned.2)
            return
        }

        let (mic, system) = buffersLock.withLock { state -> ([Float], [Float]) in
            let m = state.mic
            let s = state.system
            state.mic.removeAll(keepingCapacity: true)
            state.system.removeAll(keepingCapacity: true)
            return (m, s)
        }

        guard !mic.isEmpty || !system.isEmpty else {
            onLevels?(0, 0)
            return
        }

        if let onLevels {
            onLevels(PCMMixer.rmsLevel(of: mic), PCMMixer.rmsLevel(of: system))
        }

        let mixed = PCMMixer.mix(mic: mic, system: system)
        try? wavWriter?.append(pcm16Samples: mixed)
    }

    private func flushPendingBuffers() {
        writerQueue.sync {
            drainAndWrite(onLevels: nil, flushAll: true)
        }
    }

    private func teardownSources() async {
        buffersLock.withLock { $0.isActive = false }

        if let timer = mixTimer {
            timer.cancel()
            mixTimer = nil
        }

        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            audioEngine = nil
        }

        if let stream = scStream {
            if let output = streamOutput {
                try? stream.removeStreamOutput(output, type: .audio)
            }
            try? await stream.stopCapture()
            scStream = nil
            streamOutput = nil
        }
    }

    private func stopEverything(finalizeWriter: Bool) async {
        await teardownSources()
        buffersLock.withLock { state in
            state.mic.removeAll(keepingCapacity: false)
            state.system.removeAll(keepingCapacity: false)
        }
        writerQueue.sync {
            guard let writer = self.wavWriter else { return }
            self.wavWriter = nil
            if finalizeWriter {
                _ = try? writer.finish()
            } else {
                writer.cancel()
            }
        }
    }
}

enum MeetingCaptureError: LocalizedError {
    case noDisplayAvailable

    var errorDescription: String? {
        switch self {
        case .noDisplayAvailable:
            "No active display found for system audio capture."
        }
    }
}
