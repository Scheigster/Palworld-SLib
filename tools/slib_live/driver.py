"""Drive reserved solo copies through Palworld's native menus."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import time
import tomllib
import uuid

from . import bridge, cursor
from .saves import world_name


SOLO_UID = "0" * 31 + "1"


class Config:
    def __init__(self, path):
        with path.open("rb") as stream:
            config = tomllib.load(stream)
        self.worlds = config["worlds"]
        names, ids = set(), set()
        for alias, world in self.worlds.items():
            name, guid = world["name"], world["guid"]
            if not name or not re.fullmatch("[0-9A-F]{32}", guid):
                raise ValueError(f"Invalid world entry {alias}")
            if name in names or guid in ids:
                raise ValueError("Duplicate world name or GUID")
            names.add(name)
            ids.add(guid)
        game = {key: Path(os.path.expandvars(value)) for key, value in config["game"].items()}
        self.game_dir = game["installation"]
        self.exe = self.game_dir / bridge.GAME_EXE
        self.ue4ss = self.game_dir / game["ue4ss"]
        self.oodle, self.steam = game["oodle"], game["steam"]
        self.saves = game["saves"].resolve()
        self.artifacts = game["artifacts"].resolve()
        if self.artifacts.is_relative_to(self.saves) or "savegames" in self.artifacts.as_posix().lower().split("/"):
            raise ValueError("Reports must be outside SaveGames")

    def files(self, alias):
        world = self.worlds[alias]
        folder = (self.saves / world["guid"]).resolve(strict=True)
        if folder.parent != self.saves or folder.name != world["guid"]:
            raise ValueError("Unexpected copy folder")
        return folder / "Level.sav", folder / f"Players/{SOLO_UID}.sav", folder / "LevelMeta.sav"

    def check_copy(self, alias):
        files = self.files(alias)
        if not all(file.is_file() for file in files):
            raise ValueError(f"Incomplete copy {alias}")
        if world_name(bridge.decompress(self.oodle, files[2].read_bytes())) != self.worlds[alias]["name"]:
            raise ValueError(f"Unexpected copy name for {alias}")


def wait_for(read, phase, timeout=60):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        value = read()
        if value:
            return value
        time.sleep(0.25)
    raise TimeoutError(f"Timed out waiting for {phase}")


def navigate(config, step, command, targets, restart=None, *, expected_session=None):
    aliases = {world["guid"]: alias for alias, world in config.worlds.items()}

    def run(action, alias=None, session=""):
        def attempt():
            result = step(action, alias, session)
            if result.get("waiting"):
                return None
            if result.get("done") is not True:
                raise ValueError(f"Missing acknowledgement for {action}")
            return result
        return wait_for(attempt, action)

    def observe(expected=None, leaving=False):
        result = step("status", None, "")
        if result.get("waiting"):
            return None
        if result.get("title"):
            return result if expected is None else None
        alias = aliases.get(result["world"])
        if not alias or (expected and alias != expected):
            raise ValueError("Unexpected loaded world, check the reserved copy")
        if leaving:
            return None
        if expected and result.get("menu"):
            return None
        return dict(result, alias=alias)

    state = wait_for(observe, "initial session")
    if expected_session and state.get("session") != expected_session:
        raise ValueError("Session changed before navigation")
    if command in ("doctor", "status"):
        return state
    if command == "load" and not state.get("title"):
        raise ValueError("Load requires the title")
    if command in ("reload", "switch", "title") and state.get("title"):
        raise ValueError("Expected a loaded copy")
    if command == "reload":
        targets = [state["alias"]]
    for target in targets or [None]:
        source = state.get("alias")
        if source:
            if state.get("menu"):
                raise ValueError("Close the current menu")
            run("escape", source, state["session"])
            run("return", source, state["session"])
            state = wait_for(lambda: observe(leaving=True), "title")
        if command == "restart":
            run("quit", source)
            restart()
            state = wait_for(observe, "new title")
            if not state.get("title"):
                raise ValueError("Expected title after restart")
        if target:
            run("open", target)
            run("select", target)
            run("start", target)
            state = wait_for(lambda: observe(target), target)
    return state


def saved(files, baseline, previous):
    current = bridge.signature(files)
    return current == previous and all(
        size and stamp > old[0] for (stamp, size), old in zip(current, baseline, strict=True)
    )


def process(config):
    return bridge.game_process(config.exe)


class Driver:
    def __init__(self, config, events, scripts=None, module="SLib.context"):
        self.scripts = scripts or bridge.ROOT / "Scripts"
        self.module = module
        self.config = config
        self.events = events
        self.started = time.monotonic()
        self.calls = 0

    def record(self, action, **data):
        self.events.append(dict(action=action, elapsed=round(time.monotonic() - self.started, 3), **data))

    def attach(self, game):
        if game is None:
            raise ValueError("Palworld is not running")
        self.game = game
        self.phase = "connect"
        self.config.game_pid = game.pid
        self.request = bridge.connect(self.config, timeout=30)
        self.record("connected", pid=game.pid)

    def call(self, code):
        if not self.game.is_running():
            raise ValueError("Palworld process changed")
        self.calls += 1
        return self.request(code)

    def menu_call(self, code):
        with cursor.preserve(self.game.pid):
            return self.call(code)

    def verify_exit(self, alias, files, baseline):
        previous = None

        def check():
            nonlocal previous
            if saved(files, baseline, previous):
                return True
            previous = bridge.signature(files)

        wait_for(check, "fresh exit save", 20)
        self.config.check_copy(alias)
        self.exit_stamp = previous
        self.record("exit-save", copy=alias, files=previous)

    def step(self, action, alias, session):
        config = self.config
        world = config.worlds.get(alias, {})
        if action in ("escape", "open", "start", "return"):
            config.check_copy(alias)
        if action == "return":
            files = config.files(alias)
            baseline = bridge.signature(files)
        args = [action, world.get("name", ""), world.get("guid", ""), session,
                self.scripts.as_posix(), (bridge.ROOT / "Scripts").as_posix(), self.module]
        params = ",".join(map(bridge.lua_text, args))
        script = bridge.lua_text(Path(__file__).with_suffix(".lua").as_posix())
        self.phase = action
        ttl = 30 if action == "status" else 5
        call = self.menu_call if action in ("escape", "open", "select", "start", "return") else self.call
        result = call(f"assert(os.time() < {int(time.time()) + ttl}); return assert(loadfile({script}))({params})")
        if not isinstance(result, dict):
            raise ValueError("Missing bridge result")
        self.record(action, copy=alias, result=result)
        if action == "return" and result.get("done"):
            self.verify_exit(alias, files, baseline)
        return result

    def restart(self):
        config = self.config
        self.phase = "restart"
        self.game.wait(timeout=45)
        import psutil

        def stopped():
            return not any(p.info["name"] in ("Palworld.exe", config.exe.name)
                           for p in psutil.process_iter(["name"]))

        wait_for(stopped, "Palworld exit")
        bridge.check_build(config.exe)
        subprocess.Popen([str(config.steam), "-applaunch", "1623730"],
                         creationflags=subprocess.CREATE_NO_WINDOW)
        game = wait_for(lambda: process(config), "Steam launch", 90)
        log = config.ue4ss / "UE4SS.log"

        def ready():
            if not game.is_running():
                raise ValueError("Palworld exited during startup")
            return (log.exists() and log.stat().st_mtime >= game.create_time()
                    and b"[UEBridge] v1.2.0 ready" in log.read_bytes()
                    and bridge.foreground_pid() != game.pid)

        wait_for(ready, "background UEBridge", 90)
        self.attach(game)


def execute(config, args, driver, scenarios):
    from importlib.metadata import version

    command = args.command
    targets = getattr(args, "targets", [])
    if version("ue4ss-bridge") != "1.2.0":
        raise ValueError("Install tools/live-test-requirements.txt")
    if not config.steam.is_file() or not (config.ue4ss / "Mods/UEBridge/enabled.txt").is_file():
        raise ValueError("Check Steam and UEBridge installation")
    bridge.check_build(config.exe)
    for alias in (config.worlds if command == "doctor" else targets):
        config.check_copy(alias)
    game = process(config)
    if command == "doctor" and game is None:
        return "offline"
    with bridge.reserve(config.ue4ss):
        driver.attach(game)

        def travel(operation, copies, **kwargs):
            return navigate(config, driver.step, operation, copies, driver.restart, **kwargs)

        if command in ("snapshot", "wait-save", "run", "diff"):
            scenario = args.scenario if command == "run" else command
            if command == "diff":
                scenario = "snapshot"
            folder = scenarios.location(config.artifacts, args.label)
            runner = scenarios.Scenario(driver, travel, folder, scenario)
            result = runner.run(getattr(args, "other", None))
            if command == "diff":
                return scenarios.compare(config, [args.baseline, args.label], driver)
            return f"{scenario} {args.label} | {result}"
        state = travel(command, targets)
        return state.get("alias", "title") + (" (menu)" if state.get("menu") else "")


def main(root, scenarios, module="SLib.context"):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, default=root / "live.local.toml")
    output = parser.add_mutually_exclusive_group()
    output.add_argument("--json", action="store_true")
    output.add_argument("--verbose", action="store_true")
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("doctor", "status", "title", "reload"):
        commands.add_parser(name)
    for name in ("load", "restart", "switch"):
        commands.add_parser(name).add_argument("targets", nargs="+" if name == "switch" else 1)
    for name in ("snapshot", "wait-save"):
        commands.add_parser(name).add_argument("label", nargs="?")
    commands.add_parser("replay").add_argument("label")
    if hasattr(scenarios, "commands"):
        scenarios.commands(commands)
    diff = commands.add_parser("diff")
    diff.add_argument("baseline")
    diff.add_argument("comparison", nargs="?")
    run = commands.add_parser("run")
    run.add_argument("scenario", choices=scenarios.SCENARIOS)
    run.add_argument("--other")
    run.add_argument("--label")
    args = parser.parse_args()
    if args.command == "run" and bool(args.other) != (args.scenario in scenarios.ISOLATION):
        parser.error("--other is required only for isolation scenarios")
    targets = getattr(args, "targets", [])
    start = time.monotonic()
    report = dict(command=args.command, targets=targets, events=[])
    if args.command == "run":
        report.update(scenario=args.scenario, other=args.other)
    if args.command == "diff" or hasattr(args, "audit"):
        report.update(baseline=args.baseline, comparison=args.comparison)
    driver = None
    path = None
    try:
        config = Config(args.config)
        config.artifacts.mkdir(parents=True, exist_ok=True)
        path = config.artifacts / (time.strftime("%Y%m%d-%H%M%S-") + uuid.uuid4().hex[:8] + ".json")
        if any(target not in config.worlds for target in targets):
            raise ValueError("Unknown copy alias")
        driver = Driver(config, report["events"], root / "Scripts", module)
        if args.command == "replay":
            report["archive"] = args.label
            report["state"] = scenarios.replay(scenarios.location(config.artifacts, args.label), config.oodle)
        elif hasattr(args, "audit"):
            driver.phase = "verify"
            report["state"] = args.audit(scenarios.location(config.artifacts, args.baseline),
                                         scenarios.location(config.artifacts, args.comparison), config.oodle)
        elif args.command == "diff" and args.comparison:
            report["state"] = scenarios.compare(config, [args.baseline, args.comparison], driver)
        else:
            if args.command in ("run", "snapshot", "wait-save", "diff"):
                args.label = getattr(args, "label", None) or path.stem
                report["archive"] = args.label
            report["state"] = execute(config, args, driver, scenarios)
    except Exception as error:
        report["error"] = str(error) or type(error).__name__
        report["phase"] = getattr(driver, "phase", "preflight")
    report.update(seconds=round(time.monotonic() - start, 2), calls=getattr(driver, "calls", 0))
    if path:
        path.write_text(json.dumps(report, indent=2), encoding="utf-8")
    summary = {k: v for k, v in report.items() if k != "events"}
    if args.json:
        print(json.dumps(dict(summary, report=str(path))))
    else:
        if args.verbose:
            for event in report["events"]:
                print(event)
        verdict = ("FAIL " + report["phase"] + " " + (report["error"] or "Unknown error").splitlines()[0][:200]
                   if "error" in report else "PASS " + report["state"])
        print(f"{verdict} | {report['seconds']}s | {report['calls']} Lua | {path}")
    return int("error" in report)
