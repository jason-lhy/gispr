import Foundation

public enum WAVEncoder {
    public static func encodePCM16Mono(samples: [Int16], sampleRate: Int = 16_000) -> Data {
        var pcmBytes = Data(capacity: samples.count * 2)
        for sample in samples {
            var littleEndian = sample.littleEndian
            withUnsafeBytes(of: &littleEndian) { pcmBytes.append(contentsOf: $0) }
        }
        return encodePCM16Bytes(pcmBytes, sampleRate: sampleRate, channelCount: 1)
    }

    public static func encodePCM16Bytes(
        _ pcmBytes: Data,
        sampleRate: Int = 16_000,
        channelCount: Int = 1
    ) -> Data {
        let bitsPerSample: UInt16 = 16
        let channels = UInt16(max(1, channelCount))
        let rate = UInt32(max(1, sampleRate))
        let blockAlign = channels * (bitsPerSample / 8)
        let byteRate = rate * UInt32(blockAlign)
        let dataSize = UInt32(pcmBytes.count)
        let riffChunkSize = UInt32(36) &+ dataSize

        var data = Data(capacity: 44 + pcmBytes.count)
        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46])
        appendLE(&data, riffChunkSize)
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45])
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20])
        appendLE(&data, UInt32(16))
        appendLE(&data, UInt16(1))
        appendLE(&data, channels)
        appendLE(&data, rate)
        appendLE(&data, byteRate)
        appendLE(&data, blockAlign)
        appendLE(&data, bitsPerSample)
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61])
        appendLE(&data, dataSize)
        data.append(pcmBytes)
        return data
    }

    private static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
    }
}
