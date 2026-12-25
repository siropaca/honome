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

    def test_names(self):
        """Preserve source spelling and strip only supported suffixes."""
        self.assertEqual(regions.town_names("青葉一丁目", "00000000001"), ("青葉一丁目", "青葉"))
        self.assertEqual(regions.town_names("青葉３丁目", "00000000001"), ("青葉３丁目", "青葉"))
        self.assertEqual(regions.town_names("青葉（番地）", "00000000001"), ("青葉", "青葉"))
        self.assertEqual(regions.town_names("青葉一丁目通り", "00000000001"), ("青葉一丁目通り", "青葉一丁目通り"))
        self.assertEqual(regions.town_names("一丁目", "222190110"), ("一丁目", "一丁目"))
        for name in ("", "無番地", "12", "一丁目"):
            self.assertEqual(regions.town_names(name, "00000000001"), ("", ""))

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

            def build(config):
                """Run the production bundle phase for the selected configuration."""
                return subprocess.run(["sh", script], capture_output=True,
                                      env=dict(env, CONFIGURATION=config)).returncode

            self.assertNotEqual(build("Release-Development"), 0)
            self.assertEqual(build("Debug-Development"), 0)
            (resources / "regions.hnr").write_bytes(data)
            self.assertEqual(build("Release-Production"), 0)
            self.assertEqual((dest / "regions.hnr").read_bytes(), data)
            (resources / "regions.hnr").write_bytes(b"changed")
            self.assertNotEqual(build("Release"), 0)
            self.assertEqual(build("Debug"), 0)
            self.assertFalse((dest / "regions.hnr").exists())


if __name__ == "__main__":
    unittest.main()
