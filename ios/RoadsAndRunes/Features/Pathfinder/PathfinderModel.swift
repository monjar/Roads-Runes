import Foundation
import RoadsAndRunesCore
import SwiftUI

/// What a planner opens on. Everything a rider may want is optional, and so is all of this.
enum PathfinderSubject {
    /// Nothing yet: the plan left open last time, or an empty one.
    case open
    case place(Place)
    case quest(Quest)
    /// A rune ride (0.7.0): rides whose turns make this rune's shape.
    case rune(String)
    /// A plan made elsewhere (a quick start), to look at and change.
    case plan(RidePlan, title: String?, quarry: UUID?)

    /// Where this plan is remembered; nil for one that is not worth coming back to.
    var memory: String? {
        switch self {
        case .open: return "open"
        case .quest(let quest): return "quest-\(quest.id.uuidString)"
        case .place, .rune, .plan: return nil
        }
    }
}

/// The plans left open, so that closing the planner loses nothing.
@MainActor
enum PlanMemory {
    private static let key = "pathfinder.plans"
    private static let keep: TimeInterval = 24 * 3600

    static func plan(for name: String) -> UUID? {
        guard let entry = all[name], let date = entry["at"].flatMap(Double.init), Date().timeIntervalSince1970 - date < keep else { return nil }
        return entry["id"].flatMap(UUID.init)
    }

    static func remember(_ id: UUID, for name: String) {
        var plans = all.filter { Double($0.value["at"] ?? "").map { Date().timeIntervalSince1970 - $0 < keep } ?? false }
        plans[name] = ["id": id.uuidString, "at": String(Date().timeIntervalSince1970)]
        UserDefaults.standard.set(plans, forKey: key)
    }

    static func forget(_ name: String) {
        var plans = all
        plans[name] = nil
        UserDefaults.standard.set(plans, forKey: key)
    }

    static func forgetAll() { UserDefaults.standard.removeObject(forKey: key) }

    private static var all: [String: [String: String]] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]] ?? [:]
    }
}

/// A ride being planned: what the rider has set (`draft`), what the server made of it
/// (`plan`), and the one conversation about it.
///
/// Before the first search, setting things only changes the draft. After it, every change
/// is sent and the rides are found again; changes made while one is on its way go next.
@MainActor
@Observable
final class PathfinderModel {
    /// What the next tap on the map is for.
    enum Picking: Equatable {
        case start, destination, checkpoint
        case answer(String)
    }

    let subject: PathfinderSubject
    private(set) var draft: PlanState?
    private(set) var plan: RidePlan?
    /// Rides that came without a plan: a rune's, or a sealed quest's own route.
    private(set) var fixed: [PlanOption] = []
    private(set) var bikes: [Bike] = []
    private(set) var selectedId: UUID?
    private(set) var isWorking = false
    private(set) var isStarting = false
    /// What was just said, shown at once rather than when the answer comes.
    private(set) var saying: String?
    private(set) var step: String?
    private(set) var camera: MapCamera?
    private(set) var hint: String?
    var focusedStop: RoutePOI?
    var picking: Picking?
    var error: String?

    @ObservationIgnored private let container: AppContainer
    @ObservationIgnored private var sending: Task<Void, Never>?
    /// The map's free part, so that rides are shown between the bars and not under them.
    @ObservationIgnored private var fittedAt: ContinuousClock.Instant?
    @ObservationIgnored private(set) var insets = UIEdgeInsets(top: 150, left: 36, bottom: 330, right: 36)
    /// Where the rider is; a test stands in for the GPS here.
    @ObservationIgnored var locate: () -> Coordinate?
    @ObservationIgnored var pause: Duration = .milliseconds(600)

    init(subject: PathfinderSubject, container: AppContainer) {
        self.subject = subject
        self.container = container
        locate = { container.location.whereabouts }
    }

    // MARK: What is on screen

    var quest: Quest? { if case .quest(let quest) = subject { quest } else { nil } }
    /// A sealed quest's goal opens halfway: nothing here may give it away.
    var isSealed: Bool { SealedQuest.isSealed(quest) }
    /// Rides that cannot be changed: there is no plan behind them.
    var isFixed: Bool { plan == nil && !fixed.isEmpty }
    var canPlan: Bool { if case .rune = subject { false } else { !isSealed } }
    var options: [PlanOption] { plan?.options ?? fixed }
    var selected: PlanOption? { options.first { $0.id == selectedId } ?? options.first }
    var question: PlanQuestion? { plan?.questions.first }
    var units: Units { container.session.units }
    var activity: Activity {
        let usual = container.session.defaultActivity
        return draft?.activity ?? quest?.activity.flatMap { $0 == .unknown ? nil : $0 } ?? (usual.isUnknown ? .ride : usual)
    }
    var bike: Bike? { bikes.first { $0.id == draft?.bikeId } ?? bikes.first { $0.isDefault } ?? bikes.first }
    var messages: [PlanMessage] { (plan?.messages ?? []) + (saying.map { [PlanMessage(role: "rider", text: $0)] } ?? []) }
    /// The new tiles the chosen ride goes through, when tiles are what it is for.
    var tiles: [MapTile] {
        guard let selected, selected.isForTiles else { return [] }
        return MapTiles.onTheWay(selected.newTiles ?? [], indexing: container.cellIndexing)
    }
    /// Something is set that the rides on screen do not know of.
    var isBehind: Bool { draft != nil && draft != plan?.state }

    var title: String {
        switch subject {
        case .open: return "Plan a \(activity.noun)"
        case .place(let place): return "\(activity.verb) to \(place.name)"
        case .quest(let quest): return quest.title
        case .rune(let rune): return "\(rune.prefix(1).uppercased() + rune.dropFirst()) rune \(activity.noun)"
        case .plan(_, let title, _): return title ?? "Plan a \(activity.noun)"
        }
    }

    /// What the journey is called in the Journal; a quest names its own.
    var journeyTitle: String? {
        switch subject {
        case .quest: return nil
        case .place, .rune: return title
        case .plan(_, let title?, _): return title
        case .open, .plan:
            if let name = draft?.destination?.name { return "\(activity.verb) to \(name)" }
            guard let name = selected?.name else { return nil }
            return "\(activity.verb) · \(name.prefix(1).lowercased() + name.dropFirst())"
        }
    }

    // MARK: Opening

    func open() async {
        async let found = container.api.bikes()
        let here = await whereabouts()
        bikes = (try? await found) ?? []
        guard draft == nil, options.isEmpty else { return }
        draft = here.map { PlanState(here: $0) }
        switch subject {
        case .open:
            await reopen()
        case .plan(let plan, _, _):
            adopt(plan)
        case .place(let place):
            head(for: place)
            await find()
        case .quest(let quest):
            if isSealed { return await showQuestRoute(quest) }
            if await reopen() { return }
            await find()
            // The quest can still be ridden when the Pathfinder cannot be reached.
            if plan == nil { await showQuestRoute(quest) }
        case .rune(let rune):
            await showRune(rune)
        }
    }

    /// There, and for a creature what defeats it as well.
    private func head(for place: Place) {
        draft?.destination = PlanPin(coordinate: place.coordinate, name: place.name)
        draft?.quarryId = place.quarryId
    }

    @discardableResult
    private func reopen() async -> Bool {
        guard let name = subject.memory, let id = PlanMemory.plan(for: name) else { return false }
        guard let kept = try? await container.api.plan(id: id) else {
            PlanMemory.forget(name)
            return false
        }
        adopt(kept)
        return true
    }

    /// The last fix, or the first to arrive in a few seconds.
    private func whereabouts() async -> Coordinate? {
        for _ in 0..<32 {
            if let here = locate() { return here }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return quest?.origin
    }

    /// Opened before the phone knew where it was: it may know by now.
    private func findRider() async {
        guard draft == nil else { return }
        await work("Finding where you are…") {
            if let here = await self.whereabouts(), self.draft == nil { self.draft = PlanState(here: here) }
        }
    }

    /// The plan as it was before anything was set.
    func startOver() async {
        if let name = subject.memory { PlanMemory.forget(name) }
        sending?.cancel()
        let here = locate() ?? draft?.here
        plan = nil
        fixed = []
        selectedId = nil
        focusedStop = nil
        picking = nil
        error = nil
        draft = here.map { PlanState(here: $0) }
        if case .place(let place) = subject { head(for: place) }
        if case .open = subject { return }
        await find()
    }

    private func showQuestRoute(_ quest: Quest) async {
        await work("Drawing the route…") {
            let route = try await self.container.api.questRoute(id: quest.id, from: self.locate())
            self.fix([PlanOption(route: self.isSealed ? QuickStartSheet.withoutStops(route) : route, name: "Quest route")])
        }
    }

    private func showRune(_ rune: String) async {
        guard let here = draft?.here else { error = Self.noLocation; return }
        await work("Finding its shape in the roads…") {
            let response = try await self.container.api.runeRide(RuneRideRequest(
                origin: here, rune: rune, activity: self.activity, bikeId: self.activity == .ride ? self.bike?.id : nil
            ))
            self.hint = response.hint
            self.fix(response.alternatives.map { PlanOption(route: $0, name: $0.label) })
        }
    }

    private func fix(_ rides: [PlanOption]) {
        fixed = rides
        selectedId = rides.first?.id
        showAll()
    }

    // MARK: Setting things

    static let noLocation = "Can't find your location yet. Set a start on the map, or try again."

    /// Changes the plan by hand. With rides on screen they are found again.
    func edit(_ change: (inout PlanState) -> Void) {
        guard var next = draft else { return }
        change(&next)
        guard next != draft else { return }
        draft = next
        error = nil
        if plan != nil { sendSoon() }
    }

    func setStart(_ pin: PlanPin?) {
        // With no fix, the start is all we know of where the rider is.
        if draft == nil, let pin { draft = PlanState(here: pin.coordinate) }
        edit { $0.start = pin }
    }

    func setDestination(_ pin: PlanPin?) { edit { $0.destination = pin } }

    func addCheckpoint(_ pin: PlanPin) {
        edit { state in
            guard state.checkpoints.count < 10 else { return }
            state.checkpoints.append(pin)
        }
    }

    func remove(pin id: String) {
        edit { state in
            if state.start?.id == id { state.start = nil }
            if state.destination?.id == id { state.destination = nil }
            state.checkpoints.removeAll { $0.id == id && !$0.quest }
        }
    }

    func move(pin id: String, to place: Coordinate) async {
        let name = await Self.name(of: place)
        edit { state in
            func moved(_ pin: PlanPin) -> PlanPin { PlanPin(id: pin.id, coordinate: place, name: name) }
            if let pin = state.start, pin.id == id { state.start = moved(pin) }
            if let pin = state.destination, pin.id == id { state.destination = moved(pin) }
            if let index = state.checkpoints.firstIndex(where: { $0.id == id && !$0.quest }) { state.checkpoints[index] = moved(state.checkpoints[index]) }
        }
    }

    /// The place picked on the map, put where it was wanted.
    func pick(_ place: Coordinate, name: String?) async {
        guard let wanted = picking else { return }
        picking = nil
        if case .answer(let id) = wanted { return await answer(id, place: place) }
        let found: String?
        if let name { found = name } else { found = await Self.name(of: place) }
        let pin = PlanPin(coordinate: place, name: found)
        switch wanted {
        case .start: setStart(pin)
        case .destination: setDestination(pin)
        case .checkpoint: addCheckpoint(pin)
        case .answer: break
        }
    }

    /// The street, when it is known soon enough not to be waited for.
    static func name(of place: Coordinate) async -> String? {
        await withTaskGroup(of: String?.self) { group in
            group.addTask { await PlaceSearch.address(of: place) }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(1200))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first.map { String($0.prefix(120)) }
        }
    }

    // MARK: Finding rides

    /// Finds rides for what is set, for the first time or again after something went wrong.
    func find() async {
        if plan != nil { return await send() }
        await findRider()
        guard let state = draft else { error = Self.noLocation; return }
        await work("Finding rides…") {
            self.adopt(try await self.container.api.createPlan(PlanCreateRequest(state: state, questId: self.quest?.id)), sent: state)
        }
    }

    func say(_ text: String) async {
        let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1000))
        guard !text.isEmpty, !isWorking else { return }
        await findRider()
        guard let state = draft else { error = Self.noLocation; return }
        focusedStop = nil
        saying = text
        defer { saying = nil }
        if plan != nil, isBehind { await send() }
        await work("Thinking it over…", then: "Finding rides…") {
            if let plan = self.plan {
                let request = PlanMessageRequest(text: text, selectedRouteId: self.selected?.id, here: self.locate())
                self.adopt(try await self.container.api.tellPlan(id: plan.id, request))
            } else {
                self.adopt(try await self.container.api.createPlan(PlanCreateRequest(state: state, text: text, questId: self.quest?.id)), sent: state)
            }
        }
    }

    func answer(_ question: String, option: String? = nil, place: Coordinate? = nil) async {
        guard let plan else { return }
        await work("Finding rides…") {
            self.adopt(try await self.container.api.answerPlan(id: plan.id, PlanAnswerRequest(questionId: question, optionId: option, place: place)))
        }
    }

    func undo() async {
        guard let plan else { return }
        await work("Going back…") { self.adopt(try await self.container.api.undoPlan(id: plan.id)) }
    }

    func choose(_ id: UUID) {
        guard id != selected?.id, options.contains(where: { $0.id == id }) else { return }
        selectedId = id
        focusedStop = nil
        guard let plan else { return }
        // Only so that the plan opens on it next time.
        Task { _ = try? await container.api.selectPlanRoute(id: plan.id, routeId: id) }
    }

    func showAll() {
        fittedAt = .now
        fitRides()
    }

    /// The panel grows as the answer settles into it, just after the rides were fitted
    /// above it. Later than that the map is the rider's to move.
    func panelMeasured(_ height: CGFloat) {
        guard abs(insets.bottom - height - 40) > 4 else { return }
        insets.bottom = height + 40
        if let fittedAt, fittedAt.duration(to: .now) < .seconds(1.5) { fitRides() }
    }

    private func fitRides() {
        let all = options.flatMap(\.route.path)
        guard all.count >= 2 else { return }
        var padding = insets
        // The line that counts the new tiles hangs under the chips.
        if !tiles.isEmpty { padding.top += 44 }
        camera = MapCamera(fit: all, padding: padding)
    }

    private func sendSoon() {
        guard sending == nil else { return }
        sending = Task {
            // A rider setting three things in a row wants one answer.
            var before = draft
            repeat {
                before = draft
                try? await Task.sleep(for: pause)
            } while !Task.isCancelled && (draft != before || isWorking)
            sending = nil
            if !Task.isCancelled { await send() }
        }
    }

    private func send() async {
        guard let plan, let wanted = draft, wanted != plan.state, !isWorking else { return }
        await work("Finding rides…") {
            let request = PlanChangeRequest(changes: try wanted.changes(from: plan.state), selectedRouteId: self.selected?.id)
            self.adopt(try await self.container.api.changePlan(id: plan.id, request), sent: wanted)
        }
        // Set while that was on its way.
        if error == nil, isBehind { sendSoon() }
    }

    /// Takes the server's plan, and puts back whatever the rider set since `sent`.
    private func adopt(_ new: RidePlan, sent: PlanState? = nil) {
        let since = sent.flatMap { sent in draft.flatMap { try? $0.changes(from: sent) } } ?? [:]
        let same = new.options.map(\.id) == options.map(\.id)
        plan = new
        fixed = []
        draft = (try? new.state.applying(since)) ?? new.state
        selectedId = new.selected?.id
        focusedStop = nil
        if let name = subject.memory { PlanMemory.remember(new.id, for: name) }
        if let question = new.questions.first, question.options.count >= 2 {
            camera = MapCamera(fit: question.options.map(\.coordinate), padding: insets)
        } else if !same {
            showAll()
        }
    }

    private func work(_ first: String, then second: String? = nil, _ body: @escaping () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        step = first
        error = nil
        let narrator = Task {
            if let second {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { step = second }
            }
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { step = "Still looking. This is a big one…" }
        }
        defer {
            narrator.cancel()
            isWorking = false
            step = nil
        }
        do { try await body() } catch { self.error = error.localizedDescription }
    }

    // MARK: Riding

    /// Accepts the quest if it is still on the board, downloads the ride and starts it.
    func start() async -> Bool {
        guard let selected, !isStarting else { return false }
        isStarting = true
        defer { isStarting = false }
        do {
            var quest = self.quest
            if let open = quest, open.status == .available { quest = try await container.api.acceptQuest(id: open.id) }
            let package = try await container.api.routePackage(id: selected.id)
            container.analytics.track(.routeSelected, properties: ["routeId": selected.id.uuidString, "label": selected.name])
            if let quest { container.analytics.track(.questStarted, properties: ["questId": quest.id.uuidString]) }
            var quarry: UUID?
            switch subject {
            case .place(let place): quarry = place.quarryId
            case .plan(_, _, let creature): quarry = creature
            default: break
            }
            await container.rideRecorder.start(
                package: package, quest: quest ?? package.quest, bikeId: activity == .ride ? bike?.id : nil,
                title: journeyTitle.map { String($0.prefix(120)) }, activity: activity, quarryId: quarry
            )
            if let name = subject.memory { PlanMemory.forget(name) }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}
