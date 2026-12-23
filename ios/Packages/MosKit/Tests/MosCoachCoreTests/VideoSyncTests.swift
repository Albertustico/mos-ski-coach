import XCTest
import MosFusion
@testable import MosMapCore

final class VideoSyncTests: XCTestCase {
    /// Real presentation times of the variable-rate test video from research round R16 (VIDEO_PTS_FIXTURE.csv):
    /// 10 pictures per second at first, then 5.
    private let variable = [0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.8, 1.0, 1.2, 1.4]

    private func track(_ seconds: Double, from t0: Double = 50) -> [TrackPoint] {
        (0...Int(seconds * 10)).map { i in
            let t = Double(i) / 10
            return TrackPoint(t: t0 + t, lat: 47, lon: 12, speed: 10, alt: 0, edgeLeft: 10 + t * 10, edgeRight: 5, g: 1)
        }
    }

    func testVariableFrameRateGetsTheValuesOfItsRealTimes() throws {
        let clock = try XCTUnwrap(FrameClock(times: variable, duration: 1.6))
        let sync = VideoSync(offset: 50, uncertainty: 0)
        let rows = VideoTelemetry(frames: clock.times, sync: sync, track: track(3), turnEnds: [50.75, 51.3]).rows
        for (t, row) in zip(variable, rows) { XCTAssertEqual(try XCTUnwrap(row.point).edgeLeft, 10 + t * 10, accuracy: 1e-6) }
        // counting pictures at 10 per second would be 0.4 s behind at the end
        XCTAssertEqual(rows[10].point!.edgeLeft - (10 + 10 * 10 / 10), 4, accuracy: 1e-6)
        XCTAssertEqual(rows.map(\.turns), [0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 2])
        XCTAssertEqual(try XCTUnwrap(rows[10].distance), 14, accuracy: 1e-6)
    }

    func testPicturesAreFoundByTime() throws {
        let clock = try XCTUnwrap(FrameClock(times: [0.8, 0, 0.2, 0.1, 0.6, 0.2, .nan, 9], duration: 1.0))     // decoding order
        XCTAssertEqual(clock.times, [0, 0.1, 0.2, 0.6, 0.8])
        XCTAssertEqual(clock.index(at: 0.59), 2)
        XCTAssertEqual(clock.index(at: 0.6), 3)
        XCTAssertEqual(clock.index(at: 5), 4)
        XCTAssertEqual(clock.index(at: -1), 0)
        for i in clock.times.indices { XCTAssertEqual(clock.index(at: clock.middle(of: i)), i) }
        XCTAssertNil(FrameClock(times: [], duration: 1))
        XCTAssertNil(FrameClock(times: [0], duration: .nan))
        XCTAssertEqual(try XCTUnwrap(FrameClock(gridFor: 1)).times.count, 30)
    }

    /// What a discrete Core Animation shows at the time of each picture.
    func testAnimationSwitchesWithThePictures() throws {
        let clock = try XCTUnwrap(FrameClock(times: variable, duration: 1.6))
        let texts = ["1", "1", "2", "3", "3", "3", "4", "5", "5", "6", "–"]
        let r = clock.runs(texts)
        XCTAssertEqual(r.values, ["1", "2", "3", "4", "5", "6", "–"])
        XCTAssertEqual(r.keyTimes.count, r.values.count + 1)
        XCTAssertEqual(r.keyTimes.first, 0)
        XCTAssertEqual(r.keyTimes.last, 1)
        XCTAssertEqual(r.keyTimes, r.keyTimes.sorted())
        for (t, text) in zip(variable, texts) {
            for shift in [-0.01, 0, 0.01] where t + shift >= 0 {      // rounding of the export must not matter
                let i = try XCTUnwrap(r.keyTimes.lastIndex { $0 <= (t + shift) / 1.6 })
                XCTAssertEqual(r.values[i], text, "\(t)")
            }
        }
    }

    func testRecordingTimeIsOnlyASecondExact() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let s = VideoSync(recorded: start.addingTimeInterval(12), start: start, t0: 50, shift: 0.5)
        XCTAssertEqual(s.trackTime(1), 63.5)
        XCTAssertEqual(s.videoTime(63.5), 1)
        XCTAssertEqual(s.uncertainty, 1)
    }

    func testAnchors() throws {
        let one = try VideoSync(anchors: [.init(video: 2, track: 60)])
        XCTAssertEqual(one.trackTime(3), 61)
        XCTAssertEqual(one.uncertainty, 0.2)
        let two = try VideoSync(anchors: [.init(video: 2, track: 60), .init(video: 12, track: 70.2)])
        XCTAssertEqual(two.offset, 58.1, accuracy: 1e-9)
        XCTAssertEqual(two.uncertainty, 0.3, accuracy: 1e-9)
        // slow motion: ten seconds of the run take twenty in the video
        XCTAssertThrowsError(try VideoSync(anchors: [.init(video: 2, track: 60), .init(video: 22, track: 70)])) {
            XCTAssertEqual($0 as? VideoSync.Failure, .contradiction(seconds: 10))
        }
        XCTAssertThrowsError(try VideoSync(anchors: []))
    }

    func testNoValuesOutsideOfTheRunAndInGaps() throws {
        var rows = track(4)
        rows.removeAll { $0.t > 51 && $0.t < 53 }
        let v = VideoTelemetry(frames: [0, 1, 2, 3, 4, 5, 6], sync: .init(offset: 49, uncertainty: 0), track: rows, turnEnds: [])
        XCTAssertEqual(v.rows.map { $0.point != nil }, [false, true, true, false, true, true, false])
        XCTAssertEqual(try XCTUnwrap(v.rows[5].distance), 20, accuracy: 1e-6)       // 1 s before and 1 s after the gap
        XCTAssertNil(v.rows[0].distance)
        XCTAssertEqual(v.rows[1].distance, 0)
        for i in rows.indices { rows[i].speed = -1 }
        let slow = VideoTelemetry(frames: [1, 2], sync: .init(offset: 49, uncertainty: 0), track: rows, turnEnds: [])
        XCTAssertNotNil(slow.rows[1].point)
        XCTAssertNil(slow.rows[1].distance)      // no speed, so no 0 m
        XCTAssertTrue(VideoTelemetry(frames: [0, 1], sync: .init(offset: 900, uncertainty: 0), track: rows, turnEnds: []).isEmpty)
        XCTAssertTrue(VideoTelemetry(frames: [0], sync: .init(offset: 0, uncertainty: 0), track: [], turnEnds: []).isEmpty)
    }
}
