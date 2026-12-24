import XCTest
@testable import MosCoachCore

final class TeachingCardTests: XCTestCase {
    func testEveryCardHasItsOwnSteps() {
        XCTAssertEqual(TeachingCard.allCases.count, 9)
        XCTAssertEqual(Set(TeachingCard.allCases.map(\.steps)).count, 9)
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

    /// Cut-up snow is no mogul run and slush is no powder. No card names a number, a jump or terrain away from the runs.
    func testSnowCardsStayWithTheirSnowAndSetNoTarget() {
        XCTAssertTrue(TeachingCard.cards(for: .parallel, in: .parallel).contains(.cutUpSnow))
        XCTAssertTrue(TeachingCard.cards(for: .parallel, in: .parallel).contains(.slush))
        for discipline in [Discipline.moguls, .powder] {
            for card in discipline.path + discipline.extras {
                XCTAssertFalse(TeachingCard.cards(for: card).contains { $0 == .cutUpSnow || $0 == .slush }, card.title)
            }
        }
        for card in TeachingCard.allCases {
            let text = (card.steps + [card.rawValue, card.measured, card.selfCheck ?? ""]).joined(separator: " ").lowercased()
            XCTAssertNil(text.rangeOfCharacter(from: .decimalDigits), "\(card)")
            for banned in ["jump", "tree", "off-piste", "speed up"] { XCTAssertFalse(text.contains(banned), "\(card): \(banned)") }
        }
        for card in [TeachingCard.cutUpSnow, .slush] {
            let text = (card.steps + [card.rawValue]).joined(separator: " ").lowercased()
            for other in ["bump", "mogul", "powder", "deep snow"] { XCTAssertFalse(text.contains(other), "\(card): \(other)") }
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

    func testTheSnowplowTurnFinishAndSoftSnowHaveTheirOwnLesson() {
        func first(_ discipline: Discipline, _ title: String) -> TeachingCard? {
            discipline.path.first { $0.title == title }.flatMap { TeachingCard.cards(for: $0).first }
        }
        XCTAssertEqual(first(.parallel, "Making your snowplow smaller"), .smallerWedge)
        XCTAssertEqual(first(.parallel, "Making smoother turns"), .roundFinish)
        XCTAssertEqual(first(.short, "Tightening your turns"), .roundFinish)
        XCTAssertEqual(first(.powder, "Floating in deep snow"), .softSnow)
        XCTAssertTrue(TeachingCard.cards(for: .control, in: .carving).contains(.roundFinish))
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
