local ue = require("SLib.ue4ss_read")
local safe, is_valid, unwrap = ue.safe, ue.valid, ue.unwrap
local context = require("SLib.context")
local to_text = context.to_text
local inventory = require("SLib.inventory")
local key_down, pressed = inventory.key_down, inventory.pressed
local shortcuts = {}

local modifiers = { LEFT_ALT = "ALT", LEFT_CONTROL = "CONTROL", LEFT_SHIFT = "SHIFT" }
local names = {
    LEFT_ALT = "LeftAlt",
    LEFT_CONTROL = "LeftControl",
    LEFT_SHIFT = "LeftShift",
    INS = "Insert",
    DEL = "Delete",
    HOME = "Home",
    END = "End",
    PAGE_UP = "PageUp",
    PAGE_DOWN = "PageDown",
    ADD = "Add",
    SUBTRACT = "Subtract",
    MULTIPLY = "Multiply",
    DIVIDE = "Divide",
    DECIMAL = "Decimal",
}
local labels = {
    LEFT_ALT = "Alt",
    LEFT_CONTROL = "Ctrl",
    LEFT_SHIFT = "Shift",
    CONTROL = "Ctrl",
    ALT = "Alt",
    SHIFT = "Shift",
}
local captions = {
    eacute = "2",
    ["é"] = "2",
    MouseScrollUp = "MW↑",
    MouseScrollDown = "MW↓",
    MiddleMouseButton = "MMB",
    ThumbMouseButton = "M4",
    ThumbMouseButton2 = "M5",
}
local digits_by_index = { "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Zero" }
for i, word in ipairs(digits_by_index) do
    local key, digit, numpad = word:upper(), tostring(i % 10), "NumPad" .. word
    names[key], labels[key] = word, digit
    names["NUM_" .. key] = numpad
    captions[word], captions[numpad] = digit, "N" .. digit
end

local function valid_key(key)
    if type(key) ~= "string" or modifiers[key] then
        return false
    end
    local fn = tonumber(key:match("^F([1-9]%d?)$"))
    return names[key] or key:match("^[A-Z]$") or (fn and fn <= 24) or (Key and Key[key])
end

shortcuts.modifiers, shortcuts.valid_key = modifiers, valid_key
local aliases, canonical = { EAcute = "Two" }, { EAcute = "Two" }
for i, alias in ipairs({
    "Ampersand",
    "E_AccentAigu",
    "Quote",
    "Apostrophe",
    "LeftParantheses",
    "Hyphen",
    "E_AccentGrave",
    "Underscore",
    "C_Cedille",
    "A_AccentGrave",
}) do
    local digit = digits_by_index[i]
    aliases[digit], aliases[alias], canonical[alias] = alias, digit, digit
end

function shortcuts.caption(key_name, fallback)
    if type(key_name) ~= "string" then
        return fallback
    end
    if labels[key_name] then
        return labels[key_name]
    end
    local trimmed = key_name:match("^%s*(.-)%s*$")
    if trimmed == "" or trimmed == "None" then
        return fallback
    end
    trimmed = names[trimmed] or trimmed
    trimmed = canonical[trimmed] or trimmed
    if captions[trimmed] then
        return captions[trimmed]
    end
    if #trimmed == 1 then
        return trimmed:upper()
    end
    return trimmed:sub(1, 4)
end

function shortcuts.signature(key, mods)
    local prefix = { table.unpack(mods) }
    table.sort(prefix)
    key = names[key] or key
    prefix[#prefix + 1] = canonical[key] or key
    return table.concat(prefix, "+")
end

function shortcuts.resolve(cfg, actions)
    cfg.linked, cfg.physical, cfg.hotkeys, cfg.hints = {}, {}, {}, {}
    local master = cfg.master_key == "custom" and cfg.custom_master or cfg.master_key
    if not modifiers[master] and not valid_key(master) then
        return nil, "master_key"
    end
    local used, issue = {}, nil
    cfg.master, cfg.modifier, cfg.caption = names[master] or master, modifiers[master], labels[master] or master
    cfg.bindings, cfg.duplicates = { master_key = cfg.master }, {}
    for _, a in ipairs(actions) do
        local mode, value = cfg["mode_" .. a.id], cfg["key_" .. a.id]
        local key = type(value) == "table" and value.key or value
        local mods = {}
        if type(value) == "table" and value.modifiers ~= nil then
            mods = value.modifiers
        end
        if not valid_key(key) or type(mods) ~= "table" then
            return nil, a.id
        end
        local seen, count = {}, 0
        for i, mod in pairs(mods) do
            if
                math.type(i) ~= "integer"
                or i < 1
                or i > 3
                or seen[mod]
                or (mod ~= "ALT" and mod ~= "SHIFT" and mod ~= "CONTROL")
            then
                return nil, a.id
            end
            seen[mod], count = true, count + 1
        end
        for i = 1, count do
            if not mods[i] then
                return nil, a.id
            end
        end
        local prefix = {}
        if mode == "master" and a.linked then
            prefix[1] = cfg.modifier or master
            cfg.linked[a.linked] = names[key] or key
            cfg.physical[a.linked] = key
            cfg.hints[a.id] = cfg.caption .. "+" .. (labels[key] or key)
        elseif mode == "custom" then
            local spec, parts = { key }, {}
            for _, mod in ipairs(mods) do
                prefix[#prefix + 1] = mod
                spec[#spec + 1], parts[#parts + 1] = mod, labels[mod]
            end
            cfg.hotkeys[a.id] = spec
            if a.confirm then
                cfg.confirm_key = names[key] or key
            end
            parts[#parts + 1] = labels[key] or key
            cfg.hints[a.id] = table.concat(parts, "+")
        elseif mode ~= "off" then
            return nil, a.id
        end
        if mode ~= "off" then
            local path = "key_" .. a.id
            cfg.bindings[path] = names[key] or key
            if not cfg.modifier and (#prefix == 0 or mode == "master") then
                prefix = {}
            end
            local signature = shortcuts.signature(key, prefix)
            local other = key == master and "master_key" or used[signature]
            if other then
                local peer = other == "master_key" and other or "key_" .. other
                cfg.duplicates[path], cfg.duplicates[peer] = peer, cfg.duplicates[peer] or path
                issue = issue or other .. " / " .. a.id
            else
                used[signature] = a.id
            end
        end
    end
    -- A conflicting draft is for display only. Never activate or back it up.
    if issue then
        return nil, issue, cfg
    end
    return cfg
end

function shortcuts.conflicts(lang, cfg, native)
    local result, signature = {}, { lang }
    for path, key in pairs(cfg.bindings) do
        if cfg.duplicates[path] then
            result[path] = { peer = cfg.duplicates[path] }
            signature[#signature + 1] = path .. "=" .. cfg.duplicates[path]
        elseif native[key] then
            local actions = {}
            for action in pairs(native[key]) do
                actions[#actions + 1] = action
            end
            table.sort(actions)
            result[path] = { actions = actions }
            signature[#signature + 1] = path .. ":" .. table.concat(actions, ",")
        end
    end
    table.sort(signature)
    return result, table.concat(signature, "\n")
end

function shortcuts.held(pc, name)
    if is_valid(pc) then
        return safe(function()
            return key_down(pc, name)
        end)
    end
end

function shortcuts.sample(pc, master, keys, tracking, reserved, digits)
    local down = shortcuts.held(pc, master)
    if down == nil or (not down and not tracking) then
        return down
    end
    for _, name in ipairs(reserved or {}) do
        if name ~= master and pressed(pc, name) then
            return down, true
        end
    end
    for action, name in pairs(keys) do
        if pressed(pc, name) then
            return down, action
        end
    end
    for i = 1, digits or 0 do
        local name = digits_by_index[i]
        if name ~= master and pressed(pc, name) then
            return down, true
        end
    end
    return down, false
end

function shortcuts.each_binding(record)
    local options = safe(function()
        return FindFirstOf("PalOptionSubsystem")
    end)
    if not is_valid(options) then
        return
    end
    local function inspect(action, value)
        local label, mapping = to_text(unwrap(action)), unwrap(value)
        for _, field in ipairs({ "MainKey", "SecondaryKey" }) do
            local key = unwrap(mapping[field])
            local name = to_text(key and unwrap(key.KeyName))
            if name ~= "" and name ~= "None" then
                record(name, label)
                local alias = aliases[name]
                if alias then
                    record(alias, label)
                end
            end
        end
    end
    return pcall(function()
        local settings = unwrap(options:GetKeyConfigSettings())
        local mappings = unwrap(settings.MouseAndKeyboardActionMappings)
        if type(mappings) == "table" and not mappings.ForEach then
            for action, value in pairs(mappings) do
                inspect(action, value)
            end
        else
            mappings:ForEach(inspect)
        end
    end)
end

function shortcuts.blocked(ctx, menu_open)
    if not ctx then
        return true
    end
    return safe(function()
        return (menu_open or context.menu_open)(ctx)
    end) ~= false
end

function shortcuts.defer_tap(ticket, ms, later, take, single)
    later(ms, function()
        if take(ticket) then
            single(ticket)
        end
    end)
end

function shortcuts.arm(press, pending, hold_ms, later, hold)
    press.double = pending ~= nil
    if not hold_ms or not press.allowed then
        return
    end
    later(hold_ms, function()
        if not press.released and not press.used and press.allowed and not press.physical and hold(press) then
            press.used = true
        end
    end)
end

function shortcuts.release(press)
    if press.released then
        return
    end
    press.released = true
    if press.allowed and not press.used then
        return press.double and "double" or "single"
    end
end

---@param spec string[] Key followed by modifiers
---@param callback fun()
---@return boolean
---@return string?
function shortcuts.bind(spec, callback)
    local key = Key[spec[1]]
    if not key then
        return false, "Invalid key"
    end
    local mods = {}
    for i = 2, #spec do
        if not ModifierKey[spec[i]] then
            return false, "Invalid modifier"
        end
        mods[#mods + 1] = ModifierKey[spec[i]]
    end
    if #mods > 0 then
        return pcall(RegisterKeyBind, key, mods, callback)
    end
    return pcall(RegisterKeyBind, key, callback)
end

return shortcuts
