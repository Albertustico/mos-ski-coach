import CryptoKit
import MosCore
import MosStore
import SwiftData
import SwiftUI
import WebKit
import XCTest
@testable import Mos

@MainActor
final class CatalogueTests: XCTestCase {
    func testEveryFunctionHasAScreen() {
        XCTAssertEqual(Set(Feature.all.map(\.id)), FeatureView.known)
        XCTAssertEqual(Feature.all.count, Set(Feature.all.map(\.id)).count)
    }
    func testEveryModuleHasFunctionsAndAnArea() {
        XCTAssertEqual(Module.allCases.count, 12)
        for m in Module.allCases where m != .home { XCTAssertFalse(Feature.all.filter { $0.module == m }.isEmpty, m.rawValue) }
        XCTAssertEqual(Area.allCases.flatMap(\.modules).count, 12)
    }
    func testEverySymbolExists() {
        for n in Feature.all.map(\.icon) + Module.allCases.map(\.icon) + Area.allCases.map(\.icon) { XCTAssertNotNil(UIImage(systemName: n), n) }
    }
    func testSearchIgnoresCaseAndUmlauts() { XCTAssertTrue(Search.matches("uber", "Über den Berg")); XCTAssertFalse(Search.matches("tal", "Über den Berg")) }
}

final class ThemeTests: XCTestCase {
    private func light(_ c: Color) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        func f(_ v: CGFloat) -> Double { let v = Double(v); return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
    }
    private func contrast(_ a: Color, _ b: Color) -> Double { let x = light(a), y = light(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
    func testTextIsReadableInEveryMode() {
        XCTAssertEqual(ThemeMode.allCases.count, 6)
        for m in ThemeMode.allCases {
            let p = m.palette
            for s in [p.background, p.surface, p.elevated] {
                XCTAssertGreaterThanOrEqual(contrast(p.text, s), 7, "\(m) text")
                XCTAssertGreaterThanOrEqual(contrast(p.secondary, s), 4.5, "\(m) secondary")
            }
            XCTAssertGreaterThanOrEqual(contrast(p.accent, p.background), 4.5, "\(m) accent")
            XCTAssertGreaterThanOrEqual(contrast(p.warning, p.surface), 3, "\(m) warning")
        }
    }
}

@MainActor
final class StorageTests: XCTestCase {
    private func database() throws -> ModelContext {
        ModelContext(try ModelContainer(for: Item.self, Booking.self, Flashcard.self, LessonItem.self, Activity.self, Doc.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }
    func testFieldsOfAnEntry() throws {
        let db = try database(), i = Item(.homework, title: "Mathe S. 42")
        i["subject"] = "Mathe"
        db.add(i)
        XCTAssertEqual(db.items(.homework).first?["subject"], "Mathe")
        XCTAssertEqual(db.items(.homework).first?["unknown"], "")
        XCTAssertTrue(db.items(.task).isEmpty)
    }
    func testBackupComesBackComplete() throws {
        let a = try database(), b = try database()
        let i = Item(.goal, title: "Ski", text: "Für den Winter"); i.amount = 40000; i["saved"] = "100"
        a.add(i); a.add(Booking(date: Date(), cents: -480, category: "Essen", note: "Brezel")); a.add(Flashcard(deck: "Englisch", front: "snow", back: "Schnee"))
        a.add(Activity(kind: "run", title: "Lauf", distance: 5000)); a.add(Doc(title: "Text", type: "text", text: "Hallo"))
        let u = try Backup.seal(Backup.collect(a, media: false, vault: nil), password: "Winter-2026!")
        defer { try? FileManager.default.removeItem(at: u) }
        let d = try Data(contentsOf: u)
        XCTAssertNil(d.range(of: Data("Brezel".utf8)))
        XCTAssertThrowsError(try Backup.open(d, password: "falsch"))
        var broken = d; broken[broken.count - 5] ^= 1
        XCTAssertThrowsError(try Backup.open(broken, password: "Winter-2026!"))
        let c = try Backup.open(d, password: "Winter-2026!")
        XCTAssertEqual(try Backup.restore(c, b), 5)
        XCTAssertEqual(b.items(.goal).first?.amount, 40000); XCTAssertEqual(b.items(.goal).first?["saved"], "100")
        XCTAssertEqual(b.all(Booking.self).first?.cents, -480)
        XCTAssertEqual(try Backup.restore(c, b), 0)         // a second time adds nothing
    }
    func testFileNamesStayInTheFolder() { XCTAssertEqual(Files.url("../../etc/passwd").deletingLastPathComponent().standardizedFileURL, Files.folder.standardizedFileURL) }
}

final class BridgeTests: XCTestCase {
    /// The same value comes out of tools/claude-bridge/bridge.mjs.
    func testKeyIsTheSameAsOnTheComputer() throws {
        let k = try XCTUnwrap(BridgeClient.key(from: "abcd-efgh-jkmn-pqrs-tvwx-yz01-23"))
        XCTAssertEqual(k.withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }, "4c35d5dc706d71365e736dcf58a10cd9da4be1de6efa937dcf2fda589307bddd")
        XCTAssertNil(BridgeClient.key(from: "zu kurz")); XCTAssertNil(BridgeClient.key(from: String(repeating: "I", count: 26)))
        XCTAssertEqual(BridgeClient.tag(k).count, 8)
    }
    func testAnswersAreBoundToTheirRequest() throws {
        let k = SymmetricKey(size: .bits256), s = try VaultCrypto.seal(Data("ok".utf8), key: k, context: "mos-bridge-1 response A")
        XCTAssertThrowsError(try VaultCrypto.open(s, key: k, context: "mos-bridge-1 response B"))
    }
}

@MainActor
final class BrowserTests: XCTestCase {
    func testAddressOrSearch() {
        XCTAssertEqual(BrowserModel.address("example.com/a")?.absoluteString, "https://example.com/a")
        XCTAssertEqual(BrowserModel.address("http://example.com")?.scheme, "http")
        XCTAssertEqual(BrowserModel.address("ski wetter")?.host, "duckduckgo.com")
        XCTAssertEqual(BrowserModel.address("javascript:alert(1)")?.host, "duckduckgo.com")
        XCTAssertNil(BrowserModel.address("  "))
    }
    /// WebKit itself accepts the rules. The blocking on real pages needs a device.
    func testWebKitCompilesTheOwnList() async throws {
        let l = FilterList(FilterList.builtIn)
        let r = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "test", encodedContentRuleList: l.rules(exceptions: ["example.com"], blockCookies: true))
        XCTAssertNotNil(r)
    }
}
