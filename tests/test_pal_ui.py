from pathlib import Path
from lupa.lua54 import LuaRuntime


def test_native_panel_reuses_brush_and_opacity_without_reparenting():
    lua = LuaRuntime()
    lua.globals().path = (Path(__file__).resolve().parents[1] / "Scripts").as_posix()
    lua.execute("""
        package.path=path.."/?.lua"
        local widgets=require("SLib.widgets")
        local function obj(t) t.IsValid=function() return true end return t end
        local source=obj({Brush={ResourceObject="gradient"},ColorAndOpacity={A=1},
            GetRenderOpacity=function() return 0.85 end})
        local layers={}
        function widgets.construct(_,class)
            return obj({class=class, SetVisibility=function(w,v) w.visibility=v end,
                SetBrush=function(w,b) w.brush=b end, SetColorAndOpacity=function(w,c) w.tint=c end,
                SetRenderOpacity=function(w,v) w.opacity=v end,
                SetBlurStrength=function(w,v) w.strength=v end})
        end
        function widgets.add(_,w,x,y,width,height,z)
            assert(w~=source and w.visibility==3)
            layers[z]=w
            w.width=width
            return obj({})
        end
        local pal=require("SLib.pal_ui")
        pal.backdrop({},370,140,source,obj({BlurStrength=8}))
        local image=assert(layers[-1])
        assert(image.brush==source.Brush and image.tint==source.ColorAndOpacity)
        assert(image.width==430 and image.opacity==0.85)
        assert(layers[-2].strength==8 and layers[-2].width==374)
    """)


def test_character_slot_uses_species_only_and_removes_failed_preview():
    lua = LuaRuntime()
    lua.globals().path = (Path(__file__).resolve().parents[1] / "Scripts").as_posix()
    lua.execute("""
        package.path=path.."/?.lua"
        local widgets=require("SLib.widgets")
        local slot={IsValid=function() return true end}
        function FName(name) return name end
        function widgets.blueprint(_, path)
            assert(path:match("/WBP_PalCommonCharacterSlot$"))
            return slot
        end
        function widgets.add() return slot end
        function slot:SetVisibility(v) assert(v==3) end
        function slot:SetupByCharacterID(id) assert(id=="BOSS_Test") end
        function slot:SetForceExpeditionMark(v) self.away=v end
        function slot:DisplayBanMark(v) self.ban=v end
        function slot:OnUpdateFavorite_Binded(index) self.lock=index end
        function slot:RemoveFromParent() self.removed=true end
        local pal=require("SLib.pal_ui")
        assert(pal.character_slot({}, "BOSS_Test", 0, 0, 60, true)==slot)
        assert(slot.away and slot.ban and not slot.removed)
        assert(pal.favorite(slot, 3) and slot.lock==3)
        assert(pal.favorite(slot, nil) and slot.lock==0)
        assert(not pal.character_slot({}, "Unsupported", 0, 0, 60))
        assert(slot.removed)
    """)
