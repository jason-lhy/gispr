import Foundation

public struct AudioTrackEnergyProfile: Equatable, Sendable {
    public let windowDurationSeconds: TimeInterval
    public let rmsWindows: [Float]
    public let speechThreshold: Float

    public init(
        windowDurationSeconds: TimeInterval = 0.25,
        rmsWindows: [Float],
        speechThreshold: Float = 0.008
    ) {
        self.windowDurationSeconds = max(0.01, windowDurationSeconds)
        self.rmsWindows = rmsWindows
        self.speechThreshold = speechThreshold
    }

    public var activeSpeechDurationSeconds: TimeInterval {
        let activeCount = rmsWindows.reduce(0) { count, rms in
            count + (rms >= speechThreshold ? 1 : 0)
        }
        return Double(activeCount) * windowDurationSeconds
    }

    public func hasSpeech(minimumActiveSeconds: TimeInterval = 0.25) -> Bool {
        activeSpeechDurationSeconds >= minimumActiveSeconds
    }

    public func averageRMS(from start: TimeInterval, to end: TimeInterval) -> Float {
        guard !rmsWindows.isEmpty else { return 0 }
        let startIndex = max(0, min(rmsWindows.count - 1, Int(floor(max(0, start) / windowDurationSeconds))))
        let endIndex = max(startIndex, min(rmsWindows.count - 1, Int(floor(max(start, end) / windowDurationSeconds))))
        var sum: Float = 0
        var count = 0
        for idx in startIndex...endIndex {
            sum += rmsWindows[idx]
            count += 1
        }
        return count > 0 ? sum / Float(count) : 0
    }
}

public enum AudioTrackAnalyzer {
    public static func analyzeWAVFiles(
        _ urls: [URL],
        sampleRate: Int = 16_000,
        windowDurationSeconds: TimeInterval = 0.25,
        speechThreshold: Float = 0.008
    ) -> AudioTrackEnergyProfile {
        let safeRate = max(1, sampleRate)
        let samplesPerWindow = max(1, Int(Double(safeRate) * max(0.01, windowDurationSeconds)))
        var windows: [Float] = []
        var sumSquares: Double = 0
        var samplesInWindow = 0

        for url in urls {
            guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }

            guard (try? handle.seek(toOffset: 44)) != nil else { continue }
            let readSize = max(samplesPerWindow * 2, 32_768)

            while let data = try? handle.read(upToCount: readSize), !data.isEmpty {
                let sampleCount = data.count / 2
                data.withUnsafeBytes { rawBuffer in
                    guard let base = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                    for i in 0..<sampleCount {
                        let lo = UInt16(base[i * 2])
                        let hi = UInt16(base[i * 2 + 1]) << 8
                        let sample = Int16(bitPattern: lo | hi)
                        let normalized = Double(sample) / 32768.0
                        sumSquares += normalized * normalized
                        samplesInWindow += 1

                        if samplesInWindow >= samplesPerWindow {
                            windows.append(Float(sqrt(sumSquares / Double(samplesInWindow))))
                            sumSquares = 0
                            samplesInWindow = 0
                        }
                    }
                }
            }
        }

        if samplesInWindow > 0 {
            windows.append(Float(sqrt(sumSquares / Double(samplesInWindow))))
        }

        return AudioTrackEnergyProfile(
            windowDurationSeconds: windowDurationSeconds,
            rmsWindows: windows,
            speechThreshold: speechThreshold
        )
    }
}

public enum TranscriptMerger {
    public static func textSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let a = normalizeForSimilarity(lhs)
        let b = normalizeForSimilarity(rhs)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        if a == b { return 1.0 }

        let charsA = Array(a)
        let charsB = Array(b)
        if charsA.count < 2 || charsB.count < 2 {
            return a == b ? 1.0 : 0.0
        }

        let bigramsA = bigramCounts(charsA)
        let bigramsB = bigramCounts(charsB)
        var intersection = 0
        for (gram, countA) in bigramsA {
            if let countB = bigramsB[gram] {
                intersection += min(countA, countB)
            }
        }
        let total = (charsA.count - 1) + (charsB.count - 1)
        return total > 0 ? (2.0 * Double(intersection)) / Double(total) : 0.0
    }

    public static func assignSpeakers(
        to pieces: [TimedTranscriptPiece],
        diarizationSpans: [DiarizationSpan],
        fallbackSpeaker: String = "Others"
    ) -> [MeetingTranscriptSegment] {
        guard !pieces.isEmpty else { return [] }
        guard !diarizationSpans.isEmpty else {
            return pieces.compactMap { piece in
                let text = piece.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                return MeetingTranscriptSegment(
                    startSeconds: piece.startSeconds,
                    endSeconds: piece.endSeconds,
                    speakerKey: fallbackSpeaker,
                    source: .remote,
                    text: text
                )
            }
        }

        var idToLabel: [Int: String] = [:]
        var nextSpeakerNumber = 1
        var lastSpeakerIndex: Int?
        var output: [MeetingTranscriptSegment] = []
        output.reserveCapacity(pieces.count)

        for piece in pieces {
            let text = piece.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            var overlapBySpeaker: [Int: TimeInterval] = [:]
            for span in diarizationSpans {
                let start = max(piece.startSeconds, span.startSeconds)
                let end = min(piece.endSeconds, span.endSeconds)
                let overlap = end - start
                if overlap > 0 {
                    overlapBySpeaker[span.speakerIndex, default: 0] += overlap
                }
            }

            let chosenSpeakerIndex: Int?
            if let bestOverlap = overlapBySpeaker.max(by: { lhs, rhs in
                if abs(lhs.value - rhs.value) > 0.0001 {
                    return lhs.value < rhs.value
                }
                return lhs.key > rhs.key
            }) {
                chosenSpeakerIndex = bestOverlap.key
            } else {
                var nearestIndex: Int?
                var nearestDistance = TimeInterval.infinity
                for span in diarizationSpans {
                    let distance: TimeInterval
                    if piece.endSeconds < span.startSeconds {
                        distance = span.startSeconds - piece.endSeconds
                    } else if piece.startSeconds > span.endSeconds {
                        distance = piece.startSeconds - span.endSeconds
                    } else {
                        distance = 0
                    }
                    if distance <= 1.5 && (distance < nearestDistance - 0.0001 || (abs(distance - nearestDistance) <= 0.0001 && span.speakerIndex < (nearestIndex ?? Int.max))) {
                        nearestDistance = distance
                        nearestIndex = span.speakerIndex
                    }
                }
                chosenSpeakerIndex = nearestIndex ?? lastSpeakerIndex
            }

            let speakerLabel: String
            if let idx = chosenSpeakerIndex {
                lastSpeakerIndex = idx
                if let existing = idToLabel[idx] {
                    speakerLabel = existing
                } else {
                    let assigned = "Speaker \(nextSpeakerNumber)"
                    nextSpeakerNumber += 1
                    idToLabel[idx] = assigned
                    speakerLabel = assigned
                }
            } else {
                speakerLabel = fallbackSpeaker
            }

            output.append(
                MeetingTranscriptSegment(
                    startSeconds: piece.startSeconds,
                    endSeconds: piece.endSeconds,
                    speakerKey: speakerLabel,
                    source: .remote,
                    text: text
                )
            )
        }

        return output
    }

    public static func merge(
        micSegments: [MeetingTranscriptSegment],
        systemSegments: [MeetingTranscriptSegment],
        micEnergy: AudioTrackEnergyProfile? = nil,
        systemEnergy: AudioTrackEnergyProfile? = nil
    ) -> [MeetingTranscriptSegment] {
        let filteredMic = micSegments.filter { mic in
            let cleaned = mic.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return false }
            return !isLikelyAcousticBleed(
                mic: mic,
                systemSegments: systemSegments,
                micEnergy: micEnergy,
                systemEnergy: systemEnergy
            )
        }

        let validSystem = systemSegments.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        let sorted = (filteredMic + validSystem).sorted { lhs, rhs in
            if abs(lhs.startSeconds - rhs.startSeconds) > 0.01 {
                return lhs.startSeconds < rhs.startSeconds
            }
            if abs(lhs.endSeconds - rhs.endSeconds) > 0.01 {
                return lhs.endSeconds < rhs.endSeconds
            }
            let lhsRank = lhs.source == .me ? 0 : 1
            let rhsRank = rhs.source == .me ? 0 : 1
            return lhsRank < rhsRank
        }

        return coalesceAdjacent(sorted)
    }

    private static func isLikelyAcousticBleed(
        mic: MeetingTranscriptSegment,
        systemSegments: [MeetingTranscriptSegment],
        micEnergy: AudioTrackEnergyProfile?,
        systemEnergy: AudioTrackEnergyProfile?
    ) -> Bool {
        let windowStart = mic.startSeconds - 1.5
        let windowEnd = mic.endSeconds + 1.5

        for sys in systemSegments {
            let overlaps = sys.endSeconds >= windowStart && sys.startSeconds <= windowEnd
            guard overlaps else { continue }

            let similarity = textSimilarity(mic.text, sys.text)
            guard similarity >= 0.72 else { continue }

            if let micEnergy, let systemEnergy {
                let micRMS = micEnergy.averageRMS(from: mic.startSeconds, to: mic.endSeconds)
                let sysRMS = systemEnergy.averageRMS(from: sys.startSeconds, to: sys.endSeconds)
                if sysRMS >= micRMS * 0.55 {
                    return true
                }
            } else {
                return true
            }
        }
        return false
    }

    private static func coalesceAdjacent(_ sorted: [MeetingTranscriptSegment]) -> [MeetingTranscriptSegment] {
        var result: [MeetingTranscriptSegment] = []
        result.reserveCapacity(sorted.count)

        for segment in sorted {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            if var last = result.last,
               last.speakerKey == segment.speakerKey,
               last.source == segment.source,
               segment.startSeconds - last.endSeconds <= 2.5,
               last.text.count + text.count <= 600 {
                last.text = joinSegmentText(last.text, text)
                last.endSeconds = max(last.endSeconds, segment.endSeconds)
                result[result.count - 1] = last
            } else {
                var normalized = segment
                normalized.text = text
                result.append(normalized)
            }
        }

        return result
    }

    private static func joinSegmentText(_ lhs: String, _ rhs: String) -> String {
        guard let lastScalar = lhs.unicodeScalars.last,
              let firstScalar = rhs.unicodeScalars.first else {
            return lhs + rhs
        }
        if isCJKScalar(lastScalar) && isCJKScalar(firstScalar) {
            return lhs + rhs
        }
        return lhs + " " + rhs
    }

    private static func isCJKScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x3040...0x30FF, 0xAC00...0xD7AF, 0x3000...0x303F, 0xFF00...0xFFEF:
            return true
        default:
            return false
        }
    }

    private static func normalizeForSimilarity(_ raw: String) -> String {
        let lower = raw.lowercased()
        var scalars = String.UnicodeScalarView()
        for scalar in lower.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    private static func bigramCounts(_ chars: [Character]) -> [String: Int] {
        var counts: [String: Int] = [:]
        counts.reserveCapacity(max(1, chars.count - 1))
        for i in 0..<(chars.count - 1) {
            let key = String([chars[i], chars[i + 1]])
            counts[key, default: 0] += 1
        }
        return counts
    }
}

public enum MeetingTranscriptFormatter {
    public static func render(
        segments: [MeetingTranscriptSegment],
        speakerNames: [String: String] = [:]
    ) -> String {
        segments.compactMap { segment in
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let rawName = speakerNames[segment.speakerKey]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (rawName?.isEmpty == false) ? rawName! : segment.speakerKey
            let timestamp = MeetingRecord.formatDuration(segment.startSeconds)
            return "[\(timestamp)]\n\(displayName): \(text)"
        }
        .joined(separator: "\n\n")
    }

    public static func renameSpeakerInPlainTranscript(
        _ transcript: String,
        from oldName: String,
        to newName: String
    ) -> String {
        let source = oldName.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, !target.isEmpty, source != target else {
            return transcript
        }

        let lines = transcript.components(separatedBy: "\n")
        return lines.map { line in
            let trimmedLeading = line.drop { $0 == " " || $0 == "\t" }
            let leading = line.prefix(line.count - trimmedLeading.count)
            if trimmedLeading.hasPrefix("\(source):") {
                let remainder = trimmedLeading.dropFirst(source.count + 1)
                return "\(leading)\(target):\(remainder)"
            }
            if trimmedLeading.hasPrefix("\(source)：") {
                let remainder = trimmedLeading.dropFirst(source.count + 1)
                return "\(leading)\(target)：\(remainder)"
            }
            return line
        }
        .joined(separator: "\n")
    }
}
