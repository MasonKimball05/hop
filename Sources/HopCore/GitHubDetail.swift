import Foundation

/// More about one row of the island's GitHub page: a pull request's checks, or the jobs in
/// a repo's latest runs.
public struct GitHubDetail: Equatable, Sendable {
    public struct Check: Equatable, Identifiable, Sendable {
        public let id: String
        public let name: String
        public let outcome: GitHubStatus.Outcome
        /// "2 min", or the step it failed at.
        public let detail: String?
        public let url: URL?
    }

    /// Short lines about the whole: its branch, its size, what a review said.
    public let facts: [String]
    /// What failed first, then what's running.
    public let checks: [Check]

    public var isRunning: Bool { checks.contains { $0.outcome == .running } }

    init(facts: [String], checks: [Check]) {
        func rank(_ check: Check) -> Int { switch check.outcome { case .failing: 0; case .running: 1; case .passing: 2; case .none: 3 } }
        self.facts = facts
        self.checks = checks.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    // MARK: A pull request

    public static let query = """
    query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){pullRequest(number:$number){
     state isDraft reviewDecision mergeable additions deletions changedFiles baseRefName headRefName
     commits(last:1){nodes{commit{statusCheckRollup{contexts(first:60){nodes{__typename
      ... on CheckRun{name status conclusion detailsUrl startedAt completedAt checkSuite{workflowRun{workflow{name}}}}
      ... on StatusContext{context state targetUrl}}}}}}}}}}
    """

    /// Nil when it isn't an answer about one.
    public init?(pull json: Data) {
        guard let all = Self.object(json), let data = all["data"] as? [String: Any], let repo = data["repository"] as? [String: Any],
              let pull = repo["pullRequest"] as? [String: Any] else { return nil }
        var facts: [String] = []
        let base = pull["baseRefName"] as? String ?? "", files = pull["changedFiles"] as? Int ?? 0
        if let head = pull["headRefName"] as? String, !base.isEmpty { facts.append("\(head) into \(base)") }
        facts.append("\(files) \(files == 1 ? "file" : "files"), +\(pull["additions"] as? Int ?? 0) \u{2212}\(pull["deletions"] as? Int ?? 0)")
        switch pull["state"] as? String {
        case "MERGED": facts.append("Merged")
        case "CLOSED": facts.append("Closed")
        default:
            if pull["isDraft"] as? Bool == true { facts.append("Draft") }
            switch pull["reviewDecision"] as? String {
            case "APPROVED": facts.append("Approved")
            case "CHANGES_REQUESTED": facts.append("Changes requested")
            case "REVIEW_REQUIRED": facts.append("Needs a review")
            default: break
            }
            if pull["mergeable"] as? String == "CONFLICTING" { facts.append("Conflicts with \(base)") }
        }
        let commit = ((pull["commits"] as? [String: Any])?["nodes"] as? [[String: Any]])?.first?["commit"] as? [String: Any]
        let contexts = ((commit?["statusCheckRollup"] as? [String: Any])?["contexts"] as? [String: Any])?["nodes"] as? [Any] ?? []
        let checks = contexts.compactMap { $0 as? [String: Any] }.enumerated().compactMap { index, item -> Check? in
            if let name = item["context"] as? String { // another service's
                let outcome: GitHubStatus.Outcome = switch item["state"] as? String { case "SUCCESS": .passing; case "FAILURE", "ERROR": .failing; default: .running }
                return Check(id: "\(index) \(name)", name: name, outcome: outcome, detail: nil, url: Self.link(item["targetUrl"]))
            }
            guard let name = item["name"] as? String else { return nil }
            let run = (item["checkSuite"] as? [String: Any])?["workflowRun"] as? [String: Any], workflow = (run?["workflow"] as? [String: Any])?["name"] as? String
            let outcome = Self.outcome(item["status"] as? String, item["conclusion"] as? String), time = Self.length(item["startedAt"], item["completedAt"])
            return Check(id: "\(index) \(name)", name: name, outcome: outcome,
                         detail: [workflow == name ? nil : workflow, outcome == .running ? "Running" : time].compactMap(\.self).joined(separator: " \u{00B7} ").nilIfEmpty, url: Self.link(item["detailsUrl"]))
        }
        self.init(facts: facts, checks: checks)
    }

    // MARK: Runs

    /// From each run and its jobs, as GitHub's API has them. Nil without any that can be read.
    public init?(runs: [(run: Data, jobs: Data)]) {
        var facts: [String] = [], checks: [Check] = []
        for (run, jobs) in runs {
            guard let run = Self.object(run), let all = Self.object(jobs)?["jobs"] as? [[String: Any]] else { continue }
            if facts.isEmpty {
                facts = [run["head_branch"] as? String, run["display_title"] as? String, ((run["actor"] as? [String: Any])?["login"] as? String).map { "by \($0)" }].compactMap { $0?.nilIfEmpty }
            }
            let workflow = run["name"] as? String
            checks += all.compactMap { job in
                guard let name = job["name"] as? String, let id = job["id"] as? Int else { return nil }
                let outcome = Self.outcome(job["status"] as? String, job["conclusion"] as? String)
                let steps = job["steps"] as? [[String: Any]] ?? []
                let what: String? = switch outcome {
                case .failing: steps.first { Self.outcome($0["status"] as? String, $0["conclusion"] as? String) == .failing }.flatMap { $0["name"] as? String }.map { "Failed at \($0)" }
                case .running: steps.first { ($0["status"] as? String)?.lowercased() == "in_progress" }.flatMap { $0["name"] as? String } ?? "Waiting to start"
                default: Self.length(job["started_at"], job["completed_at"])
                }
                return Check(id: "\(id)", name: name, outcome: outcome, detail: [runs.count > 1 && workflow != name ? workflow : nil, what].compactMap(\.self).joined(separator: " \u{00B7} ").nilIfEmpty, url: Self.link(job["html_url"]))
            }
        }
        guard !facts.isEmpty || !checks.isEmpty else { return nil }
        self.init(facts: facts, checks: checks)
    }

    // MARK: Reading

    private static func object(_ json: Data) -> [String: Any]? { try? JSONSerialization.jsonObject(with: json) as? [String: Any] }
    private static func link(_ item: Any?) -> URL? { (item as? String).flatMap(URL.init).flatMap { $0.scheme == "https" ? $0 : nil } }

    private static func outcome(_ status: String?, _ conclusion: String?) -> GitHubStatus.Outcome {
        guard status?.lowercased() == "completed" else { return .running }
        return switch conclusion?.lowercased() {
        case "success", "neutral": .passing
        case "failure", "timed_out", "startup_failure", "action_required": .failing
        default: .none // skipped or canceled
        }
    }

    private static func length(_ start: Any?, _ end: Any?) -> String? {
        let dates = ISO8601DateFormatter()
        guard let start = (start as? String).flatMap(dates.date), let end = (end as? String).flatMap(dates.date), end >= start else { return nil }
        let seconds = Int(end.timeIntervalSince(start))
        return seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min"
    }
}

private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }
