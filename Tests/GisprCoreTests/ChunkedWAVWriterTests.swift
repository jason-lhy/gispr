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

    @Test func dualTrackAlignerHandlesJitterAndFlush() {
        var mic: [Float] = [0.2, 0.2, 0.2, 0.2]
        var sys: [Float] = [0.5, 0.5, 0.5, 0.5, 0.6, 0.7]

        let first = DualTrackAligner.drainAligned(mic: &mic, system: &sys, maxDriftSamples: 10, flushAll: false)
        #expect(first.mic.count == 4)
        #expect(first.system.count == 4)
        #expect(first.mixed.count == 4)
        #expect(mic.isEmpty)
        #expect(sys == [0.6, 0.7])

        let flushed = DualTrackAligner.drainAligned(mic: &mic, system: &sys, maxDriftSamples: 10, flushAll: true)
        #expect(flushed.mic == [0, 0])
        #expect(flushed.system.count == 2)
        #expect(flushed.mixed.count == 2)
        #expect(sys.isEmpty)
    }

    @Test func writesSynchronizedSeparateTrackWAVChunks() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gispr-dual-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let writer = try ChunkedWAVWriter(
            directory: dir,
            sampleRate: 100,
            maxChunkDurationSeconds: 1.0,
            recordSeparateTracks: true
        )
        let mic = Array(repeating: Int16(1000), count: 120)
        let sys = Array(repeating: Int16(-500), count: 120)
        let mixed = Array(repeating: Int16(500), count: 120)
        try writer.appendDualTrack(mic: mic, system: sys, mixed: mixed)
        let chunks = try writer.finish()

        #expect(chunks.count == 2)
        #expect(chunks[0].hasSeparateTracks)
        #expect(chunks[0].micFileName == "chunk-000-mic.wav")
        #expect(chunks[0].systemFileName == "chunk-000-sys.wav")
        #expect(chunks[1].micFileName == "chunk-001-mic.wav")
        #expect(chunks[1].systemFileName == "chunk-001-sys.wav")

        let mic0 = try Data(contentsOf: dir.appendingPathComponent("chunk-000-mic.wav"))
        let sys0 = try Data(contentsOf: dir.appendingPathComponent("chunk-000-sys.wav"))
        let mix0 = try Data(contentsOf: dir.appendingPathComponent("chunk-000.wav"))
        #expect(WAVEncoder.decodePCM16MonoToFloats(mic0).count == 100)
        #expect(WAVEncoder.decodePCM16MonoToFloats(sys0).count == 100)
        #expect(WAVEncoder.decodePCM16MonoToFloats(mix0).count == 100)

        let mic1 = try Data(contentsOf: dir.appendingPathComponent("chunk-001-mic.wav"))
        let sys1 = try Data(contentsOf: dir.appendingPathComponent("chunk-001-sys.wav"))
        #expect(WAVEncoder.decodePCM16MonoToFloats(mic1).count == 20)
        #expect(WAVEncoder.decodePCM16MonoToFloats(sys1).count == 20)
    }
}
