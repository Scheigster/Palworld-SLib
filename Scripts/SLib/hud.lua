local ue = require("SLib.ue4ss_read")
local valid, safe, unwrap = ue.valid, ue.safe, ue.unwrap
local hud = {}
local fallback = {}

-- Shared variables contain primitives only. All claims are serialized on the GameThread.
local function get(key)
    if ModRef then
        return ModRef:GetSharedVariable(key)
    end
    return fallback[key]
end

local function put(key, value)
    if ModRef then
        ModRef:SetSharedVariable(key, value)
    else
        fallback[key] = value
    end
end

local function channel(parent, region)
    local address = ue.address(parent)
    if address then
        return "SLib.hud." .. address .. "." .. region
    end
end

---@class SLib.Claim
---@field release fun(self: SLib.Claim)

---@param parent SLib.Object
---@param region string
---@return SLib.Claim?
function hud.claim(parent, region)
    local key = channel(parent, "anchor." .. region)
    if not key or get(key) == true then
        return
    end
    put(key, true)
    return {
        release = function(self)
            if not self.closed then
                self.closed = true
                put(key, false)
            end
        end,
    }
end

local mask = {}
mask.__index = mask

function mask:refresh()
    if self.closed or not valid(self.row) then
        return false
    end
    local row = self.row
    local opacity = safe(function()
        return row.RenderOpacity
    end)
    if type(opacity) ~= "number" then
        return false
    end
    if opacity ~= 0 then
        put(self.key .. ".opacity", opacity)
        if not pcall(function()
            row:SetRenderOpacity(0)
        end) then
            return false
        end
    end
    return safe(function()
        return row.RenderOpacity == 0
    end)
end

function mask:release()
    if self.closed then
        return
    end
    self.closed = true
    local n = get(self.key) - 1
    put(self.key, n)
    if n > 0 or not valid(self.row) then
        return
    end
    local original = get(self.key .. ".opacity")
    pcall(function()
        if self.row.RenderOpacity == 0 then
            self.row:SetRenderOpacity(original)
        end
    end)
end

---@class SLib.Mask : SLib.Claim
---@field refresh fun(self: SLib.Mask): boolean

---@param row SLib.Object
---@return SLib.Mask?
function hud.hide(row)
    local key = channel(row, "hide")
    if not key then
        return
    end
    local n = get(key) or 0
    if n == 0 then
        local opacity = safe(function()
            return row.RenderOpacity
        end)
        if type(opacity) ~= "number" then
            return
        end
        put(key .. ".opacity", opacity)
    end
    put(key, n + 1)
    local request = setmetatable({ row = row, key = key }, mask)
    if request:refresh() then
        return request
    end
    request:release()
end

function hud.owned(widget, pc)
    local owner = valid(widget) and ue.address(safe(function()
        return widget:GetOwningPlayer()
    end))
    return owner and owner == ue.address(pc)
end

function hud.find(pc, class, accept, cached)
    local function matches(widget)
        return hud.owned(widget, pc) and (not accept or safe(function()
            return accept(widget)
        end))
    end
    if matches(cached) then
        return cached
    end
    for _, widget in
        ipairs(safe(function()
            return FindAllOf(class)
        end) or {})
    do
        if matches(widget) then
            return widget
        end
    end
end

function hud.mount(pc)
    return hud.find(pc, "WBP_PalSkill_KeyGuide_C")
end

function hud.weapons(pc, cached, container)
    return hud.find(pc, "WBP_Ingame_WeaponChange_C", function(panel)
        return valid(panel:GetParent()) and ue.address(panel.BoundLoadoutConatiner) == container
    end, cached)
end

function hud.visible_party(gauge)
    return valid(gauge) and safe(function()
        return gauge:IsVisible() and valid(gauge:GetParent())
    end)
end

function hud.party(pc)
    return hud.find(pc, "WBP_Ingame_PalHPGauge_C", hud.visible_party)
end

function hud.reticle_distance(pos, width, height)
    return math.sqrt((pos.X - width / 2) ^ 2 + (pos.Y - height / 2) ^ 2)
end

local interaction = {}
interaction.__index = interaction

function hud.interactions()
    return setmetatable({}, interaction)
end

function interaction:anchor(pc, target)
    if not hud.owned(self.listener, pc) then
        if self.retry and self.retry > 0 then
            self.retry = self.retry - 1
            return
        end
        self.listener = hud.find(pc, "WBP_PalHUD_InGame_InputListener_C")
        if not self.listener then
            self.retry = 60
            return
        end
    end
    local listener = self.listener
    local canvas = listener.WBP_PalInteractiveObjectIndicatorCanvas
    if valid(canvas) and canvas:IsVisible() then
        local object = canvas["Interactive Object"]
        local box = canvas.IndicatorVerticalBox
        if
            valid(object)
            and valid(box)
            and box:IsVisible()
            and target.id
            and ue.address(ue.safe(function()
                    return object:GetOwner()
                end))
                == target.id
        then
            return box, true
        end
        return listener.WidgetTree.RootWidget, false, canvas.CanvasPanel_1
    end
    return listener.WidgetTree.RootWidget, false
end

-- A loose pickup can share the reticle with an unrelated ore deposit. The game
-- translates its canvas in HUD units, with the pivot at the left centre.
function hud.avoid_interaction(panel, x, y, w, h, limit)
    if not valid(panel) or not panel:IsVisible() then
        return y
    end
    local offset, size = panel.RenderTransform.Translation, panel:GetDesiredSize()
    if size.X <= 0 or size.Y <= 0 then
        return y
    end
    local pivot = panel.Slot:GetAlignment()
    local left, top = offset.X - pivot.X * size.X, offset.Y - pivot.Y * size.Y
    -- Buildings show durability and owner information immediately below the action.
    local bottom = top + size.Y + h
    if x + w <= left or x >= left + size.X or y + h <= top or y >= bottom then
        return y
    end
    if top >= h then
        return top - h
    end
    return bottom + h <= limit and bottom or -1
end

local function collect_gauges(canvas, layout, pc)
    if not hud.owned(canvas, pc) or not safe(function()
        return canvas:IsVisible()
    end) then
        return
    end
    local width, height = ue.viewport(layout, pc)
    if not width then
        return
    end
    local candidates = {}
    local function consider(key, value, boss)
        local widget = unwrap(value)
        if not valid(widget) or not widget:IsVisible() then
            return
        end
        local gauge = boss and widget.WBP_IngameBossHP or widget.WBP_EnemyGauge
        local actor = unwrap(key)
        if not valid(gauge) or not gauge:IsVisible() or not valid(actor) then
            return
        end
        local loc = actor:K2_GetActorLocation()
        local pos = ue.project(layout, pc, loc, width, height)
        if pos then
            candidates[#candidates + 1] = {
                actor = actor,
                gauge = gauge,
                loc = loc,
                boss = boss,
                friendly = not boss and widget.chachedFriendFlag == true,
                offset = hud.reticle_distance(pos, width, height),
            }
        end
    end
    canvas.DisplayedPalGaugeMap:ForEach(function(key, value)
        consider(key, value, false)
    end)
    if canvas.DisplayedBossUGaugeMap then
        canvas.DisplayedBossUGaugeMap:ForEach(function(key, value)
            consider(key, value, true)
        end)
    end

    return candidates
end

function hud.gauges(canvas, layout, pc)
    return safe(function()
        return collect_gauges(canvas, layout, pc)
    end)
end

return hud
