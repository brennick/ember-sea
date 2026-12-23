#!/usr/bin/python3
"""Install a video as a macOS wallpaper and lock screen.

  python3 install.py <video.mov>   install, saving your current wallpaper settings first
  python3 install.py --restore     remove it and put those settings back
"""
import json, os, sys, shutil, plistlib, subprocess, datetime, pathlib, time
HERE = pathlib.Path(__file__).resolve().parent
W = pathlib.Path.home() / "Library/Application Support/com.apple.wallpaper"
MAN, IDX, BK = W/"aerials/manifest/entries.json", W/"Store/Index.plist", HERE/"backup"
ID, CAT, SUB = "E3BE25EA-5A4D-4C0E-9D0E-5EA0DE5E27A1", "E3BE25EA-5A4D-4C0E-9D0E-5EA0DE5E27C1", "E3BE25EA-5A4D-4C0E-9D0E-5EA0DE5E27B1"
VID, TH = W/f"aerials/videos/{ID}.mov", W/f"aerials/thumbnails/{ID}.png"

def write(path, data):
    tmp = path.with_name(path.name + ".tmp"); tmp.write_bytes(data); os.replace(tmp, path)
def strip(d):
    d["assets"] = [a for a in d["assets"] if a["id"] != ID]; d["categories"] = [c for c in d["categories"] if c["id"] != CAT]; return d
def restart():
    subprocess.run(["killall", "WallpaperAgent"], check=False); time.sleep(3)

if len(sys.argv) != 2: sys.exit(__doc__)
if sys.argv[1] == "--restore":
    if not (BK/"Index.plist").exists(): sys.exit("No backup found. Pick another wallpaper in System Settings instead.")
    write(MAN, json.dumps(strip(json.loads(MAN.read_text()))).encode())
    write(IDX, (BK/"Index.plist").read_bytes())
    for f in (VID, TH): f.unlink(missing_ok=True)
    restart(); print("restored"); sys.exit()

if not pathlib.Path(sys.argv[1]).is_file(): sys.exit(f"No such file: {sys.argv[1]}")
if not (BK/"Index.plist").exists():
    BK.mkdir(exist_ok=True); shutil.copy2(IDX, BK/"Index.plist"); shutil.copy2(MAN, BK/"entries.json")
tmp = VID.with_suffix(".part"); subprocess.run(["cp", "-c", sys.argv[1], str(tmp)], check=True); os.chmod(tmp, 0o600); os.replace(tmp, VID)
shutil.copyfile(HERE/"thumbnail.png", TH)
d = strip(json.loads(MAN.read_text())); img = TH.as_uri()
d["assets"].append({"accessibilityLabel": "Ember Sea", "categories": [CAT], "id": ID, "includeInShuffle": False, "localizedNameKey": "Ember Sea",
    "pointsOfInterest": {}, "preferredOrder": 0, "previewImage": img, "shotID": "EMBER_SEA", "showInTopLevel": True, "subcategories": [SUB], "url-4K-SDR-240FPS": VID.as_uri()})
sub = {"id": SUB, "localizedDescriptionKey": "Ember Sea", "localizedNameKey": "Ember Sea", "preferredOrder": 0, "previewImage": img, "representativeAssetID": ID}
d["categories"].append({"id": CAT, "localizedDescriptionKey": "Ember Sea", "localizedNameKey": "Ember Sea", "preferredOrder": 6, "previewImage": img, "representativeAssetID": ID, "subcategories": [sub]})
write(MAN, json.dumps(d).encode())
p = plistlib.loads(IDX.read_bytes()); now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None, microsecond=0)
content = {"Choices": [{"Configuration": plistlib.dumps({"assetID": ID}, fmt=plistlib.FMT_BINARY), "Files": [], "Provider": "com.apple.wallpaper.choice.aerials"}], "EncodedOptionValues": "$null", "Shuffle": "$null"}
for k in ("AllSpacesAndDisplays", "SystemDefault"):
    p[k] = {"Linked": {"Content": content, "LastSet": now, "LastUse": now}, "Type": "linked"}
write(IDX, plistlib.dumps(p, fmt=plistlib.FMT_BINARY)); restart(); print("installed", VID)
