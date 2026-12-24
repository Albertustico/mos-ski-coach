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

    // Contract N20: what another camera filmed shows values only after confirmation and only between two turns.

    func testFaultyAndRepeatedAnchorsDoNotCount() throws {
        let faulty = try VideoSync(anchors: [.init(video: 0, track: 100), .init(video: .nan, track: 120),
                                             .init(video: 5, track: .infinity), .init(video: -1, track: 99)])
        XCTAssertEqual(faulty.basis, .anchors(1))
        XCTAssertNil(faulty.span)
        XCTAssertEqual(try VideoSync(anchors: [.init(video: 2, track: 60), .init(video: 2.2, track: 60)]).basis, .anchors(1))
        XCTAssertNil(try VideoSync(anchors: [.init(video: 2, track: 60), .init(video: 2, track: 60.2)]).span)
        // close together and in the wrong order
        XCTAssertThrowsError(try VideoSync(anchors: [.init(video: 2, track: 60), .init(video: 2.3, track: 59.9)]))
    }

    func testValuesNeedConfirmationAndTwoTurns() throws {
        let two = [VideoSync.Anchor(video: 1, track: 51), .init(video: 3, track: 53)]
        XCTAssertNil(VideoSync.measuring(anchors: two, runConfirmed: false))
        XCTAssertNil(VideoSync.measuring(anchors: [two[0]], runConfirmed: true))
        XCTAssertNil(VideoSync.measuring(anchors: [], runConfirmed: true))
        let s = try XCTUnwrap(VideoSync.measuring(anchors: two, runConfirmed: true))
        XCTAssertEqual(s.span, 1...3)
        XCTAssertEqual(s.trackSpan, 51...53)
        XCTAssertNil(VideoSync(recorded: Date(), start: Date(), t0: 50).span)
        XCTAssertTrue(VideoTelemetry(frames: [0, 1, 2], sync: .init(recorded: Date(), start: Date(), t0: 50),
                                     track: track(5), turnEnds: []).isEmpty)
    }

    func testValuesStayInsideTheConfirmedSpanAndOutOfGaps() throws {
        var rows = track(6)
        rows.removeAll { $0.t > 52.5 && $0.t < 54 }
        let s = try XCTUnwrap(VideoSync.measuring(anchors: [.init(video: 1, track: 51), .init(video: 5, track: 55)], runConfirmed: true))
        let v = VideoTelemetry(frames: [0, 0.9, 1, 2, 3, 5, 5.1], sync: s, track: rows, turnEnds: [50.5, 52, 55.05])
        XCTAssertEqual(v.rows.map { $0.point != nil }, [false, false, true, true, false, true, false])
        XCTAssertEqual(v.rows.map(\.turns), [nil, nil, 0, nil, nil, nil, nil])      // 52 and 55.05 are not sure, 53 is in the gap
        XCTAssertNil(v.rows[6].distance)
    }

    // N51: the match is only good to a fraction of a second, so a picture stands for a stretch of the run.

    /// Turns of one second, matched to 0.2 s.
    private func matched(_ frames: [Double], _ rows: [TrackPoint]? = nil) throws -> VideoTelemetry {
        let s = try XCTUnwrap(VideoSync.measuring(anchors: [.init(video: 0, track: 50), .init(video: 5, track: 55)], runConfirmed: true))
        let turns = (0..<5).map { 50 + Double($0) }
        return VideoTelemetry(frames: frames, sync: s, track: rows ?? track(6), turnStarts: turns, turnEnds: turns.map { $0 + 1 })
    }

    func testAPictureNearATurnChangeBelongsToNoTurn() throws {
        let v = try matched([0.5, 0.85, 1.05, 1.15, 1.3])
        XCTAssertEqual(v.rows.map(\.oneTurn), [true, false, false, false, true])
        XCTAssertEqual(v.rows.map(\.turns), [0, nil, nil, nil, 1])
        XCTAssertEqual(v.rows.map { $0.edges.left != nil }, [true, false, false, false, true])
        XCTAssertFalse(v.rows.contains { $0.point?.knownSpeed == nil })       // the speed belongs to no turn
        let scores: [Int?] = track(6).map { $0.t < 51 ? 100 : 120 }
        XCTAssertEqual(v.rows.map { $0.score(in: scores) }, [100, nil, nil, nil, 120])
        XCTAssertEqual(v.rows.map { $0.score(in: track(6).map { _ in 110 }) }, [110, 110, 110, 110, 110])   // the same either way
        XCTAssertNil(v.rows[0].score(in: []))
        // an exact match keeps every picture
        let exact = VideoTelemetry(frames: [0.85, 1.05], sync: .init(offset: 50, uncertainty: 0), track: track(6), turnEnds: [51])
        XCTAssertEqual(exact.rows.map { $0.score(in: scores) }, [100, 120])
        XCTAssertEqual(exact.rows.map(\.turns), [0, 1])
    }

    func testAPictureThatMayLieInAGapHasNoValue() throws {
        var rows = track(6)
        rows.removeAll { $0.t > 52.05 && $0.t < 53.45 }     // rows until 52.0 and from 53.5
        let v = try matched([2.0, 2.2, 2.7, 3.35, 3.45], rows)
        XCTAssertEqual(v.rows.map { $0.point != nil }, [true, false, false, false, true])
        XCTAssertNil(v.rows[1].distance)
        XCTAssertTrue(try matched([1], []).isEmpty)
    }

    func testAnUnknownUncertaintyIsNotZero() {
        for u in [Double.nan, .infinity, -1] {
            let s = VideoSync(offset: 50, uncertainty: u)
            XCTAssertNil(s.possible(1))
            XCTAssertTrue(VideoTelemetry(frames: [1, 2], sync: s, track: track(5), turnEnds: []).isEmpty)
        }
        XCTAssertEqual(VideoSync(firstPicture: 0.4, byEnd: 0.7).uncertainty, 0.3, accuracy: 1e-9)
        XCTAssertEqual(VideoSync(firstPicture: 0.4, byEnd: 0.4).uncertainty, VideoSync.sharedClockError)
        let unconfirmed = VideoSync(firstPicture: nil, byEnd: 0.4)
        XCTAssertEqual(unconfirmed.offset, 0.4)
        XCTAssertEqual(unconfirmed.uncertainty, VideoSync.recordingError)
    }

    func testARunWithTheIPhoneAloneHasNoGapsBetweenItsRows() throws {
        let rows = track(6).enumerated().filter { $0.offset % 10 == 0 }.map(\.element)      // one per second
        let v = try matched((0...49).map { Double($0) / 10 }, rows)
        XCTAssertFalse(v.rows.contains { $0.point == nil })
        XCTAssertEqual(try XCTUnwrap(v.rows.last?.distance), 50, accuracy: 1e-6)
        var gap = rows
        gap.removeAll { $0.t == 53 }
        XCTAssertNil(try matched([3], gap).rows[0].point)
    }

    func testTheAppsOwnRecordingNeedsNoAnchors() {
        let s = VideoSync(offset: 50, uncertainty: 0.1)
        XCTAssertEqual(s.basis, .sharedClock)
        XCTAssertTrue(s.covers(0) && s.covers(3600))
    }

    func testAnEvenGridIsMarkedAsEstimated() throws {
        XCTAssertTrue(try XCTUnwrap(FrameClock(gridFor: 1)).estimated)
        XCTAssertFalse(try XCTUnwrap(FrameClock(times: variable, duration: 1.6)).estimated)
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
