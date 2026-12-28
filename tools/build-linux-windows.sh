#!/bin/sh
# Builds the Windows and Linux extensions on Linux. Usage: tools/build-linux-windows.sh [win] [linux] [linux-arm]
# Needs mingw-w64 (Windows) and "pip install ziglang" (Linux: links against an old glibc, so that older systems are covered).
set -e
cd "$(dirname "$0")/.."
D=.deps; mkdir -p dist
[ -d $D/reaper-sdk ] || git clone -q --depth 1 https://github.com/justinfrankel/reaper-sdk $D/reaper-sdk
[ -d $D/WDL ] || git clone -q --depth 1 https://github.com/justinfrankel/WDL $D/WDL
[ -e $D/reaper-sdk/WDL ] || ln -s ../WDL/WDL $D/reaper-sdk/WDL
W=$D/WDL/WDL
[ $# -gt 0 ] || set -- win linux linux-arm
L="$W/lice/lice.cpp $W/lice/lice_png.cpp $W/lice/lice_textnew.cpp $W/lice/lice_line.cpp $W/lice/lice_arc.cpp"
P=""; for f in png pngerror pngget pngmem pngpread pngread pngrio pngrtran pngrutil pngset pngtrans; do P="$P $W/libpng/$f.c"; done
for f in adler32 crc32 deflate inffast inflate inftrees trees zutil compress uncompr infback; do [ -f $W/zlib/$f.c ] && P="$P $W/zlib/$f.c"; done
build() { # name, C compiler, C++ compiler, output, flags, link flags
  o=$D/obj-$1; rm -rf $o; mkdir -p $o; echo "building $4"
  inc="-I$D/reaper-sdk/sdk -I$W/zlib -I$W/libpng"
  for c in $P; do $2 $5 $inc -w -c $c -o $o/$(basename $c .c)_c.o & done; wait
  for c in $L $7; do $3 $5 -include cstddef $inc -std=c++17 -w -c $c -o $o/$(basename $c .cpp)_x.o & done; wait
  $3 $5 $inc -std=c++17 -Wall -Wno-unused-function -Wno-cast-function-type -Wno-multichar -Wno-conversion-null -c src/picker_view_lice.cpp -o $o/view.o
  $3 $5 $inc -std=c++17 -w -c src/reaper_pluginpicker.cpp -o $o/ext.o
  $3 -shared $o/*.o -o dist/$4 $6
}
Z="${PYTHON:-python3} -m ziglang"
X="-O3 -fPIC -fvisibility=hidden -fsigned-char -DSWELL_PROVIDED_BY_APP"
Y="-s -pthread -ldl -Wl,--version-script=$D/exports.map"
M="$W/swell/swell-modstub-generic.cpp"
echo '{ global: ReaperPluginEntry; SWELL_dllMain; local: *; };' > $D/exports.map
for t in "$@"; do case $t in
  win) build win x86_64-w64-mingw32-gcc-posix x86_64-w64-mingw32-g++-posix reaper_pluginpicker-x64.dll "-O3 -D_WIN32_WINNT=0x0601 -DWINVER=0x0601" "-static -s -lgdiplus -lgdi32 -luser32 -lcomctl32 -lole32" "" ;;
  linux) build linux "$Z cc -target x86_64-linux-gnu.2.28" "$Z c++ -target x86_64-linux-gnu.2.28" reaper_pluginpicker-x86_64.so "$X" "$Y" "$M" ;;
  linux-arm) build linux-arm "$Z cc -target aarch64-linux-gnu.2.28" "$Z c++ -target aarch64-linux-gnu.2.28" reaper_pluginpicker-aarch64.so "$X" "$Y" "$M" ;;
esac; done
ls -la dist
