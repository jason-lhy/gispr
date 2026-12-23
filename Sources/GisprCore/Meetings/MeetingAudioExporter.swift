import AVFoundation
import Foundation

public protocol MeetingAudioExporting: Sendable {
    func exportTrack(
        wavFiles: [URL],
        outputDirectory: URL,
        baseName: String
    ) throws -> (url: URL, mimeType: String)
}

public struct WAVConcatMeetingAudioExporter: MeetingAudioExporting {
    public let sampleRate: Int

    public init(sampleRate: Int = 16_000) {
        self.sampleRate = sampleRate
    }

    public func exportTrack(
        wavFiles: [URL],
        outputDirectory: URL,
        baseName: String
    ) throws -> (url: URL, mimeType: String) {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let outputURL = outputDirectory.appendingPathComponent("\(baseName).wav")
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }

        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        let outHandle = try FileHandle(forWritingTo: outputURL)
        let placeholderHeader = WAVEncoder.encodePCM16Bytes(Data(), sampleRate: sampleRate, channelCount: 1)
        try outHandle.write(contentsOf: placeholderHeader)

        var totalDataBytes: UInt64 = 0
        for url in wavFiles {
            guard let inHandle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? inHandle.close() }
            guard (try? inHandle.seek(toOffset: 44)) != nil else { continue }

            while let chunk = try? inHandle.read(upToCount: 65_536), !chunk.isEmpty {
                try outHandle.write(contentsOf: chunk)
                totalDataBytes += UInt64(chunk.count)
            }
        }

        let dataSize = UInt32(min(totalDataBytes, UInt64(UInt32.max - 36)))
        let riffSize = UInt32(36) &+ dataSize
        try outHandle.seek(toOffset: 4)
        var riffLE = riffSize.littleEndian
        try outHandle.write(contentsOf: withUnsafeBytes(of: &riffLE) { Data($0) })
        try outHandle.seek(toOffset: 40)
        var dataLE = dataSize.littleEndian
        try outHandle.write(contentsOf: withUnsafeBytes(of: &dataLE) { Data($0) })
        try outHandle.close()

        return (outputURL, "audio/wav")
    }
}

public struct AVFoundationMeetingAudioExporter: MeetingAudioExporting {
    private let wavFallback: WAVConcatMeetingAudioExporter

    public init(sampleRate: Int = 16_000) {
        self.wavFallback = WAVConcatMeetingAudioExporter(sampleRate: sampleRate)
    }

    public func exportTrack(
        wavFiles: [URL],
        outputDirectory: URL,
        baseName: String
    ) throws -> (url: URL, mimeType: String) {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let m4aURL = outputDirectory.appendingPathComponent("\(baseName).m4a")
        if FileManager.default.fileExists(atPath: m4aURL.path) {
            try? FileManager.default.removeItem(at: m4aURL)
        }

        do {
            try writeAAC(wavFiles: wavFiles, to: m4aURL)
            let attrs = try FileManager.default.attributesOfItem(atPath: m4aURL.path)
            let fileSize = (attrs[.size] as? NSNumber)?.intValue ?? 0
            if fileSize > 0 {
                return (m4aURL, "audio/mp4")
            }
            try? FileManager.default.removeItem(at: m4aURL)
        } catch {
            try? FileManager.default.removeItem(at: m4aURL)
        }

        return try wavFallback.exportTrack(
            wavFiles: wavFiles,
            outputDirectory: outputDirectory,
            baseName: baseName
        )
    }

    private func writeAAC(wavFiles: [URL], to outputURL: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ]

        let outputFile = try AVAudioFile(
            forWriting: outputURL,
            settings: settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )

        let chunkFrames: AVAudioFrameCount = 64_000
        var wroteAnyFrames = false

        for wavURL in wavFiles {
            guard FileManager.default.fileExists(atPath: wavURL.path) else { continue }
            let inputFile = try AVAudioFile(
                forReading: wavURL,
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )
            guard inputFile.length > 0 else { continue }
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: inputFile.processingFormat,
                frameCapacity: chunkFrames
            ) else { continue }

            while inputFile.framePosition < inputFile.length {
                buffer.frameLength = 0
                try inputFile.read(into: buffer, frameCount: chunkFrames)
                guard buffer.frameLength > 0 else { break }
                try outputFile.write(from: buffer)
                wroteAnyFrames = true
            }
        }

        guard wroteAnyFrames else {
            throw TranscriptionError.emptyTranscript
        }
    }
}
