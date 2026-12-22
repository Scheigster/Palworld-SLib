from pathlib import Path

import pytest
from lupa.lua54 import LuaRuntime


@pytest.fixture
def move():
    lua = LuaRuntime()
    lua.globals().path = (Path(__file__).resolve().parents[1] / "Scripts").as_posix()
    lua.execute("""
        package.path = path .. "/?.lua"
        api = require("SLib.item_transfer")
        view = {scope="world:player:bag:box", bag={{id="ore",count=4,limit=10,address=7}},
            box={{id="ore",count=9,limit=10,address=8}}}
        calls = 0
        function send(a,b,n)
            calls = calls + 1
            assert(n==1 and not gate:commit(ticket))
            view.bag[1].count, view.box[1].count = 3, 10
            error("listener failed after acceptance")
        end
        gate = api.new(function() return view, send end)
        function prepare() return gate:prepare(view, "bag", 0, "box", 0, 3) end
        ticket = assert(prepare())
    """)
    return lua


def test_partial_move_is_confirmed_only_by_readback(move):
    move.execute("""
        assert(not prepare() and gate:commit(ticket)==1 and calls==1)
        assert(not gate:commit(ticket) and calls==1)
    """)


@pytest.mark.parametrize(
    "change",
    [
        "view.scope='other'",
        "view.box[1].address=9",
        "view.box[1].count=8",
        "view.bag[1].id='other'",
        "view.box[1]=nil",
        "view=nil",
        "assert(gate:cancel(ticket))",
    ],
)
def test_interrupted_move_consumes_ticket_without_sending(move, change):
    move.execute(change + "\nassert(not gate:commit(ticket) and not gate:commit(ticket) and calls==0)")


def test_refusal_never_retries(move):
    move.execute("""
        function send() calls=calls+1 return false end
        local n,reason=gate:commit(ticket)
        assert(not n and reason=="uncertain" and not prepare())
        assert(not gate:commit(ticket) and calls==1)
    """)


def test_deferred_readback_only_repeats_observation(move):
    move.execute("""
        function send() calls=calls+1 end
        assert(gate:dispatch(ticket))
        assert(not gate:cancel(ticket) and not gate:dispatch(ticket) and not prepare())
        local n,reason=gate:confirm(ticket,true)
        assert(not n and reason=="pending")
        view.bag[1].count, view.box[1].count = 3, 10
        assert(gate:confirm(ticket)==1 and not gate:confirm(ticket) and calls==1)
    """)


def test_delayed_callbacks_are_single_use_and_cancellable(move):
    move.execute("""
        local queue, results = {}, 0
        local function later(ms, fn) queue[#queue+1]=fn end
        local function read(owner) return owner.value end
        local function done(value, owner, attempt, ok)
            assert(value==2 and attempt==2 and ok)
            results=results+1
        end
        local function check(n) return n==2 end
        local cancel=api.observe(later, {1,2}, read, check, done)
        queue[1]({value=1})
        queue[1]({value=2})
        queue[2]({value=2})
        queue[2]({value=2})
        assert(results==1 and #queue==2)
        cancel=api.observe(later,{1,2},read,check,done)
        cancel()
        queue[3]({value=1})
        assert(#queue==3)
    """)


def test_changed_session_during_readback_is_terminal(move):
    move.execute("""
        function send() calls=calls+1 end
        assert(gate:dispatch(ticket))
        view.scope="other"
        local n,reason=gate:confirm(ticket,true)
        assert(not n and reason=="uncertain")
        view.scope="world:player:bag:box"
        assert(not gate:confirm(ticket) and not prepare() and calls==1)
    """)


def test_cancellation_inside_read_discards_the_in_flight_result(move):
    move.execute("""
        local run, cancel
        cancel=api.observe(function(_,fn) run=fn end,{1},function() cancel() return 1 end,
            function() return true end,function() error("stale confirmation") end)
        run()
    """)
