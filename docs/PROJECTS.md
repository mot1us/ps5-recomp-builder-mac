# Add a PS5 project

Use an existing PS5 port that accepts a documented game revision and has a published builder or a ready-to-assemble title. The complete definitions in [Resources/projects.json](../Resources/projects.json) are working examples of all three included projects.

To try a definition, save one JSON object to a file and choose it from **Add Project…**. To publish a definition alongside your own GitHub project, put that object in `ps5-recomp.json` at the repository root on the default branch. Users can then add it by repository URL. The release repository in the definition must match the repository they enter.

| Fields | Values |
| --- | --- |
| `id`, `name`, `game` | A unique lowercase ID using letters, digits and hyphens, the project name, and the game name. Projects with the same game name appear together. |
| `repository`, `version`, `tag`, `asset`, `sha256` | GitHub `owner/repository`, displayed version, exact release tag, asset filename, lowercase SHA-256 of that asset. Pin an individual release. |
| `format`, `workingDirectory` | `zip` or `appImage`, and the directory containing the build entry point after extraction. Use `.` at the archive root or `squashfs-root` for an AppImage. The first release supports type-2 x86-64 AppImages. |
| `extensions`, `inputHint` | Accepted lowercase extensions and a short description of the exact game and revision. |
| `nupTitle`, `nupVersion` | Optional pair for checking the title ID and numeric update in a Switch 2 NUP table. |
| `n64SHA1` | Optional reference SHA-1 of the big-endian N64 ROM. The app normalizes byte order for validation and copies the original file for the port. |
| `command` | Array of arguments starting with the executable. The builder substitutes `{input}`, `{output}` and `{model}` in each argument. The model is `base` or `pro`. An empty array selects a prepared release. |
| `artifactPath`, `kind` | Path beginning with `output/` for a new build or `project/` inside the extracted release. A `title` is a folder named for its title ID. A `package` is an upstream-produced `.pkg`. |
| `titleID`, `requiredFiles` | For a title, the ID must match the folder and `sce_sys/param.json`. The folder must contain an `eboot.bin`. List any additional required, nonempty files relative to the title folder. |
| `mediaDestination` | Optional path relative to the transfer folder where the original game must be placed. Use `{ext}` for the lowercase extension. For titles the executable is saved under `homebrew/<titleID>/`. |
| `detail`, `install` | A short description of what the port does and complete installation instructions for this release. Include all console destinations and first-launch steps. |

The app takes downloads from the specified GitHub release and verifies the digest before extraction. A prepared ZIP is assembled directly on macOS. A compilation runs the upstream command in a local, offline amd64 Linux container. Enclose each argument in a separate JSON string so paths containing spaces are passed intact. Bundle required dependencies upstream.

Compile output and intermediates persist in a Docker volume specific to the game contents, complete definition and console model. Upstream can reuse completed compilation steps. Only the declared artifact and optional game file enter the transfer folder. A new build gets its own folder even when a prior result exists.

Exercise a new definition with your own game before sharing it. Verify the exported title ID, the placement of game data, and the console’s first-launch behavior. Share the definition and upstream release link. Keep your personal build local.
