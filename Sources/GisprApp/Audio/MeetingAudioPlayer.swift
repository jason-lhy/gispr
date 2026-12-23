import AVFoundation
import Foundation
import GisprCore
import Observation

@MainActor
@Observable
final class MeetingAudioPlayer {
    static let availableRates: [Float] = [1.0, 1.25, 1.5, 2.0]

    private(set) var loadedMeetingID: UUID?
    private(set) var isPlaying = false
    private(set) var currentTime: TimeInterval = 0
    private(set) var totalDuration: TimeInterval = 0
    private(set) var playbackRate: Float = 1.0

    private struct PlaybackSegment {
        let url: URL
        let startOffset: TimeInterval
        let duration: TimeInterval
    }

    @ObservationIgnored private var segments: [PlaybackSegment] = []
    @ObservationIgnored private var currentSegmentIndex = 0
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var progressTimer: Timer?

    var formattedRate: String {
        if playbackRate == 1.0 { return "1x" }
        if playbackRate == 1.5 { return "1.5x" }
        if playbackRate == 2.0 { return "2x" }
        return String(format: "%.2gx", playbackRate)
    }

    func hasPlayableAudio(for meeting: MeetingRecord, in audioDirectory: URL) -> Bool {
        !resolveSegments(for: meeting, in: audioDirectory).isEmpty
    }

    func duration(for meeting: MeetingRecord, in audioDirectory: URL) -> TimeInterval {
        if loadedMeetingID == meeting.id, totalDuration > 0 {
            return totalDuration
        }
        let resolved = resolveSegments(for: meeting, in: audioDirectory)
        let segDuration = resolved.reduce(0) { $0 + $1.duration }
        return max(segDuration, meeting.durationSeconds)
    }

    func togglePlayPause(meeting: MeetingRecord, audioDirectory: URL) {
        if loadedMeetingID == meeting.id, let player {
            if isPlaying {
                player.pause()
                isPlaying = false
                stopTimer()
            } else {
                player.rate = playbackRate
                if player.play() {
                    isPlaying = true
                    startTimer()
                }
            }
            return
        }

        seek(to: 0, meeting: meeting, audioDirectory: audioDirectory, autoplay: true)
    }

    func seek(
        to seconds: TimeInterval,
        meeting: MeetingRecord,
        audioDirectory: URL,
        autoplay: Bool = false
    ) {
        let wasPlaying = isPlaying && loadedMeetingID == meeting.id
        if loadedMeetingID != meeting.id || segments.isEmpty {
            let resolved = resolveSegments(for: meeting, in: audioDirectory)
            guard !resolved.isEmpty else { return }
            segments = resolved
            loadedMeetingID = meeting.id
            let sum = resolved.reduce(0) { $0 + $1.duration }
            totalDuration = max(sum, meeting.durationSeconds)
        }

        guard !segments.isEmpty else { return }
        let clamped = max(0, min(totalDuration > 0 ? totalDuration : .greatestFiniteMagnitude, seconds))
        let targetIndex = segmentIndex(for: clamped)
        let segment = segments[targetIndex]
        let localOffset = max(0, clamped - segment.startOffset)

        do {
            if player == nil || currentSegmentIndex != targetIndex {
                try loadSegment(at: targetIndex)
            }
            guard let player else { return }
            player.currentTime = min(localOffset, max(0, player.duration - 0.01))
            player.rate = playbackRate
            currentTime = segment.startOffset + player.currentTime
            if autoplay || wasPlaying {
                if player.play() {
                    isPlaying = true
                    startTimer()
                }
            } else {
                isPlaying = false
                stopTimer()
            }
        } catch {
            stop()
        }
    }

    func cyclePlaybackRate() {
        let currentIndex = Self.availableRates.firstIndex(of: playbackRate) ?? 0
        let nextRate = Self.availableRates[(currentIndex + 1) % Self.availableRates.count]
        playbackRate = nextRate
        if let player {
            player.rate = nextRate
        }
    }

    func stop() {
        stopTimer()
        player?.stop()
        player = nil
        segments = []
        currentSegmentIndex = 0
        loadedMeetingID = nil
        isPlaying = false
        currentTime = 0
        totalDuration = 0
    }

    private func loadSegment(at index: Int) throws {
        let segment = segments[index]
        let newPlayer = try AVAudioPlayer(contentsOf: segment.url)
        newPlayer.enableRate = true
        newPlayer.rate = playbackRate
        newPlayer.prepareToPlay()
        player = newPlayer
        currentSegmentIndex = index
        if segments.count == 1 && newPlayer.duration > 0 {
            totalDuration = newPlayer.duration
        }
    }

    private func resolveSegments(for meeting: MeetingRecord, in audioDirectory: URL) -> [PlaybackSegment] {
        let fm = FileManager.default
        if let archived = meeting.archivedAudioFileName, !archived.isEmpty {
            let archivedURL = audioDirectory.appendingPathComponent(archived)
            if fm.fileExists(atPath: archivedURL.path) {
                return [
                    PlaybackSegment(
                        url: archivedURL,
                        startOffset: 0,
                        duration: max(0, meeting.durationSeconds)
                    ),
                ]
            }
        }

        var list: [PlaybackSegment] = []
        var fallbackOffset: TimeInterval = 0
        for chunk in meeting.chunks {
            let url = audioDirectory.appendingPathComponent(chunk.fileName)
            guard fm.fileExists(atPath: url.path) else { continue }
            let offset = chunk.startOffsetSeconds >= 0 ? chunk.startOffsetSeconds : fallbackOffset
            let dur = max(0, chunk.durationSeconds)
            list.append(PlaybackSegment(url: url, startOffset: offset, duration: dur))
            fallbackOffset = offset + dur
        }
        return list
    }

    private func segmentIndex(for seconds: TimeInterval) -> Int {
        for (idx, seg) in segments.enumerated() {
            if seconds < seg.startOffset + seg.duration || idx == segments.count - 1 {
                return idx
            }
        }
        return max(0, segments.count - 1)
    }

    private func startTimer() {
        stopTimer()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickProgress()
            }
        }
        progressTimer = timer
    }

    private func stopTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    private func tickProgress() {
        guard let player, currentSegmentIndex < segments.count else {
            isPlaying = false
            stopTimer()
            return
        }

        let segment = segments[currentSegmentIndex]
        if player.isPlaying {
            currentTime = segment.startOffset + player.currentTime
            return
        }

        let nextIndex = currentSegmentIndex + 1
        if nextIndex < segments.count {
            do {
                try loadSegment(at: nextIndex)
                if let nextPlayer = self.player, nextPlayer.play() {
                    currentTime = segments[nextIndex].startOffset
                    return
                }
            } catch {}
        }

        isPlaying = false
        currentTime = totalDuration
        stopTimer()
    }
}
