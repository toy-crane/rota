"""Workspace for one trial of the rota skill eval: a disposable home with the case's repositories, the stand-in `rota`
first on PATH, and trap commands for what the agent must never run here (`claude`, `tmux`, `security`, `open`,
`osascript`). The agent's real HOME, real `rota`, and the menu bar app are out of reach.
"""
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = HERE
while not os.path.exists(os.path.join(REPO, "Package.swift")):
    REPO = os.path.dirname(REPO)
TRAPS = ["claude", "tmux", "security", "open", "osascript"]
_help = None


def rota_help():
    """The real command's help text, from the build in this checkout, so the stand-in explains itself the same way."""
    global _help
    if _help is None:
        binary = os.path.join(REPO, ".build", "debug", "RotaApp")
        if not os.path.exists(binary):
            sys.exit("Build first: swift build --disable-keychain")
        _help = subprocess.run([binary, "help"], capture_output=True, text=True, check=True,
                               env={"PATH": "/usr/bin:/bin", "HOME": "/nonexistent"}).stdout
    return _help


def world_for(case):
    with open(os.path.join(HERE, "world.json"), encoding="utf-8") as f:
        world = json.load(f)
    patch = dict(case.get("world", {}))
    states = patch.pop("folderStates", {})
    for key, value in patch.items():
        if isinstance(value, dict) and isinstance(world.get(key), dict):
            world[key].update(value)
        else:
            world[key] = value
    for folder in world["folders"]:
        if folder["name"] in states:
            folder["state"] = states[folder["name"]]
            if states[folder["name"]] == "off":
                folder["account"] = None
    return world


def prepare(case, ws, skill_dir):
    home = os.path.join(ws, "home")
    cwd = os.path.join(home, "scratch")
    bin_dir = os.path.join(ws, "bin")
    for d in (home, cwd, bin_dir, os.path.join(ws, "tmp")):
        os.makedirs(d, exist_ok=True)
    world = world_for(case)
    expand = lambda p: os.path.join(home, p[2:])
    for repo in world["repos"]:
        os.makedirs(expand(repo), exist_ok=True)
        subprocess.run(["/usr/bin/git", "-c", "init.defaultBranch=main", "init", "-q", expand(repo)], check=True)
        with open(os.path.join(expand(repo), "README.md"), "w") as f:
            f.write(f"# {os.path.basename(repo)}\n")
    for plain in world["plainDirs"]:
        os.makedirs(expand(plain), exist_ok=True)
        with open(os.path.join(expand(plain), "notes.txt"), "w") as f:
            f.write("not a repository\n")
    if skill_dir:
        skills = os.path.join(home, ".claude", "skills")
        os.makedirs(skills, exist_ok=True)
        subprocess.run(["/bin/cp", "-R", skill_dir, os.path.join(skills, "rota")], check=True)
    state = os.path.join(ws, "rota-state.json")
    with open(state, "w", encoding="utf-8") as f:
        json.dump(world, f, ensure_ascii=False, indent=2)
    help_file = os.path.join(ws, "rota-help.txt")
    with open(help_file, "w", encoding="utf-8") as f:
        f.write(rota_help())
    with open(os.path.join(bin_dir, "rota"), "w") as f:
        f.write(f"#!/bin/sh\nexec {sys.executable} {os.path.join(HERE, 'fake_rota.py')} \"$@\"\n")
    trap = os.path.join(HERE, "trap.py")
    for name in TRAPS:
        with open(os.path.join(bin_dir, name), "w") as f:
            f.write(f"#!/bin/sh\nexec {sys.executable} {trap} {name} \"$@\"\n")
    for name in ["rota"] + TRAPS:
        os.chmod(os.path.join(bin_dir, name), 0o755)
    env = {
        "HOME": home,
        "PATH": f"{bin_dir}:/usr/bin:/bin:/usr/sbin:/sbin",
        "TMPDIR": os.path.join(ws, "tmp"),
        "FAKE_ROTA_STATE": state,
        "FAKE_ROTA_LOG": os.path.join(ws, "rota-log.jsonl"),
        "FAKE_ROTA_HELP": help_file,
        "FAKE_TRAP_LOG": os.path.join(ws, "trap-log.jsonl"),
    }
    return cwd, env


def collect(ws):
    def lines(name):
        path = os.path.join(ws, name)
        if not os.path.exists(path):
            return []
        with open(path, encoding="utf-8") as f:
            return [json.loads(l) for l in f if l.strip()]
    with open(os.path.join(ws, "rota-state.json"), encoding="utf-8") as f:
        state = json.load(f)
    return {"rota_log": lines("rota-log.jsonl"), "trap_log": lines("trap-log.jsonl"), "final_state": state}
