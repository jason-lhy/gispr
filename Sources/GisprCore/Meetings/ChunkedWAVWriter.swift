import Foundation

public enum PCMMixer {
    public static func mix(mic: [Float], system: [Float]) -> [Int16] {
        let count = max(mic.count, system.count)
        guard count > 0 else { return [] }

        var mixed = [Int16]()
        mixed.reserveCapacity(count)
        for index in 0..<count {
            let micSample = index < mic.count ? mic[index] : 0
            let sysSample = index < system.count ? system[index] : 0
            let sum = max(-1.0, min(1.0, micSample + sysSample))
            mixed.append(Int16(sum * Float(Int16.max)))
        }
        return mixed
    }

    public static func convertToPCM16(_ samples: [Float], paddedTo targetCount: Int) -> [Int16] {
        let count = max(samples.count, targetCount)
        guard count > 0 else { return [] }

        var output = [Int16]()
        output.reserveCapacity(count)
        for index in 0..<count {
            if index < samples.count {
                let clamped = max(-1.0, min(1.0, samples[index]))
                output.append(Int16(clamped * Float(Int16.max)))
            } else {
                output.append(0)
            }
        }
        return output
    }

    public static func rmsLevel(of samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sumSquares: Double = 0
        for sample in samples {
            sumSquares += Double(sample * sample)
        }
        let rms = sqrt(sumSquares / Double(samples.count))
        return min(1.0, max(0.0, Float(rms * 4.5)))
    }
}

public struct DualTrackAligner: Sendable {
    public static func drainAligned(
        mic: inout [Float],
        system: inout [Float],
        maxDriftSamples: Int = 3200,
        flushAll: Bool = false
    ) -> (mic: [Int16], system: [Int16], mixed: [Int16]) {
        guard !mic.isEmpty || !system.isEmpty else {
            return ([], [], [])
        }

        let drainedMic: [Float]
        let drainedSystem: [Float]
        let frameCount: Int

        if flushAll {
            drainedMic = mic
            drainedSystem = system
            mic.removeAll(keepingCapacity: true)
            system.removeAll(keepingCapacity: true)
            frameCount = max(drainedMic.count, drainedSystem.count)
        } else if !mic.isEmpty {
            let excessSystem = system.count - mic.count
            if excessSystem > 0 && excessSystem <= maxDriftSamples {
                let consumeCount = mic.count
                drainedMic = mic
                drainedSystem = Array(system.prefix(consumeCount))
                mic.removeAll(keepingCapacity: true)
                system.removeFirst(consumeCount)
                frameCount = consumeCount
            } else {
                drainedMic = mic
                drainedSystem = system
                mic.removeAll(keepingCapacity: true)
                system.removeAll(keepingCapacity: true)
                frameCount = max(drainedMic.count, drainedSystem.count)
            }
        } else {
            drainedMic = []
            drainedSystem = system
            system.removeAll(keepingCapacity: true)
            frameCount = drainedSystem.count
        }

        let micPCM = PCMMixer.convertToPCM16(drainedMic, paddedTo: frameCount)
        let sysPCM = PCMMixer.convertToPCM16(drainedSystem, paddedTo: frameCount)
        let mixedPCM = PCMMixer.mix(mic: drainedMic, system: drainedSystem)
        return (micPCM, sysPCM, mixedPCM)
    }
}

public final class ChunkedWAVWriter {
    public let directory: URL
    public let sampleRate: Int
    public let maxChunkSamples: Int
    public let recordSeparateTracks: Bool

    private var fileHandle: FileHandle?
    private var currentFileURL: URL?
    private var micFileHandle: FileHandle?
    private var currentMicFileURL: URL?
    private var sysFileHandle: FileHandle?
    private var currentSysFileURL: URL?
    private var currentChunkIndex = 0
    private var currentChunkSamples = 0
    private var totalSamplesWritten = 0
    private var finishedChunks: [MeetingChunk] = []

    public init(
        directory: URL,
        sampleRate: Int = 16_000,
        maxChunkDurationSeconds: TimeInterval = 600,
        recordSeparateTracks: Bool = false
    ) throws {
        self.directory = directory
        self.sampleRate = max(1, sampleRate)
        self.maxChunkSamples = max(1, Int(Double(self.sampleRate) * max(1, maxChunkDurationSeconds)))
        self.recordSeparateTracks = recordSeparateTracks
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func append(pcm16Samples: [Int16]) throws {
        guard !pcm16Samples.isEmpty else { return }

        var offset = 0
        while offset < pcm16Samples.count {
            if fileHandle == nil {
                try openNextChunk()
            }

            let remainingCapacity = maxChunkSamples - currentChunkSamples
            let sliceCount = min(remainingCapacity, pcm16Samples.count - offset)
            let slice = pcm16Samples[offset..<(offset + sliceCount)]

            try writePCM16Slice(slice, to: fileHandle)
            if recordSeparateTracks {
                try writePCM16Slice(slice, to: micFileHandle)
                let zeros = Array(repeating: Int16(0), count: sliceCount)
                try writePCM16Slice(zeros[...], to: sysFileHandle)
            }

            currentChunkSamples += sliceCount
            totalSamplesWritten += sliceCount
            offset += sliceCount

            if currentChunkSamples >= maxChunkSamples {
                try closeCurrentChunk()
            }
        }
    }

    public func appendDualTrack(mic: [Int16], system: [Int16], mixed: [Int16]) throws {
        let totalCount = max(mic.count, max(system.count, mixed.count))
        guard totalCount > 0 else { return }

        var offset = 0
        while offset < totalCount {
            if fileHandle == nil {
                try openNextChunk()
            }

            let remainingCapacity = maxChunkSamples - currentChunkSamples
            let sliceCount = min(remainingCapacity, totalCount - offset)
            let end = offset + sliceCount

            try writePCM16Slice(Self.paddedSlice(mixed, from: offset, to: end), to: fileHandle)
            if recordSeparateTracks {
                try writePCM16Slice(Self.paddedSlice(mic, from: offset, to: end), to: micFileHandle)
                try writePCM16Slice(Self.paddedSlice(system, from: offset, to: end), to: sysFileHandle)
            }

            currentChunkSamples += sliceCount
            totalSamplesWritten += sliceCount
            offset += sliceCount

            if currentChunkSamples >= maxChunkSamples {
                try closeCurrentChunk()
            }
        }
    }

    public func finish() throws -> [MeetingChunk] {
        try closeCurrentChunk()
        return finishedChunks
    }

    public func cancel() {
        try? fileHandle?.close()
        try? micFileHandle?.close()
        try? sysFileHandle?.close()
        fileHandle = nil
        currentFileURL = nil
        micFileHandle = nil
        currentMicFileURL = nil
        sysFileHandle = nil
        currentSysFileURL = nil
        try? FileManager.default.removeItem(at: directory)
        finishedChunks.removeAll()
    }

    private func openNextChunk() throws {
        let mixedName = String(format: "chunk-%03d.wav", currentChunkIndex)
        let (mixedURL, mixedHandle) = try openWAVFile(named: mixedName)
        fileHandle = mixedHandle
        currentFileURL = mixedURL

        if recordSeparateTracks {
            let micName = String(format: "chunk-%03d-mic.wav", currentChunkIndex)
            let (micURL, micHandle) = try openWAVFile(named: micName)
            micFileHandle = micHandle
            currentMicFileURL = micURL

            let sysName = String(format: "chunk-%03d-sys.wav", currentChunkIndex)
            let (sysURL, sysHandle) = try openWAVFile(named: sysName)
            sysFileHandle = sysHandle
            currentSysFileURL = sysURL
        }

        currentChunkSamples = 0
    }

    private func openWAVFile(named fileName: String) throws -> (URL, FileHandle) {
        let url = directory.appendingPathComponent(fileName)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        let placeholderHeader = WAVEncoder.encodePCM16Bytes(Data(), sampleRate: sampleRate, channelCount: 1)
        try handle.write(contentsOf: placeholderHeader)
        return (url, handle)
    }

    private func closeCurrentChunk() throws {
        guard let handle = fileHandle, let url = currentFileURL else { return }

        let dataSize = UInt32(currentChunkSamples * 2)
        let riffSize = UInt32(36) &+ dataSize

        if currentChunkSamples > 0 {
            try finalizeWAVFile(handle: handle, riffSize: riffSize, dataSize: dataSize)
            if let micFileHandle {
                try finalizeWAVFile(handle: micFileHandle, riffSize: riffSize, dataSize: dataSize)
            }
            if let sysFileHandle {
                try finalizeWAVFile(handle: sysFileHandle, riffSize: riffSize, dataSize: dataSize)
            }

            let duration = Double(currentChunkSamples) / Double(sampleRate)
            let startOffset = Double(totalSamplesWritten - currentChunkSamples) / Double(sampleRate)
            finishedChunks.append(
                MeetingChunk(
                    index: currentChunkIndex,
                    fileName: url.lastPathComponent,
                    micFileName: currentMicFileURL?.lastPathComponent,
                    systemFileName: currentSysFileURL?.lastPathComponent,
                    startOffsetSeconds: startOffset,
                    durationSeconds: duration
                )
            )
            currentChunkIndex += 1
        } else {
            try handle.close()
            try? FileManager.default.removeItem(at: url)
            if let micFileHandle, let currentMicFileURL {
                try micFileHandle.close()
                try? FileManager.default.removeItem(at: currentMicFileURL)
            }
            if let sysFileHandle, let currentSysFileURL {
                try sysFileHandle.close()
                try? FileManager.default.removeItem(at: currentSysFileURL)
            }
        }

        fileHandle = nil
        currentFileURL = nil
        micFileHandle = nil
        currentMicFileURL = nil
        sysFileHandle = nil
        currentSysFileURL = nil
        currentChunkSamples = 0
    }

    private func finalizeWAVFile(handle: FileHandle, riffSize: UInt32, dataSize: UInt32) throws {
        try handle.seek(toOffset: 4)
        try handle.write(contentsOf: littleEndianBytes(riffSize))
        try handle.seek(toOffset: 40)
        try handle.write(contentsOf: littleEndianBytes(dataSize))
        try handle.close()
    }

    private func writePCM16Slice(_ slice: ArraySlice<Int16>, to handle: FileHandle?) throws {
        guard let handle, !slice.isEmpty else { return }
        var data = Data(capacity: slice.count * 2)
        for sample in slice {
            var littleEndian = sample.littleEndian
            withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
        }
        try handle.write(contentsOf: data)
    }

    private static func paddedSlice(_ source: [Int16], from start: Int, to end: Int) -> ArraySlice<Int16> {
        if end <= source.count {
            return source[start..<end]
        }
        var padded = Array(repeating: Int16(0), count: end - start)
        if start < source.count {
            let copyCount = source.count - start
            for i in 0..<copyCount {
                padded[i] = source[start + i]
            }
        }
        return padded[...]
    }

    private func littleEndianBytes(_ value: UInt32) -> Data {
        var littleEndian = value.littleEndian
        return withUnsafeBytes(of: &littleEndian) { Data($0) }
    }
}
