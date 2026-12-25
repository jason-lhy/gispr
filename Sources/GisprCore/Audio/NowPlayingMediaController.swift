public enum NowPlayingState: String, Sendable {
    case playing
    case paused
    case noPlayer
}

/// Pauses and resumes media with a Play/Pause key press.
///
/// macOS opens Apple Music when that key is pressed and no player is active, so the key is only
/// posted when the Now Playing state is known and a player will receive it.
public final class NowPlayingMediaController: MediaPlaybackControllerProtocol {
    private let readNowPlayingState: @Sendable () async -> NowPlayingState?
    private let postPlayPauseKey: @Sendable () async -> Void

    /// - Parameter readNowPlayingState: Returns `nil` when the state cannot be determined.
    public init(
        readNowPlayingState: @escaping @Sendable () async -> NowPlayingState?,
        postPlayPauseKey: @escaping @Sendable () async -> Void
    ) {
        self.readNowPlayingState = readNowPlayingState
        self.postPlayPauseKey = postPlayPauseKey
    }

    public func pauseIfPlaying() async -> Bool {
        guard await readNowPlayingState() == .playing else { return false }
        await postPlayPauseKey()
        return true
    }

    public func resume() async {
        guard await readNowPlayingState() == .paused else { return }
        await postPlayPauseKey()
    }
}
