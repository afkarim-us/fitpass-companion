import XCTest
import CoreLocation
@testable import FPCompanion

private final class FakeLocationManager: LocationManaging {
    var authorizationStatus: CLAuthorizationStatus = .notDetermined
    var accuracyAuthorization: CLAccuracyAuthorization = .fullAccuracy
    weak var delegate: CLLocationManagerDelegate?
    var desiredAccuracy: CLLocationAccuracy = 0
    var distanceFilter: CLLocationDistance = 0
    var permissionRequests = 0
    var updating = false
    func requestWhenInUseAuthorization() { permissionRequests += 1 }
    func startUpdatingLocation() { updating = true }
    func stopUpdatingLocation() { updating = false }
}

final class LocationTests: XCTestCase {
    @MainActor func testLocationPermissionIsRequestedOnlyByExplicitAction() {
        let manager = FakeLocationManager(), service: LocationService
        service = LocationService(manager: manager)
        service.setActive(true)
        XCTAssertEqual(manager.permissionRequests, 0)
        XCTAssertFalse(manager.updating)
        service.centerOnMe()
        XCTAssertEqual(manager.permissionRequests, 1)
        service.setActive(false) // System permission alert temporarily deactivates scene.
        manager.authorizationStatus = .authorizedWhenInUse
        service.authorizationChanged()
        XCTAssertFalse(manager.updating)
        service.setActive(true)
        XCTAssertTrue(manager.updating)
        XCTAssertTrue(service.locating)
        let fresh = CLLocation(latitude: 19.4, longitude: -99.1)
        service.receive([fresh])
        XCTAssertEqual(service.focusRevision, 1)
        XCTAssertFalse(service.locating)
        service.receive([CLLocation(latitude: 19.41, longitude: -99.1)])
        XCTAssertEqual(service.focusRevision, 1, "Ordinary GPS updates must not keep moving the camera")
        service.setActive(false)
        XCTAssertFalse(manager.updating)
        service.receive([CLLocation(latitude: 20, longitude: -99)])
        XCTAssertEqual(service.location?.coordinate.latitude, 19.41)
    }
    @MainActor func testDeniedLocationKeepsBrowsingAvailableWithoutReprompt() {
        let manager = FakeLocationManager(); manager.authorizationStatus = .denied
        let service = LocationService(manager: manager)
        service.setActive(true); service.centerOnMe()
        XCTAssertEqual(manager.permissionRequests, 0)
        XCTAssertTrue(service.needsSettings)
        XCTAssertNotNil(service.message)
        XCTAssertFalse(manager.updating)
        manager.authorizationStatus = .authorizedWhenInUse; manager.accuracyAuthorization = .reducedAccuracy
        service.authorizationChanged(); service.receive([CLLocation(latitude: 19.4, longitude: -99.1)])
        XCTAssertTrue(service.approximate)
        manager.authorizationStatus = .denied; service.authorizationChanged()
        XCTAssertNil(service.location)
        XCTAssertFalse(manager.updating)
    }
    @MainActor func testStaleAndInvalidFixesCannotCenterMap() {
        let manager = FakeLocationManager(); manager.authorizationStatus = .authorizedWhenInUse
        let service = LocationService(manager: manager); service.setActive(true); service.centerOnMe()
        let coordinate = CLLocationCoordinate2D(latitude: 19.4, longitude: -99.1)
        service.receive([
            CLLocation(coordinate: coordinate, altitude: 0, horizontalAccuracy: 10, verticalAccuracy: 0, timestamp: Date().addingTimeInterval(-600)),
            CLLocation(coordinate: coordinate, altitude: 0, horizontalAccuracy: -1, verticalAccuracy: 0, timestamp: Date())
        ])
        XCTAssertNil(service.location)
        XCTAssertEqual(service.focusRevision, 0)
        service.setActive(false)
    }
    func testAddressSupportsLegacySpellingAndEscapesDirections() {
        let gym: JSON = .object(["adderess": .string("Av. México #12 & 14"), "suburb": .string("Condesa"), "city": .object(["name": .string("CDMX")])])
        let place = StudioPlace(gym: gym)
        XCTAssertEqual(place.address, "Av. México #12 & 14, Condesa, CDMX")
        let query = URLComponents(url: place.directionsURL!, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(query.first(where: { $0.name == "daddr" })?.value, place.address)
        XCTAssertEqual(query.first(where: { $0.name == "dirflg" })?.value, "d")
        XCTAssertNil(StudioPlace(gym: .object(["name": .string("Unknown studio")])).directionsURL)
        XCTAssertNil(StudioPlace(gym: .object(["virtual": .bool(true), "address": .string("Office only")])).directionsURL)
    }
    func testCoordinatesTakePriorityOverIncompleteAddress() {
        let place = StudioPlace(gym: .object(["latitude": .number(19.4), "longitude": .number(-99.1), "address": .string("Av. México, Condesa"), "suburb": .string("Condesa")]))
        XCTAssertEqual(place.address, "Av. México, Condesa")
        XCTAssertEqual(URLComponents(url: place.directionsURL!, resolvingAgainstBaseURL: false)!.queryItems?.first?.value, "19.4,-99.1")
    }
}
