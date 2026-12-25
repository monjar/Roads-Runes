import RoadsAndRunesCore
import SwiftUI

/// The chosen route's facts (design 3a): four tiles, the elevation profile with
/// the longest climb highlighted, then the stops.
struct RouteDetailPanel: View {
    let route: RouteOption
    let units: Units
    var camera: MapCamera?
    var focused: RoutePOI?
    var onFocus: (RoutePOI) -> Void = { _ in }
    var onClearStop: () -> Void = {}

    private var formatter: UnitFormatter { UnitFormatter(units: units) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RouteMapPreview(
                route: route,
                camera: camera,
                focused: focused,
                units: units,
                onSelect: onFocus,
                onClearFocus: onClearStop
            )
            HStack(spacing: 8) {
                FactTile(value: formatter.distance(meters: route.distanceMeters), label: "Distance")
                FactTile(value: formatter.duration(seconds: Double(route.estimatedDurationSeconds)), label: "Time")
                FactTile(value: formatter.elevation(meters: route.elevationGainMeters), label: "Climbing")
                FactTile(value: "\(Int((route.surface.gravel + route.surface.trail) * 100))%", label: "Gravel")
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Elevation").font(Theme.Typography.text(13, .semibold)).foregroundStyle(Theme.Colors.ink)
                    Spacer()
                    Text("Highest \(formatter.elevation(meters: route.highestPointMeters)) · steepest \(Int(route.maxGradientPercent.rounded()))%")
                        .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                }
                ElevationSparkline(samples: route.elevationSamples, highlight: route.longestClimb).frame(height: 72)
                HStack {
                    Text("0")
                    Spacer()
                    Text(formatter.distance(meters: route.distanceMeters / 2))
                    Spacer()
                    Text(formatter.distance(meters: route.distanceMeters))
                }
                .font(Theme.Typography.text(10, relativeTo: .caption2)).foregroundStyle(Theme.Colors.mutedLight)
            }
            if let climb = route.longestClimb {
                HStack {
                    Label("Longest climb \(formatter.distance(meters: climb.lengthMeters)) · \(String(format: "%.1f", climb.averageGradientPercent))% avg", systemImage: "arrow.up.right")
                    Spacer()
                    Text("at \(formatter.distance(meters: climb.startMeters))")
                }
                .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
            }
            if !route.pois.isEmpty {
                Text("Stops on the way")
                    .font(Theme.Typography.text(13, .semibold))
                    .foregroundStyle(Theme.Colors.ink)
                    .padding(.top, 2)
            }
            ForEach(route.pois.prefix(6)) { poi in
                Button {
                    if poi.id == focused?.id { onClearStop() } else { onFocus(poi) }
                } label: {
                    RouteStopRow(poi: poi, units: units, selected: poi.id == focused?.id)
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("routeStop")
                .accessibilityValue(poi.category.rawValue.lowercased())
            }
        }
    }
}
