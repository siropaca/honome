"""Write the independent synthetic Swift test fixture in HNR1 format."""

from hashlib import sha256
from pathlib import Path
import struct

from regions import HERE, WORK, package

X, Y = 140_870_000, 38_260_000


def box(west, south, east, north):
    """Return a clockwise rectangle in fixture coordinates."""
    return [(west, south), (west, north), (east, north), (east, south)]


def uv(value):
    """Write a small base-128 integer."""
    if value < 128:
        return bytes([value])
    return bytes([(value & 127) | 128]) + uv(value >> 7)


def sv(value):
    """Write a ZigZag delta."""
    return uv(value * 2 if value >= 0 else -value * 2 - 1)


def fixed(values):
    """Write a sequence of little-endian integer words."""
    return struct.pack(f"<{len(values)}I", *values)


def extent(points):
    """Compute the actual bounds of one or more rings."""
    x, y = zip(*points)
    return X + min(x), Y + min(y), X + max(x), Y + max(y)


def block(areas, path):
    """Encode a synthetic block with one grid cell and one empty broad list."""
    strings, word_offsets, shape_offsets = {}, [], []
    word_data, shapes, points = bytearray(), bytearray(), []
    for names, rings in areas:
        shape_offsets.append(len(shapes))
        points_of_area = [point for ring in rings for point in ring]
        points.extend(points_of_area)
        bounds = extent(points_of_area)
        shapes.extend(fixed(bounds))
        shapes.append(0)
        for name in names:
            if name not in strings:
                strings[name] = len(strings)
                word_offsets.append(len(word_data))
                word_data.extend(name.encode())
            shapes.extend(uv(strings[name]))
        shapes.extend(uv(len(rings)))
        for ring in rings:
            shapes.extend(uv(len(ring)))
            previous_x, previous_y = bounds[:2]
            for x, y in ring:
                shapes.extend(sv(X + x - previous_x) + sv(Y + y - previous_y))
                previous_x, previous_y = X + x, Y + y
    ids = bytes([0, len(areas), 0] + [1] * (len(areas) - 1))
    cell = Y // 10_000 * 100_000 + X // 10_000
    path.write_bytes(
        fixed(extent(points)) + fixed([len(areas), 1, len(strings), len(ids)])
        + fixed(word_offsets + [len(word_data)]) + word_data
        + fixed(shape_offsets + [len(shapes)]) + fixed([cell, 1]) + ids + shapes
    )


def area(code, label, rings, *, base=None, group=None, city="見本市", kind="8101", flag=""):
    """Assemble a named area or a water blocker."""
    names = (code[:5], city, code, label, label, label if base is None else base,
             code if group is None else group, flag, kind)
    return names, rings


def main():
    """Make adjacent chome, a hole, a water survey area, an overlap and a prefectural seam."""
    first, second = WORK / "fixture-04.block", WORK / "fixture-05.block"
    WORK.mkdir(exist_ok=True)
    code = "04001000001"
    # The first chome includes another shell of the same area code (an exclave).
    block([
        area(code, "青葉一丁目", [box(0, 0, 1000, 1000), box(4300, 300, 4800, 800)], base="青葉", flag="E1"),
        area("04001000002", "青葉二丁目", [box(1000, 0, 2000, 1000)], base="青葉", group=code),
        area("04001000003", "若葉", [box(2000, 0, 3000, 1000), box(2250, 250, 2750, 750)[::-1]]),
        area("04001000004", "池の町", [box(1500, 1050, 2300, 1600)]),
        area("04001", "", [box(1700, 1100, 2200, 1500)], kind="8154"),
        area("04001", "", [box(200, 1050, 800, 1600)], group=""),
        area("04001000008", "並木町", [box(800, 1050, 1300, 1600)]),
        area("04001000005", "重なり", [box(2400, 1100, 2800, 1600)]),
        area("04001000006", "広い町", [box(5000, 3000, 9000, 7000)]),
        area("04001000007", "双葉", [box(3000, 3500, 3700, 4200)
             + [(3000, 3500), (3000, 2800), (2300, 2800), (2300, 3500)]]),
    ], first)
    block([
        area("05001000001", "県境", [box(3000, 0, 4000, 1000)], city="別市"),
        area("05001000002", "重なり先", [box(2500, 1100, 2900, 1600)], city="別市"),
    ], second)
    fixture = HERE.parent.parent / "Packages/HONOMEKit/Tests/HONOMERegionTests/Fixtures/sample.hnr"
    package([first, second], fixture, version=2)
    print(f"{fixture.name}: {sha256(fixture.read_bytes()).hexdigest()}")


if __name__ == "__main__":
    main()
