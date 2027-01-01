#!/usr/bin/env python3
"""Report how many symbols the built SwiftGodot libraries export.

A Windows DLL can export at most 65,535 symbols, and the generated API is near that limit.
The report also gives the size of the libraries and of the generated code.

Usage: report-public-symbols.py [--build-dir .build/debug] [--json out.json] [--baseline old.json]

The output is a Markdown table. In GitHub Actions it also goes to the job summary.
"""

import argparse
import json
import os
import struct
import subprocess
import sys
from pathlib import Path

WINDOWS_EXPORT_LIMIT = 65535
LIBRARIES = ["SwiftGodotRuntime", "SwiftGodot", "SimpleExtension", "SwiftGodotTestExtension"]


def pe_export_count(path):
    """Number of entries in the export address table, which is what the limit applies to."""
    data = path.read_bytes()
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    if data[pe:pe + 4] != b"PE\0\0":
        raise ValueError(f"{path} is not a PE file")
    section_count, optional_size = struct.unpack_from("<H", data, pe + 6)[0], struct.unpack_from("<H", data, pe + 20)[0]
    optional = pe + 24
    is_pe32_plus = struct.unpack_from("<H", data, optional)[0] == 0x20B
    export_rva = struct.unpack_from("<I", data, optional + (112 if is_pe32_plus else 96))[0]
    if export_rva == 0:
        return 0
    for index in range(section_count):
        section = optional + optional_size + 40 * index
        virtual_size, virtual_address, raw_size, raw_offset = struct.unpack_from("<IIII", data, section + 8)
        if virtual_address <= export_rva < virtual_address + max(virtual_size, raw_size):
            directory = export_rva - virtual_address + raw_offset
            return struct.unpack_from("<I", data, directory + 20)[0]
    raise ValueError(f"{path}: the export directory is not in any section")


def nm_export_count(path):
    flags = ["-gU"] if sys.platform == "darwin" else ["-D", "--defined-only"]
    output = subprocess.run(["nm", *flags, str(path)], check=True, capture_output=True, text=True).stdout
    return len({line.split()[-1] for line in output.splitlines() if len(line.split()) >= 3})


def library_path(build_dir, name):
    for candidate in (f"{name}.dll", f"lib{name}.dylib", f"lib{name}.so"):
        if (build_dir / candidate).is_file():
            return build_dir / candidate
    return None


def generated_code_size(build_root):
    """Lines and bytes of the generated API. The newest output wins if there are several."""
    lines = size = 0
    for target in ("SwiftGodot", "SwiftGodotRuntime"):
        candidates = list(build_root.glob(f"plugins/outputs/*/{target}/*/CodeGeneratorPlugin/GeneratedSources/{target}"))
        if not candidates:
            continue
        for source in max(candidates, key=lambda p: p.stat().st_mtime).rglob("*.swift"):
            # Text mode, so that Windows line endings do not change the size.
            text = source.read_text(encoding="utf-8")
            lines += text.count("\n")
            size += len(text.encode("utf-8"))
    return {"lines": lines, "bytes": size}


def with_change(value, old, text):
    if old is None:
        return text(value)
    change = text(abs(value - old))
    # A change that rounds to zero has no sign, so that the report does not show "-0.0 MB".
    sign = "" if change == text(0) else "+" if value > old else "-"
    return f"{text(value)} ({sign}{change})"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--build-dir", type=Path, default=Path(".build/debug"))
    parser.add_argument("--json", type=Path, help="write the measurements to this file")
    parser.add_argument("--baseline", type=Path, help="measurements to compare with; ignored if missing")
    arguments = parser.parse_args()

    build_root = arguments.build_dir.parent
    if not arguments.build_dir.is_dir():
        # `.build/debug` is a link that SwiftPM cannot always create on Windows.
        found = [d for d in build_root.glob(f"*/{arguments.build_dir.name}") if any(library_path(d, n) for n in LIBRARIES)]
        if found:
            arguments.build_dir = max(found, key=lambda p: p.stat().st_mtime)

    if not (build_root / "plugins" / "outputs").is_dir():
        # The build directory can include the target triple, as in `.build/arm64-apple-macosx/debug`.
        build_root = build_root.parent

    report = {"libraries": {}, "generated": generated_code_size(build_root)}
    for name in LIBRARIES:
        path = library_path(arguments.build_dir, name)
        if path is None:
            continue
        exports = pe_export_count(path) if path.suffix == ".dll" else nm_export_count(path)
        report["libraries"][name] = {"exports": exports, "bytes": path.stat().st_size}
    if not report["libraries"]:
        sys.exit(f"error: no SwiftGodot libraries in {arguments.build_dir}")

    baseline = {}
    if arguments.baseline and arguments.baseline.is_file():
        baseline = json.loads(arguments.baseline.read_text())

    count = lambda n: f"{n:,}"
    megabytes = lambda n: f"{n / 1e6:.1f} MB"
    output = [
        f"### Public symbols ({sys.platform})",
        "",
        "Changes are relative to the last `main` build." if baseline else "No `main` build to compare with.",
        "",
        "| Library | Exported symbols | Room below the Windows limit | File size |",
        "|---|---:|---:|---:|",
    ]
    for name, now in report["libraries"].items():
        old = baseline.get("libraries", {}).get(name, {})
        output.append(
            f"| {name} | {with_change(now['exports'], old.get('exports'), count)} "
            f"| {count(WINDOWS_EXPORT_LIMIT - now['exports'])} "
            f"| {with_change(now['bytes'], old.get('bytes'), megabytes)} |")
    generated, old = report["generated"], baseline.get("generated", {})
    output += [
        "",
        f"Generated code: {with_change(generated['lines'], old.get('lines'), count)} lines, "
        f"{with_change(generated['bytes'], old.get('bytes'), megabytes)}",
        "",
    ]
    text = "\n".join(output)
    print(text)
    if summary := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(summary, "a", encoding="utf-8") as file:
            file.write(text + "\n")
    if arguments.json:
        arguments.json.write_text(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
