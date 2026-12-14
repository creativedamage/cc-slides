import Foundation
import XCTest

@testable import LocalAPI

final class NetworkLinkTests: XCTestCase {
    private func click(_ kind: APIFireEvent.Kind = .slide, seq: Int = 7, at: Double = 12.5, source: APIFireSource = APIFireSource(kind: .ui)) -> APIFireEvent {
        var event = APIFireEvent(kind: kind)
        event.seq = seq
        event.at = at
        event.source = source
        return event
    }

    func testAClickHereIsNamedForTheComputerItCameFrom() throws {
        let named = try XCTUnwrap(NetworkLink.click(click(), from: "booth"))
        XCTAssertEqual(named.origin, "booth")
        XCTAssertEqual(named.event, "7@12500")
    }

    func testAPassedOnClickKeepsItsOrigin() throws {
        let passed = click(seq: 90, source: APIFireSource(kind: .link, name: "Booth", origin: "booth", originEvent: "7@12500"))
        let named = try XCTUnwrap(NetworkLink.click(passed, from: "lobby"))
        XCTAssertEqual(named.origin, "booth")
        XCTAssertEqual(named.event, "7@12500")
    }

    func testWhatIsNotAClickIsNotPassedOn() {
        XCTAssertNil(NetworkLink.click(click(.role), from: "booth"))
        XCTAssertNil(NetworkLink.click(click(.quit), from: "booth"))
        var caused = click(.outputPreset)
        caused.cause = 3
        XCTAssertNil(NetworkLink.click(caused, from: "booth"), "a combo's steps follow from the combo")
        XCTAssertNil(NetworkLink.click(click(source: APIFireSource(kind: .follow, name: "Booth")), from: "backup"))
        XCTAssertNil(NetworkLink.click(click(source: APIFireSource(kind: .link, name: "Booth")), from: "lobby"), "a replay without its origin")
    }

    func testEachClickFiresOnceHoweverItArrives() {
        var seen = NetworkLink.Seen()
        XCTAssertTrue(seen.first(origin: "booth", event: "7@12500"))
        XCTAssertFalse(seen.first(origin: "booth", event: "7@12500"), "the same click by a second path")
        XCTAssertTrue(seen.first(origin: "lobby", event: "7@12500"), "the same number on another computer is another click")
        XCTAssertTrue(seen.first(origin: "booth", event: "7@99000"), "after a relaunch numbers start again, at a new time")
    }

    func testSeenForgetsTheOldestPastItsLimit() {
        var seen = NetworkLink.Seen(limit: 2)
        XCTAssertTrue(seen.first(origin: "a", event: "1"))
        XCTAssertTrue(seen.first(origin: "a", event: "2"))
        XCTAssertTrue(seen.first(origin: "a", event: "3"))
        XCTAssertTrue(seen.first(origin: "a", event: "1"), "forgotten")
        XCTAssertFalse(seen.first(origin: "a", event: "3"))
    }

    func testJoiningALinkMakesALinkKeyNotABackupKey() throws {
        let tokens = APITokenStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("tokens-\(UUID().uuidString).json"))
        let pairing = FollowPairing(code: "2468")
        let body = try JSONEncoder().encode(APIFollowPairRequest(code: "2468", stationHexId: "lobby1", name: "Lobby Mac", purpose: NetworkLink.purpose))
        let answer = pairing.answer(body, tokens: tokens)
        XCTAssertEqual(answer.status, 200)
        let key = try JSONDecoder().decode(APIFollowPairResponse.self, from: answer.body).token
        let token = try XCTUnwrap(tokens.verify(secret: key))
        XCTAssertEqual(token.name, "Link: Lobby Mac")
        XCTAssertEqual(NetworkLink.memberName(token.name), "Lobby Mac")
        XCTAssertNil(FollowPresence.backupName(token.name), "a link member never shows as a backup")
    }

    func testAnOlderPairRequestStillDecodes() throws {
        let old = Data(#"{"code":"1234","stationHexId":"b","name":"Backup"}"#.utf8)
        let request = try JSONDecoder().decode(APIFollowPairRequest.self, from: old)
        XCTAssertNil(request.purpose)
        let source = try JSONDecoder().decode(APIFireSource.self, from: Data(#"{"kind":"ui"}"#.utf8))
        XCTAssertNil(source.origin)
    }
}
