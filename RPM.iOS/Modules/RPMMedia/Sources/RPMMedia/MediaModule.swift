internal import RPMMediaC

/// The only way to call rpm's media module (FFmpeg and Chromaprint behind a small C interface).
public final class MediaModule: Sendable {
    public static let shared = MediaModule()

    private init() {}
}
