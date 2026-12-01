import Testing
import Foundation
@testable import RPMLibrary
import RPMKit

/// The generated lists as the home screen sees them. Lookups are by name, because a row on that
/// screen carries only a name.
///
/// There is one lookup for every caller. The screen needs the list to draw its picture, and the
/// shell needs it to open the list. Two lookups could disagree, and then a card would open a list
/// other than the one it shows.
struct HomeListsTests {
    private func set(_ name: String, id: String = "", origin: PlaylistOrigin = .generated,
                     shelf: CloudShelf = .own) -> PlaylistSet {
        PlaylistSet(id: id.isEmpty ? "p-" + name : id, name: name, tracks: [], missing: 0,
                    folder: [], stamp: 0, shelf: shelf, origin: origin)
    }

    @Test func aListIsFoundByTheNameTheScreenCarries() {
        let found = HomeLists.set(named: "Chill", in: [set("Adrenaline"), set("Chill")])

        #expect(found?.name == "Chill")
    }

    @Test func aNameNoListHasIsNotFound() {
        #expect(HomeLists.set(named: "Chill", in: [set("Adrenaline")]) == nil)
    }

    /// Two lists can have the same name, because they sit in different folders and the home screen
    /// shows only the name. The first one wins, so the card and the list it opens are the same.
    @Test func theFirstOfTwoListsSharingANameStands() {
        let found = HomeLists.set(named: "Chill",
                                  in: [set("Chill", id: "one"), set("Chill", id: "two")])

        #expect(found?.id == "one")
    }

    /// A generated list's id starts with a `\u{1}mood/` mark, which keeps it apart from a list somebody
    /// made. The picture is stored under the id without that mark.
    @Test func aGeneratedListsPictureIsAskedForUnderTheStoresOwnId() {
        let cut = set("Chill", id: "\u{1}mood/abc")

        #expect(cut.picture.id == "abc")
        #expect(cut.picture.shelf == .own)
    }

    @Test func aListSomebodyMadeKeepsItsOwnId() {
        let made = set("Chill", id: "abc", origin: .stored)

        #expect(made.picture.id == "abc")
    }

    /// The picture records whether the list is generated, because that decides whether it shows a
    /// built-in photo or the store's figure. A list the user made carries no cut.
    @Test func aGeneratedListsPictureCarriesItsCut() {
        let cut = GeneratedCut(kind: "Calm", genre: "Rock", decade: 0)
        let chill = PlaylistSet(id: "\u{1}mood/abc", name: "Slow Burn", tracks: [], missing: 0,
                                folder: [], stamp: 0, shelf: .own, origin: .generated, cut: cut)

        #expect(chill.picture.cut == cut)
        #expect(set("Road trip", origin: .stored).picture.cut == nil)
    }

    // ── what the lists row offers ──

    /// On the user's own shelf the row shows only generated lists. The user's own playlists are on
    /// another tab.
    @Test func theOwnShelfOffersOnlyTheGeneratedLists() {
        let sets = [set("Chill"), set("Road trip", origin: .stored), set("Focus")]

        #expect(HomeLists.offered(sets, on: .own) == ["Chill", "Focus"])
    }

    /// On a borrowed shelf the lender's own playlists come after the generated ones, as on the desktop.
    @Test func aBorrowedShelfOffersTheLendersPlaylistsAfterTheGeneratedOnes() {
        let lender = CloudShelf.of("lender")
        let sets = [set("Road trip", origin: .stored, shelf: lender),
                    set("Chill", shelf: lender),
                    set("Sunday", origin: .stored, shelf: lender)]

        #expect(HomeLists.offered(sets, on: lender) == ["Chill", "Road trip", "Sunday"])
    }

    @Test func noMoreThanEightGeneratedListsAreOffered() {
        let sets = (1...10).map { set("List \($0)") }

        #expect(HomeLists.offered(sets, on: .own).count == HomeLists.generatedCount)
    }

    // ── the lists in the quick selection ──

    /// A generated list with its cut, so it has a key to be counted under.
    private func mood(_ name: String, _ kind: String, genre: String? = nil, decade: Int = 0,
                      shelf: CloudShelf = .own) -> PlaylistSet {
        PlaylistSet(id: "\u{1}mood/" + name, name: name, tracks: [], missing: 0, folder: [], stamp: 0,
                    shelf: shelf, origin: .generated,
                    cut: GeneratedCut(kind: kind, genre: genre, decade: decade))
    }

    private func played(_ at: Int64, plays: Int = 1) -> ListPlays.Played {
        ListPlays.Played(plays: plays, lastPlayedAt: at)
    }

    /// The key is the same on every app: the kind as the desktop spells it, the genre or nothing,
    /// the decade or 0. A playlist somebody made is keyed on its cloud id.
    @Test func everyListIsCountedUnderTheKeyEveryAppUses() {
        #expect(ListPlays.key(of: mood("Calm", "Calm")) == "generated:Calm||0")
        #expect(ListPlays.key(of: mood("Calm Rock", "Calm", genre: "Rock")) == "generated:Calm|Rock|0")
        #expect(ListPlays.key(of: mood("1980s", "Decade", decade: 1980)) == "generated:Decade||1980")
        #expect(ListPlays.key(of: set("Road trip", id: "p1", origin: .stored)) == "playlist:p1")
    }

    /// Only the listener's own lists are counted: a borrowed shelf's plays are not the owner's. A
    /// generated list without a cut, and a key longer than the store takes, are not counted either.
    @Test func aBorrowedListOrAListWithNoCutHasNoKey() {
        #expect(ListPlays.key(of: mood("Calm", "Calm", shelf: .of("lender"))) == nil)
        #expect(ListPlays.key(of: set("Road trip", id: "p1", origin: .stored, shelf: .of("lender"))) == nil)
        #expect(ListPlays.key(of: set("Chill")) == nil)
        #expect(ListPlays.key(of: set("Long", id: String(repeating: "x", count: 300), origin: .stored)) == nil)
    }

    /// The lists last played come first, on any device, the listener's own playlists among them.
    @Test func theQuickSelectionsListsAreTheLastPlayedFirst() {
        let sets = [mood("Calm", "Calm"), mood("Focus", "Focus"), mood("Party", "Party"),
                    set("Road trip", id: "p1", origin: .stored)]
        let plays = ["generated:Focus||0": played(100),
                     "playlist:p1": played(300),
                     "generated:Party||0": played(200)]

        let quick = HomeLists.quick(sets, on: .own, played: plays)

        #expect(Array(quick.prefix(3)) == ["Road trip", "Party", "Focus"])
    }

    /// Fewer lists played than the selection holds: the rest is what the lists row offers, in its
    /// own order, each list once.
    @Test func theRestIsFilledWithTheOfferedListsWithoutRepeats() {
        let sets = [mood("Calm", "Calm"), mood("Focus", "Focus"), mood("Party", "Party")]

        let quick = HomeLists.quick(sets, on: .own, played: ["generated:Party||0": played(200)])

        #expect(quick == ["Party", "Calm", "Focus"])
    }

    /// Nothing played: the selection is exactly what is offered today.
    @Test func nothingPlayedDealsWhatIsOffered() {
        let sets = (1...10).map { mood("List \($0)", "Kind\($0)") }

        #expect(HomeLists.quick(sets, on: .own, played: [:]) == HomeLists.offered(sets, on: .own))
    }

    /// Never more lists than the lists row offers, however many have been played.
    @Test func noMoreListsThanTheRowOffers() {
        let sets = (1...12).map { mood("List \($0)", "Kind\($0)") }
        var plays: [String: ListPlays.Played] = [:]
        for i in 1...12 { plays["generated:Kind\(i)||0"] = played(Int64(i)) }

        let quick = HomeLists.quick(sets, on: .own, played: plays)

        #expect(quick.count == HomeLists.generatedCount)
        #expect(quick.first == "List 12")
    }

    /// On a borrowed shelf the plays are the borrower's, so the lists are offered as they are.
    @Test func aBorrowedShelfIgnoresThePlays() {
        let lender = CloudShelf.of("lender")
        let sets = [mood("Calm", "Calm", shelf: lender), mood("Party", "Party", shelf: lender)]

        let quick = HomeLists.quick(sets, on: lender, played: ["generated:Party||0": played(200)])

        #expect(quick == HomeLists.offered(sets, on: lender))
    }
}
