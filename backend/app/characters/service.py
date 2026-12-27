from __future__ import annotations

import uuid
from datetime import datetime, timedelta
from typing import Any

from sqlalchemy import delete, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.characters import catalog
from app.characters.models import Bike, Character, CharacterAbility, RiderProfile
from app.characters.schemas import (
    AbilityOut,
    AbilityState,
    BikeIn,
    BikeOut,
    BikePatch,
    CharacterCreate,
    CharacterOut,
    ClassInfo,
    ClassProgressOut,
    RiderProfileIO,
    TitleOut,
)
from app.characters.sheet import build_sheet
from app.core import names
from app.core.activity import normalise
from app.core.config import Settings
from app.core.errors import Conflict, FeatureDisabled, NotFound
from app.core.feature_flags import class_enabled
from app.core.security import utcnow
from app.discoveries.models import UserDiscovery
from app.economy import service as economy
from app.economy.models import UserStreak, Wallet, WalletTransaction
from app.economy.rules import class_change_terms
from app.economy.streaks import get_streak
from app.exploration.models import UserExplorationCell
from app.lore.catalog import with_article
from app.progression.engine import ability_points_between, level_bounds
from app.progression.models import CharacterTitle, RewardEvent, XPEvent
from app.quests.models import QuestInstance, QuestObjective, QuestProgressEvent
from app.users.models import User
from app.world_objects.models import WorldObject

UNKNOWN_CLASS = "That class doesn't exist. Pick Explorer, Wizard, Warrior or Scribe."
BIKE_NOT_FOUND = "That bike isn't in your list. Pick one of your bikes and try again."


def not_open_yet(class_id: str) -> str:
    return f"The {catalog.classes()[class_id]['name']} class isn't open yet. Pick another class for now."


BIKE_DEFAULTS = {
    "ROAD": (False, False, 0),
    "GRAVEL": (True, True, 2),
    "MOUNTAIN": (True, True, 3),
    "HYBRID": (True, False, 1),
    "FOLDING": (False, False, 0),
    "OTHER": (True, False, 1),
}


async def get_character(db: AsyncSession, user: User) -> Character:
    character = await db.scalar(select(Character).where(Character.user_id == user.id))
    if character is None:
        raise NotFound("You have no character yet. Create one first.", code="NO_CHARACTER")
    return character


async def maybe_character(db: AsyncSession, user_id: uuid.UUID) -> Character | None:
    return await db.scalar(select(Character).where(Character.user_id == user_id))


def ability_map(character: Character) -> dict[str, int]:
    """The knacks that count: the current trade's. Another trade's knacks stay
    learned and count again on going back to it."""
    trade = {a["id"] for a in catalog.abilities_for_class(character.character_class)}
    return {a.ability_id: a.rank for a in character.abilities if a.ability_id in trade}


def knacks_to_choose(character: Character) -> int:
    """Knacks this trade has earned and not yet chosen. Derived per trade from its
    level and what it has learned, so a change of trade cannot spend one trade's
    points on another's knacks, and nothing is stored to drift."""
    earned = ability_points_between(1, character.class_level)
    return max(0, earned - sum(ability_map(character).values()))


def ability_states(character: Character) -> list[AbilityState]:
    owned = ability_map(character)
    points = knacks_to_choose(character)
    states = []
    for ability in catalog.abilities_for_class(character.character_class):
        rank = owned.get(ability["id"], 0)
        can_unlock = points > 0 and character.class_level >= ability["requiredClassLevel"] and rank < ability["maxRank"]
        states.append(
            AbilityState(
                ability=AbilityOut(**ability, working=catalog.is_working(ability)),
                rank=rank,
                unlocked=rank > 0,
                canUnlock=can_unlock,
            )
        )
    return states


def class_change_offer(character: Character) -> tuple[int, datetime | None]:
    """What the next class change costs, and when it is allowed (None: now).

    The first change is free: a class picked at onboarding, before a single ride,
    is a guess. After that a change costs coins and waits a day, so a class is a
    choice rather than a toggle.
    """
    terms = class_change_terms()
    cost = 0 if terms["firstFree"] and character.class_changes == 0 else int(terms["costAC"])
    next_at = None
    if character.class_changed_at is not None:
        next_at = character.class_changed_at + timedelta(hours=float(terms["cooldownHours"]))
        if next_at <= utcnow():
            next_at = None
    return cost, next_at


async def character_out(db: AsyncSession, character: Character) -> CharacterOut:
    from app.inventory.service import sheet_for

    streak = await get_streak(db, character.user_id)
    return to_character_out(
        character,
        sheet=(await sheet_for(db, character)).to_dict(),
        active_coins=await economy.balance(db, character.user_id),
        streak_days=_live_streak_days(streak),
        longest_streak_days=streak.longest_days if streak else 0,
        streak_active_today=bool(streak and streak.last_activity_date == utcnow().date()),
    )


def _live_streak_days(streak: UserStreak | None) -> int:
    """A streak whose last day was before yesterday is already over, whatever the row says."""
    if streak is None or streak.last_activity_date is None:
        return 0
    return streak.current_days if (utcnow().date() - streak.last_activity_date).days <= 1 else 0


def to_character_out(
    character: Character,
    *,
    active_coins: int = 0,
    streak_days: int = 0,
    longest_streak_days: int = 0,
    streak_active_today: bool = False,
    sheet: dict[str, Any] | None = None,
) -> CharacterOut:
    o_floor, o_next = level_bounds(character.overall_level, "overall")
    c_floor, c_next = level_bounds(character.class_level, "class")
    cost, next_at = class_change_offer(character)
    return CharacterOut(
        id=character.id,
        name=character.name,
        characterClass=character.character_class,
        overallLevel=character.overall_level,
        overallXP=character.overall_xp,
        nextOverallLevelXP=o_next,
        overallLevelFloorXP=o_floor,
        classLevel=character.class_level,
        classXP=character.class_xp,
        nextClassLevelXP=c_next,
        classLevelFloorXP=c_floor,
        title=character.title,
        abilities=ability_states(character),
        unspentAbilityPoints=knacks_to_choose(character),
        createdAt=character.created_at,
        activeCoins=active_coins,
        classChanges=character.class_changes,
        nextClassChangeAt=next_at,
        classChangeCostAC=cost,
        classProgress={
            cid: ClassProgressOut(classXp=int(p.get("classXp", 0)), classLevel=int(p.get("classLevel", 1)))
            for cid, p in (character.class_progress or {}).items()
        },
        streakDays=streak_days,
        longestStreakDays=longest_streak_days,
        streakActiveToday=streak_active_today,
        sheet=sheet if sheet is not None else build_sheet(character).to_dict(),
        titlePinned=bool(character.title_pinned),
    )


async def title_list(db: AsyncSession, character: Character) -> list[TitleOut]:
    """Every title there is, the earned ones first in the order they came."""
    from app.progression import titles as title_catalogue
    from app.progression.service import earned_titles

    earned = {t.slug: t for t in await earned_titles(db, character)}
    out = [
        TitleOut(
            slug=t["slug"],
            name=t["name"],
            source=t["source"],
            how=t["how"],
            earned=t["slug"] in earned,
            earnedAt=earned[t["slug"]].earned_at if t["slug"] in earned else None,
            worn=t["name"] == character.title,
        )
        for t in title_catalogue.catalogue()
    ]
    # A district's title (0.9.0, "Warden of Rotherhithe") is listed once it is earned.
    from app.progression.service import title_entry

    for slug, row in earned.items():
        if not slug.startswith(title_catalogue.DISTRICT_PREFIX):
            continue
        entry = await title_entry(db, slug)
        if entry is not None:
            out.append(
                TitleOut(
                    slug=slug,
                    name=entry["name"],
                    source=entry["source"],
                    how=entry["how"],
                    earned=True,
                    earnedAt=row.earned_at,
                    worn=entry["name"] == character.title,
                )
            )
    return sorted(out, key=lambda t: (not t.earned, t.earnedAt or utcnow()))


def class_list(settings: Settings) -> list[ClassInfo]:
    return [
        ClassInfo(
            id=cid,
            name=c["name"],
            tagline=c["tagline"],
            description=c["description"],
            enabled=class_enabled(settings, cid),
            guild=c.get("guild"),
            saying=c.get("saying"),
            crest=c.get("crest"),
        )
        for cid, c in catalog.classes().items()
    ]


async def create_character(db: AsyncSession, settings: Settings, user: User, payload: CharacterCreate) -> Character:
    if await maybe_character(db, user.id) is not None:
        raise Conflict("You already have a character. You can change its class instead.")
    if payload.characterClass not in catalog.classes():
        raise NotFound(UNKNOWN_CLASS)
    if not class_enabled(settings, payload.characterClass):
        raise FeatureDisabled(not_open_yet(payload.characterClass))
    character = Character(
        user_id=user.id,
        name=names.clean(payload.name),
        character_class=payload.characterClass,
    )
    db.add(character)
    # Every rider gets a default profile; it is separate from the RPG character.
    if await db.scalar(select(RiderProfile).where(RiderProfile.user_id == user.id)) is None:
        db.add(RiderProfile(user_id=user.id))
    await db.flush()
    from app.progression.service import award_title

    await award_title(db, character, "level-1")
    await db.refresh(character)
    return character


async def change_class(db: AsyncSession, settings: Settings, character: Character, new_class: str) -> Character:
    """Switches class, keeping everything but the class itself.

    Overall level and XP, coins, discoveries and the ability points already
    earned all stay. Class XP and level are put away under the old class and the
    new class's own are taken back out (a class never played starts at 1), so
    switching back costs nothing but the fee. Quests still on offer for the old
    class are withdrawn; accepted and active ones are the rider's to finish.
    """
    if new_class not in catalog.classes():
        raise NotFound(UNKNOWN_CLASS)
    if not class_enabled(settings, new_class):
        raise FeatureDisabled(not_open_yet(new_class))
    old_class = character.character_class
    if new_class == old_class:
        raise Conflict(
            f"You're already {with_article(catalog.classes()[new_class]['name'])}. Pick a different class.",
            code="SAME_CLASS",
        )
    cost, next_at = class_change_offer(character)
    if next_at is not None:
        raise Conflict(
            "You changed class less than a day ago. Try again tomorrow.",
            code="CLASS_CHANGE_COOLDOWN",
            details={"retryAt": next_at.isoformat()},
        )
    if cost:
        await economy.debit(db, character.user_id, cost, "CLASS_CHANGE", payload={"from": old_class, "to": new_class})
    progress = dict(character.class_progress or {})
    progress[old_class] = {"classXp": character.class_xp, "classLevel": character.class_level}
    restored = progress.get(new_class) or {}
    character.class_xp = int(restored.get("classXp", 0))
    character.class_level = int(restored.get("classLevel", 1))
    character.class_progress = progress
    character.character_class = new_class
    character.class_changes += 1
    character.class_changed_at = utcnow()
    await db.execute(
        update(QuestInstance)
        .where(
            QuestInstance.user_id == character.user_id,
            QuestInstance.status == "AVAILABLE",
            QuestInstance.character_class == old_class,
        )
        .values(status="EXPIRED")
    )
    await db.flush()
    await db.refresh(character)
    return character


async def reset_character(db: AsyncSession, user: User) -> None:
    """Starts the character over: the RPG side goes, the rides stay.

    Gone: the character and its abilities, every quest, the XP and coin ledgers,
    the explored cells and the places found, pledges and letters (0.7.3), legends (0.8.0; lairs
    and buried treasure go with the world objects), districts explored (0.9.0; the
    districts themselves are the map's, and stay). Kept: rides and their journal
    entries (they happened), bikes, the riding profile, friends and connections.
    """
    character = await maybe_character(db, user.id)
    if character is None:
        raise NotFound("You have no character yet. Create one first.", code="NO_CHARACTER")
    quest_ids = select(QuestInstance.id).where(QuestInstance.user_id == user.id)
    await db.execute(delete(QuestProgressEvent).where(QuestProgressEvent.quest_id.in_(quest_ids)))
    await db.execute(delete(QuestObjective).where(QuestObjective.quest_id.in_(quest_ids)))
    await db.execute(delete(QuestInstance).where(QuestInstance.user_id == user.id))
    from app.between.models import Letter, Pledge
    from app.districts.models import UserRegion
    from app.inventory.models import CharacterDeed, InventoryItem, ItemEvent, Loadout, RuneCut, RuneHolding
    from app.legends.models import OldOne

    for model in (
        UserRegion,
        OldOne,
        Pledge,
        Letter,
        CharacterTitle,
        RuneHolding,
        InventoryItem,
        Loadout,
        RuneCut,
        ItemEvent,
        CharacterDeed,
        XPEvent,
        RewardEvent,
        WalletTransaction,
        Wallet,
        UserStreak,
        UserExplorationCell,
        UserDiscovery,
        WorldObject,
    ):
        await db.execute(delete(model).where(model.user_id == user.id))
    await db.delete(character)
    await db.flush()


async def unlock_ability(db: AsyncSession, character: Character, ability_id: str) -> Character:
    ability = catalog.abilities_by_id().get(ability_id)
    if ability is None or ability["characterClass"] != character.character_class:
        raise NotFound("That skill belongs to another class. Pick one of your own class's skills.")
    if character.class_level < ability["requiredClassLevel"]:
        class_name = catalog.classes()[character.character_class]["name"]
        raise Conflict(
            f"{ability['name']} opens at {class_name} level {ability['requiredClassLevel']}. "
            "Earn class XP on your journeys to reach it.",
            code="ABILITY_LOCKED",
        )
    if knacks_to_choose(character) <= 0:
        raise Conflict(
            "You have no skill points to spend. Your class earns them as it levels up.", code="NO_ABILITY_POINTS"
        )
    existing = next((a for a in character.abilities if a.ability_id == ability_id), None)
    if existing and existing.rank >= ability["maxRank"]:
        raise Conflict(
            "That skill is already at its highest rank. Spend your point on another skill.", code="ABILITY_MAX_RANK"
        )
    if existing:
        existing.rank += 1
    else:
        character.abilities.append(CharacterAbility(character_id=character.id, ability_id=ability_id, rank=1))
    # Kept in step for anything still reading the column; the count is derived.
    character.ability_points = knacks_to_choose(character)
    await db.flush()
    return character


# Bikes -------------------------------------------------------------------


def bike_out(bike: Bike) -> BikeOut:
    return BikeOut(
        id=bike.id,
        name=bike.name,
        bikeType=bike.bike_type,
        allowGravel=bike.allow_gravel,
        allowTrails=bike.allow_trails,
        maxTechnicalSurface=bike.max_technical_surface,
        isDefault=bike.is_default,
    )


async def list_bikes(db: AsyncSession, user: User) -> list[Bike]:
    return list(
        (
            await db.execute(
                select(Bike).where(Bike.user_id == user.id, Bike.archived.is_(False)).order_by(Bike.created_at)
            )
        ).scalars()
    )


async def default_bike(db: AsyncSession, user_id: uuid.UUID) -> Bike | None:
    bikes = list((await db.execute(select(Bike).where(Bike.user_id == user_id, Bike.archived.is_(False)))).scalars())
    return next((b for b in bikes if b.is_default), bikes[0] if bikes else None)


async def create_bike(db: AsyncSession, user: User, payload: BikeIn) -> Bike:
    gravel, trails, technical = BIKE_DEFAULTS[payload.bikeType]
    existing = await list_bikes(db, user)
    bike = Bike(
        user_id=user.id,
        name=payload.name.strip(),
        bike_type=payload.bikeType,
        allow_gravel=gravel if payload.allowGravel is None else payload.allowGravel,
        allow_trails=trails if payload.allowTrails is None else payload.allowTrails,
        max_technical_surface=technical if payload.maxTechnicalSurface is None else payload.maxTechnicalSurface,
        is_default=payload.isDefault or not existing,
    )
    if bike.is_default:
        for other in existing:
            other.is_default = False
    db.add(bike)
    await db.flush()
    return bike


async def update_bike(db: AsyncSession, user: User, bike_id: uuid.UUID, patch: BikePatch) -> Bike:
    bike = await db.get(Bike, bike_id)
    if bike is None or bike.user_id != user.id or bike.archived:
        raise NotFound(BIKE_NOT_FOUND)
    if patch.name is not None:
        bike.name = patch.name.strip()
    if patch.bikeType is not None:
        bike.bike_type = patch.bikeType
    if patch.allowGravel is not None:
        bike.allow_gravel = patch.allowGravel
    if patch.allowTrails is not None:
        bike.allow_trails = patch.allowTrails
    if patch.maxTechnicalSurface is not None:
        bike.max_technical_surface = patch.maxTechnicalSurface
    if patch.isDefault:
        for other in await list_bikes(db, user):
            other.is_default = other.id == bike.id
    await db.flush()
    return bike


async def delete_bike(db: AsyncSession, user: User, bike_id: uuid.UUID) -> None:
    bike = await db.get(Bike, bike_id)
    if bike is None or bike.user_id != user.id:
        raise NotFound(BIKE_NOT_FOUND)
    bike.archived = True
    bike.is_default = False
    await db.flush()


# Rider profile -------------------------------------------------------------


async def get_rider_profile(db: AsyncSession, user_id: uuid.UUID) -> RiderProfile:
    profile = await db.scalar(select(RiderProfile).where(RiderProfile.user_id == user_id))
    if profile is None:
        profile = RiderProfile(user_id=user_id)
        db.add(profile)
        await db.flush()
    return profile


def rider_profile_out(profile: RiderProfile) -> RiderProfileIO:
    return RiderProfileIO(
        comfortableDistanceKm=profile.comfortable_distance_km,
        comfortableElevationGain=profile.comfortable_elevation_gain,
        maxPreferredGradient=profile.max_preferred_gradient,
        trafficTolerance=profile.traffic_tolerance,
        gravelComfort=profile.gravel_comfort,
        technicalTrailComfort=profile.technical_trail_comfort,
        cyclewayPreference=profile.cycleway_preference,
        defaultActivity=normalise(profile.default_activity),
        runDistanceKm=profile.run_distance_km,
        walkDistanceKm=profile.walk_distance_km,
    )


async def put_rider_profile(db: AsyncSession, user: User, payload: RiderProfileIO) -> RiderProfile:
    profile = await get_rider_profile(db, user.id)
    profile.comfortable_distance_km = payload.comfortableDistanceKm
    profile.comfortable_elevation_gain = payload.comfortableElevationGain
    profile.max_preferred_gradient = payload.maxPreferredGradient
    profile.traffic_tolerance = payload.trafficTolerance
    profile.gravel_comfort = payload.gravelComfort
    profile.technical_trail_comfort = payload.technicalTrailComfort
    profile.cycleway_preference = payload.cyclewayPreference
    profile.default_activity = normalise(payload.defaultActivity)
    profile.run_distance_km = payload.runDistanceKm
    profile.walk_distance_km = payload.walkDistanceKm
    await db.flush()
    return profile
