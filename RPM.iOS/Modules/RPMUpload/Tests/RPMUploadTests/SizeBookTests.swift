import Foundation
import Testing
@testable import RPMUpload

// The worked-out sizes of the music library's songs, for the setup and the picker.

private func collect(_ stream: AsyncStream<Int64>) async -> [Int64] {
    var all: [Int64] = []
    for await total in stream { all.append(total) }
    return all
}

@Test func fillGivesARunningTotal() async {
    let book = SizeBook { Int64($0.persistentID) * 10 }
    let items = [libraryItem(1), libraryItem(2), libraryItem(3)]

    #expect(await collect(book.fill(items)) == [10, 30, 60])
    // Measured once: a second fill gives the total at once.
    #expect(await collect(book.fill(items)) == [60])
}

@Test func notMeasuredItemsTakeTheMean() async {
    let book = SizeBook { Int64($0.persistentID) * 10 }
    _ = await collect(book.fill([libraryItem(1), libraryItem(2)]))

    let sized = await book.sized([libraryItem(1), libraryItem(2), libraryItem(3), libraryItem(4)])

    #expect(sized.map(\.facts.estimatedBytes) == [10, 20, 15, 15])
}

@Test func withNothingMeasuredTheSizeIsNotKnown() async {
    let book = SizeBook { _ in 10 }
    #expect(await book.sized([libraryItem(1)]).map(\.facts.estimatedBytes) == [0])
}

@Test func unreadableItemsAreNotMeasured() async {
    let asked = Locked<[UInt64]>([])
    let book = SizeBook { item in
        asked.change { $0.append(item.persistentID) }
        return 10
    }

    let totals = await collect(book.fill([libraryItem(1), libraryItem(2, protected: true), libraryItem(3, asset: false, cloud: true)]))

    #expect(asked.value == [1])
    #expect(totals == [10])
}
