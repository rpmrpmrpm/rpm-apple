import Foundation

/// Where a track's audio is.
public enum TrackSource: String, Codable, Sendable {
    /// A file in rpm's own storage, uploaded from a computer.
    case blob

    /// A file in the person's own Dropbox, OneDrive or Google Drive. rpm lists it and plays it
    /// from there, and holds no copy of it.
    case linked
}

/// Whether a linked track's file can be read now.
public enum LinkedState: String, Codable, Sendable {
    case available

    /// The file is gone from the provider, or was moved out of the chosen folders. The app does
    /// not list such a track: ``RPMCloudClient/list(_:onProgress:)`` leaves it out. If the file
    /// comes back, the next read lists it again.
    case missing

    /// The provider refused rpm's sign-in. The track is listed and does not play until the
    /// person signs in to the provider again, in rpm on a computer or on the web.
    case needsSignin = "needs-signin"
}

/// Why the cloud would not give an address for a linked track.
///
/// These are answers about the file or the linked account, not about the network: asking again
/// gives the same answer, so nothing retries them.
public enum LinkedRefusal: Error, Sendable, Equatable {
    /// The file is no longer at the provider (404 `missing`).
    case missing

    /// The linked storage was unlinked (404 `unlinked`).
    case unlinked

    /// The provider refused rpm's sign-in (409 `needs-signin`).
    case needsSignin

    /// The reason the stream route gave, or nil for any other answer.
    static func of(status: Int, body: Data) -> LinkedRefusal? {
        guard status == 404 || status == 409 else { return nil }

        struct Said: Decodable { let reason: String? }
        switch (try? RPMJSON.decoder.decode(Said.self, from: body))?.reason {
        case "missing": return .missing
        case "unlinked": return .unlinked
        case "needs-signin": return .needsSignin
        default: return nil
        }
    }
}

/// The names of the linked storage providers, as people know them. A name is not translated.
public enum LinkedProvider {
    /// "Dropbox" for `dropbox`, and so on. A provider this app does not know is shown by its
    /// code, and a track with no provider by the empty string.
    public static func name(_ provider: String?) -> String {
        switch provider {
        case "dropbox": return "Dropbox"
        case "onedrive": return "OneDrive"
        case "googledrive": return "Google Drive"
        default: return provider ?? ""
        }
    }
}
