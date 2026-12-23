#!/bin/zsh
# render.sh preview | full | still
set -e
cd "$(dirname "$0")"
[[ -x ember && -x dunesim ]] || ./build.sh
# Wind-blown dune field: seed 26, 18 m of sand, 900 passes. About 25 seconds.
[[ -f dunes.f32 ]] || SH=0.18 ./dunesim dunes.f32 26 18 900 0.55
shot=($(<shot.txt))
case "$1" in
  preview) ./ember --out ember-sea-preview-1440p.mov --w 2560 --h 1440 --spp 4 --fps 60 --dur 90 --frames 720 --q 0.8 $shot ;;
  full)    caffeinate -i ./ember --out ember-sea-5k-120fps.mov --w 5120 --h 2880 --spp 4 --fps 120 --dur 90 --q 0.8 $shot ;;
  still)   ./ember --png ember-sea-still-5k.png --w 5120 --h 2880 --spp 16 $shot --phases 0.417 ;;
  *) echo "usage: ./render.sh preview | full | still"; exit 1 ;;
esac
