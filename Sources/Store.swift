import SwiftUI

@MainActor final class Store: ObservableObject {
    let api: FitpassAPI
    init(api: FitpassAPI = FitpassAPI()) { self.api = api }
    @Published var discoveryRevision = 0
    func showClasses(at studio: JSON) { gym = studio; discoveryRevision += 1; tab = 0 }
    @Published var cities: [JSON] = []
    @Published var activities: [JSON] = []
    @Published var lessons: [JSON] = []
    @Published var user: JSON = .null
    @Published var bookings: [JSON] = []
    @Published var gyms: [JSON] = []
    @Published var city = "1"
    @Published var activity = ""
    @Published var product = "fitpass"
    @Published var gym: JSON = .null
    @Published var afterHour = 0
    @Published var onlyAvailable = false
    @Published var tab = 0
    @Published var day = Date()
    @Published var loading = false
    @Published var loadingMore = false
    @Published var error: String?
    @Published var hasMore = false
    @Published var restoringSession = true
    @Published var accountLoading = false
    @Published var accountError: String?
    @Published var persistenceWarning: String?
    @Published var reviewRevision = 0
    private var initialized = false
    private var loadedSearchKey = ""
    private var lastLessonsRefresh = Date.distantPast
    private var lastAccountRefresh = Date.distantPast
    private var accountGeneration = UUID()
    private var accountRequest = UUID()
    private var reviewedIDs: Set<String> = []
    private var page = 1
    private var generation = UUID()
    var loggedIn: Bool { !user.id.isEmpty }
    var selectedCity: JSON { cities.first { $0.id == city } ?? .null }
    var timeZone: TimeZone { TimeZone(identifier: selectedCity["timezone_name"].text) ?? TimeZone(identifier: "America/Mexico_City")! }
    func studioInfo(_ gym: JSON) -> JSON {
        guard case .object(var fields) = gyms.first(where: { $0.id == gym.id }), case .object(let supplied) = gym else { return gym }
        for (key, value) in supplied where !value.isNull && value != .string("") { fields[key] = value }
        return .object(fields)
    }
    var searchKey: String { "\(city)|\(activity)|\(product)|\(gym.id)|\(afterHour)|\(day.timeIntervalSince1970)" }
    var visibleLessons: [JSON] {
        lessons.filter { lesson in
            guard onlyAvailable else { return true }
            if case .available = ClassAvailability(schedule: lesson["schedule"]) { return true }
            return false
        }
    }

    func bootstrap() async {
        guard !initialized else { return }
        initialized = true
        defer { restoringSession = false }
        do {
            if let id = try await api.restoreSession() {
                user = .object(["id": .string(id)])
                try await refreshAccount()
            }
        } catch { accountError = error.localizedDescription }
        do {
            cities = try await api.request("api/v3/cities").list.filter { $0["active"].flag }
            activities = try await api.request("api/v3/activities", query: [.init(name: "product", value: "all")]).list
        } catch { if !(error is CancellationError) { self.error = error.localizedDescription } }
    }
    func refreshVisible(force: Bool = false) async {
        guard initialized, !restoringSession else { return }
        if tab == 0 && (force || Date().timeIntervalSince(lastLessonsRefresh) > 60) && !loading {
            await loadLessons()
        }
        if loggedIn && (force || Date().timeIntervalSince(lastAccountRefresh) > 60) {
            try? await refreshAccount()
        }
    }
    func loadLessons(more: Bool = false) async {
        if more && (loading || loadingMore || !hasMore) { return }
        let id: UUID
        if more { id = generation; loadingMore = true }
        else {
            generation = UUID(); id = generation; page = 1; loading = true; loadingMore = false
            if loadedSearchKey != searchKey { lessons = [] }
            error = nil; hasMore = false
        }
        let requestedKey = searchKey
        defer { if id == generation { loading = false; loadingMore = false } }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let dayStart = calendar.startOfDay(for: day)
        let start = calendar.date(byAdding: .hour, value: afterHour, to: dayStart)!
        let end = calendar.date(byAdding: .day, value: 1, to: dayStart)!
        let f = ISO8601DateFormatter()
        var query = [
            URLQueryItem(name: "from_date", value: f.string(from: max(start, Date()))),
            .init(name: "to_date", value: f.string(from: end.addingTimeInterval(-1))),
            .init(name: "city_id[]", value: city),
            .init(name: "latitude", value: selectedCity["latitude"].text.isEmpty ? "19.425305" : selectedCity["latitude"].text),
            .init(name: "longitude", value: selectedCity["longitude"].text.isEmpty ? "-99.194775" : selectedCity["longitude"].text),
            .init(name: "pagination[page]", value: String(page)),
            .init(name: "pagination[count]", value: "30")
        ]
        if !activity.isEmpty { query.append(.init(name: "activities[]", value: activity)) }
        if !gym.id.isEmpty { query.append(.init(name: "gym_id", value: gym.id)) }
        if product == "beauty" { query.append(.init(name: "product", value: "beauty")) }
        do {
            let result = try await api.request("api/v3/lesson_list", query: query)
            guard id == generation else { return }
            guard case .array = result["data"] else { throw APIProblem(message: "No se pudo leer la lista de clases.") }
            let incoming = result["data"].list
            if !more { lessons = [] }
            let existing = Set(lessons.map { $0["schedule"].id })
            lessons += incoming.filter { !existing.contains($0["schedule"].id) }
            hasMore = incoming.count >= 30 && !incoming.allSatisfy { existing.contains($0["schedule"].id) }
            page += 1
            loadedSearchKey = requestedKey; lastLessonsRefresh = Date()
        } catch {
            if id == generation && !(error is CancellationError) && (error as? URLError)?.code != .cancelled {
                self.error = error.localizedDescription
            }
        }
    }
    func loadGyms() async throws {
        if gyms.isEmpty {
            gyms = try await api.request("api/v3/gyms", query: [.init(name: "product", value: "all")]).list.filter { !$0["disabled"].flag }
        }
    }
    func signIn(email: String, password: String) async throws {
        accountGeneration = UUID(); reviewedIDs = []
        do {
            user = try await api.login(email: email, password: password)
            bookings = []; accountError = nil
            if !user["city_id"].text.isEmpty { city = user["city_id"].text }
        } catch { try? await api.clearSession(); user = .null; throw error }
        // A temporary profile/network error must not discard a successful login.
        try? await refreshAccount()
    }
    func refreshAccount() async throws {
        guard loggedIn else { return }
        let owner = accountGeneration, id = user.id, requestedProduct = product
        let request = UUID(); accountRequest = request
        accountLoading = true; accountError = nil
        defer { if accountRequest == request { accountLoading = false } }
        do {
            let profile = try await api.request("api/v3/users/" + id, query: [.init(name: "reservations", value: "cycle")])
            let result = try await api.request("api/v3/users/" + id + "/lessons", query: requestedProduct == "beauty" ? [.init(name: "product", value: "beauty")] : [])
            guard owner == accountGeneration, request == accountRequest, id == user.id, requestedProduct == product else { return }
            guard !profile.id.isEmpty, case .array = result["lessons"] else { throw APIProblem(message: "No se pudo leer tu cuenta. Inténtalo de nuevo.") }
            user = profile; bookings = result["lessons"].list
            lastAccountRefresh = Date()
            persistenceWarning = await api.persistenceWarning
        } catch {
            guard owner == accountGeneration, request == accountRequest else { return }
            if (error as? APIProblem)?.status == 401 {
                user = .null; bookings = []; reviewedIDs = []
                accountError = "Tu sesión venció. Inicia sesión de nuevo."
            } else if !(error is CancellationError) { accountError = error.localizedDescription }
            throw error
        }
    }
    var pendingReviews: [JSON] {
        bookings.filter { ReviewEligibility.canReview($0, cycleStart: apiDate(user["cycle_dates"]["from_date"].text)) && !reviewedIDs.contains($0["schedule"]["reservation"].id) }
    }
    func submitReview(lesson: JSON, grade: Int, comments: String) async throws {
        let id = lesson["schedule"]["reservation"].id
        guard loggedIn, (1...5).contains(grade), pendingReviews.contains(where: { $0["schedule"]["reservation"].id == id }) else {
            throw APIProblem(message: "Esta clase no está disponible para calificar. Actualiza tus reservas.")
        }
        let owner = accountGeneration
        _ = try await api.request("api/v3/reviews", method: "POST", body: .object([
            "grade": .number(Double(grade)), "comments": .string(comments), "reservation_id": .string(id)
        ]))
        guard owner == accountGeneration else { return }
        reviewedIDs.insert(id); reviewRevision += 1
        try? await refreshAccount()
    }
    func signOut() async throws {
        accountGeneration = UUID(); accountRequest = UUID()
        // Local deletion is immediate, even when the network is unavailable.
        try await api.clearSession()
        user = .null; bookings = []; reviewedIDs = []; accountError = nil
        accountLoading = false; persistenceWarning = nil
    }
}
