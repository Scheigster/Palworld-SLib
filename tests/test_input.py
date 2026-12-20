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
        click(2520,false)
        assert(click(2700,false,true)=="double")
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
    """)
