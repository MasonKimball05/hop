"""What Hop remembers, in ~/.local/share/hop: your choices, and which apps you use most."""

import json
import os


class Prefs:
    USUAL = {"theme": "sunset", "minutes": 25, "asked_shortcut": False, "alerts": True, "receives": True, "looks_for_new": True, "keeps_clipboard": False, "told_version": "", "ssh_names": {}}

    def __init__(self, folder):
        self.folder = folder
        self.values = {**self.USUAL, **self._load("settings.json")}
        for key, usual in self.USUAL.items():
            if type(self.values[key]) is not type(usual):
                self.values[key] = usual
        self.values["ssh_names"] = {k: v for k, v in self.values["ssh_names"].items() if isinstance(v, str)}
        self.used = {k: v for k, v in self._load("used.json").items() if isinstance(v, int)}

    def __getitem__(self, key):
        return self.values[key]

    def __setitem__(self, key, value):
        self.values[key] = value
        self._save("settings.json", self.values)

    def opened(self, name):
        self.used[name] = self.used.get(name, 0) + 1
        self._save("used.json", self.used)

    def _load(self, name):
        try:
            with open(os.path.join(self.folder, name), encoding="utf-8") as file:
                found = json.load(file)
            return found if isinstance(found, dict) else {}
        except (OSError, ValueError):
            return {}

    def _save(self, name, values):
        path = os.path.join(self.folder, name)
        try:
            os.makedirs(self.folder, exist_ok=True)
            with open(path + ".new", "w", encoding="utf-8") as file:
                json.dump(values, file)
            os.replace(path + ".new", path)
        except OSError:
            pass  # Hop still works; it only won't remember.
