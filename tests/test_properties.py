from pathlib import Path

from hypothesis import given, strategies as st
from lupa.lua54 import LuaRuntime


def module():
    lua = LuaRuntime()
    scripts = Path(__file__).resolve().parents[1] / "Scripts"
    lua.execute('package.path = ... .. "/?.lua"', scripts.as_posix())
    return lua, lua.execute('return (require("SLib.item_transfer"))')


@given(st.lists(st.booleans(), min_size=1, max_size=50))
def test_only_current_ticket_can_release_transfer(actions):
    lua, transfer = module()
    gate = transfer.new(lambda: None)
    ticket = None
    for cancel in actions:
        if cancel:
            assert not gate.cancel(gate, "foreign")
            if ticket is not None:
                assert gate.cancel(gate, ticket)
                assert not gate.cancel(gate, ticket)
                ticket = None
        else:
            result = gate.stage(gate, lua.table(), lambda *_: True)
            assert (result is None) == (ticket is not None)
            if result is not None:
                ticket = result
