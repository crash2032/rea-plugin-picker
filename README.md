# Plugin Picker for REAPER

Browse your plugins by their looks. Every plugin floats above it as a picture, one click adds it to the selected track.

[![Watch the video. Plugin Picker over the REAPER window: plugins as pictures, one enlarged under the cursor, categories below](docs/video.png)](https://youtu.be/87adfp_JW3U)

[Watch the short video on YouTube](https://youtu.be/87adfp_JW3U)

[Reaper Forum](https://forum.cockos.com/showthread.php?t=313692)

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
| Windows 10 or newer (In Test) | 64-bit |
| Linux with X11 or XWayland (In Test) | x86_64, aarch64 |

## Use

- **Type** to search, **Enter** adds, **Esc** closes, arrows move
- **Click** adds and closes, **Shift+click** adds and stays
- **Drag** onto a track. An instrument dropped on empty space gets a new track
- **Instruments** go in front of the effects, and the first one on a track sets its input to all MIDI inputs. A MIDI input you chose stays. Settings → Picker can leave the input alone, arm the track, or have REAPER arm it whenever it is selected
- **No track selected**: nothing happens, or the plugin gets a new track. Settings → Picker → Action if no track selected, separate for FX and instruments
- **Right-click**: favorite, change the category, update the preview or choose a picture of your own (PNG, JPG), hide
- Pinch, or Ctrl+wheel on Windows and Linux, changes the thumbnail size
- The **Picker** button next to Add and Remove in an FX window adds to that chain
- Or let REAPER's own **Add** button open the picker: Settings → Plugin Picker in FX windows → Replace Add. Option+click (Alt or Ctrl on Windows and Linux) still opens REAPER's browser

## Categories

Categories are the ones REAPER has for your plugins. Instruments share one category, plugins without a category are under Other.

- **Choose what to show**: Settings → Categories → Show → Only selected, then switch categories on and off. All still shows every plugin
- **User folders**: Settings → Categories → Include User Folders shows the folders of REAPER's FX browser as categories, smart folders too. Turn off Include REAPER categories to have only your folders. **Show Folders** at the bottom right of the picker switches between the two at any time, Settings can hide it. Folders themselves are edited in REAPER's FX browser, FX chains in them are not shown
- **Manage categories**: Settings → Categories → Manage, or Extensions → Plugin Picker → Manage categories. Left the categories, in the middle the plugins of the selected one, right all plugins with a search field
  - Drag plugins from the right into the middle, or onto any category. Drag them out of the middle to remove or move them
  - Hold Cmd (Ctrl on Windows and Linux) or Shift to select several
  - **Show in Picker** above the plugins switches the selected category on or off in the picker. All and Instruments are always there
  - Right-click a category to rename or delete it, or to make a new one. Right-click plugins to add, move or remove them
  - **Save** changes REAPER's own categories, so its FX browser shows them too. **Cancel** changes nothing

The first version of REAPER's category file is kept as `Data/PluginPicker/reaper-fxtags-first.ini`, the one before the last save as `reaper-fxtags-backup.ini`.

A right-click on a plugin in the picker changes its category there only.

## Stream Deck

Extensions → Plugin Picker → Settings → **Install the Stream Deck plugin**. It needs the Stream Deck app 7.1 or newer on macOS or Windows. In the Stream Deck app, drag an action onto a key:

- **Plugin** adds one plugin to the selected track. The key shows the plugin's own picture
- **Category** opens the plugins of a REAPER category like a folder, with a key to go back. Any plugin can lend it its picture

To choose what is in a folder, set **Contents** of the category key to **My own list**. Tick the plugins you want, from any category, and drag them into order. The same editor opens when you select a key inside the open folder.

The first time you open a category, the Stream Deck app asks to install a profile. Allow it: that profile is the folder. Categories open on Stream Deck, Mini, XL, +, + XL and Neo. On Neo and other small devices, long categories are split into pages, favorites first.

New plugins, pictures and categories reach the keys when you open the picker, Settings or Manage categories. REAPER has to be running to add a plugin.

## Settings

Extensions → Plugin Picker → Settings. Previews, favorites and your category changes are kept in `Data/PluginPicker` inside the REAPER resource folder.

The picker does not touch REAPER's plugin list while REAPER starts. The first opening after a start shows the list of the last session at once and updates it a moment later. On the very first run REAPER reads all plugins, which can take a while with a large collection.

If a plugin cannot be captured, right-click it in the picker → Choose Picture. Pictures you chose stay when you recapture all previews. Bridged plugins (Intel plugins on Apple silicon, 32-bit plugins) are captured on macOS and Windows although their window does not belong to REAPER.

ReaPack says "Checksum mismatch" with nothing after "Actual:" on Linux: update to 1.5.1 (Extensions → ReaPack → Synchronize packages). ReaPack 1.2.6 cannot calculate checksums with OpenSSL 3, the files themselves were fine.

If a plugin takes REAPER down while it is being scanned, the next scan leaves it out and goes on.

## Develop

| Path | What it is |
| --- | --- |
| `Extensions/PluginPicker/` | Lua scripts: plugin list, categories, inserting, settings, scan |
| `Extensions/PluginPicker/ui.lua` | Look of the windows on macOS, Windows and Linux. `tools/icons.py` draws the icons |
| `src/reaper_pluginpicker.cpp` | Extension: actions, menu, functions for the scripts |
| `src/picker_view.mm` | The overlay on macOS (Core Animation) |
| `src/picker_view_lice.cpp` | The overlay on Windows and Linux (LICE) |
| `tools/build-mac.sh`, `tools/build-linux-windows.sh` | Build into `prebuilt/mac/` and `dist/` |
| `tools/install-mac.sh` | Copy a working copy into REAPER |
| `streamdeck/` | The Stream Deck plugin. `python3 tools/build-streamdeck.py` packs it for the settings window |
| `tools/index.py` | Writes `index.xml` |
| `tests/test_picker.py` | Runs the scripts without REAPER (`pip install lupa cairocffi`) |
| `tests/test_streamdeck.py` | Runs the Stream Deck plugin without the Stream Deck app (Node 22 or newer) |
| `tests/host/` | Runs the Windows and Linux extension in a stand-in for REAPER |

## License

MIT, see [LICENSE](LICENSE). Third-party code: [THIRD_PARTY.md](THIRD_PARTY.md). The Abyss Sound Studio name and logo are not covered by the license.
