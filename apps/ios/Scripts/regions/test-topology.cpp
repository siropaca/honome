#include "simplify.hpp"

#include <cassert>

/// Converts a closed fixture part into an area whose edges have no implicit neighbours.
void add(Source& source, std::initializer_list<Point> points) {
    const auto areaID = uint32_t(source.areas.size());
    auto& area = source.areas.emplace_back();
    area.names[8] = "8101";
    Ring ring{{}, areaID, false};
    for (Point point : points) {
        const auto found = std::find(source.vertices.begin(), source.vertices.end(), point);
        ring.vertices.push_back(uint32_t(found - source.vertices.begin()));
        if (found == source.vertices.end()) source.vertices.push_back(point);
    }
    area.rings.push_back(std::move(ring));
}

/// Checks repeated contacts, shallow crossings and ambiguous edge multiplicity.
int main() {
    Source touching;
    add(touching, {{100,100}, {100,200}, {200,200}, {200,100},
                   {100,100}, {100,0}, {0,0}, {0,100}});
    Topology(touching).simplify(3);
    assert(!touching.areas[0].blocked);

    for (int depth : {1, 20}) {
        Source crossing;
        crossing.roundingError = 0.079;
        add(crossing, {{100,100}, {100,200}, {200,200}, {200,100}});
        add(crossing, {{200-depth,150}, {220,260}, {250,150}});
        Topology(crossing).simplify(3);
        assert(crossing.areas[0].blocked == (depth > 1));
        assert(crossing.areas[1].blocked == (depth > 1));
    }

    Source duplicate;
    for (int count = 0; count < 3; ++count) {
        add(duplicate, {{100,100}, {100,200}, {200,200}, {200,100}});
    }
    Topology(duplicate).simplify(3);
    assert(std::all_of(duplicate.areas.begin(), duplicate.areas.end(), [](const Area& area) {
        return area.blocked;
    }));
}
