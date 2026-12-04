import SwiftUI
import MapKit

struct StudioPlace {
    let gym: JSON
    var street: String {
        [gym["address"].text, gym["adderess"].text]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
    }
    var address: String {
        guard !street.isEmpty else { return "" }
        var parts = [street]
        for part in [gym["suburb"].text, gym["city"].name] where !part.isEmpty {
            if !parts.joined(separator: ", ").localizedStandardContains(part) { parts.append(part) }
        }
        return parts.joined(separator: ", ")
    }
    var directionsURL: URL? {
        guard !gym["virtual"].flag else { return nil }
        let destination: String
        if let coordinate = studioCoordinate(gym) { destination = "\(coordinate.latitude),\(coordinate.longitude)" }
        else if !address.isEmpty { destination = address }
        else { return nil }
        var components = URLComponents(string: "https://maps.apple.com/")!
        components.queryItems = [.init(name: "daddr", value: destination), .init(name: "dirflg", value: "d")]
        return components.url
    }
}

struct StudioAddressActions: View {
    let gym: JSON
    @State private var copied = false
    private var place: StudioPlace { StudioPlace(gym: gym) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if gym["virtual"].flag { Label("Clase en línea", systemImage: "video").font(.subheadline).foregroundStyle(.secondary) }
            else {
                if !place.address.isEmpty {
                    Text(place.address).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 18) { actions }
                    VStack(alignment: .leading, spacing: 8) { actions }
                }
                if place.address.isEmpty && place.directionsURL == nil {
                    Text("Dirección no disponible").font(.caption).foregroundStyle(.secondary)
                }
            }
        }.onChange(of: gym.id) { _, _ in copied = false }
    }
    @ViewBuilder private var actions: some View {
        if let url = place.directionsURL {
            Link(destination: url) { Label("Cómo llegar", systemImage: "arrow.triangle.turn.up.right.diamond") }
                .buttonStyle(.borderless).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                .accessibilityLabel("Cómo llegar a " + gym.name)
        }
        if !place.address.isEmpty {
            Button {
                UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: place.address]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                copied = true
            } label: { Label(copied ? "Copiada" : "Copiar dirección", systemImage: copied ? "checkmark" : "doc.on.doc") }
                .buttonStyle(.borderless).font(.subheadline).foregroundStyle(Brand.ink).frame(minHeight: 44)
                .accessibilityLabel(copied ? "Dirección copiada" : "Copiar dirección de " + gym.name)
        }
    }
}
