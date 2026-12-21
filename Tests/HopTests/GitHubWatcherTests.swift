import AppKit
import HopCore
import Testing
@testable import Hop

@MainActor @Suite struct GitHubWatcherTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func answer(_ checks: String, title: String = "Faster search") throws -> GitHubWatcher.Answer {
        let json = """
        {"data":{"viewer":{"login":"me","repositories":{"nodes":[]}},"mine":{"nodes":[{"id":"P1","number":7,"title":"\(title)","url":"https://github.com/me/app/pull/7",
        "updatedAt":"\(ISO8601DateFormatter().string(from: .now))","mergeStateStatus":"CLEAN","mergeable":"MERGEABLE","repository":{"nameWithOwner":"me/app"},
        "commits":{"nodes":[{"commit":{"oid":"a","statusCheckRollup":{"state":"\(checks)"}}}]}}]},"asked":{"nodes":[]},"issues":{"issueCount":2}}}
        """
        return .found(try #require(GitHubActivity(json: Data(json.utf8))))
    }

    @Test func saysWhatHappenedOnce() throws {
        let github = GitHubWatcher(ask: { .failed }, count: { nil })
        var news: [String] = [], changes = 0
        github.news = { news += $0.map(\.text) }
        github.changed = { changes += 1 }
        github.take(try answer("PENDING"), at: Self.now)
        #expect(news.isEmpty && changes == 1 && github.wait == 20)
        github.take(try answer("PENDING"), at: Self.now.addingTimeInterval(20))
        #expect(changes == 1)
        // A look that failed keeps what there was, and what came of it is still news.
        github.take(.failed, at: Self.now.addingTimeInterval(40))
        #expect(github.hasFailed && github.activity != nil && changes == 2)
        github.take(try answer("SUCCESS"), at: Self.now.addingTimeInterval(60))
        github.take(try answer("SUCCESS"), at: Self.now.addingTimeInterval(80))
        #expect(news.count == 1 && !github.hasFailed && github.wait == 120)
        github.take(.signedOut)
        #expect(github.isSignedOut && github.activity == nil)
    }

    @Test func asksWhileItsOnAndForgetsWhenItsOff() async throws {
        let found = try answer("SUCCESS")
        let github = GitHubWatcher(ask: { found }, count: { 4 })
        github.refresh(now: true)
        #expect(github.activity == nil) // it's off
        github.update(true)
        for _ in 0..<100 where github.unread == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(github.activity?.pulls.count == 1 && github.unread == 4)
        github.update(false)
        #expect(github.activity == nil && github.unread == nil)
    }

    @Test func showsWhatsRunningBesideTheCamera() throws {
        guard case .found(let running) = try answer("PENDING"), case .found(let done) = try answer("SUCCESS") else { return }
        func activities(_ github: GitHubActivity) -> [Island.Activity] {
            Island.activities(focus: nil, remaining: 0, conversions: [], downloads: [], awake: nil, awakeSummary: nil, github: github)
        }
        let checks = try #require(activities(running).first)
        #expect(checks.kind == .github && checks.words == "Running" && checks.title == "Faster search" && activities(done).isEmpty)
        // Over music, which is there all day; not over what you started here.
        #expect(Island.beside([.init(.music, "Song"), checks]) == checks && Island.beside([checks, .init(.focus, "Essay")])?.kind == .focus)
    }

    @Test func itsMarkIsDrawn() throws {
        let mark = try #require(GitHubMark.image), picture = try #require(mark.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let dots = NSBitmapImageRep(cgImage: picture)
        #expect(mark.isTemplate && mark.size == CGSize(width: 16, height: 16))
        #expect((0..<dots.pixelsWide).contains { (dots.colorAt(x: $0, y: dots.pixelsHigh / 2)?.alphaComponent ?? 0) > 0.9 })
    }

    /// Settings says the first in its list goes first.
    @Test func settingsListsThemInOrder() {
        let kinds = Island.Activity.Kind.groups.map { $0.kinds[0].rawValue }
        #expect(kinds == kinds.sorted())
    }

    @Test func aToolThatHangsIsStopped() async {
        let start = Date.now, hung = await Shell.output("/bin/sleep", ["20"], timeout: 0.3)
        #expect(hung.status != 0 && Date.now.timeIntervalSince(start) < 10)
        let fine = await Shell.output("/bin/sh", ["-c", "echo out; echo err >&2; exit 4"], timeout: 10)
        #expect(fine.status == 4 && fine.text == "out\n")
        #expect(await Shell.output("/nothing/here", [], timeout: 1).status == -1)
    }
}
