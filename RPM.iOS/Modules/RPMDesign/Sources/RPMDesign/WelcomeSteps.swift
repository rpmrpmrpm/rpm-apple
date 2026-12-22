/// A page of the phone's welcome, in the order the pages show. The greeting is not a numbered step.
/// The Android app's welcome has the same pages (`WelcomePage`). The raw value gives the order
/// (``WelcomeSteps/after(_:)``), and the scene keeps the page by it.
public enum WelcomePage: Int, CaseIterable, Sendable {
    case hello, language, music, look, layout, support, spin

    /// The page called `name`, such as "support". Nil for any other word.
    public static func named(_ name: String) -> WelcomePage? {
        allCases.first { "\($0)" == name }
    }
}

/// Which numbered steps the welcome has now, and which one shows for the page asked for.
///
/// The music step is there on a head that can upload from the phone. The support step is there only
/// while the account is asked to support rpm, and the song step only when there is a song to play or
/// one on its way. These can change while the welcome is open: the account's standing can arrive late,
/// a purchase on the support step ends the ask while that step is on screen, and the person's first
/// song arrives during the welcome. So the steps are worked out again on every draw, and a page that is
/// no longer among them shows the next step that is (``shown(for:)``).
public struct WelcomeSteps: Equatable, Sendable {
    /// The numbered steps, in order.
    public let steps: [WelcomePage]

    /// What the last step has to play.
    public enum SongStep: Sendable, Equatable {
        /// No song, and none on its way: no last step.
        case none
        case ready
        /// The person's first song is still being uploaded. The last step shows its waiting face.
        case waiting
    }

    /// - Parameters:
    ///   - asks: the account is asked to support rpm.
    ///   - offersMusic: the head can upload the music on the phone.
    ///   - song: what the last step has to play.
    public init(asks: Bool, offersMusic: Bool, song: SongStep) {
        steps = [.language]
            + (offersMusic ? [.music] : [])
            + [.look, .layout]
            + (asks ? [.support] : [])
            + (song == .none ? [] : [.spin])
    }

    /// A song is ready when one is found; otherwise the last step waits while the upload from the phone
    /// has a track.
    public static func song(hasSong: Bool, uploadHasTracks: Bool) -> SongStep {
        hasSong ? .ready : uploadHasTracks ? .waiting : .none
    }

    /// The page on screen when `page` is asked for: `page` while it is among the steps (or the
    /// greeting), else the next step after it. Nil when no step is left after it.
    public func shown(for page: WelcomePage) -> WelcomePage? {
        page == .hello || steps.contains(page) ? page : after(page)
    }

    /// The step that follows `page`, or nil when it is the last. `page` itself need not be among
    /// the steps.
    public func after(_ page: WelcomePage) -> WelcomePage? {
        steps.first { $0.rawValue > page.rawValue }
    }

    /// The number of `page` in "Step 2 of 4". 1 for a page that is not a step.
    public func number(of page: WelcomePage) -> Int {
        (steps.firstIndex(of: page) ?? 0) + 1
    }
}
