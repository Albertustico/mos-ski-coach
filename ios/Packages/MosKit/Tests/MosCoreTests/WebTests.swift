import XCTest
@testable import MosCore

final class FilterListTests: XCTestCase {
    func testReadsAdblockAndHosts() {
        let l = FilterList("""
        [Adblock Plus 2.0]
        ! comment
        ||ads.example.com^
        ||tracker.net^$third-party
        0.0.0.0 bad.example.org
        @@||good.example.com^
        ##.ad-banner
        /banner[0-9]+/
        """)
        XCTAssertTrue(l.blocks(host: "ads.example.com"))
        XCTAssertTrue(l.blocks(host: "x.tracker.net"))
        XCTAssertTrue(l.blocks(host: "bad.example.org"))
        XCTAssertFalse(l.blocks(host: "example.com"))
        XCTAssertFalse(l.blocks(host: "notads.example.com"))
        XCTAssertGreaterThan(l.skipped, 0)
    }
    func testRulesAreValidJSONAndTheExceptionComesLast() throws {
        let j = FilterList("||ads.example.com^").rules(exceptions: ["shop.de", "kein host"], blockCookies: true)
        let a = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(j.utf8)) as? [[String: [String: Any]]])
        XCTAssertEqual(a.last?["action"]?["type"] as? String, "ignore-previous-rules")
        XCTAssertEqual(a.last?["trigger"]?["if-domain"] as? [String], ["*shop.de"])
        XCTAssertTrue(a.contains { $0["action"]?["type"] as? String == "block-cookies" })
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(FilterList("").rules().utf8)))
        XCTAssertFalse(FilterList("").rules() == "[]")
    }
    func testOwnListIsUseful() {
        let l = FilterList(FilterList.builtIn)
        XCTAssertGreaterThan(l.domains.count, 20)
        XCTAssertTrue(l.blocks(host: "www.google-analytics.com"))
        XCTAssertFalse(l.blocks(host: "www.wikipedia.org"))
    }
}

final class HTMLTextTests: XCTestCase {
    func testKeepsTextAndDropsCode() {
        let t = HTMLText.plain("<html><head><title>x</title></head><body><script>var a='geheim'</script><h1>AGB</h1><p>Der Vertrag l&auml;uft 12&nbsp;Monate.<br>Er verl&#228;ngert sich &amp; kostet 5 &euro;.</p><ul><li>Eins</li></ul></body></html>")
        XCTAssertFalse(t.contains("geheim")); XCTAssertFalse(t.contains("<"))
        XCTAssertTrue(t.contains("Der Vertrag läuft 12 Monate."))
        XCTAssertTrue(t.contains("Er verlängert sich & kostet 5 €."))
        XCTAssertTrue(t.contains("• Eins"))
    }
    func testEscapedTagsStayText() { XCTAssertEqual(HTMLText.plain("a &lt;b&gt; &amp;lt; &#x41;"), "a <b> &lt; A") }
}

final class TrackPauseTests: XCTestCase {
    func testPauseIsNotCountedAsDistance() {
        var b = TrackBuilder()
        for p in line(speed: 3, seconds: 20) { b.add(p) }
        let before = b.stats.distance
        b.breakTrack()
        // 2 km further after the pause
        for p in line(speed: 3, seconds: 20, from: 47.02, t0: 5000) { b.add(p) }
        XCTAssertEqual(b.stats.distance, before * 2, accuracy: 3)
    }
}
