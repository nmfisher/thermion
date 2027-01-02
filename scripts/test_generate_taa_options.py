"""Regression tests for Clang extraction and generated TAA option wrappers."""
import contextlib
import io
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import generate_taa_options as generator

SAMPLE_HEADER = """
#include <stdint.h>
namespace filament {
struct TemporalAntiAliasingOptions {
    /** @deprecated has no effect. */
    float filterWidth = 1.0f;
    /** history feedback */
    float feedback = 0.12f;
    /** texture lod bias */
    float lodBias = -1.0f;
    /** enables or disables TAA */
    bool enabled = false;
    enum class BoxType : uint8_t {
        /** use an AABB neighborhood */
        AABB,
        /** use both AABB and variance */
        AABB_VARIANCE
    };
    enum class BoxClipping : uint8_t {
        ACCURATE,
        CLAMP,
        NONE
    };
    enum class JitterPattern : uint8_t {
        RGSS_X4,
        HALTON_23_X16
    };
    /** type of color gamut box */
    BoxType boxType = BoxType::AABB;
    /** clipping algorithm */
    BoxClipping boxClipping = BoxClipping::ACCURATE;
    /** jitter pattern */
    JitterPattern jitterPattern = JitterPattern::HALTON_23_X16;
    /** tiny threshold */
    float skyDepthThreshold = 0.001f;
};
}
"""


@unittest.skipUnless(shutil.which("clang"), "Clang is required for real AST fixtures")
class ClangExtractionTests(unittest.TestCase):
    def extract(self, header_text=SAMPLE_HEADER):
        with tempfile.TemporaryDirectory() as directory:
            header = Path(directory) / "filament/Options.h"
            header.parent.mkdir()
            header.write_text(header_text)
            return generator.dump_taa_options([directory], "clang")

    def test_extracts_fields_enums_defaults_and_comments(self):
        enums, fields = self.extract()
        self.assertEqual([e.dart_name for e in enums], ["TaaBoxType", "TaaBoxClipping", "TaaJitterPattern"])
        self.assertEqual([c.name for c in enums[0].constants], ["AABB", "AABB_VARIANCE"])
        self.assertEqual([f.name for f in fields], [
            "filterWidth",
            "feedback",
            "lodBias",
            "enabled",
            "boxType",
            "boxClipping",
            "jitterPattern",
            "skyDepthThreshold",
        ])
        by_name = {f.name: f for f in fields}
        self.assertEqual(by_name["filterWidth"].default_dart, "1.0")
        self.assertEqual(by_name["feedback"].default_dart, "0.12")
        self.assertEqual(by_name["lodBias"].default_dart, "-1.0")
        self.assertEqual(by_name["enabled"].default_dart, "false")
        self.assertEqual(by_name["boxType"].default_dart, "TaaBoxType.AABB")
        self.assertEqual(by_name["skyDepthThreshold"].default_dart, "0.001")
        self.assertIn("Deprecated:", by_name["filterWidth"].comment)

    def test_feedback_and_enabled_doc_overrides_are_applied(self):
        enums, fields = self.extract()
        dart = generator.emit_dart_interface(enums, fields)
        self.assertIn("Current-frame EMA blend weight (alpha)", dart)
        self.assertIn("freezes Frame 1", dart)
        self.assertIn("readback only", dart)
        self.assertIn("View.setAntiAliasing", dart)
        c_header = generator.emit_c_header(enums, fields)
        self.assertIn("current-frame EMA blend weight (alpha)", c_header)
        self.assertIn("freezes", c_header)

    def test_rejects_unknown_field_type(self):
        bad = SAMPLE_HEADER.replace("bool enabled = false;", "int enabled = 0;")
        with self.assertRaises(SystemExit) as ctx:
            self.extract(bad)
        self.assertIn("unsupported field type", str(ctx.exception))

    def test_native_inc_compiles_and_rejects_enum_drift(self):
        enums, fields = self.extract()
        c_header = generator.emit_c_header(enums, fields)
        cpp_convert = generator.emit_cpp_convert(enums, fields)
        self.assertIn("sizeof(::TTemporalAntiAliasingOptions) == sizeof(::filament::TemporalAntiAliasingOptions)", cpp_convert)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "contract.cpp"
            for drifted in (False, True):
                header_text = c_header.replace("TAA_BOX_CLIPPING_NONE = 2", "TAA_BOX_CLIPPING_NONE = 9") if drifted else c_header
                (root / "filament").mkdir(exist_ok=True)
                (root / "c_api").mkdir(exist_ok=True)
                (root / "filament/Options.h").write_text(SAMPLE_HEADER)
                (root / "c_api/TTemporalAntiAliasingOptions.h").write_text(header_text)
                (root / "TTemporalAntiAliasingOptionsConvert.hpp").write_text(cpp_convert)
                source.write_text(
                    '#include "TTemporalAntiAliasingOptionsConvert.hpp"\n'
                    + "void test(::filament::TemporalAntiAliasingOptions& o) {\n"
                    + "  auto c = TTemporalAntiAliasingOptions_fromFilament(o);\n"
                    + "  TTemporalAntiAliasingOptions_applyToFilament(c, o, true);\n"
                    + "}\n"
                )
                result = subprocess.run(
                    ["clang", "-x", "c++", "-std=c++17", "-fsyntax-only", "-I", str(root), str(source)],
                    capture_output=True,
                    text=True,
                )
                self.assertEqual(result.returncode == 0, not drifted, result.stderr)

    def test_check_detects_drift(self):
        enums, fields = self.extract()
        outputs = generator.generated_outputs(enums, fields)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            mapped = {path: root / path.name for path in outputs}
            for path, content in outputs.items():
                mapped[path].write_text(content)
            self.assertEqual(generator.check_generated({mapped[p]: c for p, c in outputs.items()}), [])
            mapped[generator.DART_INTERFACE_OUT].write_text("// drifted\n")
            diffs = generator.check_generated({mapped[p]: c for p, c in outputs.items()})
            self.assertTrue(any("temporal_anti_aliasing_options.g.dart" in line for line in diffs))

    def test_write_and_check_cli_modes(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            include = root / "include"
            header = include / "filament/Options.h"
            header.parent.mkdir(parents=True)
            header.write_text(SAMPLE_HEADER)
            patches = [
                patch.object(generator, "C_HEADER_OUT", root / "TTemporalAntiAliasingOptions.h"),
                patch.object(generator, "CPP_CONVERT_OUT", root / "TTemporalAntiAliasingOptionsConvert.hpp"),
                patch.object(generator, "DART_INTERFACE_OUT", root / "temporal_anti_aliasing_options.g.dart"),
                patch.object(generator, "DART_CODEC_OUT", root / "temporal_anti_aliasing_options_codec.g.dart"),
            ]
            with contextlib.ExitStack() as stack:
                for p in patches:
                    stack.enter_context(p)
                for mode in ("--write", "--check"):
                    buf = io.StringIO()
                    with patch("sys.argv", ["generate_taa_options.py", mode, "--filament-include", str(include)]), contextlib.redirect_stdout(buf), contextlib.redirect_stderr(buf):
                        generator.main()


if __name__ == "__main__":
    unittest.main()
