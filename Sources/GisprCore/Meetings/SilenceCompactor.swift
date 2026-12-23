import Foundation

public struct CompactedSpan: Equatable, Sendable {
    public let originalStartSeconds: TimeInterval
    public let originalEndSeconds: TimeInterval
    public let compactedStartSeconds: TimeInterval

    public init(
        originalStartSeconds: TimeInterval,
        originalEndSeconds: TimeInterval,
        compactedStartSeconds: TimeInterval
    ) {
        self.originalStartSeconds = max(0, originalStartSeconds)
        self.originalEndSeconds = max(self.originalStartSeconds, originalEndSeconds)
        self.compactedStartSeconds = max(0, compactedStartSeconds)
    }

    public var durationSeconds: TimeInterval {
        max(0, originalEndSeconds - originalStartSeconds)
    }

    public var compactedEndSeconds: TimeInterval {
        compactedStartSeconds + durationSeconds
    }
}

public struct CompactedTimeMap: Equatable, Sendable {
    public let spans: [CompactedSpan]
    public let originalDurationSeconds: TimeInterval
    public let compactedDurationSeconds: TimeInterval

    public init(
        spans: [CompactedSpan],
        originalDurationSeconds: TimeInterval,
        compactedDurationSeconds: TimeInterval
    ) {
        self.spans = spans
        self.originalDurationSeconds = max(0, originalDurationSeconds)
        self.compactedDurationSeconds = max(0, compactedDurationSeconds)
    }

    public func mapToOriginal(_ compactedTime: TimeInterval) -> TimeInterval {
        guard !spans.isEmpty else { return max(0, compactedTime) }
        let clamped = max(0, min(compactedDurationSeconds, compactedTime))

        for span in spans {
            if clamped >= span.compactedStartSeconds && clamped <= span.compactedEndSeconds {
                return span.originalStartSeconds + (clamped - span.compactedStartSeconds)
            }
        }

        if let last = spans.last, clamped > last.compactedEndSeconds {
            return last.originalEndSeconds
        }
        return spans[0].originalStartSeconds
    }

    public func mapRange(start: TimeInterval, end: TimeInterval) -> (start: TimeInterval, end: TimeInterval) {
        let safeStart = max(0, start)
        let safeEnd = max(safeStart, end)
        guard !spans.isEmpty else { return (safeStart, safeEnd) }

        var bestSpan = spans[0]
        var bestOverlap: TimeInterval = -1

        for span in spans {
            let overlapStart = max(safeStart, span.compactedStartSeconds)
            let overlapEnd = min(safeEnd, span.compactedEndSeconds)
            let overlap = overlapEnd - overlapStart
            if overlap > bestOverlap {
                bestOverlap = overlap
                bestSpan = span
            }
        }

        if bestOverlap <= 0 {
            let midpoint = (safeStart + safeEnd) * 0.5
            var bestDistance = TimeInterval.infinity
            for span in spans {
                let distance: TimeInterval
                if midpoint < span.compactedStartSeconds {
                    distance = span.compactedStartSeconds - midpoint
                } else if midpoint > span.compactedEndSeconds {
                    distance = midpoint - span.compactedEndSeconds
                } else {
                    distance = 0
                }
                if distance < bestDistance {
                    bestDistance = distance
                    bestSpan = span
                }
            }
        }

        let clampedStart = max(bestSpan.compactedStartSeconds, min(bestSpan.compactedEndSeconds, safeStart))
        let clampedEnd = max(clampedStart, min(bestSpan.compactedEndSeconds, safeEnd))
        let mappedStart = bestSpan.originalStartSeconds + (clampedStart - bestSpan.compactedStartSeconds)
        let mappedEnd = bestSpan.originalStartSeconds + (clampedEnd - bestSpan.compactedStartSeconds)
        return (mappedStart, mappedEnd)
    }
}

public struct CompactedTrackResult: Equatable, Sendable {
    public let wavFiles: [URL]
    public let timeMap: CompactedTimeMap?
    public let didCompact: Bool

    public init(wavFiles: [URL], timeMap: CompactedTimeMap?, didCompact: Bool) {
        self.wavFiles = wavFiles
        self.timeMap = timeMap
        self.didCompact = didCompact
    }
}

public enum SilenceCompactor {
    public static func buildTimeMap(
        from profile: AudioTrackEnergyProfile,
        paddingSeconds: TimeInterval = 0.5,
        minSilenceToCutSeconds: TimeInterval = 2.0,
        minSavingsRatio: Double = 0.20,
        minSavingsSeconds: TimeInterval = 4.0
    ) -> CompactedTimeMap? {
        let totalWindows = profile.rmsWindows.count
        guard totalWindows > 0 else { return nil }

        let windowDuration = profile.windowDurationSeconds
        let originalDuration = Double(totalWindows) * windowDuration
        let padWindows = max(0, Int(ceil(paddingSeconds / windowDuration)))

        var active = Array(repeating: false, count: totalWindows)
        var anyActive = false
        for idx in 0..<totalWindows {
            if profile.rmsWindows[idx] >= profile.speechThreshold {
                anyActive = true
                let low = max(0, idx - padWindows)
                let high = min(totalWindows - 1, idx + padWindows)
                for p in low...high {
                    active[p] = true
                }
            }
        }
        guard anyActive else { return nil }

        var rawIntervals: [(startWindow: Int, endWindow: Int)] = []
        var runStart: Int?
        for idx in 0..<totalWindows {
            if active[idx] {
                if runStart == nil { runStart = idx }
            } else if let start = runStart {
                rawIntervals.append((start, idx))
                runStart = nil
            }
        }
        if let start = runStart {
            rawIntervals.append((start, totalWindows))
        }

        let minSilenceWindows = max(1, Int(ceil(minSilenceToCutSeconds / windowDuration)))
        var mergedIntervals: [(startWindow: Int, endWindow: Int)] = []
        for interval in rawIntervals {
            if let last = mergedIntervals.last, interval.startWindow - last.endWindow < minSilenceWindows {
                mergedIntervals[mergedIntervals.count - 1] = (last.startWindow, interval.endWindow)
            } else {
                mergedIntervals.append(interval)
            }
        }

        var spans: [CompactedSpan] = []
        var compactedCursor: TimeInterval = 0
        for interval in mergedIntervals {
            let origStart = Double(interval.startWindow) * windowDuration
            let origEnd = min(originalDuration, Double(interval.endWindow) * windowDuration)
            let span = CompactedSpan(
                originalStartSeconds: origStart,
                originalEndSeconds: origEnd,
                compactedStartSeconds: compactedCursor
            )
            spans.append(span)
            compactedCursor += span.durationSeconds
        }

        let saved = originalDuration - compactedCursor
        guard saved >= minSavingsSeconds,
              (saved / max(0.001, originalDuration)) >= minSavingsRatio else {
            return nil
        }

        return CompactedTimeMap(
            spans: spans,
            originalDurationSeconds: originalDuration,
            compactedDurationSeconds: compactedCursor
        )
    }

    public static func compactWAVFiles(
        _ urls: [URL],
        outputDirectory: URL,
        baseName: String,
        sampleRate: Int = 16_000,
        windowDurationSeconds: TimeInterval = 0.25,
        speechThreshold: Float = 0.008,
        paddingSeconds: TimeInterval = 0.5,
        minSilenceToCutSeconds: TimeInterval = 2.0,
        minSavingsRatio: Double = 0.20,
        minSavingsSeconds: TimeInterval = 4.0
    ) throws -> CompactedTrackResult {
        let profile = AudioTrackAnalyzer.analyzeWAVFiles(
            urls,
            sampleRate: sampleRate,
            windowDurationSeconds: windowDurationSeconds,
            speechThreshold: speechThreshold
        )
        guard let timeMap = buildTimeMap(
            from: profile,
            paddingSeconds: paddingSeconds,
            minSilenceToCutSeconds: minSilenceToCutSeconds,
            minSavingsRatio: minSavingsRatio,
            minSavingsSeconds: minSavingsSeconds
        ) else {
            return CompactedTrackResult(wavFiles: urls, timeMap: nil, didCompact: false)
        }

        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let outputURL = outputDirectory.appendingPathComponent("\(baseName)-compacted.wav")
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }

        let safeRate = max(1, sampleRate)
        let fileRanges = buildFileSampleRanges(for: urls)
        guard !fileRanges.isEmpty else {
            return CompactedTrackResult(wavFiles: urls, timeMap: nil, didCompact: false)
        }

        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        let outHandle = try FileHandle(forWritingTo: outputURL)
        let placeholderHeader = WAVEncoder.encodePCM16Bytes(Data(), sampleRate: safeRate, channelCount: 1)
        try outHandle.write(contentsOf: placeholderHeader)

        var totalWrittenBytes: UInt64 = 0
        var openHandles: [URL: FileHandle] = [:]
        defer {
            for handle in openHandles.values {
                try? handle.close()
            }
        }

        for span in timeMap.spans {
            let spanStartSample = max(0, Int(floor(span.originalStartSeconds * Double(safeRate))))
            let spanEndSample = max(spanStartSample, Int(ceil(span.originalEndSeconds * Double(safeRate))))

            for entry in fileRanges {
                let overlapStart = max(spanStartSample, entry.globalStartSample)
                let overlapEnd = min(spanEndSample, entry.globalEndSample)
                guard overlapEnd > overlapStart else { continue }

                let localStartSample = overlapStart - entry.globalStartSample
                var remainingBytes = (overlapEnd - overlapStart) * 2
                var fileOffset = UInt64(44 + localStartSample * 2)

                let inHandle: FileHandle
                if let existing = openHandles[entry.url] {
                    inHandle = existing
                } else {
                    let opened = try FileHandle(forReadingFrom: entry.url)
                    openHandles[entry.url] = opened
                    inHandle = opened
                }

                try inHandle.seek(toOffset: fileOffset)
                while remainingBytes > 0 {
                    let toRead = min(remainingBytes, 65_536)
                    guard let data = try inHandle.read(upToCount: toRead), !data.isEmpty else { break }
                    try outHandle.write(contentsOf: data)
                    totalWrittenBytes += UInt64(data.count)
                    remainingBytes -= data.count
                    fileOffset += UInt64(data.count)
                }
            }
        }

        guard totalWrittenBytes > 0 else {
            try outHandle.close()
            try? FileManager.default.removeItem(at: outputURL)
            return CompactedTrackResult(wavFiles: urls, timeMap: nil, didCompact: false)
        }

        let dataSize = UInt32(min(totalWrittenBytes, UInt64(UInt32.max - 36)))
        let riffSize = UInt32(36) &+ dataSize
        try outHandle.seek(toOffset: 4)
        var riffLE = riffSize.littleEndian
        try outHandle.write(contentsOf: withUnsafeBytes(of: &riffLE) { Data($0) })
        try outHandle.seek(toOffset: 40)
        var dataLE = dataSize.littleEndian
        try outHandle.write(contentsOf: withUnsafeBytes(of: &dataLE) { Data($0) })
        try outHandle.close()

        return CompactedTrackResult(wavFiles: [outputURL], timeMap: timeMap, didCompact: true)
    }

    public static func remapSegments(
        _ segments: [MeetingTranscriptSegment],
        using timeMap: CompactedTimeMap?
    ) -> [MeetingTranscriptSegment] {
        guard let timeMap else { return segments }
        return segments.map { segment in
            let mapped = timeMap.mapRange(start: segment.startSeconds, end: segment.endSeconds)
            var copy = segment
            copy.startSeconds = mapped.start
            copy.endSeconds = mapped.end
            return copy
        }
    }

    public static func remapPieces(
        _ pieces: [TimedTranscriptPiece],
        using timeMap: CompactedTimeMap?
    ) -> [TimedTranscriptPiece] {
        guard let timeMap else { return pieces }
        return pieces.map { piece in
            let mapped = timeMap.mapRange(start: piece.startSeconds, end: piece.endSeconds)
            return TimedTranscriptPiece(
                startSeconds: mapped.start,
                endSeconds: mapped.end,
                text: piece.text
            )
        }
    }

    private struct FileSampleRange {
        let url: URL
        let globalStartSample: Int
        let globalEndSample: Int
    }

    private static func buildFileSampleRanges(for urls: [URL]) -> [FileSampleRange] {
        var ranges: [FileSampleRange] = []
        var cursor = 0
        for url in urls {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let fileSize = (attrs[.size] as? NSNumber)?.intValue,
                  fileSize > 44 else {
                continue
            }
            let sampleCount = (fileSize - 44) / 2
            guard sampleCount > 0 else { continue }
            ranges.append(
                FileSampleRange(
                    url: url,
                    globalStartSample: cursor,
                    globalEndSample: cursor + sampleCount
                )
            )
            cursor += sampleCount
        }
        return ranges
    }
}
