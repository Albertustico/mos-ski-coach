import MosCore
import Observation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Text of terms and privacy pages with the last version for comparison. Lies in the app folder, not in the database.
struct TermsRecord: Codable, Identifiable {
    var id: String { url }
    var url: String
    var title: String
    var text: String
    var fetched: Date
    var old: String?
    var oldDate: Date?
    /// "Stand: Mai 2026" from the page itself
    var version: String? {
        text.range(of: #"(Stand|Fassung vom|Last updated|Effective)[:\s]+[^\n]{4,30}"#, options: [.regularExpression, .caseInsensitive]).map { String(text[$0]).trimmingCharacters(in: .whitespaces) }
    }

    private static let folder: URL = {
        let u = Files.folder.deletingLastPathComponent().appendingPathComponent("Terms", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    private static func file(_ url: String) -> URL { folder.appendingPathComponent(String(url.utf8.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1) }, radix: 36) + ".json") }
    static var all: [TermsRecord] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).compactMap { try? JSONDecoder().decode(TermsRecord.self, from: Data(contentsOf: $0)) }.sorted { $0.fetched > $1.fetched }
    }
    static func load(_ url: String) -> TermsRecord? { (try? Data(contentsOf: file(url))).flatMap { try? JSONDecoder().decode(TermsRecord.self, from: $0) } }
    /// Keeps the version before, when the text has changed.
    static func merged(url: String, title: String, text: String) -> TermsRecord {
        var r = TermsRecord(url: url, title: title, text: text, fetched: Date())
        if let o = load(url) { if o.text == text { r.old = o.old; r.oldDate = o.oldDate } else { r.old = o.text; r.oldDate = o.fetched } }
        return r
    }
    func save() { try? JSONEncoder().encode(self).write(to: Self.file(url), options: .atomic) }
    static func clear() { for u in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: u) } }
}

@MainActor
@Observable
final class BrowserTab: NSObject, Identifiable {
    let id = UUID()
    let web: WKWebView
    let secret: Bool
    private(set) var title = ""
    private(set) var url: URL?
    private(set) var loading = false
    private(set) var back = false
    private(set) var forward = false
    private(set) var problem: String?
    private(set) var links: [(text: String, url: URL)] = []
    private(set) var consent = false
    private(set) var trackers: [String] = []
    private(set) var terms: [TermsRecord] = []
    private(set) var reading = false
    @ObservationIgnored private weak var owner: BrowserModel?
    @ObservationIgnored private var watch: [NSKeyValueObservation] = []
    @ObservationIgnored private var job: Task<Void, Never>?

    /// Finds terms links, consent dialogs and the servers a page wants to load. Reads only, clicks nothing.
    private static let script = """
    (function(){var last='';function scan(){try{
      var l=[],seen={};document.querySelectorAll('a[href]').forEach(function(a){var t=(a.innerText||a.getAttribute('aria-label')||'').trim().slice(0,120);if(/agb|nutzungsbed|gesch(ä|ae)ftsbed|datenschutz|terms|conditions|privacy|\\btos\\b|widerruf/i.test(t+' '+a.getAttribute('href'))&&/^https?:/.test(a.href)&&!seen[a.href]&&l.length<12){seen[a.href]=1;l.push([t,a.href]);}});
      var c=false;document.querySelectorAll('[role=dialog],dialog,[id*=consent i],[class*=consent i],[id*=cookie i],[class*=cookie i],form').forEach(function(e){if(c||!e.offsetParent&&getComputedStyle(e).position!=='fixed')return;var t=(e.innerText||'').slice(0,3000);if(/zustimm|akzeptier|einverstanden|i agree|accept|registrieren|sign up|konto erstellen/i.test(t)&&/cookie|agb|nutzungsbed|datenschutz|terms|privacy/i.test(t))c=true;});
      var h={};document.querySelectorAll('script[src],iframe[src],img[src]').forEach(function(e){try{var u=new URL(e.src);if(u.host&&u.host!==location.host)h[u.host]=1;}catch(x){}});
      var m={links:l,consent:c,hosts:Object.keys(h).slice(0,300)};var s=JSON.stringify(m);if(s!==last){last=s;webkit.messageHandlers.mos.postMessage(m);}
    }catch(x){}}scan();setTimeout(scan,1500);setTimeout(scan,4000);document.addEventListener('click',function(){setTimeout(scan,800);},true);})();
    """

    init(owner: BrowserModel, secret: Bool, configuration: WKWebViewConfiguration? = nil) {
        self.owner = owner; self.secret = secret
        let c = configuration ?? WKWebViewConfiguration()
        if configuration == nil {
            c.websiteDataStore = secret ? .nonPersistent() : .default()
            c.allowsInlineMediaPlayback = true
            c.mediaTypesRequiringUserActionForPlayback = .all
            c.defaultWebpagePreferences.allowsContentJavaScript = owner.settings.javascript
            c.preferences.javaScriptCanOpenWindowsAutomatically = false
        }
        // a popup inherits the controller of its opener, it needs its own
        let u = WKUserContentController()
        u.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        c.userContentController = u
        web = WKWebView(frame: .zero, configuration: c)
        super.init()
        u.add(WeakHandler(self), contentWorld: .defaultClient, name: "mos")
        if let r = owner.rules { u.add(r) }
        web.navigationDelegate = self; web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        let sync: @Sendable (WKWebView, Any) -> Void = { [weak self] _, _ in DispatchQueue.main.async { self?.read() } }
        watch = [web.observe(\.title) { sync($0, $1) }, web.observe(\.url) { sync($0, $1) }, web.observe(\.isLoading) { sync($0, $1) }, web.observe(\.canGoBack) { sync($0, $1) }, web.observe(\.canGoForward) { sync($0, $1) }]
    }
    private func read() { title = web.title ?? ""; url = web.url; loading = web.isLoading; back = web.canGoBack; forward = web.canGoForward }
    func load(_ u: URL) { problem = nil; web.load(URLRequest(url: u)) }
    func apply(_ r: WKContentRuleList?) { web.configuration.userContentController.removeAllContentRuleLists(); if let r { web.configuration.userContentController.add(r) } }
    func close() { job?.cancel(); watch = []; web.stopLoading(); web.configuration.userContentController.removeAllScriptMessageHandlers() }

    fileprivate func got(_ m: [String: Any]) {
        links = (m["links"] as? [[String]] ?? []).compactMap { l in l.count == 2 && TermsGuard.isTermsLink(text: l[0], href: l[1]) ? URL(string: l[1]).map { (l[0], $0) } : nil }
        consent = m["consent"] as? Bool ?? false
        let found = (m["hosts"] as? [String] ?? []).filter { owner?.list.blocks(host: $0) ?? false }
        let new = found.filter { !trackers.contains($0) }
        if !new.isEmpty, owner?.blocks(url) ?? false { trackers += new; owner?.count(new.count) }
        if consent || owner?.settings.readTerms == .always { analyse() }
    }
    /// Reads up to three terms pages of this site.
    func analyse() {
        guard owner?.settings.readTerms != .never, !reading, terms.isEmpty, !links.isEmpty else { return }
        reading = true
        let l = Array(links.prefix(3))
        job = Task {
            for x in l {
                guard let d = try? await Net.shared.fetch(x.url, limit: 5_000_000), !Task.isCancelled else { continue }
                let pdf = d.starts(with: Data("%PDF".utf8))
                let t = pdf ? PDFText.read(d) : HTMLText.plain(String(decoding: d, as: UTF8.self))
                guard t.count > 400 else { continue }
                let r = TermsRecord.merged(url: x.url.absoluteString, title: x.text.isEmpty ? x.url.host ?? "Bedingungen" : x.text, text: t)
                if !secret { r.save() }
                terms.append(r)
            }
            reading = false
        }
    }
    /// The page that is open right now, with the text as it is shown.
    func readOpenPage() async -> TermsRecord? {
        guard let u = web.url, let t = try? await web.evaluateJavaScript("document.body.innerText") as? String, !t.isEmpty else { return nil }
        let r = TermsRecord.merged(url: u.absoluteString, title: web.title ?? u.host ?? "", text: t)
        if !secret { r.save() }
        return r
    }
}

private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var tab: BrowserTab?
    init(_ t: BrowserTab) { tab = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { if let d = m.body as? [String: Any] { tab?.got(d) } }
}

extension BrowserTab: WKNavigationDelegate, WKUIDelegate {
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let u = a.request.url, let s = u.scheme?.lowercased() else { return .cancel }
        if ["http", "https", "about", "blob", "data"].contains(s) { return .allow }
        // other apps open only after a tap
        if ["tel", "mailto", "sms", "maps"].contains(s), a.navigationType == .linkActivated { await UIApplication.shared.open(u) }
        return .cancel
    }
    func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) { problem = nil; links = []; consent = false; trackers = []; terms = []; reading = false; job?.cancel() }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { if !secret, let u = w.url { owner?.visited(u, w.title ?? "") } }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { fail(e) }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { fail(e) }
    private func fail(_ e: Error) { let c = (e as NSError).code; if c != NSURLErrorCancelled && c != 102 { problem = e.localizedDescription } }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { problem = "Die Seite wurde von iOS beendet. Lade sie neu." }

    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        guard a.navigationType == .linkActivated else { return nil }        // popups without a tap stay closed
        return owner?.open(nil, secret: secret, configuration: c)?.web
    }
    func webView(_ w: WKWebView, requestMediaCapturePermissionFor o: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { owner?.settings.media == true ? .prompt : .deny }
    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo) async { _ = await ask(m, f, cancel: false) }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo) async -> Bool { await ask(m, f, cancel: true) }
    private func ask(_ m: String, _ f: WKFrameInfo, cancel: Bool) async -> Bool {
        guard var top = web.window?.rootViewController else { return false }
        while let p = top.presentedViewController { top = p }
        return await withCheckedContinuation { c in
            let a = UIAlertController(title: f.securityOrigin.host, message: String(m.prefix(1000)), preferredStyle: .alert)
            if cancel { a.addAction(UIAlertAction(title: "Abbrechen", style: .cancel) { _ in c.resume(returning: false) }) }
            a.addAction(UIAlertAction(title: "OK", style: .default) { _ in c.resume(returning: true) })
            top.present(a, animated: true)
        }
    }
}

@MainActor
@Observable
final class BrowserModel {
    enum Reading: String, Codable, CaseIterable { case always = "Immer", consent = "Vor Zustimmungen", never = "Nie" }
    struct Page: Codable, Identifiable, Equatable { var id = UUID(); var title: String; var url: String; var date = Date() }
    struct Settings: Codable {
        var blocking = true, cookies = true, javascript = true, media = false
        var readTerms = Reading.consent
        var exceptions: [String] = []
        var bookmarks: [Page] = []
        var history: [Page] = []
        var lists: [String: Date] = [:]         // name: last update
        var blocked = 0, since = Date()
    }
    static let sources: [(name: String, url: String, licence: String)] = [
        ("EasyList", "https://easylist.to/easylist/easylist.txt", "GPLv3 oder CC BY-SA 3.0, easylist.to"),
        ("EasyPrivacy", "https://easylist.to/easylist/easyprivacy.txt", "GPLv3 oder CC BY-SA 3.0, easylist.to"),
        ("EasyList Germany", "https://easylist.to/easylistgermany/easylistgermany.txt", "GPLv3 oder CC BY-SA 3.0, easylist.to"),
    ]
    var settings: Settings { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: "browser") } }
    private(set) var tabs: [BrowserTab] = []
    var current: UUID?
    private(set) var rules: WKContentRuleList?
    private(set) var list = FilterList(FilterList.builtIn)
    private(set) var busy = false
    var problem: String?
    var tab: BrowserTab? { tabs.first { $0.id == current } }

    static let shared = BrowserModel()
    private static let folder: URL = {
        let u = Files.folder.deletingLastPathComponent().appendingPathComponent("Filters", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    init() { settings = UserDefaults.standard.data(forKey: "browser").flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings() }

    /// The rules must be ready before the first page loads.
    func prepare() async { if rules == nil { await compile() }; if tabs.isEmpty { open(nil) } }

    @discardableResult func open(_ u: URL?, secret: Bool = false, configuration: WKWebViewConfiguration? = nil) -> BrowserTab? {
        guard tabs.count < 12 else { problem = "Mehr als 12 Tabs brauchen zu viel Speicher. Schließe zuerst einen."; return nil }
        let t = BrowserTab(owner: self, secret: secret, configuration: configuration)
        tabs.append(t); current = t.id
        if let u { t.load(u) }
        return t
    }
    func close(_ t: BrowserTab) { t.close(); tabs.removeAll { $0.id == t.id }; if current == t.id { current = tabs.last?.id }; if tabs.isEmpty { open(nil) } }

    static func address(_ s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if let u = URL(string: t), ["http", "https"].contains(u.scheme ?? ""), u.host != nil { return u }
        if !t.contains(" "), FilterList.domain(String(t.split(separator: "/").first ?? "")) != nil, let u = URL(string: "https://" + t) { return u }
        var c = URLComponents(string: "https://duckduckgo.com/")
        c?.queryItems = [URLQueryItem(name: "q", value: t)]
        return c?.url
    }
    func blocks(_ u: URL?) -> Bool { settings.blocking && !excepted(u) }
    func excepted(_ u: URL?) -> Bool { u?.host.map { h in settings.exceptions.contains { h == $0 || h.hasSuffix("." + $0) } } ?? false }
    func toggleException(_ u: URL?) {
        guard let h = u?.host?.replacingOccurrences(of: "www.", with: "") else { return }
        if excepted(u) { settings.exceptions.removeAll { h == $0 || h.hasSuffix("." + $0) } } else { settings.exceptions.append(h) }
        Task { await compile(); tab?.web.reload() }
    }
    func count(_ n: Int) { settings.blocked += n }
    func visited(_ u: URL, _ title: String) {
        guard settings.history.first?.url != u.absoluteString else { return }
        settings.history.insert(Page(title: title.isEmpty ? u.host ?? "" : title, url: u.absoluteString), at: 0)
        if settings.history.count > 500 { settings.history.removeLast() }
    }

    func compile() async {
        busy = true; defer { busy = false }
        let files = settings.lists.keys.sorted().map { Self.folder.appendingPathComponent($0 + ".txt") }, s = settings
        let r = await Task.detached { () -> (FilterList, String) in
            let l = FilterList(([FilterList.builtIn] + files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }).joined(separator: "\n"))
            return (l, l.rules(exceptions: s.exceptions, blockCookies: s.cookies))
        }.value
        list = r.0
        guard s.blocking else { rules = nil; tabs.forEach { $0.apply(nil) }; return }
        do {
            rules = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "mos", encodedContentRuleList: r.1)
            tabs.forEach { $0.apply(rules) }
        } catch { problem = "Die Filter konnten nicht geladen werden: \(error.localizedDescription)" }
    }
    func update(_ name: String, from url: String) async {
        guard let u = URL(string: url) else { return }
        do { try await add(name, text: String(decoding: Net.shared.fetch(u, limit: 15_000_000), as: UTF8.self)) } catch { problem = "\(name): \(error.localizedDescription)" }
    }
    func add(_ name: String, text: String) async throws {
        guard !FilterList(text).domains.isEmpty else { problem = "In dieser Datei stehen keine nutzbaren Regeln."; return }
        let n = String(name.map { $0.isLetter || $0.isNumber || $0 == " " ? $0 : "_" })
        try Data(text.utf8).write(to: Self.folder.appendingPathComponent(n + ".txt"), options: .atomic)
        settings.lists[n] = Date()
        await compile()
    }
    func remove(_ name: String) async { settings.lists[name] = nil; try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(name + ".txt")); await compile() }
    func clearData() async {
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        settings.history = []
        TermsRecord.clear()
    }
}

struct WebStage: UIViewRepresentable {
    var web: WKWebView
    func makeUIView(context: Context) -> UIView { let v = UIView(); put(v); return v }
    func updateUIView(_ v: UIView, context: Context) { if web.superview !== v { put(v) } }
    private func put(_ v: UIView) {
        v.subviews.forEach { $0.removeFromSuperview() }
        web.frame = v.bounds; web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.addSubview(web)
    }
}

struct BrowserView: View {
    @State private var b = BrowserModel.shared
    @State private var text = ""
    @State private var sheet: Sheet?
    @FocusState private var typing: Bool
    enum Sheet: String, Identifiable { case tabs, menu, terms; var id: String { rawValue } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if b.tab?.secret == true { Image(systemName: "eyeglasses").accessibilityLabel("Privater Tab") }
                TextField("Adresse oder Suche", text: $text).focused($typing).keyboardType(.webSearch).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go)
                    .onSubmit { if let u = BrowserModel.address(text) { b.tab?.load(u) } }
                    .padding(.horizontal, 12).frame(minHeight: 44).background(MosColor.elevated, in: RoundedRectangle(cornerRadius: 14)).accessibilityIdentifier("address")
                if b.tab?.url?.scheme == "http" { Image(systemName: "lock.slash").foregroundStyle(MosColor.warning).accessibilityLabel("Unverschlüsselte Seite") }
                Button { if b.tab?.loading == true { b.tab?.web.stopLoading() } else { b.tab?.web.reload() } } label: { Image(systemName: b.tab?.loading == true ? "xmark" : "arrow.clockwise").frame(width: 44, height: 44) }.accessibilityLabel(b.tab?.loading == true ? "Stopp" : "Neu laden")
            }.padding(.horizontal, 12).padding(.vertical, 6)
            if let t = b.tab {
                banner(t)
                if let p = t.problem ?? b.problem { ErrorNote(text: p).padding(8).onTapGesture { b.problem = nil } }
                if t.url == nil && !t.loading { start } else { WebStage(web: t.web).id(t.id) }
            } else { ProgressView("Filter werden geladen").frame(maxHeight: .infinity) }
            HStack {
                tool("chevron.left", "Zurück", b.tab?.back != true) { b.tab?.web.goBack() }
                tool("chevron.right", "Vor", b.tab?.forward != true) { b.tab?.web.goForward() }
                tool(b.blocks(b.tab?.url) ? "shield.fill" : "shield.slash", "Werbeblocker für diese Seite", b.tab?.url == nil) { b.toggleException(b.tab?.url) }
                tool("text.magnifyingglass", "Bedingungen prüfen", b.tab?.url == nil) { sheet = .terms }
                tool("square.on.square", "\(b.tabs.count) Tabs", false) { sheet = .tabs }
                tool("ellipsis.circle", "Menü", false) { sheet = .menu }
            }.padding(.trailing, 70).background(MosColor.card)
        }
        .background(MosColor.background)
        .navigationTitle("Browser")
        .task { await b.prepare() }
        .onChange(of: b.tab?.url) { _, u in if !typing { text = u?.absoluteString ?? "" } }
        .onChange(of: b.current) { _, _ in text = b.tab?.url?.absoluteString ?? "" }
        .sheet(item: $sheet) { s in
            switch s {
            case .tabs: BrowserTabs(b: b)
            case .menu: BrowserMenu(b: b)
            case .terms: BrowserTerms(b: b)
            }
        }
    }
    private func tool(_ icon: String, _ name: String, _ off: Bool, _ f: @escaping () -> Void) -> some View { Button(action: f) { Image(systemName: icon).font(.system(size: 19)).frame(maxWidth: .infinity, minHeight: 48) }.disabled(off).accessibilityLabel(name) }

    @ViewBuilder private func banner(_ t: BrowserTab) -> some View {
        let f = t.terms.flatMap { TermsGuard.analyse($0.text) }.filter { $0.kind.weight > 1 }
        if t.reading || (t.consent && !t.links.isEmpty) || !t.terms.isEmpty {
            Button { sheet = .terms } label: {
                HStack {
                    Image(systemName: f.isEmpty ? "doc.text.magnifyingglass" : "exclamationmark.triangle.fill").foregroundStyle(f.isEmpty ? MosColor.mint : MosColor.warning)
                    Text(t.reading ? "Bedingungen werden gelesen" : t.terms.isEmpty ? "Diese Seite bittet um Zustimmung. Bedingungen ansehen" : f.isEmpty ? "Bedingungen gelesen, nichts Auffälliges erkannt" : "\(Set(f.map(\.kind)).count) auffällige Punkte: \(Array(Set(f.map(\.kind.title))).sorted().prefix(3).joined(separator: ", "))").font(MosFont.of(14)).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer()
                }.padding(10).background(MosColor.elevated)
            }.buttonStyle(.plain)
        }
    }
    private var start: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !b.settings.bookmarks.isEmpty { SectionTitle("Lesezeichen"); ForEach(b.settings.bookmarks) { p in row(p) } }
                if !b.settings.history.isEmpty && b.tab?.secret != true { SectionTitle("Zuletzt"); ForEach(b.settings.history.prefix(8)) { p in row(p) } }
                Card { Text("Mindestens \(b.settings.blocked) Werbe- und Trackingserver gesperrt").font(MosFont.of(16)); Text("Seit \(Show.date(b.settings.since)), \(b.list.domains.count) Regeln aktiv").font(MosFont.of(14)).foregroundStyle(MosColor.secondary) }
                Hint("Der Blocker wirkt nur in diesem Browser. Werbung, die von der Seite selbst kommt, zum Beispiel bei YouTube, lässt sich nicht sicher sperren. Suche: DuckDuckGo.")
            }.padding(16)
        }
    }
    private func row(_ p: BrowserModel.Page) -> some View { Button { if let u = URL(string: p.url) { b.tab?.load(u) } } label: { Row(icon: "globe", title: p.title, detail: URL(string: p.url)?.host ?? "", tint: Module.shield.tint) { EmptyView() } }.buttonStyle(.plain) }
}

private struct BrowserTabs: View {
    var b: BrowserModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Screen(title: "Tabs") {
            HStack { Button("Neuer Tab") { b.open(nil); dismiss() }.buttonStyle(SmallButtonStyle(filled: true)); Button("Privater Tab") { b.open(nil, secret: true); dismiss() }.buttonStyle(SmallButtonStyle()) }
            ForEach(b.tabs) { t in
                HStack {
                    Button { b.current = t.id; dismiss() } label: { Row(icon: t.secret ? "eyeglasses" : "globe", title: t.title.isEmpty ? "Neuer Tab" : t.title, detail: t.url?.host ?? "", tint: b.current == t.id ? MosColor.mint : MosColor.secondary) { EmptyView() } }.buttonStyle(.plain)
                    Button { b.close(t) } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }.accessibilityLabel("Tab schließen")
                }
            }
            Hint("Private Tabs speichern keinen Verlauf und keine Cookies auf dem Gerät. Die besuchte Seite und dein Netzanbieter sehen dich trotzdem.")
        }.padding(.top, 16).background(MosColor.background)
    }
}

private struct BrowserMenu: View {
    @Bindable var b: BrowserModel
    @Environment(\.dismiss) private var dismiss
    @State private var pick = false
    @State private var confirm = false
    @State private var search = ""
    var body: some View {
        Screen(title: "Browser") {
            if let u = b.tab?.url {
                HStack {
                    Button("Lesezeichen setzen") { b.settings.bookmarks.insert(.init(title: b.tab?.title ?? "", url: u.absoluteString), at: 0); Haptic.success() }.buttonStyle(SmallButtonStyle(filled: true))
                    ShareLink(item: u) { Image(systemName: "square.and.arrow.up") }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Seite teilen")
                }
                if let t = b.tab, !t.trackers.isEmpty { Card { Text("Auf dieser Seite gesperrt").font(MosFont.of(16, .semibold)); Text(t.trackers.joined(separator: ", ")).font(MosFont.of(14)) } }
            }
            Toggle("Werbung und Tracker sperren", isOn: $b.settings.blocking).onChange(of: b.settings.blocking) { _, _ in Task { await b.compile() } }
            Toggle("Cookies von Drittseiten sperren", isOn: $b.settings.cookies).onChange(of: b.settings.cookies) { _, _ in Task { await b.compile() } }
            Toggle("JavaScript in neuen Tabs", isOn: $b.settings.javascript)
            Toggle("Seiten dürfen nach Kamera und Mikrofon fragen", isOn: $b.settings.media)
            Picker("Bedingungen lesen", selection: $b.settings.readTerms) { ForEach(BrowserModel.Reading.allCases, id: \.self) { Text($0.rawValue) } }
            SectionTitle("Filterlisten")
            if b.busy { ProgressView("Wird geladen") }
            if let p = b.problem { ErrorNote(text: p) }
            Row(icon: "checkmark.shield", title: "MO'S Grundliste", detail: "Eigene Liste, immer dabei") { EmptyView() }
            ForEach(BrowserModel.sources, id: \.name) { s in
                Row(icon: "line.3.horizontal.decrease.circle", title: s.name, detail: (b.settings.lists[s.name].map { "Stand \(Show.date($0)). " } ?? "") + s.licence) {
                    Button(b.settings.lists[s.name] == nil ? "Laden" : "Neu") { Task { await b.update(s.name, from: s.url) } }.buttonStyle(SmallButtonStyle()).disabled(b.busy)
                }
            }
            ForEach(b.settings.lists.keys.sorted(), id: \.self) { n in HStack { Text(n); Spacer(); Button("Entfernen") { Task { await b.remove(n) } }.buttonStyle(SmallButtonStyle()) } }
            Button("Eigene Liste importieren") { pick = true }.buttonStyle(SmallButtonStyle())
            Hint("\(b.list.domains.count) Regeln aktiv, \(b.list.skipped) Zeilen nutzt MO'S nicht, weil sie eine besondere Syntax brauchen.")
            if !b.settings.exceptions.isEmpty { SectionTitle("Ausnahmen"); ForEach(b.settings.exceptions, id: \.self) { e in HStack { Text(e); Spacer(); Button("Entfernen") { b.toggleException(URL(string: "https://" + e)) }.buttonStyle(SmallButtonStyle()) } } }
            SectionTitle("Lesezeichen und Verlauf")
            Field("Suchen", text: $search)
            ForEach(b.settings.bookmarks.filter { Search.matches(search, $0.title, $0.url) }) { p in entry(p, "bookmark") { b.settings.bookmarks.removeAll { $0.id == p.id } } }
            ForEach(b.settings.history.filter { Search.matches(search, $0.title, $0.url) }.prefix(40)) { p in entry(p, "clock") { b.settings.history.removeAll { $0.id == p.id } } }
            Button("Verlauf, Cookies und Seitendaten löschen", role: .destructive) { confirm = true }.buttonStyle(BigButtonStyle())
            Button("Schließen") { dismiss() }.buttonStyle(BigButtonStyle())
        }
        .font(MosFont.of(16)).padding(.top, 16).background(MosColor.background)
        .confirmationDialog("Alle Browserdaten löschen? Du wirst überall abgemeldet.", isPresented: $confirm, titleVisibility: .visible) { Button("Löschen", role: .destructive) { Task { await b.clearData() } } }
        .fileImporter(isPresented: $pick, allowedContentTypes: [.plainText, .data]) { r in Task { do { let u = try r.get(); try await b.add(u.deletingPathExtension().lastPathComponent, text: ImportFile.text(u)) } catch { b.problem = error.localizedDescription } } }
    }
    private func entry(_ p: BrowserModel.Page, _ icon: String, _ remove: @escaping () -> Void) -> some View {
        HStack {
            Button { if let u = URL(string: p.url) { b.tab?.load(u); dismiss() } } label: { Row(icon: icon, title: p.title, detail: p.url) { EmptyView() } }.buttonStyle(.plain)
            Button(action: remove) { Image(systemName: "trash").frame(width: 44, height: 44) }.accessibilityLabel("Löschen")
        }
    }
}

private struct BrowserTerms: View {
    var b: BrowserModel
    @Environment(\.dismiss) private var dismiss
    @State private var open: TermsRecord?
    var body: some View {
        Screen(title: "Bedingungen") {
            if let open { TermsResult(title: open.title, text: open.text, source: open.url, date: open.fetched, version: open.version, old: open.old); Button("Zur Übersicht") { self.open = nil }.buttonStyle(BigButtonStyle()) } else if let t = b.tab {
                Button("Diese Seite analysieren") { Task { open = await t.readOpenPage() } }.buttonStyle(BigButtonStyle(filled: true))
                if t.reading { ProgressView("Bedingungen werden gelesen") }
                ForEach(t.terms) { r in
                    let n = Set(TermsGuard.analyse(r.text).filter { $0.kind.weight > 1 }.map(\.kind)).count
                    Button { open = r } label: { Card { Row(icon: "doc.text", title: r.title, detail: "\(n) auffällige Punkte\(r.old == nil ? "" : ", seit dem letzten Abruf geändert")", tint: n > 0 ? MosColor.warning : MosColor.mint) { EmptyView() } } }.buttonStyle(.plain)
                }
                if !t.links.isEmpty {
                    SectionTitle("Gefundene Links")
                    ForEach(t.links, id: \.url) { l in Button { t.load(l.url); dismiss() } label: { Label(l.text.isEmpty ? l.url.absoluteString : l.text, systemImage: "link") }.frame(minHeight: 44) }
                    if t.terms.isEmpty && !t.reading { Button("Jetzt lesen") { t.analyse() }.buttonStyle(SmallButtonStyle()).disabled(b.settings.readTerms == .never) }
                } else { EmptyNote(icon: "doc.text.magnifyingglass", title: "Keine Links erkannt", text: "Auf dieser Seite ist kein Link zu AGB oder Datenschutz sichtbar. Das heißt nicht, dass es keine gibt.") }
                Hint("MO'S stimmt nie selbst zu. Du entscheidest auf der Seite.")
            }
            Button("Schließen") { dismiss() }.buttonStyle(BigButtonStyle())
        }.padding(.top, 16).background(MosColor.background)
    }
}
