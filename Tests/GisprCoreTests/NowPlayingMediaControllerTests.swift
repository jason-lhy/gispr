import Testing
import GisprCore

@MainActor
struct NowPlayingMediaControllerTests {
    @Test func pausesPlayingMediaAndResumesIt() async {
        let player = FakeMediaPlayer(state: .playing)
        let controller = player.makeController()

        #expect(await controller.pauseIfPlaying())
        #expect(player.state == .paused)

        await controller.resume()
        #expect(player.state == .playing)
        #expect(!player.openedAppleMusic)
    }

    @Test(arguments: [.noPlayer, .paused, nil] as [NowPlayingState?])
    func leavesMediaAloneWhenNothingIsKnownToBePlaying(state: NowPlayingState?) async {
        let player = FakeMediaPlayer(state: state)

        #expect(await player.makeController().pauseIfPlaying() == false)
        #expect(player.state == state)
        #expect(!player.openedAppleMusic)
    }

    @Test func resumeDoesNotOpenAppleMusicAfterPlayerQuits() async {
        let player = FakeMediaPlayer(state: .playing)
        let controller = player.makeController()

        #expect(await controller.pauseIfPlaying())
        player.state = .noPlayer
        await controller.resume()

        #expect(!player.openedAppleMusic)
    }

    @Test func resumeKeepsMediaPlayingWhenUserAlreadyResumedIt() async {
        let player = FakeMediaPlayer(state: .playing)
        let controller = player.makeController()

        #expect(await controller.pauseIfPlaying())
        player.state = .playing
        await controller.resume()

        #expect(player.state == .playing)
    }
}

/// Responds to the Play/Pause key like macOS, which opens Apple Music when no player is active.
@MainActor
private final class FakeMediaPlayer {
    var state: NowPlayingState?
    private(set) var openedAppleMusic = false

    init(state: NowPlayingState?) {
        self.state = state
    }

    func makeController() -> NowPlayingMediaController {
        NowPlayingMediaController(
            readNowPlayingState: { await self.state },
            postPlayPauseKey: { await self.pressPlayPause() }
        )
    }

    private func pressPlayPause() {
        switch state {
        case .playing: state = .paused
        case .paused: state = .playing
        case .noPlayer, nil: openedAppleMusic = true
        }
    }
}
