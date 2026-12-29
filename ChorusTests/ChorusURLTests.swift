import XCTest
@testable import Chorus

/// `chorus://` links: how they read and which service or space they name.
final class ChorusURLTests: XCTestCase {
    private func command(_ string: String) -> ChorusURL.Command? {
        ChorusURL.command(from: URL(string: string)!)
    }

    // MARK: - Reading a link

    func testReadsAServiceLink() {
        XCTAssertEqual(command("chorus://service/teams"), .service("teams", space: nil))
    }

    func testReadsASpaceLink() {
        XCTAssertEqual(command("chorus://space/Work"), .space("Work"))
    }

    func testReadsTheSpaceAServiceIsIn() {
        XCTAssertEqual(command("chorus://service/Slack?space=Work"), .service("Slack", space: "Work"))
    }

    func testDecodesSpacesAndAccentsInNames() {
        XCTAssertEqual(command("chorus://space/Side%20Projects"), .space("Side Projects"))
        XCTAssertEqual(command("chorus://service/Pok%C3%A9mon/"), .service("Pokémon", space: nil))
    }

    func testTheKindAndSchemeIgnoreCase() {
        XCTAssertEqual(command("CHORUS://Service/teams"), .service("teams", space: nil))
    }

    func testAnEmptySpaceFilterCountsAsNone() {
        XCTAssertEqual(command("chorus://service/teams?space="), .service("teams", space: nil))
    }

    func testIgnoresLinksItCannotRead() {
        XCTAssertNil(command("chorus://service/"))
        XCTAssertNil(command("chorus://service"))
        XCTAssertNil(command("chorus://window/main"))
        XCTAssertNil(command("https://service/teams"))
    }

    func testAnyChorusLinkCountsAsOurs() {
        XCTAssertTrue(ChorusURL.isChorusURL(URL(string: "chorus://window/main")!))
        XCTAssertFalse(ChorusURL.isChorusURL(URL(string: "https://example.com")!))
    }

    // MARK: - Matching a name

    private let teams = ChorusURL.Candidate(id: UUID(), name: "Teams")
    private let teamsWork = ChorusURL.Candidate(id: UUID(), name: "Teams Work")
    private let slack = ChorusURL.Candidate(id: UUID(), name: "Slack")

    func testMatchesAWholeNameWhateverTheCase() {
        XCTAssertEqual(ChorusURL.match("TEAMS", in: [teams, slack]), .found(teams.id))
    }

    func testAWholeNameWinsOverAPartOfAnother() {
        XCTAssertEqual(ChorusURL.match("teams", in: [teams, teamsWork]), .found(teams.id))
    }

    func testMatchesAPartOfOneName() {
        XCTAssertEqual(ChorusURL.match("wor", in: [teams, teamsWork, slack]), .found(teamsWork.id))
    }

    func testAPartOfTwoNamesIsAmbiguous() {
        XCTAssertEqual(ChorusURL.match("tea", in: [teams, teamsWork]), .ambiguous)
    }

    func testTwoServicesWithOneNameAreAmbiguous() {
        let otherSlack = ChorusURL.Candidate(id: UUID(), name: "Slack")
        XCTAssertEqual(ChorusURL.match("slack", in: [slack, otherSlack]), .ambiguous)
    }

    /// A service in two spaces is listed twice, and is still one service.
    func testTheSameServiceTwiceIsOneMatch() {
        XCTAssertEqual(ChorusURL.match("slack", in: [slack, slack]), .found(slack.id))
    }

    func testIgnoresAccents() {
        let cafe = ChorusURL.Candidate(id: UUID(), name: "Café")
        XCTAssertEqual(ChorusURL.match("cafe", in: [cafe]), .found(cafe.id))
    }

    func testMatchesAnID() {
        XCTAssertEqual(ChorusURL.match(slack.id.uuidString, in: [teams, slack]), .found(slack.id))
        XCTAssertEqual(ChorusURL.match(slack.id.uuidString.lowercased(), in: [teams, slack]), .found(slack.id))
    }

    func testAnUnknownNameIsNotFound() {
        XCTAssertEqual(ChorusURL.match("whatsapp", in: [teams, slack]), .notFound)
        XCTAssertEqual(ChorusURL.match("teams", in: []), .notFound)
        XCTAssertEqual(ChorusURL.match("  ", in: [teams]), .notFound)
    }
}
