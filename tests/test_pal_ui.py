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


def test_equipment_section_tracks_the_adjacent_row_without_scaling_its_font():
    lua = LuaRuntime()
    lua.globals().path = (Path(__file__).resolve().parents[1] / "Scripts").as_posix()
    lua.execute("""
        package.path=path.."/?.lua"
        local widgets=require("SLib.widgets")
        function FText(s) return s end
        local function widget(kind, w, h)
            local o={children={}, kind=kind, Slot={Padding={Top=0,Bottom=0,Right=0},
                VerticalAlignment=0,HorizontalAlignment=0,Size={SizeRule=0,Value=1}}}
            function o:IsValid() return true end
            function o:GetAddress() return self end
            function o:GetClass() return {GetFName=function() return {ToString=function() return kind end} end,
                IsValid=function() return true end} end
            function o:GetDesiredSize() return {X=w,Y=h} end
            function o:GetParent() return self.parent end
            function o:GetChildrenCount() return #self.children end
            function o:GetChildAt(i) return self.children[i+1] end
            function o:AddChild(child)
                assert(not child.parent)
                child.parent=self
                table.insert(self.children,child)
                local s=child.Slot
                function s:IsValid() return true end
                function s:SetPadding(v) self.Padding=v end
                function s:SetHorizontalAlignment(v) self.HorizontalAlignment=v end
                function s:SetVerticalAlignment(v) self.VerticalAlignment=v end
                function s:SetSize(v) self.Size=v end
                return s
            end
            o.AddChildToHorizontalBox,o.AddChildToVerticalBox=o.AddChild,o.AddChild
            function o:GetRenderOpacity() return self.opacity or 1 end
            function o:SetRenderOpacity(v) self.opacity=v end
            function o:SetVisibility(v) self.visibility=v end
            function o:SetText(v) self.text=v end
            function o:SetFont(v) self.Font=v end
            function o:SetColorAndOpacity(v) self.ColorAndOpacity=v end
            function o:SetBrush(v) self.Brush=v end
            function o:SetRenderTransformPivot(p) self.pivot=p end
            function o:SetRenderScale(v) self.scale=v.X end
            function o:SetWidthOverride(v) self.w=v end
            function o:SetHeightOverride(v) self.h=v end
            function o:SetSize(v) self.Size=v end
            return o
        end
        function widgets.construct(_,path) return widget(path:match("[^.]+$")) end
        function widgets.add(parent,w,x,y,width,height)
            w.bounds={x,y,width,height}
            return parent:AddChild(w)
        end
        local canvas,box,header=widget("CanvasPanel"),widget("VerticalBox"),widget("HorizontalBox",60,26)
        local size,ref=widget("SizeBox",76,76),widget("Button")
        local line,source=widget("Image"),widget("BP_PalTextBlock_C")
        canvas:AddChild(box)
        box:AddChild(header)
        box:AddChild(size).HorizontalAlignment=3
        size:AddChild(ref)
        header:AddChild(line)
        header:AddChild(source)
        line.Brush={material="cyan"}
        source.Font={Size=10,TypefaceFontName="Medium"}
        source.Slot.Padding={Top=-12,Bottom=-8,Left=10,Right=0}
        source.Slot.VerticalAlignment=2
        local zero={X=0,Y=0}
        function box.Slot:GetAnchors() return {Minimum=zero,Maximum=zero} end
        function box.Slot:GetAlignment() return zero end
        function box.Slot:GetPosition() return {X=464,Y=264} end
        function box.Slot:GetSize() return {X=88,Y=108} end
        local button=widget("Button")
        local ui={page={Canvas_EquipmentSlots=canvas}}
        local pal=require("SLib.pal_ui")
        local panel=assert(pal.equipment_section(ui,ref,"Axe",button))
        assert(panel.parent==canvas and panel.bounds[1]==362 and panel.bounds[2]==264)
        local second=assert(pal.equipment_section(ui,ref,"Grid",widget("Button"),2))
        assert(second.bounds[1]==-72 and second.bounds[1]+88*second.scale < 0)
        assert(second.scale==0.76 and second.pivot.X==0)
        local title=panel.children[1].children[2]
        assert(title.kind=="BP_PalTextBlock_C" and title.Font==source.Font and title.text=="Axe")
        assert(title.Slot.Padding.Top==-12 and title.Slot.VerticalAlignment==2)
        assert(panel.children[1].children[1].Brush==line.Brush)
        assert(button.parent==panel.children[2] and button.parent.w==76 and button.parent.h==76)
        assert(source.parent==header and ref.parent==size)

        -- Before the first Slate prepass only designer dimensions are available.
        function size:GetDesiredSize() return zero end
        function header:GetDesiredSize() return zero end
        size.WidthOverride,size.HeightOverride=76,76
        local spacer=widget("Spacer",0,0)
        spacer.Size={X=0,Y=28}
        header:AddChild(spacer)
        local first=assert(pal.equipment_section(ui,ref,"Grapple",widget("Button")))
        assert(first.children[1].children[3].Size.Y==28)
        assert(first.children[2].w==76)
    """)
