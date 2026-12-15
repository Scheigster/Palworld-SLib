from pathlib import Path
import re

from . import bridge as live

ZERO = "0" * 32


def guid(value, *, allow_zero=False):
    if not isinstance(value, str) or not re.fullmatch("[0-9A-F]{32}", value) or (value == ZERO and not allow_zero):
        raise ValueError("Missing or invalid GUID")
    return value


def verify_saved_items(saved, instances):
    seen, containers = set(), set()
    for name, container in saved.items():
        key = guid(container["id"])
        if key in containers:
            raise ValueError("Shared inventory container")
        containers.add(key)
        for item in container["items"]:
            identity = item["created"], item["local"]
            if identity == (ZERO, ZERO):
                continue
            if item["count"] != 1 or identity in seen or instances.get(identity) != item["static"]:
                raise ValueError(f"Unresolved or duplicate dynamic item in {name}")
            seen.add(identity)


def verify_inventory(observed, saved, instances):
    if observed["inventory"] != saved:
        raise ValueError("Inventory differs between memory and save")
    verify_saved_items(saved, instances)
    eggs = {(row["created"], row["local"]): row["static"] for row in observed["eggs"]}
    if len(eggs) != len(observed["eggs"]) or eggs != {
            key: value for key, value in instances.items() if value.startswith("PalEgg_")}:
        raise ValueError("Dynamic egg instances differ between memory and save")


def observe(call, world, player, *, extension=None, **options):
    script = Path(__file__).with_suffix(".lua").as_posix()
    scripts = (live.ROOT / "Scripts").as_posix()
    params = ", ".join(f"{key}={live.lua_text(value)}" for key, value in options.items() if value is not None)
    loader = f"assert(loadfile({live.lua_text(extension)}))(driver)" if extension else ""
    return call(f"""
        assert(not next(UEB.streams()), "Active UEBridge streams")
        assert(not UEB.smart_utility_test or UEB.smart_utility_test().finished, "Active party test")
        local previous = package.path
        package.path = {live.lua_text(scripts + "/?.lua;")} .. previous
        local ok, adapter = pcall(require, "SLib.context")
        package.path = previous
        assert(ok, adapter)
        local driver = assert(loadfile({live.lua_text(script)}))()
        {loader}
        return driver.observe({{world={live.lua_text(world)}, player={live.lua_text(player)}, {params}}}, adapter.get_context())
    """)
