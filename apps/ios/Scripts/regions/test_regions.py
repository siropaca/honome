"""Tests for boundary ingestion and release packaging."""

from hashlib import sha256
from pathlib import Path
import os
import struct
import subprocess
import tempfile
import unittest
import warnings
import zipfile

import regions


def setUpModule():
    """Keep temporary source and build fixtures inside the checkout."""
    regions.WORK.mkdir(parents=True, exist_ok=True)


class SourceTests(unittest.TestCase):
    """Reject bad inputs before allowing the geometry compiler to read them."""

    def test_address_replacement_preserves_the_source(self):
        """Keep the source code and names when current ABR data replaces the display fields."""
        from abr import AddressIndex, Town

        index = AddressIndex({"22138": "浜松市中央区"}, [
            Town("22138", "0001000", "元城町", "", "", (137, 34)),
        ])
        row = ("221310010", "22", "131", "浜松市中区", "大字元城町", "E1", "8101")
        area = regions.Area.from_record(row, "22", index, lambda point: point == (137, 34))
        self.assertEqual(area.fields("221310010"),
                         ("22138", "浜松市中央区", "221310010", "大字元城町", "元城町",
                          "元城町", "221310010", "E1", "8101", "浜松市中区"))
        with self.assertRaises(ValueError):
            regions.Area.from_record(row, "23", index, lambda _: True)

    def test_unassigned_polygon_is_an_unnamed_blocker(self):
        """Keep a shape that has only a Census prefecture code and no municipality."""
        from abr import AddressIndex

        row = ("13", "13", "199", "", "", "", "8101")
        area = regions.Area.from_record(row, "13", AddressIndex({}, []), lambda _: True)
        self.assertEqual((area.city_name, area.label, area.reason), ("", "", "no-municipality"))

    def test_confirmed_census_area_split_uses_municipality(self):
        """A documented post-Census split can invalidate the old figure's official name."""
        from abr import AddressIndex, Town

        index = AddressIndex({"40135": "福岡市西区"}, [
            Town("40135", "0001000", "大字徳永", "", "", None),
        ])
        row = ("401350410", "40", "135", "福岡市西区", "大字徳永", "", "8101")
        area = regions.Area.from_record(row, "40", index, lambda _: False)
        self.assertEqual((area.city_name, area.label, area.reason), ("福岡市西区", "", "changed-boundary"))

    def test_pinned_output_skips_source_access(self):
        """Use a verified bundle immediately and rebuild a changed file."""
        from unittest.mock import patch
        from types import SimpleNamespace

        with tempfile.TemporaryDirectory(dir=regions.WORK) as folder:
            output = Path(folder) / "regions.hnr"
            pin = Path(folder) / "dictionary.sha256"
            data = b"known dictionary"
            output.write_bytes(data)
            pin.write_text(sha256(data).hexdigest())
            args = SimpleNamespace(output=output, rebuild=False, fetch_only=False,
                                   archives=None, abr_archives=None, prefecture=None,
                                   no_simplification=False, samples=None, audit=None)
            with patch.object(regions, "OUTPUT", output), patch.object(regions, "PIN", pin), \
                    patch.object(regions, "MANIFEST", Path(folder) / "missing.json"):
                regions.run(args)
                output.write_bytes(b"changed")
                with self.assertRaises(FileNotFoundError):
                    regions.run(args)
                output.write_bytes(data)
                args.rebuild = True
                with self.assertRaises(FileNotFoundError):
                    regions.run(args)

    def test_topology(self):
        """Check that local defects stay local and ambiguous repeated edges stay blocked."""
        with tempfile.TemporaryDirectory(dir=regions.WORK) as folder:
            binary = Path(folder) / "test-topology"
            subprocess.run(["xcrun", "clang++", "-std=c++20", "-O2", "-Wall", "-Wextra", "-Werror",
                            str(regions.HERE / "test-topology.cpp"), "-o", str(binary)], check=True)
            subprocess.run([binary], cwd=folder, check=True)

    def test_dbf_reads_cp932_without_replacing_characters(self):
        """Preserve bytes exclusive to CP932 and reject unexpected codes or row counts."""
        values = ["00001000001", "00", "001", "見本市", "①町", "E1", "8101"]
        fields = [value.encode("cp932") for value in values]
        header = bytearray(33 + 32 * len(fields))
        header[0], header[29], header[-1] = 3, 0x13, 13
        struct.pack_into("<IHH", header, 4, 1, len(header), 1 + sum(map(len, fields)))
        for index, (name, field) in enumerate(zip(regions.FIELDS, fields)):
            offset = 32 + 32 * index
            header[offset:offset + len(name)] = name.encode("ascii")
            header[offset + 11] = ord("C")
            header[offset + 16] = len(field)
        with tempfile.TemporaryDirectory(dir=regions.WORK) as folder:
            path = Path(folder) / "fixture.dbf"
            file = header + b" " + b"".join(fields)
            path.write_bytes(file)
            self.assertEqual(list(regions.read_dbf(path)), [tuple(values)])
            path.write_bytes(file[:-1])
            with self.assertRaises(ValueError):
                list(regions.read_dbf(path))
            file[29] = 0
            path.write_bytes(file)
            with self.assertRaises(ValueError):
                list(regions.read_dbf(path))

    def test_unexpected_zip_entries(self):
        """Reject extra names, path traversal, duplicate files and symbolic links."""
        for kind in ("extra", "traversal", "duplicate", "link"):
            with self.subTest(kind=kind), tempfile.TemporaryDirectory(dir=regions.WORK) as folder:
                root = Path(folder)
                source = root / "source.zip"
                name, data = "file.shp", b"shape"
                with zipfile.ZipFile(source, "w") as archive:
                    if kind == "link":
                        link = zipfile.ZipInfo(name)
                        link.create_system = 3
                        link.external_attr = 0o120777 << 16
                        archive.writestr(link, data)
                    else:
                        archive.writestr(name, data)
                    if kind in ("extra", "traversal"):
                        archive.writestr("extra" if kind == "extra" else "../outside", b"bad")
                    if kind == "duplicate":
                        with warnings.catch_warnings():
                            warnings.simplefilter("ignore", UserWarning)
                            archive.writestr(name, data)
                members = {name: {"bytes": len(data), "sha256": sha256(data).hexdigest()}}
                output = root / "extracted"
                output.mkdir()
                with self.assertRaises(ValueError):
                    regions.extract(source, output, members)
                self.assertEqual(list(output.iterdir()), [])

    def test_member_hash(self):
        """Reject member content that does not match the manifest."""
        with tempfile.TemporaryDirectory(dir=regions.WORK) as folder:
            root = Path(folder)
            source = root / "source.zip"
            with zipfile.ZipFile(source, "w") as archive:
                archive.writestr("file.shp", b"shape")
            with self.assertRaises(ValueError):
                regions.extract(source, root, {"file.shp": {"bytes": 5, "sha256": "0" * 64}})


class BundleTests(unittest.TestCase):
    """Exercise the script used by the app and the release preflight."""

    def test_optional_debug_required_release(self):
        """Clear stale Debug resources and fail Release on absent or changed bytes."""
        script = regions.HERE / "bundle.sh"
        with tempfile.TemporaryDirectory(dir=regions.WORK) as folder:
            root = Path(folder)
            source = root / "source"
            resources = source / "Regions"
            resources.mkdir(parents=True)
            tools = source / "Scripts/regions"
            tools.mkdir(parents=True)
            dest = root / "product/App.app/Regions"
            data = b"a sample dictionary for build checks"
            (tools / "dictionary.sha256").write_text(sha256(data).hexdigest() + "\n")
            env = dict(os.environ, SRCROOT=str(source),
                       TARGET_BUILD_DIR=str(root / "product"),
                       UNLOCALIZED_RESOURCES_FOLDER_PATH="App.app")

            def build(config, **settings):
                """Run the production bundle phase for the selected configuration."""
                return subprocess.run(["sh", script], capture_output=True,
                                      env=dict(env, CONFIGURATION=config, **settings)).returncode

            self.assertNotEqual(build("Release-Development"), 0)
            self.assertEqual(build("Debug-Development"), 0)
            omit = {"HONOME_OMIT_REGIONS": "YES"}
            self.assertEqual(build("Release-Production", PLATFORM_NAME="iphonesimulator", **omit), 0)
            self.assertNotEqual(build("Release-Production", PLATFORM_NAME="iphoneos", **omit), 0)
            self.assertNotEqual(build("Release-Production", PLATFORM_NAME="iphonesimulator"), 0)
            (resources / "regions.hnr").write_bytes(data)
            self.assertEqual(build("Release-Production"), 0)
            self.assertEqual((dest / "regions.hnr").read_bytes(), data)
            (resources / "regions.hnr").write_bytes(b"changed")
            self.assertNotEqual(build("Release"), 0)
            self.assertEqual(build("Debug"), 0)
            self.assertFalse((dest / "regions.hnr").exists())


if __name__ == "__main__":
    unittest.main()
