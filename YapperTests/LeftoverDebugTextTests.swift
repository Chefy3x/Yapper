import Testing
import Foundation

// The cleanup deletes one folder and nothing else. Every test works in its own temporary
// folder, standing in for Application Support.
struct LeftoverDebugTextTests {
    private let fm = FileManager.default

    private func withSupport(_ body: (_ support: URL, _ folder: URL) throws -> Void) throws {
        let support = fm.temporaryDirectory.appendingPathComponent("LeftoverDebugText-\(UUID().uuidString)")
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: support) }
        try body(support, support.appendingPathComponent("Yapper/ax-dumps"))
    }

    private func write(_ url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "text".write(to: url, atomically: true, encoding: .utf8)
    }

    @Test func deletesTheFolderAndNothingBesideIt() throws {
        try withSupport { support, folder in
            try write(folder.appendingPathComponent("dump-2026-10-23T06-26-11Z.txt"))
            let kept = ["Yapper/history.json", "Yapper/Dictations/a.wav", "Yapper/ax-dumps-other/a.txt", "Other/ax-dumps/a.txt"]
                .map { support.appendingPathComponent($0) }
            for url in kept { try write(url) }

            #expect(LeftoverDebugText.delete(inApplicationSupport: support) == .deleted)
            #expect(!fm.fileExists(atPath: folder.path))
            for url in kept { #expect(fm.fileExists(atPath: url.path)) }
            #expect(LeftoverDebugText.delete(inApplicationSupport: support) == .nothingToDelete)
        }
    }

    @Test func aMissingFolderIsFineAndIsNotCreated() throws {
        try withSupport { support, folder in
            #expect(LeftoverDebugText.delete(inApplicationSupport: support) == .nothingToDelete)
            #expect(try fm.contentsOfDirectory(atPath: support.path).isEmpty)

            try write(support.appendingPathComponent("Yapper/history.json"))
            #expect(LeftoverDebugText.delete(inApplicationSupport: support) == .nothingToDelete)
            #expect(!fm.fileExists(atPath: folder.path))
        }
    }

    // Either the folder itself or the Yapper folder around it may point somewhere else.
    @Test(arguments: ["Yapper/ax-dumps", "Yapper"])
    func aSymlinkIsNeverFollowed(link: String) throws {
        try withSupport { support, _ in
            let elsewhere = support.appendingPathComponent("elsewhere")
            let files = [elsewhere.appendingPathComponent("a.txt"), elsewhere.appendingPathComponent("ax-dumps/b.txt")]
            for url in files { try write(url) }
            let linkURL = support.appendingPathComponent(link)
            try fm.createDirectory(at: linkURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: linkURL, withDestinationURL: elsewhere)

            #expect(LeftoverDebugText.delete(inApplicationSupport: support) == .leftAlone)
            for url in files { #expect(fm.fileExists(atPath: url.path)) }
            #expect(try fm.destinationOfSymbolicLink(atPath: linkURL.path) == elsewhere.path)
        }
    }

    @Test func aLinkInsideTheFolderLosesOnlyTheLink() throws {
        try withSupport { support, folder in
            let outside = support.appendingPathComponent("elsewhere/a.txt")
            try write(outside)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: folder.appendingPathComponent("link"),
                                      withDestinationURL: outside.deletingLastPathComponent())

            #expect(LeftoverDebugText.delete(inApplicationSupport: support) == .deleted)
            #expect(!fm.fileExists(atPath: folder.path))
            #expect(fm.fileExists(atPath: outside.path))
        }
    }

    @Test func aFileWithThatNameIsLeftAlone() throws {
        try withSupport { support, folder in
            try write(folder)
            #expect(LeftoverDebugText.delete(inApplicationSupport: support) == .leftAlone)
            #expect(fm.fileExists(atPath: folder.path))
        }
    }

    @Test func aFailedDeleteIsTriedAgainNextTime() throws {
        try withSupport { support, folder in
            try write(folder.appendingPathComponent("dump.txt"))
            try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
            #expect(LeftoverDebugText.delete(inApplicationSupport: support) == .failed)
            #expect(fm.fileExists(atPath: folder.appendingPathComponent("dump.txt").path))

            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            #expect(LeftoverDebugText.delete(inApplicationSupport: support) == .deleted)
            #expect(!fm.fileExists(atPath: folder.path))
        }
    }
}
