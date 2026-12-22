import Testing
import Foundation

/// Credits.txt is what Settings → About → Licenses & Credits opens. `scripts/check-credits.sh`
/// compares it with a built app's packages; this keeps it in step with the files in the repo.
struct CreditsTests {
    private func text(_ path: String) throws -> String {
        try String(contentsOf: MouthVisemesTests.repo.appendingPathComponent(path), encoding: .utf8)
    }

    @Test func yapperAndVendoredLicensesAreInTheCredits() throws {
        let credits = try text("Yapper/Resources/Credits.txt")
        for path in ["LICENSE", "Vendor/MediaRemoteAdapter/LICENSE"] {
            #expect(credits.contains(try text(path).trimmingCharacters(in: .whitespacesAndNewlines)), "\(path)")
        }
    }

    @Test func everythingInTheNoticesTableIsInTheCredits() throws {
        let credits = try text("Yapper/Resources/Credits.txt")
        // The last section lists what the app doesn't ship.
        let shipped = try #require(try text("THIRD_PARTY_NOTICES.md").components(separatedBy: "## In this repository").first)
        let links = shipped.split(separator: "\n").filter { $0.hasPrefix("| ") }
            .flatMap { $0.matches(of: /\]\((https:[^)]+)\)/).map { String($0.output.1) } }
        #expect(links.count > 15)
        for link in links { #expect(credits.contains(link), "\(link)") }
    }
}
