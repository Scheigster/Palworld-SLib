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
    a.execute("s:gesture(false)")
    b.execute("assert(s:begin() and not s:begin())")
    a.execute("assert(not s:begin() and not s:gesture(true))")
    c.execute('ctx.pawn_id=9 other=api.session("C",ctx) assert(other:begin() and other:claim("Head"))')
    b.execute("s:close()")
    a.execute(
        'assert(s:begin() and not s:begin()) nextSession=api.session("A",ctx) assert(nextSession:begin()) s:close()'
    )
    b.execute('s=api.session("B",ctx) assert(s:claim("Head") and not s:begin())')
    a.execute("nextSession:block_resize(true) nextSession:finish()")
    b.execute("assert(s:begin() and s:resize_blocked())")
    c.execute("assert(not other:resize_blocked() and not api.resize_blocked(ctx))")
    a.execute("nextSession:close()")
    b.execute("assert(not s:resize_blocked())")


@pytest.mark.parametrize("order", ["ABC", "CBA"])
def test_views_share_one_anchor_and_retire_pending_input(state, order):
    mods = {name: state() for name in order}
    for name, runtime in mods.items():
        runtime.execute(
            """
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
        """,
            name,
        )
    a, b, c = (mods[name] for name in order)
    a.execute("assert(cell, 'cell') hooks.click(button) assert(queued, 'click')")
    b.execute("assert(cell and cell.column==2 and api.busy()) hooks.click(button) assert(not queued)")
    assert b.eval("cell.x + panel.active_page().rows[1].w") <= a.eval("cell.x")
    b.execute("""
        old=cell poll() assert(old==cell)
        local ui=panel.active_page()
        local mouse={X=cell.x+cell.w/2,Y=cell.y+cell.w/2}
        ui.lib=ui.slate
        function ui.lib:GetMousePositionOnViewport() return mouse end
        local target=require("SLib.inventory_layout").target
        assert(target(ui)==cell)
        mouse.X=cell.x+cell.w+1
        assert(not target(ui,function() return true end))
    """)
    c.execute("assert(not cell and api.busy())")
    a.execute("panel.close() queued() assert(not cell.panel.parent and calls==0)")
    b.execute(
        "poll() assert(cell.column==1 and not old.panel.parent and not api.busy()) hooks.click(button) ctx.pawn_id=9 queued() assert(calls==0)"
    )
    b.execute("poll()")
    c.execute("poll() assert(cell) hooks.click(button) queued() assert(calls==1)")


def test_diagnostics_explain_contention_across_states_and_clear_on_release(state):
    owner, peer, observer = state(), state(), state()
    owner.execute('s=api.session("Tools",ctx) assert(s:claim("Head") and s:gesture(true))')
    peer.execute('s=api.session("Grid",ctx) assert(not s:claim("Head"))')
    observer.execute("""
        local d=api.diagnostics(ctx)
        assert(#d.claims==2 and #d.refusals==1)
        local r=d.refusals[1]
        assert(r.owner=="Grid" and r.resource=="anchor:Head" and r.blocker=="Tools")
        assert(r.reason=="occupied" and r.held=="anchor:Head")
        ctx.pawn_id=9
        assert(#api.diagnostics(ctx).claims==0 and #api.diagnostics(ctx).refusals==0)
    """)
    peer.execute("assert(not s:begin())")
    observer.execute("""
        local r=api.diagnostics().refusals[1]
        assert(r.resource=="busy" and r.held=="gesture" and r.blocker=="Tools")
    """)
    owner.execute("s:close()")
    peer.execute("assert(s:begin()) assert(not s:begin())")
    observer.execute('assert(api.diagnostics().refusals[1].reason=="running")')
    peer.execute('next=api.session("Grid",ctx) assert(not s:claim("Head"))')
    observer.execute("assert(#api.diagnostics().claims==0 and #api.diagnostics().refusals==0)")


@pytest.mark.parametrize("first,second", [("Tools", "Grid"), ("Grid", "Tools")])
def test_second_view_keeps_its_column_until_primary_is_free(state, first, second):
    a, b, c = state(), state(), state()
    for runtime, name in zip((a, b, c), (first, second, "Third")):
        runtime.execute("s=api.session(...,ctx)", name)
    a.execute('assert(s:place("Head")==1)')
    b.execute('assert(s:place("Head")==2 and s:place("Head")==2)')
    c.execute('assert(not s:place("Head") and #api.diagnostics(ctx).claims==2)')
    a.execute("s:close()")
    b.execute('assert(s:place("Head")==1 and #api.diagnostics(ctx).claims==1)')
    c.execute('assert(s:place("Head")==2)')
    b.execute("s:close()")
    c.execute("s:close() assert(#api.diagnostics().claims==0)")


@pytest.fixture
def screen(state):
    lua = state()
    lua.execute("""
        local next_id=0
        local function widget()
            next_id=next_id+1
            local w={id=next_id}
            function w:IsValid() return true end
            function w:GetAddress() return self.id end
            function w:IsVisible() return true end
            function w:GetParent() return self.parent end
            function w:RemoveFromParent() self.parent=nil end
            function w:AddChildToCanvas(child)
                child.parent=self
                local slot=widget()
                child.slot=slot
                return slot
            end
            function w:SetAnchors() end
            function w:SetAlignment() end
            function w:SetSize(v) self.width=v.X end
            function w:SetPosition(v) self.x,self.y=v.X,v.Y end
            function w:SetRenderOpacity(v) self.opacity=v end
            function w:SetBrushFromSoftTexture(icon) icons[icon]=true end
            return w
        end
        ctx.pc=widget()
        page=widget()
        page.WidgetTree=widget()
        page.WidgetTree.RootWidget=widget()
        function page:GetOwningPlayer() return ctx.pc end
        function page.WidgetTree.RootWidget:GetClass() return self end
        function page.WidgetTree.RootWidget:GetFName() return "CanvasPanel" end
        function page.WidgetTree.RootWidget:GetCachedGeometry() return {} end
        function FindAllOf() return {page} end
        function FindFirstOf()
            local mgr=widget()
            function mgr:GetStaticItemData(id) return {IsValid=self.IsValid,IconTexture=id} end
            return mgr
        end
        function StaticFindObject()
            local lib=widget()
            function lib:GetLocalSize() return {X=1920,Y=1080} end
            function lib:Create() return widget() end
            return lib
        end
        function StaticConstructObject() return widget() end
        function FName(id) return id end
        function RegisterHook(path,fn) if path:find("CommonButtonBaseClicked") then click=fn end end
        function ExecuteInGameThread(fn) queued=fn end
        require("SLib.context").get_context=function() return ctx end
        icons,events={},{}
        function poll() panel.poll(ctx,false,poll) end
    """)
    return lua


def test_dynamic_slot_needs_positive_evidence_of_emptiness(screen):
    screen.execute("""
        local view=require("SLib.inventory_view")
        panel=view.declare({
            owner="Example",
            slots={{row=1,title="Reserve",key="slot",empty_icon="PalSphere"}},
            read=function(ui) ui.state={slot=value} return tostring(value) end,
        })
        poll()
        assert(not next(icons) and #api.diagnostics(ctx).claims==0)
        value=false
        poll()
        assert(icons.PalSphere)
        icons={}
        value="PalSphere_Mega"
        poll()
        assert(icons.PalSphere_Mega and not icons.PalSphere)
        local old=panel.active_page().cells[1]
        value=nil
        poll()
        assert(not old.panel.parent and #api.diagnostics(ctx).claims==0)
    """)


def test_declarative_consumer_releases_grid_and_ignores_stale_clicks(screen):
    screen.execute("""
        panel=dofile(scripts .. "/../tools/inventory_demo.lua")(function(key) table.insert(events,key) end)
        poll()
        local ui=panel.active_page()
        assert(#ui.cells==2 and icons.PalSphere)
        function press(w) click(w) queued() end
        press(ui.by_row[1].btn)
        assert(events[1]=="reserve")
        press(ui.by_row[2].btn)
        local grid=assert(ui.by_row[3])
        assert(#grid.tiles==4 and icons.PalSphere_Giga and #api.diagnostics(ctx).claims==3)
        assert(grid.tiles[1].btn.slot.width <= grid.tiles[2].btn.slot.x)
        for i,tile in ipairs(grid.tiles) do
            press(tile.btn)
            assert(events[i+1]=="sample"..i)
        end
        click(grid.tiles[1].btn)
        local stale=queued
        press(ui.by_row[2].btn)
        stale()
        assert(#events==5 and not ui.by_row[3] and #api.diagnostics(ctx).claims==2)
        click(ui.by_row[1].btn)
        ctx.pawn_id=9
        queued()
        assert(#events==5)
        panel.close()
        assert(#api.diagnostics().claims==0)
    """)


def test_container_sources_deduplicate_common_and_invalidate_old_readers(state):
    a, b, client = state(), state(), state()
    client.execute("""
        package.loaded["A.stock"] = function()
            return {PalSphere=7}, {common={PalSphere=5}, pouch={PalSphere=2}}
        end
        package.loaded["B.stock"] = function()
            return {common={PalSphere=bag}, reserve={PalSphere=3}}
        end
        bag=5
    """)
    a.execute('stock.publish("A.stock",ctx)')
    b.execute('withdraw=stock.publish("B.stock",ctx,"containers")')
    client.execute("""
        read=stock.reader(ctx)
        assert(read(ctx).PalSphere==10)
        bag=6
        assert(not read(ctx))
        bag=5
    """)
    b.execute("withdraw()")
    client.execute("assert(not read(ctx) and stock.reader(ctx)(ctx).PalSphere==7)")
    b.execute('stock.publish("B.stock",ctx,"containers")')
    a.execute('stock.publish("A.stock",nil)')
    client.execute("assert(stock.reader(ctx)(ctx).PalSphere==8)")


@pytest.mark.parametrize(
    "counts,parts,expected",
    [
        ("{PalSphere=1}", '{["0123456789ABCDEF0123456789ABCDEF"]={PalSphere=2}}', None),
        ("{PalSphere=2}", '{["0123456789ABCDEF0123456789ABCDEF"]={PalSphere=2}}', {"PalSphere": 2}),
        ("{}", "{}", {}),
    ],
)
def test_standalone_total_requires_a_consistent_breakdown(state, counts, parts, expected):
    publisher, client = state(), state()
    publisher.execute('stock.publish("Example.stock", ctx)')
    client.execute(f'package.loaded["Example.stock"] = function() return {counts}, {parts} end')

    result = client.eval("stock.reader(ctx)(ctx)")
    assert (None if result is None else dict(result.items())) == expected


def test_opaque_total_cannot_be_safely_augmented(state):
    a, b, client = state(), state(), state()
    client.execute("""
        package.loaded["A.stock"] = function() return {PalSphere=7} end
        package.loaded["B.stock"] = function() return {common={PalSphere=5}} end
    """)
    a.execute('stock.publish("A.stock",ctx)')
    b.execute('stock.publish("B.stock",ctx,"containers")')
    client.execute("assert(stock.reader(ctx)(ctx).PalSphere==7)")


def test_two_container_publishers_share_a_bag_and_withdraw_while_reading(state):
    a, b, client = state(), state(), state()
    a.execute('stock.publish("A.stock",ctx,"containers")')
    b.execute('retire=stock.publish("B.stock",ctx,"containers")')
    client.globals().withdraw = lambda: b.execute("retire()")
    client.execute("""
        package.loaded["A.stock"] = function() return {bag={PalSphere=2},a={PalSphere=4}} end
        package.loaded["B.stock"] = function()
            if retire then withdraw() end
            return {bag={PalSphere=2},b={PalSphere=1}}
        end
        local read=stock.reader(ctx)
        assert(read(ctx).PalSphere==7)
        retire=true
        assert(not read(ctx))
        assert(stock.reader(ctx)(ctx).PalSphere==6)
    """)


def test_legacy_provider_errors_reach_the_consumer_with_package_path_restored(state):
    publisher, client = state(), state()
    publisher.execute('stock.publish("Example.stock",ctx)')
    client.execute("""
        local previous = package.path
        package.loaded["Example.stock"]=function() error("offline") end
        local ok, err=pcall(stock.reader(ctx),ctx)
        assert(not ok and err:find("offline") and package.path==previous)
    """)
