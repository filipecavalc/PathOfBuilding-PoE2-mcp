"""Builds this fork's portable release of Path of Building (PoE2) with the MCP server.

Run from the repository root (Python 3.10+), in this order:

    python .github/mcp_release.py prepare --version 0.23.1-mcp.1 --repo owner/name
    python .github/mcp_release.py package --branch mcp-release --out PoB.zip
    python .github/mcp_release.py verify PoB.zip --version 0.23.1-mcp.1 --repo owner/name --branch mcp-release

`prepare` rewrites manifest.xml (new hashes, the version, and download URLs that point at this
fork instead of upstream). `package` lays the files listed in manifest.xml out as an installed
copy, flat in the zip's root, with a manifest that names the branch installs update from.
`verify` checks the zip the way Path of Building's update check would read it.
Used by .github/workflows/mcp-release.yml.
"""

import argparse
import configparser
import hashlib
import pathlib
import sys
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


def prepare(version: str, repo: str) -> None:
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


def cli() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    commands = parser.add_subparsers(dest="command", required=True)
    p = commands.add_parser("prepare", help="rewrite manifest.xml for a release")
    p.add_argument("--version", required=True)
    p.add_argument("--repo", required=True, help="owner/name of the repository installs update from")
    p = commands.add_parser("package", help="build the portable zip")
    p.add_argument("--branch", required=True, help="branch installs update from")
    p.add_argument("--out", required=True)
    p = commands.add_parser("verify", help="check the portable zip")
    p.add_argument("zip")
    p.add_argument("--version", required=True)
    p.add_argument("--repo", required=True)
    p.add_argument("--branch", required=True)
    args = parser.parse_args()
    if args.command == "prepare":
        prepare(args.version, args.repo)
    elif args.command == "package":
        package(args.branch, args.out)
    else:
        verify(args.zip, args.version, args.repo, args.branch)


if __name__ == "__main__":
    cli()
