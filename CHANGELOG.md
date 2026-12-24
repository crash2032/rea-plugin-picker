# Changelog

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
