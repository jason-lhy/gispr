import Dispatch
import Foundation
import GisprCore
import os

final class SystemMediaController: MediaPlaybackControllerProtocol, @unchecked Sendable {
    private typealias IsPlayingFn = @convention(c) (DispatchQueue, @escaping @convention(block) (Bool) -> Void) -> Void
    private typealias SendCommandFn = @convention(c) (UInt32, CFDictionary?) -> UInt8

    private static let commandPlay: UInt32 = 0
    private static let commandPause: UInt32 = 1

    private let frameworkHandle: UnsafeMutableRawPointer?
    private let getIsPlayingFn: IsPlayingFn?
    private let sendCommandFn: SendCommandFn?
    private let callbackQueue = DispatchQueue(label: "com.gispr.mediaremote", qos: .userInitiated)

    init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
        self.frameworkHandle = handle
        if let handle {
            if let sym = dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") {
                self.getIsPlayingFn = unsafeBitCast(sym, to: IsPlayingFn.self)
            } else {
                self.getIsPlayingFn = nil
            }
            if let sym = dlsym(handle, "MRMediaRemoteSendCommand") {
                self.sendCommandFn = unsafeBitCast(sym, to: SendCommandFn.self)
            } else {
                self.sendCommandFn = nil
            }
        } else {
            self.getIsPlayingFn = nil
            self.sendCommandFn = nil
        }
    }

    func pauseIfPlaying() async -> Bool {
        guard let sendCommandFn else { return false }
        let isPlaying = await isNowPlaying()
        guard isPlaying else { return false }
        _ = sendCommandFn(Self.commandPause, nil)
        return true
    }

    func resume() async {
        guard let sendCommandFn else { return }
        _ = sendCommandFn(Self.commandPlay, nil)
    }

    private func isNowPlaying() async -> Bool {
        guard let getIsPlayingFn else { return false }
        let queue = callbackQueue

        return await withCheckedContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable (Bool) -> Void = { value in
                let shouldResume = resumed.withLock { alreadyResumed -> Bool in
                    if alreadyResumed { return false }
                    alreadyResumed = true
                    return true
                }
                if shouldResume {
                    continuation.resume(returning: value)
                }
            }

            queue.asyncAfter(deadline: .now() + .milliseconds(300)) {
                finish(false)
            }

            getIsPlayingFn(queue) { playing in
                finish(playing)
            }
        }
    }
}
