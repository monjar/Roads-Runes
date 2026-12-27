import CoreLocation
import MapLibre
import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

struct MapMarker: Identifiable, Hashable {
    enum Kind: String {
        case quest, questActive, objective, objectiveDone, discovery, poi, place, result
        /// A stop on the route — a café, a pub, a landmark — and the one being read.
        case stop, stopActive
        /// The world's objects: a chest to pass, a piece to gather, a monster to beat, the day's bounty.
        case chest, collectable, monster, bounty
        /// A legend (0.8.0), drawn larger than anything else, and a lair's middle.
        case legend, lair
        /// A plan's own places (0.10.0): where it starts, goes through and ends.
        case planStart, planVia, planEnd

        /// What VoiceOver says after the marker's name.
        var spoken: String {
            switch self {
            case .quest: return "Quest"
            case .questActive: return "Quest under way"
            case .objective: return "Objective"
            case .objectiveDone: return "Objective, done"
            case .discovery: return "Hidden place"
            case .poi, .place: return "Place"
            case .result: return "Search result"
            case .stop, .stopActive: return "Stop on the way"
            case .chest: return "Chest"
            case .collectable: return "Something to pick up"
            case .monster: return "Creature"
            case .bounty: return "The bounty"
            case .legend: return "Legend"
            case .lair: return "Lair"
            case .planStart: return "Start"
            case .planVia: return "Checkpoint"
            case .planEnd: return "End"
            }
        }
    }

    let id: String
    let coordinate: Coordinate
    let kind: Kind
    let title: String
    /// A chest or a piece the player is standing close enough to take: it wears a gold ring.
    var inReach = false
    /// What the marker shows (RoadsAndRunesArt): a creature, a chest, a stop's
    /// kind of place. Without one, a marker of its kind shows a plain face.
    var mark: Mark?
    /// A plan's pin: its number, and whether a finger may move it.
    var number: Int?
    var draggable = false
}

/// Another way to go, drawn quietly beside the chosen route until it is tapped (0.10.0).
struct MapOption: Identifiable, Hashable {
    let id: String
    let path: [Coordinate]
}

/// A quiet name on the map (0.9.0): a district's, shown only zoomed out.
struct MapLabel: Identifiable, Hashable {
    let id: String
    let coordinate: Coordinate
    let text: String
}

/// How far the player can reach from where they stand, drawn as a ring around them.
struct MapReach: Hashable {
    var center: Coordinate
    var meters: Double
}

/// What a map view draws over its base style: the cycle network, or the trails.
enum MapEmphasis: Equatable {
    case none, cycling, adventure
}

/// A one-shot camera move. A new value (new `id`) moves the map once; the rider
/// is free to pan afterwards. `fit` wins over `center` when it has 2+ points.
struct MapCamera: Equatable {
    let id = UUID()
    var center: Coordinate?
    var zoom: Double?
    var fit: [Coordinate] = []
    var padding = UIEdgeInsets(top: 80, left: 40, bottom: 80, right: 40)
}

/// A named place from the base map's POI layer under the rider's finger.
struct MapFeature: Hashable {
    let name: String
    let kind: String?
    let subkind: String?
    let coordinate: Coordinate
}

/// MapLibre wrapper: fog-of-war polygons, route line, markers, user location.
/// Layers are (re)built from SwiftUI state; heavy work stays in the coordinator.
///
/// Ink map conventions (design turn 2): unexplored ground is cream with roads
/// ghosting through; explored cells are outlined with a dashed ink line; quest
/// waypoints are diamonds, mysteries are dashed "?" circles, the rider is a
/// sage circle; the selected route is terracotta with a white casing.
struct MapLibreView: UIViewRepresentable {
    var styleURL: URL
    var center: Coordinate?
    var zoom: Double = 13
    var cells: [CellRender] = []
    /// The fog as ink (0.7.0, `InkFog.wash`): the outer ring, then the read ground as
    /// holes. Drawn instead of `cells` when given; never on the ride screen.
    var inkWash: [[Coordinate]] = []
    /// How much of its usual cover the wash has.
    var inkStrength: CGFloat = 1
    /// The explored cells, where Tabletop draws its raised tiles (`HexBoard`) over the wash.
    var board: Set<String>?
    var route: [Coordinate] = []
    /// The rides not chosen, under the one that is.
    var options: [MapOption] = []
    /// A dashed line that is not a route: the way back to one, or the crow's flight
    /// to where a route will go once it has been drawn.
    var guide: [Coordinate] = []
    var reach: MapReach?
    /// A lair's seven tiles (0.8.0): outlined, the visited ones filled.
    var lairTiles: [LairTile] = []
    /// Tiles that matter to what is on screen: new, explored, or on the way.
    var tiles: [MapTile] = []
    var markers: [MapMarker] = []
    /// The route line's colour (0.9.0: the ink worn); nil is the plain terracotta.
    var routeColor: UIColor?
    /// Every journey's line at once (0.9.0, the Atlas), drawn thin in `routeColor`.
    var traces: [[Coordinate]] = []
    /// District names (0.9.0), shown only when zoomed out past `labelsBelowZoom`.
    var labels: [MapLabel] = []
    var labelsBelowZoom: Double = 13.5
    /// The rider marker's frame (0.9.0): plain, rope, laurel or runic.
    var riderFrame: String?
    var emphasis: MapEmphasis = .none
    var followsUser = false
    var navigationMode = false
    /// False for a route preview inside a scroll view: markers stay tappable, but
    /// the map does not steal the drag that scrolls the page.
    var interactive = true
    /// The World map leans back in Tabletop, so its tiles stand up from the board.
    var leans = false
    /// The skin's own colours. A value here, so a change of skin redraws the map.
    var skin = SkinMap.worn
    var onRegionChanged: ((Coordinate, Double) -> Void)?
    var onMarkerTap: ((MapMarker) -> Void)?
    var onOptionTap: ((String) -> Void)?
    /// A draggable marker let go somewhere else.
    var onMarkerMoved: ((MapMarker, Coordinate) -> Void)?
    var camera: MapCamera?
    /// Tap on the map away from markers, with the base-map POI there if any.
    var onMapTap: ((Coordinate, MapFeature?) -> Void)?
    var onLongPress: ((Coordinate) -> Void)?
    var onVisibleRegionChanged: ((BoundingBox) -> Void)?
    /// Where the ⓘ sits, from the bottom-right of the safe area: clear of anything
    /// drawn over the map's corner (the World's floating tab bar). Nil keeps MapLibre's.
    var attributionMargins: CGPoint?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MLNMapView {
        let view = MLNMapView(frame: .zero, styleURL: styleURL)
        view.delegate = context.coordinator
        view.logoView.isHidden = true
        view.attributionButton.alpha = 0.5
        if let attributionMargins { view.attributionButtonMargins = attributionMargins }
        view.showsUserLocation = true
        // Asks the location manager for heading, so the rider's marker can point
        // somewhere while they are stopped (MLNUserLocation.heading is nil without it).
        view.showsUserHeadingIndicator = true
        view.compassView.isHidden = navigationMode
        view.applyInteraction(interactive)
        view.backgroundColor = UIColor(hex: skin.ground)
        lean(view, context.coordinator)
        if let center {
            view.setCenter(CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude), zoomLevel: zoom, animated: false)
        }
        if followsUser {
            view.userTrackingMode = navigationMode ? .followWithCourse : .follow
        }
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        for recognizer in view.gestureRecognizers ?? [] where (recognizer as? UITapGestureRecognizer)?.numberOfTapsRequired == 2 {
            tap.require(toFail: recognizer)
        }
        view.addGestureRecognizer(tap)
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        press.delegate = context.coordinator
        view.addGestureRecognizer(press)
        return view
    }

    /// A little: enough for a board on a table, with the streets as easy to read as on a flat map.
    private static let boardPitch = 28.0
    private static let steepest: CGFloat = 60
    private static let boardPitchKey = "map.boardPitch"

    /// The angle the board was last left at, by two fingers dragged up or down.
    static var chosenPitch: Double {
        get { UserDefaults.standard.object(forKey: boardPitchKey) == nil ? boardPitch : UserDefaults.standard.double(forKey: boardPitchKey) }
        set { UserDefaults.standard.set(newValue, forKey: boardPitchKey) }
    }

    /// Leant back in Tabletop and flat in the other skins, to begin with; two fingers tilt
    /// either. Closing the limits on an angle moves the map there without a camera, which
    /// a map that has no size yet cannot take.
    private func lean(_ view: MLNMapView, _ coordinator: Coordinator) {
        let leaning = leans && skin == .tabletop
        guard coordinator.leaning != leaning else { return }
        coordinator.leaning = leaning
        let pitch = leaning ? min(max(CGFloat(Self.chosenPitch), 0), Self.steepest) : 0
        view.minimumPitch = 0
        view.maximumPitch = pitch
        view.minimumPitch = pitch
        view.minimumPitch = 0
        view.maximumPitch = Self.steepest
    }

    func updateUIView(_ view: MLNMapView, context: Context) {
        context.coordinator.parent = self
        view.applyInteraction(interactive)
        lean(view, context.coordinator)
        if view.styleURL != styleURL {
            view.styleURL = styleURL
            view.backgroundColor = UIColor(hex: skin.ground)
            context.coordinator.skinChanged(on: view)
        }
        if followsUser {
            let mode: MLNUserTrackingMode = navigationMode ? .followWithCourse : .follow
            if view.userTrackingMode != mode { view.setUserTrackingMode(mode, animated: true) }
        } else if let center, !context.coordinator.userMovedMap {
            let target = CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude)
            if abs(view.centerCoordinate.latitude - target.latitude) > 0.0005 || abs(view.centerCoordinate.longitude - target.longitude) > 0.0005 {
                view.setCenter(target, zoomLevel: zoom, animated: !UIAccessibility.isReduceMotionEnabled)
            }
        }
        context.coordinator.apply(to: view)
    }

    final class Coordinator: NSObject, MLNMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: MapLibreView
        var userMovedMap = false
        /// Whether the map was last set leaning back; false is how a new one starts.
        var leaning = false
        private var lastCameraId: UUID?
        private var poiLayerIds: Set<String> = []
        private var styleLoaded = false
        private var markers: [String: (marker: MapMarker, annotation: MLNPointAnnotation)] = [:]
        private var lastCellsHash = 0
        private var lastInkHash = 0
        private var drawnBoard: BoardView?
        private var boardWork: Task<Void, Never>?
        private var lastRouteHash: Int?
        private var lastGuideHash: Int?
        private var lastOptionsHash: Int?
        private var lastReachHash: Int?
        private var lastLairHash: Int?
        private var lastTilesHash: Int?
        private var appliedFollowZoom = false
        private var appliedEmphasis: MapEmphasis?
        private var lastRouteColor: UIColor?
        private var lastTracesHash: Int?
        private var lastLabelsHash: Int?
        private weak var riderView: RiderLocationView?

        init(_ parent: MapLibreView) { self.parent = parent }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            styleLoaded = true
            poiLayerIds = Set(style.layers.compactMap { layer in
                guard let symbols = layer as? MLNSymbolStyleLayer, symbols.sourceLayerIdentifier == "poi" else { return nil }
                return symbols.identifier
            })
            lastCellsHash = 0
            lastInkHash = 0
            boardWork?.cancel()
            boardWork = nil
            drawnBoard = nil
            lastRouteHash = nil
            lastGuideHash = nil
            lastOptionsHash = nil
            lastReachHash = nil
            lastLairHash = nil
            lastTilesHash = nil
            lastRouteColor = nil
            lastTracesHash = nil
            lastLabelsHash = nil
            appliedEmphasis = nil
            apply(to: mapView)
            reportVisibleRegion(mapView)
        }

        /// The marks are pictures and the rider a drawn dot: both are made again in the new skin.
        func skinChanged(on mapView: MLNMapView) {
            styleLoaded = false
            let marks = (mapView.annotations ?? []).filter { $0 is MLNPointAnnotation }
            mapView.removeAnnotations(marks)
            mapView.addAnnotations(marks)
            mapView.showsUserLocation = false
            mapView.showsUserLocation = true
        }

        private static let byHand: MLNCameraChangeReason = [
            .gesturePan, .gesturePinch, .gestureRotate, .gestureZoomIn, .gestureZoomOut, .gestureOneFingerZoom, .gestureTilt,
        ]

        func mapView(_ mapView: MLNMapView, regionDidChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            // Only a finger counts. The map's own first position used to, so the rider's
            // place, arriving a second later, never moved it (0.9.3).
            if mapView.userTrackingMode == .none, !reason.isDisjoint(with: Self.byHand) { userMovedMap = true }
            if leaning, reason.contains(.gestureTilt) { MapLibreView.chosenPitch = Double(mapView.camera.pitch) }
            let center = Coordinate(latitude: mapView.centerCoordinate.latitude, longitude: mapView.centerCoordinate.longitude)
            parent.onRegionChanged?(center, mapView.zoomLevel)
            reportVisibleRegion(mapView)
            if styleLoaded, let style = mapView.style { applyBoard(mapView, style) }
        }

        func mapViewRegionIsChanging(_ mapView: MLNMapView) {
            guard parent.board != nil, styleLoaded, let style = mapView.style else { return }
            applyBoard(mapView, style)
        }

        private func reportVisibleRegion(_ mapView: MLNMapView) {
            let bounds = mapView.visibleCoordinateBounds
            parent.onVisibleRegionChanged?(BoundingBox(minLat: bounds.sw.latitude, minLon: bounds.sw.longitude, maxLat: bounds.ne.latitude, maxLon: bounds.ne.longitude))
        }

        func apply(to mapView: MLNMapView) {
            guard styleLoaded, let style = mapView.style else { return }
            applyEmphasis(style)
            applyFog(style)
            applyInk(style)
            applyBoard(mapView, style)
            applyRoute(style)
            applyOptions(style)
            applyGuide(style)
            applyReach(style)
            applyTiles(style)
            applyLair(style)
            applyTraces(style)
            applyLabels(style)
            applyRouteColor(style)
            riderView?.apply(frame: LookStyle.MarkerFrame(parent.riderFrame))
            applyMarkers(mapView)
            applyCamera(mapView)
            applyFollowZoom(mapView)
        }

        // MARK: Emphasis

        /// Cycling: cycleways and designated bike routes in green over a quiet base.
        /// Adventure: paths and tracks picked out in dashed terracotta. Both read the
        /// base map's own `transportation` layer, so they work anywhere in the world.
        private func applyEmphasis(_ style: MLNStyle) {
            guard appliedEmphasis != parent.emphasis else { return }
            appliedEmphasis = parent.emphasis
            for id in ["rr-ways", "rr-ways-casing"] {
                if let layer = style.layer(withIdentifier: id) { style.removeLayer(layer) }
            }
            let sources = style.sources.compactMap { $0 as? MLNVectorTileSource }
            guard parent.emphasis != .none, let source = sources.first(where: { $0.identifier == "openmaptiles" }) ?? sources.first else { return }
            let casing = MLNLineStyleLayer(identifier: "rr-ways-casing", source: source)
            let line = MLNLineStyleLayer(identifier: "rr-ways", source: source)
            let predicate: NSPredicate
            let color: UIColor
            switch parent.emphasis {
            case .cycling:
                predicate = NSPredicate(format: "subclass == 'cycleway' OR bicycle == 'designated'")
                color = UIColor(hex: 0x3E7D4F)
            default:
                // Tracks, bridleways and unpaved paths. In a city `path` is mostly pavement
                // (footway, pedestrian, steps), and drawing those buried the map in dashes.
                predicate = NSPredicate(format: "%K == 'track' OR (%K == 'path' AND subclass IN {'path', 'bridleway'})", "class", "class")
                color = UIColor(hex: 0xB5622E)
                line.lineDashPattern = NSExpression(forConstantValue: [2.5, 1.5])
            }
            let width = NSExpression(format: "mgl_interpolate:withCurveType:parameters:stops:($zoomLevel, 'linear', nil, %@)", [11: 1.0, 14: 2.6, 17: 5.5])
            let casingWidth = NSExpression(format: "mgl_interpolate:withCurveType:parameters:stops:($zoomLevel, 'linear', nil, %@)", [11: 2.2, 14: 4.6, 17: 8.5])
            for layer in [casing, line] {
                layer.sourceLayerIdentifier = "transportation"
                layer.predicate = predicate
                layer.minimumZoomLevel = 10
                layer.lineCap = NSExpression(forConstantValue: "round")
                layer.lineJoin = NSExpression(forConstantValue: "round")
            }
            casing.lineColor = NSExpression(forConstantValue: UIColor.white.withAlphaComponent(0.85))
            casing.lineWidth = casingWidth
            line.lineColor = NSExpression(forConstantValue: color)
            line.lineWidth = width
            // Under the labels, over the roads.
            if let firstLabel = style.layers.first(where: { $0 is MLNSymbolStyleLayer }) {
                style.insertLayer(casing, below: firstLabel)
                style.insertLayer(line, below: firstLabel)
            } else {
                style.addLayer(casing)
                style.addLayer(line)
            }
        }

        // MARK: Camera

        private func applyCamera(_ mapView: MLNMapView) {
            guard let camera = parent.camera, camera.id != lastCameraId, !mapView.bounds.isEmpty else { return }
            lastCameraId = camera.id
            userMovedMap = true  // the command owns the camera now; don't snap back to `center`
            if camera.fit.count >= 2 {
                var coords = camera.fit.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                // Not `cameraThatFitsShape`: it zooms out for the padding but still centres
                // on the whole map, which puts half a wide ride under a panel.
                mapView.setVisibleCoordinates(&coords, count: UInt(coords.count), edgePadding: camera.padding, direction: 0, duration: 0.4,
                                              animationTimingFunction: CAMediaTimingFunction(name: .easeInEaseOut), completionHandler: nil)
            } else if let center = camera.center {
                let target = CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude)
                mapView.setCenter(target, zoomLevel: camera.zoom ?? max(mapView.zoomLevel, 15), animated: !UIAccessibility.isReduceMotionEnabled)
            }
        }

        /// A ride that starts before the first fix arrives opens on a map of the whole
        /// world: user tracking keeps the rider centred but never zooms in, so the
        /// requested zoom is applied as soon as there is a location to apply it to.
        private func applyFollowZoom(_ mapView: MLNMapView) {
            guard parent.followsUser else {
                appliedFollowZoom = false
                return
            }
            guard !appliedFollowZoom, !mapView.bounds.isEmpty, let here = mapView.userLocation?.location?.coordinate else { return }
            appliedFollowZoom = true
            // Put there, not only zoomed: following moves the map with the next fix, and a rider
            // who is standing still was shown the sea at 0, 0 until they set off.
            mapView.setCenter(here, zoomLevel: parent.zoom, animated: false)
            mapView.userTrackingMode = parent.navigationMode ? .followWithCourse : .follow
        }

        // MARK: Fog of war (spec §14)

        private func applyFog(_ style: MLNStyle) {
            let hash = parent.cells.reduce(0) { $0 &+ $1.h3.hashValue &+ $1.state.rawValue.hashValue }
            guard hash != lastCellsHash else { return }
            lastCellsHash = hash
            let features: [MLNPolygonFeature] = parent.cells.compactMap { cell in
                guard cell.polygon.count >= 3, cell.state != .visited, cell.state != .explored else { return nil }
                var coords = cell.polygon.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                let feature = MLNPolygonFeature(coordinates: &coords, count: UInt(coords.count))
                feature.attributes = ["state": cell.state.rawValue]
                return feature
            }
            let exploredOutline: [MLNPolygonFeature] = parent.cells.compactMap { cell in
                guard cell.state == .explored || cell.state == .visited, cell.polygon.count >= 3 else { return nil }
                var coords = cell.polygon.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                let feature = MLNPolygonFeature(coordinates: &coords, count: UInt(coords.count))
                feature.attributes = ["state": cell.state.rawValue]
                return feature
            }
            let source = ensureSource(style, id: "rr-fog")
            source.shape = MLNShapeCollectionFeature(shapes: features)
            if style.layer(withIdentifier: "rr-fog-fill") == nil {
                // Unexplored ground is cream; discovered cells let the map show through a little more.
                let fill = MLNFillStyleLayer(identifier: "rr-fog-fill", source: source)
                fill.fillColor = NSExpression(format: "TERNARY(state == 'DISCOVERED', %@, %@)", UIColor(hex: parent.skin.cover, alpha: 0.6), UIColor(hex: parent.skin.cover, alpha: parent.skin.coverAlpha))
                fill.fillOutlineColor = NSExpression(forConstantValue: UIColor(hex: parent.skin.edge, alpha: 0.18))
                style.addLayer(fill)
            }
            let outlineSource = ensureSource(style, id: "rr-explored")
            outlineSource.shape = MLNShapeCollectionFeature(shapes: exploredOutline)
            if style.layer(withIdentifier: "rr-explored-line") == nil {
                let line = MLNLineStyleLayer(identifier: "rr-explored-line", source: outlineSource)
                line.lineColor = NSExpression(format: "TERNARY(state == 'EXPLORED', %@, %@)", UIColor(hex: parent.skin.edge, alpha: 0.7), UIColor(hex: parent.skin.edge, alpha: 0.35))
                line.lineWidth = NSExpression(forConstantValue: 1.2)
                line.lineDashPattern = NSExpression(forConstantValue: [4, 3])
                style.addLayer(line)
            }
        }

        // MARK: The fog as ink (0.7.0)

        /// One paper wash with the read ground cut out of it, a feathered edge where
        /// the paper meets the map, and a dotted frontier along it.
        private func applyInk(_ style: MLNStyle) {
            var hasher = Hasher()
            for ring in parent.inkWash {
                hasher.combine(ring.count)
                if let first = ring.first { hasher.combine(first.latitude); hasher.combine(first.longitude) }
            }
            let hash = hasher.finalize()
            guard hash != lastInkHash else { return }
            lastInkHash = hash
            let source = ensureSource(style, id: "rr-ink")
            let edges = ensureSource(style, id: "rr-ink-edges")
            guard let outer = parent.inkWash.first, outer.count >= 4 else {
                source.shape = MLNShapeCollectionFeature(shapes: [])
                edges.shape = MLNShapeCollectionFeature(shapes: [])
                return
            }
            func coords(_ ring: [Coordinate]) -> [CLLocationCoordinate2D] {
                ring.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
            }
            let holes: [MLNPolygon] = parent.inkWash.dropFirst().map { ring in
                var points = coords(ring)
                return MLNPolygon(coordinates: &points, count: UInt(points.count))
            }
            var outerPoints = coords(outer)
            let wash = MLNPolygonFeature(coordinates: &outerPoints, count: UInt(outerPoints.count), interiorPolygons: holes)
            source.shape = wash
            let lines: [MLNPolylineFeature] = parent.inkWash.dropFirst().map { ring in
                var points = coords(ring)
                return MLNPolylineFeature(coordinates: &points, count: UInt(points.count))
            }
            edges.shape = MLNShapeCollectionFeature(shapes: lines)
            if style.layer(withIdentifier: "rr-ink-wash") == nil {
                let fill = MLNFillStyleLayer(identifier: "rr-ink-wash", source: source)
                let skin = parent.skin
                style.setImage(skin.coverImage(), forName: "rr-cover")
                fill.fillPattern = NSExpression(forConstantValue: "rr-cover")
                // Solid under the raised tiles, so zooming out from them changes their shape and not their colour.
                fill.fillOpacity = NSExpression(forConstantValue: skin.coverAlpha * (parent.board == nil ? parent.inkStrength : 1))
                fill.fillAntialiased = NSExpression(forConstantValue: true)
                let feather = MLNLineStyleLayer(identifier: "rr-ink-feather", source: edges)
                feather.lineColor = NSExpression(forConstantValue: UIColor(hex: skin.cover, alpha: 0.75))
                feather.lineWidth = NSExpression(forConstantValue: skin.feather)
                feather.lineBlur = NSExpression(forConstantValue: skin.feather * 0.75)
                let frontier = MLNLineStyleLayer(identifier: "rr-ink-frontier", source: edges)
                frontier.lineColor = NSExpression(forConstantValue: UIColor(hex: skin.edge, alpha: skin.feather > 0 ? 0.45 : 0.95))
                frontier.lineWidth = NSExpression(forConstantValue: skin.edgeWidth)
                frontier.lineJoin = NSExpression(forConstantValue: "round")
                frontier.lineCap = NSExpression(forConstantValue: "round")
                // Over the roads, under the labels, so names still read through the paper.
                if let firstLabel = style.layers.first(where: { $0 is MLNSymbolStyleLayer }) {
                    style.insertLayer(fill, below: firstLabel)
                    style.insertLayer(feather, below: firstLabel)
                    style.insertLayer(frontier, below: firstLabel)
                } else {
                    style.addLayer(fill)
                    style.addLayer(feather)
                    style.addLayer(frontier)
                }
            }
        }

        // MARK: Tabletop's raised tiles

        /// What a board was made for: it is good until the map leaves it, is turned or is tilted.
        private struct BoardView {
            let explored: Set<String>
            let box: BoundingBox
            let bearing: Double
            let pitch: Double
        }

        /// Further out than this the flat pattern of the wash is all one could see anyway.
        private static let boardZoom: Float = 12

        private func applyBoard(_ mapView: MLNMapView, _ style: MLNStyle) {
            guard let explored = parent.board else {
                boardWork?.cancel()
                boardWork = nil
                if drawnBoard != nil { ensureSource(style, id: "rr-board").shape = nil }
                drawnBoard = nil
                return
            }
            // One at a time: the next move asks again.
            guard boardWork == nil, mapView.zoomLevel > Double(Self.boardZoom) - 0.2, !mapView.bounds.isEmpty else { return }
            let seen = mapView.visibleCoordinateBounds, bearing = mapView.direction, pitch = Double(mapView.camera.pitch)
            let shown = BoundingBox(minLat: seen.sw.latitude, minLon: seen.sw.longitude, maxLat: seen.ne.latitude, maxLon: seen.ne.longitude)
            if let drawn = drawnBoard, drawn.explored == explored, abs((drawn.bearing - bearing).remainder(dividingBy: 360)) < 2, abs(drawn.pitch - pitch) < 1,
               drawn.box.minLat <= shown.minLat, drawn.box.minLon <= shown.minLon, drawn.box.maxLat >= shown.maxLat, drawn.box.maxLon >= shown.maxLon { return }
            let view = BoardView(explored: explored, box: InkFog.padded(shown, by: 0.3), bearing: bearing, pitch: pitch)
            boardWork = Task { [weak self, weak mapView] in
                let shapes = await Task.detached(priority: .userInitiated) { Self.boardShapes(view) }.value
                guard !Task.isCancelled, let self, let mapView, self.styleLoaded, let style = mapView.style else { return }
                self.boardWork = nil
                self.drawnBoard = view
                self.addBoardLayers(style).shape = MLNShapeCollectionFeature(shapes: shapes)
                // It may have moved on meanwhile.
                self.applyBoard(mapView, style)
            }
        }

        private nonisolated static func boardShapes(_ view: BoardView) -> [MLNShape] {
            let plane = HexBoard.plane(for: view.box)
            let board = HexBoard(tiles: H3CellIndexing().boardTiles(in: view.box, explored: view.explored), bearing: view.bearing, pitch: view.pitch)
            return board.shapes.map { part, rings in
                let polygons = rings.map { ring in
                    var points = ring.map { point in
                        let place = plane.coordinate(point)
                        return CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
                    }
                    points.append(points[0])
                    return MLNPolygon(coordinates: &points, count: UInt(points.count))
                }
                let feature = MLNMultiPolygonFeature(polygons: polygons)
                feature.attributes = ["part": part.rawValue]
                return feature
            }
        }

        /// One flat colour to a layer, painted from the table up. The gaps between explored tiles
        /// go under the streets' names, so none is cut through; the blue tiles go over them, since
        /// a tile nobody has turned gives nothing away. Places' names stay on top of it all.
        private func addBoardLayers(_ style: MLNStyle) -> MLNShapeSource {
            let source = ensureSource(style, id: "rr-board")
            guard style.layer(withIdentifier: "rr-board-sea") == nil else { return source }
            let place = style.layers.first { $0.identifier.hasPrefix("label_") }
            let street = style.layers.first { $0 is MLNSymbolStyleLayer } ?? place
            for part in HexBoard.Part.allCases {
                let layer = MLNFillStyleLayer(identifier: "rr-board-\(part.rawValue)", source: source)
                layer.predicate = NSPredicate(format: "part == %@", part.rawValue)
                layer.fillColor = NSExpression(forConstantValue: UIColor(hex: part.color))
                layer.minimumZoomLevel = Self.boardZoom
                if let above = part.isBetweenExplored ? street : place { style.insertLayer(layer, below: above) } else { style.addLayer(layer) }
            }
            style.layer(withIdentifier: "rr-ink-frontier")?.maximumZoomLevel = Self.boardZoom
            return source
        }

        // MARK: Route line

        private func applyRoute(_ style: MLNStyle) {
            let hash = routeHash()
            guard hash != lastRouteHash else { return }
            lastRouteHash = hash
            let source = ensureSource(style, id: "rr-route")
            if parent.route.count >= 2 {
                var coords = parent.route.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                source.shape = MLNPolylineFeature(coordinates: &coords, count: UInt(coords.count))
            } else {
                source.shape = nil
            }
            if style.layer(withIdentifier: "rr-route-line") == nil {
                let ink = parent.routeColor ?? UIColor(hex: parent.skin.route)
                lastRouteColor = ink
                let glow = MLNLineStyleLayer(identifier: "rr-route-glow", source: source)
                glow.lineColor = NSExpression(forConstantValue: ink.withAlphaComponent(parent.skin.routeGlow))
                glow.lineWidth = NSExpression(forConstantValue: 18)
                glow.lineCap = NSExpression(forConstantValue: "round")
                glow.lineJoin = NSExpression(forConstantValue: "round")
                style.addLayer(glow)
                let casing = MLNLineStyleLayer(identifier: "rr-route-casing", source: source)
                casing.lineColor = NSExpression(forConstantValue: UIColor(hex: parent.skin.routeCasing))
                casing.lineWidth = NSExpression(forConstantValue: 9)
                casing.lineCap = NSExpression(forConstantValue: "round")
                casing.lineJoin = NSExpression(forConstantValue: "round")
                style.addLayer(casing)
                let line = MLNLineStyleLayer(identifier: "rr-route-line", source: source)
                line.lineColor = NSExpression(forConstantValue: ink)
                line.lineWidth = NSExpression(forConstantValue: 5)
                line.lineCap = NSExpression(forConstantValue: "round")
                line.lineJoin = NSExpression(forConstantValue: "round")
                style.addLayer(line)
            }
        }

        // MARK: The rides not chosen

        private func applyOptions(_ style: MLNStyle) {
            guard !parent.options.isEmpty || style.source(withIdentifier: "rr-options") != nil else { return }
            var hasher = Hasher()
            for option in parent.options {
                hasher.combine(option.id)
                hasher.combine(option.path.count)
            }
            let hash = hasher.finalize()
            guard hash != lastOptionsHash else { return }
            lastOptionsHash = hash
            let source = ensureSource(style, id: "rr-options")
            source.shape = MLNShapeCollectionFeature(shapes: parent.options.compactMap { option -> MLNPolylineFeature? in
                guard option.path.count >= 2 else { return nil }
                var coords = option.path.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                let line = MLNPolylineFeature(coordinates: &coords, count: UInt(coords.count))
                line.attributes = ["option": option.id]
                return line
            })
            guard style.layer(withIdentifier: "rr-options-line") == nil else { return }
            let casing = MLNLineStyleLayer(identifier: "rr-options-casing", source: source)
            casing.lineColor = NSExpression(forConstantValue: UIColor(hex: parent.skin.routeCasing, alpha: 0.9))
            casing.lineWidth = NSExpression(forConstantValue: 8)
            let line = MLNLineStyleLayer(identifier: "rr-options-line", source: source)
            line.lineColor = NSExpression(forConstantValue: UIColor(hex: parent.skin.other))
            line.lineWidth = NSExpression(forConstantValue: 4.5)
            for layer in [casing, line] {
                layer.lineCap = NSExpression(forConstantValue: "round")
                layer.lineJoin = NSExpression(forConstantValue: "round")
                if let chosen = style.layer(withIdentifier: "rr-route-glow") {
                    style.insertLayer(layer, below: chosen)
                } else {
                    style.addLayer(layer)
                }
            }
        }

        // MARK: Guide line and reach

        /// Dashed ink, so it cannot be mistaken for the route: it says "that way", not "this road".
        private func applyGuide(_ style: MLNStyle) {
            var hasher = Hasher()
            hasher.combine(parent.guide)
            let hash = hasher.finalize()
            guard hash != lastGuideHash else { return }
            lastGuideHash = hash
            let source = ensureSource(style, id: "rr-guide")
            if parent.guide.count >= 2 {
                var coords = parent.guide.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                source.shape = MLNPolylineFeature(coordinates: &coords, count: UInt(coords.count))
            } else {
                source.shape = nil
            }
            if style.layer(withIdentifier: "rr-guide-line") == nil {
                let casing = MLNLineStyleLayer(identifier: "rr-guide-casing", source: source)
                casing.lineColor = NSExpression(forConstantValue: UIColor.white.withAlphaComponent(0.9))
                casing.lineWidth = NSExpression(forConstantValue: 6)
                style.addLayer(casing)
                let line = MLNLineStyleLayer(identifier: "rr-guide-line", source: source)
                line.lineColor = NSExpression(forConstantValue: UIColor(hex: parent.skin.guide))
                line.lineWidth = NSExpression(forConstantValue: 3)
                line.lineDashPattern = NSExpression(forConstantValue: [2, 1.5])
                style.addLayer(line)
            }
        }

        /// The ring the player can reach within: anything inside it can be opened or picked up.
        private func applyReach(_ style: MLNStyle) {
            var hasher = Hasher()
            hasher.combine(parent.reach)
            let hash = hasher.finalize()
            guard hash != lastReachHash else { return }
            lastReachHash = hash
            let source = ensureSource(style, id: "rr-reach")
            if let reach = parent.reach, reach.meters > 0 {
                var coords = stride(from: 0.0, through: 360.0, by: 7.5).map { bearing -> CLLocationCoordinate2D in
                    let point = GeoMath.destination(from: reach.center, bearingDegrees: bearing, distanceMeters: reach.meters)
                    return CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
                }
                source.shape = MLNPolygonFeature(coordinates: &coords, count: UInt(coords.count))
            } else {
                source.shape = nil
            }
            if style.layer(withIdentifier: "rr-reach-fill") == nil {
                let fill = MLNFillStyleLayer(identifier: "rr-reach-fill", source: source)
                fill.fillColor = NSExpression(forConstantValue: UIColor(hex: parent.skin.explored, alpha: 0.12))
                style.addLayer(fill)
                let line = MLNLineStyleLayer(identifier: "rr-reach-line", source: source)
                line.lineColor = NSExpression(forConstantValue: UIColor(hex: parent.skin.explored, alpha: 0.7))
                line.lineWidth = NSExpression(forConstantValue: 1.5)
                line.lineDashPattern = NSExpression(forConstantValue: [3, 2])
                style.addLayer(line)
            }
        }

        /// A lair (0.8.0): its seven tiles outlined in sage, the visited ones washed in.
        private func applyLair(_ style: MLNStyle) {
            var hasher = Hasher()
            hasher.combine(parent.lairTiles)
            let hash = hasher.finalize()
            guard hash != lastLairHash else { return }
            lastLairHash = hash
            let source = ensureSource(style, id: "rr-lair")
            let tiles: [MLNPolygonFeature] = parent.lairTiles.compactMap { tile in
                guard tile.outline.count >= 3 else { return nil }
                var coords = tile.outline.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                if let first = coords.first { coords.append(first) }
                let feature = MLNPolygonFeature(coordinates: &coords, count: UInt(coords.count))
                feature.attributes = ["visited": tile.visited ? 1 : 0]
                return feature
            }
            source.shape = MLNShapeCollectionFeature(shapes: tiles)
            if style.layer(withIdentifier: "rr-lair-fill") == nil {
                let fill = MLNFillStyleLayer(identifier: "rr-lair-fill", source: source)
                fill.fillColor = NSExpression(forConstantValue: UIColor(hex: parent.skin.explored, alpha: 0.38))
                fill.predicate = NSPredicate(format: "visited == 1")
                let line = MLNLineStyleLayer(identifier: "rr-lair-line", source: source)
                line.lineColor = NSExpression(forConstantValue: UIColor(hex: parent.skin.explored, alpha: 0.9))
                line.lineWidth = NSExpression(forConstantValue: 2)
                line.lineJoin = NSExpression(forConstantValue: "round")
                if let firstLabel = style.layers.first(where: { $0 is MLNSymbolStyleLayer }) {
                    style.insertLayer(fill, below: firstLabel)
                    style.insertLayer(line, below: firstLabel)
                } else {
                    style.addLayer(fill)
                    style.addLayer(line)
                }
            }
        }

        /// New tiles washed in orange, stronger where the ride goes, and explored ones in sage.
        private func applyTiles(_ style: MLNStyle) {
            var hasher = Hasher()
            hasher.combine(parent.tiles)
            let hash = hasher.finalize()
            guard hash != lastTilesHash else { return }
            lastTilesHash = hash
            let source = ensureSource(style, id: "rr-tiles")
            let shapes: [MLNPolygonFeature] = parent.tiles.compactMap { tile in
                guard tile.outline.count >= 3 else { return nil }
                var coords = tile.outline.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                if let first = coords.first { coords.append(first) }
                let feature = MLNPolygonFeature(coordinates: &coords, count: UInt(coords.count))
                feature.attributes = ["standing": tile.standing.rawValue]
                return feature
            }
            source.shape = MLNShapeCollectionFeature(shapes: shapes)
            guard style.layer(withIdentifier: "rr-tiles-fill") == nil else { return }
            let unread = parent.skin.unread ?? parent.skin.fresh
            let fill = MLNFillStyleLayer(identifier: "rr-tiles-fill", source: source)
            fill.fillColor = NSExpression(
                format: "TERNARY(standing == 'explored', %@, TERNARY(standing == 'onTheWay', %@, %@))",
                UIColor(hex: parent.skin.explored, alpha: parent.skin.unread == nil ? 0.34 : 0), UIColor(hex: parent.skin.fresh, alpha: 0.30), UIColor(hex: unread, alpha: 0.10)
            )
            let line = MLNLineStyleLayer(identifier: "rr-tiles-line", source: source)
            line.lineColor = NSExpression(
                format: "TERNARY(standing == 'explored', %@, TERNARY(standing == 'onTheWay', %@, %@))",
                UIColor(hex: unread == parent.skin.fresh ? parent.skin.explored : unread, alpha: 0.55), UIColor(hex: parent.skin.fresh, alpha: 0.75), UIColor(hex: unread, alpha: 0.75)
            )
            line.lineWidth = NSExpression(forConstantValue: 1.4)
            line.lineJoin = NSExpression(forConstantValue: "round")
            // Under the ride's own line when there is one, and always under the labels.
            let above = style.layers.first { $0.identifier.hasPrefix("rr-") && $0.identifier.contains("route") }
                ?? style.layers.first { $0 is MLNSymbolStyleLayer }
            if let above {
                style.insertLayer(fill, below: above)
                style.insertLayer(line, below: above)
            } else {
                style.addLayer(fill)
                style.addLayer(line)
            }
        }

        /// The route in the ink worn (0.9.0): the line and its glow take its colour.
        private func applyRouteColor(_ style: MLNStyle) {
            let color = parent.routeColor ?? UIColor(hex: parent.skin.route)
            guard color != lastRouteColor else { return }
            lastRouteColor = color
            (style.layer(withIdentifier: "rr-route-line") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: color)
            (style.layer(withIdentifier: "rr-route-glow") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: color.withAlphaComponent(parent.skin.routeGlow))
            (style.layer(withIdentifier: "rr-traces-line") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: color.withAlphaComponent(0.75))
        }

        /// Every journey of the year at once (0.9.0, the Atlas): thin lines in the ink.
        private func applyTraces(_ style: MLNStyle) {
            var hasher = Hasher()
            hasher.combine(parent.traces.count)
            for trace in parent.traces {
                hasher.combine(trace.count)
                hasher.combine(trace.first)
            }
            let hash = hasher.finalize()
            guard hash != lastTracesHash else { return }
            lastTracesHash = hash
            let source = ensureSource(style, id: "rr-traces")
            let lines: [MLNPolylineFeature] = parent.traces.compactMap { trace in
                guard trace.count >= 2 else { return nil }
                var coords = trace.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                return MLNPolylineFeature(coordinates: &coords, count: UInt(coords.count))
            }
            source.shape = MLNShapeCollectionFeature(shapes: lines)
            if style.layer(withIdentifier: "rr-traces-line") == nil {
                let casing = MLNLineStyleLayer(identifier: "rr-traces-casing", source: source)
                casing.lineColor = NSExpression(forConstantValue: UIColor(hex: parent.skin.routeCasing, alpha: 0.6))
                casing.lineWidth = NSExpression(forConstantValue: 4)
                casing.lineCap = NSExpression(forConstantValue: "round")
                casing.lineJoin = NSExpression(forConstantValue: "round")
                let line = MLNLineStyleLayer(identifier: "rr-traces-line", source: source)
                line.lineColor = NSExpression(forConstantValue: (parent.routeColor ?? UIColor(hex: parent.skin.route)).withAlphaComponent(0.75))
                line.lineWidth = NSExpression(forConstantValue: 2.2)
                line.lineCap = NSExpression(forConstantValue: "round")
                line.lineJoin = NSExpression(forConstantValue: "round")
                style.addLayer(casing)
                style.addLayer(line)
            }
        }

        /// District names (0.9.0): quiet ink lettering, only zoomed out, in the style's own font.
        private func applyLabels(_ style: MLNStyle) {
            var hasher = Hasher()
            hasher.combine(parent.labels)
            hasher.combine(parent.labelsBelowZoom)
            let hash = hasher.finalize()
            guard hash != lastLabelsHash else { return }
            lastLabelsHash = hash
            let source = ensureSource(style, id: "rr-labels")
            let points: [MLNPointFeature] = parent.labels.map { label in
                let point = MLNPointFeature()
                point.coordinate = CLLocationCoordinate2D(latitude: label.coordinate.latitude, longitude: label.coordinate.longitude)
                point.attributes = ["name": label.text]
                return point
            }
            source.shape = MLNShapeCollectionFeature(shapes: points)
            let existing = style.layer(withIdentifier: "rr-labels-text") as? MLNSymbolStyleLayer
            let layer = existing ?? MLNSymbolStyleLayer(identifier: "rr-labels-text", source: source)
            layer.maximumZoomLevel = Float(parent.labelsBelowZoom)
            guard existing == nil else { return }
            layer.text = NSExpression(forKeyPath: "name")
            if let fonts = style.layers.compactMap({ ($0 as? MLNSymbolStyleLayer)?.textFontNames }).first {
                layer.textFontNames = fonts
            }
            layer.textFontSize = NSExpression(forConstantValue: 13)
            layer.textColor = NSExpression(forConstantValue: UIColor(hex: parent.skin.text, alpha: 0.85))
            layer.textHaloColor = NSExpression(forConstantValue: UIColor(hex: parent.skin.halo, alpha: 0.9))
            layer.textHaloWidth = NSExpression(forConstantValue: 1.5)
            layer.textLetterSpacing = NSExpression(forConstantValue: 0.08)
            layer.textTransform = NSExpression(forConstantValue: "uppercase")
            layer.textAllowsOverlap = NSExpression(forConstantValue: false)
            style.addLayer(layer)
        }

        /// Two alternatives often have the same number of points, and comparing counts
        /// left the previous route drawn under the one the rider had just picked.
        private func routeHash() -> Int {
            var hasher = Hasher()
            hasher.combine(parent.route.count)
            hasher.combine(parent.route.first)
            hasher.combine(parent.route.last)
            if parent.route.count > 8 {
                for index in stride(from: 0, to: parent.route.count, by: parent.route.count / 8) {
                    hasher.combine(parent.route[index])
                }
            }
            return hasher.finalize()
        }

        private func ensureSource(_ style: MLNStyle, id: String) -> MLNShapeSource {
            if let existing = style.source(withIdentifier: id) as? MLNShapeSource { return existing }
            let source = MLNShapeSource(identifier: id, shape: nil, options: nil)
            style.addSource(source)
            return source
        }

        // MARK: Markers

        private func applyMarkers(_ mapView: MLNMapView) {
            // Keep the first of any duplicate ids rather than trapping on them.
            let wanted = Dictionary(parent.markers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            // Comparing the whole marker, not just its id: a stop that becomes the
            // selected one changes how it is drawn under the same id.
            for (id, entry) in markers where wanted[id] != entry.marker {
                mapView.removeAnnotation(entry.annotation)
                markers[id] = nil
            }
            for (id, marker) in wanted where markers[id] == nil {
                let annotation = MLNPointAnnotation()
                annotation.coordinate = CLLocationCoordinate2D(latitude: marker.coordinate.latitude, longitude: marker.coordinate.longitude)
                annotation.title = marker.title
                annotation.subtitle = marker.inReach ? "\(marker.kind.spoken), within reach" : marker.kind.spoken
                // Recorded before it is added: the map asks for the annotation's view
                // inside `addAnnotation`, and an unknown marker gets a default red pin.
                markers[id] = (marker, annotation)
                mapView.addAnnotation(annotation)
            }
        }

        func mapView(_ mapView: MLNMapView, viewFor annotation: MLNAnnotation) -> MLNAnnotationView? {
            if annotation is MLNUserLocation {
                let rider = RiderLocationView(frame: LookStyle.MarkerFrame(parent.riderFrame))
                riderView = rider
                return rider
            }
            guard let marker = marker(for: annotation) else { return nil }
            if marker.kind.isPlanPin {
                let pin = PlanPinView(kind: marker.kind, number: marker.number, movable: marker.draggable)
                pin.onMoved = { [weak self, weak annotation] in
                    guard let self, let to = annotation?.coordinate else { return }
                    self.parent.onMarkerMoved?(marker, Coordinate(latitude: to.latitude, longitude: to.longitude))
                }
                return pin
            }
            let identifier = "\(parent.skin.name)-marker-\(marker.kind.rawValue)-\(marker.mark?.id ?? "none")\(marker.inReach ? "-reach" : "")"
            return mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                ?? MarkerAnnotationView(reuseIdentifier: identifier, kind: marker.kind, inReach: marker.inReach, mark: marker.mark)
        }

        private func marker(for annotation: MLNAnnotation) -> MapMarker? {
            guard let point = annotation as? MLNPointAnnotation else { return nil }
            return markers.values.first { $0.annotation === point }?.marker
        }

        func mapView(_ mapView: MLNMapView, annotationCanShowCallout annotation: MLNAnnotation) -> Bool { false }

        func mapView(_ mapView: MLNMapView, didSelect annotation: MLNAnnotation) {
            guard let marker = marker(for: annotation) else { return }
            parent.onMarkerTap?(marker)
            mapView.deselectAnnotation(annotation, animated: false)
        }

        // MARK: Taps (places, dropped pins)

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let mapView = gesture.view as? MLNMapView else { return }
            let point = gesture.location(in: mapView)
            // A tap on a marker is handled by didSelect; don't also treat it as a map tap.
            for entry in markers.values {
                let at = mapView.convert(entry.annotation.coordinate, toPointTo: mapView)
                if hypot(at.x - point.x, at.y - point.y) < 22 { return }
            }
            if let onOptionTap = parent.onOptionTap, !parent.options.isEmpty {
                let finger = CGRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32)
                let hit = mapView.visibleFeatures(in: finger, styleLayerIdentifiers: ["rr-options-line"]).first
                if let id = hit?.attribute(forKey: "option") as? String { return onOptionTap(id) }
            }
            guard let onMapTap = parent.onMapTap else { return }
            let coordinate = mapView.convert(point, toCoordinateFrom: mapView)
            onMapTap(Coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude), poi(at: point, in: mapView))
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let mapView = gesture.view as? MLNMapView else { return }
            // A finger held on a pin is picking the pin up, not dropping another.
            let point = gesture.location(in: mapView)
            for entry in markers.values where entry.marker.draggable {
                let at = mapView.convert(entry.annotation.coordinate, toPointTo: mapView)
                if hypot(at.x - point.x, at.y - point.y) < 28 { return }
            }
            let coordinate = mapView.convert(gesture.location(in: mapView), toCoordinateFrom: mapView)
            parent.onLongPress?(Coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude))
        }

        /// The named POI label nearest the finger, from the style's "poi" source layer.
        private func poi(at point: CGPoint, in mapView: MLNMapView) -> MapFeature? {
            guard !poiLayerIds.isEmpty else { return nil }
            let area = CGRect(x: point.x - 18, y: point.y - 18, width: 36, height: 36)
            let nearest = mapView.visibleFeatures(in: area, styleLayerIdentifiers: poiLayerIds)
                .compactMap { feature -> (MLNFeature, String, CGFloat)? in
                    guard let name = feature.attribute(forKey: "name") as? String, !name.isEmpty else { return nil }
                    let at = mapView.convert(feature.coordinate, toPointTo: mapView)
                    return (feature, name, hypot(at.x - point.x, at.y - point.y))
                }
                .min { $0.2 < $1.2 }
            guard let (feature, name, _) = nearest else { return nil }
            return MapFeature(
                name: name,
                kind: feature.attribute(forKey: "class") as? String,
                subkind: feature.attribute(forKey: "subclass") as? String,
                coordinate: Coordinate(latitude: feature.coordinate.latitude, longitude: feature.coordinate.longitude)
            )
        }
    }
}

/// Every marker is a mark (RoadsAndRunesArt): a paper token with an ink ring and
/// what the thing is drawn on it — a creature, a chest, a scroll for a quest, a
/// tavern sign for a pub — so the map and the cards show the same faces. Within
/// reach a thing grows and takes a gold ring: this one can be had now.
final class MarkerAnnotationView: MLNAnnotationView {
    /// Gold, for what is within reach.
    private static let gold = UIColor(red: 0xD9 / 255, green: 0xA6 / 255, blue: 0x21 / 255, alpha: 1)

    init(reuseIdentifier: String, kind: MapMarker.Kind, inReach: Bool = false, mark: Mark? = nil) {
        super.init(reuseIdentifier: reuseIdentifier)
        let size = Self.size(kind) + (inReach ? 6 : 0)
        // The token is small on a map; the thing a thumb has to hit is not.
        let touch = max(size, 44)
        frame = CGRect(x: 0, y: 0, width: touch, height: touch)
        let face = UIImageView(frame: bounds.insetBy(dx: (touch - size) / 2, dy: (touch - size) / 2))
        face.image = MarkImageCache.shared.image(mark ?? Self.fallback(kind), size: size)
        face.isUserInteractionEnabled = false
        addSubview(face)
        if inReach {
            let ring = CAShapeLayer()
            ring.path = UIBezierPath(ovalIn: face.frame.insetBy(dx: -3, dy: -3)).cgPath
            ring.fillColor = UIColor.clear.cgColor
            ring.strokeColor = Self.gold.cgColor
            ring.lineWidth = 3
            layer.addSublayer(ring)
        }
    }

    required init?(coder: NSCoder) { nil }

    private static func size(_ kind: MapMarker.Kind) -> CGFloat {
        switch kind {
        case .legend: return 50
        case .planStart, .planVia, .planEnd: return 36
        case .monster, .bounty, .chest, .questActive, .stopActive, .place: return 38
        case .lair: return 34
        case .collectable, .quest, .objective, .objectiveDone, .stop: return 32
        case .discovery, .result: return 28
        case .poi: return 24
        }
    }

    /// What a marker shows when the caller gave it no face of its own.
    private static func fallback(_ kind: MapMarker.Kind) -> Mark {
        switch kind {
        case .monster: return .creature(Sigil(nil))
        case .bounty: return .creature(Sigil(nil), bounty: true)
        case .legend: return .legend(icon: nil)
        case .lair: return .lair
        case .chest: return .chest(tier: 1)
        case .collectable: return .token(.runeStone)
        case .quest, .questActive: return .quest
        case .objective: return .objective
        case .objectiveDone: return .token(.flag, ring: .sage)
        case .discovery: return .mystery
        case .stop, .stopActive, .poi, .result: return .place("PLACE")
        case .place, .planStart, .planVia, .planEnd: return .token(.pin, ring: .terracotta)
        }
    }
}

extension MapMarker.Kind {
    var isPlanPin: Bool { self == .planStart || self == .planVia || self == .planEnd }
}

/// One of a plan's own places (0.10.0): a flag where it starts and ends, a number for
/// each place it goes through. Held, it lifts off the map and goes where the finger goes.
final class PlanPinView: MLNAnnotationView {
    var onMoved: (() -> Void)?
    private let face = UILabel()

    init(kind: MapMarker.Kind, number: Int?, movable: Bool) {
        super.init(reuseIdentifier: nil)
        frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        face.frame = bounds.insetBy(dx: 5, dy: 5)
        face.textAlignment = .center
        face.textColor = UIColor(hex: SkinMap.worn.riderRing)
        face.font = UIFont(name: "Figtree-Bold", size: 16) ?? .boldSystemFont(ofSize: 16)
        face.backgroundColor = UIColor(hex: kind == .planStart ? (SkinMap.worn.explored) : (SkinMap.worn.guide == 0xFFF6E4 ? 0xFFB454 : SkinMap.worn.guide))
        face.layer.cornerRadius = 17
        face.layer.borderColor = UIColor(hex: SkinMap.worn.riderRing).cgColor
        face.layer.borderWidth = 2.5
        face.layer.masksToBounds = true
        switch kind {
        case .planVia: face.text = number.map(String.init) ?? "•"
        default:
            let flag = NSTextAttachment()
            let size = UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)
            flag.image = UIImage(systemName: kind == .planStart ? "flag.fill" : "flag.checkered", withConfiguration: size)?
                .withTintColor(UIColor(hex: SkinMap.worn.riderRing), renderingMode: .alwaysOriginal)
            face.attributedText = NSAttributedString(attachment: flag)
        }
        addSubview(face)
        layer.shadowColor = UIColor(hex: 0x201E1D).cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 2)
        isDraggable = movable
    }

    required init?(coder: NSCoder) { nil }

    override func setDragState(_ dragState: MLNAnnotationViewDragState, animated: Bool) {
        super.setDragState(dragState, animated: animated)
        switch dragState {
        case .starting:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            UIView.animate(withDuration: 0.15) { self.face.transform = CGAffineTransform(translationX: 0, y: -14).scaledBy(x: 1.25, y: 1.25) }
        case .ending, .canceling:
            UIView.animate(withDuration: 0.15) { self.face.transform = .identity }
            // The annotation takes its new place as this returns.
            if dragState == .ending { DispatchQueue.main.async { [weak self] in self?.onMoved?() } }
        default: break
        }
    }
}

/// "You are here": a terracotta circle on a paper ring with a soft halo, with a beak
/// pointing the way the rider is facing — their course while they are moving, the
/// compass while they are stopped, and nothing at all when neither is known.
final class RiderLocationView: MLNUserLocationAnnotationView {
    private let halo = CALayer()
    private let dot = CALayer()
    private let beak = CAShapeLayer()
    /// The frame worn round the dot (0.9.0); plain is the paper ring the dot always had.
    private let frameLayer = CALayer()
    private var worn: LookStyle.MarkerFrame = .plain

    init(frame markerFrame: LookStyle.MarkerFrame = .plain) {
        super.init(frame: CGRect(x: 0, y: 0, width: 52, height: 52))
        halo.frame = bounds.insetBy(dx: 4, dy: 4)
        halo.cornerRadius = 22
        halo.backgroundColor = UIColor(hex: SkinMap.worn.rider, alpha: 0.28).cgColor
        // Added before the dot so the dot covers its base; rotated about the centre,
        // which is the coordinate itself.
        beak.frame = bounds
        beak.path = Self.beak(in: bounds)
        beak.fillColor = UIColor(hex: SkinMap.worn.rider).cgColor
        beak.strokeColor = UIColor(hex: SkinMap.worn.riderRing).cgColor
        beak.lineWidth = 2
        beak.lineJoin = .round
        beak.isHidden = true
        dot.frame = CGRect(x: 15, y: 15, width: 22, height: 22)
        dot.cornerRadius = 11
        dot.backgroundColor = UIColor(hex: SkinMap.worn.rider).cgColor
        dot.borderColor = UIColor(hex: SkinMap.worn.riderRing).cgColor
        dot.borderWidth = 4
        dot.shadowColor = UIColor(hex: 0x201E1D).cgColor
        dot.shadowOpacity = 0.9
        dot.shadowOffset = .zero
        dot.shadowRadius = 0.6
        layer.addSublayer(halo)
        layer.addSublayer(beak)
        frameLayer.frame = bounds
        layer.addSublayer(frameLayer)
        layer.addSublayer(dot)
        apply(frame: markerFrame, force: true)
    }

    required init?(coder: NSCoder) { nil }

    /// Draws the frame worn round the dot: nothing more for plain, a rope, a laurel or runic notches.
    func apply(frame markerFrame: LookStyle.MarkerFrame, force: Bool = false) {
        guard force || markerFrame != worn else { return }
        worn = markerFrame
        frameLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        guard markerFrame != .plain else { return }
        let ring = dot.frame.insetBy(dx: -3, dy: -3)
        for stroke in RiderFrameDrawing.strokes(markerFrame, ring: ring) {
            let shape = CAShapeLayer()
            shape.path = stroke.path.cgPath
            shape.fillColor = UIColor.clear.cgColor
            shape.strokeColor = stroke.color.cgColor
            shape.lineWidth = stroke.style.lineWidth
            shape.lineCap = stroke.style.lineCap == .round ? .round : .butt
            if !stroke.style.dash.isEmpty { shape.lineDashPattern = stroke.style.dash.map { NSNumber(value: Double($0)) } }
            frameLayer.addSublayer(shape)
        }
    }

    private static func beak(in bounds: CGRect) -> CGPath {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: bounds.midX, y: 1))
        path.addLine(to: CGPoint(x: bounds.midX + 9, y: 17))
        path.addLine(to: CGPoint(x: bounds.midX - 9, y: 17))
        path.close()
        return path.cgPath
    }

    override func update() {
        guard let bearing = travelDirection else {
            beak.isHidden = true
            return
        }
        beak.isHidden = false
        // Relative to the map's own rotation: in navigation the map turns with the
        // rider, and the beak must keep pointing up rather than turning twice.
        let radians = (bearing - (mapView?.direction ?? 0)) * .pi / 180
        CATransaction.begin()
        CATransaction.setDisableActions(true)  // no spinning the long way round
        beak.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(radians)))
        CATransaction.commit()
    }

    /// A course needs movement to mean anything; a heading needs the compass. A rider
    /// standing still with neither gets a plain dot instead of a confident lie.
    private var travelDirection: CLLocationDirection? {
        if let location = userLocation?.location, location.course >= 0, location.speed > 0.7 {
            return location.course
        }
        if let heading = userLocation?.heading?.trueHeading, heading >= 0 {
            return heading
        }
        return nil
    }
}

extension MLNMapView {
    /// A preview map inside a scroll view: taps still select markers, but pans,
    /// pinches and rotations belong to the page, not the map.
    func applyInteraction(_ enabled: Bool) {
        guard isScrollEnabled != enabled else { return }
        isScrollEnabled = enabled
        isZoomEnabled = enabled
        isRotateEnabled = enabled
        isPitchEnabled = enabled
    }
}
