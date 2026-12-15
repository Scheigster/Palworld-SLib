"""Read-only inventory checks and archived observations."""
import hashlib
import json
import re
import time

from . import bridge, probe, saves

UID = "0" * 31 + "1"
PLAYER = "0-0-0-1"


def changes(before, after):
    if before["world"] != after["world"]:
        raise ValueError("Cannot compare inventories from different worlds")

    def slots(state):
        result = {}
        for name, bag in state["inventory"].items():
            result[name] = [bag["id"], bag["capacity"]]
            for item in bag["items"]:
                result[f"{name}[{item['slot']}]"] = item
        return result

    left, right = slots(before), slots(after)
    return {key: [left.get(key), right.get(key)] for key in sorted(left.keys() | right.keys())
            if left.get(key) != right.get(key)}


def location(root, name):
    if (not re.fullmatch(r"[a-zA-Z0-9_-]{1,80}", name)
            or re.fullmatch("con|prn|aux|nul|com[0-9]|lpt[0-9]", name, re.I)):
        raise ValueError("Invalid archive label")
    folder = root / name
    if folder.resolve() != root.resolve() / name:
        raise ValueError("Archive link outside report directory")
    return folder


def hashes(folder):
    result = {}
    for file in folder.rglob("*"):
        if file.is_file() and file != folder / "manifest.json":
            with file.open("rb") as stream:
                result[file.relative_to(folder).as_posix()] = hashlib.file_digest(stream, "sha256").hexdigest()
    return result


def seal(folder, scenario, worlds):
    manifest = dict(scenario=scenario, worlds=worlds, files=hashes(folder))
    with (folder / "manifest.json").open("x", encoding="utf-8") as stream:
        json.dump(manifest, stream, indent=2)


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def open_archive(folder):
    manifest = read(folder / "manifest.json")
    if manifest["files"] != hashes(folder):
        raise ValueError("Archive files changed since capture")
    return manifest


def check_session(world, before, after):
    session = before["session"]
    if (session != after["session"] or session["world"] != world or session["player"] != PLAYER):
        raise ValueError("Unexpected session across inventory capture")


def decode(folder, world, oodle):
    level, user, meta = (bridge.decompress(oodle, (folder / name).read_bytes())
                         for name in ("Level.sav", f"{UID}.sav", "LevelMeta.sav"))
    if saves.world_name(meta) != world["name"]:
        raise ValueError("Archive copy name mismatch")
    return level, user


def verify_observation(observation, bags, instances, *, pending_exit=False):
    # World eggs can respawn on load. The exit file must verify the live set.
    if pending_exit:
        if observation["inventory"] != bags:
            raise ValueError("Inventory differs between memory and save")
        probe.verify_saved_items(bags, instances)
    else:
        probe.verify_inventory(observation, bags, instances)


def verify_inventory(level, user, world, observations, pending_exit):
    containers = saves.container_records(level)
    bags = saves.inventory(containers, user, UID)
    instances, _ = saves.dynamic_items(level, containers)
    probe.verify_saved_items(bags, instances)
    if observations:
        before, after = observations
        check_session(world["guid"], before, after)
        for observation in observations:
            verify_observation(observation, bags, instances, pending_exit=pending_exit)
    return dict(world=world["guid"], inventory=bags)


def inventory(folder, world, oodle, *, observations=(), pending_exit=False):
    return verify_inventory(*decode(folder, world, oodle), world, observations, pending_exit)


def check_isolation(source, other, absent=()):
    if source["world"] == other["world"] or source["inventory"] == other["inventory"]:
        raise ValueError("Isolation needs distinct worlds and distinguishable inventories")


def observations(folder):
    return [read(folder / name) for name in ("before.json", "after.json")]


def same(source, current):
    delta = changes(source, current)
    if delta:
        raise ValueError(f"Inventory changed at {next(iter(delta))} ({len(delta)} changes)")


def write(path, value):
    with path.open("x", encoding="utf-8") as stream:
        json.dump(value, stream, indent=2)


def capture(config, alias, folder, *, fresh=False, expected=None):
    files = config.files(alias)
    reference = bridge.signature(files)
    deadline = time.monotonic() + (95 if fresh else 5)
    while time.monotonic() < deadline:
        stamp = bridge.signature(files)
        if expected is not None and stamp != expected:
            raise ValueError("Exit save changed before capture")
        if not fresh or all(now[0] > old[0] for now, old in zip(stamp, reference)):
            time.sleep(0.35 if fresh else 0.05)
            if bridge.copy_snapshot(files, folder, config.oodle, stamp) is not None:
                return
        time.sleep(0.25)
    raise TimeoutError("No complete stable save")


def compare(config, labels, driver):
    states = []
    for label in labels:
        folder = location(config.artifacts, label)
        manifest = open_archive(folder)
        if manifest["scenario"] not in ("snapshot", "wait-save"):
            raise ValueError("Diff requires snapshots or wait-save captures")
        states.append(inventory(folder / "source", manifest["worlds"]["source"], config.oodle))
    delta = changes(*states)
    driver.record("diff", changes=delta)
    return f"{len(delta)} inventory changes" + (f", first {next(iter(delta))}" if delta else "")


class Scenario:
    def __init__(self, driver, navigate, folder, scenario):
        self.driver = driver
        self.config = driver.config
        self.navigate = navigate
        self.folder = folder
        self.scenario = scenario

    def current(self):
        state = self.navigate("status", [])
        if state.get("title") or state.get("menu"):
            raise ValueError("Load a reserved copy with menus closed")
        self.config.check_copy(state["alias"])
        return state

    def confirm(self, state):
        if self.current()["session"] != state["session"]:
            raise ValueError("Session changed during capture")

    def leave(self, state, stage):
        self.confirm(state)
        self.navigate("title", [], expected_session=state["session"])
        capture(self.config, state["alias"], self.folder / stage, expected=self.driver.exit_stamp)

    def capture_bag(self, state, stage, observe, fresh):
        folder = self.folder / stage
        self.driver.phase = stage
        before = observe(self.driver.call, state["world"], PLAYER)
        capture(self.config, state["alias"], folder, fresh=fresh)
        write(folder / "before.json", before)
        self.confirm(state)
        after = observe(self.driver.call, state["world"], PLAYER)
        write(folder / "after.json", after)
        self.driver.phase = stage
        return folder, (before, after)
