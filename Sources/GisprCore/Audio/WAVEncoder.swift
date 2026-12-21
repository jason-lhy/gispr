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

    public static func decodePCM16MonoToFloats(_ wavData: Data) -> [Float] {
        guard wavData.count >= 44 else { return [] }

        let bytes = [UInt8](wavData)
        guard bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
              bytes[8] == 0x57, bytes[9] == 0x41, bytes[10] == 0x56, bytes[11] == 0x45 else {
            return []
        }

        var offset = 12
        while offset + 8 <= bytes.count {
            let isDataChunk = bytes[offset] == 0x64
                && bytes[offset + 1] == 0x61
                && bytes[offset + 2] == 0x74
                && bytes[offset + 3] == 0x61
            let chunkSize = Int(UInt32(bytes[offset + 4])
                | (UInt32(bytes[offset + 5]) << 8)
                | (UInt32(bytes[offset + 6]) << 16)
                | (UInt32(bytes[offset + 7]) << 24))
            let payloadStart = offset + 8
            if isDataChunk {
                let payloadEnd = min(bytes.count, payloadStart + max(0, chunkSize))
                let availableBytes = payloadEnd - payloadStart
                let sampleCount = availableBytes / 2
                guard sampleCount > 0 else { return [] }

                var samples = [Float]()
                samples.reserveCapacity(sampleCount)
                for index in 0..<sampleCount {
                    let lo = UInt16(bytes[payloadStart + index * 2])
                    let hi = UInt16(bytes[payloadStart + index * 2 + 1]) << 8
                    let sample = Int16(bitPattern: lo | hi)
                    samples.append(Float(sample) / 32768.0)
                }
                return samples
            }
            let paddedSize = chunkSize + (chunkSize % 2)
            offset = payloadStart + paddedSize
        }

        return []
    }

    public static func rmsLevel(ofWAVData wavData: Data) -> Float? {
        let samples = decodePCM16MonoToFloats(wavData)
        guard !samples.isEmpty else { return nil }

        var sumSquares: Double = 0
        for sample in samples {
            let value = Double(sample)
            sumSquares += value * value
        }
        return Float(sqrt(sumSquares / Double(samples.count)))
    }

    private static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
    }
}
