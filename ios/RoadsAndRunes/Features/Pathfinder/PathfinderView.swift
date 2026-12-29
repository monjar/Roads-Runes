import RoadsAndRunesArt
import RoadsAndRunesCore
import SwiftUI

/// The planner (0.10.0): one map with every ride on it, a row of things that may be set
/// and read "Any" until they are, and one box to say the rest in. Nothing is required.
struct PathfinderView: View {
    @Environment(AppContainer.self) private var container
    let subject: PathfinderSubject
    @State private var model: PathfinderModel?

    init(_ subject: PathfinderSubject = .open) { self.subject = subject }

    var body: some View {
        ZStack {
            PageGround().ignoresSafeArea()
            if let model { PathfinderScreen(model: model) } else { ProgressView().tint(Theme.Colors.terracotta) }
        }
        .task {
            guard model == nil else { return }
            let model = PathfinderModel(subject: subject, container: container)
            self.model = model
            await model.open()
        }
    }
}

private struct PathfinderScreen: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: PathfinderModel
    @State private var text = ""
    @State private var sheet: PlanSheet?
    /// A spot held or a place tapped on the map, waiting to be told what it is for.
    @State private var spot: Spot?
    @State private var pin: PlanPin?
    @State private var showsAllMessages = false
    @State private var export: ExportRequest?
    @State private var typing = TypingConsent.read()
    /// Typed, and waiting for the rider to know who reads it.
    @State private var held: String?
    @State private var panelHeight: CGFloat = 0
    @FocusState private var writing: Bool

    struct Spot: Identifiable {
        let id = UUID()
        let coordinate: Coordinate
        var name: String?
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            map.ignoresSafeArea().clockShade()
            VStack(spacing: 10) {
                topBar
                if model.canPlan { PlanChips(model: model, sheet: $sheet) }
                if let picking = model.picking { pickingBanner(picking) } else if !model.tiles.isEmpty { tileNote }
                Spacer(minLength: 0)
            }
            .padding(.top, 8)
            panel
        }
        .sheet(item: $sheet) { PlanSheetView(sheet: $0, model: model) }
        .sheet(item: $export) { ExportFileSheet(request: $0) }
        .sheet(isPresented: Binding(get: { held != nil }, set: { if !$0 { held = nil } })) {
            TypingNotice(onAnswer: answered)
        }
        .confirmationDialog(spot?.name ?? "This spot", isPresented: Binding(get: { spot != nil }, set: { if !$0 { spot = nil } }), titleVisibility: .visible, presenting: spot) { spot in
            Button("Go through here") { model.addCheckpoint(PlanPin(coordinate: spot.coordinate, name: spot.name)) }
            Button("Start here") { model.setStart(PlanPin(coordinate: spot.coordinate, name: spot.name)) }
            Button("End here") { model.setDestination(PlanPin(coordinate: spot.coordinate, name: spot.name)) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(pin?.name ?? "This place", isPresented: Binding(get: { pin != nil }, set: { if !$0 { pin = nil } }), titleVisibility: .visible, presenting: pin) { pin in
            if !pin.quest { Button("Remove it", role: .destructive) { model.remove(pin: pin.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { pin in
            Text(pin.quest ? "Your quest needs this place, so the \(model.activity.noun) keeps it." : "Hold it on the map to move it.")
        }
    }

    // MARK: Map

    private var map: some View {
        MapLibreView(
            styleURL: Config.mapStyleURL(for: .cycling),
            center: model.draft?.begins ?? container.location.lastFix?.coordinate,
            zoom: 13,
            route: model.selected?.route.path ?? [],
            options: model.options.filter { $0.id != model.selected?.id }.map { MapOption(id: $0.id.uuidString, path: $0.route.path) },
            tiles: model.tiles,
            markers: markers,
            routeColor: LookStyle.routeColor(container.session.inventory),
            emphasis: .cycling,
            onMarkerTap: tapped,
            // While a place is being picked, a tap on a ride's line is a tap on the map there.
            onOptionTap: model.picking != nil ? nil : { id in
                guard let id = UUID(uuidString: id) else { return }
                withAnimation(.snappy) { model.choose(id) }
            },
            onMarkerMoved: { marker, place in Task { await model.move(pin: marker.id, to: place) } },
            camera: model.camera,
            onMapTap: { place, feature in
                writing = false
                if model.picking != nil {
                    Task { await model.pick(feature?.coordinate ?? place, name: feature?.name) }
                } else if let feature, model.canPlan {
                    spot = Spot(coordinate: feature.coordinate, name: feature.name)
                } else {
                    withAnimation(.snappy) { model.focusedStop = nil }
                }
            },
            onLongPress: { place in
                guard model.canPlan, model.picking == nil else { return }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                Task { spot = Spot(coordinate: place, name: await PathfinderModel.name(of: place)) }
            },
            attributionMargins: CGPoint(x: 12, y: panelHeight + 6)
        )
        .accessibilityIdentifier("planner.map")
    }

    private var markers: [MapMarker] {
        var all: [MapMarker] = []
        for option in model.question?.options ?? [] {
            all.append(MapMarker(id: "answer-\(option.id)", coordinate: option.coordinate, kind: .place, title: option.name ?? "Place"))
        }
        // A sealed quest's stops could name its goal; the model has already left them out.
        for stop in model.selected?.route.pois.prefix(10) ?? [] where stop.requested == true || stop.id == model.focusedStop?.id {
            all.append(MapMarker(id: "stop-\(stop.id.uuidString)", coordinate: stop.coordinate, kind: stop.id == model.focusedStop?.id ? .stopActive : .stop,
                                 title: stop.name, mark: DiscoveryIcon.mark(for: stop.category)))
        }
        guard let state = model.draft else { return all }
        if let start = state.start {
            all.append(MapMarker(id: start.id, coordinate: start.coordinate, kind: .planStart, title: start.name ?? "Start", draggable: true))
        }
        for (index, via) in state.checkpoints.enumerated() {
            all.append(MapMarker(id: via.id, coordinate: via.coordinate, kind: .planVia, title: via.name ?? "Checkpoint \(index + 1)", number: index + 1, draggable: !via.quest))
        }
        if let end = state.destination {
            all.append(MapMarker(id: end.id, coordinate: end.coordinate, kind: .planEnd, title: end.name ?? "End", draggable: true))
        }
        return all
    }

    private func tapped(_ marker: MapMarker) {
        if marker.id.hasPrefix("answer-"), let question = model.question {
            let option = String(marker.id.dropFirst("answer-".count))
            Task { await model.answer(question.id, option: option) }
        } else if marker.id.hasPrefix("stop-") {
            let stop = model.selected?.route.pois.first { "stop-\($0.id.uuidString)" == marker.id }
            withAnimation(.snappy) { model.focusedStop = stop }
        } else if let state = model.draft {
            pin = ([state.start, state.destination].compactMap { $0 } + state.checkpoints).first { $0.id == marker.id }
        }
    }

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: 10) {
            IconCircleButton(symbol: "xmark") { dismiss() }
                .accessibilityLabel("Close").accessibilityIdentifier("planner.close")
            Text(model.title)
                .font(Theme.Typography.cardTitle)
                .foregroundStyle(Theme.Colors.ink)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 40)
                .floating(in: PillShape())
                .accessibilityIdentifier("planner.title")
            if model.plan?.canUndo == true {
                IconCircleButton(symbol: "arrow.uturn.backward") { Task { await model.undo() } }
                    .disabled(model.isWorking)
                    .accessibilityLabel("Undo").accessibilityIdentifier("planner.undo")
            }
            if model.canPlan, model.plan != nil {
                IconCircleButton(symbol: "arrow.counterclockwise") {
                    text = ""
                    Task { await model.startOver() }
                }
                .disabled(model.isWorking)
                .accessibilityLabel("Start over").accessibilityIdentifier("planner.startOver")
            }
            HintButton(.planner)
        }
        .padding(.horizontal, 16)
    }

    private func pickingBanner(_ picking: PathfinderModel.Picking) -> some View {
        HStack(spacing: 12) {
            Text(picking == .start ? "Tap the map where you start" : picking == .destination ? "Tap the map where you end" : "Tap the place on the map")
                .font(Theme.Typography.text(14, .semibold))
            Button("Cancel") { model.picking = nil }
                .font(Theme.Typography.text(14, .bold))
                .foregroundStyle(Theme.Colors.accentOnInk)
        }
        .foregroundStyle(Theme.Colors.cream)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Theme.Colors.ink, in: PillShape())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("planner.picking")
    }

    private var tileNote: some View {
        let count = model.tiles.count
        return HStack(spacing: 8) {
            TileSwatch(standing: .onTheWay)
            Text(count == 1 ? "1 new tile on this \(model.activity.noun)" : "\(count) new tiles on this \(model.activity.noun)")
                .font(Theme.Typography.text(13, .semibold)).foregroundStyle(Theme.Colors.ink)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .floating(in: PillShape())
        .accessibilityElement(children: .combine)
        .accessibilityHint(MapTiles.whatIsATile(model.units))
        .accessibilityIdentifier("planner.tiles")
    }

    // MARK: Panel

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let stop = model.focusedStop, !writing {
                StopCallout(poi: stop, units: model.units) { withAnimation(.snappy) { model.focusedStop = nil } }
            }
            conversation
            if let error = model.error { ErrorLine(text: error).padding(.horizontal, 20).accessibilityIdentifier("planner.error") }
            if let question = model.question, !model.isWorking {
                QuestionOptions(question: question, from: model.draft?.begins, units: model.units, isCompact: !model.options.isEmpty,
                                onPick: { option in Task { await model.answer(question.id, option: option) } },
                                onMap: { model.picking = .answer(question.id) },
                                onSkip: { Task { await model.answer(question.id) } })
            }
            // A question does not hold the rides back: they are the best guess meanwhile.
            if !model.options.isEmpty, !writing { rides }
            if model.canPlan { box }
            // Up with the keyboard too while there are words to send.
            if !writing || !unsent.isEmpty { buttons }
        }
        .padding(.top, 16)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onCard()
        .background { Color.clear.sheetSurface().ignoresSafeArea(edges: .bottom) }
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { measured(geometry.size.height) }
                    .onChange(of: geometry.size.height) { _, height in measured(height) }
            }
        }
        .animation(.snappy, value: model.isWorking)
    }

    private func measured(_ height: CGFloat) {
        guard !writing else { return }
        panelHeight = height
        model.panelMeasured(height)
    }

    @ViewBuilder
    private var conversation: some View {
        let messages = model.messages
        VStack(alignment: .leading, spacing: 8) {
            if showsAllMessages, messages.count > 1 {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(messages.enumerated()), id: \.offset) { _, message in PlanBubble(message: message) }
                    }
                }
                .defaultScrollAnchor(.bottom)
                .frame(maxHeight: 220)
            } else if model.isWorking {
                if let saying = model.saying { PlanBubble(message: PlanMessage(role: "rider", text: saying)) }
            } else if let last = messages.last {
                PlanBubble(message: last).accessibilityIdentifier("planner.reply")
            } else if let hint = model.hint {
                PlanBubble(message: PlanMessage(role: "pathfinder", text: hint))
            } else if model.canPlan, model.options.isEmpty {
                PlanBubble(message: PlanMessage(role: "pathfinder", text: "Where to? Tell me, set anything above, or just find rides."))
            }
            if model.isWorking, let step = model.step {
                HStack(spacing: 8) {
                    ProgressView().tint(Theme.Colors.terracotta)
                    Text(step).font(Theme.Typography.text(14, .semibold)).foregroundStyle(Theme.Colors.inkSoft)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("planner.step")
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { if messages.count > 1 { withAnimation(.snappy) { showsAllMessages.toggle() } } }
        .accessibilityAction(named: showsAllMessages ? "Hide earlier messages" : "Show earlier messages") { showsAllMessages.toggle() }
    }

    private var rides: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(model.options) { option in
                        Button { withAnimation(.snappy) { model.choose(option.id) } } label: {
                            PlanOptionCard(option: option, selected: option.id == model.selected?.id, units: model.units)
                        }
                        .buttonStyle(.pressable)
                        .accessibilityIdentifier("planner.option")
                        .accessibilityAddTraits(option.id == model.selected?.id ? .isSelected : [])
                        .id(option.id)
                    }
                }
                .padding(.horizontal, 20)
            }
            .opacity(model.isWorking ? 0.45 : 1)
            .onChange(of: model.selectedId) { _, id in
                if let id { withAnimation(.snappy) { scroller.scrollTo(id, anchor: .center) } }
            }
        }
    }

    @ViewBuilder
    private var box: some View {
        if typing == .declined { typingOff } else { typingBox }
    }

    private var typingOff: some View {
        HStack(spacing: 10) {
            Text("Typing is off.").font(Theme.Typography.text(14)).foregroundStyle(Theme.Colors.muted)
            Spacer(minLength: 0)
            Button("Turn on typing") { held = "" }.buttonStyle(.surfacePill).accessibilityIdentifier("planner.typing.on")
        }
        .padding(.horizontal, 20)
    }

    private var typingBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.options.isEmpty, model.messages.isEmpty, text.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.ideas, id: \.self) { idea in
                            Button(idea) { say(idea) }.buttonStyle(.surfacePill).disabled(model.isWorking)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                TextField(model.options.isEmpty ? (model.units == .imperial ? "20 miles, quiet roads, a pub halfway" : "30 km, quiet roads, a pub halfway") : "Go through 2 nice cafés", text: $text, axis: .vertical)
                    .font(Theme.Typography.text(16))
                    .foregroundStyle(Theme.Colors.ink)
                    .lineLimit(1...4)
                    .focused($writing)
                    .submitLabel(.send)
                    .onChange(of: text) { _, now in
                        // Several lines are allowed, so Return arrives as a new line.
                        guard now.hasSuffix("\n") else { return }
                        text = String(now.dropLast())
                        say(text)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 13)
                    .panel(radius: 24)
                    .accessibilityLabel("Tell the Pathfinder")
                    .accessibilityIdentifier("planner.text")
                Button { say(text) } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Theme.Colors.cream)
                        .frame(width: 48, height: 48)
                        .background(Theme.Colors.ink, in: KnobShape())
                }
                .buttonStyle(.pressable)
                .disabled(model.isWorking || unsent.isEmpty)
                .accessibilityLabel("Send")
                .accessibilityIdentifier("planner.send")
            }
            .padding(.horizontal, 20)
        }
    }

    private static let ideas = ["A café on the way", "Quiet roads", "Mostly gravel", "Pub loop", "Somewhere new"]

    /// Typed and not sent yet: the main button sends it, so that nobody rides, or is
    /// shown, something other than what they have just asked for.
    private var unsent: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func answered(_ consent: TypingConsent) {
        consent.keep()
        typing = consent
        let words = held ?? ""
        held = nil
        text = ""
        if consent == .allowed, !words.isEmpty { say(words) }
    }

    private func say(_ words: String) {
        writing = false
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard typing == .allowed else {
            text = words
            held = words
            return
        }
        text = ""
        Task {
            await model.say(words)
            // What could not be sent is not the rider's to type again.
            if model.error != nil, text.isEmpty { text = words }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        HStack(spacing: 10) {
            if !unsent.isEmpty, model.question == nil || !model.options.isEmpty, model.canPlan {
                Button { say(text) } label: { Text(model.options.isEmpty ? "Find \(model.activity.noun)s" : "Change the \(model.activity.noun)") }
                    .buttonStyle(.primary)
                    .disabled(model.isWorking)
                    .accessibilityIdentifier(model.options.isEmpty ? "planner.find" : "planner.ask")
            } else if let selected = model.selected {
                Button { sheet = .details(selected) } label: { Text("Details") }
                    .buttonStyle(.secondary)
                    .accessibilityIdentifier("planner.details")
                // Never a sealed quest's: it would give the goal away.
                if !model.isSealed, !container.rideRecorder.isActive {
                    Button { export = .garminCourse(routeId: selected.id) } label: { Text("Garmin") }
                        .buttonStyle(.secondary)
                        .accessibilityLabel("Send to Garmin")
                        .accessibilityIdentifier("planner.garmin")
                }
                Button {
                    Task { if await model.start() { dismiss() } }
                } label: {
                    HStack(spacing: 10) {
                        if model.isStarting { ProgressView().tint(Theme.Colors.onPrimary) } else { Image(systemName: "play.fill") }
                        Text(model.isStarting ? "Getting ready…" : "Start \(model.activity.noun)").lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .buttonStyle(.primary)
                .disabled(model.isStarting || model.isWorking || model.isBehind || container.rideRecorder.isActive)
                .accessibilityIdentifier("planner.start")
            } else if model.question == nil, model.canPlan {
                Button { Task { await model.find() } } label: { Text("Find \(model.activity.noun)s") }
                    .buttonStyle(.primary)
                    .disabled(model.isWorking)
                    .accessibilityIdentifier("planner.find")
            }
        }
        .padding(.horizontal, 20)
    }
}

/// One line of the conversation: the rider's on the right, the Pathfinder's plain.
private struct PlanBubble: View {
    let message: PlanMessage

    var body: some View {
        Text(message.text)
            .font(Theme.Typography.text(15, message.isRider ? .semibold : .regular))
            .foregroundStyle(message.isRider ? Theme.Colors.cream : Theme.Colors.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, message.isRider ? 14 : 0)
            .padding(.vertical, message.isRider ? 8 : 0)
            .background(message.isRider ? Theme.Colors.ink : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.fitted(18), style: .continuous))
            .frame(maxWidth: .infinity, alignment: message.isRider ? .trailing : .leading)
            .accessibilityLabel(message.isRider ? "You: \(message.text)" : message.text)
    }
}

/// A ride on offer: its name, its size, and how it did on what was asked.
private struct PlanOptionCard: View {
    let option: PlanOption
    let selected: Bool
    let units: Units

    var body: some View {
        let formatter = UnitFormatter(units: units)
        VStack(alignment: .leading, spacing: 6) {
            Text(option.name).font(Theme.Typography.cardTitle).foregroundStyle(Theme.Colors.ink).lineLimit(1)
            HStack(spacing: 10) {
                Text(formatter.distance(meters: option.route.distanceMeters))
                Text(formatter.duration(seconds: Double(option.route.estimatedDurationSeconds)))
                Text("↑ \(formatter.elevation(meters: option.route.elevationGainMeters))")
            }
            .font(Theme.Typography.text(14, .semibold))
            .foregroundStyle(Theme.Colors.ink)
            SurfaceBar(surface: option.route.surface).frame(height: 6)
            ForEach(option.shortfallsFirst.prefix(3), id: \.self) { check in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: check.met ? "checkmark" : "exclamationmark")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(check.met ? Theme.Colors.sageDeep : Theme.Colors.terracottaDeep)
                        .frame(width: 12)
                        .accessibilityLabel(check.met ? "Yes" : "Not quite")
                    Text(check.why.map { "\(check.text). \($0)" } ?? check.text)
                        .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.inkSoft).lineLimit(check.met ? 2 : 4)
                }
            }
        }
        .padding(14)
        .frame(width: 252, alignment: .leading)
        .panel(radius: Theme.Radius.tile, selected: selected)
        .accessibilityElement(children: .combine)
    }
}

/// "Which Red Lion do you mean?": the places it could be, the map, or none of them.
private struct QuestionOptions: View {
    let question: PlanQuestion
    let from: Coordinate?
    let units: Units
    /// With rides on screen as well the places go side by side, to leave the map its room.
    let isCompact: Bool
    let onPick: (String) -> Void
    let onMap: () -> Void
    let onSkip: () -> Void

    var body: some View {
        if isCompact { compact } else { list }
    }

    private var compact: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(question.options.prefix(4)) { option in
                    Button(option.name ?? question.said) { onPick(option.id) }
                        .buttonStyle(.surfacePill).accessibilityIdentifier("planner.answer")
                }
                Button("Pick on map", action: onMap).buttonStyle(.surfacePill).accessibilityIdentifier("planner.answerOnMap")
                Button("Leave it out", action: onSkip).buttonStyle(.surfacePill).accessibilityIdentifier("planner.answerSkip")
            }
            .padding(.horizontal, 20)
        }
    }

    private var list: some View {
        VStack(spacing: 8) {
            ForEach(question.options.prefix(4)) { option in
                Button { onPick(option.id) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "mappin.circle.fill").foregroundStyle(Theme.Colors.terracotta)
                        Text(option.name ?? question.said).font(Theme.Typography.text(14, .semibold)).foregroundStyle(Theme.Colors.ink).lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 6)
                        if let from {
                            Text(UnitFormatter(units: units).distance(meters: GeoMath.distance(from, option.coordinate)))
                                .font(Theme.Typography.caption).foregroundStyle(Theme.Colors.muted)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .panel(radius: 16)
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("planner.answer")
            }
            HStack(spacing: 8) {
                Button("Pick on map", action: onMap).buttonStyle(.surfacePill).accessibilityIdentifier("planner.answerOnMap")
                Button("Leave it out", action: onSkip).buttonStyle(.surfacePill).accessibilityIdentifier("planner.answerSkip")
                Spacer()
            }
        }
        .padding(.horizontal, 20)
    }
}
