#!/usr/bin/env python3
"""Generate the offset-only MoonBit tables from IANA's pinned POSIX TZif output."""

import argparse
from datetime import date
import hashlib
import io
from pathlib import Path
import struct
import subprocess
import tarfile
import tempfile
from urllib.request import urlopen

VERSION = "2026f"
IANA = "https://data.iana.org/time-zones/releases/"
PINS = {
    f"tzdata{VERSION}.tar.gz": "01b4a91cec5167ed48c11e8ab78f2048cead78ce94b0cafcad0ae8c5a3044d3d",
    f"tzcode{VERSION}.tar.gz": "5a18da01393679ef2559214dc687563f7f3d05691f6f58b7fbc0166f3e796cd6",
}
OUTPUT = Path(__file__).resolve().parents[1] / "chrono" / "tzdb_generated.mbt"
PAGE = 512
EPOCH = date(1970, 1, 1)
FIRST = (date(1, 1, 1) - EPOCH).days * 86400
LAST_EXCLUSIVE = (date(9999, 12, 31) - EPOCH).days * 86400 + 86400
CYCLE_START = (date(2100, 1, 1) - EPOCH).days * 86400
CYCLE_SECONDS = 146097 * 86400


def require(condition, message):
    if not condition:
        raise ValueError(message)


def install_sources(work, archives):
    for name, expected in PINS.items():
        if archives:
            data = (archives / name).read_bytes()
        else:
            with urlopen(IANA + name, timeout=30) as response:
                data = response.read()
        require(hashlib.sha256(data).hexdigest() == expected, f"{name}: wrong SHA256")
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
            for member in archive.getmembers():
                # The two pinned upstream tarballs have ordinary files only.
                require(Path(member.name).name == member.name and member.isfile(),
                        f"unexpected upstream archive member {member.name!r}")
                src = archive.extractfile(member)
                (work / member.name).write_bytes(src.read())


def parse_tzif(data):
    def header(pos):
        require(data[pos:pos + 4] == b"TZif", "invalid TZif header")
        return struct.unpack_from(">6I", data, pos + 20)

    require(data[4:5] in (b"2", b"3", b"4"), "expected TZif v2+")
    ut, std, leaps, times, types, chars = header(0)
    pos = 44 + 5 * times + 6 * types + chars + 8 * leaps + std + ut
    ut, std, leaps, times, types, chars = header(pos)
    require(leaps == 0 and types > 0, "expected POSIX TZif with no leap seconds")
    pos += 44
    stamps = struct.unpack_from(f">{times}q", data, pos)
    pos += times * 8
    indexes = data[pos:pos + times]
    pos += times
    offsets = tuple(struct.unpack_from(">i", data, pos + i * 6)[0] for i in range(types))
    require(all(a < b for a, b in zip(stamps, stamps[1:])), "unsorted TZif transitions")
    # RFC 9636 §3.2: type 0 governs times before the first transition.
    return offsets[0], tuple((t, offsets[i]) for t, i in zip(stamps, indexes))


def compact(initial, transitions, low, high):
    edges = []
    offset = initial
    for stamp, new in transitions:
        if stamp <= low:
            offset = new
        elif stamp < high:
            edges.append((stamp - low, new))
        else:
            break
    initial = offset
    result = []
    for stamp, new in edges:
        if new != offset:
            result.append((stamp, new))
            offset = new
    return initial, tuple(result)


def split_zone(initial, transitions, name):
    history = compact(initial, transitions, FIRST, CYCLE_START)
    cycle = compact(initial, transitions, CYCLE_START, CYCLE_START + CYCLE_SECONDS)
    # Check every future transition up to year 10000, not a sample. The
    # 400-year tables are an encoding of what matching official zic emitted.
    for low in range(CYCLE_START + CYCLE_SECONDS, LAST_EXCLUSIVE, CYCLE_SECONDS):
        end = min(low + CYCLE_SECONDS, LAST_EXCLUSIVE)
        expected = (cycle[0], tuple((t, o) for t, o in cycle[1] if t < end - low))
        require(compact(initial, transitions, low, end) == expected,
                f"{name}: future offset transitions no longer repeat per Gregorian cycle")
    return history, cycle


def pack_table(groups):
    records = bytearray()
    directory = bytearray()
    for initial, edges in groups:
        start = len(records) // 8
        for relative, offset in edges:
            records.extend(relative.to_bytes(5, "little"))
            records.extend(offset.to_bytes(3, "little", signed=True))
        for value in (start, len(records) // 8, initial):
            directory.extend(value.to_bytes(3, "little", signed=True))
    return bytes(directory), bytes(records)


def pack_ids(ids):
    return b"".join(i.to_bytes(3, "little", signed=True) for i in ids)


def bytes_pages(name, data):
    return f"///|\nlet {name} : Array[Bytes] = [\n" + "".join(
        '  b"' + "".join(f"\\x{x:02x}" for x in data[i:i + PAGE]) + '",\n'
        for i in range(0, len(data), PAGE)
    ) + "]\n\n"


def moon_source(names, data, hist_groups, cycle_groups):
    hist_dir, hist_data = pack_table(hist_groups)
    cycle_dir, cycle_data = pack_table(cycle_groups)
    name_src = "///|\nlet tzdb_names : Array[String] = [\n" + "".join(
        f'  "{name}",\n' for name in names
    ) + "]\n\n"
    return (
        f"// Generated by scripts/generate_tzdb.py from IANA TZDB {VERSION} (public domain).\n"
        "// Main POSIX dataset with backward links. No host data at runtime.\n"
        "// Transition records: unsigned LE40 relative seconds, signed LE24 offset seconds.\n"
        "// Directory: LE24 start index/end index/initial offset; fixed 512-byte pages.\n\n"
        + name_src
        + bytes_pages("tzdb_hist_ids", pack_ids([pair[0] for pair in data]))
        + bytes_pages("tzdb_cycle_ids", pack_ids([pair[1] for pair in data]))
        + bytes_pages("tzdb_hist_dir", hist_dir)
        + bytes_pages("tzdb_hist_data", hist_data)
        + bytes_pages("tzdb_cycle_dir", cycle_dir)
        + bytes_pages("tzdb_cycle_data", cycle_data)
        + MOON_ACCESSORS.replace("@FIRST@", str(FIRST))
                         .replace("@CYCLE_START@", str(CYCLE_START))
                         .replace("@CYCLE_SECONDS@", str(CYCLE_SECONDS))
    )


MOON_ACCESSORS = """///|
fn tzdb_byte(data : Array[Bytes], pos : Int) -> Int64 {
  data[pos / 512][pos % 512].to_int().to_int64()
}

///|
fn tzdb_s24(data : Array[Bytes], pos : Int) -> Int {
  let x = tzdb_byte(data, pos) +
    (tzdb_byte(data, pos + 1) << 8) +
    (tzdb_byte(data, pos + 2) << 16)
  if x >= 8388608L {
    (x - 16777216L).to_int()
  } else {
    x.to_int()
  }
}

///|
fn tzdb_u40(data : Array[Bytes], pos : Int) -> Int64 {
  tzdb_byte(data, pos) +
  (tzdb_byte(data, pos + 1) << 8) +
  (tzdb_byte(data, pos + 2) << 16) +
  (tzdb_byte(data, pos + 3) << 24) +
  (tzdb_byte(data, pos + 4) << 32)
}

///|
fn tzdb_index(name : String) -> Int {
  let mut lo = 0
  let mut hi = tzdb_names.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    let cmp = tzdb_names[mid].lexical_compare(name)
    if cmp < 0 {
      lo = mid + 1
    } else if cmp == 0 {
      return mid
    } else {
      hi = mid
    }
  }
  -1
}

///|
fn tzdb_lookup(
  dir : Array[Bytes],
  records : Array[Bytes],
  id : Int,
  elapsed : Int64,
) -> Int64 {
  let dir_pos = id * 9
  let start = tzdb_s24(dir, dir_pos)
  let mut lo = start
  let mut hi = tzdb_s24(dir, dir_pos + 3)
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if tzdb_u40(records, mid * 8) <= elapsed {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  if lo == start {
    tzdb_s24(dir, dir_pos + 6).to_int64()
  } else {
    tzdb_s24(records, (lo - 1) * 8 + 5).to_int64()
  }
}

///|
fn tzdb_offset(zone : Int, utc_secs : Int64) -> Int64 {
  if utc_secs < @CYCLE_START@L {
    let elapsed = if utc_secs < @FIRST@L {
      0L
    } else {
      utc_secs - (@FIRST@L)
    }
    tzdb_lookup(
      tzdb_hist_dir,
      tzdb_hist_data,
      tzdb_s24(tzdb_hist_ids, zone * 3),
      elapsed,
    )
  } else {
    let elapsed = (utc_secs - @CYCLE_START@L) % @CYCLE_SECONDS@L
    tzdb_lookup(
      tzdb_cycle_dir,
      tzdb_cycle_data,
      tzdb_s24(tzdb_cycle_ids, zone * 3),
      elapsed,
    )
  }
}
"""


def generate(work, archives, oracle_dir):
    install_sources(work, archives)
    subprocess.run(["make", "-s", "-o", "version", "zic", "tzdata.zi"], cwd=work, check=True)
    zic = work / "zic"
    check = subprocess.check_output([zic, "--version"], cwd=work, text=True)
    require(check.strip() == f"zic (tzcode) {VERSION}", f"unexpected zic: {check}")
    zone_dir = work / "zones"
    subprocess.run([zic, "-b", "slim", "-R", f"@{LAST_EXCLUSIVE}", "-d",
                    zone_dir, "tzdata.zi"], cwd=work, check=True)
    if oracle_dir is not None:
        oracle_dir.mkdir(parents=True, exist_ok=True)
        oracle_zones = oracle_dir / "zones"
        oracle_zones.mkdir()
        # An unextended TZif lets an independent implementation evaluate
        # the real POSIX footer rather than our expanded 400-year cycle.
        subprocess.run([zic, "-b", "slim", "-d", oracle_zones.resolve(),
                        "tzdata.zi"], cwd=work, check=True)
        with (oracle_dir / "version").open("x", encoding="ascii") as f:
            f.write(VERSION + "\n")
    histories = {}
    cycles = {}
    names = sorted(p.relative_to(zone_dir).as_posix() for p in zone_dir.rglob("*")
                   if p.is_file())
    require(len(names) > 500 and {"UTC", "America/New_York", "Asia/Shanghai"} <= set(names),
            "zone tree unexpectedly incomplete")
    data = []
    cache = {}
    for name in names:
        raw = (zone_dir / name).read_bytes()
        key = hashlib.sha256(raw).digest()
        if key not in cache:
            cache[key] = split_zone(*parse_tzif(raw), name)
        hist, cycle = cache[key]
        data.append((histories.setdefault(hist, len(histories)),
                     cycles.setdefault(cycle, len(cycles))))
    print(f"IANA {VERSION}: {len(names)} names, {len(histories)} historical tables, "
          f"{len(cycles)} future tables, "
          f"{sum(len(e) for _, e in histories)} historical transitions, "
          f"{sum(len(e) for _, e in cycles)} future-cycle transitions.")
    return moon_source(names, data, histories, cycles)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail if generated file differs")
    parser.add_argument("--archives", type=Path,
                        help="read pinned archives from this directory instead of HTTPS")
    parser.add_argument("--oracle-dir", type=Path,
                        help="export unextended TZif reference files to DIR/zones")
    parser.add_argument("--moonfmt", default="moonfmt",
                        help="path to moonfmt from the project MoonBit toolchain")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="moon-cel-tzdb-") as tmp:
        raw = generate(Path(tmp), args.archives, args.oracle_dir)
    expected = subprocess.run([args.moonfmt, "-"], input=raw.encode("ascii"),
                              stdout=subprocess.PIPE, check=True).stdout
    if args.check:
        require(OUTPUT.read_bytes() == expected,
                f"{OUTPUT.name} is stale; rerun scripts/generate_tzdb.py")
    else:
        OUTPUT.write_bytes(expected)


if __name__ == "__main__":
    main()
