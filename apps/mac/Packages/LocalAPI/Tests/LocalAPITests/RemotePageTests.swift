import Foundation
import XCTest

@testable import LocalAPI

final class RemotePageTests: XCTestCase {
    func testThePageShipsInTheBuild() {
        let page = String(decoding: RemotePage.html, as: UTF8.self)
        XCTAssertTrue(page.contains("<title>Remote</title>"), "Resources/remote.html is bundled")
        XCTAssertTrue(page.contains("purpose: \"remote\""), "the page pairs as a remote")
    }

    func testARemotePairsWithAnOperateKeyNamedForIt() throws {
        let tokens = APITokenStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("tokens-\(UUID().uuidString).json"))
        let pairing = FollowPairing(code: "1357")
        let body = try JSONEncoder().encode(APIFollowPairRequest(code: "1357", stationHexId: "remote-1", name: "Wayne's iPhone", purpose: RemotePage.purpose))
        let answer = pairing.answer(body, tokens: tokens)
        XCTAssertEqual(answer.status, 200)
        let key = try JSONDecoder().decode(APIFollowPairResponse.self, from: answer.body).token
        let token = try XCTUnwrap(tokens.verify(secret: key))
        XCTAssertEqual(token.name, "Remote: Wayne's iPhone")
        XCTAssertEqual(token.scope, .control, "a remote runs the show but can't edit")
        XCTAssertNil(FollowPresence.backupName(token.name), "a remote never shows as a backup")
    }
}
