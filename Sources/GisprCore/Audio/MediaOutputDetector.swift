public enum MediaOutputDetector {
    private static let ignoredBundleIDs: Set<String> = [
        "com.gispr.app",
        "com.apple.systemsoundserver",
        // The iOS Simulator keeps its output stream open even when nothing is playing.
        "systemsoundserver-simd",
        "com.apple.coreaudiod",
        "com.apple.Siri",
        "com.apple.AccessibilityVisualsAgent",
        "com.apple.audio.AudioComponentRegistrar",
        "com.apple.FaceTime",
        "us.zoom.xos",
        "com.microsoft.teams2",
        "com.hnc.Discord"
    ]

    public static func containsMediaOutput(in activeOutputBundleIDs: [String]) -> Bool {
        activeOutputBundleIDs.contains { !ignoredBundleIDs.contains($0) }
    }
}
