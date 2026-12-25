#include "simplify.hpp"

#include <bit>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <numbers>
#include <random>
#include <span>
#include <string_view>

namespace fs = std::filesystem;
using Bytes = std::vector<uint8_t>;
using ByteView = std::span<const uint8_t>;

/// Loads one already authenticated, extracted source file.
Bytes load(const fs::path& path) {
    std::ifstream input(path, std::ios::binary | std::ios::ate);
    require(bool(input), "Cannot open source file");
    Bytes bytes(size_t(input.tellg()), 0);
    input.seekg(0);
    input.read(reinterpret_cast<char*>(bytes.data()), std::streamsize(bytes.size()));
    require(bool(input), "Cannot read source file");
    return bytes;
}

/// Reads an explicitly ordered 32-bit integer from a validated file section.
uint32_t word(ByteView data, size_t offset, bool bigEndian = false) {
    require(offset <= data.size() && data.size() - offset >= 4, "Truncated source integer");
    uint32_t result = 0;
    for (size_t i = 0; i < 4; ++i) {
        const size_t shift = (bigEndian ? (3 - i) : i) * 8;
        result |= uint32_t(data[offset + i]) << shift;
    }
    return result;
}

/// Reads one little-endian IEEE 754 coordinate.
double coordinate(ByteView data, size_t offset) {
    return std::bit_cast<double>(uint64_t(word(data, offset)) | (uint64_t(word(data, offset + 4)) << 32));
}

/// Validates the common SHP and SHX polygon file header.
void checkHeader(ByteView bytes) {
    require(bytes.size() >= 100 && word(bytes, 0, true) == 9994 &&
            word(bytes, 24, true) * 2ULL == bytes.size() &&
            word(bytes, 28) == 1000 && word(bytes, 32) == 5, "Invalid polygon file header");
}

/// Reads one checked attribute row in the same order as the SHX records.
void readNames(std::istream& input, Area& area) {
    std::string line;
    require(bool(std::getline(input, line)), "Missing DBF record");
    size_t start = 0;
    for (size_t i = 0; i < area.names.size(); ++i) {
        const size_t end = line.find('\t', start);
        require((end == line.npos) == (i + 1 == area.names.size()), "Invalid attribute row");
        area.names[i] = line.substr(start, end - start);
        start = end + 1;
    }
}

class PolygonInput {
    std::unordered_map<uint64_t, uint32_t> vertices;
    Source source;

    /// Quantizes a validated vertex and remembers the maximum actual rounding displacement.
    Point quantize(double x, double y) {
        require(x >= 120e6 && x <= 156e6 && y >= 20e6 && y <= 47e6, "Unexpected source coordinate");
        const Point point{int32_t(std::llround(x)), int32_t(std::llround(y))};
        source.roundingError = std::max(source.roundingError, metreCeiling * std::hypot(x - point.x, y - point.y));
        return point;
    }

    /// Reads a closed part, keeping one vertex ID for every exact rounded coordinate.
    void part(ByteView points, uint32_t first, uint32_t last, Area& area) {
        const double x0 = coordinate(points, first * 16ULL) * 1e6;
        const double y0 = coordinate(points, first * 16ULL + 8) * 1e6;
        require(x0 == coordinate(points, (last - 1) * 16ULL) * 1e6
                && y0 == coordinate(points, (last - 1) * 16ULL + 8) * 1e6, "Open source ring");
        Ring ring{{}, uint32_t(source.areas.size() - 1), false};
        long double winding = 0;
        double previousX = x0, previousY = y0;
        for (uint32_t i = first; i < last - 1; ++i) {
            const double x = coordinate(points, i * 16ULL) * 1e6;
            const double y = coordinate(points, i * 16ULL + 8) * 1e6;
            const Point p = quantize(x, y);
            winding += (previousX - x0) * (y - y0) - (previousY - y0) * (x - x0);
            previousX = x;
            previousY = y;
            const auto [it, inserted] = vertices.try_emplace(pairKey(p.x, p.y), uint32_t(source.vertices.size()));
            if (inserted) source.vertices.push_back(p);
            if (ring.vertices.empty() || it->second != ring.vertices.back()) ring.vertices.push_back(it->second);
        }
        if (ring.vertices.size() > 1 && ring.vertices.front() == ring.vertices.back()) ring.vertices.pop_back();
        ring.hole = winding > 0;
        area.blocked |= winding == 0;
        area.rings.push_back(std::move(ring));
    }

    /// Reads the geometry of one source record, checking parts and record length.
    void polygon(ByteView data, Area& area) {
        require(word(data, 0) == 5 && data.size() >= 44, "Missing or non-polygon shape");
        const uint32_t parts = word(data, 36), count = word(data, 40);
        require(parts > 0 && data.size() == 44 + 4ULL * parts + 16ULL * count
                && word(data, 44) == 0, "Invalid polygon dimensions");
        const auto points = data.subspan(44 + 4ULL * parts);
        for (uint32_t i = 0; i < parts; ++i) {
            const uint32_t first = word(data, 44 + i * 4ULL);
            const uint32_t last = i + 1 == parts ? count : word(data, 48 + i * 4ULL);
            require(first < last && last <= count && last - first >= 4, "Invalid ring offset");
            part(points, first, last, area);
        }
    }

public:
    /// Reads paired SHP, SHX and attribute streams in lockstep.
    Source read(const std::string& stem) {
        const auto shape = load(stem + ".shp"), index = load(stem + ".shx");
        checkHeader(shape);
        checkHeader(index);
        require((index.size() - 100) % 8 == 0, "Truncated SHX index");
        std::ifstream names(stem + ".tsv");
        size_t offset = 100;
        for (size_t i = 100; i < index.size(); i += 8) {
            require(word(index, i, true) * 2ULL == offset, "SHX offset mismatch");
            const size_t length = word(index, i + 4, true) * 2ULL;
            require(offset + 8 + length <= shape.size() &&
                    word(shape, offset, true) == (i - 100) / 8 + 1 &&
                    word(shape, offset + 4, true) * 2ULL == length, "Invalid SHP record index");
            auto& area = source.areas.emplace_back();
            readNames(names, area);
            polygon(ByteView(shape).subspan(offset + 8, length), area);
            offset += 8 + length;
        }
        std::string extra;
        require(offset == shape.size() && !std::getline(names, extra), "SHP, SHX and DBF record counts differ");
        return std::move(source);
    }
};

/// Writes a fixed-width integer in little-endian order.
void fixed(Bytes& out, uint32_t value) {
    for (unsigned shift = 0; shift < 32; shift += 8) out.push_back(uint8_t(value >> shift));
}

/// Writes a base-128 unsigned integer.
void varint(Bytes& out, uint32_t value) {
    while (value >= 128) {
        out.push_back(uint8_t(value) | 128);
        value >>= 7;
    }
    out.push_back(uint8_t(value));
}

/// Writes a signed ZigZag delta.
void delta(Bytes& out, int32_t value) {
    varint(out, (uint32_t(value) << 1) ^ uint32_t(-(value < 0)));
}

/// Writes a closed coordinate box.
void writeBox(Bytes& out, Box box) {
    for (int32_t axis : {box.west, box.south, box.east, box.north}) fixed(out, uint32_t(axis));
}

/// Writes a monotonically increasing list of candidate shape IDs.
void writeIDs(Bytes& bytes, const std::vector<uint32_t>& ids) {
    varint(bytes, uint32_t(ids.size()));
    uint32_t previous = 0;
    for (uint32_t id : ids) {
        varint(bytes, id - previous);
        previous = id;
    }
}

/// Writes one independently accessible prefectural block (see README.md for the byte layout).
void writeBlock(const Source& source, const fs::path& output) {
    Grid grid{10000, 1024, {}, {}};
    Box coverage;
    Bytes shapes, words, wordOffsets, shapeOffsets, lists, cells;
    std::unordered_map<std::string, uint32_t> strings;
    for (uint32_t id = 0; id < source.areas.size(); ++id) {
        const auto& area = source.areas[id];
        Box extent;
        for (const auto& ring : area.rings) {
            for (uint32_t vertex : ring.vertices) extent.include(source.vertices[vertex]);
        }
        coverage.include({extent.west, extent.south});
        coverage.include({extent.east, extent.north});
        grid.insert(extent, id);
        fixed(shapeOffsets, uint32_t(shapes.size()));
        writeBox(shapes, extent);
        shapes.push_back(uint8_t(area.blocked));
        for (const auto& name : area.names) {
            const auto [it, inserted] = strings.try_emplace(name, uint32_t(strings.size()));
            if (inserted) {
                fixed(wordOffsets, uint32_t(words.size()));
                words.insert(words.end(), name.begin(), name.end());
            }
            varint(shapes, it->second);
        }
        varint(shapes, uint32_t(area.rings.size()));
        for (const auto& ring : area.rings) {
            varint(shapes, uint32_t(ring.vertices.size()));
            Point last{extent.west, extent.south};
            for (uint32_t vertex : ring.vertices) {
                const Point point = source.vertices[vertex];
                delta(shapes, point.x - last.x);
                delta(shapes, point.y - last.y);
                last = point;
            }
        }
    }
    fixed(wordOffsets, uint32_t(words.size()));
    fixed(shapeOffsets, uint32_t(shapes.size()));
    writeIDs(lists, grid.broad);
    std::vector<uint32_t> keys;
    for (const auto& [key, unused] : grid.cells) keys.push_back(key);
    std::sort(keys.begin(), keys.end());
    for (const auto key : keys) {
        fixed(cells, key);
        fixed(cells, uint32_t(lists.size()));
        writeIDs(lists, grid.cells.at(key));
    }

    Bytes header;
    writeBox(header, coverage);
    for (size_t value : {source.areas.size(), keys.size(), strings.size(), lists.size()}) {
        fixed(header, uint32_t(value));
    }
    std::ofstream stream(output, std::ios::binary);
    for (const auto* section : {&header, &wordOffsets, &words, &shapeOffsets, &cells, &lists, &shapes}) {
        stream.write(reinterpret_cast<const char*>(section->data()), std::streamsize(section->size()));
    }
    require(bool(stream), "Cannot write prefectural block");
}

/// Samples both sides of 100 original edges per prefecture with a fixed seed.
void sample(const Source& source, const fs::path& file) {
    std::ofstream out(file);
    out << std::fixed << std::setprecision(10);
    std::mt19937 random(2020);
    for (int i = 0; i < 100;) {
        const auto& area = source.areas[random() % source.areas.size()];
        if (area.names[8] != "8101") continue;
        const auto& vertices = area.rings[random() % area.rings.size()].vertices;
        const size_t position = random() % vertices.size();
        const Point a = source.vertices[vertices[position]];
        const Point b = source.vertices[vertices[(position + 1) % vertices.size()]];
        const double y = (a.y + b.y) / 2.0, x = (a.x + b.x) / 2.0;
        const double mx = 0.111 * std::cos(y / 1e6 * std::numbers::pi / 180), my = 0.111;
        const double dx = (b.x - a.x) * mx, dy = (b.y - a.y) * my;
        const double length = std::hypot(dx, dy);
        if (length < 0.5) continue;
        for (double distance : {-130., -29., -14., -5., -2., -0.5, 0.5, 2., 5., 14., 29., 130.}) {
            out << (y + distance * dx / (length * my)) / 1e6 << '\t'
                << (x - distance * dy / (length * mx)) / 1e6 << '\n';
        }
        ++i;
    }
    require(bool(out), "Cannot write source samples");
}

/// Compiles one checked source province and validates all geometry before writing it.
int main(int argc, char** argv) {
    try {
        require(argc == 5, "usage: compile-regions SOURCE_STEM BLOCK TOLERANCE SAMPLES");
        const double tolerance = std::stod(argv[3]);
        require(tolerance == 0 || tolerance == 3, "Unexpected simplification tolerance");
        auto source = PolygonInput().read(argv[1]);
        require(source.roundingError + tolerance <= 4, "Total position error exceeds 4 m");
        sample(source, argv[4]);
        Topology topology(source);
        const auto removed = topology.simplify(tolerance);
        writeBlock(source, argv[2]);
        const auto blocked = std::count_if(source.areas.begin(), source.areas.end(), [](auto& area) { return area.blocked; });
        std::cout << source.areas.size() << " shapes, " << blocked << " blocked, "
                  << removed << " shared vertices removed, rounding <= " << source.roundingError << " m\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
