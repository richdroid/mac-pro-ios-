#!/bin/sh
# The cover as the app makes it (TVIsland.shrink): HEIC, the biggest that fits in 2300 bytes, 168 px down, quality 60 down.
# Usage: heic.sh <in.jpg> <out.heic>
for side in 168 144 120 96; do for q in 60 45 30; do
  sips -s format heic -s formatOptions $q -Z $side "$1" --out "$2" >/dev/null 2>&1 || continue
  [ "$(wc -c < "$2")" -le 2300 ] && { echo "heic $side px q$q $(wc -c < "$2") bytes"; exit 0; }
done; done
echo "no heic under 2300 bytes"; exit 1
