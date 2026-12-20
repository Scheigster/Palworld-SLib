from test_controls import run


def test_frame_edges_and_inclusive_limits():
    run("""
        local gestures=require("SLib.gestures")
        local click=gestures.button{tap=180,click=300,gap=300,hold=350}
        assert(not click(0,true))
        assert(not click(180,false))
        assert(not click(480,true))
        assert(click(780,false)=="double")
        click(800,true)
        assert(not click(1149,true))
        assert(click(1150,true)=="hold")
        assert(not click(1200,true))
        click(1300,false)
        click(1500,true)
        click(1680,false)
        assert(click(1981,false)=="tap")
        click(2200,true)
        click(2300,true,true)
        assert(click(2400,false)=="double")
        click(2500,false,true)
        assert(not click(2500,false,true))
        assert(click(2600,false,true)=="double")
        assert(not click(2600,false,true))
        assert(not click(2901,false))
    """)


def test_common_input_follows_local_player_across_device_and_world_changes():
    run("""
        local input=require("SLib.input")
        local function obj(id)
            return {GetAddress=function() return id end,IsValid=function() return true end}
        end
        local pc,sub=obj(1),obj(2)
        pc.Player=obj(3)
        function sub:GetOuter() return owner end
        function sub:GetCurrentInputType() return mode end
        function FindFirstOf(n) if n=="CommonInputSubsystem" then return sub end end
        owner=pc.Player
        mode=0 assert(not input.gamepad(pc))
        mode=1 assert(input.gamepad(pc))
        mode=0 assert(not input.gamepad(pc))
        mode=1 pc.Player=obj(4)
        assert(not input.gamepad(pc))
        owner=pc.Player assert(input.gamepad(pc))
    """)


def test_dash_hold_reads_live_settings_and_replaces_stale_options():
    run("""
        local input=require("SLib.input")
        local checks=0
        local function options(hold)
            return {
                bIsDashHold=hold,
                IsValid=function(self) checks=checks+1 return not self.stale end,
                GetPadSettings=function(self) return self end,
            }
        end
        local current=options(false)
        function FindFirstOf(name) assert(name=="PalOptionSubsystem") return current end
        assert(input.dash_hold()==false)
        current.bIsDashHold=true
        assert(input.dash_hold()==true and checks==2)
        current.stale=true
        current=nil
        assert(input.dash_hold()==nil)
        current=options(false)
        assert(input.dash_hold()==false)
    """)


def test_native_keycap_reuses_guide_and_restores_the_configured_key():
    run("""
        local input=require("SLib.input")
        local widgets=require("SLib.widgets")
        local function widget()
            return {IsValid=function() return true end,SetVisibility=function(self,v) self.visible=v==3 end}
        end
        local key,plate,icon=widget(),widget(),widget()
        icon.Image_32=widget()
        icon.Image_32.Brush={ResourceObject=widget()}
        function FName(n) return n end
        function icon:ChangeBindActionName(action) self.action=action end
        function icon:Reflesh() self.updated=true end
        widgets.blueprint=function() return icon end
        widgets.add=function() return widget() end
        local current
        local function switch(action)
            current=input.keycap(nil,nil,key,plate,current,action,0,0,24)
        end
        switch(nil)
        assert(key.visible and plate.visible)
        switch("SphereChange")
        assert(current==icon and icon.action=="SphereChange" and icon.updated)
        assert(icon.visible and not key.visible and not plate.visible)
        switch(nil)
        assert(not icon.visible and key.visible and plate.visible)
        widgets.blueprint=function() error("duplicate widget") end
        switch("SphereChange")
        assert(icon.visible)
        switch("ChangeWeaponNext_GamePad")
        assert(current==icon and icon.action=="ChangeWeaponNext_GamePad")
        local image=icon.Image_32
        icon.Image_32=nil
        switch("SphereChange")
        assert(not icon.visible and key.visible and plate.visible)
        icon.Image_32=image
        function icon:ChangeBindActionName() error("unknown action") end
        switch("Unknown")
        assert(not icon.visible and key.visible and plate.visible)
    """)


def test_stick_glyph_tracks_the_native_family_and_reloads_invalid_textures():
    run("""
        local input=require("SLib.input")
        local function obj(id)
            return {IsValid=function(self) return not self.stale end,GetAddress=function() return id end}
        end
        local pc,gauge,key,image,source=obj(1),obj(2),obj(3),obj(4),obj(5)
        function gauge:GetOwningPlayer() return pc end
        function FindAllOf() return {gauge} end
        gauge.WBP_PlayerInputKeyGuideIcon_ChangeWeapon_ForGamepad=key
        key.Image_32=image
        image.Brush={ResourceObject=source}
        function source:GetFullName() return "/KeyGuide/T_KeyGuide_Y" end
        local loads=0
        function StaticFindObject(path)
            loads=loads+1
            local texture=obj(10+loads)
            texture.path=path
            return texture
        end
        local xbox=input.stick_texture(pc)
        assert(xbox.path:find("/T_KeyGuide_L3%."))
        assert(input.stick_texture(pc)==xbox and loads==1)
        local ps=obj(6)
        function ps:GetFullName() return "/KeyGuide/DualSense/T_KeyGuide_DualSense_Triangle" end
        image.Brush.ResourceObject=ps
        local dual=input.stick_texture(pc)
        assert(dual.path:find("/DualSense/T_KeyGuide_DualSense_L3%.") and loads==2)
        dual.stale=true
        assert(input.stick_texture(pc)~=dual and loads==3)
    """)
