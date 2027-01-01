# Plugin Picker guide

Installation is in the [README](../README.md).

On macOS allow REAPER in System Settings → Privacy & Security → Screen Recording, otherwise plugin windows cannot be photographed.

## Use

- **Type** to search, **Enter** adds, **Esc** closes, arrows move
- **Click** adds and closes, **Shift+click** adds and stays
- **Drag** onto a track. An instrument dropped on empty space gets a new track
- **Instruments** go in front of the effects, and the first one on a track sets its input to all MIDI inputs. A MIDI input you chose stays. Settings → Picker can leave the input alone, arm the track, or have REAPER arm it whenever it is selected
- **No track selected**: nothing happens, or the plugin gets a new track. Settings → Picker → Action if no track selected, separate for FX and instruments
- **Right-click**: favorite, put it into one or more categories, update the preview or choose a picture of your own (PNG, JPG), hide
- Pinch, or Ctrl+wheel on Windows and Linux, changes the preview size
- **Font**: Settings → Picker → Appearance → Font → Choose lists the fonts of your system. Default goes back to the usual one
- The **Picker** button next to Add and Remove in an FX window adds to that chain
- A button in a REAPER toolbar: right-click the toolbar → Customize toolbar, add "Plugin Picker: Open", then Change icon → toolbar_plugin_picker
- Or let REAPER's own **Add** button open the picker: Settings → Picker → Picker in FX windows → Replace Add. Option+click (Alt or Ctrl on Windows and Linux) still opens REAPER's browser
- FX buttons and empty slots of the track panels and the mixer can open the picker too: Settings → Picker → Picker for FX buttons and empty slots. The plugin goes to the track you clicked, and into that slot with REAPER's option "Allow empty slots in TCP/MCP FX lists". While REAPER's FX browser is open, or with Option (Alt or Ctrl on Windows and Linux) held, REAPER answers the click as usual

## Categories

Categories are the ones REAPER has for your plugins. Instruments share one category until you give them more, see below. Plugins without a category are under Other.

- **Choose what to show**: Settings → FX Categories → Show → Only selected, then switch categories on and off. All still shows every plugin. A new category or folder is shown until you switch it off
- **First category**: Settings → Picker → Open with is the category the picker opens with, and Esc goes back to it. Show All switches off All, search still finds every plugin
- **Instruments**: Settings → Instrument Categories → Categories for instruments shows synths, samplers, drums and the other categories REAPER has for your instruments in place of Instruments. Instruments without a category are under Other. Choose there which ones to show. **Manage** opens the window below with instruments only
- **User folders**: Settings → FX Categories → Include User Folders shows the folders of REAPER's FX browser as categories, smart folders too. Turn off Include REAPER Categories to have only your folders, plugins outside of them are under Other. Plugins you put into a folder yourself are shown even when their format or Built-in plugins is off. **Show Folders** at the bottom right of the picker switches between the two at any time, Settings can hide it. Folders themselves are edited in REAPER's FX browser, FX chains in them are not shown They come before the categories, in the order they have in REAPER. **Folder color** gives their names a color of their own
- **Manage categories**: Settings → FX Categories → Manage, or Extensions → Plugin Picker → Manage categories. Left the categories, in the middle the plugins of the selected one, right all plugins with a search field
  - Drag plugins from the right into the middle, or onto any category. Drag them out of the middle to remove or move them
  - Drag a category up or down to change its place in the picker and on Stream Deck. **Sort By** puts them back in the order of the alphabet, A to Z or Z to A. REAPER's FX browser keeps its own order
  - Hold Cmd (Ctrl on Windows and Linux) or Shift to select several
  - **Show in Picker** above the plugins switches the selected category on or off in the picker. Instruments is always there until instruments have categories of their own
  - Right-click a category to rename or delete it, or to make a new one. Right-click plugins to add, move or remove them
  - **Save** changes REAPER's own categories, so its FX browser shows them too. **Cancel** changes nothing

The first version of REAPER's category file is kept as `Data/PluginPicker/reaper-fxtags-first.ini`, the one before the last save as `reaper-fxtags-backup.ini`.

A plugin can be in several categories: drag it from the right column into each of them. A right-click on a plugin in the picker → Category does the same with check marks, for the picker only.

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
