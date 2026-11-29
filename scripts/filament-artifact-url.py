#!/usr/bin/env python3
"""Resolve a Filament artifact URL through the shipped pin.

Prints the R2 URL for filament-<version>-<platform>-<variant>.zip, using the
content-addressed (hash-suffixed) key when thermion_dart/filament.libs.json
pins that platform/variant, else the legacy mutable key. Mirrors
resolveFilamentArtifact in thermion_dart/lib/src/hooks/filament_artifacts.dart
(parity is enforced by thermion_dart/test/filament_artifacts_test.dart).
Callers that have Dart available should use
`dart thermion_dart/tool/filament_artifact_url.dart` directly; keep this
mirror for Dart-less callers (Makefile, build-filament.yml,
web-canvas-thread.yml, regenerate-materials.sh).

Usage:
  filament-artifact-url.py <platform> <variant> [--version vX.Y.Z]
                           [--pin PATH] [--name-only]

Defaults: version from the repo's filament.version file; pin from
thermion_dart/filament.libs.json relative to the repo root. --name-only
prints just the zip base name (no URL).
"""

import argparse
import json
import re
import sys
from pathlib import Path

R2_BASE = "https://pub-c8b6266320924116aaddce03b5313c0a.r2.dev"
HASH_LEN = 16
PLATFORMS = {
    "macos", "ios", "ios-simulator", "android",
    "linux", "linux-arm64", "windows", "web",
}
# WebGPU variants resolve "<platform>-webgpu/<variant>" pin entries and
# "-webgpu" suffixed zip names, mirroring resolveFilamentArtifact(webgpu: true)
# in thermion_dart/lib/src/hooks/filament_artifacts.dart.
WEBGPU_PLATFORMS = {f"{p}-webgpu" for p in ("macos", "linux", "web")}

root = Path(__file__).resolve().parent.parent

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("platform", choices=sorted(PLATFORMS | WEBGPU_PLATFORMS))
parser.add_argument("variant", choices=["release", "debug"])
parser.add_argument("--version", help="Filament tag (default: filament.version)")
parser.add_argument("--pin", type=Path,
                    default=root / "thermion_dart" / "filament.libs.json")
parser.add_argument("--name-only", action="store_true",
                    help="print the zip base name instead of the full URL")
args = parser.parse_args()

version = args.version
if version is None:
    _, version = (root / "filament.version").read_text().split()
if not re.fullmatch(r"v\d+\.\d+\.\d+", version):
    parser.error(f"Expected a Filament release tag, got {version!r}")

# "linux-webgpu" -> zip "filament-<v>-linux-release-webgpu[-hash].zip",
# pin entry "linux-webgpu/release" (same spelling as the hook).
platform = args.platform
zip_platform = platform
if platform.endswith("-webgpu"):
    zip_platform = platform[: -len("-webgpu")]
name = f"filament-{version}-{zip_platform}-{args.variant}"
if platform.endswith("-webgpu"):
    name += "-webgpu"
try:
    pin = json.loads(args.pin.read_text())
except (OSError, ValueError):
    pin = {}  # missing/malformed pin -> legacy key (same fallback as the hook)

sha = pin.get(f"{platform}/{args.variant}") if isinstance(pin, dict) else None
if isinstance(sha, str) and re.fullmatch(r"[0-9a-fA-F]{64}", sha):
    name += f"-{sha.lower()[:HASH_LEN]}"
name += ".zip"

print(name if args.name_only else f"{R2_BASE}/{name}")
