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


def test_guarded_object_reads_require_literal_validity_and_return_one_value():
    lua = LuaRuntime()
    lua.globals().path = (ROOT / "Scripts").as_posix()
    lua.execute("""
        package.path = path .. "/?.lua"
        local ue = require("SLib.ue4ss_read")
        local function check(obj, valid, address)
            local v=table.pack(ue.valid(obj))
            local a=table.pack(ue.address(obj))
            assert(v.n==1 and v[1]==valid)
            assert(a.n==1 and a[1]==address)
        end
        local function fail() error("stale object") end
        check(nil, false)
        check(false, false)
        check({}, false)
        check(setmetatable({}, {__index=fail}), false)
        check({IsValid=fail}, false)
        local reads=0
        local obj={IsValid=function(self) return self.live, true end}
        function obj:GetAddress() reads=reads+1 return self.address, 99 end
        for _,value in ipairs({1, "true", false}) do
            obj.live=value
            check(obj, false)
        end
        assert(reads==0)
        obj.live=true
        check(obj, true)
        obj.address=false
        check(obj, true, false)
        obj.address=42
        check(obj, true, 42)
        obj.GetAddress=fail
        check(obj, true)
        obj.GetAddress=nil
        check(obj, true)
        check(setmetatable(obj, {__index=fail}), true)
    """)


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


def test_native_inventory_button_leaves_pending_icon_to_native_setup():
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
        function image:SetBrushFromTexture(t)
            self.Brush.ResourceObject=t
        end
        local button=inventory.inventory_button(ui, function() return slot end)
        assert(button==btn and button.MyItemSlotWidget.targetSlot==slot)
        -- The UObject is discoverable before its render resource exists.
        assert(StaticFindObject(path):IsValid())
        assert(image.Brush.ResourceObject==nil, "published an icon before native completion")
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


def test_checked_pair_requires_both_identities_or_a_confirmed_empty_target():
    lua = LuaRuntime()
    lua.globals().path = (ROOT / "Scripts").as_posix()
    lua.execute("""
        package.path = path .. "/?.lua"
        local inv = require("SLib.inventory")
        local function endpoint(index, item, count)
            local key = {ContainerId={A=2,B=3,C=4,D=5},SlotIndex=index}
            local slot = {
                IsValid=function() return true end, GetAddress=function() return index+1 end,
                GetSlotId=function() return key end, GetItemId=function(self) return self.item end,
                IsEmpty=function(self) return self.empty end, GetStackCount=function(self) return self.count end,
                item=item, count=count, empty=count==0,
            }
            return {slot=slot, container="2-3-4-5", index=index, id=item, count=count}
        end
        local a,b=endpoint(0,"axe",1),endpoint(1,nil,0)
        local function check()
            return pcall(inv.checked_pair, {}, a, b, function(item) return item end)
        end
        local ok,from,to=check()
        assert(ok and from.SlotIndex==0 and to.SlotIndex==1)
        b.slot.empty=nil
        assert(not check())
        b=endpoint(1,"wood",8)
        assert(check())
        b.slot.count=7
        assert(not check())
        b=endpoint(1,"wood",8)
        b.slot.item="other"
        assert(not check())
        b=endpoint(1,nil,0)
        a.slot.item="replacement"
        assert(not check())
        a=endpoint(0,"axe",1)
        b.slot.GetSlotId=function() return a.slot:GetSlotId() end
        assert(not check())
        b=endpoint(0,"axe",1)
        assert(not check())
        -- The objects can still be valid after their manager drops a registration.
        b=endpoint(1,nil,0)
        local registered={[0]=a.slot,[1]=b.slot}
        local manager={IsValid=function() return true end,
            TryGetSlot=function(_,key) return registered[key.SlotIndex] end}
        function StaticFindObject()
            return {IsValid=function() return true end, GetItemContainerManager=function() return manager end}
        end
        assert(check())
        registered[1]=nil
        assert(b.slot:IsValid() and not check())
    """)


def test_session_limits_possession_and_checks_operation_specific_containers():
    lua = LuaRuntime()
    lua.globals().path = (ROOT / "Scripts").as_posix()
    lua.execute("""
        package.path = path .. "/?.lua"
        local session = require("SLib.session")
        local ctx = {world="w", player="p", token=1, controller_id=2, pawn_id=3, holder_id=4, box_id=5}
        local party = assert(session.capture(ctx, "holder_id"))
        local edit = assert(session.capture(ctx, "holder_id", "box_id"))
        for k, v in pairs(ctx) do
            ctx[k] = nil
            assert(not edit:matches(ctx) and not session.capture(ctx, "holder_id", "box_id"))
            ctx[k] = "changed"
            assert(not edit:matches(ctx))
            assert(party:matches(ctx) == (k == "box_id"))
            ctx[k] = v
        end
        ctx.pawn_id = 6
        assert(edit:matches(ctx, 6) and not edit:matches(ctx, 7))
        ctx.token = 9
        assert(not edit:matches(ctx, 6))
    """)
