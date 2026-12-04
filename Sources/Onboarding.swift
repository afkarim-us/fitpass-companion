import SwiftUI

struct AppRoot: View {
    @EnvironmentObject var store: Store
    @State private var exploringAsGuest = false
    var body: some View {
        Group {
            if store.restoringSession {
                ZStack {
                    Brand.background.ignoresSafeArea()
                    VStack(spacing: 20) {
                        Image(systemName: "figure.indoor.cycle").font(.system(size: 58, weight: .medium)).foregroundStyle(Brand.blue)
                        Text("FP Companion").font(.title2.bold())
                        ProgressView("Preparando tu espacio…")
                    }
                }
            } else if !store.loggedIn && !exploringAsGuest {
                OnboardingView { exploringAsGuest = true; store.tab = 0 }
            } else {
                TabView(selection: $store.tab) {
                    ExploreView().id(store.discoveryRevision).tabItem { Label("Clases", systemImage: "magnifyingglass") }.tag(0)
                    StudioMapView().tabItem { Label("Mapa", systemImage: "map") }.tag(3)
                    BookingsView().badge(store.pendingReviews.count).tabItem { Label("Mis clases", systemImage: "calendar") }.tag(1)
                    AccountView().tabItem { Label("Cuenta", systemImage: "person.crop.circle") }.tag(2)
                }
            }
        }.onChange(of: store.loggedIn) { _, loggedIn in if !loggedIn { exploringAsGuest = false } }
    }
}

struct OnboardingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let explore: () -> Void
    @State private var page = 0
    @State private var showLogin = false
    private let titles = ["Encuentra tu\npróxima clase.", "Tu ciudad.\nTu nuevo studio.", "Haz espacio\npara moverte."]
    private let subtitles = [
        "Elige tu actividad, encuentra un horario y descubre algo que te guste.",
        "Explora el mapa sin ruido. Filtra por zona y descubre studios a tu ritmo.",
        "Conecta tu cuenta Fitpass para consultar tus reservas y calificar las clases a las que asistes."
    ]
    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                HStack {
                    HStack(spacing: 8) {
                        Image(systemName: "circle.hexagongrid.fill").foregroundStyle(Brand.blue)
                        Text("FP Companion").font(.subheadline.bold())
                    }
                    Spacer()
                    Button("Explorar", action: explore).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }.padding(.horizontal, 24).padding(.top, 10)
                TabView(selection: $page) {
                    ForEach(0..<3, id: \.self) { index in
                        ScrollView(showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 20) {
                                OnboardingArt(page: index)
                                    .frame(height: min(geometry.size.height * 0.39, 300))
                                    .frame(maxWidth: .infinity).padding(.top, 10)
                                Text(titles[index]).font(.system(.largeTitle, design: .rounded, weight: .bold)).tracking(-0.7).fixedSize(horizontal: false, vertical: true)
                                Text(subtitles[index]).font(.body).foregroundStyle(.secondary).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                            }.padding(.horizontal, 28).padding(.bottom, 12)
                        }.tag(index)
                    }
                }.tabViewStyle(.page(indexDisplayMode: .never))
                VStack(spacing: 14) {
                    HStack(spacing: 7) {
                        ForEach(0..<3, id: \.self) { index in
                            Capsule().fill(page == index ? Brand.blue : Brand.blue.opacity(0.16)).frame(width: page == index ? 24 : 7, height: 7)
                        }
                    }.accessibilityElement(children: .ignore).accessibilityLabel("Paso \(page + 1) de 3")
                    Button {
                        if page < 2 {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { page += 1 }
                        } else { showLogin = true }
                    } label: {
                        HStack { Text(page == 2 ? "Conectar mi cuenta" : "Continuar"); Spacer(); Image(systemName: "arrow.right") }
                            .font(.headline).foregroundStyle(.white).padding(18).background(Brand.blue, in: RoundedRectangle(cornerRadius: 17))
                    }
                    Button(page == 2 ? "Explorar sin cuenta" : "Ya tengo cuenta · Iniciar sesión") {
                        if page == 2 { explore() } else { showLogin = true }
                    }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    Text("Cliente independiente para tu cuenta Fitpass.").font(.caption2).foregroundStyle(.secondary)
                }.padding(.horizontal, 28).padding(.bottom, 12)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Brand.background.ignoresSafeArea()).foregroundStyle(Brand.ink)
                .sheet(isPresented: $showLogin) {
                    AccountView().safeAreaInset(edge: .top) {
                        HStack { Spacer(); Button("Cerrar") { showLogin = false }.padding() }.background(Brand.background)
                    }
                }
        }
    }
}

struct OnboardingArt: View {
    let page: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var floating = false
    private var symbol: String { ["figure.indoor.cycle", "map.fill", "star.bubble.fill"][page] }
    private var label: String { ["Encuentra tu ritmo", "Explora tu ciudad", "Tu experiencia cuenta"][page] }
    var body: some View {
        ZStack {
            Circle().fill(Brand.softBlue).frame(width: 240, height: 240)
            Circle().stroke(Brand.blue.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [4, 7]))
                .frame(width: 280, height: 280).rotationEffect(.degrees(floating ? 14 : -10))
            Circle().fill(Brand.blue.opacity(0.12)).frame(width: 35, height: 35).offset(x: 112, y: floating ? -62 : -80)
            Circle().fill(Brand.blue.opacity(0.20)).frame(width: 18, height: 18).offset(x: -115, y: floating ? 65 : 80)
            RoundedRectangle(cornerRadius: 30).fill(Brand.blue)
                .frame(width: 146, height: 158).rotationEffect(.degrees(floating ? 5 : -5))
                .shadow(color: Brand.blue.opacity(0.22), radius: 20, y: 12)
            Image(systemName: symbol).font(.system(size: 62, weight: .medium)).foregroundStyle(.white)
                .offset(y: floating ? -7 : 1)
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.blue)
                Text(label).font(.subheadline.bold()).foregroundStyle(Brand.ink)
            }.padding(16).background(.white, in: RoundedRectangle(cornerRadius: 16))
                .shadow(color: Brand.ink.opacity(0.07), radius: 12, y: 6)
                .rotationEffect(.degrees(floating ? -3 : 2)).offset(y: floating ? 98 : 108)
        }.accessibilityHidden(true)
            .onAppear { animate() }
            .onChange(of: reduceMotion) { _, _ in animate() }
    }
    private func animate() {
        if reduceMotion { var transaction = Transaction(); transaction.disablesAnimations = true; withTransaction(transaction) { floating = false } }
        else { withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) { floating = true } }
    }
}
