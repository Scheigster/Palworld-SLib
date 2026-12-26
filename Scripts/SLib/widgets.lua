local widgets = {}
local actions, installed = {}, false
local font_obj
local VIS_HIT_TEST_INVISIBLE = 3
local WIDGET_LIB_PATH = "/Script/UMG.Default__WidgetBlueprintLibrary"
local SMALL_BTN_ASSET = "/Game/Pal/Blueprint/UI/UserInterface/ESCMenu/WBP_MenuESC_Button_S"
local SMALL_BTN_CLASS = SMALL_BTN_ASSET .. ".WBP_MenuESC_Button_S_C"
local SMALL_BTN_CLICK_FN = SMALL_BTN_CLASS
    .. ":BndEvt__WBP_MenuESC_Button_WBP_PalInvisibleButton_K2Node_ComponentBoundEvent_0_CommonButtonBaseClicked__DelegateSignature"
local ue = require("SLib.ue4ss_read")
local safe, is_valid, addr_of, unwrap = ue.safe, ue.valid, ue.address, ue.unwrap

local function slate_color(rgba)
    return {
        SpecifiedColor = { R = rgba.R, G = rgba.G, B = rgba.B, A = rgba.A or 1.0 },
        ColorUseRule = 0,
    }
end

function widgets.game_font()
    if is_valid(font_obj) then
        return font_obj
    end
    local f = safe(function()
        return StaticFindObject("/Game/Pal/Font/Ft_PalDefaultFont.Ft_PalDefaultFont")
    end)
    if is_valid(f) then
        font_obj = f
        return f
    end
    return nil
end

-- Only engine classes and the library's own button class are shared across trees.
local classes = {}
local function find_class(path)
    local cached = classes[path]
    if is_valid(cached) then
        return cached
    end
    local cls = safe(function()
        return StaticFindObject(path)
    end)
    if is_valid(cls) and (path:match("^/Script/UMG%.") or path == SMALL_BTN_CLASS) then
        classes[path] = cls
    end
    return cls
end

function widgets.construct(tree, class_path)
    if not is_valid(tree) then
        return nil
    end
    local cls = find_class(class_path)
    if not is_valid(cls) then
        return nil
    end
    ---@cast cls UClass
    local obj = safe(function()
        return StaticConstructObject(cls, tree)
    end)
    return is_valid(obj) and obj or nil
end

local function set_button_text(btn, text)
    if not is_valid(btn) then
        return
    end
    pcall(function()
        if btn.Text_Main and btn.Text_Main:IsValid() then
            btn.Text_Main:SetText(FText(tostring(text or "")))
        end
    end)
end

function widgets.blueprint(pc, asset)
    local lib = find_class(WIDGET_LIB_PATH)
    if not is_valid(lib) or not is_valid(pc) then
        return
    end
    local path = asset .. "." .. asset:match("[^/]+$") .. "_C"
    local cls = find_class(path)
    if not is_valid(cls) then
        pcall(function()
            LoadAsset(asset)
        end)
        cls = find_class(path)
    end
    if is_valid(cls) then
        return safe(function()
            return lib:Create(pc, cls, pc)
        end)
    end
end

function widgets.hovered(button)
    if not is_valid(button) then
        return false
    end
    if safe(function()
        return button:IsHovered()
    end) then
        return true
    end
    local inner = safe(function()
        return button.WBP_PalInvisibleButton
    end)
    return is_valid(inner) and safe(function()
        return inner:IsHovered()
    end) == true
end

function widgets.button(ui, label, on_click)
    local btn = widgets.blueprint(ui.pc, SMALL_BTN_ASSET)
    if not is_valid(btn) then
        return nil
    end
    set_button_text(btn, label)
    local a = addr_of(btn)
    if a and on_click then
        ui.actions[a], actions[a] = on_click, on_click
    end
    return btn
end

function widgets.text(tree, text, size, color, hit_test_invisible, auto_wrap)
    local tb = widgets.construct(tree, "/Script/UMG.TextBlock")
    if not tb then
        return nil
    end
    pcall(function()
        tb:SetText(FText(tostring(text or "")))
    end)
    pcall(function()
        tb:SetColorAndOpacity(slate_color(color))
    end)
    local fobj = widgets.game_font()
    pcall(function()
        local font = tb.Font
        if fobj then
            font.FontObject = fobj
        end
        font.Size = size or 14
        tb:SetFont(font)
    end)
    if auto_wrap then
        pcall(function()
            tb:SetAutoWrapText(true)
        end)
        pcall(function()
            tb.AutoWrapText = true
        end)
    end
    if hit_test_invisible then
        pcall(function()
            tb:SetVisibility(VIS_HIT_TEST_INVISIBLE)
        end)
    end
    return tb
end

function widgets.border(tree, color, hit_test_invisible)
    local b = widgets.construct(tree, "/Script/UMG.Border")
    if not b then
        return nil
    end
    pcall(function()
        b:SetBrushColor(color)
    end)
    if hit_test_invisible then
        pcall(function()
            b:SetVisibility(VIS_HIT_TEST_INVISIBLE)
        end)
    end
    return b
end

function widgets.add(canvas, child, x, y, w, h, z)
    if not is_valid(canvas) or not is_valid(child) then
        return nil
    end
    local slot = safe(function()
        return canvas:AddChildToCanvas(child)
    end)
    if is_valid(slot) then
        pcall(function()
            slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
            slot:SetAlignment({ X = 0, Y = 0 })
            slot:SetPosition({ X = x, Y = y })
            slot:SetSize({ X = w, Y = h })
            if z then
                slot:SetZOrder(z)
            end
        end)
    end
    return slot
end

function widgets.release(ui)
    for address, fn in pairs(ui.actions or {}) do
        if actions[address] == fn then
            actions[address] = nil
        end
    end
    ui.actions = {}
end

function widgets.install()
    if installed then
        return true
    end
    pcall(function()
        LoadAsset(SMALL_BTN_ASSET)
    end)
    local ok, err = pcall(function()
        RegisterHook(SMALL_BTN_CLICK_FN, function(self_param)
            local address = addr_of(unwrap(self_param))
            local fn = actions[address]
            if not fn then
                return
            end
            -- Leave ProcessEvent before changing the widget tree. A rebuild retires pending clicks.
            ExecuteInGameThread(function()
                if actions[address] ~= fn then
                    return
                end
                local success, message = pcall(fn)
                if not success then
                    print("[SLib] UI callback failed: " .. tostring(message) .. "\n")
                end
            end)
        end)
    end)
    if not ok then
        print("[SLib] Button hook unavailable: " .. tostring(err) .. "\n")
    end
    installed = ok
    return ok
end

widgets.safe, widgets.valid, widgets.address, widgets.unwrap = safe, is_valid, addr_of, unwrap
return widgets
