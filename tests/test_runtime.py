from pathlib import Path

from lupa.lua54 import LuaRuntime

ROOT = Path(__file__).resolve().parents[1]


def test_modules_load_without_any_consumer_or_game():
    lua = LuaRuntime(unpack_returned_tuples=True)
    scripts = ROOT / "Scripts"
    lua.globals().path = scripts.as_posix()
    lua.execute('package.path = path .. "/?.lua"')
    assert lua.execute('return dofile(path .. "/main.lua").major') == 1
    for module in (scripts / "SLib").glob("*.lua"):
        lua.execute("assert(type(require(...)) == 'table')", "SLib." + module.stem)
    for file in (ROOT / "tools").rglob("*.lua"):
        lua.execute("assert(loadfile(...))", file.as_posix())


def test_projection_uses_viewport_units_and_rejects_points_outside():
    lua = LuaRuntime()
    lua.globals().path = (ROOT / "Scripts").as_posix()
    lua.execute("""
        package.path = path .. "/?.lua"
        local ue = require("SLib.ue4ss_read")
        local layout = {
            GetViewportSize=function() return {X=1920, Y=1080} end,
            GetViewportScale=function() return 1.5 end,
            ProjectWorldLocationToWidgetPosition=function(_,pc,point,out,relative)
                assert(relative)
                out.ScreenPosition = point
                return not point.behind
            end,
        }
        local w,h = ue.viewport(layout, {})
        assert(w==1280 and h==720)
        assert(ue.project(layout, {}, {X=900,Y=300}, w,h).X==900)
        assert(not ue.project(layout, {}, {X=1281,Y=300}, w,h))
        assert(not ue.project(layout, {}, {X=900,Y=300,behind=true}, w,h))
    """)


def test_bridge_observer_loads_the_library_without_a_consumer():
    import sys
    sys.path.insert(0, str(ROOT / "tools"))
    from slib_live import probe

    lua = LuaRuntime()
    lua.execute("""
        UEB = {streams=function()return {}end}
        package.path = ""
        function FindAllOf() return {} end
    """)

    def simulate(code):
        return lua.eval("function(...) return pcall(assert(load(...))) end")(code)

    ok, err = probe.observe(simulate, "world", "player")
    assert not ok and "Unexpected world or player" in err
    assert lua.eval("package.path") == ""
