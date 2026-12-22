import Testing
@testable import RPMDesign

// Back from a page on a navigation stack. A page stays on the screen and takes taps while it slides
// away, so its back key can be pressed again after the page has left the stack.

@Test func backTakesOffThePageOnTop() {
    var stack = ["artist", "album"]
    stack.back(from: "album")
    #expect(stack == ["artist"])
}

@Test func aSecondBackFromAPageThatLeftChangesNothing() {
    var stack = ["album A", "album B", "album A"]
    stack.back(from: "album A")
    stack.back(from: "album A")
    #expect(stack == ["album A", "album B"])
}

@Test func backOnAnEmptyStackChangesNothing() {
    var stack = ["album"]
    stack.back(from: "album")
    stack.back(from: "album")
    #expect(stack.isEmpty)
}

@Test func backFromAPageOfAStackThatWasReplacedChangesNothing() {
    var stack = ["other album"]
    stack.back(from: "album")
    #expect(stack == ["other album"])
}

private final class Page {}

@Test func backFromAnObjectPageComparesTheObject() {
    let first = Page(), second = Page()
    var stack = [first, second]
    stack.back(from: first)
    #expect(stack.count == 2)
    stack.back(from: second)
    #expect(stack.count == 1 && stack[0] === first)
}
