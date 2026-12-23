# Ember Sea

An animated desert wallpaper for macOS, generated entirely from code. The camera glides over a sea of wind-blown dunes and loops without a visible seam. It moves on the lock screen, then settles to a still on the desktop.

The idea was a wallpaper with the mood of *Dune*: vast sand, dusty light and slow, quiet movement. The scene itself is original. It isn't a recreation of any shot from the films, its colours are based on aerial photos of the Namib desert, and the project isn't affiliated with *Dune* or its rights holders.

https://github.com/user-attachments/assets/0a95803e-7396-4592-8af6-f663611bccd6

## Videos

| Version | Resolution | Frame rate | Length | How to get it |
| --- | --- | --- | --- | --- |
| Short | 2560 × 1440 | 60 fps | 12 s excerpt, jumps when it repeats | [`video/ember-sea-preview-1440p.mov`](video/ember-sea-preview-1440p.mov) |
| Full | 5120 × 2880 | 120 fps | 90 s, seamless loop | Too large for the repo, so generate it with the steps below |

Both are 10-bit HEVC in Display P3.

## Generate the 5K version

You need an Apple silicon Mac, the Xcode Command Line Tools (`xcode-select --install`), and about 1 GB of free space.

```bash
./build.sh
./render.sh full
```

This writes `ember-sea-5k-120fps.mov`. On an M5 Pro it takes about an hour, so keep the Mac plugged in with the lid open. The first run also simulates the dunes, which takes about 20 seconds.

Other outputs:

```bash
./render.sh preview   # 12 s at 1440p, about a minute
./render.sh still     # one 5K PNG, a few seconds
```

To change the look, edit `shot.txt`. It holds the exposure (`--exp`), camera height, pitch, position and direction (`--camh`, `--pitch`, `--camx`, `--yaw`), field of view (`--fov`), and sun height and direction (`--sunel`, `--sunaz`). Render a still to check it before starting the full version.

## Install as your wallpaper

```bash
python3 install.py ember-sea-5k-120fps.mov
```

To undo it and restore your previous wallpaper:

```bash
python3 install.py --restore
```

macOS has no official way to add your own video wallpaper. The installer adds an entry to the list of video wallpapers in `~/Library/Application Support/com.apple.wallpaper`, selects it as your wallpaper, and restarts the wallpaper process. It saves your current settings to `backup/` first. A macOS update may remove the entry; run the installer again if so.

Tested only on macOS 27.0 with Apple silicon.

## How it works

| File | Role |
| --- | --- |
| `dunesim.cpp` | Forms the dunes by moving slabs of sand with the wind, with wind shadows and avalanches (a Werner-style model). The field wraps at its edges. |
| `shaders.metal` | Lights and renders the scene: soft sun shadows, two bounces of indirect light, wind ripples, volumetric dust, and sand blowing off the crests. |
| `main.swift` | Bakes the terrain and light, flies the camera, and encodes the video. |
| `relayer.swift` | Re-encodes an existing video with temporal layers. |
| `install.py` | Installs or removes the wallpaper. |
| `shot.txt` | Camera, sun and exposure settings. |

**The loop.** The dune field repeats every 960 m in the direction of travel. The camera flies exactly that far, and all the dust and wind motion completes whole cycles in the same time.

**Temporal layers.** When you unlock your Mac, macOS slows the video to a stop. In testing, a file without HEVC temporal layers failed at that moment and left a black screen. Setting `BaseLayerFrameRate` on the encoder fixed it. To fix a video of your own:

```bash
./relayer in.mov out.mov 4 15 0.8 b
```

## License

[MIT](LICENSE). It covers both the code and the video.
