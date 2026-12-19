#!/usr/bin/env python3
"""Exercise the packaged app's build engine using private, generated fixtures."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import zipfile


ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / ".build/PS5 Recomp Builder.app/Contents/MacOS/RecompBuilder"


def check_oberon_export(directory, project, nup, build, cache, docker, upstream):
    title_id = project["titleID"]
    fonts = {f"fonts/NotoSans{region}-Regular.otf": b"font fixture" for region in ("JP", "KR", "SC", "TC")}
    fonts["fonts/OFL-LICENSE.txt"] = b"license fixture"
    assert fonts.keys() <= set(project["requiredFiles"])
    if upstream:
        digest = hashlib.sha256()
        with upstream.open("rb") as src:
            for chunk in iter(lambda: src.read(4 * 1024 * 1024), b""):
                digest.update(chunk)
        assert digest.hexdigest() == project["sha256"], "Unexpected Oberon release checksum"
        with zipfile.ZipFile(upstream) as kit:
            root = project["workingDirectory"] + "/title/"
            shipped = {p[len(root):] for p in kit.namelist() if p.startswith(root + "fonts/") and not p.endswith("/")}
            assert set(fonts) == shipped
            fonts = {name: kit.read(root + name) for name in fonts}

    files = dict.fromkeys(project["requiredFiles"], b"export fixture")
    files.update(fonts)
    files["eboot.bin"] = bytes.fromhex("4f153d1d") + b"synthetic executable fixture"
    files["sce_sys/param.json"] = json.dumps({"titleId": title_id}).encode()

    def export(entries, error=None):
        archive = directory / "oberon-fixture.zip"
        with zipfile.ZipFile(archive, "w") as z:
            for name, contents in entries.items():
                z.writestr(title_id + "/" + name, contents)
            # Stand in for the compiler while exercising the shipped working directory and arguments.
            script = f'set -eu\ntest -s "$1"\ntest "$2" = "--out"\ncp -R "../{title_id}" "$3/"\n'
            z.writestr(project["workingDirectory"] + "/build.sh", script)
        recipe = dict(project, sha256=cache(archive))
        if not docker:
            recipe.update(command=[], artifactPath="project/" + title_id)
        return build(recipe, nup, error=error)

    result = export(files)
    title = result / "homebrew" / title_id
    for name, expected in fonts.items():
        assert expected and (title / name).read_bytes() == expected
    assert (title / "oot.nup").read_bytes() == nup.read_bytes()
    guide = (result / "Install.txt").read_text()
    assert all(name in guide for name in ("fonts/", "prompts/", "user/save/", "cache/", "longshot_env.txt"))
    no_license = files.copy()
    no_license.pop("fonts/OFL-LICENSE.txt")
    export(no_license, error="OFL-LICENSE.txt")
    empty_font = files.copy()
    empty_font["fonts/NotoSansJP-Regular.otf"] = b""
    export(empty_font, error="NotoSansJP-Regular.otf")


def check(directory, docker, rush_archive, oberon_archive):
    state = directory / 'state, with "quotes"'
    downloads = state / "Cache/Downloads"
    downloads.mkdir(parents=True)
    output = directory / "Transfer drive"
    output.mkdir()
    env = dict(os.environ, RECOMP_BUILDER_DATA=str(state))

    def run(*args, error=None):
        proc = subprocess.run([str(CLI), *map(str, args)], env=env, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        if error is None:
            assert proc.returncode == 0, proc.stdout
        else:
            assert proc.returncode and error in proc.stdout, proc.stdout
        return proc.stdout.rstrip().splitlines()

    def build(recipe, game, error=None):
        definition = directory / "test-project.json"
        definition.write_text(json.dumps(recipe))
        lines = run("--build", definition, game, output, error=error)
        if error is None:
            result = Path(lines[-1])
            assert result.parent == output and (result / "Install.txt").is_file()
            return result

    def cache(path):
        data = path.read_bytes()
        digest = hashlib.sha256(data).hexdigest()
        (downloads / digest).write_bytes(data)
        return digest

    version = run("--version")[0]
    assert version == subprocess.check_output(["/usr/libexec/PlistBuddy", "-c", "Print CFBundleShortVersionString",
                                               str(ROOT / "Resources/Info.plist")], text=True).strip()
    catalog = {p["id"]: p for p in json.loads((ROOT / "Resources/projects.json").read_text())}
    listed = [line.split("\t") for line in run("--list-projects")]
    assert {p[0]: p[2] for p in listed} == {p["id"]: p["version"] for p in catalog.values()}
    archive = directory / "fixtures.zip"
    with zipfile.ZipFile(archive, "w") as z:
        z.writestr("PPSATEST1/eboot.bin", bytes.fromhex("4f153d1d") + b"synthetic test data")
        z.writestr("PPSATEST1/sce_sys/param.json", json.dumps({"titleId": "PPSATEST1"}))
        z.writestr("test.pkg", b"\x7fFIHfixture package output")
        z.writestr("invalid.pkg", b"wrong file type")
        z.writestr("compile.sh", 'set -eu\nprintf "\\177FIH" > "$2/test.pkg"\ncat "$1" >> "$2/test.pkg"\n')

    recipe = dict(catalog["rush2"], id="test-title", name="Test title", titleID="PPSATEST1",
                  sha256=cache(archive), artifactPath="project/PPSATEST1",
                  mediaDestination="homebrew/PPSATEST1/fixture.{ext}")
    canonical = bytes.fromhex("80371240") + bytes(range(248))
    recipe["n64SHA1"] = hashlib.sha1(canonical).hexdigest()
    little = b"".join(canonical[i:i+4][::-1] for i in range(0, len(canonical), 4))
    swapped = b"".join(canonical[i:i+2][::-1] for i in range(0, len(canonical), 2))
    results = []
    for ext, raw in (("z64", canonical), ("N64", little), ("v64", swapped)):
        game = directory / ('My game, "personal" [USA].' + ext)
        game.write_bytes(raw)
        result = build(recipe, game)
        assert (result / f"homebrew/PPSATEST1/fixture.{ext.lower()}").read_bytes() == raw
        assert game.read_bytes() == raw
        results.append(result)
    assert len(set(results)) == 3 and all(result.exists() for result in results)
    run("--build", "rush2", game, output, error="does not match")
    build(dict(recipe, artifactPath="../other"), game, error="invalid release")
    build(dict(recipe, requiredFiles=["missing-file"]), game, error="missing-file")

    nup = directory / "sample.nup"
    header = bytearray(176)
    header[:4], header[128:132] = b"NUP\x01", b"TOC\x01"
    header[132:136] = (1).to_bytes(4, "little")
    record = bytearray(64)
    record[:8] = int(catalog["longshot-oberon"]["nupTitle"], 16).to_bytes(8, "little")
    nup.write_bytes(header + record)
    run("--build", "longshot-oberon", nup, output, error="update 1.1.1")
    record[20:24] = catalog["longshot-oberon"]["nupVersion"].to_bytes(4, "little")
    nup.write_bytes(header + record)
    check_oberon_export(directory, catalog["longshot-oberon"], nup, build, cache, docker, oberon_archive)
    package = dict(recipe, id="test-package", kind="package", artifactPath="project/test.pkg",
                   extensions=["nup"], nupTitle=catalog["longshot-oberon"]["nupTitle"],
                   nupVersion=catalog["longshot-oberon"]["nupVersion"])
    for key in ("n64SHA1", "mediaDestination", "titleID"):
        package.pop(key)
    assert (build(package, nup) / "test.pkg").read_bytes() == b"\x7fFIHfixture package output"
    build(dict(package, artifactPath="project/invalid.pkg"), nup, error="package header")
    if docker:
        compiled = dict(package, artifactPath="output/test.pkg", command=["sh", "compile.sh", "{input}", "{output}"])
        assert (build(compiled, nup) / "test.pkg").read_bytes() == b"\x7fFIH" + nup.read_bytes()
    if rush_archive:
        release = dict(catalog["rush2"], n64SHA1=recipe["n64SHA1"])
        assert cache(rush_archive) == release["sha256"]
        result = build(release, game)
        title = result / "homebrew/PPSA69423"
        assert (title / "rush2-input.v64").read_bytes() == swapped
        assert (title / "eboot.bin").read_bytes()[:4] == bytes.fromhex("4f153d1d")
    assert not list(output.glob(".recomp-*"))
    print("Passed package version, catalog, input revisions, byte orders, export layout, failures and repeated builds.")
    print("Passed Oberon font export, missing license and empty font checks, and upgrade instructions.")
    if docker:
        print("Passed the local Linux build and stopped-container export.")
    if rush_archive:
        print("Passed real Rush 2 release layout with generated test media.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--docker", action="store_true", help="run the fixture compiler with local Docker Desktop")
    parser.add_argument("--rush-archive", type=Path, help="also test the pinned upstream Rush 2 ZIP layout")
    parser.add_argument("--oberon-archive", type=Path, help="use the pinned release's menu fonts in the synthetic export")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir=ROOT / ".build", prefix="checks-") as temp:
        check(Path(temp), args.docker, args.rush_archive, args.oberon_archive)
