#!/bin/sh
# Builds prebuilt/mac/reaper_pluginpicker.dylib for Apple Silicon and Intel. Needs git and Xcode (or its command line tools).
set -e
cd "$(dirname "$0")/.."
D=.deps; O=prebuilt/mac; mkdir -p $D $O
[ -d $D/reaper-sdk ] || git clone -q --depth 1 https://github.com/justinfrankel/reaper-sdk $D/reaper-sdk
[ -d $D/WDL ] || git clone -q --depth 1 https://github.com/justinfrankel/WDL $D/WDL
[ -e $D/reaper-sdk/WDL ] || ln -s ../WDL/WDL $D/reaper-sdk/WDL
A="-arch arm64 -arch x86_64 -mmacosx-version-min=11.0"
F="$A -O2 -fvisibility=hidden -std=c++17"
clang++ $F -fno-exceptions -fno-rtti -I$D/reaper-sdk/sdk -c src/reaper_pluginpicker.cpp -o $D/ext.o
clang++ $F -fobjc-arc -Wall -c src/picker_view.mm -o $D/view.o
clang++ $A -dynamiclib $D/ext.o $D/view.o -framework Cocoa -framework QuartzCore -framework ImageIO -o $D/new.dylib
codesign -s - -f $D/new.dylib 2>/dev/null || true
mv -f $D/new.dylib $O/reaper_pluginpicker.dylib
# lets GitHub notice when the sources were changed and this file was not rebuilt
cat src/picker_view.h src/picker_view.mm src/reaper_pluginpicker.cpp | shasum -a 256 | cut -c1-64 > $O/source.sha256
echo "BUILT $O/reaper_pluginpicker.dylib"
