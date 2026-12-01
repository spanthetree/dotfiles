"""Merge settings.patch.json into Windows Terminal's settings.json.

Schemes are replaced by name; profiles.defaults keys are set (font merged key by key);
actions are replaced by id and keybindings by keys.
Machine-specific profiles are left alone. With a WSL distro's name, its profile becomes the default unless the default
is a WSL profile already (one the user picked). Writes only when something changed.
Usage: python3 -I merge.py <settings.json> <settings.patch.json> [distro]
"""
import json
import re
import sys


def load_jsonc(path):
    text = open(path, encoding="utf-8-sig").read()
    try:
        return json.loads(text)
    except json.JSONDecodeError:
        # Older WT files carry full-line // comments and trailing commas
        text = re.sub(r"^\s*//.*$", "", text, flags=re.M)
        text = re.sub(r",(\s*[}\]])", r"\1", text)
        return json.loads(text)


def merge(settings, patch):
    profiles = settings.setdefault("profiles", {})
    if not isinstance(profiles, dict):
        raise SystemExit("settings.json uses the old list-style 'profiles'; open and save it in WT first")
    defaults = profiles.setdefault("defaults", {})
    for key, value in patch["profiles"]["defaults"].items():
        if isinstance(value, dict):
            defaults.setdefault(key, {}).update(value)
        else:
            defaults[key] = value
    # Actions are replaced by id, keybindings by keys
    for section, field in (("actions", "id"), ("keybindings", "keys")):
        items = settings.setdefault(section, [])
        for item in patch.get(section, []):
            items[:] = [x for x in items if x.get(field) != item[field]] + [item]
    schemes = settings.setdefault("schemes", [])
    for scheme in patch["schemes"]:
        schemes[:] = [s for s in schemes if s.get("name") != scheme["name"]] + [scheme]
    return settings


WSL_SOURCES = ("Windows.Terminal.Wsl", "Microsoft.WSL", "CanonicalGroupLimited.")  # WT's and WSL's generators, Store distros


def is_wsl_profile(p):
    return str(p.get("source", "")).startswith(WSL_SOURCES) or "wsl" in str(p.get("commandline", "")).lower()


def distro_profile(profiles, distro):
    """The visible profile WT generated for this distro: named after it ("Ubuntu-24.04", or its friendly name
    "Ubuntu 24.04 LTS" / "Debian GNU/Linux"), or starting it (wsl -d). None when WT hasn't listed it yet."""
    norm = lambda s: str(s).lower().replace("-", " ").strip()
    found = [p for p in profiles if is_wsl_profile(p) and not p.get("hidden") and p.get("guid")]
    exact = [p for p in found if norm(p.get("name", "")) == norm(distro)
             or f"-d {distro.lower()}" in str(p.get("commandline", "")).lower()]
    close = [p for p in found if norm(p.get("name", "")) in (norm(distro) + " lts", norm(distro) + " gnu/linux")]
    return (exact or close or [None])[0]


def set_default_profile(settings, distro):
    """Make the distro's profile the default, unless the default already is a WSL profile. Returns a note, or None."""
    profiles = settings.get("profiles", {}).get("list", [])
    current = next((p for p in profiles if p.get("guid") == settings.get("defaultProfile")
                    or p.get("name") == settings.get("defaultProfile")), None)
    if current and is_wsl_profile(current):
        return None
    p = distro_profile(profiles, distro)
    if not p:
        return f"   {distro} isn't among its profiles yet: open Windows Terminal once and re-run to make it the default"
    settings["defaultProfile"] = p["guid"]
    return None


def main(settings_path, patch_path, distro=None):
    before = load_jsonc(settings_path)
    after = merge(json.loads(json.dumps(before)), json.load(open(patch_path, encoding="utf-8")))
    note = set_default_profile(after, distro) if distro else None
    if note:
        print(note)
    if after == before:
        print("   already up to date")
        return
    with open(settings_path, "w", encoding="utf-8", newline="\r\n") as f:
        json.dump(after, f, indent=4, ensure_ascii=False)
        f.write("\n")
    print("   updated")


if __name__ == "__main__":
    main(*sys.argv[1:4])
