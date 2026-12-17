import XCTest
@testable import ChorusEngine

/// The engine's own strings ship in its resource bundle, in both languages.
final class EngineLocalizationTests: XCTestCase {
    func testBothLanguagesAreInTheBundle() throws {
        for (language, expected) in [("en", "Unable to connect"), ("zh-Hant", "無法連線")] {
            // SwiftPM writes the folder name in lower case.
            let path = try XCTUnwrap(
                Bundle.module.path(forResource: language, ofType: "lproj")
                    ?? Bundle.module.path(forResource: language.lowercased(), ofType: "lproj"),
                language
            )
            let table = try XCTUnwrap(Bundle(path: path))
            XCTAssertEqual(table.localizedString(forKey: "Unable to connect", value: nil, table: nil), expected)
        }
    }
}
