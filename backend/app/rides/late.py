"""What reaches a journey after it was counted (0.9.3).

A batch of fixes sent in a tunnel can arrive when the journey is already in the
Journal. It used to be refused for good: the phone sent it on every launch, and the
track kept its hole. Now it joins the track and the map.

Nothing here pays. The rewards were settled when the journey was counted, and the XP
and coin writers would pay it again. Running this twice changes nothing: only cells
the rider has never been in are added, so no visit is counted twice.
"""

from __future__ import annotations

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import Settings
from app.core.geo import encode_polyline
from app.core.logging import get_logger
from app.core.security import utcnow
from app.exploration.cells import TraversalResult, traverse
from app.exploration.service import cells_last_passed, record_traversal
from app.rides import service
from app.rides.models import Ride, RideRoute
from app.rides.processing import _simplify
from app.rides.validation import as_raw, validate_points

log = get_logger(__name__)


async def merge(db: AsyncSession, settings: Settings, ride: Ride) -> None:
    """The journey's line, length and new cells, from every fix it now holds."""
    if "PROCESSING_ERROR" in (ride.flags or []):
        return  # never counted; `jobs.reprocess` will read these fixes with the rest
    validation = validate_points(as_raw(await service.points(db, ride)), activity=ride.activity)
    points = validation.points
    if not points:
        return
    coords = _simplify(points)
    lats, lons = [c[1] for c in coords], [c[0] for c in coords]
    route = await db.scalar(select(RideRoute).where(RideRoute.ride_id == ride.id))
    if route is None:
        route = RideRoute(ride_id=ride.id)
        db.add(route)
    route.coordinates = coords
    route.encoded_polyline = encode_polyline((c[1], c[0]) for c in coords)
    route.min_lat, route.max_lat = min(lats), max(lats)
    route.min_lon, route.max_lon = min(lons), max(lons)
    ride.point_count = len(points)
    ride.distance_meters = max(ride.distance_meters, round(validation.computed_distance_m, 1))
    new_cells: list[str] = []
    # A suspicious journey earns no ground, late or not (`process_ride`).
    if not validation.suspicious and not any(str(f).startswith("IMPOSSIBLE") for f in ride.flags or []):
        been = await cells_last_passed(db, ride.user_id)
        trace = traverse([(p.latitude, p.longitude) for p in points], settings.h3_resolution)
        fresh = TraversalResult({c: t for c, t in trace.cells.items() if c not in been})
        outcome = await record_traversal(
            db,
            ride.user_id,
            fresh,
            [c for c in ride.client_cells or [] if c not in been],
            settings.h3_resolution,
            settings.explored_distance_threshold_meters,
            ride.ended_at or utcnow(),
        )
        new_cells = outcome.new_cells
    await db.flush()
    log.info("ride_late_data_merged", ride_id=str(ride.id), points=len(points), new_cells=len(new_cells))
