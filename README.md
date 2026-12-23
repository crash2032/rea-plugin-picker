# Plugin Picker for REAPER

Browse your plugins by their looks, the way FL Studio does it. The editor dims, every plugin floats above it as a picture, one click adds it to the selected track.

![Plugin Picker over the REAPER window: plugins as pictures, one enlarged under the cursor, categories below](docs/screenshot.png)

By [Abyss Sound Studio](https://abyss-prod.com/).

## Install

1. Install [ReaPack](https://reapack.com/) if you do not have it.
2. In REAPER: Extensions → ReaPack → Import repositories, paste

       https://github.com/crash2032/rea-plugin-picker/raw/main/index.xml

3. Extensions → ReaPack → Browse packages, find **Plugin Picker**, install, restart REAPER.
4. Extensions → Plugin Picker → **Scan new plugins** opens each plugin once and takes its picture.
5. Actions → Show action list → search "Plugin Picker: Open" → Add a shortcut.

On macOS allow REAPER in System Settings → Privacy & Security → Screen Recording, otherwise plugin windows cannot be photographed.

| System | Version |
| --- | --- |
| macOS 11 or newer | Apple Silicon and Intel |
| Windows 10 or newer | 64-bit |
| Linux with X11 or XWayland | x86_64, aarch64 |

## Use

- **Type** to search, **Enter** adds, **Esc** closes, arrows move
- **Click** adds and closes, **Shift+click** adds and stays
- **Drag** onto a track. An instrument dropped on empty space gets a new track
- **Right-click**: favorite, change the category, update the preview, hide
- Pinch, or Ctrl+wheel on Windows and Linux, changes the thumbnail size
- The **Picker** button next to Add and Remove in an FX window adds to that chain

Settings: Extensions → Plugin Picker → Settings. Previews, favorites and your category changes are kept in `Data/PluginPicker` inside the REAPER resource folder.

If a plugin takes REAPER down while it is being scanned, the next scan leaves it out and goes on.

## Release a new version

1. Add an entry to the top of `CHANGELOG.md`, for example `## 1.1.0`, and commit.
2. On a Mac run `sh tools/release.sh`

The script builds the macOS file, sets the tag and pushes. GitHub builds Windows and Linux, publishes the files and updates `index.xml`. ReaPack users get the update with Synchronize packages.

## Develop

| Path | What it is |
| --- | --- |
| `Extensions/PluginPicker/` | Lua scripts: plugin list, categories, inserting, settings, scan |
| `src/reaper_pluginpicker.cpp` | Extension: actions, menu, functions for the scripts |
| `src/picker_view.mm` | The overlay on macOS (Core Animation) |
| `src/picker_view_lice.cpp` | The overlay on Windows and Linux (LICE) |
| `tools/build-mac.sh`, `tools/build-linux-windows.sh` | Build into `prebuilt/mac/` and `dist/` |
| `tools/install-mac.sh` | Copy a working copy into REAPER |
| `tools/index.py` | Writes `index.xml` |
| `tests/test_picker.py` | Runs the scripts without REAPER (`pip install lupa cairocffi`) |
| `tests/host/` | Runs the Windows and Linux extension in a stand-in for REAPER |

Wrong category for a plugin? Add it to `Extensions/PluginPicker/knowledge.lua` and open a pull request.

## License

MIT, see [LICENSE](LICENSE). Third-party code: [THIRD_PARTY.md](THIRD_PARTY.md). The Abyss Sound Studio name and logo are not covered by the license.
