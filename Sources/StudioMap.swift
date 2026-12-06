import SwiftUI
import MapKit

func studioCoordinate(_ gym: JSON) -> CLLocationCoordinate2D? {
    guard let lat = gym["latitude"].double, let lon = gym["longitude"].double,
          lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180,
          lat != 0 || lon != 0 else { return nil }
    return CLLocationCoordinate2D(latitude: lat, longitude: lon)
}

struct StudioFilters: Equatable {
    var category = ""
    var neighborhood = ""
    var membership = 0
    var showers = false
    var count: Int { [!category.isEmpty, !neighborhood.isEmpty, membership != 0, showers].filter { $0 }.count }
    func matches(_ gym: JSON, search: String) -> Bool {
        guard !gym["virtual"].flag, !gym["disabled"].flag else { return false }
        if !category.isEmpty && !gym["categories"].list.contains(where: { $0.id == category }) { return false }
        if !neighborhood.isEmpty && gym["suburb"].text != neighborhood { return false }
        if membership == 1 && gym["pro"].flag { return false }
        if membership == 2 && !gym["pro"].flag { return false }
        if showers && !gym["services"].list.contains(where: { $0.name.localizedStandardContains("regadera") }) { return false }
        return search.isEmpty || [gym.name, StudioPlace(gym: gym).street, gym["suburb"].text].contains { $0.localizedStandardContains(search) }
    }
}

struct StudioMapView: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @StateObject private var location = LocationService()
    @State private var visible = false
    @State private var search = ""
    @State private var selection: String?
    @State private var showList = false
    @State private var showFilters = false
    @State private var filters = StudioFilters()
    @State private var loading = false
    @State private var error: String?
    @State private var clusterIDs: [String] = []
    @State private var centerRevision = 0
    var cityStudios: [JSON] {
        store.gyms.filter {
            $0["city"].id == store.city && !($0["disabled"].flag || $0["virtual"].flag) &&
            (store.product == "beauty" ? $0["gym_type"].text == "beauty" : $0["gym_type"].text != "beauty")
        }
    }
    var studios: [JSON] { cityStudios.filter { filters.matches($0, search: search) } }
    var mapped: [JSON] { studios.filter { studioCoordinate($0) != nil } }
    var clusterStudios: [JSON] { clusterIDs.compactMap { id in mapped.first { $0.id == id } } }
    var selected: JSON? { studios.first { $0.id == selection } }
    var categories: [JSON] {
        var seen: Set<String> = []
        return cityStudios.flatMap { $0["categories"].list }.filter { seen.insert($0.id).inserted }.sorted { $0.name < $1.name }
    }
    var neighborhoods: [String] { Array(Set(cityStudios.map { $0["suburb"].text }.filter { !$0.isEmpty })).sorted() }
    var filterKey: String { "\(store.city)|\(store.product)|\(search)|\(filters.category)|\(filters.neighborhood)|\(filters.membership)|\(filters.showers)" }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                if loading { ProgressView("Buscando studios…").padding(12) }
                if let error {
                    HStack { Text(error).font(.footnote); Button("Reintentar") { Task { await load() } } }.padding()
                }
                if showList {
                    List {
                        ForEach(studios, id: \.id) { gym in
                            NavigationLink { StudioDetail(gym: gym) } label: { studioLabel(gym) }
                        }
                    }.scrollContentBackground(.hidden)
                } else {
                    ClusteredStudioMap(studios: mapped,
                        center: studioCoordinate(store.selectedCity) ?? .init(latitude: 19.425305, longitude: -99.194775),
                        cameraKey: filterKey + "|\(centerRevision)",
                        fitResults: centerRevision > 0 || !search.isEmpty || filters.count > 0,
                        showsUserLocation: location.authorized && visible && scenePhase == .active && store.tab == 3,
                        userCoordinate: location.location?.coordinate,
                        locationRevision: location.focusRevision,
                        selectedStudio: selected,
                        onSelect: { id in
                            if !clusterIDs.contains(id) { clusterIDs = [] }
                            selection = id
                        },
                        expandedStudioIDs: Set(clusterIDs),
                        onCluster: { ids in clusterIDs = ids; selection = ids.first })
                        .overlay(alignment: .topTrailing) {
                            VStack(spacing: 10) {
                                Button { location.centerOnMe() } label: {
                                    Group {
                                        if location.locating { ProgressView() }
                                        else { Image(systemName: "location.fill").font(.title3) }
                                    }.frame(width: 44, height: 44).background(.white, in: Circle()).shadow(color: .black.opacity(0.08), radius: 5)
                                }.accessibilityLabel("Mi ubicación").disabled(location.locating)
                                Button { centerRevision += 1 } label: { Image(systemName: "scope").font(.title3).frame(width: 44, height: 44).background(.white, in: Circle()).shadow(color: .black.opacity(0.08), radius: 5) }
                                    .accessibilityLabel("Centrar resultados")
                            }.padding(14)
                        }
                        .overlay(alignment: .bottom) { mapFooter }
                }
                if !loading && error == nil && studios.isEmpty {
                    VStack(spacing: 8) {
                        Text("Prueba otra zona o actividad").font(.headline)
                        Button("Limpiar filtros") { filters = StudioFilters(); search = "" }
                    }.padding()
                }
            }.background(Brand.background)
                .navigationBarHidden(true)
                .task { await load() }
                .onAppear { visible = true; updateLocationActivity() }
                .onDisappear { visible = false; location.setActive(false) }
                .onChange(of: scenePhase) { _, _ in updateLocationActivity() }
                .onChange(of: store.tab) { _, _ in updateLocationActivity() }
                .onChange(of: filterKey) { _, _ in selection = nil; clusterIDs = []; centerRevision = 0 }
                .onChange(of: mapped.map(\.id)) { _, ids in
                    clusterIDs.removeAll { !ids.contains($0) }
                    if let id = selection, !ids.contains(id) { selection = clusterIDs.first }
                }
                .onChange(of: store.city) { _, _ in filters = StudioFilters() }
                .onChange(of: store.product) { _, _ in filters.category = "" }
                .sheet(isPresented: $showFilters) { filterSheet }
        }
    }
    private var header: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Encuentra tu studio").font(.title2.bold()).foregroundStyle(Brand.ink)
                    Menu {
                        Picker("Ciudad", selection: $store.city) { ForEach(store.cities, id: \.id) { Text($0.name).tag($0.id) } }
                    } label: { Label(store.selectedCity.name.isEmpty ? "CDMX" : store.selectedCity.name, systemImage: "location").font(.subheadline) }
                }
                Spacer()
                Button { showList.toggle(); clusterIDs = []; selection = nil } label: { Label(showList ? "Mapa" : "Lista", systemImage: showList ? "map" : "list.bullet").font(.subheadline.bold()).padding(12).background(.white, in: Capsule()) }
            }
            HStack(spacing: 10) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Studio, colonia o dirección", text: $search).autocorrectionDisabled().submitLabel(.search)
                    if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.accessibilityLabel("Borrar búsqueda") }
                }.padding(13).background(.white, in: RoundedRectangle(cornerRadius: 14))
                Button { showFilters = true } label: {
                    Image(systemName: "slider.horizontal.3").font(.title3).frame(width: 48, height: 48)
                        .background(filters.count > 0 ? Brand.blue : Color.white, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(filters.count > 0 ? Color.white : Brand.blue)
                        .overlay(alignment: .topTrailing) { if filters.count > 0 { Text("\(filters.count)").font(.caption2.bold()).padding(4).background(Brand.ink, in: Circle()).foregroundStyle(.white) } }
                }.accessibilityLabel("Filtros, \(filters.count) activos")
            }
            if let message = location.message {
                HStack(alignment: .top) {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                    if location.needsSettings {
                        Button("Ajustes") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.font(.caption.bold())
                    }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ChoiceChip(title: "Fitness", selected: store.product != "beauty") { store.product = "fitpass" }
                    ChoiceChip(title: "Beauty", selected: store.product == "beauty") { store.product = "beauty" }
                    if filters.count > 0 { ChoiceChip(title: "Limpiar · \(filters.count)") { filters = StudioFilters() } }
                }
            }
        }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 14)
    }
    @ViewBuilder private var mapFooter: some View {
        if !clusterStudios.isEmpty {
            VStack(spacing: 0) {
                HStack {
                    Text("\(clusterStudios.count) studios en este grupo").font(.subheadline.bold())
                    Spacer()
                    Button { clusterIDs = []; selection = nil } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                    }.accessibilityLabel("Cerrar grupo")
                }.padding(.horizontal, 18)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 0) {
                        ForEach(clusterStudios, id: \.id) { gym in
                            studioCard(gym).containerRelativeFrame(.horizontal).id(gym.id)
                        }
                    }.scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $selection)
                .frame(height: 184)
                Text("Desliza para ver cada studio · \(clusterIndex) de \(clusterStudios.count)")
                    .font(.caption).foregroundStyle(.secondary).padding(.bottom, 10)
            }.background(.white, in: RoundedRectangle(cornerRadius: 22))
                .shadow(color: .black.opacity(0.08), radius: 12).padding(12)
        } else if let gym = selected {
            studioCard(gym, canClose: true)
                .background(.white, in: RoundedRectangle(cornerRadius: 22))
                .shadow(color: .black.opacity(0.08), radius: 12).padding(12)
        } else if !loading && !mapped.isEmpty {
            HStack {
                Image(systemName: "square.stack.3d.up").foregroundStyle(Brand.blue)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(mapped.count) \(mapped.count == 1 ? "studio" : "studios") en esta búsqueda").font(.subheadline.bold())
                    Text("Toca un grupo para ver sus studios").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(16).background(.white, in: RoundedRectangle(cornerRadius: 18)).shadow(color: .black.opacity(0.06), radius: 8).padding(16)
        }
    }
    private var clusterIndex: Int { (clusterStudios.firstIndex { $0.id == selection } ?? 0) + 1 }
    private func studioCard(_ gym: JSON, canClose: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(gym.name).font(.headline).foregroundStyle(Brand.ink).lineLimit(2)
                    Text(StudioPlace(gym: gym).address).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 4)
                if canClose {
                    Button { selection = nil } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                        .accessibilityLabel("Cerrar studio")
                }
            }
            if let current = location.location, LocationService.isRecent(current), let coordinate = studioCoordinate(gym) {
                let meters = current.distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
                Text("Aprox. \(meters < 1000 ? String(format: "%.0f m", (meters / 50).rounded() * 50) : String(format: "%.1f km", meters / 1000)) en línea recta\(location.approximate ? " · ubicación aproximada" : "")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Ver clases") { store.showClasses(at: gym) }.buttonStyle(.borderedProminent)
                NavigationLink("Detalles") { StudioDetail(gym: gym) }.buttonStyle(.bordered)
                if gym["pro"].flag { Text("PRO").font(.caption.bold()).foregroundStyle(Brand.blue) }
            }.controlSize(.regular)
        }.padding(.horizontal, 18).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var filterSheet: some View {
        NavigationStack {
            Form {
                Section("Actividad y zona") {
                    Picker("Actividad", selection: $filters.category) {
                        Text("Todas").tag("")
                        ForEach(categories, id: \.id) { Text($0.name).tag($0.id) }
                    }
                    Picker("Colonia", selection: $filters.neighborhood) {
                        Text("Todas").tag("")
                        ForEach(neighborhoods, id: \.self) { Text($0).tag($0) }
                    }
                }
                Section("Tipo de studio") {
                    Picker("Acceso", selection: $filters.membership) {
                        Text("Todos").tag(0); Text("Sin PRO").tag(1); Text("PRO").tag(2)
                    }.pickerStyle(.segmented)
                    Text("El acceso final depende de tu membresía Fitpass.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Con regaderas", isOn: $filters.showers)
                }
                Section { Button("Limpiar filtros") { filters = StudioFilters() } }
            }.navigationTitle("Afina tu búsqueda").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Listo") { showFilters = false } }
                .safeAreaInset(edge: .bottom) {
                    Button("Ver \(studios.count) \(studios.count == 1 ? "studio" : "studios")") { showFilters = false }.buttonStyle(.borderedProminent).controlSize(.large).frame(maxWidth: .infinity).padding().background(Brand.background)
                }
        }.presentationDetents([.medium, .large])
    }
    private func studioLabel(_ gym: JSON) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(gym.name).font(.headline).foregroundStyle(Brand.ink)
            Text(gym["suburb"].text.isEmpty ? StudioPlace(gym: gym).street : gym["suburb"].text).font(.subheadline).foregroundStyle(.secondary)
            if gym["pro"].flag { Text("PRO").font(.caption.bold()).foregroundStyle(Brand.blue) }
        }
    }
    private func load() async {
        loading = true; error = nil; defer { loading = false }
        do { try await store.loadGyms() } catch { self.error = error.localizedDescription }
    }
    private func updateLocationActivity() {
        location.setActive(visible && scenePhase == .active && store.tab == 3)
    }
}
