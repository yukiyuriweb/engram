import Foundation
import XCTest
@testable import Engram

final class LocalSyncServerTests: XCTestCase {
    private func makeProvider(
        markReadsHandler: @escaping @Sendable ([String]) async -> Int = { _ in 0 },
        assetHandler: @escaping @Sendable (String, String) async -> (Data, String)? = { _, _ in nil }
    ) -> LocalSyncServer.DataProvider {
        LocalSyncServer.DataProvider(
            fetchFeeds: { LocalSyncServer.FeedsPayload(feeds: [], articles: []) },
            markReads: markReadsHandler,
            fetchTomes: { [] },
            fetchArticles: { [] },
            fetchMarkdown: { id in id == "abcd1234" ? "# Hello" : nil },
            fetchHTML: { id in id == "abcd1234" ? "<h1>Hello</h1>" : nil },
            fetchAsset: assetHandler
        )
    }

    func testRemoteIPAllowlist() {
        XCTAssertTrue(LocalSyncServer.isAllowedRemoteIP("127.0.0.1"))
        XCTAssertTrue(LocalSyncServer.isAllowedRemoteIP("::1"))
        XCTAssertTrue(LocalSyncServer.isAllowedRemoteIP("::ffff:127.0.0.1"))
        XCTAssertTrue(LocalSyncServer.isAllowedRemoteIP("100.64.0.1"))
        XCTAssertTrue(LocalSyncServer.isAllowedRemoteIP("100.100.100.100"))
        XCTAssertTrue(LocalSyncServer.isAllowedRemoteIP("100.127.255.254"))
        XCTAssertTrue(LocalSyncServer.isAllowedRemoteIP("fd7a:115c:a1e0::1"))

        XCTAssertFalse(LocalSyncServer.isAllowedRemoteIP("192.168.1.10"))
        XCTAssertFalse(LocalSyncServer.isAllowedRemoteIP("10.0.0.5"))
        XCTAssertFalse(LocalSyncServer.isAllowedRemoteIP("100.63.255.255"))
        XCTAssertFalse(LocalSyncServer.isAllowedRemoteIP("100.128.0.0"))
        XCTAssertFalse(LocalSyncServer.isAllowedRemoteIP("8.8.8.8"))
    }

    func testBearerAuthRejectsMissingOrWrongToken() async {
        let provider = makeProvider()
        let missing = await LocalSyncServer.route(
            method: "GET", path: "/api/ping", headers: [:], body: Data(),
            expectedToken: "secret-token", provider: provider
        )
        XCTAssertEqual(missing.status, 401)

        let wrong = await LocalSyncServer.route(
            method: "GET", path: "/api/ping", headers: ["authorization": "Bearer wrong"], body: Data(),
            expectedToken: "secret-token", provider: provider
        )
        XCTAssertEqual(wrong.status, 401)

        let ok = await LocalSyncServer.route(
            method: "GET", path: "/api/ping", headers: ["authorization": "Bearer secret-token"], body: Data(),
            expectedToken: "secret-token", provider: provider
        )
        XCTAssertEqual(ok.status, 200)
    }

    func testPostReadsAndAssetValidation() async throws {
        actor Recorder {
            var keys: [String] = []
            func record(_ items: [String]) -> Int {
                keys = items
                return items.count
            }
        }
        let recorder = Recorder()
        let provider = makeProvider(
            markReadsHandler: { await recorder.record($0) },
            assetHandler: { id, file in
                if id == "abcd1234" && file == "01.png" {
                    return (Data([0x89, 0x50, 0x4E, 0x47]), "image/png")
                }
                return nil
            }
        )
        let headers = ["authorization": "Bearer secret-token"]

        let body = try JSONEncoder().encode(LocalSyncServer.ReadsRequest(keys: ["https://a.example\n1"]))
        let readsResp = await LocalSyncServer.route(
            method: "POST", path: "/api/reads", headers: headers, body: body,
            expectedToken: "secret-token", provider: provider
        )
        XCTAssertEqual(readsResp.status, 200)
        let recorded = await recorder.keys
        XCTAssertEqual(recorded, ["https://a.example\n1"])

        let okAsset = await LocalSyncServer.route(
            method: "GET", path: "/api/articles/abcd1234/assets/01.png", headers: headers, body: Data(),
            expectedToken: "secret-token", provider: provider
        )
        XCTAssertEqual(okAsset.status, 200)
        XCTAssertEqual(okAsset.contentType, "image/png")

        let jsonAsset = await LocalSyncServer.route(
            method: "GET", path: "/api/articles/abcd1234/assets/cards.json", headers: headers, body: Data(),
            expectedToken: "secret-token", provider: provider
        )
        XCTAssertEqual(jsonAsset.status, 404)

        let traversal = await LocalSyncServer.route(
            method: "GET", path: "/api/articles/abcd1234/assets/%2e%2e%2fsecret.png", headers: headers, body: Data(),
            expectedToken: "secret-token", provider: provider
        )
        XCTAssertEqual(traversal.status, 404)

        let mdResp = await LocalSyncServer.route(
            method: "GET", path: "/api/articles/abcd1234/markdown", headers: headers, body: Data(),
            expectedToken: "secret-token", provider: provider
        )
        XCTAssertEqual(mdResp.status, 200)
        XCTAssertEqual(String(data: mdResp.body, encoding: .utf8), "# Hello")

        let htmlResp = await LocalSyncServer.route(
            method: "GET", path: "/api/articles/abcd1234/html", headers: headers, body: Data(),
            expectedToken: "secret-token", provider: provider
        )
        XCTAssertEqual(htmlResp.status, 200)
        XCTAssertEqual(htmlResp.contentType, "text/html; charset=utf-8")
        XCTAssertEqual(String(data: htmlResp.body, encoding: .utf8), "<h1>Hello</h1>")

        let badJSON = await LocalSyncServer.route(
            method: "POST", path: "/api/reads", headers: headers, body: Data("not-json".utf8),
            expectedToken: "secret-token", provider: provider
        )
        XCTAssertEqual(badJSON.status, 400)
    }

    func testParseHTTPRequestValidatesContentLength() {
        let neg = Data("POST /api/reads HTTP/1.1\r\nContent-Length: -1\r\n\r\n".utf8)
        if case .invalid = LocalSyncServer.parseHTTPRequest(from: neg) {} else {
            XCTFail("Expected .invalid for negative Content-Length")
        }

        let nonNum = Data("POST /api/reads HTTP/1.1\r\nContent-Length: abc\r\n\r\n".utf8)
        if case .invalid = LocalSyncServer.parseHTTPRequest(from: nonNum) {} else {
            XCTFail("Expected .invalid for non-numeric Content-Length")
        }

        let huge = Data("POST /api/reads HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n".utf8)
        if case .tooLarge = LocalSyncServer.parseHTTPRequest(from: huge) {} else {
            XCTFail("Expected .tooLarge for oversized Content-Length")
        }

        let partial = Data("POST /api/reads HTTP/1.1\r\nContent-Length: 10\r\n\r\nabc".utf8)
        if case .incomplete = LocalSyncServer.parseHTTPRequest(from: partial) {} else {
            XCTFail("Expected .incomplete for truncated body")
        }

        let valid = Data("GET /api/ping?foo=1 HTTP/1.1\r\nAuthorization: Bearer tok\r\n\r\n".utf8)
        if case .parsed(let req) = LocalSyncServer.parseHTTPRequest(from: valid) {
            XCTAssertEqual(req.method, "GET")
            XCTAssertEqual(req.path, "/api/ping")
            XCTAssertEqual(req.headers["authorization"], "Bearer tok")
        } else {
            XCTFail("Expected .parsed for valid request")
        }
    }

    func testPairingURLAndQRGeneration() {
        let token = LocalSyncServer.generateToken()
        XCTAssertFalse(token.isEmpty)
        let urlStr = LocalSyncServer.pairingURLString(host: "100.64.1.2", port: 19840, token: token)
        let url = URL(string: urlStr)
        XCTAssertEqual(url?.scheme, "engram-sync")
        XCTAssertEqual(url?.host, "pair")
        XCTAssertTrue(urlStr.contains(token))
        XCTAssertNotNil(LocalSyncServer.makeQRCodeImage(from: urlStr))
    }
}
