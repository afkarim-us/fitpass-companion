import Foundation

// The original API uses inconsistent scalar types and optional nested records.
// Decode these explicitly instead of letting a missing field crash the screen.
enum JSON: Codable, Hashable, Sendable {
    case object([String: JSON]), array([JSON]), string(String), number(Double), bool(Bool), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([String: JSON].self) { self = .object(v) }
        else { self = .array(try c.decode([JSON].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        }
    }
    subscript(_ key: String) -> JSON { if case .object(let v) = self { return v[key] ?? .null }; return .null }
    var text: String {
        switch self {
        case .string(let v): return v
        case .number(let v): return v.rounded() == v ? String(format: "%.0f", v) : String(v)
        default: return ""
        }
    }
    var list: [JSON] { if case .array(let v) = self { return v }; return [] }
    var double: Double? { if case .number(let v) = self { return v }; return Double(text) }
    var flag: Bool { self == .bool(true) || self == .number(1) || self == .string("true") }
    var isNull: Bool { self == .null }
    var id: String { self["id"].text }
    var name: String { self["name"].text }
}

func apiDate(_ value: String) -> Date? {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: value) { return d }
    f.formatOptions = [.withInternetDateTime]
    if let d = f.date(from: value) { return d }
    f.formatOptions = [.withFullDate]
    return f.date(from: value)
}

struct APIProblem: LocalizedError {
    let message: String
    var status: Int? = nil
    var errorDescription: String? { message }
}

private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // Do not forward account headers to a redirected host.
        completionHandler(nil)
    }
}

actor FitpassAPI {
    static let base = URL(string: "https://app-backend.fitpass.mx")!
    private var auth: [String: String] = [:]
    private var sessionGeneration = UUID()
    private let session: URLSession
    private let vault: SessionStorage
    private var userID = ""
    private(set) var persistenceWarning: String?
    init(vault: SessionStorage = SessionVault(), configuration: URLSessionConfiguration? = nil) {
        self.vault = vault
        let config = configuration ?? URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.httpShouldSetCookies = false
        session = URLSession(configuration: config, delegate: RedirectPolicy(), delegateQueue: nil)
    }
    func clearSession() throws {
        sessionGeneration = UUID(); auth = [:]; userID = ""; persistenceWarning = nil
        try vault.delete()
    }
    func restoreSession() throws -> String? {
        guard let saved = try vault.read() else { return nil }
        guard !saved.userID.isEmpty, ["access-token", "client", "uid"].allSatisfy({ !(saved.headers[$0] ?? "").isEmpty }) else {
            try clearSession(); return nil
        }
        sessionGeneration = UUID(); auth = saved.headers; userID = saved.userID
        return userID
    }
    private func saveRotatedSession() {
        guard !userID.isEmpty else { return }
        do { try vault.write(SavedSession(userID: userID, headers: auth)); persistenceWarning = nil }
        catch { persistenceWarning = error.localizedDescription }
    }
    func request(_ path: String, query: [URLQueryItem] = [], method: String = "GET", body: JSON? = nil) async throws -> JSON {
        var components = URLComponents(url: Self.base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw APIProblem(message: "La dirección no es válida.") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("MX", forHTTPHeaderField: "X-Country")
        // This is the API compatibility version actually sent by bundle 2.3.44.
        req.setValue("2.3.76", forHTTPHeaderField: "X-Version")
        for (key, value) in auth { req.setValue(value, forHTTPHeaderField: key) }
        if let body { req.httpBody = try JSONEncoder().encode(body) }
        let sentAuth = auth
        let generation = sessionGeneration
        let (data, response) = try await session.data(for: req)
        try Task.checkCancellation()
        // Responses from a previous account must not restore its tokens or data.
        guard generation == sessionGeneration else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse else { throw APIProblem(message: "Respuesta de red no válida.") }
        let decoded = (try? JSONDecoder().decode(JSON.self, from: data)) ?? .null
        guard (200..<300).contains(http.statusCode) else {
            let messages = decoded["errors"].list.map(\.text).filter { !$0.isEmpty }
            let reason = messages.isEmpty ? "El servidor respondió con un error (\(http.statusCode))." : messages.joined(separator: "\n")
            if http.statusCode == 401 && !sentAuth.isEmpty {
                // Ignore failures from a token superseded by a concurrent successful response.
                guard sentAuth == auth else { throw CancellationError() }
                try clearSession()
            }
            throw APIProblem(message: reason, status: http.statusCode)
        }
        if let token = http.value(forHTTPHeaderField: "access-token"), !token.isEmpty {
            let newExpiry = Double(http.value(forHTTPHeaderField: "expiry") ?? "0") ?? 0
            let oldExpiry = Double(auth["expiry"] ?? "0") ?? 0
            if newExpiry >= oldExpiry {
                for key in ["access-token", "client", "expiry", "token-type", "uid"] {
                    if let value = http.value(forHTTPHeaderField: key), !value.isEmpty { auth[key] = value }
                }
            }
        }
        saveRotatedSession()
        return decoded
    }
    func login(email: String, password: String) async throws -> JSON {
        try clearSession()
        let response = try await request("auth/sign_in", method: "POST", body: .object([
            "email": .string(email), "password": .string(password)
        ]))
        guard !response["data"].id.isEmpty, auth["access-token"] != nil, auth["client"] != nil, auth["uid"] != nil else {
            try clearSession()
            throw APIProblem(message: "El servidor no devolvió una sesión válida.")
        }
        userID = response["data"].id
        try vault.write(SavedSession(userID: userID, headers: auth))
        return response["data"]
    }
}
