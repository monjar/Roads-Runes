"""At a stop the rider reads the place's name, and nothing at a point of the planner's own."""

from types import SimpleNamespace

from app.routing.service import _told_places
from app.routing.stops import tell_stops


def turn(index, sign, lat, metres=100.0, text=""):
    return {
        "index": index,
        "sign": sign,
        "text": text or sign.title(),
        "streetName": "",
        "distanceMeters": metres,
        "durationSeconds": 10,
        "coordinateIndex": index * 10,
        "latitude": lat,
        "longitude": -0.1,
    }


def test_a_place_is_told_by_name_and_a_shape_point_not_at_all():
    way = [
        turn(0, "CONTINUE", 51.500),
        turn(1, "WAYPOINT", 51.505, 0.0, "Waypoint 1"),
        turn(2, "LEFT", 51.506),
        turn(3, "WAYPOINT", 51.510, 40.0, "Waypoint 2"),
        turn(4, "WAYPOINT", 51.505, 0.0, "Waypoint 3"),
        turn(5, "FINISH", 51.500, 0.0),
    ]
    told = tell_stops(way, [(51.5052, -0.1, "Reach the Old Mill")])

    assert [i["sign"] for i in told] == ["CONTINUE", "WAYPOINT", "LEFT", "FINISH"]
    assert told[1]["text"] == "Reach the Old Mill"
    assert [i["index"] for i in told] == [0, 1, 2, 3]
    assert sum(i["distanceMeters"] for i in told) == sum(i["distanceMeters"] for i in way)
    assert told[2]["coordinateIndex"] == 20, "each turn still points at its own place on the line"
    assert way[3]["text"] == "Waypoint 2", "the engine's own answer is left as it was"


def test_a_quest_with_several_places_is_told_of_at_each():
    def goal(title, status="PENDING", lat=None, cells=None):
        extra = {"cells": cells} if cells else {}
        return SimpleNamespace(title=title, status=status, latitude=lat, longitude=lat and -0.1, extra=extra)

    quest = SimpleNamespace(
        objectives=[
            goal("Reach the Old Mill", "COMPLETED", 51.6),
            goal(
                "Reach both places",
                lat=51.5,
                cells=[{"latitude": 51.51, "longitude": 0}, {"latitude": 51.52, "longitude": 0}],
            ),
            goal("Ride 5 km"),
        ]
    )
    pois = [
        {"name": "Asked Café", "latitude": 51.53, "longitude": 0, "requested": True},
        {"name": "Passed Café", "latitude": 51.54, "longitude": 0, "requested": False},
    ]
    assert _told_places(quest, pois) == [
        (51.51, 0.0, "Reach both places"),
        (51.52, 0.0, "Reach both places"),
        (51.53, 0.0, "Stop at Asked Café"),
    ]
