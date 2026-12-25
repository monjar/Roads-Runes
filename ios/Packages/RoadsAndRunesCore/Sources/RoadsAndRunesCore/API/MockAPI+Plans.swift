import Foundation

/// The Pathfinder without a server: rides of about the length asked for, and a few plain
/// sentences understood, enough for previews and tests to go through every step.
extension MockAPI {
    public func createPlan(_ request: PlanCreateRequest) async throws -> RidePlan {
        try await run {
            var plan = RidePlan(id: UUID(), questId: request.questId, state: request.state)
            if let id = request.questId {
                let quest = try self.requireQuest(id)
                let pins = quest.objectives.compactMap { objective in
                    objective.coordinate.map { PlanPin(id: objective.id.uuidString, coordinate: $0, name: objective.title, quest: true) }
                }
                plan.state.checkpoints = pins + plan.state.checkpoints
            }
            if let text = request.text, !text.isEmpty { self.hear(text, &plan) } else { self.findRides(&plan) }
            self.storedPlans[plan.id] = plan
            return plan
        }
    }

    public func plan(id: UUID) async throws -> RidePlan { try await run { try self.requirePlan(id) } }

    public func changePlan(id: UUID, _ request: PlanChangeRequest) async throws -> RidePlan {
        try await turn(id) { plan in
            self._planChanges.append(request)
            plan.state = try plan.state.applying(request.changes)
            plan.questions = []
            self.findRides(&plan)
        }
    }

    public func tellPlan(id: UUID, _ request: PlanMessageRequest) async throws -> RidePlan {
        try await turn(id) { plan in self.hear(request.text, &plan) }
    }

    public func answerPlan(id: UUID, _ request: PlanAnswerRequest) async throws -> RidePlan {
        try await turn(id) { plan in
            guard let question = plan.questions.first(where: { $0.id == request.questionId }) else { throw self.notFound("Question") }
            plan.questions.removeAll { $0.id == question.id }
            let picked = question.options.first { $0.id == request.optionId } ?? request.place.map { PlanPin(coordinate: $0, name: question.said) }
            if let picked {
                switch question.slot {
                case "start": plan.state.start = picked
                case "destination": plan.state.destination = picked
                default: plan.state.checkpoints.append(picked)
                }
            }
            self.findRides(&plan)
        }
    }

    public func undoPlan(id: UUID) async throws -> RidePlan {
        try await run {
            guard var earlier = self.planUndo[id], let last = earlier.popLast() else { return try self.requirePlan(id) }
            self.planUndo[id] = earlier
            var plan = last
            plan.canUndo = !earlier.isEmpty
            plan.messages = (self.storedPlans[id]?.messages ?? []) + [PlanMessage(role: "pathfinder", text: "Back to how it was.")]
            self.storedPlans[id] = plan
            return plan
        }
    }

    public func selectPlanRoute(id: UUID, routeId: UUID) async throws -> RidePlan {
        try await run {
            var plan = try self.requirePlan(id)
            guard plan.options.contains(where: { $0.id == routeId }) else { throw self.notFound("Route") }
            plan.selectedRouteId = routeId
            self.storedPlans[id] = plan
            return plan
        }
    }

    private func turn(_ id: UUID, _ change: (inout RidePlan) throws -> Void) async throws -> RidePlan {
        try await run {
            let before = try self.requirePlan(id)
            var plan = before
            try change(&plan)
            if plan.state != before.state {
                self.planUndo[id, default: []].append(before)
                plan.canUndo = true
            }
            plan.updatedAt = Date()
            self.storedPlans[id] = plan
            return plan
        }
    }

    private func requirePlan(_ id: UUID) throws -> RidePlan {
        guard let plan = storedPlans[id] else { throw notFound("Plan") }
        return plan
    }

    private func hear(_ text: String, _ plan: inout RidePlan) {
        plan.messages.append(PlanMessage(role: "rider", text: text))
        let said = text.lowercased()
        if said.contains("red lion") {
            let near = plan.state.begins
            let options = [0.01, 0.02].map { step in
                PlanPin(coordinate: Coordinate(latitude: near.latitude + step, longitude: near.longitude), name: "Red Lion")
            }
            let question = PlanQuestion(id: "red-lion", slot: "destination", said: "the Red Lion", text: "Which Red Lion do you mean?", options: options)
            plan.questions = [question]
            plan.messages.append(PlanMessage(role: "pathfinder", text: question.text))
            return
        }
        // Not known, but no reason to go without a ride: it is planned without, and asked about.
        if said.contains("nowhere") {
            let question = PlanQuestion(id: "nowhere", slot: "destination", said: "Nowhere", text: "I can't find Nowhere. Where is it?", options: [])
            findRides(&plan)
            for index in plan.options.indices {
                plan.options[index].checks.append(PlanCheck(kind: "destination", met: false, text: "Nowhere is left out", why: "I can't find it on the map"))
            }
            plan.questions = [question]
            return
        }
        if said.contains("caf") { plan.state.stops = [PlanStopWish(kind: "CAFE", count: said.contains("2") ? 2 : 1, nice: said.contains("nice"))] }
        if said.contains("shorter"), let shown = plan.selected { plan.state.distanceKm = (shown.route.distanceMeters / 1000 * 0.7).rounded() }
        if said.contains("gravel") { plan.state.surface.gravel = 0.6 }
        findRides(&plan)
    }

    private func findRides(_ plan: inout RidePlan) {
        let begins = plan.state.begins
        let ways: [(String, Double, Double)] = [("Quietest", 1, 0), ("Most direct", 0.95, 0.004), ("Via the park", 1.05, -0.004)]
        plan.options = ways.map { name, scale, aside in
            var route = SampleData.sampleRoute
            if let first = route.path.first {
                route = Self.moved(route, byLatitude: begins.latitude - first.latitude, longitude: begins.longitude - first.longitude)
            }
            // Pulled aside in the middle, so that the ways are different lines on a map.
            let count = Double(max(route.coordinates.count - 1, 1))
            route.coordinates = route.coordinates.enumerated().map { index, point in
                var point = point
                point[1] += aside * sin(Double(index) / count * .pi)
                return point
            }
            route.id = UUID()
            route.label = name
            let metres = (plan.state.distanceKm.map { $0 * 1000 } ?? route.distanceMeters) * scale
            route.estimatedDurationSeconds = Int(Double(route.estimatedDurationSeconds) * metres / max(route.distanceMeters, 1))
            route.distanceMeters = metres.rounded()
            storedRoutes[route.id] = route
            var checks: [PlanCheck] = []
            if let asked = plan.state.distanceKm { checks.append(PlanCheck(kind: "distance", met: true, text: "\(Int((metres / 1000).rounded())) km of \(Int(asked.rounded()))")) }
            for stop in plan.state.stops { checks.append(PlanCheck(kind: "stops", met: true, text: "\(stop.count) \(stop.kind.lowercased())")) }
            return PlanOption(route: route, name: name, checks: checks, shares: ["road": 0.5, "bikeLanes": 0.3, "gravel": 0.2, "offroad": 0])
        }
        plan.selectedRouteId = plan.options.first?.id
        plan.messages.append(PlanMessage(role: "pathfinder", text: "Here are three ways to go."))
    }
}
