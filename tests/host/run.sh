#!/bin/sh
# Plays the scenario against dist/. Usage: tests/host/run.sh linux|win <folder with thumbs> <output folder>
# PP_BENCH=1 measures the speed only, PP_INPUT=1 (win) how soon the mouse is answered; PP_SIZE=2560x1440 and PP_SCALE=1.5 set the window and the display scale.
# linux: needs Xvfb, xdotool, a window manager is not required; libSwell.so built in .deps/WDL/WDL/swell (make). win: needs wine.
set -e
cd "$(dirname "$0")/../.."
R="${PP_SIZE:-1366x768}x24"; W=.deps/WDL/WDL; O="$3"; mkdir -p "$O"; cp tests/host/own.jpg "$O/"; T="$(cd "$2" && pwd)"
if [ "$1" = win ]; then
  x86_64-w64-mingw32-g++-posix -std=c++17 -w -O1 -I.deps/reaper-sdk/sdk tests/host/host.cpp -o "$O/host.exe" -static -lgdi32 -luser32 -lcomctl32
  python3 tests/host/view.py "$T" "Z:$T/" "$O/view.tsv"
  cp "$O/host.exe" "$O/reaper_host32.exe"
  env -i HOME="$HOME" PATH="$PATH" ${PP_SIZE:+PP_SIZE=$PP_SIZE} ${PP_SCALE:+PP_SCALE=$PP_SCALE} ${PP_BENCH:+PP_BENCH=1} ${PP_MOUSE:+PP_MOUSE=1} ${PP_INPUT:+PP_INPUT=1} ${PP_HOME:+PP_HOME=$PP_HOME} WINEDEBUG=-all xvfb-run -a -s "-screen 0 $R" sh -c 'wine "$0/reaper_host32.exe" --bridged & wine "$@"; wineserver -k' "$O" "$O/host.exe" "Z:$PWD/dist/reaper_pluginpicker-x64.dll" "$O/view.tsv" "$O" 2>/dev/null
else
  g++ -std=c++17 -w -O1 -DSWELL_PROVIDED_BY_APP -DSWELL_LOAD_SWELL_DYLIB -include cstddef -I.deps/reaper-sdk/sdk tests/host/host.cpp tests/host/swell_glue.cpp $W/swell/swell-modstub-generic.cpp -o "$O/host" -ldl -rdynamic
  cp $W/swell/libSwell.so "$O/"
  python3 tests/host/view.py "$T" "$T/" "$O/view.tsv"
  xvfb-run -a -s "-screen 0 $R" "$O/host" "$PWD/dist/reaper_pluginpicker-x86_64.so" "$O/view.tsv" "$O"
fi
cat "$O/log.txt"
