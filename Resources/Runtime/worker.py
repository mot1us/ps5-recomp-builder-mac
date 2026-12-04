"""Build one pinned upstream project in a local, offline container."""
import fcntl
import json
import os
from pathlib import Path, PurePosixPath
import shutil
import stat
import struct
import subprocess
import sys
import zipfile
WORK = Path("/work")


def inside(root, value):
    path = (root / value).resolve()
    if not path.is_relative_to(root.resolve()):
        raise ValueError(f"Project path escapes its directory: {value}")
    return path


def unpack_zip(archive, destination):
    # Extract regular files first, and create only internal symlinks after them.
    links = []
    with zipfile.ZipFile(archive) as package:
        for item in package.infolist():
            name = PurePosixPath(item.filename)
            if name.is_absolute() or ".." in name.parts or "\\" in item.filename:
                raise ValueError(f"Invalid archive path: {item.filename}")
            out = inside(destination, name)
            mode = item.external_attr >> 16
            if stat.S_ISLNK(mode):
                links.append((out, package.read(item).decode()))
            elif item.is_dir():
                out.mkdir(parents=True, exist_ok=True)
            else:
                out.parent.mkdir(parents=True, exist_ok=True)
                with package.open(item) as source, out.open("xb") as target:
                    shutil.copyfileobj(source, target, 1024 * 1024)
                out.chmod(0o755 if mode & 0o111 else 0o644)
    for path, target in links:
        if os.path.isabs(target):
            raise ValueError(f"Absolute link in project archive: {path.name}")
        inside(destination, path.parent / target)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.symlink_to(target)


def squash_offset(archive):
    # Type-2 AppImages contain a squashfs filesystem after their ELF runtime.
    # Find a valid superblock without running the ELF or mounting FUSE.
    with archive.open("rb") as file:
        if file.read(11)[:4] != b"\x7fELF":
            raise ValueError("The release is not an ELF AppImage.")
        file.seek(0)
        prefix = file.read(16 * 1024 * 1024)
    pos = prefix.find(b"hsqs")
    while pos >= 0:
        if pos + 96 <= len(prefix):
            major, minor = struct.unpack_from("<HH", prefix, pos + 28)
            used = struct.unpack_from("<Q", prefix, pos + 40)[0]
            if (major, minor) == (4, 0) and 96 <= used <= archive.stat().st_size - pos:
                return pos
        pos = prefix.find(b"hsqs", pos + 1)
    raise ValueError("The AppImage has no supported squashfs filesystem.")


def prepare(recipe, archive):
    ready = WORK / ".release-ready"
    source = WORK / "project"
    if ready.is_file() and ready.read_text() == recipe["sha256"] and source.is_dir():
        return source
    staging = WORK / "unpacking"
    if staging.exists():
        shutil.rmtree(staging)
    staging.mkdir()
    if recipe["format"] == "zip":
        unpack_zip(archive, staging)
    elif recipe["format"] == "appImage":
        offset = squash_offset(archive)
        subprocess.run(["unsquashfs", "-quiet", "-no-progress", "-offset", str(offset),
                        "-dest", str(staging / "squashfs-root"), str(archive)], check=True)
    else:
        raise ValueError("Unknown upstream release format.")
    if source.exists():
        shutil.rmtree(source)
    staging.rename(source)
    ready.write_text(recipe["sha256"])
    return source


def require_regular_tree(path):
    if path.is_symlink():
        raise ValueError(f"Unexpected link in the output: {path.name}")
    if path.is_file():
        return
    if not path.is_dir():
        raise ValueError(f"Missing output: {path.name}")
    for parent, dirs, files in os.walk(path, followlinks=False):
        for name in dirs + files:
            entry = Path(parent) / name
            mode = entry.lstat().st_mode
            if not (stat.S_ISREG(mode) or stat.S_ISDIR(mode)):
                raise ValueError(f"Unexpected file type in the output: {name}")




def main():
    recipe = json.loads(Path("/run/project.json").read_text())
    game = Path(sys.argv[1])
    model = sys.argv[2]
    print("Checking the selected game file", flush=True)
    if not game.is_file() or game.stat().st_size == 0:
        raise ValueError(recipe["inputHint"])
    source = prepare(recipe, Path("/run/upstream"))
    directory = inside(source, recipe["workingDirectory"])
    export = WORK / "output"
    export.mkdir(exist_ok=True)
    args = [s.replace("{input}", str(game)).replace("{output}", str(export)).replace("{model}", model)
            for s in recipe["command"]]
    if args:
        print(f"Running {recipe['name']} {recipe['version']}", flush=True)
        subprocess.run(args, cwd=directory, check=True)
    result = inside(WORK, recipe["artifactPath"])
    require_regular_tree(result)
    if recipe["kind"] == "title":
        title = json.loads((result / "sce_sys" / "param.json").read_text(encoding="utf-8-sig"))
        if title.get("titleId") != recipe["titleID"] or (result / "eboot.bin").stat().st_size == 0:
            raise ValueError("The project did not produce the expected PS5 title.")
    elif not result.is_file() or result.suffix.lower() != ".pkg" or result.stat().st_size == 0:
        raise ValueError("The project did not produce the expected package.")
    for item in recipe.get("requiredFiles", []):
        check = inside(result, item)
        if not check.is_file() or check.stat().st_size == 0:
            raise ValueError(f"The build is missing {item}.")
    # The host copies only this checked output from the stopped container.
    shipment = Path("/shipment")
    shipment.mkdir()
    target = shipment / result.name
    if result.is_dir():
        shutil.copytree(result, target)
    else:
        shutil.copyfile(result, target)
    print(f"Verified {result.name}", flush=True)


if __name__ == "__main__":
    try:
        with (WORK / ".build-lock").open("a") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError as exc:
                raise ValueError("This project is already building from the same game file.") from exc
            main()
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError, zipfile.BadZipFile) as exc:
        print(f"Build stopped: {exc}", file=sys.stderr)
        sys.exit(1)
