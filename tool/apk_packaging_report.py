#!/usr/bin/env python3
"""Report native library packaging of one or two APKs.

Usage: tool/apk_packaging_report.py A.apk [B.apk] [--out report.md]
       tool/apk_packaging_report.py validate --a-dir DIR --b-dir DIR ... (strict mode)

Strict mode (see tool/apk_packaging_validate.py) writes a JSON verdict and exits
non-zero on any failed check or missing tool.

Prints total size, per-category sizes, and for every lib/*/*.so entry the
stored size, uncompressed size, ZIP method, ratio and ELF PT_LOAD p_align.
Also runs apksigner verify and zipalign -c -P 16 when the Android SDK is
available (ANDROID_HOME or ANDROID_SDK_ROOT). Read only: never modifies APKs.
"""
from argparse import ArgumentParser
from collections import defaultdict
import json
from pathlib import Path
import glob, hashlib, os, re, subprocess, sys, tempfile, zipfile

METHODS = {0: "stored", 8: "deflate"}


def sdk_tool(name, sub="build-tools"):
    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
    if not sdk:
        return None
    found = sorted(glob.glob(os.path.join(sdk, sub, "*", name)))
    return found[-1] if found else None


def readelf():
    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
    if sdk:
        found = glob.glob(os.path.join(sdk, "ndk", "*", "toolchains/llvm/prebuilt/*/bin/llvm-readelf"))
        if found:
            return sorted(found)[-1]
    return "llvm-readelf"


def run(cmd):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True)
        return p.returncode, (p.stdout + p.stderr).strip()
    except FileNotFoundError:
        return 127, "tool not found: " + cmd[0]


def elf_aligns(data, tmpdir):
    path = os.path.join(tmpdir, "lib.so")
    with open(path, "wb") as f:
        f.write(data)
    rc, out = run([readelf(), "-lW", path])
    if rc != 0:
        return "n/a"
    aligns = []
    for line in out.splitlines():
        parts = line.split()
        if parts and parts[0] == "LOAD":
            aligns.append(parts[-1])
    return ",".join(sorted(set(aligns))) or "n/a"


def categorize(name):
    if name.startswith("lib/") and name.endswith(".so"):
        return "native libs"
    if re.match(r"classes\d*\.dex$", name):
        return "dex"
    if name.startswith("assets/") and name.lower().endswith((".ttf", ".otf", ".woff", ".woff2")):
        return "fonts"
    if name.startswith("assets/"):
        return "assets"
    if name.startswith("res/") or name == "resources.arsc":
        return "resources"
    if name.startswith("META-INF/"):
        return "META-INF"
    return "other"


def duplicate_entries(archive, infos):
    candidates = defaultdict(list)
    for info in infos:
        if info.file_size < 4096:
            continue
        category = categorize(info.filename)
        native_abi = info.filename.split("/")[1] if category == "native libs" else ""
        candidates[(native_abi, info.file_size, info.CRC)].append(info)

    matches = []
    for group in candidates.values():
        if len(group) < 2:
            continue
        by_digest = defaultdict(list)
        for info in group:
            with archive.open(info) as entry:
                digest = hashlib.file_digest(entry, "sha256").digest()
            by_digest[digest].append(info)
        matches.extend(group for group in by_digest.values() if len(group) > 1)
    return matches



def report(apk):
    lines = []
    size = os.path.getsize(apk)
    lines.append(f"## {os.path.basename(apk)}\n")
    lines.append(f"- APK bytes: {size:,}")
    aapt = sdk_tool("aapt")
    if aapt:
        rc, output = run([aapt, "dump", "badging", apk])
        if not rc:
            lines.extend(
                f"- `{line}`" for line in output.splitlines()
                if line.startswith(("package:", "native-code:"))
            )
    with zipfile.ZipFile(apk) as z:
        infos = z.infolist()
        cats = {}
        for i in infos:
            c = cats.setdefault(categorize(i.filename), [0, 0, 0])
            c[0] += 1
            c[1] += i.compress_size
            c[2] += i.file_size
        entries_total = sum(i.compress_size for i in infos)
        lines.append(f"- Entry data bytes (stored sizes): {entries_total:,}")
        lines.append(f"- Packaging overhead (file minus entry data: headers, directory, signing block, padding): {size - entries_total:,}\n")
        lines.append("- Uncompressed entry totals show the APK contents before ZIP compression. "
                     "Android storage use also depends on extraction and runtime data.\n")
        lines.append("| Category | Entries | Stored | Uncompressed |")
        lines.append("| --- | ---: | ---: | ---: |")
        for k in sorted(cats):
            n, s, u = cats[k]
            lines.append(f"| {k} | {n} | {s:,} | {u:,} |")
        lines.append("\n**Largest assets and fonts**\n")
        assets = [i for i in infos if categorize(i.filename) in ("assets", "fonts")]
        for entry in sorted(assets, key=lambda i: i.compress_size, reverse=True)[:8]:
            lines.append(f"- `{entry.filename}` ({entry.compress_size:,} bytes in APK)")
        lines.append("\n**Byte-identical entries of at least 4 KiB**\n")
        duplicates = duplicate_entries(z, infos)
        for group in duplicates:
            paths = ", ".join(f"`{entry.filename}`" for entry in group)
            lines.append(f"- {paths} ({group[0].file_size:,} bytes each before ZIP compression)")
        if not duplicates:
            lines.append("- None found within the same ABI or among non-native entries.")
        lines.append("")
        lines.append("| Library | Stored | Uncompressed | Method | Ratio | ELF PT_LOAD p_align | Data offset mod 16384 |")
        lines.append("| --- | ---: | ---: | --- | ---: | --- | ---: |")
        with tempfile.TemporaryDirectory() as tmp:
            for i in infos:
                if categorize(i.filename) != "native libs":
                    continue
                ratio = i.compress_size / i.file_size if i.file_size else 1
                align = elf_aligns(z.read(i), tmp)
                with open(apk, "rb") as f:
                    f.seek(i.header_offset + 26)
                    nl = int.from_bytes(f.read(2), "little")
                    el = int.from_bytes(f.read(2), "little")
                    off = i.header_offset + 30 + nl + el
                lines.append(
                    f"| {i.filename} | {i.compress_size:,} | {i.file_size:,} | "
                    f"{METHODS.get(i.compress_type, i.compress_type)} | {ratio:.3f} | {align} | {off % 16384} |")
    lines.append("")
    signer = sdk_tool("apksigner")
    if signer:
        rc, out = run([signer, "verify", "--verbose", "--print-certs", apk])
        lines.append(f"apksigner verify exit {rc}:\n```\n{out}\n```")
    else:
        lines.append("apksigner: NOT AVAILABLE")
    za = sdk_tool("zipalign")
    if za:
        rc, out = run([za, "-c", "-P", "16", "-v", "4", apk])
        tail = "\n".join(out.splitlines()[-4:])
        bad = [l for l in out.splitlines() if "(BAD" in l]
        lines.append(f"zipalign -c -P 16 -v 4 exit {rc}; BAD entries: {len(bad)}\n```\n" + "\n".join(bad[:20] + [tail]) + "\n```")
    else:
        lines.append("zipalign: NOT AVAILABLE")
    return "\n".join(lines) + "\n"


def growth_report(apks, baseline, snapshot, revision):
    current = {}
    for apk in apks:
        name = Path(apk).name
        with zipfile.ZipFile(apk) as archive:
            entries = {
                entry.filename: entry.compress_size for entry in archive.infolist()
            }
        current[name] = {"bytes": os.path.getsize(apk), "entries": entries}

    previous = json.loads(baseline.read_text()) if baseline and baseline.is_file() else {}
    lines = ["## APK size changes", ""]
    if previous:
        lines.extend([f"Compared with build `{previous['revision']}`.", ""])
    else:
        lines.extend(["First build in this configuration. This build establishes the baseline.", ""])
    lines.extend(["| APK | Size | Change |", "| --- | ---: | ---: |"])
    for name, apk in sorted(current.items()):
        before = previous.get("apks", {}).get(name)
        delta = apk["bytes"] - before["bytes"] if before else None
        change = f"{delta:+,} B" if delta is not None else "—"
        lines.append(f"| {name} | {apk['bytes']:,} B | {change} |")
        if delta is not None and delta >= 512 * 1024:
            print(f"::warning::{name} grew by {delta:,} bytes", file=sys.stderr)

    for name, apk in sorted(current.items()):
        before = previous.get("apks", {}).get(name)
        if not before:
            continue
        changes = [
            (entry, apk["entries"].get(entry, 0) - before["entries"].get(entry, 0))
            for entry in apk["entries"].keys() | before["entries"].keys()
        ]
        changes = sorted((item for item in changes if item[1]),
                         key=lambda item: (-abs(item[1]), item[0]))
        if changes:
            lines.extend(["", f"**{name} · largest ZIP entry changes**", ""])
            lines.extend(f"- `{entry}` ({delta:+,} B)" for entry, delta in changes[:5])

    snapshot.parent.mkdir(parents=True, exist_ok=True)
    snapshot.write_text(json.dumps({"revision": revision, "apks": current}, sort_keys=True))
    return "\n".join(lines) + "\n"


def main(argv):
    if argv and argv[0] == "validate":
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        import apk_packaging_validate
        return apk_packaging_validate.main(argv[1:])
    parser = ArgumentParser(description="Inspect APK packaging and size changes.")
    parser.add_argument("apks", nargs="+")
    parser.add_argument("--out", type=Path)
    parser.add_argument("--baseline", type=Path)
    parser.add_argument("--snapshot", type=Path)
    parser.add_argument("--revision", default="local")
    args = parser.parse_args(argv)
    text = "# APK packaging report\n\n" + "\n".join(report(a) for a in args.apks)
    if args.snapshot:
        text += "\n" + growth_report(args.apks, args.baseline, args.snapshot, args.revision)
    elif len(args.apks) == 2:
        a, b = (os.path.getsize(x) for x in args.apks)
        text += f"\n## Delta\n\nB - A = {b - a:,} bytes ({(b - a) / a * 100:.2f}%)\n"
    if args.out:
        args.out.write_text(text)
    print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
