import XCTest
@testable import Chorus

/// The message for everyone. See `Announcement`.
final class AnnouncementTests: XCTestCase {
    private let full = """
    {
      "id": "plus-preview",
      "title": "Chorus Plus is coming",
      "body": "Some features will cost money soon.",
      "expires": "2027-02-01T00:00:00Z",
      "minVersion": "1.5.40",
      "maxVersion": "1.5.49",
      "link": { "title": "Read More", "url": "https://nicojan.com/chorus/plus" },
      "share": { "title": "Invite a Friend", "text": "Try Chorus.", "url": "https://github.com/nicojan/Chorus" }
    }
    """

    private func message(_ json: String) -> Announcement? {
        Announcements.decode(Data(json.utf8))
    }

    private func base(id: String = "a", expires: Date? = nil, min: String? = nil, max: String? = nil) -> Announcement {
        Announcement(id: id, title: "T", body: "B", expires: expires, minVersion: min, maxVersion: max, link: nil, share: nil)
    }

    func testReadsAFullMessage() throws {
        let m = try XCTUnwrap(message(full))
        XCTAssertEqual(m.id, "plus-preview")
        XCTAssertEqual(m.link?.url.absoluteString, "https://nicojan.com/chorus/plus")
        XCTAssertEqual(m.share?.title, "Invite a Friend")
        XCTAssertEqual(m.expires, ISO8601DateFormatter().date(from: "2027-02-01T00:00:00Z"))
    }

    func testReadsTheSmallestMessage() {
        XCTAssertNotNil(message(#"{"id":"a","title":"Hello","body":"Words."}"#))
    }

    func testDropsMissingOrBlankFields() {
        XCTAssertNil(message(#"{"id":"a","title":"Hello"}"#))
        XCTAssertNil(message(#"{"id":" ","title":"Hello","body":"x"}"#))
        XCTAssertNil(message(#"{"id":"a","title":"","body":"x"}"#))
        XCTAssertNil(message("not json"))
    }

    func testDropsTextThatIsTooLong() {
        let long = String(repeating: "x", count: Announcements.maxBodyLength + 1)
        XCTAssertNil(message(#"{"id":"a","title":"Hello","body":"\#(long)"}"#))
    }

    /// A link anywhere but Nico's own sites drops the whole message, button
    /// and words: someone who could change the file must not be able to send
    /// people elsewhere.
    func testDropsAMessageWithALinkElsewhere() {
        XCTAssertNil(message(#"{"id":"a","title":"T","body":"B","link":{"title":"Go","url":"https://example.com/"}}"#))
        XCTAssertNil(message(#"{"id":"a","title":"T","body":"B","share":{"title":"Go","text":"t","url":"https://github.com/someone/Chorus"}}"#))
    }

    func testAllowedAddresses() {
        let allowed = ["https://nicojan.com/", "https://www.nicojan.com/x", "https://nicojan.com/chorus/plus?ref=app",
                       "https://github.com/nicojan/Chorus", "https://github.com/nicojan/Chorus/releases/latest",
                       "https://GitHub.com/NicoJan/chorus"]
        for address in allowed {
            XCTAssertTrue(Announcements.isAllowed(URL(string: address)!), address)
        }
        let refused = [
            "http://nicojan.com/", "https://nicojan.com.evil.example/", "https://evil.example/nicojan.com",
            "https://user@nicojan.com/", "javascript:alert(1)", "file:///etc/passwd",
            // Pages serves every file in docs/, so a page there could redirect.
            "https://nicojan.github.io/Chorus/",
            // Only the Chorus repository on GitHub.
            "https://github.com/", "https://github.com/nicojan", "https://github.com/nicojan/other",
            "https://github.com/nicojan/Chorusfake", "https://github.com/someone/nicojan",
            "https://gist.github.com/nicojan/Chorus",
            // A browser resolves these steps and lands outside the repository.
            "https://github.com/nicojan/Chorus/../../login/oauth/authorize?client_id=x",
            "https://github.com/nicojan/Chorus/%2e%2e/%2E%2E/attacker",
            "https://github.com/nicojan/Chorus/./x", "https://github.com/nicojan/Chorus%2F..%2F..%2Fattacker",
            "https://nicojan.com/../x",
        ]
        for address in refused {
            guard let url = URL(string: address) else { continue }
            XCTAssertFalse(Announcements.isAllowed(url), address)
        }
    }

    /// JavaScript's toISOString() writes fractional seconds.
    func testReadsAnExpiryWithFractionalSeconds() throws {
        let m = try XCTUnwrap(message(#"{"id":"a","title":"T","body":"B","expires":"2027-02-01T00:00:00.000Z"}"#))
        XCTAssertEqual(m.expires, ISO8601DateFormatter().date(from: "2027-02-01T00:00:00Z"))
        XCTAssertNil(message(#"{"id":"a","title":"T","body":"B","expires":"next week"}"#))
    }

    /// Later puts a message off until a time; it shows again after that.
    func testLaterBringsItBack() {
        let now = Date()
        XCTAssertFalse(Announcements.shouldShow(base(), appVersion: "1.5.40", now: now,
                                                dismissedIDs: [], snoozedUntil: ["a": now.addingTimeInterval(60)]))
        XCTAssertTrue(Announcements.shouldShow(base(), appVersion: "1.5.40", now: now,
                                               dismissedIDs: [], snoozedUntil: ["a": now]))
        XCTAssertTrue(Announcements.shouldShow(base(id: "b"), appVersion: "1.5.40", now: now,
                                               dismissedIDs: [], snoozedUntil: ["a": now.addingTimeInterval(60)]))
    }

    /// Don't Show Again ends one message, not the next.
    func testDontShowAgainEndsOnlyThatMessage() {
        let now = Date()
        XCTAssertTrue(Announcements.shouldShow(base(), appVersion: "1.5.40", now: now, dismissedIDs: [], snoozedUntil: [:]))
        XCTAssertFalse(Announcements.shouldShow(base(), appVersion: "1.5.40", now: now, dismissedIDs: ["a"], snoozedUntil: [:]))
        XCTAssertTrue(Announcements.shouldShow(base(id: "b"), appVersion: "1.5.40", now: now, dismissedIDs: ["a"], snoozedUntil: [:]))
    }

    func testStopsAtItsExpiry() {
        let now = Date()
        XCTAssertTrue(Announcements.shouldShow(base(expires: now.addingTimeInterval(60)), appVersion: "1.5.40", now: now, dismissedIDs: [], snoozedUntil: [:]))
        XCTAssertFalse(Announcements.shouldShow(base(expires: now), appVersion: "1.5.40", now: now, dismissedIDs: [], snoozedUntil: [:]))
    }

    /// Versions compare as numbers, so 1.5.100 is newer than 1.5.99.
    func testKeepsToItsVersions() {
        let now = Date()
        let ranged = base(min: "1.5.40", max: "1.5.99")
        XCTAssertFalse(Announcements.shouldShow(ranged, appVersion: "1.5.39", now: now, dismissedIDs: [], snoozedUntil: [:]))
        XCTAssertTrue(Announcements.shouldShow(ranged, appVersion: "1.5.40", now: now, dismissedIDs: [], snoozedUntil: [:]))
        XCTAssertTrue(Announcements.shouldShow(ranged, appVersion: "1.5.99", now: now, dismissedIDs: [], snoozedUntil: [:]))
        XCTAssertFalse(Announcements.shouldShow(ranged, appVersion: "1.5.100", now: now, dismissedIDs: [], snoozedUntil: [:]))
    }

    /// The example in release/ANNOUNCEMENTS.md's folder stays a valid message,
    /// so whoever copies it to docs/ starts from one Chorus will show.
    func testTheExampleFileIsValid() throws {
        let example = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("release/announcement.example.json")
        let data = try Data(contentsOf: example)
        XCTAssertNotNil(Announcements.decode(data))
    }

    /// The message Pages serves, when there is one, is one Chorus will show:
    /// Chorus drops a message with a bad field without a word.
    func testThePublishedFileIsValid() throws {
        let published = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/announcement.json")
        guard FileManager.default.fileExists(atPath: published.path) else {
            throw XCTSkip("No message is published.")
        }
        let data = try Data(contentsOf: published)
        XCTAssertNotNil(Announcements.decode(data))
    }
}
