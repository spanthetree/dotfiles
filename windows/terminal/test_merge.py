"""Self-check for merge.py: python3 -I windows/terminal/test_merge.py"""
import json
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import merge  # noqa: E402

PATCH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "settings.patch.json")

jsonc = """{
    // a comment WT used to generate
    "$schema": "https://aka.ms/terminal-profiles-schema",
    "profiles": {
        "defaults": { "font": { "face": "Old", "weight": "bold" } },
        "list": [ { "guid": "{x}", "name": "Ubuntu" }, ],
    },
    "keybindings": [ { "keys": "ctrl+shift+t", "id": "Terminal.OpenNewTab" } ],
    "schemes": [ { "name": "SynthWave '84", "background": "#000000" }, { "name": "Campbell" } ]
}"""

with tempfile.TemporaryDirectory() as d:
    path = os.path.join(d, "settings.json")
    open(path, "w").write(jsonc)
    merge.main(path, PATCH)
    s = json.load(open(path))
    dflt = s["profiles"]["defaults"]
    assert dflt["font"] == {"face": "JetBrainsMono Nerd Font", "weight": "bold", "size": 11}, dflt
    assert dflt["colorScheme"] == "SynthWave '84" and dflt["opacity"] == 95
    assert s["profiles"]["list"] == [{"guid": "{x}", "name": "Ubuntu"}]
    names = [x["name"] for x in s["schemes"]]
    assert names.count("SynthWave '84") == 1 and "Campbell" in names, names
    assert [x for x in s["schemes"] if x["name"] == "SynthWave '84"][0]["background"] == "#111018"
    assert s["keybindings"] == [{"keys": "ctrl+t", "id": "Terminal.OpenNewTab"}, {"keys": "ctrl+shift+t", "id": "User.byobuNewTab"},
                                {"keys": "ctrl+shift+n", "id": "User.byobuNewSession"},
                                {"keys": "ctrl+shift+pgup", "id": None}, {"keys": "ctrl+shift+pgdn", "id": None}]
    assert [a["id"] for a in s["actions"]] == ["User.byobuNewTab", "User.byobuNewSession"]
    assert s["$schema"].startswith("https://")  # comment stripping must not eat URLs
    mtime = os.path.getmtime(path)
    merge.main(path, PATCH)  # second run: no change, no write
    assert os.path.getmtime(path) == mtime
# Default profile: the distro's, unless the default is a WSL profile already
PS = {"guid": "{ps}", "name": "Windows PowerShell", "source": ""}
UB = {"guid": "{ub}", "name": "Ubuntu-24.04", "source": "Microsoft.WSL"}
DEB = {"guid": "{deb}", "name": "Debian", "source": "Windows.Terminal.Wsl"}
OLD = {"guid": "{old}", "name": "Ubuntu-24.04", "source": "Windows.Terminal.Wsl", "hidden": True}
st = lambda default, *ps: {"defaultProfile": default, "profiles": {"list": list(ps)}}

t = st("{ps}", PS, OLD, UB)
assert merge.set_default_profile(t, "Ubuntu-24.04") is None and t["defaultProfile"] == "{ub}", t  # hidden one skipped
t = st("{deb}", PS, UB, DEB)
merge.set_default_profile(t, "Ubuntu-24.04")
assert t["defaultProfile"] == "{deb}", "a WSL default the user picked stays"
t = st("{ps}", PS, {"guid": "{f}", "name": "Ubuntu 24.04 LTS", "source": "Microsoft.WSL"})
merge.set_default_profile(t, "Ubuntu-24.04")
assert t["defaultProfile"] == "{f}", "friendly name"
t = st("{ps}", PS, {"guid": "{c}", "name": "Mine", "commandline": "wsl.exe -d Ubuntu-24.04"})
merge.set_default_profile(t, "Ubuntu-24.04")
assert t["defaultProfile"] == "{c}", "by commandline"
t = st("{ps}", PS, {"guid": "{u2}", "name": "Ubuntu-24.04-old", "source": "Microsoft.WSL"})
assert "isn't among" in merge.set_default_profile(t, "Ubuntu-24.04") and t["defaultProfile"] == "{ps}", "no guessing"
t = st("{ps}", PS, {"guid": "{d}", "name": "Debian GNU/Linux", "source": "CanonicalGroupLimited.x"}, DEB)
merge.set_default_profile(t, "Debian")
assert t["defaultProfile"] == "{deb}", "exact name first"
t = st("{ps}", PS)
assert "isn't among" in merge.set_default_profile(t, "Ubuntu-24.04") and t["defaultProfile"] == "{ps}"

with tempfile.TemporaryDirectory() as d:  # through main: written once, then up to date
    path = os.path.join(d, "settings.json")
    json.dump(st("{ps}", PS, UB), open(path, "w"))
    merge.main(path, PATCH, "Ubuntu-24.04")
    assert json.load(open(path))["defaultProfile"] == "{ub}"
    mtime = os.path.getmtime(path)
    merge.main(path, PATCH, "Ubuntu-24.04")
    assert os.path.getmtime(path) == mtime
    merge.main(path, PATCH, "")  # no distro (not WSL): default untouched
    assert json.load(open(path))["defaultProfile"] == "{ub}"
print("merge.py ok")
