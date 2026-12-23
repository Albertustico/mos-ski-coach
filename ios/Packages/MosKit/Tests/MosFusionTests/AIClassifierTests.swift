import XCTest
import Foundation
@testable import MosFusion

final class AIClassifierTests: XCTestCase {
    private func signal(_ hz: Double) -> [Double] {
        (0..<208).map { sin(2 * Double.pi * hz * Double($0)/104) }
    }
    func testFrequencySeparation() {
        XCTAssertLessThan(AISwingClassifier.spectrum(signal(5)),0.01)
        XCTAssertGreaterThan(AISwingClassifier.spectrum(signal(31)),0.99)
        XCTAssertEqual(AISwingClassifier.spectrum([]),0)
        XCTAssertEqual(AISwingClassifier.spectrum(Array(repeating: 3,count: 120)),0)
    }
    func testFourTurnsAndSurfaces() throws {
        let classifier = AISwingClassifier()
        let examples: [(Double,Double,Double,Double,Double,Double,SwingKind,Surface)] = [
            (0.8,5,30,2,190,192,.short,.ice),
            (2,10,46,3,128,134,.medium,.hard),
            (3.4,17,48,3,72,86,.gs,.grip),
            (2,8,21,55,30,32,.drift,.soft)]
        for (duration,speed,edge,jerk,rms,zcr,kind,surface) in examples {
            var m = TurnMetrics()
            m.duration = duration; m.speed = speed; m.maxEdge = edge
            m.lateralJerk = jerk; m.parallelism = 98
            let rows = signal(surface == .ice ? 32 : 4).enumerated().map { i,y in
                var foot = BodySample()
                foot.linY = y
                return PairedSample(t: Double(i)/104,left: foot,right: foot,slopePitch: 22)
            }
            let p = classifier.classify(AISwingClassifier.features(m,rows: rows,rms: rms,zcr: zcr))
            XCTAssertEqual(p.kind,kind)
            XCTAssertEqual(p.surface,surface)
            XCTAssertEqual(p.grade,22)
            XCTAssertTrue((0...100).contains(p.confidence))
            XCTAssertTrue((0...100).contains(try XCTUnwrap(p.surfaceConfidence)))
            m.prediction = p
            let data = try JSONEncoder().encode(m)
            XCTAssertEqual(try JSONDecoder().decode(TurnMetrics.self,from: data).prediction,p)
        }
    }
    func testNoFabricatedSurfaceAndBoundedLearning() {
        let p = AISwingClassifier().classify(AISwingClassifier.features(TurnMetrics(),rows: [],rms: nil,zcr: nil))
        XCTAssertNil(p.surface)
        XCTAssertNil(p.surfaceConfidence)
        var bank = PrototypeBank([[1],[5]])
        for _ in 0..<150 { bank.learn([1.7]) }
        XCTAssertGreaterThan(bank.centers[0][0],1)
        XCTAssertLessThanOrEqual(bank.centers[0][0],1.45)
        XCTAssertEqual(bank.centers[1],[5])
    }
    func testThreeTabsAndReplayModel() throws {
        XCTAssertEqual(MainTab.allCases.map { $0.rawValue },["Ski","Analyse","Coach"])
        XCTAssertEqual(SkiMode.primary.count,5)
        XCTAssertEqual(RunGeometry.playbackRates,[0.25,0.5,1])
        XCTAssertNil(RunGeometry.grade(descent: 10,distance: 0))
        XCTAssertEqual(try XCTUnwrap(RunGeometry.grade(descent: 100,distance: 100)),45,accuracy: 0.001)
    }
}
