"""At a stop the rider reads the place's name, and nothing at a point of the planner's own."""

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
