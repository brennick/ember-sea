# Ember Sea

An animated desert wallpaper for macOS, generated entirely from code. The camera glides over a sea of wind-blown dunes and loops without a visible seam. It moves on the lock screen, then settles to a still on the desktop.

The idea was a wallpaper with the mood of *Dune*: vast sand, dusty light and slow, quiet movement. The scene itself is original. It isn't a recreation of any shot from the films, its shapes and colours are based on aerial photos of real deserts, and the project isn't affiliated with *Dune* or its rights holders.

https://github.com/user-attachments/assets/63fd47df-750d-4a7e-9445-151484a76a6f

## Videos

| Version | Resolution | Frame rate | Length | How to get it |
| --- | --- | --- | --- | --- |
| Short | 2560 × 1440 | 60 fps | 12 s excerpt, jumps when it repeats | [`video/ember-sea-preview-1440p.mov`](video/ember-sea-preview-1440p.mov) |
| Full | 4096 × 2304 | 240 fps | 2 min, seamless loop | Too large for the repo, so generate it with the steps below |

Both are 10-bit HEVC in Display P3. The first version of Ember Sea (5K, 120 fps, 90 s) is in the [commit history](https://github.com/brennick/ember-sea/tree/d9c38ba).

## Generate the full version

You need an Apple silicon Mac, the Xcode Command Line Tools (`xcode-select --install`), and about 20 GB of free space.

```bash
./build.sh
./render.sh full
```

This writes `ember-sea-4k-240fps.mov` (about 0.9 GB). On an M5 Pro it takes about 5½ hours, so keep the Mac plugged in with the lid open. It renders in twelve pieces: if you stop it, run the same command again and it carries on from the last finished piece. The first run also simulates the dunes, which takes about two minutes. When it's finished you can delete the `pieces` folder (about 16 GB).

By default it rests between frames so the graphics chip runs at about 80%. To go faster, use `DUTY=1 ./render.sh full`.

Other outputs:

```bash
./render.sh preview   # 12 s at 1440p, a few minutes
./render.sh still     # one 5K PNG
```

To change the look, edit `shot.txt`. It holds the exposure (`--exp`), camera height, pitch, position and direction (`--camh`, `--pitch`, `--camx`, `--yaw`), field of view (`--fov`), sun height and direction (`--sunel`, `--sunaz`), ripple height in metres (`--rip`), and the amount of blown sand (`--wind`). Render a still to check it before starting the full version.

## Install as your wallpaper

```bash
python3 install.py ember-sea-4k-240fps.mov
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
| `dunesim.cpp` | Forms rough dunes by moving slabs of sand with the wind (a Werner-style model). The field wraps at its edges. |
| `dunes.cpp` | Refines them with a continuum model: wind speeding up over the slopes, sheltered air behind each crest, sand flow, and avalanches. |
| `surface.cpp` | Fits the windward and avalanche faces separately and joins them, so crests stay sharp at any distance. Also works out how the wind bends over the terrain. |
| `ripple.cpp` | Grows a tile of wind ripples grain hop by grain hop. |
| `shaders.metal` | Lights and renders the scene: sunlight scattered by air and dust, shadows cast through the haze, three bounces of indirect light, ripples with their own shadows, avalanche tracks, and sand blowing off the crests. |
| `main.swift` | Bakes the terrain and light, flies the camera, and encodes the video. |
| `finish.swift` | Joins the pieces and encodes them with temporal layers. |
| `marks.py` | Marks the frames where macOS may start using the higher layers. |
| `install.py` | Installs or removes the wallpaper. |
| `shot.txt` | Camera, sun, exposure and wind settings. |

**The loop.** The dune field repeats every 960 m in the direction of travel. The camera flies exactly that far, and all the dust, wind and camera drift completes whole cycles in the same time.

**Frame rate and temporal layers.** When you unlock your Mac, macOS stretches the last 1.8 seconds of video over 5 seconds to ease it to a stop. Three things matter there:

- A file without HEVC temporal layers failed at that moment and left a black screen. Setting `BaseLayerFrameRate` on the encoder fixed it.
- The slower the video gets, the more frames it needs. Apple's own video wallpapers are 240 fps, so this one is too.
- macOS normally plays only the lowest two layers. It adds the rest during the slowdown, and only at a second-layer frame marked as a safe place to switch. At 240 fps the encoder leaves those marks off, so the slowdown used a quarter of the frames and stuttered for the last two seconds. `marks.py` adds them to the file's index without touching the picture.

To add temporal layers to a video of your own:

```bash
./finish fixed.mov 60 original.mov   # 60 = average Mbit/s
python3 marks.py fixed.mov
```

## License

[MIT](LICENSE). It covers both the code and the video.
