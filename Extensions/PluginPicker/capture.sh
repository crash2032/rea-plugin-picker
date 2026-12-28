#!/bin/sh
# Takes a picture of one plugin window. Argument: job file with plugin name, big png, small png, result file, "look" or "take" for a bridged plugin.
dir=$(cd "$(dirname "$0")" && pwd)
{ IFS= read -r name; IFS= read -r big; IFS= read -r small; IFS= read -r out; IFS= read -r mode; } < "$1"
say() { printf '%s\n' "$1" > "$out.tmp" && mv -f "$out.tmp" "$out"; exit 0; }
info=$(/usr/bin/osascript -l JavaScript "$dir/windows.js" "$name" "$mode" 2>"$out.log")
set -- $info
[ "$1" = ok ] || say "${1:-fail}"
[ "$mode" = look ] && say found
id=$2; w=$3; h=$4
tmp="$big.part.png"
/usr/sbin/screencapture -x -o -l"$id" "$tmp" 2>>"$out.log"
[ -s "$tmp" ] || say fail
if [ "$mode" = take ]; then    # the window of a bridged plugin: without its title bar, 28 points. sips ignores an offset with a zero in it
  pw=$(/usr/bin/sips -g pixelWidth "$tmp" | awk '/pixelWidth/{print $2}'); ph=$(/usr/bin/sips -g pixelHeight "$tmp" | awk '/pixelHeight/{print $2}')
  bar=$((28 * ph / h))
  /usr/bin/sips --cropToHeightWidth $((ph - bar)) $((pw - 2)) --cropOffset "$bar" 1 "$tmp" >/dev/null 2>&1 && h=$((h - 28))
fi
/usr/bin/sips --resampleWidth 380 "$tmp" --out "$small" >/dev/null 2>&1 || say fail
pw=$(/usr/bin/sips -g pixelWidth "$tmp" 2>/dev/null | awk '/pixelWidth/{print $2}')
if [ "${pw:-0}" -gt 1000 ]; then /usr/bin/sips --resampleWidth 1000 "$tmp" >/dev/null 2>&1; fi
mv -f "$tmp" "$big"
say "ok $w $h"
