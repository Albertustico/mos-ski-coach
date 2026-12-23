import XCTest
@testable import MosCoachCore

final class TeachingCardTests: XCTestCase {
    func testEveryCardHasItsOwnSteps() {
        XCTAssertEqual(TeachingCard.allCases.count, 4)
        XCTAssertEqual(Set(TeachingCard.allCases.map(\.steps)).count, 4)
    }

    func testNoCardSpeaksAboutWhatTheSensorsCannotSee() {
        for card in TeachingCard.allCases {
            let words = (card.steps + [card.rawValue, card.measured]).joined(separator: " ").lowercased()
                .split { !$0.isLetter }.map(String.init)
            for banned in ["knee", "knees", "hip", "hips", "pressure", "pole", "poles"] {
                XCTAssertFalse(words.contains(banned), "\(card): \(banned)")
            }
        }
    }

    func testEverySkillAndStyleLeadsToCardsWithoutRepeats() {
        for discipline in Discipline.allCases {
            for skill in SkiSkill.allCases {
                let cards = TeachingCard.cards(for: skill, in: discipline)
                XCTAssertFalse(cards.isEmpty)
                XCTAssertEqual(Set(cards).count, cards.count)
            }
        }
        XCTAssertEqual(TeachingCard.cards(for: .absorption, in: .moguls).first, .bumps)
        XCTAssertEqual(TeachingCard.cards(for: .grip, in: .carving).first, .progressiveEdging)
    }

    func testEveryCardOfThePathHasTeachingCards() {
        for discipline in Discipline.allCases {
            for card in discipline.path + discipline.extras {
                let cards = TeachingCard.cards(for: card)
                XCTAssertFalse(cards.isEmpty, card.title)
                XCTAssertEqual(Set(cards).count, cards.count)
            }
        }
    }
}
