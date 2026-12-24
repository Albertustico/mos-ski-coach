import Foundation
@testable import MosCoachCore
import MosFusion
import XCTest

final class StoredTrackTests: XCTestCase {
    /// `kind`: version of the codec.
    private func track(_ n: Int, kind: Int) -> [TrackPoint] {
        (0..<n).map { i in
            var p = TrackPoint(t: Double(i) / 8, lat: 47.5 + Double(i) / 65536, lon: 12.25, speed: 8, alt: 1500, edgeLeft: 30, edgeRight: 25, g: 1.5)
            if kind >= 2 { p.accuracy = i == 3 ? nil : 5 }
            if kind == 3 { p.boots = BootPoses(left: BootPose(roll: 10, pitch: 2, heading: nil, quality: .measured), right: nil, crossSlope: 0) }
            return p
        }
    }

    func testALostOrChangedRowIsSeen() {
        for (kind, row) in [(1, 32), (2, 40), (3, 55)] {
            let points = track(100, kind: kind), data = StoredTrack.data(points)
            XCTAssertEqual(data[13], UInt8(kind))
            guard case .verified(let back) = StoredTrack(data) else { return XCTFail("\(kind)") }
            XCTAssertEqual(back.count, 100)
            // no shorter piece passes, also not one that ends with a row
            for n in 1..<data.count { XCTAssertEqual(StoredTrack(data.prefix(n)).status, .damaged, "\(kind) \(n)") }
            XCTAssertEqual(StoredTrack(data + data.suffix(row)).status, .damaged)
            for at in stride(from: 1, to: data.count, by: 7) {
                var bad = data
                bad[at] ^= 4
                XCTAssertEqual(StoredTrack(bad).status, .damaged, "\(kind) \(at)")
                XCTAssertNil(StoredRun.track(bad))
            }
        }
    }

    func testOldTracksStayReadableButUnproven() {
        for kind in 1...3 {
            let points = track(100, kind: kind), old = TrackCodec.encode(points)
            guard case .unverified(let back) = StoredTrack(old) else { return XCTFail("\(kind)") }
            XCTAssertEqual(back.count, 100)
            XCTAssertEqual(StoredRun.track(old)?.count, 100)
            XCTAssertEqual(StoredTrack(old.prefix(25)).status, .damaged)        // start values without a point were never written
        }
        // here nobody can know
        XCTAssertEqual(StoredTrack(TrackCodec.encode(track(100, kind: 2)).dropLast(40)).status, .unverified)
    }

    func testNoTrackIsNotADamagedTrack() {
        XCTAssertEqual(StoredTrack(StoredTrack.data([])), .empty)
        XCTAssertEqual(StoredTrack(TrackCodec.encode([])), .empty)
        XCTAssertEqual(StoredTrack(Data()), .missing)
        XCTAssertEqual(StoredTrack(Data([200, 1, 2])), .damaged)
        XCTAssertEqual(StoredTrack(Data([4]) + TrackCodec.encode(track(3, kind: 1)).dropFirst()), .unsupported)
        XCTAssertEqual(StoredTrack(Data("bvx2 is not compressed data".utf8)), .damaged)
        let notes = [StoredTrack.Status.empty, .missing, .damaged, .unsupported].map(\.note)
        XCTAssertEqual(Set(notes).count, 4)
        XCTAssertFalse(notes.contains(nil))
        XCTAssertNil(StoredTrack.Status.unverified.note)
    }

    func testALengthThatCannotBeIsRefused() {
        var data = StoredTrack.data(track(3, kind: 1))
        for i in 5..<9 { data[i] = 0xFF }
        XCTAssertEqual(StoredTrack(data), .damaged)
    }

    func testChecksum() {
        XCTAssertEqual(CRC32.of(Data("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(CRC32.of(Data()), 0)
    }

    func testTheExportSaysWhyThereIsNoTrack() throws {
        var e = RunExport(start: Date(timeIntervalSince1970: 0), summary: RunSummary(), track: [], turns: [])
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        XCTAssertNil(try d.decode(RunExport.self, from: e.data("json")).trackStatus)
        e.trackStatus = .damaged
        XCTAssertEqual(try d.decode(RunExport.self, from: e.data("json")).trackStatus, .damaged)
        var whole = e
        whole.trackStatus = .verified
        XCTAssertEqual(whole.merged(with: e).trackStatus, .damaged)
        XCTAssertEqual(e.merged(with: whole).trackStatus, .damaged)
    }
}
