"""Undo Palworld's cursor warp during background menu automation."""
from contextlib import contextmanager
import ctypes
import threading
import time


def watch_center(api, gui, center):
    foreground = gui.GetForegroundWindow()
    previous, stamp = api.GetCursorPos(), api.GetLastInputInfo()

    def check():
        nonlocal previous, stamp
        if gui.GetForegroundWindow() != foreground:
            return False
        point, latest = api.GetCursorPos(), api.GetLastInputInfo()
        # SetCursorPos, unlike physical mouse input, leaves LASTINPUTINFO unchanged.
        if point == center and previous != center and stamp == latest:
            if (api.GetCursorPos() == point and api.GetLastInputInfo() == stamp
                    and gui.GetForegroundWindow() == foreground):
                api.SetCursorPos(previous)
                return True
        previous, stamp = point, latest
        return True

    return check


def _monitor(pid, ready, finished):
    import win32api
    import win32gui
    import win32process

    def game_window(hwnd, matches):
        if (win32gui.GetClassName(hwnd) == "UnrealWindow" and win32gui.IsWindowVisible(hwnd)
                and win32process.GetWindowThreadProcessId(hwnd)[1] == pid):
            matches.append(hwnd)
        return True

    try:
        # Use physical pixels only on this short-lived thread, including mixed-DPI displays.
        ctypes.windll.user32.SetThreadDpiAwarenessContext(ctypes.c_void_p(-4))
        windows = []
        win32gui.EnumWindows(game_window, windows)
        if len(windows) != 1:
            return
        hwnd = windows[0]
        if win32gui.IsIconic(hwnd) or win32gui.GetForegroundWindow() == hwnd:
            return
        _, _, width, height = win32gui.GetClientRect(hwnd)
        center = win32gui.ClientToScreen(hwnd, (width // 2, height // 2))
        check = watch_center(win32api, win32gui, center)
        ready.set()
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline and check():
            if finished.is_set():
                # The input mode can change just after UEBridge acknowledges the request.
                deadline = min(deadline, time.monotonic() + 0.35)
            time.sleep(0.002)
    except win32api.error:
        # A window can disappear during a level transition.
        return
    finally:
        ready.set()


@contextmanager
def preserve(pid):
    ready, finished = threading.Event(), threading.Event()
    worker = threading.Thread(target=_monitor, args=(pid, ready, finished), daemon=True)
    worker.start()
    try:
        ready.wait(timeout=1)
        yield
    finally:
        finished.set()
        worker.join()
