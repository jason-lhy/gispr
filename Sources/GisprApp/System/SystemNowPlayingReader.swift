import Foundation
import GisprCore

/// Reads the system Now Playing state through the private MediaRemote framework.
///
/// The query runs in `osascript` because macOS 15.4 and later only answer MediaRemote queries from
/// Apple-signed processes. If a macOS update breaks it, the state reads as `nil` and media is left alone.
enum SystemNowPlayingReader {
    private static let timeout: DispatchTimeInterval = .seconds(2)

    private static let script = """
    ObjC.import('Foundation');
    $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;
    const request = $.NSClassFromString('MRNowPlayingRequest');
    const player = request.localNowPlayingPlayerPath;
    const hasPlayer = !player.isNil() && !player.client.isNil();
    hasPlayer ? (request.localIsPlaying ? 'playing' : 'paused') : 'noPlayer';
    """

    static func readState() async -> NowPlayingState? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runScript())
            }
        }
    }

    private static func runScript() -> NowPlayingState? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", script]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let timeoutWork = DispatchWorkItem { process.terminate() }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout, execute: timeoutWork)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeoutWork.cancel()

        guard process.terminationStatus == 0 else { return nil }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return NowPlayingState(rawValue: text)
    }
}
