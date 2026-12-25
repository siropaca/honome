"""Test ABR representative points against unrounded Census polygons."""

from math import cos, hypot, radians
import struct


def inside_rings(rings, point):
    """Use even-odd containment across all rings, returning false on a boundary."""
    x, y = point
    inside = False
    for ring in rings:
        ax, ay = ring[-1]
        for bx, by in ring:
            if min(ax, bx) <= x <= max(ax, bx) and min(ay, by) <= y <= max(ay, by):
                if (bx - ax) * (y - ay) == (by - ay) * (x - ax):
                    return False
            if (ay > y) != (by > y) and x < ax + (bx - ax) * (y - ay) / (by - ay):
                inside = not inside
            ax, ay = bx, by
    return inside


class Polygon:
    """A checked SHP record that decodes vertices only when a candidate hits its bounding box."""

    def __init__(self, data):
        """Check dimensions before using the bounding box and ring offsets."""
        if len(data) < 44:
            raise ValueError("Truncated SHP polygon")
        kind, west, south, east, north, parts, count = struct.unpack_from("<I4dII", data)
        if kind != 5 or not parts or len(data) != 44 + parts * 4 + count * 16:
            raise ValueError("Invalid SHP polygon")
        self._data = data
        self.bounds = (west, south, east, north)
        self._parts = parts
        self._count = count
        self._rings = None

    def contains(self, point):
        """Check one representative point, rejecting the exact border and holes."""
        west, south, east, north = self.bounds
        x, y = point
        if not (west < x < east and south < y < north):
            return False
        return inside_rings(self.rings(), point)

    def rings(self):
        """Decode checked, closed rings once for containment and distance."""
        if self._rings is None:
            offsets = struct.unpack_from(f"<{self._parts}I", self._data, 44) + (self._count,)
            if offsets[0] != 0 or any(last - first < 4 for first, last in zip(offsets, offsets[1:])):
                raise ValueError("Invalid SHP ring offsets")
            start = 44 + self._parts * 4
            points = list(struct.iter_unpack("<dd", self._data[start:]))
            self._rings = [points[first:last - 1] for first, last in zip(offsets, offsets[1:])]
            if any(points[first] != points[last - 1] for first, last in zip(offsets, offsets[1:])):
                raise ValueError("Open SHP ring")
        return self._rings

    def distance_metres(self, point, limit=float("inf")):
        """Measure distance to the actual outline, including any holes."""
        lon, lat = point
        x_scale, y_scale = 111_320 * cos(radians(lat)), 110_950
        west, south, east, north = self.bounds
        lower_bound = hypot(max(west - lon, lon - east, 0) * x_scale,
                            max(south - lat, lat - north, 0) * y_scale)
        if lower_bound > limit:
            return lower_bound
        if self.contains(point):
            return 0.0
        best = float("inf")
        for ring in self.rings():
            ax, ay = ring[-1]
            for bx, by in ring:
                x, y = (ax - lon) * x_scale, (ay - lat) * y_scale
                dx, dy = (bx - ax) * x_scale, (by - ay) * y_scale
                norm = dx * dx + dy * dy
                fraction = max(0, min(1, -(x * dx + y * dy) / norm)) if norm else 0
                best = min(best, hypot(x + fraction * dx, y + fraction * dy))
                ax, ay = bx, by
        return best



def read_polygons(path):
    """Yield original geometry in SHP record order for a strict join with DBF rows."""
    with path.open("rb") as stream:
        size = path.stat().st_size
        header = stream.read(100)
        if (len(header) != 100 or struct.unpack_from(">I", header)[0] != 9994
                or struct.unpack_from(">I", header, 24)[0] * 2 != size
                or struct.unpack_from("<II", header, 28) != (1000, 5)):
            raise ValueError("Invalid SHP header")
        number = 1
        while record := stream.read(8):
            if len(record) != 8:
                raise ValueError("Truncated SHP record header")
            index, halfwords = struct.unpack(">II", record)
            length = halfwords * 2
            if index != number or length > size - stream.tell():
                raise ValueError("Invalid SHP record index")
            yield Polygon(stream.read(length))
            number += 1
