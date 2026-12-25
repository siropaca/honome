"""Tests for choosing current address labels within a census figure."""

import unittest

from abr import AddressIndex, Town, active, name_key


class AddressTests(unittest.TestCase):
    """Exercise name, administrative and spatial evidence independently."""

    def test_normalization_for_matching_only(self):
        """Match markers, kana, variant glyphs and numeric address units."""
        self.assertEqual(name_key("大字髙ケ丘字二十三丁目"), name_key("高ヶ丘２３丁目"))
        self.assertNotEqual(name_key("七五三"), name_key("753"))
        self.assertNotEqual(name_key("小文字"), name_key("小文"))
        self.assertNotEqual(name_key("青葉、若葉"), name_key("青葉若葉"))

    def test_current_records(self):
        """Reject abolished and future names at the pinned snapshot date."""
        row = {"efct_date": "2020-10-01", "ablt_date": ""}
        self.assertTrue(active(row))
        self.assertFalse(active(dict(row, ablt_date="2024-01-01")))
        self.assertFalse(active(dict(row, efct_date="2099-01-01")))

    def test_names_and_points_are_both_needed(self):
        """Preserve official spelling and exclude a differently named nearby point."""
        index = AddressIndex({"01234": "見本市"}, [
            Town("01234", "0001001", "高ヶ丘", "２丁目", "", (1, 1)),
            Town("01234", "0002000", "緑町", "", "", (2, 2)),
        ])
        self.assertEqual(index.address_names("01234", "大字髙ケ丘二丁目", lambda point: point == (1, 1))[:5],
                         ("01234", "見本市", "高ヶ丘２丁目", "高ヶ丘", "exact"))
        outside = index.address_names("01234", "高ヶ丘二丁目", lambda point: point == (2, 2))
        self.assertEqual(outside[:5], ("01234", "見本市", "", "", "outside"))

    def test_numeric_and_annotated_names_require_address_evidence(self):
        """Accept official numeric and unusual names while keeping unknown terms unnamed."""
        index = AddressIndex({"01234": "見本市"}, [
            Town("01234", "0001000", "十二", "", "", (1, 1)),
            Town("01234", "0002000", "青葉１丁目通り", "", "", (2, 2)),
        ])
        self.assertEqual(index.address_names("01234", "十二", lambda point: point == (1, 1))[2], "十二")
        self.assertEqual(
            index.address_names("01234", "青葉一丁目通り（番地）", lambda point: point == (2, 2))[2:5],
            ("青葉１丁目通り", "青葉１丁目通り", "parent"))
        for value in ("１２", "一丁目", "字", "無番地", "青葉一丁目通り、若葉町"):
            with self.subTest(value=value):
                self.assertFalse(index.address_names("01234", value, lambda _: True)[2])

    def test_competing_current_towns(self):
        """Do not give an entire old Census figure either of two current towns."""
        index = AddressIndex({"01234": "見本市"}, [
            Town("01234", "0001001", "見本町", "１丁目", "", (1, 1)),
            Town("01234", "0001002", "見本町", "２丁目", "", (2, 1)),
            Town("01234", "0002000", "若葉町", "", "", (3, 1)),
        ])
        same_parent = index.address_names("01234", "見本町一丁目", lambda point: point[0] < 3)
        self.assertEqual(same_parent[2:5], ("見本町", "見本町", "parent"))
        two_towns = index.address_names("01234", "見本町一丁目", lambda _: True)
        self.assertEqual(two_towns[2:5], ("", "", "competing-town"))

    def test_kyoto_homonyms_and_street_names(self):
        """Use the point to disambiguate identical names and omit Kyoto street names."""
        index = AddressIndex({"26102": "京都市上京区"}, [
            Town("26102", "0011000", "見本町", "", "", (1, 1)),
            Town("26102", "0011101", "見本町", "", "見本通上る", (1, 1), street=True),
            Town("26102", "0022000", "見本町", "", "", (2, 2)),
        ])
        self.assertEqual(index.address_names("26102", "滋野見本町", lambda point: point == (2, 2))[2:5],
                         ("見本町", "見本町", "kyoto"))
        self.assertEqual(index.address_names("26102", "滋野見本町", lambda _: True)[2:5],
                         ("", "", "ambiguous"))
        self.assertEqual(index.address_names("26102", "見本町見本通上る", lambda point: point == (1, 1))[2:5],
                         ("見本町", "見本町", "parent"))

    def test_parent_requires_one_explanation(self):
        """Only recover subdivisions when all named parts have the same verified parent."""
        index = AddressIndex({"01234": "見本市"}, [
            Town("01234", "0001000", "富士見", "", "", (1, 1)),
            Town("01234", "0001101", "富士見", "", "字北", (1, 1), official=False),
            Town("01234", "0001102", "富士見", "", "字南", (1, 2), official=False),
            Town("01234", "0002000", "若葉町", "", "", (2, 2)),
        ])
        for name in ("富士見富士見", "富士見（住宅区）", "富士見字北、富士見字南", "富士見字北、南", "富士見字北"):
            with self.subTest(name=name):
                self.assertEqual(index.address_names("01234", name, lambda point: point != (2, 2))[2:5],
                                 ("富士見", "富士見", "parent"))
        for name in ("富士見、若葉町", "富士見浜", "富士見、未確認", "富士見（若葉町）"):
            with self.subTest(name=name):
                self.assertFalse(index.address_names("01234", name, lambda point: point != (2, 2))[2])

    def test_official_koaza_is_part_of_the_address(self):
        """Keep a current legal subdivision whose own representative point agrees."""
        index = AddressIndex({"01234": "見本市"}, [
            Town("01234", "0001101", "富士見", "", "７丁目北", (1, 1)),
        ])
        self.assertEqual(index.address_names("01234", "富士見七丁目北", lambda point: point == (1, 1))[2:5],
                         ("富士見７丁目北", "富士見", "exact"))

    def test_hamamatsu_current_wards(self):
        """Map legally whole wards and require evidence for the divided former North Ward."""
        index = AddressIndex({"22130": "浜松市", "22138": "浜松市中央区",
                              "22139": "浜松市浜名区", "22140": "浜松市天竜区"}, [
            Town("22138", "0001000", "三方原町", "", "", (1, 1)),
            Town("22139", "0001000", "都田町", "", "", (2, 2)),
        ])
        self.assertEqual(index.address_names("22131", "", lambda _: False)[:3],
                         ("22138", "浜松市中央区", ""))
        self.assertEqual(index.address_names("22137", "", lambda _: False)[:3],
                         ("22140", "浜松市天竜区", ""))
        self.assertEqual(index.address_names("22135", "三方原町", lambda _: False)[:3],
                         ("22138", "浜松市中央区", ""))
        self.assertEqual(index.address_names("22135", "都田町", lambda point: point == (2, 2))[:3],
                         ("22139", "浜松市浜名区", "都田町"))
        self.assertEqual(index.address_names("22135", "不明な区分", lambda _: True)[:3],
                         ("22130", "浜松市", ""))
        self.assertEqual(index.address_names("22135", "三方原町", lambda _: True)[:3],
                         ("22130", "浜松市", ""))


class PolygonTests(unittest.TestCase):
    """Check the original geometry used as evidence for names."""

    def test_holes_and_exclaves(self):
        """Reject points in a hole, on an edge or between disconnected rings."""
        from shapes import inside_rings

        rings = [
            [(0, 0), (0, 10), (10, 10), (10, 0)],
            [(4, 4), (6, 4), (6, 6), (4, 6)],
            [(12, 0), (12, 10), (22, 10), (22, 0)],
        ]
        for point in ((1, 1), (16, 5)):
            self.assertTrue(inside_rings(rings, point))
        for point in ((5, 5), (0, 3), (4, 5), (0, 0), (10, 5), (11, 5)):
            self.assertFalse(inside_rings(rings, point))
