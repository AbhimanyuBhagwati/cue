#!/usr/bin/python3 -I
"""Sends songs and folders to Cue on the iPhone, album by album. Only ever adds: nothing on the phone is deleted.
Songs that are there already, with the same place and size, are left out. Used by Tools/phone.sh send.
  send.py DEVICE BUNDLE FILE ...          sends
  send.py DEVICE BUNDLE --count FILE ...  only says how much it would be"""
import json, os, subprocess, sys, tempfile, unicodedata

SONGS = {"mp3", "flac", "m4a", "aac", "alac", "wav", "aif", "aiff", "aifc", "caf", "opus", "ogg", "oga"}
BESIDE = {"jpg", "jpeg", "png"}          # covers that lie beside the songs
PART = 400_000_000                       # at most this much at a time, so that one sees it go on

def ending(n): return n.rsplit(".", 1)[-1].lower() if "." in n else ""
def tool(*a, wait=1800): return subprocess.run(["xcrun", "devicectl", "device", *a], capture_output=True, text=True, timeout=wait)

def there(device, bundle):
    """What lies in the app's folder: place and size. Empty when it cannot be asked; then everything is sent."""
    with tempfile.TemporaryDirectory() as t:
        out = t + "/files.json"
        for _ in range(2):          # the first try after a pause can fail
            tool("info", "files", "--device", device, "--domain-type", "appDataContainer", "--domain-identifier", bundle,
                 "--subdirectory", "Documents", "--timeout", "60", "--json-output", out, wait=90)
            try: found = json.load(open(out))["result"]["files"]; break
            except Exception: found = []
    r = {}
    for f in found:
        name, size = f.get("relativePath") or f.get("name"), (f.get("metadata") or f.get("resources") or f).get("size", f.get("size"))
        if name is not None and size is not None: r[same(name)] = int(size)
    return r

def gather(paths):
    """[(folder on the phone, name, path here, size, is a song)]"""
    jobs = []
    for p in paths:
        p = os.path.abspath(p)
        if os.path.isdir(p):
            top = os.path.basename(p)
            for d, dirs, files in os.walk(p):
                dirs[:] = sorted(x for x in dirs if not x.startswith("."))
                if not any(ending(f) in SONGS for f in files): continue
                rel = os.path.relpath(d, p); to = top if rel == "." else top + "/" + rel
                for f in sorted(files):
                    if not f.startswith(".") and ending(f) in SONGS | BESIDE: jobs.append((to, f, d + "/" + f))
        elif ending(p) in SONGS and os.path.isfile(p): jobs.append(("", os.path.basename(p), p))
    return [(to, n, p, os.path.getsize(p), ending(n) in SONGS) for to, n, p in jobs if os.path.exists(p)]

def same(n): return unicodedata.normalize("NFC", n)     # é can be written in two ways

def words(n, one): return f"{n} {one}" + ("" if n == 1 else "s")

def main():
    device, bundle, rest = sys.argv[1], sys.argv[2], sys.argv[3:]
    only = rest[:1] == ["--count"]
    if only: rest = rest[1:]
    jobs = gather(rest)
    if not any(j[4] for j in jobs): print("NOTHING: there are no songs in that."); return 3
    had = there(device, bundle)
    new = [j for j in jobs if had.get(same((j[0] + "/" if j[0] else "") + j[1])) != j[3]]
    songs, size, old = sum(j[4] for j in new), sum(j[3] for j in new), sum(j[4] for j in jobs) - sum(j[4] for j in new)
    if only: print(f"COUNT {songs} {size} {old}"); return 0
    if not new: print("Sent before: " + ("this song is" if old == 1 else f"all {old} songs are") + " on the iPhone already."); return 0
    # Parts: one folder at a time, large ones in pieces. Loose songs go one by one.
    parts, last = [], None
    for j in new:
        if not j[0] or last is None or last[0][0] != j[0] or sum(x[3] for x in last) + j[3] > PART: last = []; parts.append(last)
        last.append(j)
    done, bad = 0, []
    for part in parts:
        n, to = sum(j[4] for j in part), part[0][0]
        print(f"SENDING {done} {songs} {to.split('/')[-1] if to else part[0][1]}", flush=True)
        with tempfile.TemporaryDirectory() as t:
            if to:
                for j in part:      # a copy on the same disk takes no room and no time
                    if subprocess.run(["cp", "-c", j[2], t + "/" + j[1]], capture_output=True).returncode: subprocess.run(["cp", j[2], t + "/" + j[1]], check=True)
                source, target = t, "Documents/" + to
            else: source, target = part[0][2], "Documents/" + part[0][1]
            for _ in range(2):
                r = tool("copy", "to", "--device", device, "--domain-type", "appDataContainer", "--domain-identifier", bundle,
                         "--source", source, "--destination", target, "--timeout", "1800", wait=1900)
                if r.returncode == 0: break
            else:
                bad.append(part); why = [l.strip() for l in (r.stderr + r.stdout).splitlines() if "error" in l.lower()]
                print(f"FAILED: {to or part[0][1]}. {why[0][:200] if why else ''}", flush=True)
        done += n
    sent = songs - sum(j[4] for p in bad for j in p)
    print(f"Sent {words(sent, 'song')}." + (f" {words(old, 'song')} {'was' if old == 1 else 'were'} there already." if old else ""))
    return 1 if bad else 0

sys.exit(main())
