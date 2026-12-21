import Foundation
import Testing
@testable import GisprCore

struct ChunkedWAVWriterTests {
    @Test func mixesMicAndSystemWithClamping() {
        let mixed = PCMMixer.mix(mic: [0.5, 0.8, -0.9], system: [0.25, 0.6])
        #expect(mixed.count == 3)
        #expect(mixed[0] == Int16(0.75 * Float(Int16.max)))
        #expect(mixed[1] == Int16.max)
        #expect(mixed[2] == Int16(-0.9 * Float(Int16.max)))
    }

    @Test func splitsChunksAndWritesValidWAVHeaders() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-chunks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let writer = try ChunkedWAVWriter(directory: dir, sampleRate: 100, maxChunkDurationSeconds: 1.0)
        try writer.append(pcm16Samples: Array(repeating: 1000, count: 100))
        try writer.append(pcm16Samples: Array(repeating: -1000, count: 50))
        let chunks = try writer.finish()

        #expect(chunks.count == 2)
        #expect(chunks[0].fileName == "chunk-000.wav")
        #expect(chunks[0].startOffsetSeconds == 0)
        #expect(chunks[0].durationSeconds == 1.0)
        #expect(chunks[1].fileName == "chunk-001.wav")
        #expect(chunks[1].startOffsetSeconds == 1.0)
        #expect(chunks[1].durationSeconds == 0.5)

        let wav0 = try Data(contentsOf: dir.appendingPathComponent("chunk-000.wav"))
        let wav1 = try Data(contentsOf: dir.appendingPathComponent("chunk-001.wav"))
        #expect(wav0.count == 44 + 200)
        #expect(wav1.count == 44 + 100)
        #expect(WAVEncoder.decodePCM16MonoToFloats(wav0).count == 100)
        #expect(WAVEncoder.decodePCM16MonoToFloats(wav1).count == 50)
    }

    @Test func cancelRemovesAudioDirectory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-cancel-\(UUID().uuidString)")
        let writer = try ChunkedWAVWriter(directory: dir, sampleRate: 100, maxChunkDurationSeconds: 1.0)
        try writer.append(pcm16Samples: Array(repeating: 500, count: 20))
        writer.cancel()
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }
}
