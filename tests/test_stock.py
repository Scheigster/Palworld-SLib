from pathlib import Path

import pytest
from lupa.lua54 import LuaRuntime


@pytest.fixture
def state():
    shared = {}

    def put(key, value):
        assert isinstance(key, str)
        assert value is None or isinstance(value, (str, bool, int))
        shared[key] = value

    def state():
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.globals().scripts = (Path(__file__).resolve().parents[1] / "Scripts").as_posix()
        lua.globals().get = shared.get
        lua.globals().put = put
        lua.execute("""
            package.path = scripts .. "/?.lua;" .. package.path
            ModRef = {GetSharedVariable=function(_, k) return get(k) end,
                      SetSharedVariable=function(_, k, v) put(k, v) end}
            api = require("SLib.inventory")
            stock = require("SLib.sphere_stock")
            ctx = {world="world", player="player", token=1, controller_id=2, pawn_id=3, box_id=4}
        """)
        return lua

    return state


@pytest.mark.parametrize("setter,reader", [("block_resize", "resize_blocked"), ("set_busy", "busy")])
def test_legacy_flags_are_owned_by_each_lua_state(state, setter, reader):
    a, b, observer = state(), state(), state()
    for first, last in ((a, b), (b, a)):
        first.globals().api[setter](True)
        last.globals().api[setter](True)
        observer.globals().api[setter](False)
        first.globals().api[setter](False)
        assert observer.globals().api[reader]()
        last.globals().api[setter](False)
        assert not observer.globals().api[reader]()


def test_stock_is_read_in_consumer_state_and_scoped_to_its_owner(state):
    source, client = state(), state()
    client.execute("""
        package.preload["Example.stock"] = function()
            return function(owner) assert(owner == ctx) return {PalSphere=amount} end
        end
        assert(not stock.reader(ctx))
    """)
    source.execute('stock.publish("Example.stock", ctx)')
    client.execute("""
        amount=7
        assert(stock.reader(ctx)(ctx).PalSphere == 7)
        amount=3
        assert(stock.reader(ctx)(ctx).PalSphere == 3)
        for k, v in pairs(ctx) do
            ctx[k]="different"
            assert(not stock.reader(ctx))
            ctx[k]=v
        end
        saved = stock.reader(ctx)
    """)
    source.execute('stock.publish("Example.stock", nil)')
    client.execute("assert(not stock.reader(ctx) and not saved(ctx))")


def test_capture_power_follows_game_tiers_including_hyper_before_ultra():
    lua = LuaRuntime()
    lua.globals().scripts = (Path(__file__).resolve().parents[1] / "Scripts").as_posix()
    lua.execute("""
        package.path = scripts .. "/?.lua;" .. package.path
        local spheres = require("SLib.spheres")
        local powers = {7, 14, 20, 27, 33, 38, 44, 50, 58, 64}
        assert(#spheres.list == #powers)
        assert(spheres.find("PalSphere_Tera").tier == 4)
        assert(spheres.find("PalSphere_Master").tier == 5)
        for tier, power in ipairs(powers) do assert(spheres.list[tier].power == power) end
    """)


def test_stock_uses_one_total_and_withdraws_only_the_publisher(state):
    a, b, c = state(), state(), state()
    c.execute("""
        package.loaded["A.stock"] = function() return {PalSphere=13} end
        package.loaded["B.stock"] = function() return {PalSphere=15} end
    """)
    for first, last, expected in ((a, b, 15), (b, a, 13)):
        a.globals().name, b.globals().name = "A.stock", "B.stock"
        first.execute("stock.publish(name, ctx)")
        last.execute("stock.publish(name, ctx)")
        c.execute('stock.publish("C.stock", nil)')
        first.execute("stock.publish(name, nil)")
        assert c.eval("stock.reader(ctx)(ctx).PalSphere") == expected
        last.execute("stock.publish(name, nil)")
        assert not c.eval("stock.reader(ctx)")
    a.execute('retire = stock.publish("A.stock",ctx)')
    c.execute("old = stock.reader(ctx)")
    a.execute('stock.publish("A.stock",ctx) retire()')
    c.execute("assert(not old(ctx) and stock.reader(ctx)(ctx).PalSphere == 13)")
    b.execute('ctx.pawn_id=9 stock.publish("B.stock",ctx)')
    c.execute("assert(stock.reader(ctx)(ctx).PalSphere == 13)")
    b.execute('ctx.pawn_id=3 stock.publish("B.stock",ctx)')
    c.execute("assert(stock.reader(ctx)(ctx).PalSphere == 15)")
    b.execute('stock.publish("B.stock",nil)')
    c.execute("assert(stock.reader(ctx)(ctx).PalSphere == 13)")


def test_scoped_operations_gestures_and_anchor_release(state):
    a, b, c = state(), state(), state()
    for runtime, name in zip((a, b, c), "ABC"):
        runtime.execute("s = api.session(..., ctx)", name)
    a.execute('assert(s:claim("Head") and s:gesture(true))')
    b.execute('assert(not s:claim("Head") and s:claim("Body") and not s:begin())')
    c.execute('assert(not s:gesture(true) and not s:claim("Head"))')
    a.execute('s:gesture(false)')
    b.execute('assert(s:begin() and not s:begin())')
    a.execute('assert(not s:begin() and not s:gesture(true))')
    c.execute('ctx.pawn_id=9 other=api.session("C",ctx) assert(other:begin() and other:claim("Head"))')
    b.execute('s:close()')
    a.execute('assert(s:begin() and not s:begin()) nextSession=api.session("A",ctx) assert(nextSession:begin()) s:close()')
    b.execute('s=api.session("B",ctx) assert(s:claim("Head") and not s:begin())')
    a.execute('nextSession:block_resize(true) nextSession:finish()')
    b.execute('assert(s:begin() and s:resize_blocked())')
    c.execute('assert(not other:resize_blocked() and not api.resize_blocked(ctx))')
    a.execute('nextSession:close()')
    b.execute('assert(not s:resize_blocked())')


@pytest.mark.parametrize("order", ["ABC", "CBA"])
def test_views_share_one_anchor_and_retire_pending_input(state, order):
    mods = {name: state() for name in order}
    for name, runtime in mods.items():
        runtime.execute("""
            local view = require("SLib.inventory_view")
            local function widget(id)
                return {IsValid=function() return true end, GetAddress=function() return id end,
                        IsVisible=function() return true end}
            end
            ctx.pc = widget(1)
            page = widget(2)
            function page:GetOwningPlayer() return ctx.pc end
            local canvas = widget(3)
            function canvas:GetCachedGeometry() return {} end
            function canvas:AddChildToCanvas(w) w.parent=self return widget(4) end
            local layout = require("SLib.inventory_layout")
            layout.open = function(ui)
                ui.tree,ui.canvas,ui.root_class=canvas,canvas,"CanvasPanel"
                ui.refs,ui.slate={},widget(5)
                function ui.slate:GetLocalSize() return {X=2000,Y=1125} end
            end
            local widgets = require("SLib.widgets")
            widgets.install = function() return true end
            widgets.construct = function()
                local w = widget(6)
                w.AddChildToCanvas = canvas.AddChildToCanvas
                function w:GetParent() return self.parent end
                function w:RemoveFromParent() self.parent=nil end
                return w
            end
            widgets.text = function() return nil end
            api.install_input = function(h) hooks=h end
            function ExecuteInGameThread(fn) queued=fn end
            function FindAllOf() return {page} end
            local name=...
            calls=0
            panel=view.new{
                owner=name, rows={1}, context=function() return ctx end,
                read=function(ui) ui.state={} return "same" end,
                draw=function(ui,row)
                    button=widget(7)
                    cell=view.cell(ui, {row=row, native=button}, "Test")
                end,
                click=function() return function() calls=calls+1 end end,
            }
            function poll() panel.poll(ctx,false,poll) end
            poll()
        """, name)
    a, b, c = (mods[name] for name in order)
    a.execute("assert(cell, 'cell') hooks.click(button) assert(queued, 'click')")
    b.execute("assert(not cell and api.busy())")
    c.execute("assert(not cell and api.busy())")
    a.execute("panel.close() queued() assert(not cell.panel.parent and calls==0)")
    b.execute("poll() assert(cell and not api.busy()) hooks.click(button) ctx.pawn_id=9 queued() assert(calls==0)")
    b.execute("poll()")
    c.execute("poll() assert(cell) hooks.click(button) queued() assert(calls==1)")
