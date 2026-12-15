from pathlib import Path

from lupa.lua54 import LuaRuntime


def test_stock_is_read_in_consumer_state_and_scoped_to_its_owner():
    shared = {}

    def state():
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.globals().scripts = (Path(__file__).resolve().parents[1] / "Scripts").as_posix()
        lua.globals().get = shared.get
        lua.globals().put = shared.__setitem__
        lua.execute("""
            package.path = scripts .. "/?.lua;" .. package.path
            ModRef = {GetSharedVariable=function(_, k) return get(k) end,
                      SetSharedVariable=function(_, k, v) put(k, v) end}
            stock = require("SLib.sphere_stock")
            ctx = {world="world", player="player", token=1, controller_id=2, pawn_id=3, box_id=4}
        """)
        return lua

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
