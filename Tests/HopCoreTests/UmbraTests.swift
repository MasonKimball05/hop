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

    @Test func foldersKeepTheirNames() throws {
        let path = "/tmp/caf\u{E9} #1?&=+%"
        let link = Umbra.link(folder: URL(filePath: path, directoryHint: .notDirectory))
        #expect(!link.absoluteString.contains("+") && URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "folder", value: path)])
    }
}
