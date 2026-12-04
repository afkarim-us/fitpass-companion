import SwiftUI

enum Brand {
    static let blue = Color(red: 36/255, green: 87/255, blue: 214/255)
    static let ink = Color(red: 23/255, green: 32/255, blue: 51/255)
    static let background = Color(red: 247/255, green: 248/255, blue: 252/255)
    static let softBlue = Color(red: 234/255, green: 240/255, blue: 255/255)
}

struct ChoiceChip: View {
    let title: String
    var selected = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 17).frame(minHeight: 44)
                .background(selected ? Brand.blue : Color.white, in: Capsule())
                .foregroundStyle(selected ? Color.white : Brand.ink)
                .overlay(Capsule().strokeBorder(selected ? Color.clear : Color.black.opacity(0.08)))
        }.buttonStyle(.plain)
    }
}

struct ExploreView: View {
    @EnvironmentObject var store: Store
    @State private var showStudios = false
    @State private var showCalendar = false
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = store.timeZone; return value
    }
    private var dayLabel: String {
        if calendar.isDateInToday(store.day) { return "Hoy" }
        if calendar.isDateInTomorrow(store.day) { return "Mañana" }
        return store.day.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "es_MX")))
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Menu {
                            Picker("Ciudad", selection: $store.city) {
                                ForEach(store.cities, id: \.id) { Text($0.name).tag($0.id) }
                            }
                        } label: {
                            Label(store.selectedCity.name.isEmpty ? "CDMX" : store.selectedCity.name, systemImage: "location")
                                .font(.subheadline.weight(.semibold))
                        }
                        Spacer()
                        Menu {
                            Picker("Tipo de actividad", selection: $store.product) {
                                Text("Fitness").tag("fitpass"); Text("Beauty").tag("beauty")
                            }
                        } label: { Text(store.product == "beauty" ? "Beauty ⌄" : "Fitness ⌄").font(.subheadline.weight(.semibold)) }
                    }
                    Text("¿Cómo te mueves hoy?").font(.system(size: 31, weight: .bold)).tracking(-0.8)
                    Button { showStudios = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "magnifyingglass")
                            Text(store.gym.isNull ? "Busca tu studio" : store.gym.name).lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.bold))
                        }.foregroundStyle(Brand.ink).padding(17).background(.white, in: RoundedRectangle(cornerRadius: 16))
                    }.buttonStyle(.plain).accessibilityLabel("Buscar studio")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(0..<5, id: \.self) { offset in
                                let date = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: Date()))!
                                ChoiceChip(title: offset == 0 ? "Hoy" : offset == 1 ? "Mañana" : date.formatted(.dateTime.weekday(.abbreviated).day().locale(Locale(identifier: "es_MX"))), selected: calendar.isDate(date, inSameDayAs: store.day)) { store.day = date }
                            }
                            ChoiceChip(title: "Calendario", selected: calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: store.day).day ?? 0 >= 5) { showCalendar = true }
                        }
                    }
                    HStack(spacing: 8) {
                        ChoiceChip(title: "Todas", selected: store.activity.isEmpty) { store.activity = "" }
                        Menu {
                            Picker("Actividad", selection: $store.activity) {
                                Text("Todas").tag("")
                                ForEach(store.activities, id: \.id) { Text($0.name).tag($0.id) }
                            }
                        } label: {
                            Label(store.activities.first { $0.id == store.activity }?.name ?? "Actividad", systemImage: "slider.horizontal.3")
                                .font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(minHeight: 44)
                                .background(store.activity.isEmpty ? Color.white : Brand.softBlue, in: Capsule())
                        }
                        Spacer(minLength: 0)
                    }
                    HStack {
                        Menu {
                            Picker("Desde", selection: $store.afterHour) {
                                Text("Todo el día").tag(0)
                                ForEach(5..<24, id: \.self) { hour in Text(String(format: "%02d:00", hour)).tag(hour) }
                            }
                        } label: {
                            Label(store.afterHour == 0 ? "Cualquier hora" : String(format: "Desde %02d:00", store.afterHour), systemImage: "clock")
                                .font(.caption.weight(.semibold)).frame(minHeight: 44)
                        }
                        Spacer()
                        Toggle("Con lugar", isOn: $store.onlyAvailable).font(.caption.weight(.semibold)).fixedSize()
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text(store.gym.isNull ? "Clases para ti" : "Horarios del studio").font(.title2.bold())
                        Spacer()
                        Text(dayLabel).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if !store.gym.isNull {
                        Button { store.gym = .null } label: { Label("Quitar filtro de studio", systemImage: "xmark.circle.fill").font(.caption) }
                    }
                    if store.loading || store.restoringSession { ProgressView("Buscando clases…").frame(maxWidth: .infinity).padding(24) }
                    if let error = store.error {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(error).font(.subheadline).foregroundStyle(.red)
                            Button("Reintentar") { Task { await store.loadLessons() } }.buttonStyle(.borderedProminent)
                        }
                    }
                    LazyVStack(spacing: 12) {
                        ForEach(store.visibleLessons, id: \.self) { lesson in
                            NavigationLink { LessonDetail(lesson: lesson) } label: {
                                HStack(spacing: 12) {
                                    LessonRow(lesson: lesson, timeZone: store.timeZone)
                                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                                }.padding(18).background(.white, in: RoundedRectangle(cornerRadius: 18))
                            }.buttonStyle(.plain)
                        }
                        if !store.loading && !store.restoringSession && store.error == nil && store.visibleLessons.isEmpty {
                            ContentUnavailableView("Prueba otro horario", systemImage: "calendar.badge.magnifyingglass", description: Text("Cambia la fecha, la actividad o el studio para encontrar tu próxima clase."))
                        }
                        if store.hasMore {
                            if store.error == nil {
                                ProgressView("Cargando más clases…").padding()
                                    .task(id: store.lessons.count) { await store.loadLessons(more: true) }
                            }
                        }
                    }
                    Text("Horarios en \(store.selectedCity.name.isEmpty ? "CDMX" : store.selectedCity.name). El cupo se confirma al reservar.").font(.caption).foregroundStyle(.secondary)
                }.padding(24)
            }.background(Brand.background).foregroundStyle(Brand.ink)
                .navigationBarHidden(true)
                .refreshable { await store.loadLessons() }
                .task(id: store.searchKey + "|" + String(store.restoringSession)) {
                    guard !store.restoringSession else { return }
                    await store.loadLessons()
                }
                .onChange(of: store.city) { _, _ in store.gym = .null }
                .onChange(of: store.product) { _, _ in store.gym = .null; store.activity = "" }
                .sheet(isPresented: $showStudios) { StudioPicker() }
                .sheet(isPresented: $showCalendar) {
                    NavigationStack {
                        DatePicker("Fecha", selection: $store.day, in: calendar.startOfDay(for: Date())...calendar.date(byAdding: .day, value: 14, to: Date())!, displayedComponents: .date)
                            .datePickerStyle(.graphical).padding().navigationTitle("Elige un día").navigationBarTitleDisplayMode(.inline)
                            .toolbar { Button("Listo") { showCalendar = false } }
                    }.presentationDetents([.large])
                }
        }
    }
}

struct StudioPicker: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var search = ""
    @State private var loading = false
    @State private var error: String?
    var matches: [JSON] {
        store.gyms.filter {
            $0["city"].id == store.city && (store.product == "beauty" ? $0["gym_type"].text == "beauty" : $0["gym_type"].text != "beauty") &&
            (search.isEmpty || $0.name.localizedStandardContains(search))
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Button("Todos los studios") { store.gym = .null; dismiss() }
                if loading { ProgressView("Cargando studios…") }
                if let error { Text(error).foregroundStyle(.red) }
                ForEach(matches, id: \.id) { gym in
                    Button { store.gym = gym; dismiss() } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(gym.name).font(.headline).foregroundStyle(Brand.ink)
                            Text(StudioPlace(gym: gym).address).font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 6)
                    }
                }
            }.searchable(text: $search, prompt: "Commando Condesa, Síclo…")
                .navigationTitle("Busca tu studio").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Cerrar") { dismiss() } }
                .task {
                    loading = true; defer { loading = false }
                    do { try await store.loadGyms() } catch { self.error = error.localizedDescription }
                }
        }
    }
}

struct LessonRow: View {
    let lesson: JSON
    let timeZone: TimeZone
    var showsAvailability = true
    var availability: ClassAvailability { ClassAvailability(schedule: lesson["schedule"]) }
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                if let date = apiDate(lesson["schedule"]["lesson_time"].text) {
                    Text(classTime(date, timeZone: timeZone)).font(.title3.weight(.bold)).foregroundStyle(Brand.ink)
                    Text(date, format: .dateTime.day().month(.abbreviated)).font(.caption2).foregroundStyle(.secondary).environment(\.timeZone, timeZone)
                }
                Text("\(lesson["schedule"]["length"].text) min").font(.caption).foregroundStyle(.secondary)
            }.frame(minWidth: 57, alignment: .leading)
            VStack(alignment: .leading, spacing: 7) {
                Text(lesson.name).font(.headline).foregroundStyle(Brand.ink)
                Text(lesson["gym"].name).font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 7) {
                    if showsAvailability { Text(availability.label).font(.caption.weight(.semibold))
                        .foregroundStyle(availability == .full ? Color.secondary : Brand.blue)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(availability == .full ? Color.gray.opacity(0.1) : Brand.softBlue, in: Capsule()) }
                    if lesson["gym"]["pro"].flag { Text("PRO").font(.caption2.bold()).foregroundStyle(.secondary) }
                }
                let status = lesson["schedule"]["reservation"]["status"].text
                if !status.isEmpty { Text(status == "reserved" ? "Reservada" : status == "attended" ? "Asistida" : status == "cancelled" ? "Cancelada" : status).font(.caption).foregroundStyle(Brand.blue) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 4)
    }
}
