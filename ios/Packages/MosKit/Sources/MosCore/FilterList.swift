import Foundation

/// Reads filter lists (Adblock syntax and hosts files) and writes rules for WKContentRuleListStore.
/// Only the safe part is used: blocking by domain, exceptions and hiding by a simple selector.
public struct FilterList: Equatable, Sendable {
    public private(set) var domains: [String] = []
    public private(set) var allowed: [String] = []
    public private(set) var selectors: [String] = []
    /// Lines that this app cannot use. They are counted, not hidden.
    public private(set) var skipped = 0
    public static let limit = 60_000

    public init(_ text: String) {
        var block = Set<String>(), allow = Set<String>(), hide = Set<String>()
        for raw in text.split(whereSeparator: \.isNewline) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.isEmpty || l.hasPrefix("!") || l.hasPrefix("[") || (l.hasPrefix("#") && !l.hasPrefix("##")) { continue }
            if l.hasPrefix("##") {
                let s = String(l.dropFirst(2))
                if s.range(of: #"^[.#][A-Za-z0-9_-]+$"#, options: .regularExpression) != nil { hide.insert(s) } else { skipped += 1 }
                continue
            }
            if let d = Self.hosts(l) { block.insert(d); continue }
            let exception = l.hasPrefix("@@")
            let body = exception ? String(l.dropFirst(2)) : l
            guard body.hasPrefix("||") else { if let d = Self.domain(body) { block.insert(d) } else { skipped += 1 }; continue }
            let parts = body.dropFirst(2).split(separator: "$", maxSplits: 1).map(String.init)
            // "third-party" is the default of the rules here; every other option would change the meaning
            guard let first = parts.first, first.hasSuffix("^"), let d = Self.domain(String(first.dropLast())), parts.count == 1 || parts[1] == "third-party" else { skipped += 1; continue }
            if exception { allow.insert(d) } else { block.insert(d) }
        }
        domains = Array(block.subtracting(allow).sorted().prefix(Self.limit))
        allowed = allow.sorted()
        selectors = Array(hide.sorted().prefix(5_000))
    }

    private static func hosts(_ l: String) -> String? {
        let w = l.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard w.count >= 2, w[0] == "0.0.0.0" || w[0] == "127.0.0.1" else { return nil }
        return domain(String(w[1]))
    }
    public static func domain(_ s: String) -> String? {
        let d = s.lowercased()
        guard d.count <= 253, d != "localhost", d.range(of: #"^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{1,62}$"#, options: .regularExpression) != nil else { return nil }
        return d
    }

    private struct Rule: Encodable {
        struct Trigger: Encodable {
            var filter: String, load: [String]? = nil, only: [String]? = nil
            enum CodingKeys: String, CodingKey { case filter = "url-filter", load = "load-type", only = "if-domain" }
        }
        struct Action: Encodable { var type: String, selector: String? = nil }
        var trigger: Trigger, action: Action
    }

    /// JSON for WebKit. `exceptions`: pages where nothing is blocked.
    public func rules(exceptions: [String] = [], blockCookies: Bool = false) -> String {
        let pages = exceptions.compactMap(Self.domain).map { "*" + $0 }
        var r = domains.map { d in
            Rule(trigger: .init(filter: "^[^:]+://+([^:/]+\\.)?" + d.replacingOccurrences(of: ".", with: "\\.") + "[:/]", load: ["third-party"]), action: .init(type: "block"))
        }
        if !selectors.isEmpty { r.append(Rule(trigger: .init(filter: ".*"), action: .init(type: "css-display-none", selector: selectors.joined(separator: ", ")))) }
        if blockCookies { r.append(Rule(trigger: .init(filter: ".*", load: ["third-party"]), action: .init(type: "block-cookies"))) }
        if !pages.isEmpty { r.append(Rule(trigger: .init(filter: ".*", only: pages), action: .init(type: "ignore-previous-rules"))) }
        // WebKit refuses an empty list
        if r.isEmpty { r.append(Rule(trigger: .init(filter: "^mos-empty://"), action: .init(type: "block"))) }
        let e = JSONEncoder()
        e.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return (try? e.encode(r)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    public func blocks(host: String) -> Bool {
        var h = Substring(host.lowercased())
        let s = Set(domains)
        while true {
            if s.contains(String(h)) { return true }
            guard let dot = h.firstIndex(of: ".") else { return false }
            h = h[h.index(after: dot)...]
        }
    }

    /// Own short list, written for this app: servers that serve only advertising or tracking.
    public static let builtIn = """
    ! MO'S Grundliste, eigene Zusammenstellung
    ||doubleclick.net^
    ||googlesyndication.com^
    ||googleadservices.com^
    ||google-analytics.com^
    ||googletagmanager.com^
    ||googletagservices.com^
    ||adservice.google.com^
    ||scorecardresearch.com^
    ||criteo.com^
    ||criteo.net^
    ||taboola.com^
    ||outbrain.com^
    ||adnxs.com^
    ||rubiconproject.com^
    ||pubmatic.com^
    ||openx.net^
    ||casalemedia.com^
    ||smartadserver.com^
    ||adform.net^
    ||amazon-adsystem.com^
    ||hotjar.com^
    ||mouseflow.com^
    ||fullstory.com^
    ||clarity.ms^
    ||bat.bing.com^
    ||connect.facebook.net^
    ||analytics.tiktok.com^
    ||ads-twitter.com^
    ||quantserve.com^
    ||quantcount.com^
    ||moatads.com^
    ||adsafeprotected.com^
    ||doubleverify.com^
    ||chartbeat.com^
    ||chartbeat.net^
    ||mixpanel.com^
    ||segment.io^
    ||amplitude.com^
    ||branch.io^
    ||adjust.com^
    ||appsflyer.com^
    ||teads.tv^
    ||yieldlab.net^
    ||ioam.de^
    ||etracker.com^
    ||adition.com^
    ||theadex.com^
    ||id5-sync.com^
    ||3lift.com^
    ||sharethrough.com^
    ||indexww.com^
    ||bidswitch.net^
    ||demdex.net^
    ||omtrdc.net^
    ||everesttech.net^
    ||krxd.net^
    ||bluekai.com^
    ||rlcdn.com^
    ||agkn.com^
    ||adroll.com^
    ||zedo.com^
    ||popads.net^
    ||propellerads.com^
    ||mgid.com^
    ||revcontent.com^
    """
}

/// Readable text of a web page without running it.
public enum HTMLText {
    public static func plain(_ html: String) -> String {
        var s = html
        func cut(_ p: String, _ r: String) { s = s.replacingOccurrences(of: p, with: r, options: [.regularExpression, .caseInsensitive]) }
        cut(#"<!--[\s\S]*?-->"#, " ")
        cut(#"<(script|style|noscript|svg|head|nav|template)\b[\s\S]*?</\1\s*>"#, " ")
        cut(#"\s+"#, " ")
        cut(#"<li\b[^>]*>"#, "\n• ")
        cut(#"<br\s*/?>"#, "\n")
        cut(#"</?(p|div|h[1-6]|ul|ol|table|tr|section|article|header|footer|main|blockquote)\b[^>]*>"#, "\n\n")
        cut(#"<[^>]+>"#, "")
        for (a, b) in [("&nbsp;", " "), ("&auml;", "ä"), ("&ouml;", "ö"), ("&uuml;", "ü"), ("&Auml;", "Ä"), ("&Ouml;", "Ö"), ("&Uuml;", "Ü"), ("&szlig;", "ß"), ("&euro;", "€"), ("&sect;", "§"), ("&quot;", "\""), ("&apos;", "'"), ("&ndash;", "–"), ("&mdash;", "—"), ("&bdquo;", "„"), ("&ldquo;", "“"), ("&rdquo;", "”"), ("&lt;", "<"), ("&gt;", ">")] { s = s.replacingOccurrences(of: a, with: b) }
        s = numeric(s).replacingOccurrences(of: "&amp;", with: "&")
        cut(#"[ \t\u00A0]+"#, " ")
        cut(#" ?\n ?"#, "\n")
        cut(#"\n{3,}"#, "\n\n")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func numeric(_ s: String) -> String {
        guard let r = try? NSRegularExpression(pattern: #"&#(x?)([0-9a-fA-F]{1,6});"#) else { return s }
        let ns = s as NSString
        var out = "", at = 0
        for m in r.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: at, length: m.range.location - at))
            let v = UInt32(ns.substring(with: m.range(at: 2)), radix: m.range(at: 1).length > 0 ? 16 : 10)
            out += v.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? " "
            at = m.range.location + m.range.length
        }
        return out + ns.substring(from: at)
    }
}
