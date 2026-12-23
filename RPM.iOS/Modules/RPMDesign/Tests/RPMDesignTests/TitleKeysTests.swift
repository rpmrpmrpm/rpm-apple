import Testing
@testable import RPMDesign

/// Where the keys on a library view's title line go, and the room left for the line under it.
/// The figures are the Collection heading's: 40-point keys on a title line about 28.7 points high,
/// a back row of 44 with a 40-point back key, and the line 6 points under the title.
struct TitleKeysTests {
    private let keys = 40.0
    private let line = 28.7
    private let backInset = 2.0

    /// Upright, the keys are centred on the title's line, and reach above its top.
    @Test func uprightTheKeysAreCentredOnTheLine() {
        let top = TitleKeys.top(keys: keys, line: line, sideways: false, backInset: backInset)
        #expect(abs(top - (line - keys) / 2) < 0.001)
        #expect(top < 0)
    }

    /// On its side, keys taller than the line start where the back key starts in its row.
    @Test func onItsSideTallKeysStartWithTheBackKey() {
        #expect(TitleKeys.top(keys: keys, line: line, sideways: true, backInset: backInset) == backInset)
    }

    /// On its side, keys that are centred lower than the back key stay centred.
    @Test func onItsSideShortKeysStayCentred() {
        let top = TitleKeys.top(keys: 20, line: line, sideways: true, backInset: backInset)
        #expect(abs(top - (line - 20) / 2) < 0.001)
    }

    /// Keys that end above the line under the title leave it the whole width.
    @Test func keysAboveTheLineLeaveItTheWholeWidth() {
        #expect(TitleKeys.lineRoom(width: 600, keysWidth: 164, keysBottom: 34.3, lineTop: 34.7,
                                   gap: 6) == 600)
    }

    /// Keys that reach down to the line under the title make it end before them.
    @Test func keysThatReachTheLineMakeItEndBeforeThem() {
        #expect(TitleKeys.lineRoom(width: 600, keysWidth: 164, keysBottom: 42, lineTop: 34.7,
                                   gap: 6) == 430)
    }

    /// Keys wider than the heading leave no room, and never a negative one.
    @Test func noRoomIsNeverNegative() {
        #expect(TitleKeys.lineRoom(width: 100, keysWidth: 164, keysBottom: 42, lineTop: 34.7,
                                   gap: 6) == 0)
    }
}
