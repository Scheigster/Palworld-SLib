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


def test_inventory_notifications_target_only_the_visible_local_page():
    lua = LuaRuntime()
    lua.globals().path = (ROOT / "Scripts").as_posix()
    lua.execute("""
        package.path = path .. "/?.lua"
        local layout = require("SLib.inventory_layout")
        local created, hooks, scans = nil, {}, 0
        local class = "/Game/Pal/Blueprint/UI/UserInterface/MainMenu/InventoryEquipment/"
            .."WBP_InventoryEquipment.WBP_InventoryEquipment_C"
        function NotifyOnNewObject(path, fn) assert(path==class) created=fn end
        function RegisterHook(path, fn) hooks[path]=fn end
        local function obj(id)
            return {IsValid=function() return true end, GetAddress=function() return id end}
        end
        local pc, page = obj(1), obj(2)
        function StaticFindObject(path) if path==class..":Construct" then return obj(3) end end
        function FindAllOf() scans=scans+1 return {page} end
        function page:IsVisible() return not self.hidden end
        function page:GetOwningPlayer() return self.owner end
        function page:GetFullName() return self.name end
        local opens=0
        layout.watch_page(function(candidate)
            assert(candidate==page)
            if layout.find_page(pc, candidate) then opens=opens+1 end
        end)
        page.owner=obj(4)
        created(page)
        page.owner=pc page.hidden=true
        created(page)
        page.hidden=false page.name="Default__WBP_InventoryEquipment_C"
        created(page)
        assert(opens==0)
        page.name="Inventory"
        created(page)
        hooks[class..":Construct"]({get=function() return page end})
        assert(opens==2 and scans==0)
        assert(layout.find_page(pc)==page and scans==1)
    """)


def test_native_inventory_button_displays_resident_texture_while_native_load_is_pending():
    lua = LuaRuntime()
    lua.globals().path = (ROOT / "Scripts").as_posix()
    lua.execute("""
        package.path = path .. "/?.lua"
        local inventory = require("SLib.inventory")
        local function obj(t)
            t.IsValid=function() return true end
            t.GetAddress=function() return t end
            return t
        end
        local slot, texture = obj({}), obj({})
        local path = "/Game/Test/Icon.Icon"
        local image = obj({Brush={}})
        local icon = obj({CurrentIconTexturePath={ToString=function() return path end}, Image_Main=image})
        local btn = obj({MyItemSlotWidget=obj({myIconWidget=icon})})
        function btn:Setup(s) self.MyItemSlotWidget.targetSlot=s end
        local ui = {pc=obj({}),widget_lib=obj({Create=function() return btn end})}
        function StaticFindObject(p)
            if p==path then return texture end
            if p:find("WBP_PalInGameMenuItemSlotButton_C") then return obj({}) end
        end
        local count=0
        function image:SetBrushFromTexture(t, resize)
            assert(t==texture and not resize)
            count=count+1
        end
        local function create()
            assert(inventory.inventory_button(ui, function() return slot end)==btn)
        end
        create()
        assert(count==1)
        image.Brush.ResourceObject=obj({})
        create()
        image.Brush.ResourceObject=nil
        texture=nil
        create()
        assert(count==1)
    """)


def test_inventory_lift_only_selects_a_nonempty_slot_with_a_free_cursor():
    lua = LuaRuntime()
    lua.globals().path = (ROOT / "Scripts").as_posix()
    lua.execute("""
        package.path = path .. "/?.lua"
        local inventory = require("SLib.inventory")
        local function valid() return true end
        local slot = {IsValid=valid, GetSlotId=function() return 42 end}
        local model = {IsValid=valid, calls=0}
        function slot:IsEmpty() return self.empty end
        function model:IsLift() return self.held end
        function model:SelectItemSlot(id, kind)
            assert(id==42 and kind==0)
            self.calls=self.calls+1
            self.held=true
        end
        model.held=false
        inventory.lift_slot(model, slot)
        slot.empty=true
        inventory.lift_slot(model, slot)
        assert(model.calls==0)
        slot.empty=false
        assert(inventory.lift_slot(model, slot))
        inventory.lift_slot(model, slot)
        assert(model.calls==1)
    """)


def test_inventory_drop_padding_supports_one_role_or_several_compatible_roles():
    lua = LuaRuntime()
    lua.globals().path = (ROOT / "Scripts").as_posix()
    lua.execute("""
        package.path = path .. "/?.lua"
        local layout = require("SLib.inventory_layout")
        local mouse = {X=80, Y=50}
        local obj = {IsValid=function() return true end, GetMousePositionOnViewport=function() return mouse end}
        local ui = {lib=obj, pc=obj, canvas=obj, attached="viewport", cells={}, rows={}}
        for i,key in ipairs({"grapple","pickaxe","axe","rod"}) do
            ui.rows[i] = {w=100}
            ui.cells[i] = {role={key=key}, row=i, x=100, y=(i-1)*150}
        end
        local function accepts(role) return role.key=="pickaxe" or role.key=="axe" end
        for i,cell in ipairs(ui.cells) do
            mouse.Y = cell.y+50
            assert(layout.target(ui, cell.role)==cell)
            assert(layout.target(ui)==nil)
            assert(layout.target(ui, accepts)==((i==2 or i==3) and cell or nil))
        end
    """)
