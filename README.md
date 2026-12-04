# PS5 Recomp Builder for Mac

Choose a PS5 port, give it your own copy of the matching game, and save a folder you can take to your console. The app runs on Apple silicon and Intel Macs. Each port supplies its own recompiler or prebuilt title.

**[Download the Mac app](https://github.com/mot1us/ps5-recomp-builder-mac/releases/latest)** · [Project definitions](docs/PROJECTS.md) · [Changelog](CHANGELOG.md)

![PS5 Recomp Builder showing the Longshot Oberon project](docs/window.png)

## Build a game

1. Unzip the release and move **PS5 Recomp Builder** into Applications. The app requires macOS 13 or later. Version 0.1.0 uses an ad-hoc signature and has no Apple notarization. If macOS asks about the download, follow [Apple’s guide to opening downloaded apps](https://support.apple.com/en-us/102445).
2. Pick a project in the sidebar. For either Longshot builder, install [Docker Desktop for Mac](https://docs.docker.com/desktop/setup/install/mac-install/) and complete its first launch. The app starts Docker, provisions the Linux tools, and runs the compiler locally. The Rush 2 release can be prepared directly on macOS.
3. Choose or drop your game file. Pick a destination with room for the game and title. For a USB transfer, choose an ordinary exFAT data drive that your homebrew file manager can open. The Ocarina of Time file exceeds FAT32’s single-file size limit.
4. Click **Build for PS5** or **Prepare for PS5**. Use **Show in Finder** to open the result and **Install steps** to see where it belongs. The same instructions are saved in `Install.txt`.

The first build downloads the chosen release and checks its SHA-256. Compilation runs in a local Linux container with networking disabled and the game mounted read-only. After the build, the app puts the required game data in the transfer folder. Keep that folder for your own use. Repeated builds create separate output folders.

Allow room for the compiler as well as your export. Oberon’s authors specify about 8 GB of memory and 10 GB of build space. The alternate Longshot builder calls for about 10 GB of free memory. On a Mac these figures apply to Docker’s Linux VM. First builds can take longer on Apple silicon because the supplied compiler is an Intel Linux executable. [Oberon requirements](https://github.com/rimidalv333/longshot-oberon#what-you-need) · [Longshot PS5 requirements](https://github.com/heydemoura/PS5_Longshot/tree/v0.1.3#what-you-need)

## Included projects

| Upstream project | Game input | What the app produces |
| --- | --- | --- |
| [Longshot Oberon 3.0.0](https://github.com/rimidalv333/longshot-oberon/releases/tag/v3.0.0) | Ocarina of Time for Switch 2, update 1.1.1, `.nup` | Compiles `PPSA93339` for the base PS5 or Slim, generates PS5 button artwork, and places `oot.nup` beside `eboot.bin`. |
| [Longshot PS5 0.1.3](https://github.com/heydemoura/PS5_Longshot/releases/tag/v0.1.3) | The same Switch 2 game and update | Runs the upstream compiler for the chosen PS5 model. Prepares `PPSA99025` and the separate `eglantineps5/roms/oot.nup` data path used by this release. |
| [Rush 2 Recompiled 00.003.000](https://github.com/Marice/rush2-ps5/releases/tag/v00.003.000) | Rush 2: Extreme Racing USA, US Nintendo 64 release, `.z64`, `.v64`, or `.n64` | Pairs the upstream PS5 executable in `PPSA69423` with your matching ROM. The game imports the ROM on first launch. |

For **Oberon**, open the transfer folder on a USB drive with your PS5’s homebrew file manager. Copy the entire `homebrew/PPSA93339` directory into `/data/homebrew/`. Open **Longshot Oberon** from your existing homebrew launcher. The first launch builds a shader cache and closes when it finishes. Upstream reports about 1½ hours and 6.8 GB on a PS5 Slim. Launch it again to play. The native PS5 executable reads assets from `oot.nup` at runtime. [Upstream installation and first launch](https://github.com/rimidalv333/longshot-oberon#install-and-play)

## Add another port

Click **Add Project…** and enter a supported GitHub repository, a repository that publishes a `ps5-recomp.json` definition, or choose a local definition file. A definition names a specific upstream release, supported game revision and output layout. An additional game needs its own PS5 port. [Write a project definition](docs/PROJECTS.md)

## Build the Mac app from source

Use Xcode 16 or newer, the macOS SDK, and the command-line tools on a Mac.

```sh
bash scripts/package.sh
python3 Tests/check.py
```

The universal app is in `.build/PS5 Recomp Builder.app` and the distributable ZIP is in `dist/` alongside its SHA-256. Run `python3 Tests/check.py --docker` to exercise the Linux compilation and export path using generated fixtures.

The executable also accepts `--list-projects` and a command-line build using the same engine as the window.

```sh
".build/PS5 Recomp Builder.app/Contents/MacOS/RecompBuilder" \
  --build longshot-oberon "/path/to/my-game.nup" "/Volumes/TRANSFER"
```

## Credits and support

rimidalv333 maintains Longshot Oberon. heydemoura maintains the separate Longshot PS5 port. Both build on MagicBeanDev and contributors’ work on Longshot. Marice maintains the PS5 port of bryantmh’s Rush 2 Recompiled. Their releases and licenses are linked above. [Longshot](https://git.magicbean.dev/MagicBeanDev/Longshot) · [Rush 2 Recompiled](https://github.com/bryantmh/rush2recompiled)

The Mac app and its build integration are maintained by mot1us under the [MIT license](LICENSE). The bundled Barlow Semi Condensed font is distributed under the [SIL Open Font License](Resources/Fonts/OFL.txt).

[Support this Mac app on Ko-fi](https://ko-fi.com/mot1us)
