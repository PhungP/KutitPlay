import Testing
@testable import KutitCore

@Test func hidesAFolderAndWhatIsInsideIt() {
    let hidden = HiddenPaths([HiddenPaths.key(source: "s", path: "A/B")])
    #expect(hidden.hides(source: "s", path: "A/B"))
    #expect(hidden.hides(source: "s", path: "A/B/c.flac"))
    #expect(!hidden.hides(source: "s", path: "A/Bx/c.flac"))
    #expect(!hidden.hides(source: "s", path: "A/c.flac"))
    #expect(!hidden.hides(source: "t", path: "A/B/c.flac"))
}
