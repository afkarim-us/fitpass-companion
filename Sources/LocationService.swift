import CoreLocation
import Combine

protocol LocationManaging: AnyObject {
    var authorizationStatus: CLAuthorizationStatus { get }
    var accuracyAuthorization: CLAccuracyAuthorization { get }
    var delegate: CLLocationManagerDelegate? { get set }
    var desiredAccuracy: CLLocationAccuracy { get set }
    var distanceFilter: CLLocationDistance { get set }
    func requestWhenInUseAuthorization()
    func startUpdatingLocation()
    func stopUpdatingLocation()
}
extension CLLocationManager: LocationManaging {}

@MainActor final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var authorization: CLAuthorizationStatus
    @Published private(set) var location: CLLocation?
    @Published private(set) var locating = false
    @Published private(set) var message: String?
    @Published private(set) var approximate = false
    @Published private(set) var focusRevision = 0
    private let manager: LocationManaging
    private var active = false
    private var pendingFocus = false
    private var timeout: Task<Void, Never>?
    var authorized: Bool { authorization == .authorizedWhenInUse || authorization == .authorizedAlways }
    var needsSettings: Bool { authorization == .denied }

    init(manager: LocationManaging = CLLocationManager()) {
        self.manager = manager; authorization = manager.authorizationStatus
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 25
        manager.delegate = self
    }
    func setActive(_ value: Bool) {
        active = value
        authorization = manager.authorizationStatus
        if !authorized { location = nil }
        if value && authorized {
            if pendingFocus { beginLocating() } else { manager.startUpdatingLocation() }
        }
        else {
            manager.stopUpdatingLocation(); timeout?.cancel(); locating = false
            // The permission alert briefly makes the scene inactive. Keep its intent.
            if authorization != .notDetermined { pendingFocus = false }
        }
    }
    func centerOnMe() {
        message = nil; pendingFocus = true
        authorization = manager.authorizationStatus
        switch authorization {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            if let location, Self.isRecent(location) {
                pendingFocus = false; focusRevision += 1
            } else { beginLocating() }
        case .denied:
            pendingFocus = false; message = "Permite la ubicación en Ajustes para verte en el mapa."
        case .restricted:
            pendingFocus = false; message = "La ubicación está restringida en este dispositivo. Puedes seguir buscando studios."
        @unknown default:
            pendingFocus = false; message = "La ubicación no está disponible."
        }
    }
    private func beginLocating() {
        guard active, authorized else { return }
        locating = true; manager.startUpdatingLocation()
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard let self, self.locating else { return }
            self.locating = false; self.pendingFocus = false
            self.message = "No pudimos obtener tu ubicación. Revisa que Localización esté activada e inténtalo de nuevo."
        }
    }
    func authorizationChanged() {
        authorization = manager.authorizationStatus
        approximate = manager.accuracyAuthorization == .reducedAccuracy
        if authorized && active {
            manager.startUpdatingLocation()
            if pendingFocus { beginLocating() }
        } else if !authorized {
            manager.stopUpdatingLocation(); location = nil; timeout?.cancel(); locating = false
            if authorization == .denied || authorization == .restricted {
                if pendingFocus { centerOnMe() }
                pendingFocus = false
            }
        }
    }
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in self?.authorizationChanged() }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor [weak self] in self?.receive(locations) }
    }
    func receive(_ locations: [CLLocation]) {
        guard active, authorized, let latest = locations.last(where: Self.isRecent) else { return }
        location = latest; approximate = manager.accuracyAuthorization == .reducedAccuracy
        message = nil; locating = false; timeout?.cancel()
        if pendingFocus { pendingFocus = false; focusRevision += 1 }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .locationUnknown { return }
        Task { @MainActor [weak self] in
            guard let self, self.active else { return }
            self.locating = false; self.pendingFocus = false; self.timeout?.cancel()
            self.message = "No pudimos obtener tu ubicación. Puedes volver a intentarlo o seguir explorando el mapa."
        }
    }
    static func isRecent(_ location: CLLocation) -> Bool {
        location.horizontalAccuracy >= 0 && CLLocationCoordinate2DIsValid(location.coordinate) &&
        abs(location.timestamp.timeIntervalSinceNow) < 120
    }
}
