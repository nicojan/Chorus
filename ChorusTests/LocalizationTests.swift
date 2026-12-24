import XCTest
@testable import Chorus
import ChorusEngine

/// The translations ship, and the joins that build sentences out of pieces
/// work in a language with other marks. `scripts/localization.py check`, which
/// CI runs, is what proves every string has a translation.
final class LocalizationTests: XCTestCase {
    private func chinese(in bundle: Bundle) throws -> Bundle {
        let path = try XCTUnwrap(
            bundle.path(forResource: "zh-Hant", ofType: "lproj"),
            "no zh-Hant.lproj in \(bundle.bundlePath)"
        )
        return try XCTUnwrap(Bundle(path: path))
    }

    func testTheAppCarriesTraditionalChinese() throws {
        let table = try chinese(in: .main)
        XCTAssertEqual(table.localizedString(forKey: "Add Service", value: nil, table: nil), "加入服務")
        XCTAssertEqual(table.localizedString(forKey: "Cloud-based messaging", value: nil, table: "ServiceCatalog"), "雲端訊息服務")
        XCTAssertNotNil(table.path(forResource: "InfoPlist", ofType: "strings"))
    }

    func testTaiwanAndHongKongBothGetIt() {
        for language in ["zh-Hant-TW", "zh-HK", "zh-Hant-CA"] {
            XCTAssertEqual(
                Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: [language, "en"]),
                ["zh-Hant"],
                language
            )
        }
        XCTAssertEqual(Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: ["fr"]), ["en"])
    }

    /// Simplified Chinese has no translation, and gets English rather than
    /// Traditional characters.
    func testSimplifiedChineseGetsEnglish() {
        for language in ["zh-Hans", "zh-Hans-CN", "zh-CN", "zh-Hans-SG"] {
            XCTAssertEqual(
                Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: [language]),
                ["en"],
                language
            )
        }
    }

    func testEnglishJoins() {
        XCTAssertEqual(LocalizedText.list([]), "")
        XCTAssertEqual(LocalizedText.list(["A"]), "A")
        XCTAssertEqual(LocalizedText.list(["A", "B"]), "A and B")
        XCTAssertEqual(LocalizedText.list(["A", "B", "C"]), "A, B and C")
        XCTAssertEqual(LocalizedText.details(["A", "B"]), "A, B")
        XCTAssertEqual(LocalizedText.sentences(["A.", "B.", "C."]), "A. B. C.")
    }

    /// Chinese puts no space between sentences and has its own comma.
    func testChineseJoins() throws {
        let table = try chinese(in: .main)
        XCTAssertEqual(table.localizedString(forKey: "list.separator", value: nil, table: nil), "、")
        XCTAssertEqual(table.localizedString(forKey: "details.separator", value: nil, table: nil), "，")
        XCTAssertEqual(String(format: table.localizedString(forKey: "sentence.join", value: nil, table: nil), "甲。", "乙。"), "甲。乙。")
    }

    func testUntranslatedCatalogTextFallsBackToTheEnglish() {
        XCTAssertEqual(ServiceCatalogEntry.localized("A service nobody has translated"), "A service nobody has translated")
    }
}
