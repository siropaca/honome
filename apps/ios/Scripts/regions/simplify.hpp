#pragma once

#include "geometry.hpp"

#include <tuple>
#include <unordered_set>

/// Marks a source polygon if rounding collapsed a ring, changed winding or broke hole nesting.
inline void auditRings(Area& area, const std::vector<Point>& points) {
    for (const auto& ring : area.rings) {
        const long double winding = signedArea(ring.vertices, points);
        if (ring.vertices.size() < 3 || winding == 0 || ((winding > 0) != ring.hole)) {
            area.blocked = true;
            continue;
        }
        const std::unordered_set<uint32_t> distinct(ring.vertices.begin(), ring.vertices.end());
        if (distinct.size() != ring.vertices.size()) area.keepOriginal = true;
        if (!ring.hole) continue;
        const Point sample = points[ring.vertices.front()];
        if (std::none_of(area.rings.begin(), area.rings.end(), [&](const Ring& shell) {
            return !shell.hole && contains(shell, points, sample);
        })) area.blocked = true;
    }
}

struct EdgeOccurrence {
    uint32_t first, last;
    int ring;
    bool forward;
};

struct Edge {
    uint32_t first, last;
    int ringA, ringB;
    double error;
    bool active = true;

    /// Returns the end opposite the supplied incident vertex.
    uint32_t opposite(uint32_t vertex) const { return first == vertex ? last : first; }
};

struct Incidence {
    std::array<uint32_t, 2> edges{};
    int degree = 0;

    /// Remembers only two edges, since junctions are never simplified.
    void add(uint32_t edge) {
        if (degree < 2) edges[degree] = edge;
        ++degree;
    }

    /// Replaces an edge with its simplified continuation.
    void replace(uint32_t oldEdge, uint32_t newEdge) {
        for (int i = 0; i < std::min(degree, 2); ++i) {
            if (edges[i] == oldEdge) edges[i] = newEdge;
        }
    }
};

class Topology {
    Source& source;
    std::vector<Ring*> rings;
    std::vector<size_t> remaining;
    std::vector<Incidence> links;
    std::vector<Edge> edges;
    std::vector<uint32_t> seen;
    std::vector<bool> removed;
    Grid grid{2000, 256, {}, {}};
    uint32_t visitID = 0;

    /// Registers an edge in the intersection index.
    uint32_t index(Edge edge) {
        const uint32_t id = uint32_t(edges.size());
        grid.insert(bounds(source.vertices[edge.first], source.vertices[edge.last]), id);
        edges.push_back(edge);
        seen.push_back(0);
        return id;
    }

    /// Retains crossed edges so local lookup sees the same gaps and overlaps as the source.
    void retainCrossedEdge(const Edge& edge, bool substantial) {
        for (int ring : {edge.ringA, edge.ringB}) {
            if (ring < 0) continue;
            auto& area = source.areas[rings[ring]->area];
            area.keepOriginal = true;
            area.blocked |= substantial;
        }
    }

    /// Visits indexed segments once per query even if they span several cells.
    template<class Visitor>
    void visit(Box area, Visitor visitor) {
        ++visitID;
        grid.visit(area, edges.size(), [&](uint32_t id) {
            if (seen[id] == visitID) return false;
            seen[id] = visitID;
            return visitor(id, edges[id]);
        });
    }

    /// Leaves coasts, water, gaps and source contradictions outside the simplification.
    bool eligible(int r) const {
        const auto& area = source.areas[rings[r]->area];
        return remaining[r] > 3 && !area.blocked && !area.keepOriginal && area.names[8] == "8101";
    }

    /// Tests the closed swept triangle, allowing contact only at the retained ends.
    bool touchesSweep(Point a, Point v, Point b, Point c, Point d) const {
        Box sweep = bounds(a, b);
        sweep.include(v);
        if (!sweep.intersects(bounds(c, d))) return false;
        if (insideTriangle(c, a, v, b) || insideTriangle(d, a, v, b)) return true;
        if (crosses(a, b, c, d) || crosses(a, v, c, d) || crosses(v, b, c, d)) return true;
        for (Point point : {c, d}) {
            if (point != a && point != b &&
                (onSegment(point, a, b) || onSegment(point, a, v) || onSegment(point, v, b))) return true;
        }
        if ((a != c && a != d && onSegment(a, c, d)) || (b != c && b != d && onSegment(b, c, d))) return true;
        return onSegment(v, c, d) || (c == a && d == b) || (c == b && d == a);
    }

    /// Removes a degree-two shared vertex once, for both adjacent polygons.
    bool simplifyVertex(uint32_t v, double tolerance) {
        const auto& incident = links[v];
        if (incident.degree != 2 || removed[v]) return false;
        const auto [leftID, rightID] = incident.edges;
        const Edge left = edges[leftID], right = edges[rightID];
        if (!left.active || !right.active || left.ringB < 0 ||
            left.ringA != right.ringA || left.ringB != right.ringB ||
            !eligible(left.ringA) || !eligible(left.ringB)) return false;
        const uint32_t a = left.opposite(v), b = right.opposite(v);
        if (a == b) return false;
        const Point pa = source.vertices[a], pv = source.vertices[v], pb = source.vertices[b];
        // The maximum errors of both incoming edges compose by the triangle inequality.
        const double error = std::max(left.error, right.error) + distanceBound(pv, pa, pb);
        if (error > tolerance) return false;
        Box sweep = bounds(pa, pb);
        sweep.include(pv);
        bool conflict = false;
        visit(sweep, [&](uint32_t id, const Edge& other) {
            if (!other.active || id == leftID || id == rightID) return false;
            conflict = touchesSweep(pa, pv, pb, source.vertices[other.first], source.vertices[other.last]);
            return conflict;
        });
        if (conflict) return false;
        const uint32_t replacement = index({a, b, left.ringA, left.ringB, error});
        edges[leftID].active = edges[rightID].active = false;
        links[a].replace(leftID, replacement);
        links[b].replace(rightID, replacement);
        removed[v] = true;
        --remaining[left.ringA];
        --remaining[left.ringB];
        return true;
    }

    /// Independently checks each emitted chord against the original ordered vertices.
    void verifyChordError(const Ring& ring, const std::vector<uint32_t>& original, double limit) const {
        const auto start = std::find(original.begin(), original.end(), ring.vertices.front());
        require(start != original.end(), "Simplification inserted a vertex");
        size_t cursor = size_t(start - original.begin());
        size_t traversed = 0;
        for (size_t i = 0; i < ring.vertices.size(); ++i) {
            const auto a = ring.vertices[i], b = ring.vertices[(i + 1) % ring.vertices.size()];
            require(original[cursor] == a, "Simplification changed ring order");
            do {
                cursor = (cursor + 1) % original.size();
                require(++traversed <= original.size(), "Simplification lost ring correspondence");
                require(distanceBound(source.vertices[original[cursor]], source.vertices[a], source.vertices[b])
                        <= limit + 1e-9, "Simplification error exceeds its limit");
            } while (original[cursor] != b);
        }
        require(traversed == original.size(), "Simplification lost the ring");
    }

public:
    /// Builds a graph of shared edges from independently closed source rings.
    explicit Topology(Source& input) : source(input), links(input.vertices.size()), removed(links.size()) {
        std::vector<EdgeOccurrence> occurrences;
        for (auto& area : source.areas) {
            auditRings(area, source.vertices);
            for (auto& ring : area.rings) {
                const int id = int(rings.size());
                rings.push_back(&ring);
                remaining.push_back(ring.vertices.size());
                uint32_t a = ring.vertices.back();
                for (uint32_t b : ring.vertices) {
                    if (a != b) occurrences.push_back({std::min(a, b), std::max(a, b), id, a < b});
                    a = b;
                }
            }
        }
        std::sort(occurrences.begin(), occurrences.end(), [](auto a, auto b) {
            return std::tie(a.first, a.last, a.ring, a.forward) < std::tie(b.first, b.last, b.ring, b.forward);
        });
        for (size_t start = 0; start < occurrences.size();) {
            const auto a = occurrences[start];
            size_t end = start + 1;
            while (end < occurrences.size() && occurrences[end].first == a.first && occurrences[end].last == a.last) ++end;
            Edge edge{a.first, a.last, a.ring, -1, 0};
            if (end - start == 2 && a.ring != occurrences[start + 1].ring &&
                a.forward != occurrences[start + 1].forward) {
                edge.ringB = occurrences[start + 1].ring;
            } else if (end - start > 1) {
                for (size_t i = start; i < end; ++i) source.areas[rings[occurrences[i].ring]->area].blocked = true;
            }
            const uint32_t id = index(edge);
            links[a.first].add(id);
            links[a.last].add(id);
            start = end;
        }
    }

    /// Rejects invalid source topology and verifies simplified winding, holes and error bounds.
    size_t simplify(double tolerance) {
        for (uint32_t i = 0; i < edges.size(); ++i) {
            const auto& edge = edges[i];
            const auto a = source.vertices[edge.first], b = source.vertices[edge.last];
            visit(bounds(a, b), [&](uint32_t j, const Edge& other) {
                if (j >= i) return false;
                const auto c = source.vertices[other.first], d = source.vertices[other.last];
                if (crosses(a, b, c, d)) {
                    const double penetration = std::min({distanceBound(a, c, d), distanceBound(b, c, d),
                                                         distanceBound(c, a, b), distanceBound(d, a, b)});
                    // Each side can move by the rounded coordinate error. Keep shallow crossings
                    // in place, where unmatched edges still prevent a nearby name.
                    const bool substantial = penetration > 2 * source.roundingError + 0.0001;
                    retainCrossedEdge(edge, substantial);
                    retainCrossedEdge(other, substantial);
                }
                return false;
            });
        }
        if (tolerance == 0) return 0;

        size_t total = 0;
        for (int pass = 0; pass < 7; ++pass) {
            size_t changes = 0;
            for (uint32_t v = 0; v < links.size(); ++v) changes += simplifyVertex(v, tolerance);
            total += changes;
            if (!changes) break;
        }

        // A failed independent audit discards the entire prefecture's simplification so
        // neighbours retain the same edges. Contradictions already in the source stay blocked.
        std::vector<std::vector<uint32_t>> originals(rings.size());
        for (size_t i = 0; i < rings.size(); ++i) {
            auto& ring = *rings[i];
            if (remaining[i] == ring.vertices.size()) continue;
            originals[i] = ring.vertices;
            std::erase_if(ring.vertices, [&](auto vertex) { return removed[vertex]; });
            verifyChordError(ring, originals[i], tolerance);
        }
        bool valid = true;
        for (auto& area : source.areas) {
            if (area.blocked) continue;
            auditRings(area, source.vertices);
            if (area.blocked) {
                valid = false;
                area.blocked = false;
            }
        }
        if (!valid) {
            for (size_t i = 0; i < rings.size(); ++i) {
                if (!originals[i].empty()) rings[i]->vertices = std::move(originals[i]);
            }
            return 0;
        }
        return total;
    }
};
