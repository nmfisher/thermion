#!/usr/bin/env python3
"""Generate Thermion's C, C++, and Dart mirrors for TemporalAntiAliasingOptions.

Reads `filament::TemporalAntiAliasingOptions` directly from the pinned Filament
headers using Clang's JSON AST dump (only Clang and the Python standard library
are required). Mirrors the approach used by `scripts/generate_tbackend.py`.

Generated files:
  - thermion_dart/native/include/c_api/TTemporalAntiAliasingOptions.h
      C enums and struct mirroring every field of Filament's struct in exact
      declaration order. Picked up automatically by `make bindings`.
  - thermion_dart/native/include/generated/TTemporalAntiAliasingOptionsConvert.hpp
      C++ static assertions for every enum constant and conversion helpers
      between `TTemporalAntiAliasingOptions` and
      `filament::TemporalAntiAliasingOptions`. Included by `TView.cpp`.
  - thermion_dart/lib/src/filament/src/interface/temporal_anti_aliasing_options.g.dart
      Public Dart enums (`TaaBoxType`, `TaaBoxClipping`, `TaaJitterPattern`)
      and `TemporalAntiAliasingOptions` with exact Filament defaults.
  - thermion_dart/lib/src/filament/src/implementation/temporal_anti_aliasing_options_codec.g.dart
      Internal helpers that copy `TemporalAntiAliasingOptions` to/from the
      generated native/JS `TTemporalAntiAliasingOptions` struct.

Modes:
  (default)  print the generated C header to stdout
  --check    compare all generated files byte-for-byte with committed copies
             (used by `make taa-options-check`)
  --write    regenerate all four files; run `make bindings` afterward

Filament headers: by default the pinned release artifact is downloaded from
the project's R2 store using `scripts/filament-artifact-url.py` and only its
`include/` tree is extracted, to `~/.cache/thermion/tbackend` (override with
`THERMION_TAA_OPTIONS_CACHE`). Pass `--filament-include DIR` (repeatable) to
use existing include roots instead.
"""

import argparse
from dataclasses import dataclass
import difflib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import textwrap
import urllib.request
import zipfile

REPO_ROOT = Path(__file__).resolve().parent.parent
FILAMENT_VERSION_FILE = REPO_ROOT / "filament.version"
OPTIONS_HEADER = "filament/Options.h"

C_HEADER_OUT = REPO_ROOT / "thermion_dart/native/include/c_api/TTemporalAntiAliasingOptions.h"
CPP_CONVERT_OUT = REPO_ROOT / "thermion_dart/native/include/generated/TTemporalAntiAliasingOptionsConvert.hpp"
DART_INTERFACE_OUT = REPO_ROOT / "thermion_dart/lib/src/filament/src/interface/temporal_anti_aliasing_options.g.dart"
DART_CODEC_OUT = REPO_ROOT / "thermion_dart/lib/src/filament/src/implementation/temporal_anti_aliasing_options_codec.g.dart"

STRUCT_NAME = "TemporalAntiAliasingOptions"
QUALIFIED_STRUCT = "filament::TemporalAntiAliasingOptions"
C_STRUCT_NAME = "TTemporalAntiAliasingOptions"

FIELD_DOC_OVERRIDES = {
    "feedback": (
        "Current-frame EMA blend weight (alpha), between 0 and 1.\n\n"
        "The resolved colour blends history and the current frame with weight "
        "`feedback` on the current frame (`mix(history, current, feedback)`), so "
        "`feedback: 0.0` with [TaaBoxClipping.NONE] freezes Frame 1 rather than "
        "averaging N frames, while `feedback: 1.0` disables temporal smoothing.\n\n"
        "Higher values settle faster after camera motion, at the cost of less smoothing."
    ),
    "enabled": (
        "Whether temporal anti-aliasing is enabled on the view (readback only).\n\n"
        "Matches `filament::TemporalAntiAliasingOptions::enabled`. Populated by "
        "[View.getTemporalAntiAliasingOptions] and ignored by "
        "[View.setTemporalAntiAliasingOptions]. Toggle TAA via [View.setAntiAliasing]."
    ),
}

C_FIELD_DOC_OVERRIDES = {
    "feedback": (
        "current-frame EMA blend weight (alpha) in [0, 1]; "
        "mix(history, current, feedback), so 0.0 with NONE clipping freezes "
        "Frame 1 and 1.0 disables temporal smoothing."
    ),
    "enabled": (
        "whether TAA is enabled on the view (readback only; ignored by "
        "View_setTemporalAntiAliasingOptions). Toggle TAA via View_setAntiAliasing."
    ),
}

DART_LINE_WIDTH = 120


@dataclass(frozen=True)
class EnumConstant:
    name: str
    value: int
    comment: str


@dataclass(frozen=True)
class EnumSpec:
    cpp_name: str
    dart_name: str
    c_name: str
    c_prefix: str
    underlying_type: str
    constants: tuple[EnumConstant, ...]


@dataclass(frozen=True)
class FieldSpec:
    name: str
    kind: str  # "float", "bool", or "enum"
    cpp_type: str
    c_type: str
    dart_type: str
    default_dart: str
    comment: str
    enum_spec: EnumSpec | None = None


def filament_version() -> str:
    parts = FILAMENT_VERSION_FILE.read_text().split()
    return parts[1]


def ensure_filament_include(requested: list[str], version: str, cache_root: str) -> list[str]:
    if requested:
        for root in requested:
            if (Path(root) / OPTIONS_HEADER).exists():
                return requested
        sys.exit(
            "error: no %s under any of %s" % (OPTIONS_HEADER, ", ".join(requested))
        )
    url = subprocess.check_output(
        [
            sys.executable,
            str(REPO_ROOT / "scripts" / "filament-artifact-url.py"),
            "linux",
            "release",
            "--version",
            version,
        ],
        text=True,
    ).strip()
    zip_name = os.path.basename(url)
    cache_dir = Path(cache_root) / Path(zip_name).stem
    include_dir = cache_dir / "include"
    if (include_dir / OPTIONS_HEADER).exists():
        return [str(include_dir)]
    cache_dir.mkdir(parents=True, exist_ok=True)
    zip_path = cache_dir / zip_name
    print("downloading %s" % url, file=sys.stderr)
    last_err = None
    for _ in range(3):
        try:
            # R2 rejects urllib's default "Python-urllib/x" User-Agent with 403.
            req = urllib.request.Request(url, headers={"User-Agent": "thermion-taa-options-check"})
            with urllib.request.urlopen(req) as resp, open(zip_path, "wb") as out:
                shutil.copyfileobj(resp, out)
            break
        except Exception as e:  # noqa: BLE001 - report and retry
            last_err = e
    else:
        sys.exit("error: failed to download %s: %s" % (url, last_err))
    with zipfile.ZipFile(zip_path) as z:
        members = [m for m in z.namelist() if m.startswith("include/")]
        z.extractall(cache_dir, members=members)
    zip_path.unlink()
    return [str(include_dir)]


def json_documents(text: str):
    decoder = json.JSONDecoder()
    offset = 0
    while offset < len(text):
        while offset < len(text) and text[offset].isspace():
            offset += 1
        if offset == len(text):
            break
        document, offset = decoder.raw_decode(text, offset)
        yield document


def walk(node: dict):
    yield node
    for child in node.get("inner", []):
        yield from walk(child)


def constant_value(node: dict, previous: int = -1) -> int:
    for child in walk(node):
        if child.get("kind") == "ConstantExpr" and "value" in child:
            return int(child["value"])
    if "value" in node:
        return int(node["value"])
    if any(child.get("kind") != "FullComment" for child in node.get("inner", [])):
        raise ValueError("missing evaluated initializer for %s" % node["name"])
    return previous + 1


def comment_text(node: dict) -> str:
    for inner in node.get("inner", []):
        if inner.get("kind") == "FullComment":
            texts = []

            def grab(n):
                if n.get("kind") == "BlockCommandComment" and n.get("name") == "deprecated":
                    texts.append("Deprecated:")
                if n.get("kind") == "TextComment" and n.get("text"):
                    texts.append(n["text"].strip())
                for v in n.get("inner", []):
                    grab(v)

            grab(inner)
            return re.sub(r"\s+", " ", " ".join(t for t in texts if t)).strip()
    return ""


def camel_to_upper_snake(name: str) -> str:
    return re.sub(r"(?<!^)(?=[A-Z])", "_", name).upper()


def read_source_slice(source_bytes: bytes, expr: dict) -> str | None:
    rng = expr.get("range")
    if not rng:
        return None
    begin = rng.get("begin", {})
    end = rng.get("end", {})
    if "offset" not in begin or "offset" not in end or "tokLen" not in end:
        return None
    start = begin["offset"]
    stop = end["offset"] + end["tokLen"]
    return source_bytes[start:stop].decode("utf-8").strip()


def format_float_default(expr: dict, source_bytes: bytes) -> str:
    raw = read_source_slice(source_bytes, expr)
    if raw is not None:
        cleaned = re.sub(r"[fF]$", "", raw).strip()
        try:
            float(cleaned)
            if "." not in cleaned and "e" not in cleaned.lower():
                cleaned += ".0"
            return cleaned
        except ValueError:
            pass
    # Fallback to AST-evaluated value.
    if expr["kind"] == "UnaryOperator" and expr.get("opcode") == "-":
        return "-" + format_float_default(expr["inner"][0], source_bytes)
    if expr["kind"] == "FloatingLiteral":
        val = str(expr["value"])
        if "." not in val and "e" not in val.lower():
            val += ".0"
        return val
    if expr["kind"] == "IntegerLiteral":
        return "%s.0" % expr["value"]
    raise ValueError("unsupported float initializer AST node: %s" % expr["kind"])


def parse_default_expr(
    field_name: str,
    field_kind: str,
    exprs: list[dict],
    source_bytes: bytes,
    enum_spec: EnumSpec | None,
) -> str:
    if len(exprs) != 1:
        raise ValueError("expected default initializer for field %s, found %d" % (field_name, len(exprs)))
    expr = exprs[0]
    if field_kind == "float":
        return format_float_default(expr, source_bytes)
    if field_kind == "bool":
        if expr["kind"] != "CXXBoolLiteralExpr":
            raise ValueError("unsupported bool initializer for %s: %s" % (field_name, expr["kind"]))
        return "true" if expr["value"] else "false"
    if field_kind == "enum" and enum_spec is not None:
        if expr["kind"] != "DeclRefExpr":
            raise ValueError("unsupported enum initializer for %s: %s" % (field_name, expr["kind"]))
        ref_name = expr.get("referencedDecl", {}).get("name")
        if not ref_name or all(c.name != ref_name for c in enum_spec.constants):
            raise ValueError("unknown enum constant %r for %s" % (ref_name, field_name))
        return "%s.%s" % (enum_spec.dart_name, ref_name)
    raise ValueError("unsupported field kind %r for %s" % (field_kind, field_name))


def dump_taa_options(include_dirs: list[str], clang: str) -> tuple[list[EnumSpec], list[FieldSpec]]:
    header_root = next((d for d in include_dirs if (Path(d) / OPTIONS_HEADER).exists()), None)
    if header_root is None:
        sys.exit("error: no %s under %s" % (OPTIONS_HEADER, ", ".join(include_dirs)))
    header_path = Path(header_root) / OPTIONS_HEADER
    source_bytes = header_path.read_bytes()

    cmd = [clang, "-x", "c++", "-std=c++17", "-fsyntax-only"]
    for d in include_dirs:
        cmd += ["-I", d]
    cmd += [
        "-Xclang",
        "-ast-dump-filter=%s" % QUALIFIED_STRUCT,
        "-Xclang",
        "-ast-dump=json",
        str(header_path),
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        sys.exit("error: clang AST dump failed:\n%s\n%s" % (proc.stdout, proc.stderr))

    try:
        candidates = []
        for declaration in json_documents(proc.stdout):
            for node in walk(declaration):
                if (
                    node.get("kind") == "CXXRecordDecl"
                    and node.get("name") == STRUCT_NAME
                    and node.get("completeDefinition", True)
                    and any(c.get("kind") == "FieldDecl" for c in node.get("inner", []))
                ):
                    candidates.append(node)
        if len(candidates) != 1:
            raise ValueError("expected one definition of %s, found %d" % (QUALIFIED_STRUCT, len(candidates)))
        record = candidates[0]

        enums_by_name: dict[str, EnumSpec] = {}
        enums: list[EnumSpec] = []
        for child in record.get("inner", []):
            if child.get("kind") != "EnumDecl":
                continue
            cpp_name = child["name"]
            underlying = child.get("fixedUnderlyingType", {}).get("qualType", "")
            if underlying != "uint8_t":
                raise ValueError(
                    "expected uint8_t underlying type for %s::%s, got %r" % (STRUCT_NAME, cpp_name, underlying)
                )
            constants: list[EnumConstant] = []
            previous = -1
            for member in child.get("inner", []):
                if member.get("kind") != "EnumConstantDecl":
                    continue
                val = constant_value(member, previous)
                constants.append(EnumConstant(member["name"], val, comment_text(member)))
                previous = val
            if not constants:
                raise ValueError("empty enum %s::%s" % (STRUCT_NAME, cpp_name))
            spec = EnumSpec(
                cpp_name=cpp_name,
                dart_name="Taa%s" % cpp_name,
                c_name="TTaa%s" % cpp_name,
                c_prefix="TAA_%s_" % camel_to_upper_snake(cpp_name),
                underlying_type=underlying,
                constants=tuple(constants),
            )
            enums_by_name[cpp_name] = spec
            enums.append(spec)

        fields: list[FieldSpec] = []
        for child in record.get("inner", []):
            if child.get("kind") != "FieldDecl":
                continue
            name = child["name"]
            qual_type = child["type"]["qualType"]
            # Strip qualified prefixes if Clang emits them on nested enums.
            bare_type = qual_type.split("::")[-1]
            inits = [c for c in child.get("inner", []) if c.get("kind") != "FullComment"]
            comment = comment_text(child)

            if qual_type == "float":
                kind, c_type, dart_type, enum_spec = "float", "float", "double", None
            elif qual_type == "bool":
                kind, c_type, dart_type, enum_spec = "bool", "bool", "bool", None
            elif bare_type in enums_by_name:
                enum_spec = enums_by_name[bare_type]
                kind, c_type, dart_type = "enum", enum_spec.underlying_type, enum_spec.dart_name
            else:
                raise ValueError("unsupported field type %r on %s::%s" % (qual_type, STRUCT_NAME, name))

            default_dart = parse_default_expr(name, kind, inits, source_bytes, enum_spec)
            fields.append(
                FieldSpec(
                    name=name,
                    kind=kind,
                    cpp_type=qual_type,
                    c_type=c_type,
                    dart_type=dart_type,
                    default_dart=default_dart,
                    comment=comment,
                    enum_spec=enum_spec,
                )
            )
        if not fields:
            raise ValueError("no fields found in %s" % QUALIFIED_STRUCT)
    except (ValueError, KeyError) as error:
        sys.exit("error: could not extract %s: %s" % (QUALIFIED_STRUCT, error))

    return enums, fields


def emit_c_doc(text: str, indent: str = "    ") -> list[str]:
    if not text:
        return []
    wrapped = textwrap.wrap(text, width=80 - len(indent) - 4)
    if len(wrapped) == 1:
        return ["%s/** %s */" % (indent, wrapped[0])]
    lines = ["%s/**" % indent]
    for line in wrapped:
        lines.append("%s * %s" % (indent, line))
    lines.append("%s */" % indent)
    return lines


def emit_dart_doc(text: str, indent: str = "  ") -> list[str]:
    if not text:
        return []
    lines: list[str] = []
    paragraphs = text.split("\n\n")
    for p_idx, paragraph in enumerate(paragraphs):
        if p_idx > 0:
            lines.append("%s///" % indent)
        wrapped = textwrap.wrap(paragraph.strip(), width=DART_LINE_WIDTH - len(indent) - 4)
        for line in wrapped:
            lines.append("%s/// %s" % (indent, line))
    return lines


def emit_c_header(enums: list[EnumSpec], fields: list[FieldSpec]) -> str:
    lines = [
        "// GENERATED by scripts/generate_taa_options.py. Do not edit.",
        "#pragma once",
        "",
        "#include <stdbool.h>",
        "#include <stdint.h>",
        "",
        "#ifdef __cplusplus",
        'extern "C" {',
        "#endif",
        "",
    ]

    for spec in enums:
        entries = [("%s%s = %d," % (spec.c_prefix, c.name, c.value), c.comment) for c in spec.constants]
        width = max(len(e) for e, _ in entries)
        lines.append("enum %s {" % spec.c_name)
        for entry, comment in entries:
            if comment:
                lines.append("    %-*s  //!< %s" % (width, entry, comment))
            else:
                lines.append("    %s" % entry)
        lines.append("};")
        lines.append("typedef enum %s %s;" % (spec.c_name, spec.c_name))
        lines.append("")

    lines.extend([
        "/**",
        " * Mirror of filament::TemporalAntiAliasingOptions.",
        " * Field order and types match Filament directly. TAA itself is toggled via",
        " * View_setAntiAliasing; View_setTemporalAntiAliasingOptions preserves enabled.",
        " */",
        "struct %s {" % C_STRUCT_NAME,
    ])
    for f in fields:
        doc = C_FIELD_DOC_OVERRIDES.get(f.name, f.comment)
        if f.enum_spec is not None:
            doc = "%s (%s)." % (doc, f.enum_spec.c_name) if doc else "%s value." % f.enum_spec.c_name
        lines.extend(emit_c_doc(doc, indent="    "))
        lines.append("    %s %s;" % (f.c_type, f.name))
    lines.extend([
        "};",
        "typedef struct %s %s;" % (C_STRUCT_NAME, C_STRUCT_NAME),
        "",
        "#ifdef __cplusplus",
        "}",
        "#endif",
        "",
    ])
    return "\n".join(lines)


def emit_cpp_convert(enums: list[EnumSpec], fields: list[FieldSpec]) -> str:
    lines = [
        "// GENERATED by scripts/generate_taa_options.py. Do not edit.",
        "#pragma once",
        "",
        "#include <filament/Options.h>",
        '#include "c_api/TTemporalAntiAliasingOptions.h"',
        "",
        "static_assert(sizeof(::%s) == sizeof(::%s)," % (C_STRUCT_NAME, QUALIFIED_STRUCT),
        '              "%s size drift: no longer matches %s. Regenerate with scripts/generate_taa_options.py.");'
        % (C_STRUCT_NAME, QUALIFIED_STRUCT),
        "",
    ]

    for spec in enums:
        for c in spec.constants:
            lines.append(
                "static_assert(static_cast<%s>(::%s::%s::%s) == %s%s,"
                % (spec.underlying_type, QUALIFIED_STRUCT, spec.cpp_name, c.name, spec.c_prefix, c.name)
            )
            lines.append(
                '              "%s drift: %s%s no longer matches %s::%s::%s. Regenerate with scripts/generate_taa_options.py.");'
                % (spec.c_name, spec.c_prefix, c.name, QUALIFIED_STRUCT, spec.cpp_name, c.name)
            )
        lines.append("")

    lines.extend([
        "static inline ::%s %s_fromFilament(const ::%s& opts) {" % (C_STRUCT_NAME, C_STRUCT_NAME, QUALIFIED_STRUCT),
        "    ::%s out{};" % C_STRUCT_NAME,
    ])
    for f in fields:
        if f.enum_spec is not None:
            lines.append("    out.%s = static_cast<%s>(opts.%s);" % (f.name, f.c_type, f.name))
        else:
            lines.append("    out.%s = opts.%s;" % (f.name, f.name))
    lines.extend([
        "    return out;",
        "}",
        "",
        "static inline void %s_applyToFilament(" % C_STRUCT_NAME,
        "    const ::%s& in," % C_STRUCT_NAME,
        "    ::%s& out," % QUALIFIED_STRUCT,
        "    bool preserveEnabled",
        ") {",
    ])
    for f in fields:
        if f.name == "enabled":
            lines.append("    if (!preserveEnabled) {")
            lines.append("        out.enabled = in.enabled;")
            lines.append("    }")
        elif f.enum_spec is not None:
            lines.append(
                "    out.%s = static_cast<::%s::%s>(in.%s);"
                % (f.name, QUALIFIED_STRUCT, f.enum_spec.cpp_name, f.name)
            )
        else:
            lines.append("    out.%s = in.%s;" % (f.name, f.name))
    lines.extend(["}", ""])
    return "\n".join(lines)


def emit_dart_interface(enums: list[EnumSpec], fields: list[FieldSpec]) -> str:
    lines = [
        "// GENERATED by scripts/generate_taa_options.py. Do not edit.",
        "import '../../../bindings/bindings.dart' as bindings;",
        "",
    ]

    for spec in enums:
        lines.extend([
            "/// Mirrors `%s::%s`." % (QUALIFIED_STRUCT, spec.cpp_name),
            "enum %s {" % spec.dart_name,
        ])
        for idx, c in enumerate(spec.constants):
            if c.comment:
                lines.extend(emit_dart_doc(c.comment, indent="  "))
            suffix = ";" if idx == len(spec.constants) - 1 else ","
            lines.append("  %s(bindings.%s.%s%s)%s" % (c.name, spec.c_name, spec.c_prefix, c.name, suffix))
            if idx != len(spec.constants) - 1:
                lines.append("")
        lines.extend([
            "",
            "  final int value;",
            "  const %s(this.value);" % spec.dart_name,
            "",
            "  static %s fromValue(int value) {" % spec.dart_name,
            "    for (final entry in values) {",
            "      if (entry.value == value) return entry;",
            "    }",
            "    throw ArgumentError('Unknown value for %s: $value');" % spec.c_name,
            "  }",
            "}",
            "",
        ])

    lines.extend([
        "/// Options for temporal anti-aliasing (TAA).",
        "///",
        "/// Mirrors `%s`. TAA itself is enabled via" % QUALIFIED_STRUCT,
        "/// [View.setAntiAliasing]; [View.setTemporalAntiAliasingOptions] preserves",
        "/// `enabled` when applying the remaining tuning fields.",
        "class %s {" % STRUCT_NAME,
    ])
    for idx, f in enumerate(fields):
        doc = FIELD_DOC_OVERRIDES.get(f.name, f.comment)
        if doc:
            lines.extend(emit_dart_doc(doc, indent="  "))
        lines.append("  final %s %s;" % (f.dart_type, f.name))
        if idx != len(fields) - 1:
            lines.append("")
    lines.extend([
        "",
        "  const %s({" % STRUCT_NAME,
    ])
    for f in fields:
        lines.append("    this.%s = %s," % (f.name, f.default_dart))
    lines.extend([
        "  });",
        "}",
        "",
    ])
    return "\n".join(lines)


def emit_dart_codec(fields: list[FieldSpec]) -> str:
    lines = [
        "// GENERATED by scripts/generate_taa_options.py. Do not edit.",
        "import 'package:thermion_dart/src/bindings/bindings.dart' as bindings;",
        "import 'package:thermion_dart/src/filament/src/interface/temporal_anti_aliasing_options.g.dart';",
        "",
        "void writeTemporalAntiAliasingOptions(",
        "  TemporalAntiAliasingOptions options,",
        "  bindings.%s target," % C_STRUCT_NAME,
        ") {",
    ]
    for f in fields:
        if f.enum_spec is not None:
            lines.append("  target.%s = options.%s.value;" % (f.name, f.name))
        else:
            lines.append("  target.%s = options.%s;" % (f.name, f.name))
    lines.extend([
        "}",
        "",
        "TemporalAntiAliasingOptions readTemporalAntiAliasingOptions(bindings.%s source) {" % C_STRUCT_NAME,
        "  return TemporalAntiAliasingOptions(",
    ])
    for f in fields:
        if f.enum_spec is not None:
            lines.append("    %s: %s.fromValue(source.%s)," % (f.name, f.enum_spec.dart_name, f.name))
        else:
            lines.append("    %s: source.%s," % (f.name, f.name))
    lines.extend([
        "  );",
        "}",
        "",
    ])
    return "\n".join(lines)


def generated_outputs(enums: list[EnumSpec], fields: list[FieldSpec]) -> dict[Path, str]:
    return {
        C_HEADER_OUT: emit_c_header(enums, fields),
        CPP_CONVERT_OUT: emit_cpp_convert(enums, fields),
        DART_INTERFACE_OUT: emit_dart_interface(enums, fields),
        DART_CODEC_OUT: emit_dart_codec(fields),
    }


def check_generated(outputs: dict[Path, str]) -> list[str]:
    differences: list[str] = []
    for path, expected in outputs.items():
        actual = path.read_text() if path.exists() else ""
        if actual != expected:
            differences.extend(
                difflib.unified_diff(
                    expected.splitlines(),
                    actual.splitlines(),
                    fromfile="generated %s" % path.name,
                    tofile=str(path),
                    lineterm="",
                )
            )
    return differences


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--check", action="store_true", help="compare all generated files byte-for-byte")
    ap.add_argument("--write", action="store_true", help="regenerate all TemporalAntiAliasingOptions files")
    ap.add_argument(
        "--filament-include",
        action="append",
        default=[],
        metavar="DIR",
        help="use this Filament include root instead of downloading the pinned artifact (repeatable)",
    )
    ap.add_argument("--clang", default=os.environ.get("CLANG", "clang"))
    args = ap.parse_args()

    version = filament_version()
    cache_root = os.environ.get(
        "THERMION_TAA_OPTIONS_CACHE",
        os.path.join(os.path.expanduser("~"), ".cache", "thermion", "tbackend"),
    )
    include_dirs = ensure_filament_include(args.filament_include, version, cache_root)
    enums, fields = dump_taa_options(include_dirs, args.clang)
    outputs = generated_outputs(enums, fields)

    print("# generated from filament %s (%s, %s)" % (version, OPTIONS_HEADER, QUALIFIED_STRUCT), file=sys.stderr)
    if args.write:
        for path, content in outputs.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content)
            print("rewrote %s" % path, file=sys.stderr)
        print("run make bindings next", file=sys.stderr)
        return
    if args.check:
        failures = check_generated(outputs)
        if failures:
            sys.exit(
                "error: generated TemporalAntiAliasingOptions files are out of date:\n%s\n"
                "Fix: run python3 scripts/generate_taa_options.py --write, then make bindings."
                % "\n".join(failures)
            )
        print("OK: generated TemporalAntiAliasingOptions wrappers match Filament")
        return
    print(outputs[C_HEADER_OUT], end="")


if __name__ == "__main__":
    main()
