import argparse
from contextlib import contextmanager
import ctypes
import hashlib
import json
import os
from pathlib import Path
import re
import struct


ROOT = Path(__file__).resolve().parents[2]
GAME_EXE = Path("Pal/Binaries/Win64/Palworld-Win64-Shipping.exe")
BUILD = "034664f448e5f425a3bc6418e333dfae04671a861b9dfb699bb87e4bdb3ae1c2"


def decompress(path, raw):
    size, compressed, header = struct.unpack_from("<II4s", raw)
    if header != b"PlM1" or not 0 < size < 200_000_000 or compressed != len(raw) - 12:
        raise ValueError("Invalid PlM1 save header")
    oodle = ctypes.CDLL(str(path)).OodleLZ_Decompress
    pointer = ctypes.c_void_p
    count = ctypes.c_ssize_t
    oodle.argtypes = [pointer, count, pointer, count, ctypes.c_int, ctypes.c_int,
                      ctypes.c_int, pointer, count, pointer, pointer, pointer, count, ctypes.c_int]
    oodle.restype = count
    out = ctypes.create_string_buffer(size)
    if oodle(raw[12:], compressed, out, size, 1, 0, 0, None, 0, None, None, None, 0, 3) != size:
        raise ValueError("Oodle decompression failed")
    if out.raw[:4] != b"GVAS":
        raise ValueError("Invalid GVAS payload")
    return out.raw


def signature(files):
    return tuple((stat.st_mtime_ns, stat.st_size) for stat in (file.stat() for file in files))


def copy_snapshot(files, folder, oodle, expected_stamp=None):
    stamp = signature(files)
    if expected_stamp is not None and stamp != expected_stamp:
        return None
    contents = [file.read_bytes() for file in files]
    if stamp != signature(files) or any(len(raw) != meta[1] for raw, meta in zip(contents, stamp)):
        return None
    folder.mkdir()
    for file, raw in zip(files, contents):
        (folder / file.name).write_bytes(raw)
    return tuple(decompress(oodle, raw) for raw in contents)


def foreground_pid():
    user32 = ctypes.WinDLL("user32", use_last_error=True)
    user32.GetForegroundWindow.restype = ctypes.c_void_p
    user32.GetWindowThreadProcessId.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_ulong)]
    pid = ctypes.c_ulong()
    if not user32.GetWindowThreadProcessId(user32.GetForegroundWindow(), ctypes.byref(pid)):
        raise OSError("Could not verify which window has focus")
    return pid.value


def lua_text(value):
    return json.dumps(value, ensure_ascii=False)


def world_and_player(args):
    world = args.copy.resolve(strict=True)
    if not re.fullmatch(r"[A-Fa-f0-9]{32}", world.name):
        raise ValueError("Pass the folder of a dedicated world copy")
    player_words = [int.from_bytes(bytes.fromhex(args.uid)[i:i + 4], "big", signed=True)
                    for i in range(0, 16, 4)]
    return world, "-".join(map(str, player_words))


def check_mailbox(data):
    # The bridge client deletes old replies before sending a request.
    if any((data / name).exists() for name in ("request.json", "request.tmp", "response.json", "response.tmp")):
        raise ValueError("UEBridge mailbox is busy")
    trace = data / "lastop.log"
    if trace.exists() and not trace.read_text(encoding="utf-8").startswith("idle"):
        raise ValueError("UEBridge is busy")


@contextmanager
def reserve(ue4ss):
    """Keep cooperating clients out of the same single-request mailbox."""
    import msvcrt

    with (ue4ss / "bridge/smartutility.lock").open("a+b") as lock:
        lock.seek(0)
        try:
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        except OSError as error:
            raise ValueError("UEBridge is reserved by another test") from error
        yield


def check_build(exe):
    with exe.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    if digest != BUILD:
        raise ValueError(f"Unsupported Palworld build (SHA-256 {digest})")


def game_process(exe):
    import psutil

    games = [p for p in psutil.process_iter(["name"]) if p.info["name"] == exe.name]
    if not games:
        return None
    if len(games) != 1 or Path(games[0].exe()) != exe:
        raise ValueError("Unexpected Palworld process")
    return games[0]


def connect(args, timeout=5):
    exe = args.game_dir / GAME_EXE
    check_build(exe)
    game = game_process(exe)
    if game is None or game.pid != args.game_pid:
        raise ValueError("Unexpected Palworld process")
    from ue4ss_bridge.server import BridgeError, eval_lua, request

    data = args.ue4ss.resolve(strict=True) / "bridge"
    os.environ["UE4SS_BRIDGE_DATA_DIR"] = str(data)
    os.environ["UE4SS_BRIDGE_GAME_DIR"] = str(args.game_dir.resolve(strict=True))

    def background():
        if not game.is_running():
            raise ValueError("Palworld process changed")
        if foreground_pid() == args.game_pid:
            raise ValueError("Palworld has focus. Test stopped.")

    def call(code):
        background()
        check_mailbox(data)
        try:
            response = eval_lua(code, timeout=timeout)
        except BridgeError as error:
            raise ValueError(str(error)) from error
        background()
        if response.get("protocol") != 3 or not response["ok"]:
            raise ValueError(response.get("error") or "Unsupported UEBridge response")
        return response["result"]

    background()
    check_mailbox(data)
    try:
        ready = request("hello", timeout=5)
    except BridgeError as error:
        raise ValueError(str(error)) from error
    if ready.get("protocol") != 3 or not ready.get("ok"):
        raise ValueError("UEBridge protocol 3 is required")
    return call


def arguments(description):
    parser = argparse.ArgumentParser(description=description)
    for name in ("copy", "ue4ss", "game-dir", "oodle", "artifacts"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument("--game-pid", type=int, required=True)
    parser.add_argument("--uid", default="00000000000000000000000000000001")
    parser.add_argument("--timeout", type=int, default=95, choices=range(10, 161), metavar="10..160")
    return parser
