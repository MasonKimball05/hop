import Foundation
import Testing
@testable import Hop

@MainActor @Suite struct EclipseNewsTests {
    @Test func readingSomeIsNoNews() {
        func folder(_ items: [String]) -> EclipseWatcher.Update {
            .init(id: "folder:f", kind: .folder, title: "\(items.count) new in Feed", detail: "", url: items[0], changed: nil, items: items)
        }
        let before = [folder(["a", "b", "c"])]
        #expect(folder(["a"]).isNews(since: []) && !folder(["a", "b", "c"]).isNews(since: before) && !folder(["a", "c"]).isNews(since: before))
        // As many as before, but one of them is new.
        #expect(folder(["b", "c", "d"]).isNews(since: before))
        func page(_ time: Double) -> EclipseWatcher.Update { .init(id: "p", kind: .page, title: "Camera", detail: "", url: "u", changed: Date(timeIntervalSince1970: time), items: []) }
        #expect(page(2).isNews(since: [page(1)]) && !page(1).isNews(since: [page(1)]))
    }
}
