import Foundation

extension GitHubActivity {
    /// What a row or some news is about, for the two things Hop can change on GitHub, both
    /// only when you pick them: marking its notifications as read, and running what failed again.
    public enum Subject: Hashable, Sendable {
        case pull(repo: String, number: Int)
        /// `failed`: the runs of them that did, by their number on GitHub.
        case workflows(repo: String, names: [String], failed: [Int])
        case release(repo: String, tag: String)

        /// "owner/name", when it's fit to go in an address.
        public var repo: String? {
            let name = switch self { case .pull(let repo, _), .workflows(let repo, _, _), .release(let repo, _): repo }
            let parts = name.split(separator: "/", omittingEmptySubsequences: false)
            return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) } } ? name : nil
        }

        /// The same thing, whichever runs of it these are.
        public func isSame(as other: Subject) -> Bool {
            if case .workflows(let repo, let names, _) = self, case .workflows(repo, let others, _) = other { return !Set(names).isDisjoint(with: others) }
            return self == other
        }

        /// For saying what was done: "app #7", "CI on app", "app 1.5.0"
        public var name: String {
            switch self {
            case .pull(let repo, let number): "\(short(repo)) #\(number)"
            case .workflows(let repo, let names, _): "\(names.count > 2 ? "\(names.count) workflows" : names.joined(separator: " and ")) on \(short(repo))"
            case .release(let repo, let tag): "\(short(repo)) \(tag)"
            }
        }
    }

    /// One of GitHub's own notifications that hasn't been read.
    public struct Unread: Equatable, Sendable {
        public let id: String
        let type: String, title: String
        /// Where GitHub's API has what it's about; workflows have none.
        let about: String?

        /// Nil when it isn't a list of them.
        public static func list(_ json: Data) -> [Unread]? {
            (try? JSONSerialization.jsonObject(with: json) as? [[String: Any]])?.compactMap { item in
                guard let id = item["id"] as? String, !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber }), item["unread"] as? Bool != false,
                      let subject = item["subject"] as? [String: Any], let type = subject["type"] as? String else { return nil }
                return Unread(id: id, type: type, title: subject["title"] as? String ?? "", about: subject["url"] as? String)
            }
        }

        /// Whether it's about this, among the ones from its repo.
        /// - Parameter release: where the API has the release, as its notification says it by number.
        public func isAbout(_ subject: Subject, release: String? = nil) -> Bool {
            switch subject {
            case .pull(_, let number): type == "PullRequest" && about?.hasSuffix("/pulls/\(number)") == true
            // "CI workflow run failed for main branch" is all it says.
            case .workflows(_, let names, _): type == "CheckSuite" && names.contains { title.hasPrefix("\($0) workflow run") }
            case .release: type == "Release" && release != nil && about == release
            }
        }
    }

    /// The runs to go again, from the runs of a commit: those that failed and are the latest
    /// of their workflow. Nil when it isn't a list of runs.
    public static func failedRuns(_ json: Data) -> [Int]? {
        guard let all = try? JSONSerialization.jsonObject(with: json) as? [String: Any], let runs = all["workflow_runs"] as? [[String: Any]] else { return nil }
        // Pushing to a branch with a pull request can start the same one twice, for each.
        let each = Dictionary(grouping: runs) { "\($0["workflow_id"] as? Int ?? 0) \($0["event"] as? String ?? "")" }
        return each.values.compactMap { $0.max { ($0["run_number"] as? Int ?? 0) < ($1["run_number"] as? Int ?? 0) } }
            .filter { ["failure", "timed_out"].contains($0["conclusion"] as? String) }.compactMap { $0["id"] as? Int }.sorted()
    }
}

extension GitHubActivity.Run {
    /// Its number in its page's address; `id` is that of the checks it's in.
    var number: Int? {
        let parts = url.pathComponents
        return parts.firstIndex(of: "runs").flatMap { parts.indices.contains($0 + 1) ? Int(parts[$0 + 1]) : nil }
    }
}
