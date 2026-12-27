#!/usr/bin/env python3
"""Verify the real ``moon package`` archive instead of only its file listing.

The archive is what a consumer receives from the registry, so the gate checks:

* the required members are present (including the generated timezone table and the
  licence files) and no development-only path leaks in;
* the manifest, ``LICENSE``/``NOTICE`` and generated table are byte-identical to the checkout;
* the extracted module still checks on its own (zero dependencies, no missing files);
* a negative control proves the member check actually fails when the generated table is
  removed, so the gate cannot silently stop protecting anything.
"""
from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

REQUIRED_MEMBERS = (
    "moon.mod",
    "moon.pkg",
    "README.mbt.md",
    "LICENSE",
    "NOTICE",
    "moon_cel.mbt",
    "chrono/moon.pkg",
    "chrono/tz.mbt",
    "chrono/tzdb_generated.mbt",
    "regex/moon.pkg",
    "regex/regex.mbt",
    "regex/re2_unicode_generated.mbt",
    "runtime/moon.pkg",
    "runtime/eval.mbt",
)
FORBIDDEN_PREFIXES = (
    "scripts/",
    "_build/",
    ".github/",
    "docs/",
    "npm/",
    "examples/cf_worker_guardrail/",
    "target/",
)
FORBIDDEN_NAMES = frozenset(
    {"PROJECT_PROPOSAL.md", "AI_USAGE.md", "README.md", "pkg-list.txt", ".DS_Store"}
)
IDENTICAL_TO_CHECKOUT = (
    "moon.mod",
    "LICENSE",
    "NOTICE",
    "chrono/tzdb_generated.mbt",
    "regex/re2_unicode_generated.mbt",
)


class GateError(Exception):
    """The archive cannot be shipped as is."""


def strip_prefix(names: list[str]) -> tuple[str, list[str]]:
    """Return the single top-level directory (if any) and the normalised member names."""
    if names and all("/" in name for name in names):
        heads = {name.split("/", 1)[0] for name in names}
        if len(heads) == 1:
            head = heads.pop()
            return head + "/", [name[len(head) + 1 :] for name in names]
    return "", names


def check_members(zip_path: Path) -> tuple[str, list[str]]:
    with zipfile.ZipFile(zip_path) as archive:
        names = [name for name in archive.namelist() if not name.endswith("/")]
    prefix, members = strip_prefix(names)
    member_set = set(members)
    if len(member_set) != len(members):
        raise GateError("archive contains duplicate member names")
    missing = [name for name in REQUIRED_MEMBERS if name not in member_set]
    if missing:
        raise GateError(f"archive is missing required members: {sorted(missing)}")
    leaked = sorted(
        name
        for name in members
        if name in FORBIDDEN_NAMES or name.startswith(FORBIDDEN_PREFIXES)
    )
    if leaked:
        raise GateError(f"development-only paths leaked into the archive: {leaked}")
    return prefix, members


def check_contents(zip_path: Path, prefix: str) -> str:
    with zipfile.ZipFile(zip_path) as archive:
        for relative in IDENTICAL_TO_CHECKOUT:
            packed = archive.read(prefix + relative)
            checkout = (ROOT / relative).read_bytes()
            if packed != checkout:
                raise GateError(
                    f"archived {relative} differs from the checkout "
                    f"({len(packed)} vs {len(checkout)} bytes)"
                )
        manifest = archive.read(prefix + "moon.mod").decode("utf-8")
    for expected in ('name = "XinOrigin/moon_cel"', 'license = "Apache-2.0"'):
        if expected not in manifest:
            raise GateError(f"moon.mod is missing {expected!r}")
    versions = re.findall(
        r'^[ \t]*version[ \t]*=[ \t]*"([^"\r\n]+)"[ \t]*$',
        manifest.replace("\r\n", "\n"),
        re.MULTILINE,
    )
    if len(versions) != 1:
        raise GateError("expected exactly one module version in moon.mod")
    notice_text = (ROOT / "NOTICE").read_text(encoding="utf-8")
    for req_notice in (
        "UNICODE LICENSE V3",
        "Copyright © 1991-2026 Unicode, Inc.",
        "Copyright 2009 The Go Authors.",
    ):
        if req_notice not in notice_text:
            raise GateError(f"NOTICE is missing required third-party attribution: {req_notice!r}")
    re2_gen = (ROOT / "regex/re2_unicode_generated.mbt").read_text(encoding="utf-8")
    for req_header in (
        "UNICODE LICENSE V3",
        "Copyright © 1991-2026 Unicode, Inc.",
        "Copyright 2009 The Go Authors.",
        "THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS",
    ):
        if req_header not in re2_gen:
            raise GateError(f"regex/re2_unicode_generated.mbt header missing attribution: {req_header!r}")
    return versions[0]


def check_self_contained(zip_path: Path, moon: str) -> None:
    with tempfile.TemporaryDirectory() as tmp:
        target = Path(tmp) / "consumer"
        target.mkdir()
        with zipfile.ZipFile(zip_path) as archive:
            archive.extractall(target)
        roots = [p for p in target.iterdir() if (p / "moon.mod").is_file()]
        module_root = roots[0] if len(roots) == 1 else target
        result = subprocess.run(
            [moon, "check", "--frozen", "--target", "all"],
            cwd=module_root,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        )
        if result.returncode != 0:
            raise GateError(
                "the extracted archive does not check on its own:\n" + result.stdout[-4000:]
            )


def negative_control(zip_path: Path) -> None:
    """The member check must reject an archive with the generated table removed."""
    with tempfile.TemporaryDirectory() as tmp:
        broken = Path(tmp) / "broken.zip"
        with zipfile.ZipFile(zip_path) as source, zipfile.ZipFile(
            broken, "w", zipfile.ZIP_DEFLATED
        ) as target:
            for info in source.infolist():
                if info.filename.endswith("chrono/tzdb_generated.mbt"):
                    continue
                target.writestr(info, source.read(info.filename))
        try:
            check_members(broken)
        except GateError:
            return
        raise GateError("member check accepted an archive without the generated tzdb table")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="existing archive (default: build one)")
    parser.add_argument("--moon", default="moon", help="moon executable")
    parser.add_argument(
        "--skip-self-check",
        action="store_true",
        help="skip the extracted-module check (member and content checks still run)",
    )
    args = parser.parse_args()

    try:
        with tempfile.TemporaryDirectory() as tmp:
            archive = args.archive
            if archive is None:
                # A fresh build directory prevents selecting output left by another run.
                target = Path(tmp) / "build"
                build = subprocess.run(
                    [args.moon, "package", "--frozen", "--target-dir", str(target)],
                    cwd=ROOT,
                    capture_output=True,
                    text=True,
                    encoding="utf-8",
                )
                if build.returncode != 0:
                    print(build.stdout[-4000:] + build.stderr[-4000:], file=sys.stderr)
                    raise GateError("moon package --frozen failed")
                produced = list((target / "publish").glob("*.zip"))
                if len(produced) != 1:
                    raise GateError(f"expected one newly built archive, got {len(produced)}")
                archive = produced[0]

            prefix, members = check_members(archive)
            version = check_contents(archive, prefix)
            if args.archive is None:
                manifest = (ROOT / "moon.mod").read_text(encoding="utf-8")
                module_match = re.search(
                    r'^[ \t]*name[ \t]*=[ \t]*"([^"/\r\n]+)/([^"/\r\n]+)"[ \t]*$',
                    manifest.replace("\r\n", "\n"),
                    re.MULTILINE,
                )
                if module_match is None:
                    raise GateError("moon.mod is missing a valid owner/module name")
                owner, module = module_match.groups()
                expected_archive = f"{owner}-{module}-{version}.zip"
                if archive.name != expected_archive:
                    raise GateError(
                        f"archive name {archive.name!r} does not match moon.mod module "
                        f"{owner}/{module} version {version} (expected {expected_archive!r})"
                    )
            negative_control(archive)
            if not args.skip_self_check:
                check_self_contained(archive, args.moon)
            print(
                f"PACKAGE_GATE_OK archive={archive.name} version={version} members={len(members)} "
                f"bytes={archive.stat().st_size} generated_table=verified "
                f"licences=verified self_check={'skipped' if args.skip_self_check else 'ok'}"
            )
    except (GateError, OSError, UnicodeError, zipfile.BadZipFile) as exc:
        print(f"PACKAGE_GATE_FAILED: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
