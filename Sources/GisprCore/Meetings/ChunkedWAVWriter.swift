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

public final class ChunkedWAVWriter {
    public let directory: URL
    public let sampleRate: Int
    public let maxChunkSamples: Int

    private var fileHandle: FileHandle?
    private var currentFileURL: URL?
    private var currentChunkIndex = 0
    private var currentChunkSamples = 0
    private var totalSamplesWritten = 0
    private var finishedChunks: [MeetingChunk] = []

    public init(
        directory: URL,
        sampleRate: Int = 16_000,
        maxChunkDurationSeconds: TimeInterval = 600
    ) throws {
        self.directory = directory
        self.sampleRate = max(1, sampleRate)
        self.maxChunkSamples = max(1, Int(Double(self.sampleRate) * max(1, maxChunkDurationSeconds)))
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

            var data = Data(capacity: sliceCount * 2)
            for sample in slice {
                var littleEndian = sample.littleEndian
                withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
            }

            try fileHandle?.write(contentsOf: data)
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
        fileHandle = nil
        currentFileURL = nil
        try? FileManager.default.removeItem(at: directory)
        finishedChunks.removeAll()
    }

    private func openNextChunk() throws {
        let fileName = String(format: "chunk-%03d.wav", currentChunkIndex)
        let url = directory.appendingPathComponent(fileName)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        let placeholderHeader = WAVEncoder.encodePCM16Bytes(Data(), sampleRate: sampleRate, channelCount: 1)
        try handle.write(contentsOf: placeholderHeader)
        fileHandle = handle
        currentFileURL = url
        currentChunkSamples = 0
    }

    private func closeCurrentChunk() throws {
        guard let handle = fileHandle, let url = currentFileURL else { return }

        let dataSize = UInt32(currentChunkSamples * 2)
        let riffSize = UInt32(36) &+ dataSize

        if currentChunkSamples > 0 {
            try handle.seek(toOffset: 4)
            try handle.write(contentsOf: littleEndianBytes(riffSize))
            try handle.seek(toOffset: 40)
            try handle.write(contentsOf: littleEndianBytes(dataSize))
            try handle.close()

            let duration = Double(currentChunkSamples) / Double(sampleRate)
            let startOffset = Double(totalSamplesWritten - currentChunkSamples) / Double(sampleRate)
            finishedChunks.append(
                MeetingChunk(
                    index: currentChunkIndex,
                    fileName: url.lastPathComponent,
                    startOffsetSeconds: startOffset,
                    durationSeconds: duration
                )
            )
            currentChunkIndex += 1
        } else {
            try handle.close()
            try? FileManager.default.removeItem(at: url)
        }

        fileHandle = nil
        currentFileURL = nil
        currentChunkSamples = 0
    }

    private func littleEndianBytes(_ value: UInt32) -> Data {
        var littleEndian = value.littleEndian
        return withUnsafeBytes(of: &littleEndian) { Data($0) }
    }
}
