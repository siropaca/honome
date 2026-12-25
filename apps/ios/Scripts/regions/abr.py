"""Resolve Census address labels from the frozen Digital Agency ABR datasets."""

from bisect import bisect_left, bisect_right
from collections import defaultdict
from contextlib import ExitStack
import csv
from dataclasses import dataclass
from datetime import date
from operator import itemgetter
import re
import unicodedata
from typing import NamedTuple

SNAPSHOT = date(2026, 12, 25)
VARIANTS = str.maketrans("ヶヵ髙﨑邊邉濱濵澤嶋薮龍", "ケケ高崎辺辺浜浜沢島藪竜")
DIGITS = "〇一二三四五六七八九"
NUMERAL = re.compile(r"([〇零一二三四五六七八九十百千]+)(?=丁目|条|線|号|番|区)")
PARENTHETICAL = re.compile(r"\([^()]*\)\s*$")
SEPARATORS = re.compile(r"[、,\s]+")
PLACEHOLDERS = {"", "字", "大字", "無番地", "地番のみ", "番地のみ", "その他", "不明", "名称なし", "町名なし", "-", "*", "."}
HAMAMATSU = {"22131": "22138", "22132": "22138", "22133": "22138", "22134": "22138",
             "22136": "22139", "22137": "22140"}
MIXED_WARD = "22135"
# Hamamatsu's official crosswalk lists exactly these towns of the former Kita Ward in Chuo.
MIKATAHARA = {"初生町", "三方原町", "東三方町", "豊岡町", "三幸町", "大原町", "根洗町"}
# Kyoto publishes these historical school districts by ward. Keep the full town spelling
# when it matches so, for example, the leading district in 深草藪之内町 can remain part of its name.
KYOTO = {
    "26101": "上賀茂 大宮 鷹峯 衣笠 大将軍 待鳳 紫竹 鳳徳 元町 楽只 柏野 紫野 紫明 出雲路 中川 小野郷 雲ケ畑",
    "26102": "成逸 室町 乾隆 西陣 翔鸞 嘉楽 桃薗 小川 京極 仁和 正親 聚楽 中立 出水 待賢 滋野 春日",
    "26103": "新洞 川東 聖護院 岡崎 錦林東山 吉田 浄楽 北白川 養正 養徳 下鴨 葵 修学院 松ケ崎 岩倉 八瀬 大原 静市 鞍馬 花脊 広河原 久多",
    "26104": "梅屋 竹間 富有 教業 城巽 龍池 初音 柳池 銅駝 乾 本能 明倫 日彰 生祥 立誠 朱雀第一 朱雀第二 朱雀第三 朱雀第四 朱雀第五 朱雀第六 朱雀第七 朱雀第八",
    "26105": "有済 粟田 弥栄 新道 六原 清水 貞教 修道 一橋 月輪 今熊野",
    "26106": "郁文 格致 成徳 豊園 開智 永松 淳風 醒泉 修徳 有隣 植柳 尚徳 稚松 菊浜 安寧 皆山 梅逕 大内 光徳 七条 七条第三 崇仁 西大路",
    "26107": "梅逕 九条 弘道 塔南 南大内 唐橋 陶化 東和 山王 吉祥院 上鳥羽 久世",
    "26108": "太秦 安井 嵯峨野 山ノ内 西院 西院第二 西京極 葛野 梅津 嵯峨 水尾 宕陰 花園 御室 高雄 芹生 灰屋 片波 上黒田 宮 下黒田 小塩 初川 井戸 大野 長池 比賀江 中江 塔 迂 鳥居 下 上中 下中 鳥谷 下弓削 金屋 塩田 井崎 赤石 田貫 室谷 上川 下川 十一 沢尻 筒江 宇野 浅江 西 矢代中 漆谷 熊田 下熊田 五本松 稲谷 宮坂 八津良 仲 神明 橋北 橋南 橋向 城山 栗尾 魚ケ渕 余野 滝 上 中 長野 柏原 弓槻 栃本 中地 明石 粟生谷 上浮井 下浮井",
    "26109": "住吉 板橋 南浜 竹田 桃山 下鳥羽 横大路 納所 向島 久我 羽束師 淀 稲荷 砂川 深草 藤森 醍醐",
    "26110": "山階 鏡山 音羽 勧修",
    "26111": "桂 川岡 松尾 大枝 大原野",
}


def arabic(match):
    """Turn a Japanese number before an address unit into decimal digits."""
    value = match[0].replace("零", "〇")
    if not any(char in value for char in "十百千"):
        return "".join(str(DIGITS.index(char)) for char in value)
    total, digit = 0, 0
    for char in value:
        if char in DIGITS:
            digit = DIGITS.index(char)
        else:
            total += (digit or 1) * {"十": 10, "百": 100, "千": 1000}[char]
            digit = 0
    return str(total + digit)


def name_key(name):
    """Normalize address notation for comparison, leaving official display spelling alone."""
    name = unicodedata.normalize("NFKC", name).strip().translate(VARIANTS)
    name = re.sub(r"^(?:大字|字)(?=.)|(?<=.)字(?=[0-9〇零一二三四五六七八九十百千]+丁目$)", "", name)
    return NUMERAL.sub(arabic, name)


def active(row):
    """Use records effective on the frozen date and exclude abolished records."""
    start, end = row["efct_date"], row["ablt_date"]
    return ((not start or date.fromisoformat(start) <= SNAPSHOT)
            and (not end or date.fromisoformat(end) > SNAPSHOT))


def read_rows(path, fields):
    """Yield UTF-8 CSV records only if the expected columns and row widths agree."""
    with path.open(encoding="utf-8-sig", newline="") as stream:
        rows = csv.DictReader(stream, strict=True)
        if rows.fieldnames is None or len(set(rows.fieldnames)) != len(rows.fieldnames) or not fields <= set(rows.fieldnames):
            raise ValueError(f"Unexpected ABR columns: {path.name}")
        for row in rows:
            if None in row or None in row.values():
                raise ValueError(f"Invalid ABR column count: {path.name}:{rows.line_num}")
            yield row


def record_key(row):
    """Return ABR's join key, including the old format's residence flag."""
    city, identifier, residence = (row[name] for name in ("lg_code", "machiaza_id", "rsdt_addr_flg"))
    if not re.fullmatch(r"[0-9]{6}", city) or not re.fullmatch(r"[0-9]{7}", identifier):
        raise ValueError("Invalid ABR municipality or town code")
    return city, identifier, residence


@dataclass(frozen=True, slots=True)
class Town:
    """One eligible address row and its optional ABR representative point."""

    city: str
    identifier: str
    parent: str
    chome: str
    koaza: str
    point: tuple[float, float] | None
    official: bool = True
    street: bool = False

    @property
    def base(self):
        """Use ABR's parent spelling, or the whole name for a standalone address."""
        return self.parent or self.chome or self.koaza

    @property
    def full(self):
        """Compose the address fields without a Kyoto street name."""
        return self.parent + self.chome + ("" if self.street else self.koaza)

    @property
    def parent_key(self):
        """Distinguish identically named ABR towns while joining a town's subsections."""
        return self.city, self.identifier[:4], self.base


class Address(NamedTuple):
    """Current display attributes and generation-only evidence for a Census figure."""

    municipality: str
    city_name: str
    label: str
    base: str
    reason: str
    group_key: tuple[str, str, str] | None = None


class AddressIndex:
    """Index eligible names for each current municipality."""

    def __init__(self, cities, towns):
        """Build exact and parent name indexes and link alternate ABR points."""
        self.cities = cities
        self.exact = defaultdict(list)
        self.parts = defaultdict(list)
        self.parents = defaultdict(list)
        self.subparts = defaultdict(list)
        self.parent_points = defaultdict(set)
        self.points_by_city = defaultdict(list)
        towns = list(towns)
        confirmed = {town.parent_key for town in towns if town.official and not town.street}
        for town in towns:
            if town.official and not town.street and town.point is not None:
                self.points_by_city[town.city].append((town.point[0], town.point[1], town))
            if town.koaza and town.parent and town.parent_key in confirmed:
                for key in {name_key(town.parent + town.koaza),
                            name_key(town.parent) + name_key(town.koaza)}:
                    self.parts[town.city, key].append(town)
                    if town.official and not town.street:
                        self.exact[town.city, key].append(town)
                self.subparts[town.city, name_key(town.koaza)].append(town)
            elif town.official and not town.street:
                self.exact[town.city, name_key(town.full)].append(town)
            if town.parent and town.parent_key in confirmed:
                self.parents[town.city, name_key(town.parent)].append(town)
                if town.point and not town.chome and not town.koaza:
                    self.parent_points[town.parent_key].add(town.point)
        for points in self.points_by_city.values():
            points.sort(key=itemgetter(0))

    def municipality(self, old, key):
        """Resolve whole wards via the official crosswalk and split wards via name evidence."""
        if old == MIXED_WARD:
            if key in MIKATAHARA:
                return "22138", ("22138",)
            return "22130", ("22138", "22139")
        current = HAMAMATSU.get(old, old)
        return current, (current,)

    def address_names(self, old, original, contains, bounds=None):
        """Return display attributes plus the audit reason for one source shape."""
        key = name_key(original)
        fallback, cities = self.municipality(old, key)

        def result(reason, town=None, parent=False, municipality=None):
            """Convert the selected address or municipality fallback to display fields."""
            city = town.city if town else municipality or fallback
            label = (town.base if parent else town.full) if town else ""
            return Address(city, self.cities.get(city, ""), label, town.base if town else "", reason,
                           town.parent_key if town else None)

        def checked(candidates, reason, *, parent=False):
            """Check matching points and prevent attribution of a figure that covers other towns."""
            chosen = self.position(candidates, contains, parent=parent)
            if isinstance(chosen, str):
                return result(chosen)
            possible = ("22138", "22139") if old == MIXED_WARD else cities
            for other in self.other_towns(chosen, possible, contains, bounds):
                if chosen.parent_key != other.parent_key:
                    return result("competing-town", municipality="22130" if old == MIXED_WARD else None)
                if (chosen.identifier != other.identifier and (chosen.chome or chosen.koaza)
                        and (other.chome or other.koaza)):
                    parent = True
            return result("parent" if parent else reason, chosen, parent)

        if fallback not in self.cities:
            if re.fullmatch(r"[0-9]{5}", fallback):
                raise ValueError(f"No current municipality for Census code {fallback}")
            return result("no-municipality")
        if key in PLACEHOLDERS:
            return result("empty")

        candidates = self.lookup(self.exact, cities, key)
        reason = "exact"
        if not candidates and old in KYOTO:
            for school in sorted(KYOTO[old].split(), key=len, reverse=True):
                prefix = name_key(school)
                if key.startswith(prefix):
                    candidates.extend(self.lookup(self.exact, cities, key[len(prefix):]))
            if candidates:
                reason = "kyoto"
        if candidates:
            return checked(candidates, reason)

        # Longer keys that encode multiple named parts must resolve each part to the same parent.
        candidates = self.parent_candidates(cities, key)
        if not candidates:
            return result("no-name")
        return checked(candidates, "parent", parent=True)

    def other_towns(self, chosen, cities, contains, bounds):
        """Yield other active addresses whose own representative point lies inside the figure."""
        for city in cities:
            points = self.points_by_city.get(city, ())
            if bounds is None:
                nearby = points
            else:
                west, south, east, north = bounds
                first = bisect_left(points, west, key=itemgetter(0))
                last = bisect_right(points, east, key=itemgetter(0))
                nearby = (item for item in points[first:last] if south <= item[1] <= north)
            for x, y, other in nearby:
                if (other.city, other.identifier) != (chosen.city, chosen.identifier) and contains((x, y)):
                    yield other

    @staticmethod
    def lookup(index, cities, key):
        """Collect only candidates in the permitted current municipalities."""
        return [town for city in cities for town in index.get((city, key), ())]

    def parent_candidates(self, cities, key):
        """Find official parents shared by every source subdivision named in the figure."""
        annotation = PARENTHETICAL.search(key)
        stripped = key[:annotation.start()].strip() if annotation else key
        if annotation:
            mentioned = SEPARATORS.split(annotation[0].strip()[1:-1].strip())
            if any(self.lookup(self.exact, cities, name_key(part)) for part in mentioned):
                key = stripped + "、" + "、".join(mentioned)
                stripped = key
        parts = SEPARATORS.split(stripped)
        if not all(parts):
            return []
        if len(parts) == 1:
            if stripped != key:
                candidates = self.lookup(self.exact, cities, stripped)
                if candidates:
                    return candidates
            if len(stripped) % 2 == 0:
                half = len(stripped) // 2
                if stripped[:half] == stripped[half:]:
                    return self.lookup(self.parents, cities, stripped[:half])
        first, *others = parts
        candidates = self.lookup(self.parts, cities, first)
        if not candidates and (others or stripped != key):
            candidates = self.lookup(self.parents, cities, first) + self.lookup(self.exact, cities, first)
        for part in others:
            matching = (self.lookup(self.parts, cities, part) + self.lookup(self.parents, cities, part)
                        + self.lookup(self.subparts, cities, part) + self.lookup(self.exact, cities, part))
            common = {town.parent_key for town in candidates} & {town.parent_key for town in matching}
            candidates = [town for town in candidates + matching if town.parent_key in common]
            if not candidates:
                break
        return candidates

    def position(self, candidates, contains, *, parent):
        """Require one matching address ID with a representative point strictly inside."""
        matches = {}
        has_point = False
        for town in candidates:
            points = {town.point} if town.point is not None else set()
            if parent:
                points.update(self.parent_points.get(town.parent_key, ()))
            has_point |= bool(points)
            if any(contains(point) for point in points):
                identity = town.parent_key if parent else (town.city, town.identifier, town.full)
                matches[identity] = town
        if len(matches) == 1:
            return next(iter(matches.values()))
        if matches:
            return "ambiguous"
        return "outside" if has_point else "no-point"


DATES = {"efct_date", "ablt_date"}
KEY_FIELDS = {"lg_code", "machiaza_id", "rsdt_addr_flg"}


def city_names(directory):
    """Read the active city and ward names from the checked national CSV."""
    names = {}
    for row in read_rows(directory / "mt_city_all.csv", DATES | {"lg_code", "city", "ward"}):
        if active(row):
            code = row["lg_code"]
            name = row["city"] + row["ward"]
            if not re.fullmatch(r"[0-9]{6}", code) or not name:
                raise ValueError("Invalid ABR city")
            if names.setdefault(code[:5], name) != name:
                raise ValueError(f"Conflicting ABR city names for {code}")
    return names


def split_towns(directory, selected):
    """Read the nationwide town CSV once and stage only the active selected rows by prefecture."""
    fields = KEY_FIELDS | DATES | {"machiaza_type", "oaza_cho", "chome", "koaza", "status_flg",
                                 "oaza_cho_aka_flg", "koaza_aka_code"}
    with ExitStack() as stack:
        writers = {pref: csv.writer(stack.enter_context(
            (directory / f"town-{pref}.csv").open("x", encoding="utf-8", newline=""))) for pref in selected}
        for row in read_rows(directory / "mt_town_all.csv", fields):
            pref = row["lg_code"][:2]
            kind = row["machiaza_type"]
            if (pref in writers and kind in {"1", "2", "3"} and active(row)
                    and row["oaza_cho_aka_flg"] != "1"
                    and (row["status_flg"] == "1" or (kind == "3" and row["oaza_cho"]))):
                city, identifier, residence = record_key(row)
                parent, chome, koaza = (row[field] for field in ("oaza_cho", "chome", "koaza"))
                if parent or chome or koaza:
                    writers[pref].writerow((city, identifier, residence, parent, chome, koaza,
                                             row["status_flg"], row["koaza_aka_code"]))


def address_index(directory, pref, cities):
    """Join official town rows to validated JGD2000/JGD2011 points for this prefecture."""
    positions = defaultdict(set)
    fields = KEY_FIELDS | {"rep_srid", "rep_lon", "rep_lat"}
    for row in read_rows(directory / f"mt_town_pos_pref{pref}.csv", fields):
        key = record_key(row)
        if key[0][:2] != pref:
            raise ValueError("Unexpected prefecture in ABR position file")
        if not row["rep_lon"] and not row["rep_lat"]:
            continue
        lon, lat = float(row["rep_lon"]), float(row["rep_lat"])
        if row["rep_srid"] not in {"EPSG:4612", "EPSG:6668"} or not (120 <= lon <= 156 and 20 <= lat <= 47):
            raise ValueError(f"Invalid ABR point: {key}")
        positions[key].add((lon, lat))
    with (directory / f"town-{pref}.csv").open(encoding="utf-8", newline="") as stream:
        return AddressIndex(cities, (
            Town(city[:5], identifier, parent, chome, koaza, point, status == "1", alias == "2")
            for city, identifier, residence, parent, chome, koaza, status, alias
            in csv.reader(stream, strict=True)
            if city[:5] in cities
            for point in positions.get((city, identifier, residence), (None,))
        ))
