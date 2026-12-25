"""Build the offline region dictionary from pinned e-Stat and ABR archives."""

import argparse
from contextlib import ExitStack
import csv
from dataclasses import dataclass
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import time
import zipfile

import abr
from shapes import read_polygons

HERE = Path(__file__).resolve().parent
WORK = HERE / ".build"
OUTPUT = HERE.parent.parent / "Regions" / "regions.hnr"
MANIFEST = HERE / "sources.json"
PIN = HERE / "dictionary.sha256"
DICTIONARY_VERSION = 3
SOURCE_CRS = b'GEOGCS["GCS_JGD_2011",DATUM["D_JGD_2011",SPHEROID["GRS_1980",6378137.0,298.257222101]],PRIMEM["Greenwich",0.0],UNIT["Degree",0.0174532925199433]]'
# The 2022 Kitabaru and Tajiri changes split this Census figure between current towns.
# https://gikai.city.fukuoka.lg.jp/wp-content/uploads/2021/12/gian257.pdf
CHANGED_BOUNDARIES = {"401350410"}
FIELDS = ("KEY_CODE", "PREF", "CITY", "CITY_NAME", "S_NAME", "KIGO_E", "HCODE")


def hash_stream(stream):
    """Hash a stream from its current position using a bounded read buffer."""
    digest = sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
        digest.update(chunk)
    return digest


def hash_file(path):
    """Return the SHA-256 of a file without copying it into memory."""
    with path.open("rb") as stream:
        return hash_stream(stream).hexdigest()


def verify_file(path, expected):
    """Require both byte length and digest to match the public manifest."""
    if not path.is_file() or path.stat().st_size != expected["bytes"] or hash_file(path) != expected["sha256"]:
        raise ValueError(f"Pinned source does not match: {path.name}")


def download(entry, dest):
    """Retrieve exactly one HTTPS source without redirects, cookies or personal configuration."""
    result = subprocess.run([
        "/usr/bin/curl", "-q", "--fail", "--silent", "--show-error", "--proto", "=https",
        "--connect-timeout", "20", "--max-time", "180", "--max-filesize", str(entry["bytes"]),
        "--output", str(dest), "--write-out", "%{http_code}", entry["url"],
    ], text=True, capture_output=True, check=True)
    if result.stdout != "200":
        raise ValueError(f"Unexpected HTTP status: {result.stdout}")
    verify_file(dest, entry)


def extract(source, destination, members):
    """Validate archive entries and extract only the pinned regular files."""
    with zipfile.ZipFile(source) as archive:
        entries = archive.infolist()
        if len(entries) != len(members) or {i.filename for i in entries} != members.keys():
            raise ValueError("Unexpected or duplicate archive entries")
        for item in entries:
            mode = stat.S_IFMT(item.external_attr >> 16)
            if (item.orig_filename != item.filename or Path(item.filename).name != item.filename
                    or mode not in (0, stat.S_IFREG) or item.flag_bits & 1
                    or item.file_size != members[item.filename]["bytes"]):
                raise ValueError(f"Unexpected archive member: {item.filename}")
        for item in entries:
            expected = members[item.filename]
            with archive.open(item) as incoming:
                content = incoming.read(expected["bytes"] + 1)
            if len(content) != expected["bytes"] or sha256(content).hexdigest() != expected["sha256"]:
                raise ValueError(f"Pinned member does not match: {item.filename}")
            with (destination / item.filename).open("xb") as outgoing:
                outgoing.write(content)


def read_dbf(path, wanted=FIELDS):
    """Validate dBASE headers, row count and CP932 fields, yielding attributes as strings."""
    data = path.read_bytes()
    if len(data) < 33 or data[0] != 3 or data[29] != 0x13:
        raise ValueError("Unexpected DBF code page or version")
    count, header, width = struct.unpack_from("<IHH", data, 4)
    end = header + width * count
    if (not 33 <= header <= len(data) or (header - 33) % 32
            or data[header - 1] != 13 or len(data) < end or data[end:] not in (b"", b"\x1a")):
        raise ValueError("Invalid DBF dimensions")
    offset = 1
    fields = {}
    for at in range(32, header - 1, 32):
        name = data[at:at+11].split(b"\0", 1)[0].decode("ascii")
        length = data[at+16]
        if name in fields or not length:
            raise ValueError("Invalid DBF field")
        fields[name] = (offset, offset + length)
        offset += length
    if offset != width or not set(wanted) <= fields.keys():
        raise ValueError("Unexpected DBF fields")
    for at in range(header, end, width):
        if data[at] != 32:
            raise ValueError("Deleted or malformed DBF record")
        row = data[at:at+width]
        yield tuple(row[start:stop].decode("cp932").strip()
                    for start, stop in (fields[name] for name in wanted))


@dataclass(frozen=True)
class Area:
    """Attributes of one source geometry, with original and display names."""

    code: str
    municipality: str
    city_name: str
    original: str
    label: str
    base: str
    duplicate: str
    kind: str
    source_city: str
    group_key: tuple[str, str, str] | None
    reason: str
    distance: float | None
    basis: str

    @classmethod
    def from_record(cls, row, prefecture, addresses, contains, bounds=None, polygon=None):
        """Validate the source codes and derive the precise and grouped names."""
        code, pref, city, city_name, original, duplicate, kind = row
        if pref != prefecture or kind not in {"8101", "8154"}:
            raise ValueError(f"Unexpected prefecture or HCODE for {code}")
        municipality = pref + city
        # Some unnamed islands have only a prefecture code in KEY_CODE.
        unnamed = not original and code == pref
        if kind == "8101" and not unnamed and (not re.fullmatch(r"[0-9]{5}", municipality)
                or not code.startswith(municipality) or not re.fullmatch(r"[0-9]{9}|[0-9]{11}", code)
                or not city_name):
            raise ValueError(f"Invalid area or municipality code: {code}")
        if kind == "8101" and not city_name:
            address = abr.Address(municipality, "", "", "", "no-municipality")
        elif kind == "8101" and code in CHANGED_BOUNDARIES:
            address = abr.Address(municipality, addresses.cities[municipality], "", "", "changed-boundary")
        elif kind == "8101":
            address = addresses.address_names(municipality, original, contains, bounds, polygon)
        else:
            address = abr.Address(municipality, city_name, "", "", "water")
        return cls(code, address.municipality, address.city_name, original, address.label,
                   address.base, duplicate, kind, city_name, address.group_key, address.reason, address.distance, address.basis)

    def fields(self, group):
        """Return strings in the geometry writer's attribute order."""
        return (self.municipality, self.city_name, self.code, self.original, self.label,
                self.base, group, self.duplicate, self.kind,
                self.source_city if self.source_city != self.city_name else "")


def attributes(directory, prefecture, addresses, audit):
    """Write checked sidecars in original polygon order and the optional match audit."""
    stem = directory / ("r2ka" + prefecture)
    if stem.with_suffix(".prj").read_bytes().strip() != SOURCE_CRS:
        raise ValueError("Expected geographic JGD2011 coordinates")
    areas = []
    groups = {}
    identities = {}
    records = read_dbf(stem.with_suffix(".dbf"), (*FIELDS, "JINKO"))
    shapes = list(zip(records, read_polygons(stem.with_suffix(".shp")), strict=True))
    for record, polygon in shapes:
        code, pref, city, city_name, original, _, kind, _ = record
        if kind == "8101" and city_name and code not in CHANGED_BOUNDARIES:
            addresses.register_figure(pref + city, original, polygon)
    for index, (record, polygon) in enumerate(shapes):
        area = Area.from_record(record[:-1], prefecture, addresses, polygon.contains, polygon.bounds, polygon)
        areas.append(area)
        if area.kind == "8101" and len(area.code) > 2:
            if area.group_key is not None:
                groups[area.group_key] = min(groups.get(area.group_key, area.code), area.code)
            identity = (area.source_city, area.original)
            if identities.setdefault(area.code, identity) != identity:
                raise ValueError(f"Conflicting names for {area.code}")
        if audit is not None:
            audit.writerow((prefecture, index, area.code, area.source_city, area.original,
                            max(0, int(record[-1] or 0)), area.municipality, area.city_name,
                            area.label, area.base, area.reason, area.distance, area.basis))
    with stem.with_suffix(".tsv").open("w", encoding="utf-8", newline="\n") as out:
        for area in areas:
            fields = area.fields(groups.get(area.group_key, ""))
            if any(re.search(r"[\t\r\n\0]", field) for field in fields):
                raise ValueError("Invalid control character in source attributes")
            out.write("\t".join(fields) + "\n")
    return stem


def source_archive(entry, name, given, cache, directory):
    """Verify existing pinned files or download, verify and cache exactly one source."""
    path = (given or cache) / name
    if given is None and not path.exists():
        temporary = directory / (name + ".download")
        download(entry, temporary)
        cache.mkdir(parents=True, exist_ok=True)
        temporary.replace(path)
        return path, True
    verify_file(path, entry)
    return path, False


def prepare_abr(entries, args, selected, directory):
    """Verify and extract the frozen ABR CSVs in a dedicated sandbox."""
    directory.mkdir()
    required = {"mt_city_all.csv.zip", "mt_town_all.csv.zip",
                *(f"mt_town_pos_pref{pref}.csv.zip" for pref in selected)}
    for name in sorted(required):
        entry = entries[name]
        path, downloaded = source_archive(entry, name, args.abr_archives, WORK / "abr-archives", directory)
        extract(path, directory, {item["name"]: item for item in entry["members"]})
        if downloaded:
            time.sleep(1.2)
    abr.split_towns(directory, selected)
    return abr.city_names(directory)


def package(blocks, output, version=DICTIONARY_VERSION):
    """Publish a deterministic, checksummed container only after all blocks succeed."""
    header = bytearray(struct.pack("<4sIII", b"HNR1", 2020, version, len(blocks)))
    offset = len(header) + 56 * len(blocks) + 32
    for block in blocks:
        with block.open("rb") as stream:
            bounds = stream.read(16)
        size = block.stat().st_size - 16
        if len(bounds) != 16 or size <= 0:
            raise ValueError("Incomplete regional block")
        header.extend(bounds + struct.pack("<II", offset, size))
        with block.open("rb") as stream:
            stream.seek(16)
            header.extend(hash_stream(stream).digest())
        offset += size
    header.extend(sha256(header).digest())
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=output.parent, delete=False) as stream:
        temporary = Path(stream.name)
        try:
            stream.write(header)
            for block in blocks:
                with block.open("rb") as incoming:
                    incoming.seek(16)
                    shutil.copyfileobj(incoming, stream)
            os.fchmod(stream.fileno(), 0o644)
            stream.close()
            if output == OUTPUT and (temporary.stat().st_size > 110_000_000
                                     or hash_file(temporary) != PIN.read_text().strip()):
                raise ValueError("Dictionary does not match the pinned release (or exceeds 110 MB)")
            temporary.replace(output)
        finally:
            temporary.unlink(missing_ok=True)


def run(args):
    """Compile, ingest and check each prefecture from a clean, isolated directory."""
    if (args.output == OUTPUT and not any((args.rebuild, args.fetch_only, args.archives,
                                            args.abr_archives, args.prefecture, args.no_simplification,
                                            args.samples, args.audit))
            and args.output.is_file() and args.output.stat().st_size <= 110_000_000
            and hash_file(args.output) == PIN.read_text().strip()):
        print(f"{args.output.name}: existing dictionary matches pinned SHA-256")
        return
    manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
    entries = [item for item in manifest if "pref" in item]
    address_entries = {item["file"]: item for item in manifest if "file" in item}
    expected = {"mt_city_all.csv.zip", "mt_town_all.csv.zip",
                *(f"mt_town_pos_pref{pref:02}.csv.zip" for pref in range(1, 48))}
    if address_entries.keys() != expected or len(manifest) != len(entries) + len(expected):
        raise ValueError("Expected 49 unique frozen ABR ZIPs")
    if [e["pref"] for e in entries] != [f"{i:02}" for i in range(1, 48)]:
        raise ValueError("Expected all 47 prefectures in order")
    selected = [e for e in entries if not args.prefecture or e["pref"] in args.prefecture]
    if args.prefecture and {e["pref"] for e in selected} != set(args.prefecture):
        raise ValueError("Unknown prefecture (use two digits)")
    if args.fetch_only and (args.archives or args.abr_archives or args.audit):
        raise ValueError("--fetch-only requires the official download")
    if not args.fetch_only and args.output == OUTPUT and (len(selected) != 47 or args.no_simplification):
        raise ValueError("Partial and reference dictionaries require --output outside the bundle path")
    WORK.mkdir(parents=True, exist_ok=True)
    blocks = []
    with ExitStack() as stack:
        scratch = stack.enter_context(tempfile.TemporaryDirectory(prefix="build-", dir=WORK))
        scratch = Path(scratch)
        compiler = scratch / "compile-regions"
        audit = None
        if args.audit:
            audit_path = scratch / "audit.csv"
            audit_stream = stack.enter_context(audit_path.open("x", encoding="utf-8", newline=""))
            audit = csv.writer(audit_stream)
            audit.writerow(("pref", "index", "code", "source_city", "original", "population",
                            "municipality", "city", "label", "base", "reason", "distance_m", "basis"))
        if not args.fetch_only:
            address_dir = scratch / "abr"
            cities = prepare_abr(address_entries, args, [entry["pref"] for entry in selected], address_dir)
            subprocess.run(["xcrun", "clang++", "-std=c++20", "-O3", "-Wall", "-Wextra", "-Werror",
                            str(HERE / "compile.cpp"), "-o", str(compiler)], check=True)
        for entry in selected:
            pref = entry["pref"]
            directory = scratch / pref
            directory.mkdir()
            archive, downloaded = source_archive(entry, pref + ".zip", args.archives,
                                                  WORK / "archives", directory)
            if downloaded and len(selected) > 1:
                time.sleep(1.2)
            extract(archive, directory, {item["name"]: item for item in entry["members"]})
            print(f"{pref}: verified ZIP and members", flush=True)
            if args.fetch_only:
                shutil.rmtree(directory)
                continue
            stem = attributes(directory, pref, abr.address_index(address_dir, pref, cities), audit)
            block = scratch / (pref + ".block")
            points = scratch / (pref + ".tsv")
            subprocess.run([str(compiler), str(stem), str(block),
                            "0" if args.no_simplification else "3", str(points)], check=True)
            blocks.append(block)
            shutil.rmtree(directory)
        if args.fetch_only:
            return
        package(blocks, args.output)
        if args.samples:
            with args.samples.open("wb") as output:
                for entry in selected:
                    with (scratch / (entry["pref"] + ".tsv")).open("rb") as incoming:
                        shutil.copyfileobj(incoming, output)
        if audit is not None:
            audit_stream.close()
            shutil.copyfile(audit_path, args.audit)
        print(f"{args.output.name}: {args.output.stat().st_size:,} bytes, SHA-256 {hash_file(args.output)}")


def main():
    """Read stable CLI options and report failures without publishing a partial dictionary."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archives", type=Path, help="Use existing NN.zip archives")
    parser.add_argument("--abr-archives", type=Path, help="Use existing mt_*.csv.zip archives")
    parser.add_argument("--audit", type=Path, help="Write per-figure address match evidence to a CSV")
    parser.add_argument("--prefecture", action="append", help="Limit the run to a two-digit code")
    parser.add_argument("--rebuild", action="store_true", help="Rebuild and check the pin even when the existing dictionary matches")
    parser.add_argument("--fetch-only", action="store_true", help="Download and verify the original archives")
    parser.add_argument("--output", type=Path, default=OUTPUT, help="Dictionary path (default: apps/ios/Regions/regions.hnr)")
    parser.add_argument("--no-simplification", action="store_true", help="Keep the original quantized vertices for comparison")
    parser.add_argument("--samples", type=Path, help="Write deterministic samples on both sides of source edges")
    args = parser.parse_args()
    args.output = args.output.resolve()
    try:
        run(args)
    except (OSError, ValueError, csv.Error, zipfile.BadZipFile, subprocess.CalledProcessError) as error:
        if isinstance(error, subprocess.CalledProcessError) and error.stderr:
            print(error.stderr.rstrip(), file=sys.stderr)
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
