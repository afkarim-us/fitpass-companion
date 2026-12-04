import SwiftUI
import MapKit

@main struct FPCompanionApp: App {
    @StateObject private var store = Store()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            AppRoot()
            .tint(Brand.blue)
            .environmentObject(store)
            .environment(\.locale, Locale(identifier: "es_MX"))
            .preferredColorScheme(.light)
            .task { await store.bootstrap() }
            .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await store.refreshVisible() } } }
            .onChange(of: store.tab) { _, _ in Task { await store.refreshVisible() } }
        }
    }
}

struct LessonDetail: View {
    @EnvironmentObject var store: Store
    let lesson: JSON
    @State private var busy = false
    @State private var message: String?
    @State private var showConfirmation = false
    @State private var completed = false
    @State private var uncertain = false
    var schedule: JSON { lesson["schedule"] }
    var reservation: JSON { schedule["reservation"] }
    var availability: ClassAvailability { ClassAvailability(schedule: schedule) }
    var studio: JSON { store.studioInfo(lesson["gym"]) }
    var hasStarted: Bool { (apiDate(schedule["lesson_time"].text) ?? .distantPast) <= Date() }
    var hasReservation: Bool { !reservation.id.isEmpty && reservation["status"].text != "cancelled" }
    var deadline: Date? {
        guard let hours = schedule["hours_to_cancel"].double, hours.isFinite, hours >= 0 else { return nil }
        return apiDate(schedule["lesson_time"].text)?.addingTimeInterval(-hours * 3600)
    }
    var cancellationText: String {
        guard let deadline else { return "El plazo de cancelación no está disponible. Consulta las condiciones de la clase en Fitpass." }
        let f = DateFormatter(); f.locale = Locale(identifier: "es_MX"); f.dateStyle = .medium; f.timeStyle = .short; f.timeZone = store.timeZone
        return "Cancelación hasta: \(f.string(from: deadline)) (\(store.timeZone.identifier))."
    }
    var body: some View {
        List {
            Section { LessonRow(lesson: lesson, timeZone: store.timeZone, showsAvailability: !hasStarted) }
            if !lesson["description"].text.isEmpty {
                Section("Acerca de la clase") { Text(lesson["description"].text) }
            }
            if !lesson["equipment"].text.isEmpty {
                Section("Qué llevar") { Text(lesson["equipment"].text) }
            }
            Section("Studio") {
                NavigationLink(studio.name) { StudioDetail(gym: studio) }
                StudioAddressActions(gym: studio)
                if !schedule["instructor"].name.isEmpty { LabeledContent("Instructor", value: schedule["instructor"].name) }
                if !hasStarted { LabeledContent("Disponibilidad", value: availability.label) }
            }
            if !hasStarted { Section("Reserva") {
                Text(cancellationText).font(.subheadline)
                if let deadline, deadline <= Date() { Text("El plazo de cancelación ya terminó.").foregroundStyle(.orange) }
                if !store.loggedIn { Text("Inicia sesión en Cuenta para reservar.").foregroundStyle(.secondary) }
                else if hasStarted { Text("Esta clase ya comenzó.").foregroundStyle(.secondary) }
                else if !hasReservation && availability == .full { Text("Esta clase está agotada. Busca otro horario en el mismo studio.").foregroundStyle(.secondary) }
                else if !completed && !uncertain {
                    if hasReservation {
                        Button("Cancelar esta reserva", role: .destructive) { showConfirmation = true }.disabled(busy)
                    } else {
                        Button { showConfirmation = true } label: {
                            Text("Reservar clase").font(.headline).frame(maxWidth: .infinity).frame(minHeight: 44)
                        }.buttonStyle(.borderedProminent).tint(Brand.blue).disabled(busy)
                    }
                }
                if busy { ProgressView("Procesando…") }
                if let message { Text(message).font(.subheadline) }
            } }
            if availability == .full && !hasReservation && !hasStarted {
                AlternativeTimes(lesson: lesson)
            }
        }
        .scrollContentBackground(.hidden).background(Brand.background)
        .navigationTitle("Detalle de clase").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task(id: lesson["gym"].id) {
            if StudioPlace(gym: studio).address.isEmpty { try? await store.loadGyms() }
        }
        .confirmationDialog(hasReservation ? "¿Cancelar esta reserva?" : "¿Confirmar reserva?", isPresented: $showConfirmation, titleVisibility: .visible) {
            Button(hasReservation ? "Cancelar reserva" : "Confirmar reserva", role: hasReservation ? .destructive : nil) {
                Task { await submit() }
            }
            Button("Volver", role: .cancel) {}
        } message: {
            Text(cancellationText + (hasReservation ? " Se aplican las condiciones de tu membresía." : " Si no asistes, pueden aplicarse cargos según tu membresía. Las clases extra de pago no se compran desde esta versión."))
        }
    }
    private func submit() async {
        guard !busy, !completed, !uncertain, store.loggedIn else { return }
        guard !hasStarted, hasReservation || availability != .full else {
            message = "Esta clase ya comenzó o no tiene lugares disponibles."; return
        }
        guard !lesson["gym"].id.isEmpty, !lesson.id.isEmpty, !schedule.id.isEmpty else {
            message = "Faltan datos de la clase. Actualiza la búsqueda."; return
        }
        busy = true; message = nil
        defer { busy = false }
        let path = "api/v3/gyms/\(lesson["gym"].id)/lessons/\(lesson.id)/schedules/\(schedule.id)/reservations"
        do {
            if hasReservation {
                _ = try await store.api.request(path + "/" + reservation.id, method: "DELETE")
            } else {
                _ = try await store.api.request(path, query: [.init(name: "user_id", value: store.user.id)], method: "POST", body: .object([:]))
            }
            completed = true
            message = hasReservation ? "Reserva cancelada." : "Reserva confirmada. Revísala en Mis clases."
            try? await store.refreshAccount()
            await store.loadLessons()
        } catch let error as APIProblem where error.status != nil && error.status! < 500 { message = error.localizedDescription }
        catch {
            // A timeout after sending a mutation is not evidence that it failed.
            uncertain = true
            message = "No se pudo confirmar el resultado. Actualiza Mis clases antes de volver a intentarlo."
        }
    }
}

struct AlternativeTimes: View {
    @EnvironmentObject var store: Store
    let lesson: JSON
    @State private var alternatives: [JSON] = []
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        Section("Otros horarios en este studio") {
            if loading { ProgressView("Buscando lugares…") }
            if let error { Text(error).foregroundStyle(.secondary) }
            ForEach(alternatives.indices, id: \.self) { i in
                NavigationLink {
                    LessonDetail(lesson: alternatives[i])
                } label: {
                    LessonRow(lesson: alternatives[i], timeZone: store.timeZone)
                }
            }
            if !loading && error == nil && alternatives.isEmpty {
                Text("No encontramos otro horario disponible ese día para esta clase.")
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: lesson["schedule"].id) { await load() }
    }

    private func load() async {
        guard let date = apiDate(lesson["schedule"]["lesson_time"].text), !lesson["gym"].id.isEmpty else { return }
        loading = true; error = nil; alternatives = []
        defer { loading = false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: lesson["gym"]["city"]["timezone_name"].text) ?? store.timeZone
        let start = max(calendar.startOfDay(for: date), Date())
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date))!
        let formatter = ISO8601DateFormatter()
        do {
            let response = try await store.api.request("api/v3/lesson_list", query: [
                .init(name: "from_date", value: formatter.string(from: start)),
                .init(name: "to_date", value: formatter.string(from: end.addingTimeInterval(-1))),
                .init(name: "gym_id", value: lesson["gym"].id),
                .init(name: "pagination[page]", value: "1"),
                .init(name: "pagination[count]", value: "100")
            ] + (store.product == "beauty" ? [.init(name: "product", value: "beauty")] : []))
            guard case .array = response["data"] else { throw APIProblem(message: "No se pudieron leer los horarios.") }
            alternatives = response["data"].list.filter { item in
                guard item.id == lesson.id, item["schedule"].id != lesson["schedule"].id else { return false }
                if case .available = ClassAvailability(schedule: item["schedule"]) { return true }
                return false
            }.sorted { $0["schedule"]["lesson_time"].text < $1["schedule"]["lesson_time"].text }
        } catch {
            if !(error is CancellationError) { self.error = error.localizedDescription }
        }
    }
}

struct StudiosView: View {
    @EnvironmentObject var store: Store
    @State private var search = ""
    @State private var error: String?
    @State private var loading = false
    var filtered: [JSON] {
        store.gyms.filter {
            $0["city"].id == store.city &&
            (store.product == "beauty" ? $0["gym_type"].text == "beauty" : $0["gym_type"].text != "beauty") &&
            (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Text("\(store.selectedCity.name) · \(filtered.count) studios").foregroundStyle(.secondary)
                if loading { ProgressView("Cargando studios…") }
                if let error { Text(error).foregroundStyle(.red); Button("Reintentar") { Task { await load() } } }
                ForEach(filtered, id: \.id) { gym in
                    NavigationLink { StudioDetail(gym: gym) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(gym.name).font(.headline)
                            Text(StudioPlace(gym: gym).address).font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 4)
                    }
                }
                if !loading && error == nil && filtered.isEmpty { Text("No hay studios con estos filtros.") }
            }
            .navigationTitle("Studios").searchable(text: $search, prompt: "Nombre del studio")
            .task { await load() }
        }
    }
    func load() async { loading = true; error = nil; defer { loading = false }; do { try await store.loadGyms() } catch { self.error = error.localizedDescription } }
}

struct StudioDetail: View {
    @EnvironmentObject var store: Store
    let gym: JSON
    @State private var detail: JSON = .null
    @State private var error: String?
    var value: JSON { detail.isNull ? gym : detail }
    var coordinate: CLLocationCoordinate2D? {
        studioCoordinate(value) ?? studioCoordinate(gym)
    }
    var body: some View {
        List {
            Section {
                Text(value.name).font(.title2.bold())
                StudioAddressActions(gym: value)
                if value["pro"].flag { Text("Fitpass PRO").foregroundStyle(Brand.blue) }
            }
            if let coordinate {
                Map(initialPosition: .region(.init(center: coordinate, span: .init(latitudeDelta: 0.012, longitudeDelta: 0.012)))) {
                    Marker(value.name, coordinate: coordinate)
                }.frame(height: 210).listRowInsets(EdgeInsets())
            }
            Section {
                Button("Ver clases en este studio") { store.showClasses(at: value) }
            }
            if !value["description"].text.isEmpty { Section("Acerca del studio") { Text(value["description"].text) } }
            if !value["notes"].text.isEmpty { Section("Información") { Text(value["notes"].text) } }
            if !value["services"].list.isEmpty {
                Section("Servicios") { Text(value["services"].list.map(\.name).joined(separator: " · ")) }
            }
            if let error { Text(error).foregroundStyle(.secondary) }
        }.scrollContentBackground(.hidden).background(Brand.background).navigationTitle("Studio").navigationBarTitleDisplayMode(.inline)
            .task { do { detail = try await store.api.request("api/v3/gyms/" + gym.id) } catch { self.error = error.localizedDescription } }
    }
}

struct BookingsView: View {
    @EnvironmentObject var store: Store
    @State private var section = 0
    @State private var onlyPending = false
    @State private var reviewLesson: JSON?
    var shown: [JSON] {
        if section == 1 && onlyPending { return store.pendingReviews }
        return store.bookings.filter {
            let upcoming = (apiDate($0["schedule"]["lesson_time"].text) ?? .distantPast) >= Date()
            return section == 0 ? upcoming && $0["schedule"]["reservation"]["status"].text != "cancelled" : !upcoming
        }.sorted {
            let a = $0["schedule"]["lesson_time"].text, b = $1["schedule"]["lesson_time"].text
            return section == 0 ? a < b : a > b
        }
    }
    var body: some View {
        NavigationStack {
            List {
                if store.restoringSession { ProgressView("Recuperando tu sesión…") }
                else if !store.loggedIn {
                    ContentUnavailableView("Tus clases", systemImage: "calendar", description: Text("Inicia sesión en Cuenta para ver tus reservas."))
                    Button("Ir a Cuenta") { store.tab = 2 }
                } else {
                    Picker("Tus clases", selection: $section) {
                        Text("Próximas").tag(0); Text("Pasadas").tag(1)
                    }.pickerStyle(.segmented).listRowInsets(EdgeInsets())
                    if store.accountLoading { ProgressView("Actualizando tus clases…") }
                    if let error = store.accountError {
                        Text(error).foregroundStyle(.red)
                        Button("Reintentar") { Task { try? await store.refreshAccount() } }
                    }
                    if section == 0 && !store.pendingReviews.isEmpty {
                        Button { section = 1; onlyPending = true } label: {
                            Label("Por calificar: \(store.pendingReviews.count)", systemImage: "star.bubble")
                        }
                    }
                    if section == 1 {
                        Toggle("Solo por calificar (\(store.pendingReviews.count))", isOn: $onlyPending)
                            .font(.subheadline)
                    }
                    Section(section == 0 ? "Tus próximas clases" : onlyPending ? "Por calificar" : "Clases pasadas") {
                    ForEach(shown, id: \.self) { lesson in
                        VStack(alignment: .leading, spacing: 12) {
                            NavigationLink { LessonDetail(lesson: lesson) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(lesson.name).font(.headline)
                                    if let date = apiDate(lesson["schedule"]["lesson_time"].text) {
                                        Text(date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()).font(.subheadline).foregroundStyle(Brand.ink).environment(\.timeZone, store.timeZone)
                                    }
                                    Text(lesson["gym"].name).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            StudioAddressActions(gym: store.studioInfo(lesson["gym"]))
                            if store.pendingReviews.contains(where: { $0["schedule"]["reservation"].id == lesson["schedule"]["reservation"].id }) {
                                Button { reviewLesson = lesson } label: { Label("Calificar clase", systemImage: "star") }
                                    .buttonStyle(.bordered).accessibilityLabel("Calificar " + lesson.name)
                            } else {
                                Text(status(lesson)).font(.caption).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 6)
                    }
                    if !store.accountLoading && shown.isEmpty && store.accountError == nil {
                        ContentUnavailableView(section == 1 && onlyPending ? "Todo al día" : section == 0 ? "Tu próxima clase te espera" : "Sin clases anteriores", systemImage: section == 1 && onlyPending ? "star.circle" : "calendar", description: Text(section == 1 && onlyPending ? "Aquí aparecerán las clases que Fitpass marque como asistidas y pendientes de calificar." : "Mostramos las reservas que devuelve Fitpass para tu cuenta."))
                    }
                    }
                    if section == 1 { Text("El historial disponible depende del ciclo que devuelve Fitpass.").font(.footnote).foregroundStyle(.secondary) }
                }
            }.navigationTitle("Mis clases").scrollContentBackground(.hidden).background(Brand.background)
                .refreshable { try? await store.refreshAccount() }
                .task(id: store.user.id + store.product) {
                    try? await store.refreshAccount()
                    if store.loggedIn && store.bookings.contains(where: { StudioPlace(gym: $0["gym"]).address.isEmpty }) {
                        try? await store.loadGyms()
                    }
                }
                .sheet(isPresented: Binding(get: { reviewLesson != nil }, set: { if !$0 { reviewLesson = nil } })) {
                    if let lesson = reviewLesson { ReviewSheet(lesson: lesson) }
                }
        }
    }
    private func status(_ lesson: JSON) -> String {
        let reservation = lesson["schedule"]["reservation"]
        if !reservation["review"].isNull && reservation["review"] != .bool(false) { return "Calificada" }
        switch reservation["status"].text {
        case "attended": return "Asististe"
        case "cancelled": return "Cancelada"
        case "reserved", "active": return "Reservada"
        default: return "Consulta el detalle de tu reserva"
        }
    }
}

struct AccountView: View {
    @EnvironmentObject var store: Store
    private var membershipLabel: String {
        switch store.user["subscription"]["status"].text.lowercased() {
        case "active": return "Activa"
        case "inactive": return "Inactiva"
        case "paused": return "Pausada"
        case "cancelled", "canceled": return "Cancelada"
        case "expired": return "Vencida"
        case "pending": return "Pendiente"
        case "": return "No disponible"
        default: return store.user["subscription"]["status"].text
        }
    }
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            if !store.loggedIn && !store.restoringSession {
                FriendlySignInView()
            } else {
                Form {
                    if store.restoringSession { ProgressView("Recuperando tu sesión…") }
                    else {
                        Section {
                            VStack(alignment: .leading, spacing: 18) {
                                HStack(alignment: .top, spacing: 14) {
                                    Text(String(store.user.name.prefix(1)).uppercased())
                                        .font(.title2.bold()).foregroundStyle(.white)
                                        .frame(width: 52, height: 52)
                                        .background(Brand.blue, in: RoundedRectangle(cornerRadius: 17))
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text((store.user.name + " " + store.user["lastname"].text).trimmingCharacters(in: .whitespaces))
                                            .font(.title3.bold()).foregroundStyle(Brand.ink)
                                        Text(store.user["email"].text).font(.subheadline).foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                                Divider()
                                VStack(alignment: .leading, spacing: 9) {
                                    Text("TU MEMBRESÍA").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(.secondary)
                                    Text(store.user["plan_type"].text.isEmpty ? "Tu plan Fitpass" : store.user["plan_type"].text)
                                        .font(.headline).foregroundStyle(Brand.ink)
                                    Text(membershipLabel).font(.caption.weight(.semibold))
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .foregroundStyle(Brand.blue).background(Brand.softBlue, in: Capsule())
                                }
                            }.padding(.vertical, 10)
                        }
                        Section {
                            Button("Cerrar sesión", role: .destructive) {
                                Task { busy = true; do { try await store.signOut() } catch { self.error = error.localizedDescription }; busy = false }
                            }.disabled(busy)
                        }
                    }
                    if busy || store.accountLoading { ProgressView("Conectando…") }
                    if let message = store.accountError { Text(message).foregroundStyle(.secondary) }
                    if let message = store.persistenceWarning { Text(message).foregroundStyle(.red) }
                    if let error { Text(error).foregroundStyle(.red) }
                    Section("Acerca de esta versión") {
                        Text("Cliente personal en desarrollo. Reservas, cancelaciones y calificaciones aún pendientes de validación completa en una cuenta real.").font(.footnote)
                        Text("Pagos, cambios de membresía y notificaciones aún no están implementados.").font(.footnote).foregroundStyle(.secondary)
                    }
                }.navigationTitle("Cuenta").navigationBarTitleDisplayMode(.inline)
                    .contentMargins(.top, 16, for: .scrollContent)
                    .scrollContentBackground(.hidden).background(Brand.background)
                    .refreshable { try? await store.refreshAccount() }
                    .task { await store.refreshVisible() }
            }
        }
    }
}
