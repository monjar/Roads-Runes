import MapKit
import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// What a chip opens.
enum PlanSheet: Identifiable {
    case activity, start, destination, distance, surface
    case details(PlanOption)

    var id: String {
        switch self {
        case .activity: return "activity"
        case .start: return "start"
        case .destination: return "destination"
        case .distance: return "distance"
        case .surface: return "surface"
        case .details(let option): return option.id.uuidString
        }
    }
}

/// How a plan's settings read on a chip.
enum PlanWords {
    static let any = "Any"

    static func distance(_ km: Double?, units: Units) -> String {
        guard let km else { return any }
        return "\(whole(km, units)) \(UnitFormatter(units: units).distanceUnitLabel)"
    }

    /// The length as it was asked for: a time, a range, a limit or one distance.
    static func length(_ state: PlanState?, units: Units) -> String {
        guard let state else { return any }
        if let minutes = state.minutes.map({ Int($0.rounded()) }) {
            let parts = [minutes >= 60 ? "\(minutes / 60) h" : nil, minutes % 60 > 0 ? "\(minutes % 60) min" : nil]
            return parts.compactMap { $0 }.joined(separator: " ")
        }
        switch (state.distanceMinKm, state.distanceMaxKm) {
        case (let low?, let high?): return "\(whole(low, units)) to \(distance(high, units: units))"
        case (nil, let high?): return "Up to \(distance(high, units: units))"
        case (let low?, nil): return "\(distance(low, units: units)) or more"
        case (nil, nil): return distance(state.distanceKm, units: units)
        }
    }

    private static func whole(_ km: Double, _ units: Units) -> Int {
        Int(UnitFormatter(units: units).distanceValue(meters: km * 1000).rounded())
    }

    static func shape(_ loop: Bool?) -> String { loop.map { $0 ? "Loop" : "One way" } ?? any }

    static let surfaces: [(key: WritableKeyPath<PlanSurface, Double?>, name: String, noun: String)] = [
        (\.road, "Road", "road"), (\.bikeLanes, "Bike lanes", "bike lanes"), (\.gravel, "Gravel", "gravel"), (\.offroad, "Off-road", "off-road"),
    ]

    /// None, some or most of a ride; what was typed ("60% gravel") falls in one of them.
    enum Share: Double, CaseIterable {
        case none = 0, some = 0.35, most = 0.75

        init(_ share: Double) { self = share <= 0.05 ? .none : share < 0.55 ? .some : .most }

        var name: String { self == .none ? "None" : self == .some ? "Some" : "Most" }
        func of(_ noun: String) -> String { self == .none ? "no \(noun)" : self == .some ? "some \(noun)" : "mostly \(noun)" }
    }

    static func surface(_ surface: PlanSurface) -> String {
        let said = surfaces.compactMap { kind in surface[keyPath: kind.key].map { Share($0).of(kind.noun) } }
        guard let first = said.first else { return any }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + said.dropFirst()).joined(separator: ", ")
    }

    static func stop(_ wish: PlanStopWish) -> String {
        let names: [String: (String, String)] = [
            "PUB": ("pub", "pubs"), "CAFE": ("café", "cafés"), "FOOD": ("place to eat", "places to eat"), "VIEWPOINT": ("viewpoint", "viewpoints"),
            "NATURE": ("park", "parks"), "HISTORICAL": ("old place", "old places"), "CULTURAL": ("museum or gallery", "museums or galleries"),
            "LANDMARK": ("landmark", "landmarks"), "TRAIL": ("trail", "trails"), "BAKERY": ("bakery", "bakeries"),
            "ICE_CREAM": ("ice cream", "ice creams"), "BIKE_SHOP": ("bike shop", "bike shops"), "STATION": ("station", "stations"),
            "WATER": ("water tap", "water taps"), "TOILETS": ("toilet", "toilets"), "SHOP": ("shop", "shops"),
        ]
        let name = names[wish.kind] ?? ("stop", "stops")
        let one = "aeiou".contains(name.0.prefix(1)) ? "An" : "A"
        let what = wish.count == 1 ? "\(one) \(name.0)" : "\(wish.count) \(name.1)"
        return [what, wish.like.map { "(\($0))" }, wish.says].compactMap { $0 }.joined(separator: " ")
    }
}

/// The row of things a plan may have. Each reads "Any" until it is set.
struct PlanChips: View {
    let model: PathfinderModel
    @Binding var sheet: PlanSheet?

    var body: some View {
        let state = model.draft
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Start", state?.start.map { $0.name ?? "On the map" } ?? "Here", set: state?.start != nil, id: "start") { sheet = .start }
                chip("To", state?.destination.map { $0.name ?? "On the map" } ?? PlanWords.any, set: state?.destination != nil, id: "to") { sheet = .destination }
                chip("Distance", PlanWords.length(state, units: model.units), set: state?.distanceKm != nil, id: "distance") { sheet = .distance }
                Menu {
                    Button("Any") { model.edit { $0.loop = nil } }
                    Button("Loop") { model.edit { $0.loop = true } }
                    Button("One way") { model.edit { $0.loop = false } }
                } label: { face("Shape", PlanWords.shape(state?.loop), set: state?.loop != nil) }
                    .accessibilityIdentifier("planner.chip.shape")
                chip("Surface", PlanWords.surface(state?.surface ?? PlanSurface()), set: state?.surface.isAny == false, id: "surface") { sheet = .surface }
                chip(model.activity.verb, model.activity == .ride ? model.bike?.name ?? "Any bike" : "On foot", set: false, id: "activity") { sheet = .activity }
                if let state { said(state) }
            }
            .padding(.horizontal, 16)
        }
        // Two lines in a chip 48 points tall.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .disabled(state == nil && model.error == nil)
    }

    /// What only the conversation sets: shown, so that it can be taken off again.
    @ViewBuilder
    private func said(_ state: PlanState) -> some View {
        ForEach(Array(state.stops.enumerated()), id: \.offset) { index, wish in
            removable(PlanWords.stop(wish)) { $0.stops.remove(at: index) }
        }
        if let quiet = state.quiet { removable(quiet >= 0.5 ? "Quiet roads" : "Busy roads are fine") { $0.quiet = nil } }
        if let hills = state.hills { removable(hills >= 0.5 ? "Hills" : "Few hills") { $0.hills = nil } }
        if let scenic = state.scenic { removable(scenic >= 0.5 ? "Scenic" : "Views don't matter") { $0.scenic = nil } }
        ForEach(Array(state.avoid.enumerated()), id: \.offset) { index, road in
            removable("Not \(road.name)") { $0.avoid.remove(at: index) }
        }
    }

    private func removable(_ text: String, _ remove: @escaping (inout PlanState) -> Void) -> some View {
        Button { model.edit(remove) } label: {
            HStack(spacing: 8) {
                Text(text).font(Theme.Typography.text(14, .semibold)).lineLimit(1)
                Image(systemName: "xmark").font(.system(size: 10, weight: .heavy))
            }
            .foregroundStyle(Theme.Colors.sageText)
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(Theme.Colors.sageTint.opacity(0.96), in: RoundedRectangle(cornerRadius: Theme.Radius.fitted(16), style: .continuous))
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Remove \(text)")
        .accessibilityIdentifier("planner.said")
    }

    private func chip(_ name: String, _ value: String, set: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { face(name, value, set: set) }
            .buttonStyle(.pressable)
            .accessibilityIdentifier("planner.chip.\(id)")
    }

    private func face(_ name: String, _ value: String, set: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(Theme.Typography.text(11, relativeTo: .caption2)).foregroundStyle(set ? Theme.Colors.cream.opacity(0.75) : Theme.Colors.muted)
            Text(value).font(Theme.Typography.text(14, .semibold)).foregroundStyle(set ? Theme.Colors.cream : Theme.Colors.ink)
                .lineLimit(1).truncationMode(.tail)
        }
        .frame(maxWidth: 170, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(set ? Theme.Colors.ink : Theme.Colors.cream.opacity(0.94), in: RoundedRectangle(cornerRadius: Theme.Radius.fitted(16), style: .continuous))
        .shadow(color: Theme.Colors.ink.opacity(0.12), radius: 2, y: 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(value)")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - What the chips open

struct PlanSheetView: View {
    let sheet: PlanSheet
    let model: PathfinderModel

    var body: some View {
        switch sheet {
        case .start: PlacePickerSheet(model: model, isStart: true)
        case .destination: PlacePickerSheet(model: model, isStart: false)
        case .distance: DistanceSheet(model: model).presentationDetents([.height(290)])
        case .surface: SurfaceSheet(model: model).presentationDetents([.height(400), .large])
        case .activity: ActivitySheet(model: model).presentationDetents([.medium, .large])
        case .details(let option): RideDetailsSheet(option: option, units: model.units)
        }
    }
}

private struct SheetFrame<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var onDone: () -> Void = {}
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(title).font(Theme.Typography.title).foregroundStyle(Theme.Colors.ink)
                Spacer()
                Button("Done") {
                    onDone()
                    dismiss()
                }
                .buttonStyle(.inkPill)
                .accessibilityIdentifier("planner.sheet.done")
            }
            content
            Spacer(minLength: 0)
        }
        .padding(22)
        .pageGround()
        .presentationDragIndicator(.visible)
    }
}

private struct DistanceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let model: PathfinderModel
    @State private var shown: Double
    @State private var touched = false

    init(model: PathfinderModel) {
        self.model = model
        // Opens on the ride being looked at, which is what "a bit shorter" is shorter than.
        let km = model.draft?.distanceKm ?? model.selected.map { $0.route.distanceMeters / 1000 } ?? (model.activity == .ride ? 20 : 5)
        _shown = State(initialValue: UnitFormatter(units: model.units).distanceValue(meters: km * 1000).rounded())
        _touched = State(initialValue: model.draft?.distanceKm != nil)
    }

    private var formatter: UnitFormatter { UnitFormatter(units: model.units) }
    private var longest: Double { model.activity == .ride ? 150 : 40 }

    var body: some View {
        SheetFrame(title: "How far?", onDone: { if touched { set(shown) } }) {
            HStack {
                step("minus", by: -1)
                Spacer()
                Text(touched ? "\(Int(shown)) \(formatter.distanceUnitLabel)" : PlanWords.any)
                    .font(Theme.Typography.numberLarge).foregroundStyle(Theme.Colors.ink)
                    .accessibilityIdentifier("planner.distance.value")
                Spacer()
                step("plus", by: 1)
            }
            Slider(value: Binding(get: { shown }, set: { shown = $0; touched = true }), in: 1...longest, step: 1)
                .tint(Theme.Colors.terracotta)
                .accessibilityIdentifier("planner.distance.slider")
            Button("Any distance") {
                model.edit { $0.setDistance(nil) }
                dismiss()
            }
            .buttonStyle(.surfacePill)
        }
    }

    private func set(_ value: Double) {
        let km = value * (formatter.isImperial ? UnitFormatter.metersPerMile / 1000 : 1)
        model.edit { $0.setDistance((km * 10).rounded() / 10) }
    }

    private func step(_ symbol: String, by: Double) -> some View {
        IconCircleButton(symbol: symbol, background: Theme.Colors.surface, size: 48) {
            shown = min(longest, max(1, shown + by))
            touched = true
        }
        .accessibilityLabel(by > 0 ? "Longer" : "Shorter")
    }
}

private struct SurfaceSheet: View {
    let model: PathfinderModel
    @State private var surface: PlanSurface

    init(model: PathfinderModel) {
        self.model = model
        _surface = State(initialValue: model.draft?.surface ?? PlanSurface())
    }

    var body: some View {
        SheetFrame(title: "What to ride on?", onDone: { model.edit { $0.surface = surface } }) {
            ForEach(PlanWords.surfaces, id: \.name) { kind in
                HStack {
                    Text(kind.name).font(Theme.Typography.text(16, .semibold)).foregroundStyle(Theme.Colors.ink).frame(width: 92, alignment: .leading)
                    Picker(kind.name, selection: Binding(
                        get: { surface[keyPath: kind.key].map(PlanWords.Share.init) },
                        set: { surface[keyPath: kind.key] = $0?.rawValue }
                    )) {
                        Text(PlanWords.any).tag(PlanWords.Share?.none)
                        ForEach(PlanWords.Share.allCases, id: \.self) { Text($0.name).tag(PlanWords.Share?.some($0)) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("planner.surface.\(kind.noun)")
                }
            }
            Text("The ride gets as close as the roads there allow.")
                .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
        }
    }
}

private struct ActivitySheet: View {
    let model: PathfinderModel

    var body: some View {
        SheetFrame(title: "How are you going?") {
            Picker("Activity", selection: Binding(get: { model.activity }, set: { new in model.edit { $0.activity = new } })) {
                ForEach([Activity.ride, .run, .walk], id: \.self) { Text($0.verb).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("planner.activity")
            if model.activity == .ride {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.bikes) { bike in
                            Button { model.edit { $0.bikeId = bike.id } } label: {
                                HStack {
                                    Text(bike.name).font(Theme.Typography.text(16, .semibold)).foregroundStyle(Theme.Colors.ink)
                                    Spacer()
                                    if bike.id == model.bike?.id { Image(systemName: "checkmark").foregroundStyle(Theme.Colors.terracotta) }
                                }
                                .card()
                            }
                            .buttonStyle(.pressable)
                        }
                    }
                }
            }
        }
    }
}

/// Where a ride starts or ends: found by name, tapped on the map, or left open.
private struct PlacePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let model: PathfinderModel
    let isStart: Bool
    @State private var search = PlaceSearch()
    @State private var error: String?
    @FocusState private var writing: Bool

    var body: some View {
        SheetFrame(title: isStart ? "Start where?" : "Where to?") {
            TextField("Search places", text: $search.query)
                .font(Theme.Typography.text(17))
                .foregroundStyle(Theme.Colors.ink)
                .focused($writing)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .padding(.horizontal, 18)
                .frame(height: 52)
                .pillPanel()
                .accessibilityIdentifier("planner.place.search")
            if let error { ErrorLine(text: error) }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if search.query.isEmpty {
                        row("mappin.and.ellipse", "Pick on map", "Tap the spot yourself") {
                            model.picking = isStart ? .start : .destination
                            dismiss()
                        }
                        .accessibilityIdentifier("planner.place.map")
                        if isStart {
                            row("location.fill", "Where I am", nil) { set(nil) }
                        } else {
                            row("infinity", "Any", "Let the Pathfinder choose") { set(nil) }
                        }
                    }
                    ForEach(search.suggestions, id: \.self) { found in
                        row("mappin", found.title, found.subtitle.isEmpty ? nil : found.subtitle) { pick(found) }
                            .accessibilityIdentifier("planner.place.found")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear {
            // Places near the rider before those of the same name elsewhere.
            if let here = model.draft?.begins {
                search.focus(on: BoundingBox(minLat: here.latitude - 0.3, minLon: here.longitude - 0.45, maxLat: here.latitude + 0.3, maxLon: here.longitude + 0.45))
            }
        }
    }

    private func set(_ pin: PlanPin?) {
        if isStart { model.setStart(pin) } else { model.setDestination(pin) }
        dismiss()
    }

    private func pick(_ found: MKLocalSearchCompletion) {
        Task {
            do {
                guard let place = try await search.resolve(found) else { throw CocoaError(.fileNoSuchFile) }
                set(PlanPin(coordinate: place.coordinate, name: String(place.name.prefix(120))))
            } catch {
                self.error = "Couldn't open that place. Check your signal and try again."
            }
        }
    }

    private func row(_ symbol: String, _ title: String, _ subtitle: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.Colors.terracottaDeep).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.Typography.text(15, .semibold)).foregroundStyle(Theme.Colors.ink)
                    if let subtitle { Text(subtitle).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 11)
        }
        .buttonStyle(.pressable)
    }
}

/// Everything about one ride: how it did, its numbers, its hills and its stops.
private struct RideDetailsSheet: View {
    let option: PlanOption
    let units: Units
    @State private var focused: RoutePOI?

    var body: some View {
        ScrollView(showsIndicators: false) {
            SheetFrame(title: option.name) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(option.shortfallsFirst, id: \.self) { check in
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(check.text).foregroundStyle(check.met ? Theme.Colors.sageText : Theme.Colors.terracottaDeep)
                                if let why = check.why { Text(why).font(Theme.Typography.caption).foregroundStyle(Theme.Colors.inkSoft) }
                            }
                        } icon: {
                            Image(systemName: check.met ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .foregroundStyle(check.met ? Theme.Colors.sageText : Theme.Colors.terracottaDeep)
                        }
                        .font(Theme.Typography.text(14))
                    }
                }
                RouteDetailPanel(
                    route: option.route, units: units,
                    camera: MapCamera(fit: option.route.path, padding: UIEdgeInsets(top: 26, left: 22, bottom: 46, right: 22)),
                    focused: focused,
                    onFocus: { stop in withAnimation(.snappy) { focused = stop } },
                    onClearStop: { withAnimation(.snappy) { focused = nil } }
                )
            }
        }
        .pageGround()
    }
}
