import SwiftUI
import MapKit

final class AccessibleStudioMap: MKMapView {
    // MapKit's default accessibility traversal repeatedly walks every annotation,
    // including hidden cluster members. Expose only the visible cluster/spot views.
    override var accessibilityElements: [Any]? {
        get {
            annotations.compactMap { annotation -> MKAnnotationView? in
                guard let view = view(for: annotation), !view.isHidden, view.alpha > 0,
                      view.superview != nil, bounds.intersects(view.convert(view.bounds, to: self)) else { return nil }
                return view
            }.sorted {
                let a = $0.convert($0.bounds, to: self), b = $1.convert($1.bounds, to: self)
                return a.minY != b.minY ? a.minY < b.minY : a.minX < b.minX
            }
        }
        set { }
    }
}

final class StudioAnnotation: NSObject, MKAnnotation {
    let id: String
    let title: String?
    let coordinate: CLLocationCoordinate2D
    init(id: String, title: String, coordinate: CLLocationCoordinate2D) {
        self.id = id; self.title = title; self.coordinate = coordinate
    }
}

final class StudioBubble: MKAnnotationView {
    private let label = UILabel()
    override var annotation: MKAnnotation? { didSet { configure() } }
    override var isSelected: Bool { didSet { layer.borderColor = (isSelected ? UIColor.systemBlue : UIColor.white).cgColor } }
    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        addSubview(label); configure()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func configure() {
        let cluster = annotation as? MKClusterAnnotation
        let count = cluster?.memberAnnotations.count ?? 1
        let size: CGFloat = cluster == nil ? 30 : count > 99 ? 50 : 44
        frame = CGRect(x: 0, y: 0, width: size, height: size)
        label.frame = bounds; label.textAlignment = .center
        label.font = .systemFont(ofSize: cluster == nil ? 15 : 14, weight: .bold)
        label.text = cluster == nil ? "•" : String(count)
        label.textColor = .white; label.isAccessibilityElement = false
        backgroundColor = UIColor(Brand.blue)
        layer.cornerRadius = size / 2; layer.borderWidth = 3; layer.borderColor = UIColor.white.cgColor
        layer.shadowColor = UIColor.black.cgColor; layer.shadowOpacity = 0.12; layer.shadowRadius = 4; layer.shadowOffset = CGSize(width: 0, height: 2)
        collisionMode = .circle; clusteringIdentifier = cluster == nil ? "studios" : nil
        displayPriority = cluster == nil ? .defaultLow : .defaultHigh
        canShowCallout = false
        isAccessibilityElement = true
        accessibilityLabel = cluster == nil ? annotation?.title ?? "Studio" : "\(count) studios. Toca para acercar."
        accessibilityTraits = .button
    }
    override func accessibilityActivate() -> Bool {
        var ancestor = superview
        while let view = ancestor {
            if let map = view as? MKMapView, let annotation {
                map.selectAnnotation(annotation, animated: true)
                return true
            }
            ancestor = view.superview
        }
        return false
    }
}

struct ClusteredStudioMap: UIViewRepresentable {
    let studios: [JSON]
    let center: CLLocationCoordinate2D
    let cameraKey: String
    let fitResults: Bool
    var showsUserLocation = false
    var userCoordinate: CLLocationCoordinate2D?
    var locationRevision = 0
    var selectedStudio: JSON?
    var onSelect: (String) -> Void
    var onSameLocation: ([String]) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> MKMapView {
        let map = AccessibleStudioMap()
        map.delegate = context.coordinator
        let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        config.pointOfInterestFilter = .excludingAll; config.showsTraffic = false
        map.preferredConfiguration = config
        map.isPitchEnabled = false; map.showsCompass = true
        map.register(StudioBubble.self, forAnnotationViewWithReuseIdentifier: "studio")
        map.register(StudioBubble.self, forAnnotationViewWithReuseIdentifier: "cluster")
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator; coordinator.parent = self
        map.showsUserLocation = showsUserLocation
        let ids = Set(studios.map(\.id))
        if ids != coordinator.ids {
            let current = map.annotations.compactMap { $0 as? StudioAnnotation }
            map.removeAnnotations(current.filter { !ids.contains($0.id) })
            let existing = Set(current.map(\.id))
            map.addAnnotations(studios.compactMap { gym -> StudioAnnotation? in
                guard !existing.contains(gym.id), let coordinate = studioCoordinate(gym) else { return nil }
                return StudioAnnotation(id: gym.id, title: gym.name, coordinate: coordinate)
            })
            coordinator.ids = ids
        }
        if coordinator.cameraKey != cameraKey {
            coordinator.cameraKey = cameraKey
            let annotations = map.annotations.compactMap { $0 as? StudioAnnotation }
            if fitResults && !annotations.isEmpty {
                coordinator.fit(annotations, in: map)
            } else {
                map.setRegion(.init(center: center, span: .init(latitudeDelta: 0.10, longitudeDelta: 0.10)), animated: false)
            }
        }
        let selectedID = selectedStudio?.id ?? ""
        if coordinator.locationRevision != locationRevision || coordinator.selectedID != selectedID {
            let requestedLocation = coordinator.locationRevision != locationRevision
            coordinator.locationRevision = locationRevision; coordinator.selectedID = selectedID
            if showsUserLocation, let userCoordinate {
                if let selectedStudio, let studio = studioCoordinate(selectedStudio) {
                    coordinator.fitCoordinates([userCoordinate, studio], in: map)
                } else if requestedLocation {
                    map.setRegion(.init(center: userCoordinate, span: .init(latitudeDelta: 0.018, longitudeDelta: 0.018)), animated: true)
                }
            }
        }
    }
    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: ClusteredStudioMap
        var ids: Set<String> = []
        var cameraKey = ""
        var locationRevision = 0
        var selectedID = ""
        init(_ parent: ClusteredStudioMap) { self.parent = parent }
        func mapView(_ map: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation is StudioAnnotation || annotation is MKClusterAnnotation else { return nil }
            return map.dequeueReusableAnnotationView(withIdentifier: annotation is MKClusterAnnotation ? "cluster" : "studio", for: annotation)
        }
        func mapView(_ map: MKMapView, didSelect view: MKAnnotationView) {
            if let cluster = view.annotation as? MKClusterAnnotation {
                let members = cluster.memberAnnotations.compactMap { $0 as? StudioAnnotation }
                let coordinates = members.map { MKMapPoint($0.coordinate) }
                if let first = coordinates.first, coordinates.allSatisfy({ $0.distance(to: first) < 15 }) {
                    parent.onSameLocation(members.map(\.id))
                } else { fit(members, in: map) }
                map.deselectAnnotation(cluster, animated: false)
            } else if let studio = view.annotation as? StudioAnnotation {
                parent.onSelect(studio.id)
                map.deselectAnnotation(studio, animated: false)
            }
        }
        func fit(_ annotations: [StudioAnnotation], in map: MKMapView) {
            fitCoordinates(annotations.map(\.coordinate), in: map)
        }
        func fitCoordinates(_ coordinates: [CLLocationCoordinate2D], in map: MKMapView) {
            if coordinates.count == 1, let coordinate = coordinates.first {
                map.setRegion(.init(center: coordinate, span: .init(latitudeDelta: 0.012, longitudeDelta: 0.012)), animated: true)
            } else {
                var rect = MKMapRect.null
                for coordinate in coordinates {
                    let point = MKMapPoint(coordinate)
                    rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
                }
                if !rect.isNull {
                    // Keep nearby/co-located user and studio positions at a useful zoom.
                    let minimum = 500 * MKMapPointsPerMeterAtLatitude(coordinates[0].latitude)
                    rect = rect.insetBy(dx: -max(0, (minimum - rect.width) / 2), dy: -max(0, (minimum - rect.height) / 2))
                    map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 70, left: 45, bottom: 70, right: 65), animated: true)
                }
            }
        }
    }
}
