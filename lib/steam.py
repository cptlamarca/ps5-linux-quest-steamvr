#!/usr/bin/env python3
"""Edits the SteamVR launch option and steamvr.vrsettings.
Exit codes: 0 done / yes, 1 no / nothing found, 3 Steam or SteamVR is running."""
import json, os, re, shutil, subprocess, sys, time
from pathlib import Path

HOME = Path.home()
DATA = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local/share") / "ps5-quest-vr"
APP = "250820"  # SteamVR
KEYS = {"driver_vrlink": ("automaticBandwidth", "targetBandwidth"),
        "steamvr": ("supersampleManualOverride", "supersampleScale", "preferredRefreshRate")}


def running(*names):
    return any(subprocess.run(["pgrep", "-u", str(os.getuid()), "-x", n], capture_output=True).returncode == 0 for n in names)


def roots():
    seen = []
    for p in (HOME / ".local/share/Steam", HOME / ".steam/steam", HOME / ".steam/root"):
        if p.is_dir() and p.resolve() not in seen:
            seen.append(p.resolve())
    return seen


def write(path, text):
    """Keep a dated copy, then replace the file atomically."""
    DATA.mkdir(parents=True, exist_ok=True)
    backup = DATA / f"{path.name}.{time.strftime('%Y%m%d-%H%M%S')}.bak"
    shutil.copy2(path, backup)
    os.chmod(backup, 0o600)
    tmp = path.with_name(path.name + ".new")
    tmp.write_text(text, encoding="utf-8", errors="surrogateescape", newline="")
    shutil.copymode(path, tmp)
    os.replace(tmp, path)


# ---- localconfig.vdf: find blocks by position so everything else stays byte for byte the same
TOKEN = re.compile(r'"((?:\\.|[^"\\])*)"|([{}])')


def block(text, names):
    """(start, end) of the inside of the nested block, or None. Names are case-insensitive."""
    path, key, start = [], None, None
    want = [n.lower() for n in names]
    for m in TOKEN.finditer(text):
        if m[2] == "{":
            path.append((key or "").lower())
            key = None
            if path == want:
                start = m.end()
        elif m[2] == "}":
            if path == want:
                return start, m.start()
            if not path:
                return None
            path.pop()
            key = None
        else:
            key = m[1] if key is None else None  # key, then value
    return None


def option(text, app):
    """Match of the LaunchOptions entry directly inside the app block."""
    depth, key = 0, None
    for m in TOKEN.finditer(text, *app):
        if m[2]:
            depth += 1 if m[2] == "{" else -1
            key = None
        elif key is None:
            key = m
        else:
            if depth == 0 and key[1].lower() == "launchoptions":
                return key, m
            key = None
    return None


def esc(s):
    return s.replace("\\", "\\\\").replace('"', '\\"')


def unesc(s):
    return re.sub(r"\\(.)", r"\1", s)


VAR = re.compile(r'(?:^|(?<=\s))VK_(?:DRIVER_FILES|ICD_FILENAMES)=(?:"[^"]*"|\S*)\s*')


def with_driver(old, icd):
    rest = VAR.sub("", old).strip()
    if "%command%" not in rest:
        rest = ("%command% " + rest).strip()
    value = f'"{icd}"' if " " in icd else icd
    return f"VK_DRIVER_FILES={value} {rest}"


def without_driver(old, icd):
    if icd not in old:
        return old
    rest = VAR.sub("", old).strip()
    return "" if rest == "%command%" else rest


def change(text, fn):
    base = ["UserLocalConfigStore", "Software", "Valve", "Steam", "apps"]
    app = block(text, base + [APP])
    if app:
        found = option(text, app)
        if found:
            m = found[1]
            return text[:m.start(1)] + esc(fn(unesc(m[1]))) + text[m.end(1):]
        new = fn("")
        return text[:app[0]] + f'\n\t\t\t\t\t\t"LaunchOptions"\t\t"{esc(new)}"' + text[app[0]:] if new else text
    apps = block(text, base)
    new = fn("")
    if not apps or not new:
        return None if not apps else text
    return text[:apps[0]] + f'\n\t\t\t\t\t"{APP}"\n\t\t\t\t\t{{\n\t\t\t\t\t\t"LaunchOptions"\t\t"{esc(new)}"\n\t\t\t\t\t}}' + text[apps[0]:]


def configs():
    return [f for r in roots() for f in sorted(r.glob("userdata/*/config/localconfig.vdf")) if f.parent.parent.name != "0"]


def read(f):
    with open(f, encoding="utf-8", errors="surrogateescape", newline="") as h:
        return h.read()


def current(text):
    app = block(text, ["UserLocalConfigStore", "Software", "Valve", "Steam", "apps", APP])
    found = app and option(text, app)
    return unesc(found[1][1]) if found else ""


def launch(cmd, icd):
    files = configs()
    if cmd == "launch-get":
        return 0 if any(icd in current(read(f)) for f in files) else 1
    todo = []
    for f in files:
        text = read(f)
        new = change(text, lambda old: with_driver(old, icd) if cmd == "launch-set" else without_driver(old, icd))
        if new is not None:
            todo.append((f, text, new))
    if not todo:
        return 1
    if all(a == b for _, a, b in todo):
        return 0
    if running("steam"):  # Steam rewrites this file when it quits
        return 3
    for f, a, b in todo:
        if a != b:
            write(f, b)
    return 0


# ---- steamvr.vrsettings
def settings(cmd, *args):
    files = [f for r in roots() if (f := r / "config/steamvr.vrsettings").is_file()]
    saved = DATA / "settings-before.json"
    if cmd == "settings-get":
        for f in files:
            d = json.loads(read(f))
            for s, keys in KEYS.items():
                for k in keys:
                    print(f"    {k} = {json.dumps(d.get(s, {}).get(k))}")
        return 0
    if not files or (cmd == "settings-undo" and not saved.exists()):
        return 1
    if running("vrserver", "vrmonitor"):
        return 3
    before = json.loads(saved.read_text()) if saved.exists() else {}
    for f in files:
        d = json.loads(read(f))
        if cmd == "settings-set":
            before.setdefault(str(f), {s: {k: d.get(s, {}).get(k) for k in keys} for s, keys in KEYS.items()})
            d.setdefault("driver_vrlink", {}).update(automaticBandwidth=False, targetBandwidth=int(args[0]))
            d.setdefault("steamvr", {}).update(supersampleManualOverride=True, supersampleScale=1, preferredRefreshRate=int(args[1]))
        else:
            for s, keys in before.get(str(f), {}).items():
                for k, v in keys.items():
                    d.setdefault(s, {}).pop(k, None)
                    if v is not None:
                        d[s][k] = v
        write(f, json.dumps(d, indent=3) + "\n")
    if cmd == "settings-set":
        saved.write_text(json.dumps(before, indent=1))
    else:
        saved.unlink()
    return 0


if __name__ == "__main__":
    c, a = sys.argv[1], sys.argv[2:]
    sys.exit(launch(c, *a) if c.startswith("launch") else settings(c, *a))
