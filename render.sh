#!/bin/zsh
# render.sh preview | full | still
set -e
cd "$(dirname "$0")"
[[ -x ember && -x surface ]] || ./build.sh
export CORES=${CORES:-$(( $(sysctl -n hw.ncpu) * 4 / 5 ))}   # leave some processor cores free
# 1. Rough dunes, then a finer wind and sand simulation, then clean faces with sharp crests.
[[ -f dunes-rough.f32 ]]   || SH=0.18 ./dunesim dunes-rough.f32 26 18 900 0.55
[[ -f dunes-fine.f32 ]]   || ./dunes --in dunes-rough.f32 --steps 900 --settle 300 --fine 60 --out dunes-fine.f32
[[ -f surface.bin ]] || ./surface dunes-fine.f32 surface.bin 2.8 1.2
# 2. A tile of wind ripples.
[[ -f ripple.f32 ]]  || ./ripple 4096 2500 10.0 5.0 0.12 0.3 ripple.f32 0.40 7
shot=(--surf surface.bin --ripple ripple.f32 --dur 120 $(<shot.txt))
case "$1" in
  preview) ./ember $shot --fps 60 --w 2560 --h 1440 --spp 8 --duty ${DUTY:-0.8} --from 300 --frames 720 --mbps 9 --out ember-sea-preview-1440p.mov ;;
  still)   ./ember $shot --duty ${DUTY:-0.8} --fps 240 --hx 16384 --w 5120 --h 2880 --spp 24 --phases 0.05 --png ember-sea-still-5k.png ;;
  full)    # Twelve ten-second pieces. Finished ones are skipped, so you can stop and start again.
    mkdir -p pieces
    for i in {0..11}; do n=$(printf %02d $i); [[ -f pieces/$n.ok ]] && continue
      caffeinate -i ./ember $shot --fps 240 --hx 16384 --w 4096 --h 2304 --spp 6 --q 0.86 --duty ${DUTY:-0.8} --from $((i*2400)) --frames 2400 --out pieces/$n.mov
      rm -f pieces/$n.mov.sb-*(N)   # temporary copies macOS sometimes leaves behind
      touch pieces/$n.ok; echo "piece $((i+1)) of 12 finished"
    done
    ./finish ember-sea-4k-240fps.mov 60 pieces/*.mov
    python3 marks.py ember-sea-4k-240fps.mov   # lets macOS use every frame as it eases the video to a stop
    echo "You can delete the pieces folder now." ;;
  *) echo "usage: ./render.sh preview | full | still"; exit 1 ;;
esac
