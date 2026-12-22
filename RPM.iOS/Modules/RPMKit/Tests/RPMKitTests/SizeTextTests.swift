import Testing
@testable import RPMKit

// A size as every page shows one. The unit depends on the size; the digits on the phone's locale.

@Test func belowAMillionBytesIsInKilobytes() {
    #expect(SizeText.of(512_000).hasSuffix("KB"))
    #expect(SizeText.of(0) == "0 KB")
}

@Test func belowAGigabyteIsInMegabytes() {
    #expect(SizeText.of(5_000_000).hasSuffix("MB"))
}

@Test func aLibraryIsInGigabytes() {
    #expect(SizeText.of(6_657_199_308).hasSuffix("GB"))
}
