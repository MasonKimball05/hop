import Foundation
import Testing
@testable import HopCore

@Suite struct UmbraTests {
    private func links(_ text: String) -> Umbra.Links? { Umbra.links(from: Data(text.utf8)) }

    @Test func leavesOutWhatIsntAnUmbraLink() throws {
        let found = try #require(links(#"""
        {"version":1,"devices":[{"name":"a","link":"https://example.com"},{"name":"b","link":"file:///etc"},{"name":"c","link":"umbra://run?command=ls"},
          {"name":"","link":"umbra://open?device=x"},{"name":5},{"name":"d","link":"umbra://open?device=d","online":false},{"name":"twin","link":"umbra://open?device=d"}]}
        """#))
        #expect(found.devices.map(\.name) == ["d"] && found.devices.first?.isOnline == false && found.workspaces.isEmpty)
        #expect(links("{}") == nil && links(#"{"version":2,"devices":[]}"#) == nil && links("") == nil && links(#"{"version":1}"#) == Umbra.Links())
    }

    @Test func findsTheMiniAndTheWorkspaceForASession() throws {
        let found = try #require(links(#"""
        {"version":1,"devices":[{"name":"mini","link":"umbra://open?device=mini"},{"name":"10.0.0.2","link":"umbra://open?device=10.0.0.2"}],
         "workspaces":[{"name":"Coding","link":"umbra://workspace?id=1"},{"name":"Side Project","link":"umbra://workspace?id=2"}]}
        """#))
        for address in ["mini", "me@MINI", "me@mini.local"] { #expect(found.device(at: address)?.name == "mini") }
        #expect(found.device(at: "me@10.0.0.2")?.name == "10.0.0.2" && found.device(at: "10.0.0.9") == nil && found.device(at: "") == nil)
        #expect(found.device(at: "10.0.0.9", named: "mini")?.web(port: 8090).absoluteString == "umbra://web?device=mini&port=8090")
        func name(_ label: String?, _ setting: String) -> String? { found.workspace(forFocus: label, setting: setting)?.name }
        #expect(name("coding", "") == nil && name("coding", Umbra.fromLabel) == "Coding" && name("coding on hop", Umbra.fromLabel) == "Coding" && name("side project", Umbra.fromLabel) == "Side Project")
        #expect(name("school", Umbra.fromLabel) == nil && name(nil, Umbra.fromLabel) == nil && name("x", "Side Project") == "Side Project" && name("x", "Gone") == nil)
    }

    @Test func snippetsAreOnlyNamesAndTheirOwnKindOfLink() throws {
        let found = try #require(links(#"""
        {"version":1,"can":["snippet","suggest","tab"],"devices":[{"name":"no","link":"umbra://snippet?id=1"}],
         "snippets":[{"name":"Deploy","link":"umbra://snippet?id=2","text":"x"},{"name":"no","link":"umbra://open?device=a"},{"name":"no","link":"umbra://suggest?text=ls"}]}
        """#))
        #expect(found.snippets.map(\.name) == ["Deploy"] && found.devices.isEmpty)
    }

    @Test func findsTheTabAProgramRunsIn() throws {
        let written = try #require(Umbra.tabs(from: Data(#"""
        {"version":1,"app":50,"tabs":[{"id":"a","name":"hop","pid":60,"link":"umbra://tab?id=a"},{"id":"b","name":"mini","link":"umbra://tab?id=b"},
          {"id":"c","name":"x","pid":61,"link":"https://example.com"},{"id":"d","name":"e\nf","pid":62,"link":"umbra://tab?id=d"}]}
        """#.utf8)))
        #expect(written.items.map(\.name) == ["hop", "mini", "e f"])
        #expect(Umbra.tab(of: [90, 60, 50], in: written)?.name == "hop")
        // Another app's, one Umbra doesn't list, and one from an Umbra that's gone.
        #expect(Umbra.tab(of: [90, 60, 51], in: written) == nil && Umbra.tab(of: [90, 61, 50], in: written) == nil && Umbra.tab(of: [], in: written) == nil)
        #expect(Umbra.tabs(from: Data(#"[{"title":"saved"}]"#.utf8)) == nil && Umbra.tabs(from: Data(#"{"version":2,"app":50,"tabs":[]}"#.utf8)) == nil)
    }

    /// As Umbra 0.6.0 writes them, spacing, order and all.
    @Test func readsUmbrasOwnFiles() throws {
        let tabs = try #require(Umbra.tabs(from: Data(#"""
        {
          "app" : 4242,
          "tabs" : [
            {
              "id" : "1A2B-3C",
              "link" : "umbra:\/\/tab?id=1A2B-3C",
              "name" : "hop",
              "pid" : 4300
            }
          ],
          "version" : 1
        }
        """#.utf8)))
        #expect(tabs.app == 4242 && tabs.items == [Umbra.Tab(process: 4300, name: "hop", link: URL(string: "umbra://tab?id=1A2B-3C")!)])
        let alerts = try #require(Umbra.alerts(from: Data(#"""
        {
          "alerts" : [
            {
              "id" : "E621E1F8",
              "kind" : "needs",
              "link" : "umbra:\/\/tab?id=1A2B-3C",
              "tab" : "hop",
              "time" : 1798500000
            }
          ],
          "app" : 4242,
          "version" : 1
        }
        """#.utf8)))
        #expect(alerts.items.map(\.at) == [Date(timeIntervalSince1970: 1_798_500_000)] && alerts.items.first?.link == tabs.items.first?.link)
    }

    @Test func readsAlertsAndSaysWhichWereShown() throws {
        let written = try #require(Umbra.alerts(from: Data(#"""
        {"version":1,"app":50,"alerts":[{"id":"1","tab":"hop","kind":"failed","time":100,"link":"umbra://tab?id=a"},{"id":"2","tab":"\u0007","kind":"needs","time":101,"link":"umbra://tab?id=b"},
          {"id":"3","tab":"x","kind":"later","time":100,"link":"umbra://tab?id=a"},{"id":"4","tab":"x","kind":"failed","time":100,"link":"umbra://open?folder=/"}]}
        """#.utf8)))
        #expect(written.items.map(\.text) == ["\u{201C}hop\u{201D} failed", "\u{201C}Terminal\u{201D} needs you"])
        let first = try #require(written.items.first)
        #expect(first.isNew(now: Date(timeIntervalSince1970: 101.9)) && !first.isNew(now: Date(timeIntervalSince1970: 102)))
        struct Shown: Decodable { let version: Int, shown: [String] }
        func read(_ data: Data) throws -> [String] { try JSONDecoder().decode(Shown.self, from: data).shown }
        let one = Umbra.shown(adding: ["1"], to: Data("junk".utf8))
        #expect(try read(one) == ["1"] && read(Umbra.shown(adding: ["2", "1"], to: one)) == ["2", "1"])
        #expect(try read(Umbra.shown(adding: (1...30).map(String.init), to: one)).count == 20)
    }

    @Test func foldersKeepTheirNames() throws {
        let path = "/tmp/caf\u{E9} #1?&=+%"
        let link = Umbra.link(folder: URL(filePath: path, directoryHint: .notDirectory))
        #expect(!link.absoluteString.contains("+") && URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "folder", value: path)])
    }
}
