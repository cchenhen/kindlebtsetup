local logger = require("logger")
local DataStorage = require("datastorage")

local GetText = {
    translation = {},
    loaded_lang = nil,
}

local GetText_mt = {}
local doInitTranslation

function GetText_mt.__call(_, msgid)
    local current_lang
    if G_reader_settings then
        current_lang = G_reader_settings:readSetting("language")
    end
    if current_lang ~= GetText.loaded_lang then
        doInitTranslation()
    end
    return GetText.translation[msgid] or msgid
end

local function c_escape(what_full, what)
    if what == "\n" then return ""
    elseif what == "n" then return "\n"
    elseif what == "t" then return "\t"
    elseif what == "r" then return "\r"
    else return what_full
    end
end

local function loadPoFile(filepath)
    local po = io.open(filepath, "r")
    if not po then
        logger.dbg("BT Setup i18n: cannot open translation file:", filepath)
        return false
    end

    local data = {}
    local what = nil
    while true do
        local line = po:read("*l")
        if line == nil or line == "" then
            if data.msgid and data.msgid ~= "" and data.msgstr and data.msgstr ~= "" then
                GetText.translation[data.msgid] = string.gsub(data.msgstr, "(\\(.))", c_escape)
            end
            if line == nil then break end
            data = {}
            what = nil
        else
            if not line:match("^#") then
                local w, s = line:match("^%s*(%a+)%s+\"(.*)\"%s*$")
                if w then
                    what = w
                else
                    s = line:match("^%s*\"(.*)\"%s*$")
                end
                if what and s then
                    s = s:gsub("\\n", "\n")
                    s = s:gsub('\\"', '"')
                    s = s:gsub("\\\\", "\\")
                    data[what] = (data[what] or "") .. s
                end
            end
        end
    end
    po:close()
    return true
end

local function getPluginDir()
    local info = debug.getinfo(1, "S")
    local script_path = info and info.source
    if script_path and script_path:sub(1, 1) == "@" then
        script_path = script_path:sub(2)
    end
    if script_path then
        return script_path:match("(.*/)")
    end
    return DataStorage:getDataDir() .. "/plugins/kindlebtsetup.koplugin/"
end

local PLUGIN_DIR = getPluginDir()

doInitTranslation = function()
    GetText.translation = {}

    local lang_setting
    if G_reader_settings then
        lang_setting = G_reader_settings:readSetting("language")
    end
    GetText.loaded_lang = lang_setting

    if lang_setting and lang_setting:match("^zh") then
        return
    end

    local lang
    if lang_setting and lang_setting ~= "" and lang_setting ~= "C" then
        lang = lang_setting:gsub("%..*", "")
    else
        lang = "en"
    end

    local po_file = PLUGIN_DIR .. "l10n/" .. lang .. "/kindlebtsetup.po"
    local loaded = loadPoFile(po_file)

    if not loaded then
        local base_lang = lang:match("^(%a+)_")
        if base_lang then
            loaded = loadPoFile(PLUGIN_DIR .. "l10n/" .. base_lang .. "/kindlebtsetup.po")
        end
    end

    if not loaded and lang ~= "en" then
        loadPoFile(PLUGIN_DIR .. "l10n/en/kindlebtsetup.po")
    end
end

setmetatable(GetText, GetText_mt)
return GetText
