import Foundation
import MosFusion
import XCTest
@testable import MosCoachCore

/// Files of made-up friends.
final class CrewImportTests: XCTestCase {
    private let me = UUID(), now = Date(timeIntervalSince1970: 1_800_000_000)
    private let group = AltoScore.currentVersion + "|short"

    private func friend(_ name: String, _ iq: Int = 100, id: UUID = UUID(), age: Double = 3600) -> CrewEntry {
        CrewEntry(id: id, name: name, msi: iq, edge: 40, moguls: 0, updated: now.addingTimeInterval(-age), msiGroup: group)
    }
    private func check(_ rows: [CrewEntry], into crew: [CrewEntry] = []) throws -> CrewImport {
        try CrewImport(CrewEntry.encode(rows), into: crew, me: me, now: now)
    }

    func testNothingChangesBeforeTheRiderConfirms() throws {
        let a = friend("A", 90), newer = friend("A", 110, id: a.id, age: 60), b = friend("B", 120)
        let file = try check([newer, b], into: [a])
        XCTAssertEqual(file.new, [b])
        XCTAssertEqual(file.updated, [newer])
        XCTAssertTrue(file.refused.isEmpty)
        XCTAssertEqual(file.applied(to: [a]), [b, newer])
        XCTAssertEqual(try check([a], into: [a]).known, [a])
        let spaced = friend("Max ")
        XCTAssertEqual(try check([spaced], into: [spaced]).known.map(\.name), ["Max"])
    }

    func testALargeFileIsNotRead() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(count: CrewImport.maxBytes + 1).write(to: url)
        XCTAssertThrowsError(try CrewImport.read(url)) { XCTAssertEqual($0 as? CrewImport.Problem, .tooLarge) }
        try Data(count: CrewImport.maxBytes).write(to: url)
        XCTAssertEqual(try CrewImport.read(url).count, CrewImport.maxBytes)
        XCTAssertThrowsError(try check((0...CrewImport.capacity).map { friend("\($0)") })) { XCTAssertEqual($0 as? CrewImport.Problem, .tooMany) }
        for text in ["", "[]", "{}", #"[{"name":"A"}]"#] {
            XCTAssertThrowsError(try CrewImport(Data(text.utf8), into: [], me: me, now: now)) { XCTAssertEqual($0 as? CrewImport.Problem, .unreadable) }
        }
    }

    func testImpossibleValuesAreRefusedAndNotCut() throws {
        var edge = friend("Edge"), rough = friend("Rough"), long = friend("Group")
        edge.edge = 91; rough.moguls = -1; long.msiGroup = String(repeating: "x", count: 61)
        let file = try check([friend("High", 9999), friend("Low", -1), edge, rough, long, friend("Top", 160)])
        XCTAssertEqual(file.new.map(\.name), ["Top"])
        XCTAssertEqual(file.refused.map(\.name), ["High", "Low", "Edge", "Rough", "Group"])
        XCTAssertTrue(file.refused.allSatisfy { $0.refusal == .implausible })
    }

    func testTheOwnEntryIsNeverReplaced() throws {
        let own = friend("Me", 100, id: me), file = try check([friend("Fake", 160, id: me, age: 0)], into: [own])
        XCTAssertEqual(file.refused.map(\.refusal), [.own])
        XCTAssertEqual(file.applied(to: [own]), [own])
    }

    func testADateInTheFutureNeitherComesInNorBlocksRealValues() throws {
        XCTAssertEqual(try check([friend("A", age: -301)]).refused.map(\.refusal), [.future])
        XCTAssertEqual(try check([friend("A", age: -300)]).new.count, 1)
        let stuck = friend("A", 150, age: -86_400), real = friend("A", 100, id: stuck.id)
        let file = try check([real], into: [stuck])
        XCTAssertEqual(file.updated, [real])
        XCTAssertEqual(file.applied(to: [stuck]), [real])
    }

    func testContradictionsAreReportedWhateverTheOrder() throws {
        let a = friend("A", 90), other = friend("A", 120, id: a.id), older = friend("A", 80, id: a.id, age: 7200)
        XCTAssertEqual(try check([other], into: [a]).refused.map(\.refusal), [.contradiction])
        for rows in [[a, other], [other, a], [older, a, other]] {
            let file = try check(rows)
            XCTAssertTrue(file.changes.isEmpty)
            XCTAssertEqual(file.refused.map(\.refusal), [.contradiction])
        }
        XCTAssertEqual(try check([a, older, a]).new, [a], "the newest one, the same line twice is no contradiction")
        XCTAssertEqual(try check([older], into: [a]).refused.map(\.refusal), [.older])
    }

    func testTheListStaysWithinItsSizeAndSurvivesSaving() throws {
        let own = friend("Me", 0, id: me)
        let crew = [own] + (1..<CrewImport.capacity - 1).map { friend("F\($0)") }
        let file = try check([friend("Last"), friend("Too many"), friend("F1", 130, id: crew[1].id, age: 0)], into: crew)
        XCTAssertEqual(file.new.map(\.name), ["Last"])
        XCTAssertEqual(file.updated.map(\.name), ["F1"])
        XCTAssertEqual(file.refused.map(\.refusal), [.full])
        let list = file.applied(to: crew)
        XCTAssertEqual(list.count, CrewImport.capacity)
        XCTAssertEqual(try CrewEntry.decode(CrewEntry.encode(list)), list)
    }

    func testEqualScoresKeepTheirOrder() {
        let same = (0..<6).map { _ in friend("Same", 100) }, sorted = CrewEntry.merge([], same)
        XCTAssertEqual(CrewEntry.merge(same.reversed(), []), sorted)
        let a = CrewRanking(same, me: me, score: \.msi, group: \.msiGroup), b = CrewRanking(same.reversed(), me: me, score: \.msi, group: \.msiGroup)
        XCTAssertEqual(a.ranked, b.ranked)
        XCTAssertEqual(a.ranked, sorted)
    }

    func testARemovedFriendOnlyComesBackWithANewImport() throws {
        let a = friend("A"), file = try check([a])
        let removed = file.applied(to: []).filter { $0.id != a.id }
        XCTAssertTrue(CrewEntry.merge(removed, [friend("Me", id: me)]).allSatisfy { $0.id == me })
        XCTAssertEqual(try check([a], into: removed).new, [a], "shown as new and only added on request")
    }

    func testFilesOfEarlierVersionsStayReadable() throws {
        let text = #"[{"id":"\#(UUID().uuidString)","name":" Old\nfriend with a very long name ","msi":140,"edge":40,"moguls":0,"updated":"2026-12-01T10:00:00Z"}]"#
        let file = try CrewImport(Data(text.utf8), into: [], me: me, now: now)
        XCTAssertEqual(file.new.first?.name, "Old friend with a very l")
        XCTAssertEqual(file.new.first?.scoreSentence(beside: nil), "Alto:IQ 140 from an older file, without a place.")
        XCTAssertEqual(friend("A", 120).scoreSentence(beside: nil), "Alto:IQ 120 in short turns.")
        var none = friend("", 0); none.msiGroup = nil
        XCTAssertEqual(try check([none]).new.first?.name, "No name")
        // a sender who never typed a name
        XCTAssertEqual(try check([friend("Ich", 90)]).new.first?.name, "No name")
        XCTAssertEqual(none.scoreSentence(beside: nil), "No Alto:IQ yet.")
    }

    /// Right after an update the rider's own last score is of the earlier version. What the preview says must fit the ranking.
    func testThePreviewSaysTheSameAsTheRankingAfterANewScoreVersion() {
        var own = friend("Me", 100, id: me), same = friend("Same", 110), newer = friend("Newer", 120)
        own.msiGroup = "alto-iq.best8.3|short"; same.msiGroup = own.msiGroup
        newer.msiGroup = AltoScore.currentVersion + "|short"
        let ranking = CrewRanking([own, same, newer], me: me, score: \.msi, group: \.msiGroup)
        XCTAssertEqual(ranking.ranked.map(\.name), ["Same", "Me"])
        XCTAssertEqual(same.scoreSentence(beside: own), "Alto:IQ 110 in short turns.")
        XCTAssertTrue(newer.scoreSentence(beside: own).hasSuffix("without a place next to yours."))
        own.msi = 0
        XCTAssertEqual(newer.scoreSentence(beside: own), "Alto:IQ 120 in short turns.")
    }
}
