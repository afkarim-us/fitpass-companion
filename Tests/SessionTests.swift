import XCTest
@testable import FPCompanion

private final class MemoryVault: SessionStorage {
    var value: SavedSession?
    func read() throws -> SavedSession? { value }
    func write(_ value: SavedSession) throws { self.value = value }
    func delete() throws { value = nil }
}
private final class StubProtocol: URLProtocol {
    static var handle: ((URLRequest) throws -> (Int, [String: String], String))!
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (code, headers, body) = try Self.handle(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
final class SessionTests: XCTestCase {
    private let headers = ["access-token": "test-token", "client": "test-client", "uid": "test@example.invalid", "expiry": "9999999999", "token-type": "Bearer"]
    private func client(_ vault: MemoryVault) -> FitpassAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return FitpassAPI(vault: vault, configuration: config)
    }
    func testLoginSurvivesNewClientAndRotatedTokensPersist() async throws {
        let vault = MemoryVault(), headers = headers
        StubProtocol.handle = { request in
            XCTAssertEqual(request.url?.path, "/auth/sign_in")
            return (200, headers, #"{"data":{"id":42}}"#)
        }
        let first = client(vault)
        _ = try await first.login(email: "test@example.invalid", password: "fixture-only")
        XCTAssertEqual(vault.value?.userID, "42")
        XCTAssertFalse(String(data: try JSONEncoder().encode(vault.value), encoding: .utf8)!.contains("fixture-only"))
        let second = client(vault)
        let restored = try await second.restoreSession()
        XCTAssertEqual(restored, "42")
        StubProtocol.handle = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "access-token"), "test-token")
            return (200, ["access-token": "rotated-token", "expiry": "99999999999"], "{}")
        }
        _ = try await second.request("api/v3/users/42")
        XCTAssertEqual(vault.value?.headers["access-token"], "rotated-token")
        XCTAssertEqual(vault.value?.headers["client"], "test-client")
        try await second.clearSession()
        XCTAssertNil(vault.value)
    }
    func testNetworkFailurePreservesSessionButUnauthorizedClearsIt() async throws {
        let vault = MemoryVault()
        vault.value = SavedSession(userID: "42", headers: headers)
        let api = client(vault)
        _ = try await api.restoreSession()
        StubProtocol.handle = { _ in throw URLError(.notConnectedToInternet) }
        do { _ = try await api.request("api/v3/users/42"); XCTFail("Expected offline error") } catch {}
        XCTAssertNotNil(vault.value)
        StubProtocol.handle = { _ in (401, [:], "{}") }
        do { _ = try await api.request("api/v3/users/42"); XCTFail("Expected expired session") }
        catch { XCTAssertEqual((error as? APIProblem)?.status, 401) }
        XCTAssertNil(vault.value)
    }
    func testActualKeychainRoundTripUsesIsolatedService() throws {
        let vault = SessionVault(service: "org.example.fpcompanion.tests." + UUID().uuidString)
        defer { try? vault.delete() }
        let original = SavedSession(userID: "42", headers: headers)
        try vault.write(original)
        XCTAssertEqual(try vault.read(), original)
        var rotated = original; rotated.headers["access-token"] = "new-test-token"
        try vault.write(rotated)
        XCTAssertEqual(try vault.read(), rotated)
        try vault.delete()
        XCTAssertNil(try vault.read())
    }
}

extension SessionTests {
    @MainActor func testReviewPostsChosenRatingAndCannotSubmitAgain() async throws {
        let vault = MemoryVault()
        vault.value = SavedSession(userID: "42", headers: headers)
        let api = client(vault)
        _ = try await api.restoreSession()
        let store = Store(api: api)
        store.user = .object(["id": .number(42)])
        let lesson: JSON = .object(["id": .number(2), "schedule": .object([
            "lesson_time": .string("2020-01-01T12:00:00Z"),
            "reservation": .object(["id": .number(123), "status": .string("attended"), "review": .null])
        ])])
        store.bookings = [lesson]
        var postCount = 0
        StubProtocol.handle = { request in
            if request.httpMethod == "POST" {
                postCount += 1
                XCTAssertEqual(request.url?.path, "/api/v3/reviews")
                var data = request.httpBody ?? Data()
                if let stream = request.httpBodyStream {
                    stream.open(); defer { stream.close() }
                    var buffer = [UInt8](repeating: 0, count: 1024)
                    while stream.hasBytesAvailable {
                        let count = stream.read(&buffer, maxLength: buffer.count)
                        if count <= 0 { break }; data.append(contentsOf: buffer.prefix(count))
                    }
                }
                let body = try JSONDecoder().decode(JSON.self, from: data)
                XCTAssertEqual(body["grade"], .number(4))
                XCTAssertEqual(body["comments"].text, "Fixture review, never sent to Fitpass")
                XCTAssertEqual(body["reservation_id"].text, "123")
                return (200, [:], "{}")
            }
            if request.url!.path.hasSuffix("/lessons") { return (200, [:], #"{"lessons":[]}"#) }
            return (200, [:], #"{"id":42}"#)
        }
        try await store.submitReview(lesson: lesson, grade: 4, comments: "Fixture review, never sent to Fitpass")
        XCTAssertTrue(store.pendingReviews.isEmpty)
        do { try await store.submitReview(lesson: lesson, grade: 4, comments: ""); XCTFail("Duplicate must be rejected") } catch {}
        XCTAssertEqual(postCount, 1)
    }
    func testLateResponseCannotRestoreLoggedOutTokens() async throws {
        let vault = MemoryVault()
        vault.value = SavedSession(userID: "42", headers: headers)
        let api = client(vault)
        _ = try await api.restoreSession()
        let started = expectation(description: "request started")
        let gate = DispatchSemaphore(value: 0)
        StubProtocol.handle = { _ in
            started.fulfill()
            _ = gate.wait(timeout: .now() + 5)
            return (200, ["access-token": "late-token", "expiry": "99999999999"], "{}")
        }
        let request = Task { try await api.request("api/v3/users/42") }
        await fulfillment(of: [started], timeout: 2)
        try await api.clearSession()
        gate.signal()
        do { _ = try await request.value; XCTFail("Stale response must be rejected") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertNil(vault.value)
    }
}
