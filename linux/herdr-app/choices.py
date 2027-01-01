"""The Herdr app's settings that it also writes itself, so they are merged, not copied (configure_herdr_app).

choices.py set <app folder>     theme and pane gaps, where nothing is chosen yet
choices.py layout <app folder>  show the "dotfiles" layout at the next start
choices.py unset <app folder>   take all three back out, where they are still ours
"""
import json
import os
import sys
from pathlib import Path


def load(path):
    try:
        data = json.loads(path.read_text(encoding="utf-8-sig"))
    except FileNotFoundError:
        return {}
    except ValueError:
        sys.exit(f"{path} isn't valid JSON: left alone")
    return data if isinstance(data, dict) else sys.exit(f"{path} isn't a JSON object: left alone")


def save(path, data):
    new = path.with_name(path.name + ".new")
    new.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    os.replace(new, path)


def main(action, folder):
    path = Path(folder) / ("shared.json" if action == "layout" else "settings.json")
    data = load(path)
    before = json.dumps(data)
    if action == "layout":
        data["layout"] = "dotfiles"
    elif action == "set":
        data.setdefault("theme", "dotfiles")
        data.setdefault("layouts", {}).setdefault("main", {}).setdefault("pane_gaps", "8")
    else:
        if data.get("theme") == "dotfiles":
            del data["theme"]
        gaps = data.get("layouts", {}).get("main", {})
        if gaps.get("pane_gaps") == "8":
            del gaps["pane_gaps"]
        shared = Path(folder) / "shared.json"
        state = load(shared)
        if state.get("layout") == "dotfiles":
            del state["layout"]
            save(shared, state)
    if json.dumps(data) != before:
        save(path, data)


main(*sys.argv[1:])
