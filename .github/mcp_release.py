"""Builds this fork's portable release of Path of Building (PoE2) with the MCP server.

Run from the repository root (Python 3.10+), in this order:

    python .github/mcp_release.py prepare --version 0.23.1-mcp.1 --repo owner/name [--notes notes.md]
    python .github/mcp_release.py package --branch master --out PoB.zip
    python .github/mcp_release.py verify PoB.zip --version 0.23.1-mcp.1 --repo owner/name --branch master
    python .github/mcp_release.py installer PoB.zip --version 0.23.1-mcp.1 --repo owner/name --out PoB-Setup.exe
    python .github/mcp_release.py extension --version 0.23.1-mcp.1 --out PoB.mcpb

`prepare` adds this fork's releases to changelog.txt and rewrites manifest.xml (new hashes, the
version, and download URLs that point at this fork instead of upstream). `package` lays the files listed in manifest.xml out as an installed
copy, flat in the zip's root, with a manifest that names the branch installs update from.
`verify` checks the zip the way Path of Building's update check would read it. `installer` builds the
Windows installer (.github/mcp_installer.nsi, with NSIS's makensis) from the checked zip. `extension` packs
mcpb/ as a Claude Desktop extension (MCPB: a zip with manifest.json at its root) stamped with the version.
Used by .github/workflows/mcp-release.yml.
"""

import argparse
import configparser
import datetime
import hashlib
import json
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as Et
import zipfile

UPSTREAM_URL = "https://raw.githubusercontent.com/PathOfBuildingCommunity/PathOfBuilding-PoE2/"
PLATFORM = "win32"
# Shipped with an install but left out of manifest.xml by manifest.cfg, so never updated:
# Update.exe applies updates of runtime files, and needs msvcr100.dll.
RUNTIME_EXTRAS = ["Update.exe", "msvcr100.dll"]
# Must be in every release: the program, its updater and the MCP server.
REQUIRED = [
    "Path of Building-PoE2.exe",
    "Launch.lua",
    "UpdateCheck.lua",
    "UpdateApply.lua",
    "Update.exe",
    "manifest.xml",
    "Modules/McpServer.lua",
    "Modules/McpSettingsDialog.lua",
]
# Never in a release: tests, docs, the data exporter, the repository's builds folder.
FORBIDDEN_PREFIXES = ["spec/", "docs/", "Export/", "Builds/", ".github/"]


def fork_url(repo: str) -> str:
    return f"https://raw.githubusercontent.com/{repo}/"


def updater_hash_matches(data: bytes, sha1: str) -> bool:
    """Same test as UpdateCheck.lua: the file as is, or with LF turned into CRLF."""
    return sha1 in (
        hashlib.sha1(data).hexdigest(),
        hashlib.sha1(data.replace(b"\n", b"\r\n")).hexdigest(),
    )


def part_paths() -> dict[str, pathlib.Path]:
    config = configparser.ConfigParser()
    config.read("manifest.cfg")
    return {part: pathlib.Path(config[part]["path"]) for part in config.sections()}


VERSION_LINE = re.compile(r"^VERSION\[(.+)\]\[(.+)\]$")


def version_key(version: str) -> tuple[int, ...] | None:
    """0.23.1 -> (0, 23, 1, 0); 0.23.1-mcp.2 -> (0, 23, 1, 2), so ours follow the official one they contain."""
    match = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)(?:-mcp\.(\d+))?", version)
    return tuple(int(n or 0) for n in match.groups()) if match else None


def split_changelog(text: str) -> tuple[list[str], list[tuple[str, list[str]]]]:
    """Lines before the first VERSION line, then (version, lines) for each entry."""
    preamble: list[str] = []
    entries: list[tuple[str, list[str]]] = []
    for line in text.splitlines():
        match = VERSION_LINE.match(line)
        if match:
            entries.append((match.group(1), [line]))
        elif entries:
            entries[-1][1].append(line)
        else:
            preamble.append(line)
    return preamble, entries


def merge_changelog(official: str, ours: list[tuple[str, list[str]]]) -> str:
    """Official entries with ours placed above the official version each one contains, newest first.

    Path of Building's update popup lists entries from the top until it meets the installed version,
    so updating from 0.23.1-mcp.2 to 0.24.0-mcp.1 shows 0.24.0-mcp.1 and the official 0.24.0.
    """
    preamble, entries = split_changelog(official)
    pending = sorted(ours, key=lambda entry: version_key(entry[0]), reverse=True)
    lines = list(preamble)
    for version, entry in entries:
        key = version_key(version)
        while pending and key is not None and version_key(pending[0][0]) > key:
            lines += pending.pop(0)[1]
        lines += entry
    for _, entry in pending:
        lines += entry
    newline = "\r\n" if "\r\n" in official else "\n"
    return newline.join(lines) + newline


def _git(*args: str) -> str | None:
    result = subprocess.run(["git", *args], capture_output=True, text=True, encoding="utf-8")
    return result.stdout if result.returncode == 0 else None


def our_entry(version: str, date: str, notes: list[str]) -> tuple[str, list[str]]:
    return version, [f"VERSION[{version}][{date}]", "", "--- MCP server ---", *notes, ""]


def changelog(version: str, notes: list[str]) -> None:
    """Adds this release, and every earlier release of ours, to changelog.txt."""
    path = pathlib.Path("changelog.txt")
    with path.open(encoding="utf-8", newline="") as file:  # keeps CRLF, read_text has no newline before 3.13
        official = file.read()
    ours: dict[str, tuple[str, list[str]]] = {}
    # Earlier releases: their entries as the last release wrote them, or a short one for a
    # release made before entries were written.
    tags = (_git("tag", "--list", "v*-mcp.*", "--sort=-v:refname") or "").split()
    last = next((tag for tag in tags if tag != f"v{version}"), None)
    previous = (_git("show", f"{last}:changelog.txt") if last else None) or ""
    for ver, entry in split_changelog(previous)[1]:
        if "-mcp." in ver:
            ours[ver] = (ver, entry)
    for tag in tags:
        ver = tag[1:]
        if ver != version and ver not in ours and version_key(ver):
            date = (_git("log", "-1", "--format=%cs", tag) or "").strip().replace("-", "/")
            ours[ver] = our_entry(ver, date, ["* Path of Building (PoE2) with the local MCP server."])
    ours[version] = our_entry(version, datetime.datetime.now(datetime.timezone.utc).strftime("%Y/%m/%d"), notes or ["* Maintenance release."])
    path.write_text(merge_changelog(official, list(ours.values())), encoding="utf-8", newline="")


def release_notes(markdown: str) -> list[str]:
    """Changelog lines from GitHub's generated release notes: '* <title> by @user in <url>' -> '* <title>'."""
    lines = []
    for line in markdown.splitlines():
        match = re.match(r"^\* (.+?) by @\S+ in \S+$", line.strip())
        if match:
            lines.append(f"* {match.group(1)}")
    return lines


def prepare(version: str, repo: str, notes_path: str | None) -> None:
    notes = release_notes(pathlib.Path(notes_path).read_text(encoding="utf-8")) if notes_path else []
    changelog(version, notes)
    sys.path.insert(0, str(pathlib.Path().absolute()))
    import update_manifest

    update_manifest.create_manifest(version, replace=True)
    manifest = pathlib.Path("manifest.xml")
    text = manifest.read_text(encoding="utf-8")
    if UPSTREAM_URL not in text:
        sys.exit("manifest.xml has no upstream download URL to replace")
    manifest.write_text(text.replace(UPSTREAM_URL, fork_url(repo)), encoding="utf-8")


def package(branch: str, out: str) -> None:
    paths = part_paths()
    tree = Et.parse("manifest.xml")
    root = tree.getroot()
    entries: dict[str, pathlib.Path] = {}
    for node in root.iter("File"):
        name = node.get("name")
        source = paths[node.get("part")] / name
        dest = name.replace("{space}", " ")
        if dest in entries:
            sys.exit(f"two files would be packed as '{dest}'")
        entries[dest] = source
    for name in RUNTIME_EXTRAS:
        entries[name] = paths["runtime"] / name

    version = root.find("Version")
    version.set("branch", branch)
    version.set("platform", PLATFORM)
    Et.indent(tree, "\t")
    manifest = Et.tostring(root, encoding="UTF-8", xml_declaration=True)

    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for dest in sorted(entries):
            zf.writestr(_entry(dest), entries[dest].read_bytes())
        zf.writestr(_entry("manifest.xml"), manifest)
    print(f"Packed {len(entries) + 1} files into {out}")


def _entry(name: str) -> zipfile.ZipInfo:
    info = zipfile.ZipInfo(name, date_time=(2020, 1, 1, 0, 0, 0))
    info.compress_type = zipfile.ZIP_DEFLATED
    info.external_attr = 0o644 << 16
    return info


def verify(path: str, version: str, repo: str, branch: str) -> None:
    errors: list[str] = []
    with zipfile.ZipFile(path) as zf:
        names = set(zf.namelist())
        root = Et.fromstring(zf.read("manifest.xml"))
        ver = root.find("Version")
        expected = {"number": version, "branch": branch, "platform": PLATFORM}
        for key, value in expected.items():
            if ver is None or ver.get(key) != value:
                errors.append(f"manifest Version {key} is not '{value}'")
        for source in root.iter("Source"):
            if not source.get("url", "").startswith(fork_url(repo) + "{branch}/"):
                errors.append(f"manifest Source '{source.get('part')}' does not download from {repo}")
        files = {node.get("name"): node.get("sha1") for node in root.iter("File")}
        for name, sha1 in files.items():
            dest = name.replace("{space}", " ")
            if dest not in names:
                errors.append(f"'{dest}' is in the manifest but not in the zip")
            elif not updater_hash_matches(zf.read(dest), sha1):
                errors.append(f"'{dest}' does not match its hash in the manifest")
        top = split_changelog(zf.read("changelog.txt").decode("utf-8"))[1]
        if not top or top[0][0] != version:
            errors.append(f"changelog.txt does not start with {version}")
        for name in REQUIRED:
            if name not in names:
                errors.append(f"'{name}' is missing")
        for name in names:
            if any(name.startswith(prefix) for prefix in FORBIDDEN_PREFIXES):
                errors.append(f"'{name}' should not be shipped")

    # What installs will download from the release branch must be what the zip holds,
    # so a fresh install finds no update.
    branch_root = Et.parse("manifest.xml").getroot()
    branch_files = {node.get("name"): node.get("sha1") for node in branch_root.iter("File")}
    if branch_files != files:
        errors.append("the zip's manifest lists other files than the release branch's manifest.xml")
    if branch_root.find("Version").get("number") != version:
        errors.append("the release branch's manifest.xml has another version")

    if errors:
        sys.exit("Release check failed:\n  " + "\n  ".join(errors))
    print(f"{path}: {len(files)} files match the manifest; updates come from {repo} ({branch})")


def installer(path: str, version: str, repo: str, out: str) -> None:
    """Packs the zip's files, unchanged, into the installer, which adds installed.cfg."""
    makensis = shutil.which("makensis")
    if not makensis:
        sys.exit("makensis (NSIS) is not installed")
    script = pathlib.Path(__file__).with_name("mcp_installer.nsi").resolve()
    with tempfile.TemporaryDirectory() as staging:
        with zipfile.ZipFile(path) as zf:
            zf.extractall(staging)
        if (pathlib.Path(staging) / "installed.cfg").exists():
            sys.exit("the zip should not hold installed.cfg: it would make the portable copy an installed one")
        subprocess.run([makensis, "-V2", f"-DVERSION={version}", f"-DREPO={repo}",
                        f"-DSOURCE={pathlib.Path(staging).resolve()}", f"-DOUTFILE={pathlib.Path(out).resolve()}",
                        str(script)], check=True)
    print(f"Built {out}")


def extension(version: str, out: str) -> None:
    """Packs mcpb/ (manifest and the stdio-to-HTTP bridge, no dependencies) as a Claude Desktop extension."""
    source = pathlib.Path(__file__).resolve().parent.parent / "mcpb"
    manifest = json.loads((source / "manifest.json").read_text(encoding="utf-8"))
    manifest["version"] = version
    entry = manifest["server"]["entry_point"]
    if not (source / entry).is_file():
        sys.exit(f"mcpb/manifest.json names {entry}, which is not there")
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as zf:
        zf.writestr(_entry("manifest.json"), json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")
        for file in sorted((source / "server").rglob("*")):
            if file.is_file():
                zf.writestr(_entry(file.relative_to(source).as_posix()), file.read_bytes())
    with zipfile.ZipFile(out) as zf:
        names = zf.namelist()
        if json.loads(zf.read("manifest.json"))["version"] != version or entry not in names:
            sys.exit(f"{out} does not hold manifest.json at version {version} and {entry}")
    print(f"Built {out}: {', '.join(names)}")


def cli() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    commands = parser.add_subparsers(dest="command", required=True)
    p = commands.add_parser("prepare", help="rewrite manifest.xml for a release")
    p.add_argument("--version", required=True)
    p.add_argument("--repo", required=True, help="owner/name of the repository installs update from")
    p.add_argument("--notes", help="GitHub's generated release notes (markdown), for changelog.txt")
    p = commands.add_parser("package", help="build the portable zip")
    p.add_argument("--branch", required=True, help="branch installs update from")
    p.add_argument("--out", required=True)
    p = commands.add_parser("verify", help="check the portable zip")
    p.add_argument("zip")
    p.add_argument("--version", required=True)
    p.add_argument("--repo", required=True)
    p.add_argument("--branch", required=True)
    p = commands.add_parser("installer", help="build the Windows installer from the portable zip")
    p.add_argument("zip")
    p.add_argument("--version", required=True)
    p.add_argument("--repo", required=True)
    p.add_argument("--out", required=True)
    p = commands.add_parser("extension", help="build the Claude Desktop extension (.mcpb)")
    p.add_argument("--version", required=True)
    p.add_argument("--out", required=True)
    args = parser.parse_args()
    if args.command == "prepare":
        prepare(args.version, args.repo, args.notes)
    elif args.command == "package":
        package(args.branch, args.out)
    elif args.command == "verify":
        verify(args.zip, args.version, args.repo, args.branch)
    elif args.command == "installer":
        installer(args.zip, args.version, args.repo, args.out)
    else:
        extension(args.version, args.out)


if __name__ == "__main__":
    cli()
