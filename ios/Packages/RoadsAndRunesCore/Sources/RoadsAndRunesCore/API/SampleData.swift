import Foundation

/// Deterministic sample data for previews and tests.
public enum SampleData {
    public static let userId = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    public static let characterId = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    public static let bikeId = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    public static let questId = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
    public static let routeId = UUID(uuidString: "55555555-5555-4555-8555-555555555555")!
    public static let rideId = UUID(uuidString: "66666666-6666-4666-8666-666666666666")!
    public static let clientRideId = UUID(uuidString: "77777777-7777-4777-8777-777777777777")!
    public static let discoveryId = UUID(uuidString: "88888888-8888-4888-8888-888888888888")!
    public static let friendId = UUID(uuidString: "99999999-9999-4999-8999-999999999999")!
    public static let partyId = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
    public static let objectiveVisitId = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
    public static let objectiveDistanceId = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
    public static let objectiveReturnId = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!

    /// 2026-01-01T00:00:00Z
    public static let referenceDate = Date(timeIntervalSince1970: 1_767_225_600)
    public static let origin = Coordinate(latitude: 51.49, longitude: -0.04)

    // MARK: Geometry helpers

    /// A closed square loop starting at its south-west corner, running north,
    /// east, south, then west back to the start. `pointsPerSide` points on each
    /// side plus a closing point equal to the first.
    public static func squareLoop(center: Coordinate, sideMeters: Double, pointsPerSide: Int) -> [Coordinate] {
        let half = sideMeters / 2
        let southWest = GeoMath.destination(from: GeoMath.destination(from: center, bearingDegrees: 180, distanceMeters: half), bearingDegrees: 270, distanceMeters: half)
        let corners = [
            southWest,
            GeoMath.destination(from: southWest, bearingDegrees: 0, distanceMeters: sideMeters),
        ]
        let northEast = GeoMath.destination(from: corners[1], bearingDegrees: 90, distanceMeters: sideMeters)
        let southEast = GeoMath.destination(from: northEast, bearingDegrees: 180, distanceMeters: sideMeters)
        let loop = [southWest, corners[1], northEast, southEast]
        var points: [Coordinate] = []
        let count = max(1, pointsPerSide)
        for side in 0..<4 {
            let from = loop[side]
            let to = loop[(side + 1) % 4]
            for step in 0..<count {
                let t = Double(step) / Double(count)
                points.append(Coordinate(
                    latitude: from.latitude + (to.latitude - from.latitude) * t,
                    longitude: from.longitude + (to.longitude - from.longitude) * t
                ))
            }
        }
        points.append(southWest)
        return points
    }

    // MARK: Users & character

    public static let sampleUser = User(
        id: userId, displayName: "Amir", avatarUrl: nil, createdAt: referenceDate, hasCharacter: true, settings: UserSettings()
    )

    public static let sampleAbilities: [AbilityState] = [
        AbilityState(
            ability: Ability(id: "explorer_trail_sense", characterClass: .explorer, name: "Trail Sense",
                             description: "Reveal more interesting nearby paths.", requiredClassLevel: 5, maxRank: 3,
                             effects: [AbilityEffect(type: "QUEST_POI_VISIBILITY", perRank: 0.15)]),
            rank: 1, unlocked: true, canUnlock: false
        ),
        AbilityState(
            ability: Ability(id: "explorer_far_sight", characterClass: .explorer, name: "Far Sight",
                             description: "Reveal one extra ring of cells around visited territory.", requiredClassLevel: 3, maxRank: 2,
                             effects: [AbilityEffect(type: "FOG_REVEAL_RADIUS_CELLS", perRank: 1)]),
            rank: 0, unlocked: false, canUnlock: true
        ),
    ]

    public static let sampleCharacter = Character(
        id: characterId, name: "Rowan", characterClass: .explorer,
        overallLevel: 8, overallXP: 1820, nextOverallLevelXP: 2200, overallLevelFloorXP: 1500,
        classLevel: 6, classXP: 900, nextClassLevelXP: 1200, classLevelFloorXP: 700,
        title: "Familiar Face", abilities: sampleAbilities, unspentAbilityPoints: 1, createdAt: referenceDate
    )

    public static let sampleClasses: [ClassInfo] = [
        ClassInfo(id: "EXPLORER", name: "Explorer", tagline: "Goes first and finds the way.",
                  description: "Earns the most XP for exploring: new roads and new tiles pay best.",
                  enabled: true, crest: "explorer"),
        ClassInfo(id: "WIZARD", name: "Wizard", tagline: "Reads the runes and looks twice.",
                  description: "Earns the most XP for finding places and finishing quests, and is best with runes.",
                  enabled: true, crest: "wizard"),
        ClassInfo(id: "WARRIOR", name: "Warrior", tagline: "Goes the distance and takes the hill.",
                  description: "Earns the most XP for distance and climbing, measured against yourself and nobody else.",
                  enabled: true, crest: "warrior"),
        ClassInfo(id: "SCRIBE", name: "Scribe", tagline: "Stops, looks and writes it down.",
                  description: "Earns the most XP for finding places and quest objectives, and is best with notes.",
                  enabled: true, crest: "scribe"),
    ]

    public static let sampleBike = Bike(
        id: bikeId, name: "Boardman ADV 8.8", bikeType: .gravel, allowGravel: true, allowTrails: true, maxTechnicalSurface: 2, isDefault: true
    )

    public static let sampleRiderProfile = RiderProfile(
        comfortableDistanceKm: 30, comfortableElevationGain: 400, maxPreferredGradient: 8,
        trafficTolerance: 0.3, gravelComfort: 0.6, technicalTrailComfort: 0.2, cyclewayPreference: 0.8
    )

    // MARK: Quest

    public static let sampleObjectives: [Objective] = [
        Objective(id: objectiveVisitId, objectiveType: .visitLocation, title: "Reach Old Station",
                  latitude: 51.4945, longitude: -0.0350, radiusMeters: 50, required: true, order: 1,
                  progress: ObjectiveProgress(current: 0, target: 1)),
        Objective(id: objectiveDistanceId, objectiveType: .exploreNewRoads, title: "Ride 5 km of new roads",
                  targetMeters: 5000, required: true, order: 2, progress: ObjectiveProgress(current: 0, target: 5000)),
        Objective(id: objectiveReturnId, objectiveType: .returnToStart, title: "Return home",
                  latitude: origin.latitude, longitude: origin.longitude, radiusMeters: 100, required: false, order: 3,
                  progress: ObjectiveProgress(current: 0, target: 1)),
    ]

    public static let sampleQuest = Quest(
        id: questId, questType: "EXPLORE_REGION", characterClass: .explorer, templateId: "EXPLORER_NEW_TERRITORY",
        title: "Over the river", description: "Cross the river and find new roads. The trolls say the bridge is safe.",
        narrative: QuestNarrative(summary: "Ride to Old Station on 5 km of new roads", hook: "Cross the river and find new roads. The trolls say the bridge is safe.",
                                  completion: "You made it over! The trolls owe someone money."),
        difficulty: .moderate, recommendedDistanceKm: 28, estimatedDurationMinutes: 120, baseXP: 350, status: .available,
        origin: origin, objectives: sampleObjectives, rewards: QuestRewards(xp: 350, ac: 60, items: [], titles: []), createdAt: referenceDate
    )

    // MARK: Route

    public static let sampleLoop: [Coordinate] = squareLoop(center: origin, sideMeters: 600, pointsPerSide: 5)

    public static let sampleInstructions: [Instruction] = {
        let signs: [(Int, InstructionSign, String, String)] = [
            (0, .`continue`, "Head north on Rotherhithe Street", "Rotherhithe Street"),
            (5, .right, "Turn right onto Salter Road", "Salter Road"),
            (10, .right, "Turn right onto Brunel Road", "Brunel Road"),
            (15, .right, "Turn right onto Rotherhithe Street", "Rotherhithe Street"),
            (20, .finish, "Arrive at your destination", "Rotherhithe Street"),
        ]
        return signs.enumerated().map { index, item in
            let coordinate = sampleLoop[item.0]
            return Instruction(
                index: index, text: item.2, streetName: item.3, sign: item.1,
                distanceMeters: item.1 == .finish ? 0 : 600, durationSeconds: item.1 == .finish ? 0 : 150,
                coordinateIndex: item.0, latitude: coordinate.latitude, longitude: coordinate.longitude
            )
        }
    }()

    public static let sampleElevationSamples: [ElevationSample] = {
        let total = GeoMath.pathLength(sampleLoop)
        var samples: [ElevationSample] = []
        var distance = 0.0
        while distance <= total {
            samples.append(ElevationSample(distanceMeters: distance.rounded(), elevationMeters: (22 + 12 * sin(distance / total * 2 * .pi)).rounded()))
            distance += 200
        }
        return samples
    }()

    public static let sampleRoute: RouteOption = {
        let distances = GeoMath.cumulativeDistances(sampleLoop)
        let total = distances.last ?? 0
        let coordinates = sampleLoop.enumerated().map { index, c -> [Double] in
            [c.longitude, c.latitude, (22 + 12 * sin(distances[index] / max(total, 1) * 2 * .pi)).rounded()]
        }
        return RouteOption(
            id: routeId, label: "Adventure", engine: "synthetic", distanceMeters: total.rounded(), estimatedDurationSeconds: 600,
            elevationGainMeters: 24, elevationLossMeters: 24, highestPointMeters: 34, maxGradientPercent: 4.5,
            averageClimbGradientPercent: 2.1, longestClimb: Climb(startMeters: 0, lengthMeters: 600, gainMeters: 12, averageGradientPercent: 2.0),
            surface: SurfaceBreakdown(paved: 0.7, gravel: 0.25, trail: 0.05, unknown: 0), cyclewayFraction: 0.55,
            trafficExposure: 0.2, newTerritoryFraction: 0.62, questObjectiveCoverage: 1.0, score: 0.81,
            pois: [samplePOI], coordinates: coordinates, encodedPolyline: Polyline.encode(sampleLoop),
            instructions: sampleInstructions, elevationSamples: sampleElevationSamples,
            climbs: [Climb(startMeters: 0, lengthMeters: 600, gainMeters: 12, averageGradientPercent: 2.0)],
            boundingBox: BoundingBox.enclosing(sampleLoop), createdAt: referenceDate
        )
    }()

    public static let samplePOI = RoutePOI(
        discoveryId: discoveryId, name: "The Crown", category: .pub, latitude: 51.4915, longitude: -0.0365,
        routePositionMeters: 1800, detourMeters: 60, detourSeconds: 20, estimatedArrivalSeconds: 450
    )

    public static let sampleRoutePackage = RoutePackage(
        route: sampleRoute, quest: sampleQuest, pois: [samplePOI],
        mapRegion: BoundingBox.enclosing(sampleLoop) ?? BoundingBox(minLat: 51.48, minLon: -0.05, maxLat: 51.50, maxLon: -0.03),
        generatedAt: referenceDate
    )

    // MARK: Rides & summary

    public static let sampleRide = Ride(
        id: rideId, clientRideId: clientRideId, status: .processed, title: nil, startedAt: referenceDate,
        endedAt: referenceDate.addingTimeInterval(7480), distanceMeters: 32400, durationSeconds: 7480, movingSeconds: 7000,
        elevationGainMeters: 340, activeCalories: 876, averageSpeedMps: 4.3, maxSpeedMps: 11.2, questId: questId,
        bikeId: bikeId, routeId: routeId, visibility: .privateOnly, pointCount: 1800, flags: [],
        createdAt: referenceDate
    )

    public static let sampleDiscoveries: [DiscoverySummary] = [
        DiscoverySummary(id: discoveryId, name: "The Crown", category: .pub, latitude: 51.4915, longitude: -0.0365, source: .osm, discoveredByUser: false),
        DiscoverySummary(id: UUID(uuidString: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee")!, name: "Greenwich Foot Tunnel", category: .landmark,
                         latitude: 51.4855, longitude: -0.0100, source: .curated, discoveredByUser: true, discoveredAt: referenceDate),
    ]

    public static let sampleAdventureSummary = AdventureSummary(
        ride: sampleRide, quest: sampleQuest, questCompletion: nil, xpAwarded: 420,
        xpBreakdown: [XPBreakdownEntry(source: "QUEST_COMPLETED", xp: 350), XPBreakdownEntry(source: "CLASS_BONUS", xp: 70)],
        newCells: 34, newTerritoryMeters: 12600, newRoadsMeters: 9800, discoveries: sampleDiscoveries,
        levelUps: [LevelUp(kind: .overall, from: 7, to: 8)], abilitiesUnlocked: [], titlesUnlocked: ["Wanderer"], flags: [],
        acAwarded: 58, acBreakdown: [ACBreakdownEntry(kind: "RIDE_DISTANCE", ac: 24), ACBreakdownEntry(kind: "NEW_CELLS", ac: 34)], walletBalance: 178
    )

    public static let sampleStats = ExplorationStats(
        cellsVisited: 412, cellsExplored: 130, cellsDiscovered: 900, newTerritoryKm: 96.2, uniqueRoadsKm: 210.4,
        regionsVisited: 7, questsCompleted: 12, discoveriesFound: 30, storyQuestsCompleted: 0,
        totalDistanceMeters: 812_000, totalElevationMeters: 6200, ridesCompleted: 41, averageSpeedMps: 4.6, maxSpeedMps: 14.2
    )

    public static let sampleMonster = WorldObject(
        id: UUID(uuidString: "8A1F0B2C-0000-4000-8000-00000000A001")!, kind: .monster, tier: 2,
        latitude: 51.4952, longitude: -0.0265, name: "Lock Wraith", anchorName: "Southwark Park", bounty: true, rewardAC: 300,
        expiresAt: referenceDate.addingTimeInterval(3 * 86_400),
        monster: MonsterInfo(hp: 200, flavour: "Colder, and it has started waiting by the lock for company.", killMethods: [
            KillMethod(
                method: .pace,
                params: [
                    "windowMeters": .number(1000),
                    "paceSecPerKm": .object(["RIDE": .number(130), "RUN": .number(330), "WALK": .number(660)]),
                    "searchRadiusMeters": .number(1000),
                ],
                hint: "Cover 1000 m at 2:10/km or faster within a kilometre of it."
            ),
            KillMethod(
                method: .rune,
                params: [
                    "shape": .string("TRIANGLE"),
                    "scoreThreshold": .number(0.22),
                    "searchRadiusMeters": .number(1000),
                    "minLengthMeters": .number(300),
                    "maxLengthMeters": .number(4000),
                ],
                hint: "Trace a triangle with your track, within a kilometre of it."
            ),
        ], speciesId: "bog-wraith", sigil: CreatureSigil(body: "wisp", feature: "hood", mark: "reeds"))
    )
    public static let sampleChest = WorldObject(
        id: UUID(uuidString: "8A1F0B2C-0000-4000-8000-00000000A002")!, kind: .chest, tier: 1,
        latitude: 51.4881, longitude: -0.0202, name: "Old chest", anchorName: "Stave Hill", rewardAC: 25,
        expiresAt: referenceDate.addingTimeInterval(3 * 86_400)
    )
    public static let samplePiece = WorldObject(
        id: UUID(uuidString: "8A1F0B2C-0000-4000-8000-00000000A003")!, kind: .collectable, tier: 1,
        latitude: 51.4925, longitude: -0.0340, name: "Ansuz (Road Six)", anchorName: "The Crown", rewardAC: 10,
        expiresAt: referenceDate.addingTimeInterval(3 * 86_400), setId: "RUNES", piece: "Ansuz"
    )
    public static let sampleObjects: [WorldObject] = [sampleMonster, sampleChest, samplePiece]
    /// `GET /world/around` (0.9.2): the world round a roam.
    public static let sampleAround = WorldAround(objects: sampleObjects, places: sampleDiscoveries, importing: false)

    // MARK: Codex

    private static func creature(
        _ id: String, _ name: String, _ family: String, _ flavour: String, hint: String, leaves: String,
        wants: [String], minds: String, rune: String? = nil, elders: (String, String), sigil: CreatureSigil,
        state: CodexState, seen: Int = 0, seenOff: Int = 0
    ) -> CodexCreature {
        CodexCreature(
            id: id, name: name, family: family, flavour: flavour, hint: hint, page: flavour, leaves: leaves,
            wants: wants, minds: [minds], rune: rune,
            elders: [
                CodexElder(tier: 2, name: elders.0, flavour: "", seen: seen > 1),
                CodexElder(tier: 3, name: elders.1, flavour: "", seen: false),
            ],
            sigil: sigil, state: state, seenCount: seen, seenOffCount: seenOff,
            firstSeenAt: seen > 0 ? referenceDate : nil, lastSeenOffAt: seenOff > 0 ? referenceDate : nil
        )
    }

    private static func rune(_ id: String, _ name: String, _ order: Int, _ six: String, _ gloss: String, lends: String,
                             form: String? = nil, held: Int = 0) -> CodexRune {
        CodexRune(id: id, name: name, order: order, six: six, gloss: gloss, lends: lends, roadForm: form,
                  state: held > 0 ? .held : .notFound, found: held)
    }

    /// A smaller codex than the server's, with every kind of page in it.
    public static let sampleCodex = Codex(
        chapters: [
            CodexChapter(id: "WORLD", title: "How it works"),
            CodexChapter(id: "CREATURES", title: "Creatures"),
            CodexChapter(id: "RUNES", title: "Runes"),
            CodexChapter(id: "PEOPLE", title: "Classes"),
            CodexChapter(id: "PLACES", title: "Places"),
        ],
        entries: [
            CodexEntry(id: "the-old-roads", chapter: "WORLD", title: "The basics",
                       body: ["Ride, run or walk around your real streets. Clear the fog, open chests, defeat creatures and finish quests. That's the whole game. The dragons are a bonus."],
                       by: "roads-and-runes", byName: "Roads & Runes"),
            CodexEntry(id: "the-fog", chapter: "WORLD", title: "The fog",
                       body: ["The fog covers places you haven't been. Go there and it clears for good."],
                       by: "roads-and-runes", byName: "Roads & Runes"),
            CodexEntry(id: "old-coin", chapter: "WORLD", title: "Coins",
                       body: ["You earn coins from chests, creatures and quests. Spend them on lamps, runes and things at the stall. Real shops won't take them. We asked."],
                       by: "roads-and-runes", byName: "Roads & Runes"),
            CodexEntry(id: "the-wayfinders", chapter: "PEOPLE", title: "Explorer",
                       body: ["Best at exploring. New roads and new tiles pay the most XP. Always sure it's just round this corner."],
                       by: "roads-and-runes", byName: "Roads & Runes", characterClass: "EXPLORER"),
        ],
        creatures: [
            creature("bog-wraith", "Bog Wraith", "WATER", "A cold, soggy ghost that follows people along the bank.",
                     hint: "Lives by water and the paths beside it.", leaves: "a cold button", wants: ["GROUND", "WORD"],
                     minds: "CLIMB", elders: ("Lock Wraith", "the Long Cold"),
                     sigil: CreatureSigil(body: "wisp", feature: "hood", mark: "reeds"), state: .met, seen: 3, seenOff: 1),
            creature("fen-troll", "Fen Troll", "WATER", "A sleepy troll who lives by the water and hates being woken.",
                     hint: "Lives by water.", leaves: "a bridge nail", wants: ["ROAD", "RUNE"], minds: "WORD", rune: "dagaz",
                     elders: ("Culvert Troll", "Old Arch"), sigil: CreatureSigil(body: "hulk", feature: "horns", mark: "water"),
                     state: .seen, seen: 1),
            creature("rook-lord", "Rook Lord", "GREEN", "Says he's in charge of the park. The rooks disagree.",
                     hint: "Lives near parks and gardens.", leaves: "a black feather", wants: ["GROUND", "WORD"], minds: "CLIMB",
                     elders: ("Rook Baron", "the Parliament"), sigil: CreatureSigil(body: "bird", feature: "crown", mark: "tree"),
                     state: .unseen),
            creature("grey-stag", "Grey Stag", "GREEN", "A proud stag that always stands on the highest bit.",
                     hint: "Lives near high places.", leaves: "a tine", wants: ["CLIMB", "RUNE"], minds: "WORD", rune: "kenaz",
                     elders: ("Grey Hart", "the Grey Royal"), sigil: CreatureSigil(body: "beast", feature: "antlers", mark: "mist"),
                     state: .unseen),
        ],
        runes: [
            rune("fehu", "Fehu", 1, "TRADE", "Your districts pay more coins. Dragons love this one.", lends: "coin"),
            rune("ansuz", "Ansuz", 4, "ROAD", "Your notes reach creatures further away. Keep it short. Trolls read slowly.", lends: "a note", form: "NOTE", held: 1),
            rune("raido", "Raido", 5, "ROAD", "Makes your first hit on a creature stronger. Ogres say it's cheating.", lends: "distance", form: "LOOP", held: 2),
            rune("kenaz", "Kenaz", 6, "ROAD", "Shows you more of the map. Wizards use it to find the loo.", lends: "sight", form: "TRIANGLE"),
            rune("wunjo", "Wunjo", 8, "ROAD", "A café stop counts as a note. At last, a use for cake.", lends: "a stop", form: "STOP"),
            rune("sowilo", "Sowilo", 16, "ROAD", "Rune shapes reach creatures further away. Vampires have complained.", lends: "a rune's reach", form: "ZIGZAG"),
            rune("dagaz", "Dagaz", 23, "ROAD", "Creatures resist nothing on your first journey each day. They aren't morning people.", lends: "the day's first journey", form: "SQUARE"),
        ],
        sixes: [
            CodexSix(id: "ROAD", name: "the Road Six", how: "Found anywhere, as rune stones on the map."),
            CodexSix(id: "TRADE", name: "the Trade Six", how: "Given by your class at the end of a chapter."),
        ],
        people: [],
        counts: CodexCounts(creaturesSeenOff: 1, creaturesSeen: 2, creaturesTotal: 12, runesHeld: 2, runesTotal: 24)
    )

    public static let sampleWorld = WorldSnapshot(
        center: origin, h3Resolution: 9,
        cells: [
            ExplorationCell(h3: "89194ad32c3ffff", state: .visited, firstVisitedAt: referenceDate),
            ExplorationCell(h3: "89194ad32c7ffff", state: .explored, firstVisitedAt: referenceDate),
            ExplorationCell(h3: "89194ad32cbffff", state: .discovered),
        ],
        discoveries: sampleDiscoveries,
        questMarkers: [QuestMarker(questId: questId, title: sampleQuest.title, latitude: 51.5, longitude: -0.02, difficulty: .moderate, questType: "EXPLORE_REGION", status: .available)],
        featureFlags: ["fog_of_war": false, "story_quests": false, "codex": true],
        objects: sampleObjects
    )

    // MARK: Social & meta

    public static let sampleFriend = FriendSummary(id: friendId, displayName: "Bea", characterClass: .explorer, overallLevel: 5, title: "Familiar Face", since: referenceDate)

    public static let sampleParty = Party(
        id: partyId, ownerId: userId, questId: questId, routeId: nil, status: .forming, completionRule: .group,
        members: [
            PartyMember(user: FriendSummary(id: userId, displayName: "Amir", characterClass: .explorer, overallLevel: 8), role: "OWNER", status: "READY"),
            PartyMember(user: sampleFriend, role: "MEMBER", status: "INVITED"),
        ],
        createdAt: referenceDate
    )

    public static let sampleStoryArcs: [StoryArc] = [
        StoryArc(
            slug: "first-light",
            title: "First steps",
            description: "Three short quests to get you going. The fog has been told to expect you.",
            minLevel: 1,
            unlocked: true,
            quests: [
                StoryStep(slug: "first-light-out-of-the-door", sequence: 1, title: "Try a new road",
                          description: "Take roads you've never used. Any will do. The imps have moved the signs, so good luck.", state: .completed),
                StoryStep(slug: "first-light-something-green", sequence: 2, title: "Somewhere green",
                          description: "Visit a green place, then come home a different way. The hedgehogs have tidied up for you.", state: .open, questId: questId),
                StoryStep(slug: "first-light-somewhere-to-look-from", sequence: 3, title: "See the view",
                          description: "Go up somewhere with a good view. You can see all the way to the next troll.", state: .locked),
            ],
            track: "MAIN", act: 1, actTitle: "Getting started", chapter: 1,
            reward: StoryStanding.Reward(title: "Early Riser", ac: 100)
        ),
        StoryArc(
            slug: "what-settles",
            title: "Clear the roads",
            description: "Creatures are blocking the roads and nobody else fancies it. Off you go.",
            minLevel: 1,
            unlocked: false,
            quests: [
                StoryStep(slug: "what-settles-something-in-the-way", sequence: 1, title: "Defeat a creature",
                          description: "There's a creature near you. Tap it on the map to see what it's weak to, then go and defeat it.", state: .ready),
                StoryStep(slug: "what-settles-a-box-nobody-came-back-for", sequence: 2, title: "Open a chest",
                          description: "There's a chest near you. Get close and it's yours. The pirate forgot where he buried it.", state: .locked),
                StoryStep(slug: "what-settles-three-patches", sequence: 3, title: "Three new places",
                          description: "Visit three places you've never been to. The fog there is new and a bit nervous.", state: .locked),
            ],
            track: "MAIN", act: 1, actTitle: "Getting started", chapter: 2, after: "first-light",
            reward: StoryStanding.Reward(title: "Somebody", ac: 150)
        ),
        StoryArc(
            slug: "the-edge-of-the-map",
            title: "Past the edge",
            description: "Three quests that go further than your map does. It's mostly fog out there. Some sheep.",
            characterClass: .explorer,
            minLevel: 2,
            unlocked: true,
            quests: [
                StoryStep(slug: "edge-of-the-map-past-the-fog", sequence: 1, title: "Into the fog",
                          description: "Go down lots of roads you've never used. The fog is mostly harmless.", state: .waiting,
                          waitingReason: "Waiting for new tiles near you."),
            ],
            track: "SIDE", reward: StoryStanding.Reward(title: "Edgewalker", ac: 200)
        ),
    ]

    public static let sampleTitles: [TitleInfo] = [
        TitleInfo(slug: "level-1", name: "Passer-by", source: "LEVEL", how: "Finish your first journey.", earned: true, earnedAt: referenceDate),
        TitleInfo(slug: "level-5", name: "Familiar Face", source: "LEVEL", how: "Reach level 5.", earned: true, earnedAt: referenceDate, worn: true),
        TitleInfo(slug: "arc-first-light", name: "Early Riser", source: "ARC", how: "Finish the story chapter “First steps”.", earned: false),
        TitleInfo(slug: "level-10", name: "Roadwise", source: "LEVEL", how: "Reach level 10.", earned: false),
    ]

    public static let sampleRunes = RunesState(
        runes: [
            RuneInfo(id: "raido", name: "Raido", six: "ROAD", gloss: "Makes your first hit on a creature stronger. Ogres say it's cheating.", roadForm: "LOOP",
                     held: true, rank: 1, shards: 2, inscribed: true,
                     rule: "Your first hit on a creature is 2× stronger.",
                     nextRank: RuneInfo.RankCost(shards: 2, coins: 100)),
            RuneInfo(id: "kenaz", name: "Kenaz", six: "ROAD", gloss: "Shows you more of the map. Wizards use it to find the loo.",
                     roadForm: "TRIANGLE", held: true, rank: 1, rule: "1 extra ring of tiles explored round each place found. You see creatures from 600 m away.",
                     nextRank: RuneInfo.RankCost(shards: 2, coins: 100)),
            RuneInfo(id: "laguz", name: "Laguz", six: "GROUND", held: false,
                     rule: "The first water creature you meet on a journey is weak to distance."),
        ],
        inscribed: ["raido"], slots: 1, slotsAtLevel: [1, 10, 25]
    )

    public static let sampleRuneCuts: [RuneCutInfo] = [
        RuneCutInfo(runeId: "raido", name: "Raido", latitude: 51.4930, longitude: -0.0300, woke: true, source: "WAKING",
                    cutAt: referenceDate.addingTimeInterval(-86_400)),
    ]

    public static let sampleDeeds = DeedsState(
        deeds: [
            DeedsState.Deed(id: "LEGS", name: "Legs", what: "Distance, in all", unit: "km", value: 312.4, tier: 2, next: 1000,
                            title: "Well Travelled", frame: "legs-2"),
            DeedsState.Deed(id: "LUNGS", name: "Lungs", what: "Height climbed, in all", unit: "m", value: 2400, tier: 1, next: 5000,
                            title: "Up and Over", frame: "lungs-1"),
            DeedsState.Deed(id: "EYES", name: "Eyes", what: "Tiles explored, in all", unit: "tiles", value: 412, tier: 1, next: 500,
                            title: "Looker", frame: "eyes-1"),
            DeedsState.Deed(id: "HAND", name: "Hand", what: "Rune shapes ridden, in all", unit: "shapes", value: 1, tier: 1, next: 5,
                            title: "First Cut", frame: "hand-1"),
            DeedsState.Deed(id: "INK", name: "Ink", what: "Notes written on your journeys", unit: "notes", value: 0, tier: 0, next: 1),
        ],
        records: [
            DeedsState.Record(id: "RECORD_FURTHEST", name: "Furthest from where you usually start", unit: "km", value: 14.2),
            DeedsState.Record(id: "RECORD_NEW_GROUND", name: "Most tiles explored on one journey", unit: "tiles", value: 61),
            DeedsState.Record(id: "RECORD_HIGHEST", name: "Highest point reached", unit: "m", value: 142),
        ]
    )

    public static let sampleWeekNotice = WeekNotice(
        week: "2026-W41", kind: "OUTINGS", title: "Go on 3 journeys this week.",
        target: 3, unit: "journeys", progress: 1, done: false, paid: false, coins: 150, xp: 200,
        endsAt: referenceDate.addingTimeInterval(4 * 86_400)
    )

    public static let sampleConfig = AppConfig(
        featureFlags: ["fog_of_war": false, "story_quests": false, "party_quests": false, "strava": false,
                       "wizard_class": true, "warrior_class": true, "scribe_class": true, "codex": true,
                       "pledge": true, "parchment_map": false, "ride_anywhere": true],
        h3Resolution: 9, levels: LevelLimits(max: 50, maxClass: 30), environment: "preview"
    )
}
