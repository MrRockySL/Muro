import XCTest
@testable import MuroKit

final class SearchWordsTests: XCTestCase {
    private func finds(_ typed: String, _ fields: String?...) -> Bool {
        SearchWords(typed).matches(fields)
    }

    /// The searches that found nothing while the whole phrase had to be in
    /// one place.
    func testEveryWordIsLookedForOnItsOwn() {
        XCTAssertTrue(finds("rain japan", "Rain in Japan", "Nature"))
        XCTAssertTrue(finds("japan rain", "Rain in Japan", "Nature"))
        XCTAssertTrue(finds("blue car", "Blue Porsche", "Cars"))
        XCTAssertTrue(finds("city night", "Night City", "Games"))
        XCTAssertFalse(finds("rain japan", "Rain in Paris", "Nature"))
    }

    func testFindsWhoSharedIt() {
        XCTAssertTrue(finds("giles laurent", "Lion", "Animals", "Giles Laurent"))
        XCTAssertTrue(finds("laurent lion", "Lion", "Animals", "Giles Laurent"))
        XCTAssertFalse(finds("giles laurent", "Lion", "Animals", nil))
    }

    /// The category is looked for in English and as the person reads it.
    func testFindsEitherNameOfTheCategory() {
        XCTAssertTrue(finds("voitures porsche", "Porsche 911", "Cars", "Voitures"))
        XCTAssertTrue(finds("cars porsche", "Porsche 911", "Cars", "Voitures"))
    }

    func testCaseAndAccentsDoNotMatter() {
        XCTAssertTrue(finds("GODA", "Göda"))
        XCTAssertTrue(finds("göda", "Goda"))
        XCTAssertTrue(finds("pokemon", "Pokémon"))
    }

    func testExtraSpacesDoNotMatter() {
        XCTAssertTrue(finds("  rain   japan ", "Rain in Japan"))
        XCTAssertTrue(finds("rain\u{3000}japan", "Rain in Japan"))
    }

    func testNothingTypedShowsEverything() {
        XCTAssertTrue(finds("", "Rain in Japan"))
        XCTAssertTrue(finds("   ", "Rain in Japan"))
        XCTAssertTrue(finds("", nil))
    }

    /// What was found before still is: a phrase, a part of a word, and the
    /// punctuation in a title.
    func testStillFindsPartsAndPhrases() {
        XCTAssertTrue(finds("rain in jap", "Rain in Japan"))
        XCTAssertTrue(finds("orsch", "Porsche 911"))
        XCTAssertTrue(finds("spider-man:", "Spider-Man: Miles Morales"))
    }

    /// Chinese and Japanese are written without spaces, so what is typed stays
    /// in one piece, and a voiced kana is another letter, not an accent.
    func testTextWithoutSpacesStaysInOnePiece() {
        XCTAssertTrue(finds("東京の夜", "東京の夜景"))
        XCTAssertFalse(finds("夜東京", "東京の夜景"))
        XCTAssertTrue(finds("夜 東京", "東京の夜景"))
        XCTAssertFalse(finds("ハリ", "パリ"))
    }
}
