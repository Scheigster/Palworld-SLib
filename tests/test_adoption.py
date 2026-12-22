from pathlib import Path

from lupa.lua54 import LuaRuntime

ROOT = Path(__file__).resolve().parents[1]


def runtime():
    lua = LuaRuntime()
    lua.globals().root = ROOT.as_posix()
    lua.execute('package.path = root .. "/Scripts/?.lua"')
    return lua


def test_recover_only_valid_committed_records(tmp_path):
    lua = runtime()
    lua.globals().path = (tmp_path / "state.json").as_posix()
    lua.execute("""
        local journal = require("SLib.journal")
        local function valid(t) return t.version == 1 end
        assert(journal.load(path, valid) == nil)
        assert(journal.save(path, {version=1, n=math.maxinteger}, valid))
        assert(os.rename(path, path .. ".bak"))
        assert(io.open(path .. ".tmp","wb")):write('{"version":1,"n":0}'):close()
        assert(journal.load(path, valid).n == math.maxinteger)
        assert(journal.read(path).n == math.maxinteger)
        assert(not journal.save(path, {version=2}, valid))
        assert(journal.save(path, {version=1, n=7}, valid, true))
        assert(journal.read(path .. ".bak").n == math.maxinteger)
        assert(io.open(path, "wb")):write('{"version":2}'):close()
        assert(not pcall(journal.load, path, valid))
        assert(not journal.save(path, {version=1}, valid))
        assert(journal.read(path).version == 2)
        assert(os.remove(path))
        assert(not pcall(journal.load, path, function() error("wrong schema") end))
        assert(journal.read(path .. ".bak").n == math.maxinteger)
    """)


def test_refuse_non_data_and_preserve_last_commit(tmp_path):
    lua = runtime()
    lua.globals().path = (tmp_path / "state.json").as_posix()
    lua.execute("""
        local journal = require("SLib.journal")
        local function valid(t) return t.id == "safe" end
        local function save(value)
            return journal.save(path, {id="safe", value=value}, valid)
        end
        assert(save("original"))
        local called = false
        local proxy = setmetatable({}, {__pairs=function() called=true return next,{},nil end})
        local cycle = {}
        cycle[1] = cycle
        for _,value in ipairs({proxy, io.stdout, cycle, math.huge, print, ("A"):rep(1024*1024)}) do
            assert(not save({child=value}))
        end
        assert(not called)
        local rename = os.rename
        os.rename = function(from, to)
            if from == path .. ".tmp" then return false end
            return rename(from, to)
        end
        assert(not save("uncommitted"))
        assert(journal.load(path, valid).value == "original")
    """)


def test_localization_fallback_and_decimal_format():
    runtime().execute("""
        local i18n = require("SLib.i18n")
        local t = i18n.catalog({title={"Case %d", "Slot %d"}, hint={[2]="Choose %s"},
            bad={"%d","Use %s"}, missing={"%d","%d"}}, {"fr","en"}, "en")
        assert(t("FR_ca", "title", 2) == "Case 2")
        assert(t("pt-BR", "title", 2) == "Slot 2")
        assert(t("fr", "hint", "A") == "Choose A")
        assert(t("fr", "bad", "X") == "Use X")
        assert(t("fr", "missing", "X") == "missing")
        assert(t(nil, "unknown") == "unknown")
        assert(i18n.decimal("fr-FR", 12.25, 2) == "12,25")
        assert(i18n.decimal("en", 3) == "3.0")
        local tr = i18n.catalog({a={"A","B"}}, {"en","de"}, "de")
        assert(tr("es", "a") == "B")
    """)


def test_widgets_reuse_only_live_class_references():
    runtime().execute("""
        local widgets = require("SLib.widgets")
        local calls = 0
        local function object()
            return {IsValid=function(self) return not self.dead end}
        end
        local tree = object()
        function StaticFindObject(path)
            calls = calls + 1
            if calls == 1 then return nil end
            return object()
        end
        function StaticConstructObject(cls, parent, ...)
            assert(select("#", ...) == 0)
            assert(parent == tree and cls:IsValid())
            local child = object()
            child.cls = cls
            return child
        end
        local function image() return widgets.construct(tree, "/Script/UMG.Image") end
        assert(not image())
        local first, second = image(), image()
        assert(calls == 2 and first ~= second and first.cls == second.cls)
        first.cls.dead = true
        assert(image().cls ~= first.cls and calls == 3)
    """)


def test_unused_modules_register_nothing():
    lua = runtime()
    lua.execute("""
        calls = 0
        local function count() calls = calls + 1 end
        LoopAsync, ExecuteWithDelay, ExecuteInGameThread, ExecuteInGameThreadWithDelay = count,count,count,count
        RegisterHook, NotifyOnNewObject, FindAllOf, FindFirstOf, StaticFindObject = count,count,count,count,count
        dofile(root .. "/Scripts/main.lua")
    """)
    for path in (ROOT / "Scripts/SLib").glob("*.lua"):
        lua.execute("require(...)", "SLib." + path.stem)
    lua.execute("""
        local panel = dofile(root .. "/tools/inventory_demo.lua")(function() end)
        for i=1,10000 do assert(not panel.idle()) end
        assert(calls == 0)
    """)


def test_standalone_demo_starts_on_demand_and_stops_after_close():
    runtime().execute("""
        local watch, delay
        local pending = 0
        local pc = {bShowMouseCursor=true, IsValid=function() return true end}
        package.loaded["SLib.context"] = {
            get_context=function() return {pc=pc,world="w",player="p",token=1,
                controller_id=2,pawn_id=3,box_id=4,holder_id=5} end,
            culture=function() return "fr-FR" end
        }
        local page = {IsValid=function() return true end, GetAddress=function() return 7 end}
        local layout = require("SLib.inventory_layout")
        layout.watch_page = function(_, setup) watch = setup end
        layout.find_page = function(_, candidate) return candidate end
        layout.equipment_visible = function() return false end
        function ExecuteInGameThread(run) run() end
        function ExecuteInGameThreadWithDelay(_, run) pending = pending + 1 delay = run end
        dofile(root .. "/examples/SLibDemo/Scripts/main.lua")
        assert(watch and not delay)
        watch(page)
        watch(page)
        assert(pending == 1)
        pc.bShowMouseCursor = false
        delay()
        assert(pending == 1)
    """)


def test_ambiguous_values_cannot_silently_change_saved_data(tmp_path):
    lua = runtime()
    path = tmp_path / "state.json"
    lua.globals().path = path.as_posix()
    for payload in ('{"slot":null}', '{"slot":1e999}', '{"slot":false,"slot":true}'):
        path.write_text(payload)
        lua.execute("""
            local journal = require("SLib.journal")
            local function valid() return true end
            assert(not pcall(journal.load, path, valid))
            assert(not journal.save(path, {}, valid))
        """)
        assert path.read_text() == payload


def test_cost_probe_restores_instrumentation_on_failed_mount():
    lua = runtime()
    lua.execute("""
        local layout = require("SLib.inventory_layout")
        layout.find_page = function() return {} end
        layout.equipment_visible = function() return true end
        local inventory = require("SLib.inventory")
        inventory.diagnostics = function() return {claims={}} end
        local function original() end
        StaticFindObject, StaticConstructObject, FindAllOf = original, original, original
        local closed = false
        local view = require("SLib.inventory_view")
        view.declare = function()
            return {
                idle=function() end,
                close=function() closed=true end,
                poll=function() error("mount failed") end,
            }
        end
        local cost = assert(loadfile(root .. "/tools/inventory_cost.lua"))
        local ok, err = pcall(cost, {}, root .. "/tools/inventory_demo.lua")
        assert(not ok and err:find("mount failed") and closed)
        assert(StaticFindObject == original and StaticConstructObject == original and FindAllOf == original)
    """)
