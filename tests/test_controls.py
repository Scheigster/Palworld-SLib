from pathlib import Path

from lupa.lua54 import LuaRuntime


def run(code):
    lua = LuaRuntime()
    lua.globals().path = (Path(__file__).resolve().parents[1] / "Scripts").as_posix()
    lua.execute('package.path = path .. "/?.lua"')
    lua.execute(code)


def test_lookup_after_sort_reads_only_requested_parameters_and_rejects_reuse():
    run("""
        local pals = require("SLib.pals")
        local reads, id = 0, 7
        local function slot(index)
            local function valid() return true end
            local param = {IsValid=valid, SaveParameter={CharacterID="Fox", Level=3}}
            local handle = {IsValid=valid, GetIndividualID=function()
                return {InstanceId={A=0,B=0,C=0,D=index==2 and id or 10+index}}
            end, TryGetIndividualParameter=function() reads=reads+1 return param end}
            return {IsValid=valid, GetHandle=function() return handle end,
                IsEmpty=function() if index~=3 then return false end end,
                GetSlotIndex=function() return index end}
        end
        local box={IsValid=function() return true end, Num=function() return 4 end,
            Get=function(_,i) return slot(i) end}
        local found, handle, index=pals.find(box,0,"0-0-0-7")
        assert(found and index==2 and reads==0)
        local entry=pals.read(handle, index)
        assert(entry.stable_id=="0-0-0-7" and entry.level==3 and reads==1)
        assert(pals.details(entry,function(p) return p.SaveParameter.CharacterID end)=="Fox")
        id=8
        assert(not pals.details(entry,function() return true end))
        assert(not pals.inspect(nil,0))
        assert(not pals.inspect(box,nil))
        assert(not pals.inspect(box,3))
        assert(not pals.find(box,3,"0-0-0-13"))
    """)


def test_species_inspection_preserves_variants_and_rejects_unknown_occupants():
    run("""
        local pals=require("SLib.pals")
        local function valid() return true end
        local extra=0
        local function unexpected() extra=extra+1 end
        local save=setmetatable({CharacterID="BOSS_Fox_Fire"}, {__index=unexpected})
        local param={IsValid=valid, SaveParameter=save, GetHP=unexpected, IsAssignedToExpedition=unexpected}
        local id={A=1,B=0,C=0,D=0}
        local handle={IsValid=valid, TryGetIndividualParameter=function() return param end,
            GetIndividualID=function() return {InstanceId=id} end}
        local slot={IsValid=valid, GetSlotIndex=function() return 0 end,
            IsEmpty=function() return false end, GetHandle=function() return handle end}
        local box={IsValid=valid, Num=function() return 1 end, Get=function() return slot end}
        local found, pal=pals.inspect_species(box,0)
        assert(found==slot and pal.handle==handle and pal.species_id=="BOSS_Fox_Fire" and extra==0)
        assert(not pals.inspect_species(box,1))
        id.A=0
        assert(not pals.inspect_species(box,0))
        id.A=1
        param=nil
        assert(not pals.inspect_species(box,0))
        function slot:IsEmpty() error("unknown") end
        assert(not pals.inspect_species(box,0))
        function slot:IsEmpty() return true end
        found, pal=pals.inspect_species(box,0)
        assert(found==slot and not pal)
    """)


def test_long_native_passive_leaves_room_for_the_rank_arrow():
    run("""
        local widgets=require("SLib.widgets")
        local function valid() return true end
        local label={IsValid=valid,Font={Size=12}}
        function label:GetDesiredSize() return {X=self.Font.Size*self.units} end
        function label:SetFont(font) self.Font=font end
        local skill={IsValid=valid,Text_SkillName=label}
        function skill:SetPassiveSkill(id) label.units=id=="long" and 24 or 9 end
        function skill:SetVisibility() end
        function skill:SetClipping() end
        function skill:SetRenderTransformPivot() end
        function skill:SetRenderScale() end
        function skill:ForceLayoutPrepass() end
        function FName(id) return id end
        function widgets.blueprint() return skill end
        local width
        function widgets.add() return {IsValid=valid,SetSize=function(_,s) width=s.X end} end
        local controls=require("SLib.pal_controls")
        assert(controls.passive({}, "short", 0, 0) and label.Font.Size==12)
        assert(controls.passive({}, "long", 0, 0))
        assert(width<=256 and label:GetDesiredSize().X<=width-40 and label.Font.Size>=9)
    """)


def test_picker_does_not_clear_native_hover_or_restore_disabled_cancel():
    run("""
        local picker=require("SLib.pal_picker").new({})
        local function valid() return true end
        local cleared,reset=false,false
        local detail={IsValid=valid, GetBindedHandle=function()
            return {IsValid=valid, GetAddress=function() return 55 end}
        end, SetEmpty=function() cleared=true end}
        local ui={preview={detail=detail,handle=30},menu={IsValid=valid,
            IsEnableCancelAction=false, ResetCancelAction=function() reset=true end},
            search={IsValid=valid, HasKeyboardFocus=function() return true end}}
        picker.hover(ui)
        picker.release(ui)
        assert(not cleared and not reset and not ui.preview and not ui.search)
    """)


def test_hud_ownership_and_native_opacity_across_lua_states():
    run("""
        local shared = {}
        ModRef = {GetSharedVariable=function(_,k) return shared[k] end,
            SetSharedVariable=function(_,k,v) shared[k]=v end}
        local first=require("SLib.hud")
        package.loaded["SLib.hud"]=nil
        local second=require("SLib.hud")
        local row={IsValid=function() return true end, GetAddress=function() return 41 end,
            RenderOpacity=0.65, SetRenderOpacity=function(self,v) self.RenderOpacity=v end}
        local a,b=first.claim(row,"party"),second.claim(row,"party")
        assert(a and not b)
        a:release()
        b=assert(second.claim(row,"party"))
        a:release()
        assert(not first.claim(row,"party"))
        b:release()
        local x,y=first.hide(row),second.hide(row)
        assert(row.RenderOpacity==0)
        x:release()
        assert(row.RenderOpacity==0)
        y:release()
        assert(row.RenderOpacity==0.65)
        x=first.hide(row)
        row.RenderOpacity=0.38
        assert(x:refresh() and row.RenderOpacity==0)
        x:release()
        assert(row.RenderOpacity==0.38)
    """)


def test_tracking_recycled_ids_never_inherits_a_previous_target():
    run("""
        local tracker=require("SLib.targets").new({
            same=function(a,b) return a and a.id==b.id and a.key==b.key end,
            grace=0.4, delay=0.2
        })
        local function candidate(row) return {id=row.id,key=row.key,score=1,actionable=true} end
        local first={id=5,key="a"}
        assert(tracker:select(1,{first},nil,candidate).since==1)
        assert(not tracker:select(1.1,{},nil,candidate).actionable)
        assert(tracker:select(1.2,{{id=5,key="b"}},nil,candidate).since==1.2)
        assert(not tracker:select(1.3,{}, {[5]=true},candidate))
        tracker:update(2,first)
        tracker:suppress(5,2,1)
        assert(tracker:is_suppressed(5,2.1))
        tracker:update(2.2,{id=6})
        assert(not tracker:is_suppressed(5,2.3))
    """)


def test_shortcuts_normalize_chords_and_cancel_stale_or_consumed_gestures():
    run("""
        local keys=require("SLib.shortcuts")
        assert(keys.caption("E_AccentAigu")=="2" and keys.caption("Two")=="2")
        assert(keys.signature("Two",{"ALT","SHIFT"})==keys.signature("E_AccentAigu",{"SHIFT","ALT"}))
        assert(keys.signature("NumPadTwo",{})~=keys.signature("Two",{}))
        local queue, events = {}, {}
        local function later(ms,fn) queue[ms]=fn end
        local press={allowed=true}
        local function hold() events[#events+1]="hold" return true end
        keys.arm(press,nil,350,later,hold)
        assert(keys.release(press)=="single")
        queue[350]()
        assert(#events==0)
        press={allowed=true}
        keys.arm(press,{},350,later,hold)
        assert(keys.release(press)=="double")
        press={allowed=true}
        keys.arm(press,nil,350,later,hold)
        queue[350]()
        assert(events[1]=="hold" and not keys.release(press))
        press={allowed=false}
        keys.arm(press,nil,350,later,hold)
        queue[350]()
        assert(#events==1 and not keys.release(press))
    """)


def test_profile_conflicts_and_input_focus_override_activation():
    run("""
        local keys=require("SLib.shortcuts")
        local cfg=keys.resolve({master_key="LEFT_ALT", mode_move="master",key_move="TWO",
            mode_take="custom",key_take={key="E", modifiers={"SHIFT","CONTROL"}}},
            {{id="move",linked="move"},{id="take"}})
        assert(cfg.hints.move=="Alt+2" and cfg.hints.take=="Shift+Ctrl+E")
        local conflicts=keys.conflicts("en",cfg,{Two={Interact=true,Change=true}})
        assert(table.concat(conflicts.key_move.actions,",")=="Change,Interact")
        assert(not conflicts.key_take)
        assert(keys.blocked({},function() return true end))
        assert(keys.blocked({},function() error("unknown focus") end))
        assert(not keys.blocked({},function() return false end))
    """)


def test_visible_gauges_keep_actor_bindings_across_recycling_and_projection():
    run("""
        local hud=require("SLib.hud")
        local function obj(id,fields)
            fields.IsValid=function() return true end
            fields.GetAddress=function() return id end
            fields.IsVisible=function() return true end
            return fields
        end
        local pc=obj(1,{})
        local function actor(id,x)
            return obj(id,{K2_GetActorLocation=function() return {X=x,Y=250} end})
        end
        local regular,boss=obj(10,{}),obj(20,{})
        local plate=obj(11,{WBP_EnemyGauge=regular})
        local alpha=obj(21,{WBP_IngameBossHP=boss})
        local target=actor(3,495)
        local canvas=obj(2,{
            GetOwningPlayer=function() return pc end,
            DisplayedPalGaugeMap={ForEach=function(_,fn) fn(target,plate) end},
            DisplayedBossUGaugeMap={ForEach=function(_,fn) fn(actor(4,550),alpha) end}
        })
        local layout={
            GetViewportSize=function() return {X=2000,Y=1000} end,
            GetViewportScale=function() return 2 end,
            ProjectWorldLocationToWidgetPosition=function(_,_,point,out)
                out.ScreenPosition=point
                return true
            end
        }
        local rows=hud.gauges(canvas,layout,pc)
        assert(#rows==2 and rows[1].actor==target and rows[1].offset==5)
        assert(rows[2].boss and rows[2].gauge==boss and rows[2].offset==50)
        target=actor(5,510)
        alpha.IsVisible=function() return false end
        rows=hud.gauges(canvas,layout,pc)
        assert(#rows==1 and rows[1].actor==target and rows[1].gauge==regular)
        target=actor(6,1001)
        assert(#hud.gauges(canvas,layout,pc)==0)
        assert(not hud.gauges(canvas,layout,obj(9,{})))
    """)


def test_native_binding_aliases_and_expired_tap():
    run("""
        local keys=require("SLib.shortcuts")
        function FindFirstOf()
            return {IsValid=function() return true end, GetKeyConfigSettings=function()
                return {MouseAndKeyboardActionMappings={
                    Test={MainKey={KeyName="E_AccentAigu"},SecondaryKey={KeyName="Four"}}}}
            end}
        end
        local watched={}
        assert(keys.each_binding(function(name,action) watched[name]=action end))
        assert(watched.Two=="Test" and watched.Apostrophe=="Test")
        local queued, current, taps = nil, {}, 0
        local function arm()
            keys.defer_tap(current,300,function(ms,fn) queued=fn end,
                function(ticket) return ticket==current end,function() taps=taps+1 end)
        end
        arm()
        current={}
        queued()
        assert(taps==0)
        arm()
        queued()
        assert(taps==1)
    """)


def test_toasts_and_widgets_share_the_game_font_and_fit_measured_lines():
    run("""
        local function valid() return true end
        local font={IsValid=valid}
        function StaticFindObject(path)
            if path=="/Game/Pal/Font/Ft_PalDefaultFont.Ft_PalDefaultFont" then return font end
            if path=="/Script/UMG.TextBlock" then return {IsValid=valid} end
        end
        function StaticConstructObject()
            return {IsValid=valid,Font={},SetFont=function(self,f) self.font=f.FontObject end}
        end
        local widgets=require("SLib.widgets")
        assert(widgets.text({IsValid=valid},"ทดสอบ",12,{}).font==font)
        local hud={IsValid=valid}
        local draws,width,measures={},nil,0
        function RegisterHook(_,fn) draw=fn end
        function hud:GetTextSize(text,w,h,f,scale)
            assert(f==font)
            measures=measures+1
            w.OutWidth,h.OutHeight=utf8.len(text)*20,30
        end
        function hud:DrawRect(_,x,y,w,h) width=math.max(w,width or 0) end
        local screen=1920
        function hud:DrawText(text,_,x,y,f)
            assert(f==font and x>=screen/4 and x+utf8.len(text)*20<=screen*0.75)
            draws[#draws+1]={text,y}
        end
        local toast=require("SLib.hud_toast")
        local first=string.rep("ก",32)
        toast.show(first.." "..first.."\\nEND",3)
        draw(hud,1920,1080)
        assert(#draws==3 and draws[1][1]==first and draws[2][1]==first and draws[3][1]=="END")
        assert(draws[2][2]-draws[1][2]>=30 and width<800)
        local count=measures
        draw(hud,1920,1080)
        assert(count>0 and measures==count)
        screen=3840
        draw(hud,screen,2160)
        assert(measures>count and #draws==8)
    """)
