#!/usr/bin/env python3
"""Prepare a reproducible source asset and refresh the GitHub Pages site.

No network access or Git mutation here. Keep SDKs, personal files, binaries,
fonts and nested source archives out of the release ZIP.
"""
import argparse
import html
import pathlib
import plistlib
import re
import shutil
import sys
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
VERSION_RE = r"[0-9]+\.[0-9]+\.[0-9]+"


def version(root=ROOT):
    with (root / "Info.plist").open("rb") as f:
        value = plistlib.load(f)["CFBundleShortVersionString"]
    if not isinstance(value, str) or not re.fullmatch(VERSION_RE, value):
        raise ValueError("CFBundleShortVersionString must have three numeric components")
    return value


def repo_from_remote(remote):
    match = re.fullmatch(r"(?:https://github\.com/|ssh://git@github\.com/|git@github\.com:)([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+?)(?:\.git)?/?", remote.strip())
    if not match or any(p in (".", "..") for p in match.groups()):
        raise ValueError("origin must point to a github.com repository (HTTPS or SSH)")
    return "/".join(match.groups())


def release_notes(root):
    text = (root / "RELEASE_NOTES.md").read_text(encoding="utf-8").strip()
    blocks = re.split(r"\n\s*\n", text)
    if len(blocks) < 2 or not blocks[0].startswith("# ") or blocks[1].startswith(("#", "- ")):
        raise ValueError("RELEASE_NOTES.md must start with a # title and a plain-text summary paragraph")
    return blocks[0][2:].strip(), " ".join(blocks[1].split())


def refresh_site(root, v):
    title, summary = release_notes(root)
    path = root / "docs/index.html"
    page = path.read_text(encoding="utf-8")
    page = re.sub(r"BASSmac-" + VERSION_RE + r"-source\.zip", f"BASSmac-{v}-source.zip", page)
    page = re.sub(r"\bv" + VERSION_RE + r"\b", f"v{v}", page)
    page = re.sub(r"BASSmac " + VERSION_RE + r"\b", f"BASSmac {v}", page)
    # Stable markers also allow repeated release preparation without a template
    # rewrite, so existing styling and unrelated website content stay intact.
    for tag, marker, value in [("h3", "data-release-title", title), ("p", "data-release-summary", summary)]:
        pattern = rf'(<{tag} {marker}[^>]*>).*?(</{tag}>)'
        page, n = re.subn(pattern, lambda m: m[1]+html.escape(value)+m[2], page, count=1, flags=re.S)
        if n != 1:
            raise ValueError(f"Missing release marker {marker} in docs/index.html")
    path.write_text(page, encoding="utf-8")
    readme = root / "README.md"
    text = readme.read_text(encoding="utf-8")
    readme.write_text(re.sub(r"^# BASSmac " + VERSION_RE, f"# BASSmac {v}", text, count=1), encoding="utf-8")


def source_files(root):
    roots = ["Info.plist", "README.md", "RELEASE_NOTES.md", "build.sh", "test.sh", "release.sh", ".gitignore", "Sources", "Tests", "Resources", "Vendor/Addons/README.txt", "tools", "docs"]
    excluded_dirs = {".git", ".build", "dist", "downloads", "__pycache__"}
    excluded_suffixes = {".dylib", ".o", ".ttf", ".otf", ".zip", ".dmg", ".app", ".pyc"}
    for name in roots:
        p = root / name
        if not p.exists():
            continue
        for f in ([p] if p.is_file() else sorted(p.rglob("*"))):
            rel = f.relative_to(root)
            if (not f.is_file() or f.is_symlink() or any(part in excluded_dirs for part in rel.parts)
                or f.name == ".DS_Store" or f.suffix.lower() in excluded_suffixes):
                continue
            yield f, rel


def prepare(root=ROOT):
    v = version(root)
    refresh_site(root, v)
    dist = root / "dist"
    dist.mkdir(exist_ok=True)
    name = f"BASSmac-{v}-source.zip"
    dest = dist / name
    # A stable timestamp and file order make repeated prepare runs idempotent.
    with zipfile.ZipFile(dest, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for f, rel in sorted(source_files(root), key=lambda pair: pair[1].as_posix()):
            info = zipfile.ZipInfo(f"BASSmac/{rel.as_posix()}", date_time=(2020, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = (0o100755 if f.suffix == ".sh" else 0o100644) << 16
            z.writestr(info, f.read_bytes(), compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    with zipfile.ZipFile(dest) as z:
        if z.testzip() is not None:
            raise ValueError("Source ZIP integrity check failed")
    downloads = root / "docs/downloads"
    downloads.mkdir(exist_ok=True)
    shutil.copyfile(dest, downloads / name)
    for f in downloads.glob("BASSmac-*-source.zip"):
        if f.name != name and re.fullmatch(r"BASSmac-" + VERSION_RE + r"-source\.zip", f.name):
            f.unlink()
    print(f"Prepared {dest.relative_to(root)} and docs/ for v{v}")
    return dest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["version", "repo", "prepare"])
    parser.add_argument("remote", nargs="?")
    args = parser.parse_args()
    if args.command == "version":
        print(version())
    elif args.command == "repo":
        print(repo_from_remote(args.remote or ""))
    else:
        prepare()


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError) as exc:
        sys.exit(f"Release preparation failed: {exc}")
