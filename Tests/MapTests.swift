import XCTest
import MapKit
@testable import FPCompanion

private final class CameraSpyMap: MKMapView {
    var regionRequests: [MKCoordinateRegion] = []
    var rectRequests: [MKMapRect] = []
    override func setRegion(_ region: MKCoordinateRegion, animated: Bool) { regionRequests.append(region) }
    override func setVisibleMapRect(_ mapRect: MKMapRect, edgePadding insets: UIEdgeInsets, animated animate: Bool) {
        rectRequests.append(mapRect)
    }
}

final class MapTests: XCTestCase {
    private func gym(_ id: String, lat: Double = 19.42, lon: Double = -99.17, name: String = "Studio") -> JSON {
        .object(["id": .string(id), "name": .string(name), "latitude": .number(lat), "longitude": .number(lon)])
    }
    @MainActor private func model(_ studios: [JSON]) -> ClusteredStudioMap {
        ClusteredStudioMap(studios: studios, center: .init(latitude: 19.42, longitude: -99.17),
                           cameraKey: "cdmx", fitResults: false, onSelect: { _ in }, onCluster: { _ in })
    }
    @MainActor func testSelectionAndGPSRefreshPreserveCameraWhileExplicitLocationMovesIt() {
        let studio = gym("a")
        var parent = model([studio])
        parent.showsUserLocation = true
        parent.userCoordinate = .init(latitude: 19.7, longitude: -99.3)
        let coordinator = parent.makeCoordinator(), map = CameraSpyMap()
        coordinator.update(map, parent: parent)
        map.regionRequests = []; map.rectRequests = []

        parent.selectedStudio = studio
        coordinator.update(map, parent: parent)
        parent.userCoordinate = .init(latitude: 19.71, longitude: -99.3)
        coordinator.update(map, parent: parent)
        parent.selectedStudio = nil
        coordinator.update(map, parent: parent)
        XCTAssertTrue(map.regionRequests.isEmpty)
        XCTAssertTrue(map.rectRequests.isEmpty, "A studio tap must not fit the studio and distant user location")

        parent.locationRevision += 1
        coordinator.update(map, parent: parent)
        XCTAssertEqual(map.regionRequests.count, 1)
        XCTAssertEqual(map.regionRequests.last?.center.latitude, 19.71)
    }
    @MainActor func testEveryClusterExposesAllMembersWithoutZooming() {
        var parent = model([])
        var received: [String] = []
        parent.onCluster = { received = $0 }
        let coordinator = parent.makeCoordinator(), map = CameraSpyMap()
        map.regionRequests = []; map.rectRequests = []
        for separation in [0.0, 0.01] {
            let a = StudioAnnotation(id: "a", title: "Alpha", coordinate: .init(latitude: 19.42, longitude: -99.17))
            let b = StudioAnnotation(id: "b", title: "Beta", coordinate: .init(latitude: 19.42 + separation, longitude: -99.17))
            let view = StudioBubble(annotation: MKClusterAnnotation(memberAnnotations: [b, a]), reuseIdentifier: "cluster")
            coordinator.mapView(map, didSelect: view)
            XCTAssertEqual(received, ["a", "b"], "Both co-located and spread-out groups need a browsable list")
        }
        XCTAssertTrue(map.regionRequests.isEmpty)
        XCTAssertTrue(map.rectRequests.isEmpty)
    }
    @MainActor func testExpandedMembersRemainVisibleAndSelectionHighlightsMatchingPin() {
        var parent = model([gym("a"), gym("b"), gym("c")])
        parent.expandedStudioIDs = ["a", "b"]
        parent.selectedStudio = parent.studios[1]
        let coordinator = parent.makeCoordinator()
        let views = parent.studios.map { studio -> StudioBubble in
            let view = StudioBubble(annotation: StudioAnnotation(id: studio.id, title: studio.name,
                                                                 coordinate: studioCoordinate(studio)!), reuseIdentifier: "studio")
            coordinator.configure(view)
            return view
        }
        XCTAssertNil(views[0].clusteringIdentifier)
        XCTAssertNil(views[1].clusteringIdentifier)
        XCTAssertEqual(views[0].displayPriority, .required)
        XCTAssertEqual(views[1].displayPriority, .required)
        XCTAssertFalse(views[0].highlightsStudio)
        XCTAssertTrue(views[1].highlightsStudio)
        XCTAssertEqual(views[2].clusteringIdentifier, "studios")
        XCTAssertNotEqual(views[2].displayPriority, .required, "Normal pins must still participate in clustering")

        parent.expandedStudioIDs = []; parent.selectedStudio = nil
        coordinator.parent = parent
        views.forEach(coordinator.configure)
        XCTAssertTrue(views.allSatisfy { $0.clusteringIdentifier == "studios" && !$0.highlightsStudio })
    }
    @MainActor func testMountedMapCanExpandAndCollapseClustersRepeatedly() async throws {
        var parent = model([gym("a"), gym("b"), gym("c", lat: 19.4201)])
        let coordinator = parent.makeCoordinator()
        let map = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        map.delegate = coordinator
        map.register(StudioBubble.self, forAnnotationViewWithReuseIdentifier: "studio")
        map.register(StudioBubble.self, forAnnotationViewWithReuseIdentifier: "cluster")
        let controller = UIViewController()
        controller.view = map
        let window = UIWindow(frame: map.bounds)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { map.delegate = nil; window.isHidden = true }
        coordinator.update(map, parent: parent)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        for _ in 0..<3 {
            XCTAssertTrue(map.annotations.contains { $0 is MKClusterAnnotation })
            parent.expandedStudioIDs = ["a", "b", "c"]
            parent.selectedStudio = parent.studios[1]
            coordinator.update(map, parent: parent)
            try await Task.sleep(nanoseconds: 500_000_000)
            for annotation in map.annotations.compactMap({ $0 as? StudioAnnotation }) {
                let view = map.view(for: annotation) as? StudioBubble
                XCTAssertNotNil(view, "Expanded members must get actual rendered annotation views")
                XCTAssertNil(view?.clusteringIdentifier)
                XCTAssertEqual(view?.highlightsStudio, annotation.id == "b")
            }
            parent.expandedStudioIDs = []; parent.selectedStudio = nil
            coordinator.update(map, parent: parent)
            try await Task.sleep(nanoseconds: 500_000_000)
        }
    }
    @MainActor func testRefreshUpdatesCoordinatesWithoutReframingAndRemovesInvalidPins() {
        var parent = model([gym("a"), gym("b")])
        let coordinator = parent.makeCoordinator(), map = CameraSpyMap()
        coordinator.update(map, parent: parent)
        map.regionRequests = []; map.rectRequests = []
        parent = model([gym("a", lat: 19.5, name: "Renamed"), gym("b", lat: 100)])
        coordinator.update(map, parent: parent)
        let annotations = map.annotations.compactMap { $0 as? StudioAnnotation }
        XCTAssertEqual(annotations.count, 1)
        XCTAssertEqual(annotations.first?.title, "Renamed")
        XCTAssertEqual(annotations.first?.coordinate.latitude, 19.5)
        XCTAssertTrue(map.regionRequests.isEmpty)
        XCTAssertTrue(map.rectRequests.isEmpty)
    }
}
