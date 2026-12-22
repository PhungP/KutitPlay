import Foundation
import KutitCore
import Testing

@Test func driveShareLinksBecomeDownloadLinks() throws {
    let expected = "https://drive.usercontent.google.com/download?id=abc_-1&export=download&confirm=t"
    for link in ["https://drive.google.com/file/d/abc_-1/view?usp=sharing",
                 " https://drive.google.com/open?id=abc_-1\n",
                 "https://drive.google.com/uc?export=download&id=abc_-1"] {
        #expect(try RemoteLink.downloadURL(from: link).absoluteString == expected)
    }
    #expect(try RemoteLink.downloadURL(from: "https://drive.google.com/file/d/x/view?resourcekey=k")
        .absoluteString.hasSuffix("&resourcekey=k"))
}

@Test func otherLinksAreUsedAsTheyAre() throws {
    #expect(try RemoteLink.downloadURL(from: "https://example.com/a.flac").absoluteString
        == "https://example.com/a.flac")
}

@Test func foldersAndNonLinksAreRefused() {
    #expect(throws: RemoteLink.Failure.driveFolder) {
        try RemoteLink.downloadURL(from: "https://drive.google.com/drive/folders/abc")
    }
    for text in ["", "abc", "http://example.com/a.flac", "file:///etc/hosts", "https://drive.google.com/"] {
        #expect(throws: RemoteLink.Failure.notALink) { try RemoteLink.downloadURL(from: text) }
    }
}

@Test func driveFolderLinksGiveTheFolderID() {
    #expect(RemoteLink.driveFolder(from: "https://drive.google.com/drive/u/0/folders/F1?usp=sharing")?.id == "F1")
    #expect(RemoteLink.driveFolder(from: "https://example.com/folders/F1") == nil)
}
