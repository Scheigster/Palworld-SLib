import sys
from contextlib import contextmanager
from pathlib import Path
from types import SimpleNamespace

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from slib_live import cursor, driver


class Desktop:
    def __init__(self):
        self.point = (-660, 350)
        self.stamp = 12
        self.focus = 3
        self.moves = []

    def GetCursorPos(self):
        return self.point

    def GetLastInputInfo(self):
        return self.stamp

    def GetForegroundWindow(self):
        return self.focus

    def SetCursorPos(self, point):
        self.moves.append(point)
        self.point = point


def test_restore_last_position_before_background_game_recenter():
    desktop = Desktop()
    check = cursor.watch_center(desktop, desktop, (1280, 704))
    desktop.point = (-300, 450)
    desktop.stamp += 1
    check()
    desktop.point = (1280, 704)
    check()
    check()
    assert desktop.moves == [(-300, 450)]


@pytest.mark.parametrize("reason", ["input", "focus", "nearby", "moved_again"])
def test_leave_user_cursor_alone(reason):
    desktop = Desktop()
    check = cursor.watch_center(desktop, desktop, (1280, 704))
    desktop.point = (1280, 704)
    if reason == "input":
        desktop.stamp += 1
    elif reason == "focus":
        desktop.focus = 7
    elif reason == "nearby":
        desktop.point = (1276, 704)
    else:
        positions = iter([(1280, 704), (1281, 702)])
        desktop.GetCursorPos = lambda: next(positions)
    check()
    assert not desktop.moves


def test_only_menu_calls_monitor_the_cursor_and_release_it_on_error(monkeypatch):
    protected = []

    @contextmanager
    def preserve(pid):
        protected.append(pid)
        try:
            yield
        finally:
            protected.pop()

    monkeypatch.setattr(cursor, "preserve", preserve)
    live = driver.Driver(SimpleNamespace(worlds={}, check_copy=lambda alias: None), [])
    live.game = SimpleNamespace(pid=42, is_running=lambda: True)
    live.request = lambda code: {"protected": list(protected)}
    assert live.step("status", None, "") == {"protected": []}
    assert live.step("escape", None, "") == {"protected": [42]}

    def timeout(code):
        raise TimeoutError()

    live.request = timeout
    with pytest.raises(TimeoutError):
        live.menu_call("open()")
    assert not protected
