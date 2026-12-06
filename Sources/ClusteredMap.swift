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
    let unclustered: Bool
    init(id: String, title: String, coordinate: CLLocationCoordinate2D, unclustered: Bool = false) {
        self.id = id; self.title = title; self.coordinate = coordinate; self.unclustered = unclustered
    }
}

final class StudioBubble: MKAnnotationView {
    private let label = UILabel()
    override var annotation: MKAnnotation? { didSet { configure() } }
    var highlightsStudio = false { didSet { updateAppearance() } }
    override var isSelected: Bool { didSet { updateAppearance() } }
    private func updateAppearance() {
        let highlighted = highlightsStudio || isSelected
        backgroundColor = highlighted ? UIColor(Brand.ink) : UIColor(Brand.blue)
        layer.borderColor = (highlighted ? UIColor.systemYellow : UIColor.white).cgColor
        layer.borderWidth = highlighted ? 4 : 3
        zPriority = highlighted ? .max : .defaultUnselected
        accessibilityTraits = highlighted ? [.button, .selected] : .button
    }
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
        let unclustered = (annotation as? StudioAnnotation)?.unclustered == true
        collisionMode = .circle; clusteringIdentifier = cluster == nil && !unclustered ? "studios" : nil
        displayPriority = unclustered ? .required : .defaultHigh
        canShowCallout = false
        isAccessibilityElement = true
        accessibilityLabel = cluster == nil ? annotation?.title ?? "Studio" : "\(count) studios. Toca para ver el grupo."
        updateAppearance()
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
    var expandedStudioIDs: Set<String> = []
    var onCluster: ([String]) -> Void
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
        context.coordinator.update(map, parent: self)
    }
    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: ClusteredStudioMap
        var cameraKey: String?
        var locationRevision: Int
        var pendingFit = false
        var unclusteredIDs: Set<String> = []
        init(_ parent: ClusteredStudioMap) {
            self.parent = parent
            locationRevision = parent.locationRevision
        }
        func update(_ map: MKMapView, parent: ClusteredStudioMap) {
            self.parent = parent
            map.showsUserLocation = parent.showsUserLocation
            let nextUnclustered = parent.expandedStudioIDs.union(parent.selectedStudio.map { [$0.id] } ?? [])
            // IDs alone do not detect corrected coordinates or refreshed studio names.
            let desired = Dictionary(parent.studios.compactMap { gym -> (String, StudioAnnotation)? in
                guard !gym.id.isEmpty, let coordinate = studioCoordinate(gym) else { return nil }
                return (gym.id, StudioAnnotation(id: gym.id, title: gym.name, coordinate: coordinate, unclustered: nextUnclustered.contains(gym.id)))
            }, uniquingKeysWith: { first, _ in first })
            let reclusterIDs = unclusteredIDs.symmetricDifference(nextUnclustered)
            unclusteredIDs = nextUnclustered
            let current = map.annotations.compactMap { $0 as? StudioAnnotation }
            let retained = current.filter { old in
                guard !reclusterIDs.contains(old.id), let new = desired[old.id] else { return false }
                return old.title == new.title && old.coordinate.latitude == new.coordinate.latitude &&
                    old.coordinate.longitude == new.coordinate.longitude
            }
            let retainedIDs = Set(retained.map(\.id))
            map.removeAnnotations(current.filter { !retainedIDs.contains($0.id) })
            map.addAnnotations(desired.values.filter { !retainedIDs.contains($0.id) })
            let annotations = map.annotations.compactMap { $0 as? StudioAnnotation }
            for annotation in map.annotations {
                if let view = map.view(for: annotation) as? StudioBubble { updateHighlight(view) }
            }
            // Selection and background GPS/data updates never move the camera.
            // Only a changed search/explicit recenter or Mi ubicación may do that.
            if cameraKey != parent.cameraKey {
                cameraKey = parent.cameraKey
                pendingFit = parent.fitResults
                if !parent.fitResults {
                    map.setRegion(.init(center: parent.center, span: .init(latitudeDelta: 0.10, longitudeDelta: 0.10)), animated: false)
                }
            }
            if pendingFit && !annotations.isEmpty {
                pendingFit = false
                fit(annotations, in: map)
            }
            if locationRevision != parent.locationRevision {
                locationRevision = parent.locationRevision
                pendingFit = false
                if parent.showsUserLocation, let coordinate = parent.userCoordinate {
                    map.setRegion(.init(center: coordinate, span: .init(latitudeDelta: 0.018, longitudeDelta: 0.018)), animated: true)
                }
            }
        }
        func configure(_ view: StudioBubble) {
            if let studio = view.annotation as? StudioAnnotation {
                let selected = studio.id == parent.selectedStudio?.id
                // Expanded groups stay individually tappable, even at one address.
                let expanded = selected || parent.expandedStudioIDs.contains(studio.id)
                view.clusteringIdentifier = expanded ? nil : "studios"
                view.displayPriority = expanded ? .required : .defaultHigh
            }
            updateHighlight(view)
        }
        func updateHighlight(_ view: StudioBubble) {
            if let studio = view.annotation as? StudioAnnotation {
                view.highlightsStudio = studio.id == parent.selectedStudio?.id
            } else if let cluster = view.annotation as? MKClusterAnnotation {
                view.highlightsStudio = cluster.memberAnnotations.contains { ($0 as? StudioAnnotation)?.id == parent.selectedStudio?.id }
            }
        }
        func mapView(_ map: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation is StudioAnnotation || annotation is MKClusterAnnotation else { return nil }
            let view = map.dequeueReusableAnnotationView(withIdentifier: annotation is MKClusterAnnotation ? "cluster" : "studio", for: annotation)
            if let bubble = view as? StudioBubble { configure(bubble) }
            return view
        }
        // Configure clustering only in viewFor, before MapKit attaches the view.
        // Changing displayPriority in didAdd re-enters MapKit cluster layout on iOS 18.
        func mapView(_ map: MKMapView, didSelect view: MKAnnotationView) {
            // Deselect MapKit's transient selection; SwiftUI owns the persistent highlight.
            // Do not fit a cluster or include the user's location when choosing a studio.
            if let cluster = view.annotation as? MKClusterAnnotation {
                let members = cluster.memberAnnotations.compactMap { $0 as? StudioAnnotation }
                    .sorted { ($0.title ?? "", $0.id) < ($1.title ?? "", $1.id) }
                map.deselectAnnotation(cluster, animated: false)
                parent.onCluster(members.map(\.id))
            } else if let studio = view.annotation as? StudioAnnotation {
                map.deselectAnnotation(studio, animated: false)
                parent.onSelect(studio.id)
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
