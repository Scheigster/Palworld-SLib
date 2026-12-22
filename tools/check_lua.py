"""Run the pinned LuaLS check without installing tools in the game."""

import argparse
import hashlib
import json
from pathlib import Path
import platform
import shutil
import subprocess
import sys
from urllib.request import urlopen

import os

ROOT = Path(os.environ.get("QUALITY_ROOT", Path(__file__).resolve().parents[1]))

CACHE = ROOT / ".tmp"
VERSION = "3.19.4"
ARCHIVES = {
    "win32": ("win32-x64.zip", "2e4c5e5bf7c0efc88af194c16e5defe2bda684ed9c26bdcdfeb8408ca889e95c"),
    "linux": ("linux-x64.tar.gz", "a43117ea088ff99c5b312e57c2d491d5fe4d31c9014550778d95aee1e356a558"),
}
UE4SS = "b35c8f212044dd8159ccc5c6e43f878280230a69"


def fetch(url: str, target: Path, digest: str):
    if target.exists() and hashlib.sha256(target.read_bytes()).hexdigest() == digest:
        return
    with urlopen(url, timeout=60) as response:
        data = response.read()
    if hashlib.sha256(data).hexdigest() != digest:
        raise SystemExit(f"SHA-256 mismatch for {url}")
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(data)


def install():
    if sys.platform not in ARCHIVES or platform.machine().lower() not in {"amd64", "x86_64"}:
        raise SystemExit("The pinned LuaLS setup supports Windows and Linux x64.")
    suffix, digest = ARCHIVES[sys.platform]
    name = f"lua-language-server-{VERSION}-{suffix}"
    folder = CACHE / f"luals-{VERSION}-{sys.platform}"
    binary = folder / "bin" / ("lua-language-server.exe" if sys.platform == "win32" else "lua-language-server")
    if not binary.exists():
        fetch(f"https://github.com/LuaLS/lua-language-server/releases/download/{VERSION}/{name}", CACHE / name, digest)
        shutil.unpack_archive(CACHE / name, folder)
    fetch(
        f"https://raw.githubusercontent.com/UE4SS-RE/RE-UE4SS/{UE4SS}/assets/Mods/shared/Types.lua",
        CACHE / "ue4ss/Types.lua",
        "bec156fddec466211edf16d840e0777e5b01c86f3fcbe9b84bab7534a433a350",
    )
    return binary


def run(root: Path, level: str, report: Path | None = None):
    binary = install()
    config = json.loads((root / ".luarc.json").read_text())
    libraries = config["workspace.library"]
    dependency = "../Palworld-SLib/Scripts"
    if dependency in libraries:
        scripts = Path(os.environ.get("SLIB_ROOT", ROOT.parent / "Palworld-SLib")) / "Scripts"
        if not (scripts / "SLib/version.lua").is_file():
            raise SystemExit(f"Missing SLib sources at {scripts}. Set SLIB_ROOT to the checkout.")
        libraries[libraries.index(dependency)] = scripts.resolve().as_posix()
    libraries[libraries.index(".tmp/ue4ss")] = (CACHE / "ue4ss").as_posix()
    path = root / ".tmp/check.json"
    path.parent.mkdir(exist_ok=True)
    path.write_text(json.dumps(config), encoding="utf-8")
    command = [binary, f"--check={root}", f"--configpath={path}", f"--checklevel={level}"]
    if report:
        command.extend(["--quiet", "--check_format=json", f"--check_out_path={report}"])
    return subprocess.call(command, cwd=root)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--warnings", action="store_true", help="Include non-blocking diagnostics and fail on warnings."
    )
    parser.add_argument("project", nargs="?", default=".")
    args = parser.parse_args()
    return run(Path(args.project).resolve(), "Warning" if args.warnings else "Error")


if __name__ == "__main__":
    sys.exit(main())
