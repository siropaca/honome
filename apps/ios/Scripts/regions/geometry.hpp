#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <compare>
#include <cstdint>
#include <limits>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

/// Aborts the build with a source or invariant failure.
inline void require(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}

struct Point {
    int32_t x, y;
    auto operator<=>(const Point&) const = default;
};

struct Box {
    int32_t west = INT32_MAX, south = INT32_MAX, east = INT32_MIN, north = INT32_MIN;

    /// Extends this box to cover a vertex.
    void include(Point p) {
        west = std::min(west, p.x);
        south = std::min(south, p.y);
        east = std::max(east, p.x);
        north = std::max(north, p.y);
    }

    /// Tests closed boxes so segments on the edge are still candidates.
    bool intersects(Box b) const {
        return west <= b.east && b.west <= east && south <= b.north && b.south <= north;
    }

    /// Counts the intersected cells of a positive-coordinate grid.
    int64_t cells(int step) const {
        return int64_t(east / step - west / step + 1) * (north / step - south / step + 1);
    }
};

/// Returns the smallest box containing a segment.
inline Box bounds(Point a, Point b) {
    Box extent;
    extent.include(a);
    extent.include(b);
    return extent;
}

/// Packs two 32-bit values as a key without dropping leading bits.
inline uint64_t pairKey(uint32_t a, uint32_t b) {
    return (uint64_t(a) << 32) | b;
}

/// Returns the signed double area of an integer triangle.
inline int64_t turn(Point a, Point b, Point c) {
    return int64_t(b.x - a.x) * (c.y - a.y) - int64_t(b.y - a.y) * (c.x - a.x);
}

/// Tests collinear contact including both endpoints.
inline bool onSegment(Point p, Point a, Point b) {
    return turn(a, b, p) == 0 && bounds(a, b).intersects(bounds(p, p));
}

/// Detects a crossing strictly inside both segments.
inline bool crosses(Point a, Point b, Point c, Point d) {
    auto opposite = [](int64_t x, int64_t y) { return (x < 0 && y > 0) || (x > 0 && y < 0); };
    return opposite(turn(a, b, c), turn(a, b, d)) && opposite(turn(c, d, a), turn(c, d, b));
}

/// Tests the open interior of the triangle swept by a simplification.
inline bool insideTriangle(Point p, Point a, Point b, Point c) {
    const auto x = turn(a, b, p), y = turn(b, c, p), z = turn(c, a, p);
    return (x > 0 && y > 0 && z > 0) || (x < 0 && y < 0 && z < 0);
}

/// Bounds local distance in either axis at Japanese latitudes, in metres per microdegree.
constexpr double metreCeiling = 0.112;

/// Returns a conservative point-to-segment distance in metres.
inline double distanceBound(Point p, Point a, Point b) {
    const double x = b.x - a.x, y = b.y - a.y;
    const double px = p.x - a.x, py = p.y - a.y;
    const double length = x * x + y * y;
    const double t = length ? std::clamp((px * x + py * y) / length, 0., 1.) : 0.;
    return metreCeiling * std::hypot(px - t * x, py - t * y);
}

struct Ring {
    std::vector<uint32_t> vertices;
    uint32_t area;
    bool hole;
};

struct Area {
    std::array<std::string, 10> names;
    std::vector<Ring> rings;
    bool blocked = false;
    bool keepOriginal = false;
};

struct Source {
    std::vector<Point> vertices;
    std::vector<Area> areas;
    double roundingError = 0;
};

/// Computes winding without depending on the arbitrary ring origin.
inline long double signedArea(const std::vector<uint32_t>& ring, const std::vector<Point>& points) {
    long double sum = 0;
    for (size_t i = 1; i < ring.size(); ++i) {
        sum += turn(points[ring[0]], points[ring[i - 1]], points[ring[i]]);
    }
    return sum;
}

/// Locates a point in a ring, treating a point on its boundary as contact.
inline bool contains(const Ring& ring, const std::vector<Point>& points, Point p) {
    bool inside = false;
    Point a = points[ring.vertices.back()];
    for (uint32_t i : ring.vertices) {
        const Point b = points[i];
        if (onSegment(p, a, b)) return true;
        if ((a.y > p.y) != (b.y > p.y) && (turn(a, b, p) > 0) == (b.y > a.y)) inside = !inside;
        a = b;
    }
    return inside;
}

/// Returns a grid key ordered by row then column.
inline uint32_t cellKey(int x, int y) {
    return uint32_t(y * 100000 + x);
}

struct Grid {
    int step;
    int broadLimit;
    std::unordered_map<uint32_t, std::vector<uint32_t>> cells;
    std::vector<uint32_t> broad;

    /// Indexes a box, keeping huge boxes in a separate list.
    void insert(Box box, uint32_t id) {
        if (box.cells(step) > broadLimit) {
            broad.push_back(id);
            return;
        }
        for (int y = box.south / step; y <= box.north / step; ++y) {
            for (int x = box.west / step; x <= box.east / step; ++x) {
                cells[cellKey(x, y)].push_back(id);
            }
        }
    }

    /// Visits boxes that could intersect the query without enumerating an enormous grid.
    template<class Visitor>
    void visit(Box box, size_t population, Visitor visitor) const {
        if (box.cells(step) > 4096) {
            for (uint32_t id = 0; id < population; ++id) if (visitor(id)) return;
            return;
        }
        for (uint32_t id : broad) if (visitor(id)) return;
        for (int y = box.south / step; y <= box.north / step; ++y) {
            for (int x = box.west / step; x <= box.east / step; ++x) {
                const auto it = cells.find(cellKey(x, y));
                if (it == cells.end()) continue;
                for (uint32_t id : it->second) if (visitor(id)) return;
            }
        }
    }
};
