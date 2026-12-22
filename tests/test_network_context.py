from test_adoption import runtime


def test_server_resolves_only_the_supplied_authoritative_controller():
    lua = runtime()
    lua.execute("""
        local c=require("SLib.context")
        local seq=0
        local function obj(t)
            seq=seq+1
            local address=seq
            t.IsValid=function() return true end
            t.GetAddress=function() return address end
            return t
        end
        local function guid(n) return {A=n,B=1,C=2,D=3} end
        local function container(n) return obj({GetId=function() return guid(n) end}) end
        local pc=obj({Pawn=obj({}),IsLocalPlayerController=function() return false end,
            HasAuthority=function() return true end})
        local party,box=container(10),container(11)
        pc.BP_OtomoPalHolderComponent=obj({CharacterContainer=party,GetOwner=function() return pc end})
        pc.PlayerState=obj({PlayerUId=guid(1),GetOwner=function() return pc end,
            PalStorage=obj({TargetContainer=box})})
        local net=obj({})
        pc.Transmitter=obj({GetCharacterContainer=function() return net end})
        net.GetOwner=function() return pc.Transmitter end
        function FindAllOf() return {pc} end
        local world=string.rep("A",32)
        local instance=obj({GetSelectedWorldSaveDirectoryName=function() return world end})
        function FindFirstOf() return instance end
        assert(not c.get_context())
        local server=assert(c.network_context(pc,"server"))
        assert(server.world==world and server.player=="1-1-2-3" and server.party_guid=="10-1-2-3")
        assert(server.box_guid=="11-1-2-3" and not c.network_context(pc,"client",server))
        local transmitter=pc.Transmitter
        pc.Transmitter=nil
        local reads=0
        pc.GetTransmitter=function() reads=reads+1 return transmitter end
        net.GetOwner=function() return transmitter end
        assert(c.network_context(pc,"server") and reads==1)
        net.GetOwner=function() return pc end
        assert(not c.network_context(pc,"server"))
        net.GetOwner=function() return transmitter end
        pc.HasAuthority=function() return false end
        pc.IsLocalPlayerController=function() return true end
        world=""
        assert(not c.get_context() and not c.network_context(pc,"server"))
        assert(not c.network_context(pc,"client"))
        local client=assert(c.network_context(pc,"client",server))
        assert(client.world==server.world and client.remote)
        pc.PlayerState.PlayerUId=guid(2)
        assert(not c.network_context(pc,"client",server))
        pc.PlayerState.PlayerUId=guid(1)
        pc.PlayerState.PalStorage.TargetContainer=container(12)
        assert(not c.network_context(pc,"client",server))
        pc.PlayerState.PalStorage.TargetContainer=box
        pc.PlayerState.GetOwner=function() return obj({}) end
        assert(not c.network_context(pc,"client",server))
    """)
