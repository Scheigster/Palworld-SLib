local action, name, guid, session, scripts, lib, module = ...
assert(not next(UEB.streams()), "Active UEBridge streams")
assert(not UEB.smart_utility_test or UEB.smart_utility_test().finished, "Active party test")

local function unique(class, predicate)
    local found
    for _, o in ipairs(FindAllOf(class) or {}) do
        if predicate(o) then
            assert(not found, "Ambiguous " .. class)
            found = o
        end
    end
    return found
end

local function visible(o) return o:IsVisible() end
local function ready(o) return o:IsVisible() and o:GetIsEnabled() end
local function selected()
    return FindFirstOf("PalGameInstance"):GetSelectedWorldSaveDirectoryName():ToString():match("(%x+)/?$")
end

-- The title buttons can already be enabled under the outgoing loading screen.
for _, class in ipairs({"WBP_LoadingScreen_C", "WBP_LoadingScreen_Transition_C"}) do
    for _, widget in ipairs(FindAllOf(class) or {}) do
        if visible(widget) then return {waiting=true, loading=true} end
    end
end

if action == "select" or action == "start" then
    local menu = unique("WBP_Title_WorldSelect_C", visible)
    if not menu then return {waiting=true} end
    local row = unique("WBP_Title_WorldSelect_ListContent_C", function(o)
        return visible(o) and o.Text_WorldName:GetText():ToString() == name
    end)
    if not row then return {waiting=true} end
    assert(row.BindedSaveDirectoryName:ToString() == guid
        and row.Text_MultiPlay_LocalWorld:GetText():ToString() == "OFF", "Unexpected world row")
    if action == "select" then
        assert(not menu.IsOpenedLocalWorldMenu, "Already selected")
        menu:OnClickedWorldButton_Internal(row)
    else
        if not menu.IsOpenedLocalWorldMenu or not ready(menu.WBP_Title_SettingsButton_Start) then
            return {waiting=true}
        end
        assert(menu.CachedLastClickedWorldButton:GetAddress() == row:GetAddress(), "Selection changed")
        menu:BndEvt__WBP_Title_WorldSelect_WBP_Title_SettingsButton_Start_K2Node_ComponentBoundEvent_2_OnClicked__DelegateSignature()
        assert(selected() == guid, "Unexpected selected folder")
    end
    return {done=true}
end

local title = unique("WBP_TitleMenu_C", visible)
if title and #(FindAllOf("PalItemContainerManager") or {}) == 0 then
    if not ready(title.WBP_Title_MenuButton_StartLocalGame) then return {waiting=true} end
    if action == "open" then
        title:BndEvt__WBP_TitleMenu_WBP_Title_MenuButton_StartLocalGame_K2Node_ComponentBoundEvent_0_OnClicked__DelegateSignature()
    elseif action == "quit" then
        assert(guid == "" or selected() == guid, "Title session changed")
        assert(unique("WBP_Title_C", visible)):OnClosedQuitGameDialog(true)
    else
        assert(action == "status", "Unexpected title")
    end
    return {title=true, done=true}
end
if action == "open" or action == "quit" then return {waiting=true} end

local old = package.path
package.path = scripts .. "/?.lua;" .. scripts .. "/../tools/?.lua;" .. (lib or scripts) .. "/?.lua;" .. old
local ok, adapter = pcall(require, module or "SLib.context")
package.path = old
assert(ok, adapter)
local ctx = adapter.get_context()
if not ctx or not ctx.inv_data or not ctx.inv_data:IsValid() then return {waiting=true} end
assert(ctx.player == "0-0-0-1" and ctx.pc:HasAuthority(), "Expected solo host")
local key = table.concat({ctx.world, ctx.player, ctx.pawn_id, ctx.controller_id, ctx.token, ctx.box_id}, ":")
if action == "status" then
    return {world=ctx.world, session=key, menu=adapter.menu_open(ctx)}
end
assert(ctx.world == guid and key == session, "Session changed")
if action == "party" then return adapter.observe_party(ctx) end
local function owned(o) return o:GetOwningPlayer():GetAddress() == ctx.controller_id end
if action == "escape" then
    assert(not adapter.menu_open(ctx), "Close the current menu")
    assert(unique("WBP_PalHUD_InGame_InputListener_C", owned)):OnTriggerEscape()
elseif action == "return" then
    local menu = unique("WBP_InGameMainMenu_C", function(o) return visible(o) and owned(o) end)
    if not menu or not menu.CurrentContentWidget:IsValid() then return {waiting=true} end
    local panel = menu.CurrentContentWidget
    assert(menu.CurrentTabType == 7 and panel:GetClass():GetFName():ToString() == "WBP_MenuESC_C"
        and panel.BPPalTextBlock_WorldName:GetText():ToString() == name, "Unexpected pause menu")
    panel:ConfirmReturnTitle(true)
else
    error("Unknown operation")
end
return {done=true}
