-- reframework/autorun/MHW_HR_BYPASS_A_V1.lua
-- Monster Hunter Wilds Hardware Reset Bypass
--
-- Features:
--   * Persistent config saved to a single config file
--   * Upscaling Type / Quality apply
--   * Frame Generation apply via proven Path A transaction
--   * Reflex GUI-sync apply via proven Path A transaction
--   * Hardware-reset popup (notify id 237) suppression/autocomplete
--   * Optional boot watchdog: after popup 237 is handled, apply enabled saved settings

------------------------------------------------------------
-- Script constants
------------------------------------------------------------
local SCRIPT_NAME = "MHW_HR_BYPASS_A_V1"
local CONFIG_FILE_NAME = "MHW_BOOT_CONFIG.lua"
local CONFIG_PATH = "reframework/data/" .. CONFIG_FILE_NAME
local LEGACY_CONFIG_PATH = CONFIG_FILE_NAME

local FG_OPTION_ID = 233
local REFLEX_OPTION_ID = 216
local APPLY_PAYLOAD = 0x100000000000000
local HWRESET_NOTIFY_ID = 237

------------------------------------------------------------
-- Cached game objects
------------------------------------------------------------
local guiMgr = nil
local optionMgr = nil
local graphicsMgr = nil
local upscaleSetting = nil
local reflexObj = nil

------------------------------------------------------------
-- Menu option ids and display names
------------------------------------------------------------
local Options = {
    UpscaleType = 232,
    FrameGeneration = 233,
    UpscaleMode = 234,
}

local UpscaleTypeNames = {
    [0] = "NVIDIA",
    [1] = "AMD FSR",
    [2] = "XeSS",
    [3] = "Disabled",
}

local QualityNames = {
    [0] = "DLAA / Native",
    [4] = "Quality",
    [5] = "Balanced",
    [6] = "Performance",
    [8] = "Ultra Performance",
}

local FrameGenNames = {
    [5] = "Disabled",
    [4] = "AMD FSR FG",
    [3] = "NVIDIA DLSS Auto",
    [2] = "NVIDIA DLSS 4X",
    [1] = "NVIDIA DLSS 3X",
    [0] = "NVIDIA DLSS 2X",
}

local ReflexNames = {
    [2] = "Off",
    [0] = "On",
    [1] = "On + Boost",
}

local upscaletype_values = {0, 1, 2, 3}
local quality_values = {0, 4, 5, 6, 8}
local framegen_values = {5, 4, 3, 2, 1, 0}
local reflex_values = {2, 0, 1}

------------------------------------------------------------
-- Persistent user selections and boot toggles
------------------------------------------------------------
local desired = {
    upscale_type = 3,
    quality = 4,
    framegen = 5,
    reflex = 2,
}

local boot = {
    enable_apply_after_hwreset = false,
    enable_hwreset_suppression = false,
    enable_upscale_type = false,
    enable_quality = false,
    enable_framegen = false,
    enable_reflex = false,
    startup_window_seconds = 25.0,
    boot_apply_delay_seconds = 2.5,
}

------------------------------------------------------------
-- Runtime startup/watchdog state
------------------------------------------------------------
local startup_armed = true
local pending_boot_apply = false
local pending_boot_apply_at = 0.0
local pending_boot_apply_deadline = 0.0
local boot_apply_done = false

------------------------------------------------------------
-- Small utility helpers
------------------------------------------------------------
local function file_exists(path)
    local f = io.open(path, "r")
    if f then
        f:close()
        return true
    end
    return false
end

local function read_all_text(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local content = f:read("*a")
    f:close()
    return content
end

local function safe_method(obj, fn)
    if obj == nil then return nil end
    local ok, result = pcall(fn)
    if ok then return result end
    return nil
end

local function call_method(obj, name, ...)
    if not obj then return nil end
    local args = {...}
    local ok, ret = pcall(function()
        return obj:call(name, table.unpack(args))
    end)
    if ok then return ret end
    return nil
end

local function is_obj(v)
    if v == nil then return false end
    local ok = pcall(function() return v:get_type_definition() end)
    return ok
end

local function find_value_index(values, current_value)
    for i, v in ipairs(values) do
        if v == current_value then return i end
    end
    return 1
end

------------------------------------------------------------
-- Config load/save
------------------------------------------------------------
local function choose_existing_config_path()
    if file_exists(CONFIG_PATH) then return CONFIG_PATH end
    if file_exists(LEGACY_CONFIG_PATH) then return LEGACY_CONFIG_PATH end
    return nil
end

local function load_config()
    local path = choose_existing_config_path()
    if not path then
        return false
    end

    local content = read_all_text(path)
    if not content or content == "" then
        return false
    end

    local loader = load(content, "@" .. path, "t", {})
    if not loader then
        return false
    end

    local ok, data = pcall(loader)
    if not ok or type(data) ~= "table" then
        return false
    end

    if type(data.desired) == "table" then
        if data.desired.upscale_type ~= nil then desired.upscale_type = data.desired.upscale_type end
        if data.desired.quality ~= nil then desired.quality = data.desired.quality end
        if data.desired.framegen ~= nil then desired.framegen = data.desired.framegen end
        if data.desired.reflex ~= nil then desired.reflex = data.desired.reflex end
    end

    if type(data.boot) == "table" then
        if data.boot.enable_apply_after_hwreset ~= nil then boot.enable_apply_after_hwreset = data.boot.enable_apply_after_hwreset end
        if data.boot.enable_hwreset_suppression ~= nil then boot.enable_hwreset_suppression = data.boot.enable_hwreset_suppression end
        if data.boot.enable_upscale_type ~= nil then boot.enable_upscale_type = data.boot.enable_upscale_type end
        if data.boot.enable_quality ~= nil then boot.enable_quality = data.boot.enable_quality end
        if data.boot.enable_framegen ~= nil then boot.enable_framegen = data.boot.enable_framegen end
        if data.boot.enable_reflex ~= nil then boot.enable_reflex = data.boot.enable_reflex end
        if data.boot.startup_window_seconds ~= nil then boot.startup_window_seconds = data.boot.startup_window_seconds end
        if data.boot.boot_apply_delay_seconds ~= nil then boot.boot_apply_delay_seconds = data.boot.boot_apply_delay_seconds end
    end

    return true
end

local function save_config()
    local ok = pcall(function()
        local f = assert(io.open(CONFIG_PATH, "w"))
        f:write("return {\n")
        f:write("  desired = {\n")
        f:write("    upscale_type = " .. tostring(desired.upscale_type) .. ",\n")
        f:write("    quality = " .. tostring(desired.quality) .. ",\n")
        f:write("    framegen = " .. tostring(desired.framegen) .. ",\n")
        f:write("    reflex = " .. tostring(desired.reflex) .. ",\n")
        f:write("  },\n")
        f:write("  boot = {\n")
        f:write("    enable_apply_after_hwreset = " .. tostring(boot.enable_apply_after_hwreset) .. ",\n")
        f:write("    enable_hwreset_suppression = " .. tostring(boot.enable_hwreset_suppression) .. ",\n")
        f:write("    enable_upscale_type = " .. tostring(boot.enable_upscale_type) .. ",\n")
        f:write("    enable_quality = " .. tostring(boot.enable_quality) .. ",\n")
        f:write("    enable_framegen = " .. tostring(boot.enable_framegen) .. ",\n")
        f:write("    enable_reflex = " .. tostring(boot.enable_reflex) .. ",\n")
        f:write("    startup_window_seconds = " .. tostring(boot.startup_window_seconds) .. ",\n")
        f:write("    boot_apply_delay_seconds = " .. tostring(boot.boot_apply_delay_seconds) .. ",\n")
        f:write("  },\n")
        f:write("}\n")
        f:flush()
        f:close()
    end)

    if ok then
        load_config()
        return true
    end
    return false
end

------------------------------------------------------------
-- Object initialization
------------------------------------------------------------
local function initialize()
    if guiMgr == nil then
        guiMgr = sdk.get_managed_singleton("app.GUIManager")
    end
    if optionMgr == nil and guiMgr ~= nil then
        optionMgr = safe_method(guiMgr, function()
            return guiMgr:get_Option()
        end)
    end
    if graphicsMgr == nil then
        graphicsMgr = sdk.get_managed_singleton("app.GraphicsManager")
    end
    if upscaleSetting == nil and graphicsMgr ~= nil then
        upscaleSetting = safe_method(graphicsMgr, function()
            return graphicsMgr:get_UpscaleSetting()
        end)
    end
    if reflexObj == nil and upscaleSetting ~= nil then
        reflexObj = safe_method(upscaleSetting, function()
            return upscaleSetting:get_Reflex()
        end)
    end
end

local function require_ready()
    initialize()
    return optionMgr ~= nil and graphicsMgr ~= nil and upscaleSetting ~= nil and reflexObj ~= nil
end

------------------------------------------------------------
-- Option helpers and value mappings
------------------------------------------------------------
local function set_option_value(id, value)
    if optionMgr == nil then return false end
    return safe_method(optionMgr, function()
        optionMgr:setValue(id, value)
        return true
    end) == true
end

local function get_option_value(id)
    if optionMgr == nil then return nil end
    return safe_method(optionMgr, function()
        return optionMgr:getValue(id)
    end)
end

local function menu_type_to_runtime_algorithm(menu_value)
    if menu_value == 0 then return 1 end -- NVIDIA / DLSS
    if menu_value == 1 then return 2 end -- AMD FSR
    if menu_value == 2 then return 3 end -- XeSS
    if menu_value == 3 then return 0 end -- Disabled
    return menu_value
end

local function quality_to_opt234(q)
    if q == 0 then return 0 end
    if q == 4 then return 1 end
    if q == 5 then return 2 end
    if q == 6 then return 3 end
    if q == 8 then return 4 end
    return nil
end

------------------------------------------------------------
-- Core graphics apply paths
------------------------------------------------------------
local function sync_base_pipeline()
    if upscaleSetting ~= nil then
        safe_method(upscaleSetting, function() upscaleSetting:updateRequest(); return true end)
        safe_method(upscaleSetting, function() upscaleSetting:updateDevice(); return true end)
        safe_method(upscaleSetting, function() upscaleSetting:call("doUpdateDLSS"); return true end)
        safe_method(upscaleSetting, function() upscaleSetting:call("doUpdateReflex"); return true end)
    end

    if graphicsMgr ~= nil then
        safe_method(graphicsMgr, function() graphicsMgr:doInitializeUpscaleSetting(); return true end)
        safe_method(graphicsMgr, function() graphicsMgr:updateUpscaling(); return true end)
        safe_method(graphicsMgr, function() graphicsMgr:applyGraphicsSettingChange(); return true end)
    end

    if optionMgr ~= nil then
        safe_method(optionMgr, function() optionMgr:updateGraphicsSettings(); return true end)
        safe_method(optionMgr, function() optionMgr:updateRequests(); return true end)
        safe_method(optionMgr, function() optionMgr:applySetting(); return true end)
    end
end

local function apply_base_values(target_type, target_quality)
    if not require_ready() then return false end

    local runtime_algorithm = menu_type_to_runtime_algorithm(target_type)
    local desired_opt234 = quality_to_opt234(target_quality)

    set_option_value(Options.UpscaleType, target_type)
    if desired_opt234 ~= nil then
        set_option_value(Options.UpscaleMode, desired_opt234)
    end

    safe_method(upscaleSetting, function()
        upscaleSetting:set_Algorithm(runtime_algorithm)
        return true
    end)

    safe_method(upscaleSetting, function()
        upscaleSetting:set_Quality(target_quality)
        return true
    end)

    sync_base_pipeline()
    return true
end

local function apply_fg_path_a_value(fg_value)
    if not require_ready() then return false end

    local ok = true
    ok = set_option_value(FG_OPTION_ID, fg_value) and ok
    ok = (safe_method(optionMgr, function() return optionMgr:applySetting(FG_OPTION_ID, fg_value, APPLY_PAYLOAD) end) ~= nil) and ok
    ok = (safe_method(optionMgr, function() return optionMgr:updateRequests() end) ~= nil) and ok
    ok = (safe_method(optionMgr, function() return optionMgr:updateGraphicsSettings() end) ~= nil) and ok
    return ok
end

local function apply_reflex_value(reflex_value)
    if not require_ready() then return false end

    local ok = true
    ok = set_option_value(REFLEX_OPTION_ID, reflex_value) and ok
    ok = (safe_method(optionMgr, function() return optionMgr:applySetting(REFLEX_OPTION_ID, reflex_value, APPLY_PAYLOAD) end) ~= nil) and ok
    ok = (safe_method(optionMgr, function() return optionMgr:updateRequests() end) ~= nil) and ok
    ok = (safe_method(optionMgr, function() return optionMgr:updateGraphicsSettings() end) ~= nil) and ok
    return ok
end

local function apply_all_selected()
    if not require_ready() then return false end

    local ok_base = apply_base_values(desired.upscale_type, desired.quality)
    local ok_fg = apply_fg_path_a_value(desired.framegen)
    -- Keep Reflex last because FG can touch option 216.
    local ok_reflex = apply_reflex_value(desired.reflex)

    return ok_base and ok_fg and ok_reflex
end

local function apply_enabled_boot_settings()
    if not require_ready() then return false end

    local current_type = get_option_value(Options.UpscaleType)
    local current_quality = safe_method(upscaleSetting, function() return upscaleSetting:get_Quality() end)

    local target_type = boot.enable_upscale_type and desired.upscale_type or (current_type or desired.upscale_type)
    local target_quality = boot.enable_quality and desired.quality or (current_quality or desired.quality)

    local ok = true

    if boot.enable_upscale_type or boot.enable_quality then
        ok = apply_base_values(target_type, target_quality) and ok
    end
    if boot.enable_framegen then
        ok = apply_fg_path_a_value(desired.framegen) and ok
    end
    if boot.enable_reflex then
        ok = apply_reflex_value(desired.reflex) and ok
    end

    return ok
end

------------------------------------------------------------
-- Startup suppression and watchdog
------------------------------------------------------------
local function arm_startup_window()
    startup_armed = true
    pending_boot_apply = false
    pending_boot_apply_at = 0.0
    pending_boot_apply_deadline = 0.0
    boot_apply_done = false
end

local function schedule_boot_apply(delay_seconds)
    pending_boot_apply = true
    pending_boot_apply_at = os.clock() + (delay_seconds or 0.5)
    pending_boot_apply_deadline = os.clock() + 20.0
end

local function list_choices(notifyWindowInfo)
    local out = {}
    local list = call_method(notifyWindowInfo, "get_ChoisesTextInfo")
    if not is_obj(list) then return out end

    local count = call_method(list, "get_Count")
    if type(count) ~= "number" then return out end

    for i = 0, count - 1 do
        out[#out + 1] = call_method(list, "get_Item", i)
    end
    return out
end

local function autocomplete_hwreset_and_skip(info)
    local defaultIndex = call_method(info, "get_DefaultIndex")
    local selectedIndex = call_method(info, "get_SelectedIndex")
    local choiceCount = #list_choices(info)
    local targetIndex = 0

    if type(defaultIndex) == "number" and defaultIndex >= 0 then
        targetIndex = defaultIndex
    elseif type(selectedIndex) == "number" and selectedIndex >= 0 then
        targetIndex = selectedIndex
    elseif choiceCount <= 1 then
        targetIndex = 0
    end

    pcall(function() info:set_SelectedIndex(targetIndex) end)

    local updateAction = call_method(info, "get_UpdateAction")
    if updateAction then
        pcall(function() updateAction:execute() end)
    end

    pcall(function() info:executeWindowEndFunc() end)
end

------------------------------------------------------------
-- Script startup
------------------------------------------------------------
load_config()
arm_startup_window()

------------------------------------------------------------
-- Hook: suppress/autocomplete hardware-reset popup 237
------------------------------------------------------------
local td_notify = sdk.find_type_definition("app.cGUISystemModuleNotifyWindowApp")
local md_requestNotifyWindow = td_notify and td_notify:get_method("requestNotifyWindow") or nil
if md_requestNotifyWindow then
    sdk.hook(md_requestNotifyWindow, function(args)
        local info = sdk.to_managed_object(args[3])
        if not info then return end

        local id = call_method(info, "get_NotifyWindowId")
        if id ~= HWRESET_NOTIFY_ID then return end
        if not startup_armed then return end

        if boot.enable_apply_after_hwreset and not boot_apply_done then
            schedule_boot_apply(boot.boot_apply_delay_seconds)
        end

        startup_armed = false

        if not boot.enable_hwreset_suppression then return end

        autocomplete_hwreset_and_skip(info)
        return sdk.PreHookResult.SKIP_ORIGINAL
    end, nil)
end

------------------------------------------------------------
-- Frame update: delayed boot apply after popup 237 handling
------------------------------------------------------------
re.on_frame(function()
    if not pending_boot_apply then return end
    if boot_apply_done then
        pending_boot_apply = false
        return
    end
    if os.clock() < pending_boot_apply_at then return end
    if os.clock() > pending_boot_apply_deadline then
        pending_boot_apply = false
        return
    end

    if apply_enabled_boot_settings() then
        pending_boot_apply = false
        boot_apply_done = true
    else
        pending_boot_apply_at = os.clock() + 0.75
    end
end)

------------------------------------------------------------
-- UI helpers
------------------------------------------------------------
local function enum_cycle(label, values, names, current_value)
    local idx = find_value_index(values, current_value)

    imgui.text(label .. ": " .. (names[current_value] or tostring(current_value)))
    if imgui.button("<##" .. label) then
        idx = idx - 1
        if idx < 1 then idx = #values end
        current_value = values[idx]
    end
    imgui.same_line()
    if imgui.button(">##" .. label) then
        idx = idx + 1
        if idx > #values then idx = 1 end
        current_value = values[idx]
    end

    return current_value
end

------------------------------------------------------------
-- Final UI
------------------------------------------------------------
re.on_draw_ui(function()
    if not imgui.tree_node(SCRIPT_NAME) then return end

    initialize()

    -- Upscaling Type
    desired.upscale_type = enum_cycle("Upscaling Type", upscaletype_values, UpscaleTypeNames, desired.upscale_type)
    local changed, value = imgui.checkbox("Enable Upscaling Type on boot", boot.enable_upscale_type)
    if changed then boot.enable_upscale_type = value end

    -- Upscaling Quality
    desired.quality = enum_cycle("Upscaling Quality", quality_values, QualityNames, desired.quality)
    changed, value = imgui.checkbox("Enable Upscaling Quality on boot", boot.enable_quality)
    if changed then boot.enable_quality = value end

    -- Frame Generation
    desired.framegen = enum_cycle("Frame Generation", framegen_values, FrameGenNames, desired.framegen)
    changed, value = imgui.checkbox("Enable Frame Generation on boot", boot.enable_framegen)
    if changed then boot.enable_framegen = value end

    -- Reflex
    desired.reflex = enum_cycle("Reflex", reflex_values, ReflexNames, desired.reflex)
    changed, value = imgui.checkbox("Enable Reflex on boot", boot.enable_reflex)
    if changed then boot.enable_reflex = value end

    imgui.separator()

    -- Boot/watchdog controls
    changed, value = imgui.checkbox("Enable boot watchdog after hardware reset", boot.enable_apply_after_hwreset)
    if changed then boot.enable_apply_after_hwreset = value end

    changed, value = imgui.checkbox("Suppress hardware reset popup", boot.enable_hwreset_suppression)
    if changed then boot.enable_hwreset_suppression = value end

    imgui.separator()

    -- Final buttons only
    if imgui.button("Apply Now + Save Config") then
        apply_all_selected()
        save_config()
    end

    imgui.same_line()
    if imgui.button("Save Configuration") then
        save_config()
    end

    imgui.separator()
    imgui.text("Alpha V1.0 By Kaneda")

    imgui.tree_pop()
end)
