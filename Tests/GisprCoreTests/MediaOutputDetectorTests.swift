import Testing
import GisprCore

struct MediaOutputDetectorTests {
    @Test func idleSimulatorAudioOutputIsNotMedia() {
        #expect(!MediaOutputDetector.containsMediaOutput(in: ["systemsoundserver-simd"]))
    }

    @Test func musicPlayingAlongsideSimulatorIsMedia() {
        #expect(MediaOutputDetector.containsMediaOutput(in: ["systemsoundserver-simd", "com.spotify.client"]))
    }
}
