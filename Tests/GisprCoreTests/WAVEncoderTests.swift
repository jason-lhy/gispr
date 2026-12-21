import Foundation
import Testing
@testable import GisprCore

struct WAVEncoderTests {
    @Test func encodesValidRIFFHeaderAndPCM16Payload() {
        let samples: [Int16] = [0, 1000, -1000, Int16.max, Int16.min]
        let wav = WAVEncoder.encodePCM16Mono(samples: samples, sampleRate: 16_000)

        #expect(wav.count == 44 + samples.count * 2)
        #expect(String(data: wav[0..<4], encoding: .ascii) == "RIFF")
        #expect(readUInt32LE(wav, at: 4) == UInt32(36 + samples.count * 2))
        #expect(String(data: wav[8..<12], encoding: .ascii) == "WAVE")
        #expect(String(data: wav[12..<16], encoding: .ascii) == "fmt ")
        #expect(readUInt32LE(wav, at: 16) == 16)
        #expect(readUInt16LE(wav, at: 20) == 1)
        #expect(readUInt16LE(wav, at: 22) == 1)
        #expect(readUInt32LE(wav, at: 24) == 16_000)
        #expect(readUInt32LE(wav, at: 28) == 32_000)
        #expect(readUInt16LE(wav, at: 32) == 2)
        #expect(readUInt16LE(wav, at: 34) == 16)
        #expect(String(data: wav[36..<40], encoding: .ascii) == "data")
        #expect(readUInt32LE(wav, at: 40) == UInt32(samples.count * 2))

        let decodedSample = Int16(bitPattern: readUInt16LE(wav, at: 44 + 4))
        #expect(decodedSample == -1000)
    }

    @Test func handlesEmptyPCMBuffer() {
        let wav = WAVEncoder.encodePCM16Bytes(Data(), sampleRate: 16_000, channelCount: 1)
        #expect(wav.count == 44)
        #expect(readUInt32LE(wav, at: 4) == 36)
        #expect(readUInt32LE(wav, at: 40) == 0)
        #expect(WAVEncoder.decodePCM16MonoToFloats(wav).isEmpty)
    }

    @Test func decodesPCM16MonoWAVBackToNormalizedFloats() {
        let samples: [Int16] = [0, 16_384, -16_384, Int16.min]
        let wav = WAVEncoder.encodePCM16Mono(samples: samples, sampleRate: 16_000)
        let floats = WAVEncoder.decodePCM16MonoToFloats(wav)

        #expect(floats.count == 4)
        #expect(floats[0] == 0.0)
        #expect(floats[1] == 0.5)
        #expect(floats[2] == -0.5)
        #expect(floats[3] == -1.0)
    }

    @Test func computesRMSLevelOfWAVData() {
        let silentWAV = WAVEncoder.encodePCM16Mono(samples: Array(repeating: 0, count: 160), sampleRate: 16_000)
        #expect(WAVEncoder.rmsLevel(ofWAVData: silentWAV) == 0.0)

        let loudWAV = WAVEncoder.encodePCM16Mono(samples: Array(repeating: 8_192, count: 160), sampleRate: 16_000)
        let rms = WAVEncoder.rmsLevel(ofWAVData: loudWAV) ?? 0
        #expect(rms > 0.2 && rms < 0.3)

        #expect(WAVEncoder.rmsLevel(ofWAVData: Data([1, 2, 3, 4])) == nil)
    }

    private func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}
