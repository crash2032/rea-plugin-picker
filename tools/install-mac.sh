#!/bin/sh
# For development: copies the working copy into REAPER without ReaPack. Run tools/build-mac.sh first.
cd "$(dirname "$0")/.." || exit 1
R="${1:-$HOME/Library/Application Support/REAPER}"
[ -d "$R" ] || { echo "STOP: REAPER folder not found: $R"; exit 1; }
for d in "$R/Scripts"/*/Extensions/PluginPicker; do [ -e "$d/PluginPicker.lua" ] && { echo "STOP: installed with ReaPack. Uninstall it there first: $d"; exit 1; }; done
lib="$R/UserPlugins/reaper_pluginpicker.dylib"; new=prebuilt/mac/reaper_pluginpicker.dylib
[ -f $new ] || { echo "STOP: run tools/build-mac.sh first"; exit 1; }
if ! cmp -s $new "$lib" && pgrep -xq REAPER; then echo "STOP: quit REAPER first"; exit 1; fi
mkdir -p "$R/Scripts/PluginPicker" "$R/UserPlugins" && cp Extensions/PluginPicker/* "$R/Scripts/PluginPicker/" || exit 1
mkdir -p "$R/Data/toolbar_icons" && cp Data/toolbar_icons/* "$R/Data/toolbar_icons/" || exit 1
# replaced as a new file: macOS refuses a signed library that was overwritten in place
if ! cmp -s $new "$lib"; then cp $new "$lib.new" && mv -f "$lib.new" "$lib" || exit 1; fi
echo "INSTALLED"
