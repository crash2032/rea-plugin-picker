# Changelog

## 1.10.2

- Windows: REAPER's FX browser no longer flashes up before the picker opens from an FX button or an empty slot

## 1.10.1

- Windows: the next plugin lights up and grows at once, not only after the one before it has become small again. The mouse wheel scrolls evenly. Both had to wait while the picker was drawing on large or fast screens

## 1.10.0

- FX buttons and empty slots of the track panels and the mixer can open the picker in place of REAPER's FX browser: Settings → Picker → Picker for FX buttons and empty slots. Off by default. The plugin goes to the track you clicked, selected or not, and into that slot when REAPER allows empty slots

## 1.9.1

- The picker opens at once with the last list. Changes to your plugins follow a moment later
- Windows and Linux: the mouse wheel scrolls further and faster, a plugin lights up right after scrolling, and its preview grows about twice as fast
- Your folders keep the order they have in REAPER and come before the categories
- A folder called "Instruments" is no longer mixed up with the category of that name, which is called All Instruments then
- Settings → FX Categories → Folder color: the names of your folders in the picker can have a color of their own

## 1.9.0

- Your own order of the categories, for effects and instruments: in Manage, hold a category and drag it to another place. The picker and Stream Deck follow
- Sort By next to + puts the categories back in the order of the alphabet, from A to Z or from Z to A

## 1.8.1

- Tidier Settings: only the settings themselves, explanations show when the mouse rests on one. What opens and closes the picker is in one place, Manage is above the long lists, Previews begins with Capture

## 1.8.0

- With "Categories for instruments" on, the picker shows them in place of Instruments. Instruments without a category are under Other, Settings → Instrument Categories → Only selected can hide it
- Settings → Plugins: VST3i and VSTi are switched separately from VST3 and VST2. After the update they are set like VST3 and VST2 were
- Settings → Picker → Categories: choose the category the picker opens with, for example Favorites or Recent, and switch All off if you do not need it. Search still finds every plugin
- Very tall fonts are no longer cut off in the windows

## 1.7.0

- Choose the font of the picker and of its windows from the fonts of your system: Settings → Picker → Appearance → Font. Default is the one it had so far

## 1.6.2

- A plugin can be in several categories with a right-click in the picker: Category now has a check mark for each of them, a click puts the plugin in or takes it out
- An icon for a button in REAPER's toolbars, by Rutgerus. Right-click a toolbar → Customize toolbar, add "Plugin Picker: Open", then Change icon → toolbar_plugin_picker

## 1.6.1

- Settings: Categories is now FX Categories, Instruments is Instrument Categories

## 1.6.0

- Categories for instruments: Settings → Instruments. Synths, samplers, drums and whatever else REAPER has for your instruments get their own places next to Instruments, which still shows all of them. Off by default, effects stay as they are
- Choose there which of them to show, and Manage puts instruments into categories without the effects in between

## 1.5.5

- Settings → Picker → Track input for instruments: "All MIDI inputs, armed when selected" turns on REAPER's automatic record-arm for the track, with monitoring
- A track with REAPER's automatic record-arm already on gets the MIDI input and stays armed too

## 1.5.4

- Settings → Picker → Action if no track selected: separate for FX and instruments
- Stream Deck: a bridged plugin added with a key gets its preview too

## 1.5.3

- An instrument added to a track sets its input to all MIDI inputs, so you can play it at once. Settings → Picker → Track input for instruments: leave the input as it is, or also arm the track

## 1.5.2

- Previews of bridged plugins on macOS too, such as Intel plugins on Apple silicon. On Windows their windows are found more reliably
- A button at the bottom right of the picker switches between your folders and REAPER's categories. It is there when you have folders, Settings → Categories turns it off

## 1.5.1

- Linux: installing with ReaPack no longer ends with "Checksum mismatch"
- Windows: previews of 32-bit and bridged plugins, also when their window is not embedded in REAPER
- VST2 plugins that REAPER does not find by the name in its list are found by other names
- Choose Picture: right-click a plugin to use a picture of your own as its preview

## 1.5.0

- Settings → Categories → Include User Folders: the folders you made in REAPER's FX browser are categories in the picker and on Stream Deck, smart folders too. REAPER's own categories can be left out

## 1.4.1

- Manage categories: "Show in Picker" for every category

## 1.4.0

- REAPER starts without waiting for Plugin Picker: the plugin list is read when the picker is opened, not at the start. The picker shows the last list at once and updates it
- Windows: checking the plugin files no longer opens them, which made virus scanners read every plugin on the first run
- Manage categories: put plugins into REAPER's own categories by dragging, rename, add and delete categories. Applies to all of REAPER
- Settings → Categories: choose which categories the picker and Stream Deck show
- Settings, Scan and Manage categories look like the settings of macOS, Windows or Linux

## 1.3.0

- Windows, Linux: drawing is about three times faster, more on computers with many cores. Opening, scrolling and category changes are smoother, above all in large windows
- Windows, Linux: the mouse wheel answers faster
- Settings: "Clear previews" deletes all pictures. Favorites, categories and hidden plugins stay
- Windows, Linux: a plugin that is slow to load is no longer captured as an empty white window

## 1.2.0

- Stream Deck: choose the plugins in a category key yourself and drag them into order (Contents: My own list). Works on the category key and inside the open folder
- Stream Deck: a key deleted from the folder no longer leaves a gap
- FX windows: new setting. Add a Picker button, let REAPER's Add button open Plugin Picker, or neither
- To update the Stream Deck plugin press "Update the Stream Deck plugin" in Settings

## 1.1.1

- Less work in the background: REAPER looks for Stream Deck key presses only when the Stream Deck plugin is installed

## 1.1.0

- Stream Deck plugin: a key for one plugin, or for a whole category that opens like a folder, with the plugins' pictures. Install it from Settings
- Windows, Linux: previews can be captured. REAPER refused the capture function ("unknown type HWND")
- Windows, Linux: Settings and Scan open in the right size on scaled displays
- An error in the scan script no longer marks the plugin as crashed
- "Retry skipped" also retries plugins marked as crashed

## 1.0.2

- Categories are now exactly the ones REAPER has for your plugins. Only All and Instruments are fixed
- "Hide mono versions" works for plugins of any maker
- Previews, favorites and categories you set in the picker are kept

## 1.0.1

Better categories.
- The general category a plugin brings along (Distortion, EQ, Dynamics) no longer overrides the built-in list, so amp simulators, channel strips and tape plugins land where they belong
- A precise category set in REAPER, such as De-Esser, now wins over a guess from the plugin name

## 1.0.0

First public release.
- Plugins as pictures over the dimmed REAPER window, sorted into categories automatically
- Search as you type, favorites, recently used, drag onto a track
- "Picker" button in FX windows
- macOS (Apple Silicon and Intel), Windows, Linux
