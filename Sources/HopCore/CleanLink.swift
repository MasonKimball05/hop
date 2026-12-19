import Foundation

/// Takes the parts of a link that only say where you came from out of it.
public enum CleanLink {
    static let names: Set<String> = [
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid", "li_fat_id", "igshid", "igsh",
        "mc_cid", "mc_eid", "mkt_tok", "_hsenc", "_hsmi", "vero_id", "oly_enc_id", "oly_anon_id", "ref_src", "ref_url", "s_cid", "wickedid", "_openstat",
    ]
    static let prefixes = ["utm_", "hsa_", "pk_", "mtm_", "stm_"]
    /// Ones that mean something on other sites, so only here.
    static let bySite: [String: Set<String>] = [
        "youtube.com": ["si", "pp", "feature"], "youtu.be": ["si", "feature"], "spotify.com": ["si"],
        "x.com": ["s", "t"], "twitter.com": ["s", "t"],
        "amazon.com": ["ref_", "pd_rd_i", "pd_rd_r", "pd_rd_w", "pd_rd_wg", "pf_rd_i", "pf_rd_m", "pf_rd_p", "pf_rd_r", "pf_rd_s", "pf_rd_t", "crid", "sprefix", "qid", "dib", "dib_tag"],
    ]

    /// The link and how many parts went, or nil when `text` isn't just a link.
    public static func clean(_ text: String) -> (link: String, removed: Int)? {
        guard let url = VideoDownload.link(text), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        // As written ("%2B" and "+" mean different things), so what stays is untouched.
        guard let items = parts.percentEncodedQueryItems else { return (url.absoluteString, 0) }
        let host = url.host?.lowercased() ?? ""
        let here = bySite.filter { host == $0.key || host.hasSuffix("." + $0.key) }.reduce(into: Set<String>()) { $0.formUnion($1.value) }
        let kept = items.filter { item in
            let name = item.name.lowercased()
            return !names.contains(name) && !here.contains(name) && !prefixes.contains { name.hasPrefix($0) }
        }
        guard kept.count < items.count else { return (url.absoluteString, 0) }
        parts.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return parts.string.map { ($0, items.count - kept.count) }
    }
}
