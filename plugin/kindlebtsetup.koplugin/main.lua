local Device = require("device")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Trapper = require("ui/trapper")
local DataStorage = require("datastorage")
local logger = require("logger")
local _ = require("gettext_btsetup")

local Core = require("btsetup_core")

local DEV_SCRIPT_PATH = "/usr/local/bin/dev_is_keyboard.sh"
local UDEV_RULE_PATH = "/etc/udev/rules.d/99-bt-keyboard.rules"
local DMCC_PATH = "/usr/bin/dmcc.sh"
local ACE_BT_CLI = "/usr/bin/ace_bt_cli"
local BT_CONFIG_PATH = "/var/local/zbluetooth/bt_config.conf"
local BACKUP_ROOT = "/mnt/us/kindlebtsetup-backups"
local LATEST_BACKUP_FILE = BACKUP_ROOT .. "/latest"
local CONTROLLER_SETTINGS = DataStorage:getSettingsDir() .. "/kindlebtcontroller.lua"
local DEFAULT_CMD_OUTPUT_LIMIT = 20000

local CORE_DUMP_MARKERS = {
    "/mnt/us/DISABLE_CORE_DUMP",
    "/mnt/us/DISABLE_CORE_DUMP_ALERT",
}

local DEV_SCRIPT_CONTENT = [[#!/bin/sh
DEVICE=$1
if evtest info $DEVICE | grep -q 'Event type 1 (Key)'; then
  if evtest info $DEVICE | grep -q 'Event code 16 (Q)'; then
    # Don't set these just because Key is supported -- that will
    # detect the touchscreen as a keyboard which breaks the UI
    echo ID_INPUT=1
    echo ID_INPUT_KEY=1
    echo ID_INPUT_KEYBOARD=1
  fi
fi
]]

local UDEV_RULE_CONTENT = [[KERNEL=="uhid", MODE="0660", GROUP="bluetooth"
ACTION=="add", SUBSYSTEM=="input", IMPORT+="/usr/local/bin/dev_is_keyboard.sh %N"
]]

local KindleBtSetup = WidgetContainer:extend {
    name = "KindleBtSetup",
}

local function trim(value)
    return tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

function KindleBtSetup:init()
    logger.info("Kindle BT Setup: initializing")
    self.ui.menu:registerToMainMenu(self)
end

function KindleBtSetup:fileExists(path)
    local file = io.open(path, "r")
    if file then
        file:close()
        return true
    end
    return false
end

function KindleBtSetup:readFile(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local content = file:read("*all")
    file:close()
    return content
end

function KindleBtSetup:writeFile(path, content)
    local file = io.open(path, "w")
    if not file then return false end
    file:write(content or "")
    file:close()
    return true
end

function KindleBtSetup:removePath(path)
    os.remove(path)
end

function KindleBtSetup:runCommand(command, max_bytes)
    max_bytes = max_bytes or DEFAULT_CMD_OUTPUT_LIMIT
    logger.info("Kindle BT Setup command:", command)
    local limited_command = string.format("(%s) 2>&1 | head -c %d", command, max_bytes)
    local handle = io.popen(limited_command)
    if not handle then
        return ""
    end
    local output = handle:read("*all") or ""
    handle:close()
    if #output >= max_bytes then
        output = output .. "\n[Kindle BT Setup: output truncated]\n"
    end
    logger.info("Kindle BT Setup command output:", output)
    return output
end

function KindleBtSetup:runStringTaskWithTrap(message, task, on_done)
    Trapper:wrap(function()
        local completed, result = Trapper:dismissableRunInSubprocess(task, message, true)
        if not completed then
            UIManager:show(InfoMessage:new { text = _("操作已取消"), timeout = 2 })
            return
        end
        on_done(result or "")
    end)
end

function KindleBtSetup:mkdir(path)
    os.execute("mkdir -p " .. Core.shellQuote(path))
end

function KindleBtSetup:reloadUdev()
    return self:runCommand("udevadm control --reload-rules && udevadm trigger")
end

function KindleBtSetup:mountRootRw()
    return self:runCommand("mntroot rw")
end

function KindleBtSetup:getDeviceModelName()
    local candidates = {
        "/proc/device-tree/model",
        "/etc/prettyversion.txt",
        "/etc/version.txt",
    }

    for _index, path in ipairs(candidates) do
        local content = self:readFile(path)
        if content and trim(content) ~= "" then
            return trim(content:gsub("%z", ""))
        end
    end

    local product_name = trim(self:runCommand("lipc-get-prop com.lab126.properties ProductName"))
    if product_name ~= "" then
        return product_name
    end
    return _("未知 Kindle 型号")
end

function KindleBtSetup:isVerifiedModel(model_name)
    local value = tostring(model_name or ""):lower()
    return value:match("paperwhite") and (value:match("11") or value:match("12") or value:match("kpw5") or value:match("kpw6"))
        or value:match("kindle 2024")
end

function KindleBtSetup:loadLuaData(path)
    local content = self:readFile(path)
    if not content then return nil end
    local chunk = loadstring(content)
    if not chunk then return nil end
    local ok, data = pcall(chunk)
    if ok then return data end
    return nil
end

function KindleBtSetup:saveLuaData(path, data)
    return self:writeFile(path, "return " .. Core.serialize(data))
end

function KindleBtSetup:readControllerSettings()
    return self:loadLuaData(CONTROLLER_SETTINGS) or {}
end

function KindleBtSetup:getCurrentControllerDevicePath()
    local settings = self:readControllerSettings()
    return settings and settings.device_path or nil
end

function KindleBtSetup:updateControllerDevicePath(device_path)
    local current = self:readControllerSettings()
    local next_settings = Core.mergeControllerSettings(current, device_path)
    return self:saveLuaData(CONTROLLER_SETTINGS, next_settings)
end

function KindleBtSetup:restoreControllerDevicePath(controller_state)
    if not controller_state then return true end

    local current = self:readControllerSettings()
    if controller_state.device_path == nil then
        current.device_path = nil
    else
        current.device_path = controller_state.device_path
    end

    if not controller_state.existed and not next(current) then
        self:removePath(CONTROLLER_SETTINGS)
        return true
    end

    return self:saveLuaData(CONTROLLER_SETTINGS, current)
end

function KindleBtSetup:backupFile(manifest, path, backup_dir, index)
    local existed = self:fileExists(path)
    local entry = { existed = existed }
    if existed then
        local backup_name = string.format("file_%02d.bak", index)
        local backup_path = backup_dir .. "/" .. backup_name
        entry.backup = backup_name
        entry.content_backup = backup_path
        self:writeFile(backup_path, self:readFile(path) or "")
    end
    manifest.files[path] = entry
end

function KindleBtSetup:createManifest()
    self:mkdir(BACKUP_ROOT)
    local timestamp = os.date("%Y%m%d-%H%M%S")
    local backup_dir = BACKUP_ROOT .. "/" .. timestamp
    self:mkdir(backup_dir)

    local manifest = {
        version = 1,
        created_at = timestamp,
        backup_dir = backup_dir,
        files = {},
        markers = {},
        controller_settings = {
            path = CONTROLLER_SETTINGS,
            existed = self:fileExists(CONTROLLER_SETTINGS),
            device_path = self:getCurrentControllerDevicePath(),
        },
    }

    self:backupFile(manifest, DEV_SCRIPT_PATH, backup_dir, 1)
    self:backupFile(manifest, UDEV_RULE_PATH, backup_dir, 2)
    self:backupFile(manifest, DMCC_PATH, backup_dir, 3)

    for _index, marker_path in ipairs(CORE_DUMP_MARKERS) do
        manifest.markers[marker_path] = {
            existed = self:fileExists(marker_path),
            created_by_plugin = false,
        }
    end

    self:saveLuaData(backup_dir .. "/manifest.lua", manifest)
    return manifest
end

function KindleBtSetup:updateManifest(manifest)
    self:saveLuaData(manifest.backup_dir .. "/manifest.lua", manifest)
end

function KindleBtSetup:markLatestBackup(manifest)
    self:writeFile(LATEST_BACKUP_FILE, manifest.backup_dir .. "\n")
end

function KindleBtSetup:getLatestBackupDir()
    local pointer = self:readFile(LATEST_BACKUP_FILE)
    if pointer and trim(pointer) ~= "" then
        return trim(pointer)
    end
    return nil
end

function KindleBtSetup:loadLatestManifest()
    local backup_dir = self:getLatestBackupDir()
    if not backup_dir then return nil, _("未找到可回滚备份") end

    local manifest_path = backup_dir .. "/manifest.lua"
    local manifest = self:loadLuaData(manifest_path)
    if not manifest then
        return nil, string.format(_("备份清单不可读取：%s"), manifest_path)
    end
    return manifest, nil
end

function KindleBtSetup:needsDmccPatch()
    local content = self:readFile(DMCC_PATH)
    if not content then return false, _("未找到 dmcc.sh") end
    for line in content:gmatch("[^\r\n]+") do
        if line:match("^%s*if%s+!") then
            return true, nil
        end
        if line:match("^%s*if%s+") then
            return false, nil
        end
    end
    return false, _("未找到可识别的 if 行")
end

function KindleBtSetup:patchDmcc()
    local content = self:readFile(DMCC_PATH)
    if not content then return false, _("未找到 dmcc.sh") end
    local patched, count = content:gsub("([^\n]*%f[%S]if%s+)!", "%1", 1)
    if count == 0 then
        return false, _("未找到需要反转的 CoreDump 条件")
    end
    return self:writeFile(DMCC_PATH, patched), nil
end

function KindleBtSetup:isSystemPrepared()
    return self:readFile(DEV_SCRIPT_PATH) == DEV_SCRIPT_CONTENT
        and self:readFile(UDEV_RULE_PATH) == UDEV_RULE_CONTENT
end

function KindleBtSetup:getBluetoothState()
    local output = trim(self:runCommand("timeout 1 lipc-get-prop com.lab126.btfd BTstate || echo 0"))
    return tonumber(output) or 0
end

function KindleBtSetup:buildEnvironmentReport()
    local model_name = self:getDeviceModelName()
    local dmcc_needs_patch, dmcc_error = self:needsDmccPatch()
    local latest_backup = self:getLatestBackupDir()

    local lines = {
        _("蓝牙连接向导环境检查"),
        "",
        string.format(_("Kindle：%s"), Device:isKindle() and _("是") or _("否")),
        string.format(_("设备型号：%s"), model_name),
        string.format(_("已验证型号：%s"), self:isVerifiedModel(model_name) and _("是") or _("否，需要强确认")),
        string.format(_("ace_bt_cli：%s"), self:fileExists(ACE_BT_CLI) and _("存在") or _("缺失")),
        string.format(_("蓝牙状态：%s"), self:getBluetoothState() > 0 and _("已开启") or _("未开启")),
        string.format(_("udev 辅助脚本：%s"), self:readFile(DEV_SCRIPT_PATH) == DEV_SCRIPT_CONTENT and _("已安装") or _("未安装或内容不同")),
        string.format(_("udev 规则：%s"), self:readFile(UDEV_RULE_PATH) == UDEV_RULE_CONTENT and _("已安装") or _("未安装或内容不同")),
        string.format(_("dmcc.sh：%s"), dmcc_needs_patch and _("需要补丁") or (dmcc_error or _("已补丁或无需修改"))),
    }

    for _index, marker_path in ipairs(CORE_DUMP_MARKERS) do
        table.insert(lines, string.format(_("%s：%s"), marker_path, self:fileExists(marker_path) and _("存在") or _("缺失")))
    end

    table.insert(lines, string.format(_("最近备份：%s"), latest_backup or _("无")))
    return table.concat(lines, "\n")
end

function KindleBtSetup:showEnvironmentReport()
    local dialog
    dialog = ButtonDialog:new {
        title = self:buildEnvironmentReport(),
        buttons = {
            {
                {
                    text = _("关闭"),
                    callback = function() UIManager:close(dialog) end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

function KindleBtSetup:ensureCanRunSystemActions()
    if not Device:isKindle() then
        UIManager:show(InfoMessage:new { text = _("当前设备不是 Kindle，不能执行系统准备。"), timeout = 3 })
        return false
    end
    if not self:fileExists(ACE_BT_CLI) then
        UIManager:show(InfoMessage:new { text = _("未找到 /usr/bin/ace_bt_cli，不能执行蓝牙配对。"), timeout = 3 })
        return false
    end
    return true
end

function KindleBtSetup:confirmPrepareSystem()
    if not self:ensureCanRunSystemActions() then return end

    local model_name = self:getDeviceModelName()
    local text = self:isVerifiedModel(model_name)
        and _("将写入蓝牙 HID 所需的系统文件，并创建可回滚备份。是否继续？")
        or string.format(_("当前型号未在插件内标记为已验证：%s\n\n继续可能造成系统异常。插件会先备份并提供一键回滚，但仍建议只在已确认兼容的 Kindle 上执行。\n\n是否继续？"), model_name)

    UIManager:show(ConfirmBox:new {
        text = text,
        ok_text = _("继续"),
        cancel_text = _("取消"),
        ok_callback = function()
            self:prepareSystem()
        end,
    })
end

function KindleBtSetup:prepareSystem()
    local manifest = self:createManifest()
    local messages = {}

    self:mountRootRw()
    self:mkdir("/usr/local/bin")
    self:mkdir("/etc/udev/rules.d")

    if self:writeFile(DEV_SCRIPT_PATH, DEV_SCRIPT_CONTENT) then
        os.execute("chmod +x " .. Core.shellQuote(DEV_SCRIPT_PATH))
        table.insert(messages, _("已写入 dev_is_keyboard.sh"))
    else
        table.insert(messages, _("写入 dev_is_keyboard.sh 失败"))
    end

    if self:writeFile(UDEV_RULE_PATH, UDEV_RULE_CONTENT) then
        table.insert(messages, _("已写入 udev 规则"))
    else
        table.insert(messages, _("写入 udev 规则失败"))
    end

    local needs_patch, patch_reason = self:needsDmccPatch()
    if needs_patch then
        local ok, err = self:patchDmcc()
        table.insert(messages, ok and _("已补丁 dmcc.sh") or string.format(_("dmcc.sh 补丁失败：%s"), err or _("未知错误")))
    else
        table.insert(messages, patch_reason and string.format(_("dmcc.sh 未修改：%s"), patch_reason) or _("dmcc.sh 已补丁或无需修改"))
    end

    for _index, marker_path in ipairs(CORE_DUMP_MARKERS) do
        if not manifest.markers[marker_path].existed then
            self:writeFile(marker_path, "")
            manifest.markers[marker_path].created_by_plugin = true
        end
    end
    table.insert(messages, _("已处理 CoreDump 禁用标记"))

    local udev_output = self:reloadUdev()
    if trim(udev_output) ~= "" then
        table.insert(messages, _("udev 输出：") .. "\n" .. trim(udev_output))
    else
        table.insert(messages, _("已重新加载 udev 规则"))
    end

    self:updateManifest(manifest)
    self:markLatestBackup(manifest)

    local result_dialog
    result_dialog = ButtonDialog:new {
        title = table.concat(messages, "\n"),
        buttons = {
            {
                {
                    text = _("关闭"),
                    callback = function() UIManager:close(result_dialog) end,
                },
            },
        },
    }
    UIManager:show(result_dialog)
end

function KindleBtSetup:runAceBtCli(args, timeout_seconds, max_bytes)
    local command = Core.buildAceBtCliCommand(ACE_BT_CLI, args, timeout_seconds or 10, max_bytes or DEFAULT_CMD_OUTPUT_LIMIT)
    logger.info("Kindle BT Setup ace_bt_cli:", table.concat(args or {}, " "))
    local handle = io.popen(command)
    if not handle then return "" end
    local output = handle:read("*all") or ""
    handle:close()
    if #output >= (max_bytes or DEFAULT_CMD_OUTPUT_LIMIT) then
        output = output .. "\n[Kindle BT Setup: output truncated]\n"
    end
    logger.info("Kindle BT Setup ace_bt_cli output:", output)
    return output
end

function KindleBtSetup:runAceBtCliSequence(sequence)
    local outputs = {}
    for _index, spec in ipairs(sequence) do
        table.insert(outputs, "$ ace_bt_cli " .. table.concat(spec.args, " "))
        table.insert(outputs, self:runAceBtCli(spec.args, spec.timeout, spec.max_bytes))
    end
    return table.concat(outputs, "\n")
end

function KindleBtSetup:scanBluetoothDevices()
    if not self:ensureCanRunSystemActions() then return end

    self:runStringTaskWithTrap(_("正在扫描蓝牙设备..."), function()
        local help_output = self:runAceBtCli({ "help" }, 4, 12000)
        local scan_output = self:runAceBtCliSequence({
            { args = { "enable" }, timeout = 4, max_bytes = 6000 },
            { args = { "classic", "scan" }, timeout = 8, max_bytes = 20000 },
            { args = { "classic", "stopscan" }, timeout = 2, max_bytes = 4000 },
        })
        return help_output .. "\n\n--- scan ---\n" .. scan_output
    end, function(output)
        local supports_scan = output:lower():match("classic") and output:lower():match("scan")
        local devices = Core.parseScanOutput(output)

        if not supports_scan or #devices == 0 then
            self:showScanFallback(output, supports_scan)
            return
        end

        self:showDeviceConnectionHub(devices, output)
    end)
end

function KindleBtSetup:showScanFallback(scan_output, supports_scan)
    local dialog
    local reason = supports_scan and _("没有扫描到可配对设备。HID 设备可能被 Kindle 的扫描结果过滤。") or _("当前 ace_bt_cli help 输出未显示 classic scan 支持。")
    dialog = ButtonDialog:new {
        title = table.concat({
            reason,
            "",
            _("可以先在 Kindle 蓝牙设置中配对，再回到设备连接页刷新；也可以继续手动输入 MAC 地址配对。"),
            "",
            _("扫描输出："),
            trim(scan_output),
        }, "\n"),
        buttons = {
            {
                {
                    text = _("设备连接"),
                    callback = function()
                        UIManager:close(dialog)
                        self:showDeviceConnectionHub()
                    end,
                },
            },
            {
                {
                    text = _("手动输入 MAC"),
                    callback = function()
                        UIManager:close(dialog)
                        self:promptManualMac()
                    end,
                },
                {
                    text = _("关闭"),
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

function KindleBtSetup:showScanDeviceList(devices, scan_output)
    local rows = {}
    for _index, device in ipairs(devices) do
        local captured = device
        table.insert(rows, {
            {
                text = Core.deviceLabel(captured),
                callback = function()
                    self:confirmPairDevice(captured.mac, captured.name)
                end,
            },
        })
    end
    table.insert(rows, {
        {
            text = _("手动输入 MAC"),
            callback = function()
                if self.scan_dialog then UIManager:close(self.scan_dialog) end
                self:promptManualMac()
            end,
        },
        {
            text = _("关闭"),
            callback = function()
                if self.scan_dialog then UIManager:close(self.scan_dialog) end
            end,
        },
    })

    self.scan_dialog = ButtonDialog:new {
        title = string.format(_("扫描到 %d 个设备\n\n选择设备开始配对。"), #devices),
        buttons = rows,
        tap_close_callback = function()
            self.scan_dialog = nil
        end,
    }
    UIManager:show(self.scan_dialog)
end

function KindleBtSetup:promptManualMac()
    local dialog
    dialog = InputDialog:new {
        title = _("手动输入 MAC 配对"),
        description = _("请输入经典蓝牙设备 MAC 地址："),
        input_hint = "AA:BB:CC:DD:EE:FF",
        buttons = {
            {
                {
                    text = _("取消"),
                    callback = function() UIManager:close(dialog) end,
                },
                {
                    text = _("配对"),
                    is_enter_default = true,
                    callback = function()
                        local mac = Core.normalizeMac(dialog:getInputText())
                        if not mac then
                            UIManager:show(InfoMessage:new { text = _("MAC 地址格式无效"), timeout = 2 })
                            return
                        end
                        UIManager:close(dialog)
                        self:confirmPairDevice(mac)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function KindleBtSetup:confirmPairDevice(mac, name)
    if self.scan_dialog then
        UIManager:close(self.scan_dialog)
        self.scan_dialog = nil
    end

    UIManager:show(ConfirmBox:new {
        text = string.format(_("将配对设备：%s\n\n请确认设备处于配对模式。"), name and Core.deviceLabel({ name = name, mac = mac }) or mac),
        ok_text = _("配对"),
        cancel_text = _("取消"),
        ok_callback = function()
            self:pairDevice(mac)
        end,
    })
end

function KindleBtSetup:pairDevice(mac)
    self:runStringTaskWithTrap(_("正在配对蓝牙设备..."), function()
        return self:runAceBtCliSequence({
            { args = { "radiostate" }, timeout = 4, max_bytes = 6000 },
            { args = { "enable" }, timeout = 4, max_bytes = 6000 },
            { args = { "pair", mac }, timeout = 18, max_bytes = 16000 },
            { args = { "connectedlist" }, timeout = 5, max_bytes = 8000 },
        })
    end, function(output)
        local device = self:findPairedDeviceByMac(mac)
        local input_path = device and self:getInputDevicePathByName(device.name) or nil
        self:showPairResult(mac, output, device, input_path)
    end)
end

function KindleBtSetup:showPairResult(mac, output, device, input_path)
    local lines = {
        string.format(_("配对命令已完成：%s"), mac),
        "",
        device and string.format(_("已配对设备：%s"), Core.deviceLabel(device)) or _("未在 Kindle 配置中找到该设备。"),
        input_path and string.format(_("输入设备：%s"), input_path) or _("输入设备：未发现。可稍后重新打开已配对设备列表。"),
        "",
        _("ace_bt_cli 输出："),
        trim(output),
    }

    local rows = {}
    if input_path then
        table.insert(rows, {
            {
                text = _("写入控制器插件设置"),
                callback = function()
                    if self.pair_result_dialog then UIManager:close(self.pair_result_dialog) end
                    self:confirmWriteControllerSettings(input_path)
                end,
            },
        })
    end
    table.insert(rows, {
        {
            text = _("关闭"),
            callback = function()
                if self.pair_result_dialog then UIManager:close(self.pair_result_dialog) end
            end,
        },
    })

    self.pair_result_dialog = ButtonDialog:new {
        title = table.concat(lines, "\n"),
        buttons = rows,
        tap_close_callback = function()
            self.pair_result_dialog = nil
        end,
    }
    UIManager:show(self.pair_result_dialog)
end

function KindleBtSetup:readBtConfigDevices()
    local content = self:readFile(BT_CONFIG_PATH)
    return Core.parseBtConfig(content or "")
end

function KindleBtSetup:findPairedDeviceByMac(mac)
    local normalized = Core.normalizeMac(mac)
    for _index, device in ipairs(self:readBtConfigDevices()) do
        if device.mac == normalized then
            return device
        end
    end
    return nil
end

function KindleBtSetup:getInputDevicePathByName(name)
    if not name or name == "" then return nil end

    for event_id = 0, 63 do
        local path = string.format("/sys/class/input/event%d/device/name", event_id)
        local content = self:readFile(path)
        if content and trim(content) == name then
            return string.format("/dev/input/event%d", event_id)
        end
    end

    return nil
end

function KindleBtSetup:getInputDevicePathMap()
    local map = {}
    for event_id = 0, 63 do
        local path = string.format("/sys/class/input/event%d/device/name", event_id)
        local content = self:readFile(path)
        local name = content and trim(content)
        if name and name ~= "" and not map[name] then
            map[name] = string.format("/dev/input/event%d", event_id)
        end
    end
    return map
end

function KindleBtSetup:getDeviceInventory(scanned_devices)
    return Core.buildDeviceInventory(
        self:readBtConfigDevices(),
        scanned_devices or {},
        self:getInputDevicePathMap()
    )
end

function KindleBtSetup:getDeviceStatusText(device)
    if device.status == "ready" then
        return string.format(_("可用：%s"), device.input_path)
    elseif device.status == "paired" then
        return _("已配对，未发现输入设备")
    elseif device.status == "scanned" then
        return _("扫描到，点击配对")
    end
    return _("信息不完整")
end

function KindleBtSetup:getInventoryDeviceLabel(device)
    return string.format("%s\n%s", Core.deviceLabel(device), self:getDeviceStatusText(device))
end

function KindleBtSetup:showDeviceConnectionHub(scanned_devices, scan_output)
    local inventory = self:getDeviceInventory(scanned_devices)
    local button_rows = {}
    local title_lines = { _("设备连接") }

    if not self:isSystemPrepared() then
        table.insert(title_lines, "")
        table.insert(title_lines, _("系统准备未完成：建议先执行一键系统准备"))
    end

    if scanned_devices then
        table.insert(title_lines, "")
        table.insert(title_lines, string.format(_("扫描结果已合并：%d 个设备"), #scanned_devices))
    end

    if #inventory == 0 then
        table.insert(title_lines, "")
        table.insert(title_lines, _("暂无已配对蓝牙设备。可先在 Kindle 蓝牙设置中配对，或使用扫描/手动 MAC。"))
    else
        for _index, device in ipairs(inventory) do
            local captured = device
            table.insert(button_rows, {
                {
                    text = self:getInventoryDeviceLabel(captured),
                    callback = function()
                        if self.device_hub_dialog then
                            UIManager:close(self.device_hub_dialog)
                            self.device_hub_dialog = nil
                        end
                        self:handleInventoryDevice(captured)
                    end,
                },
            })
        end
    end

    table.insert(button_rows, {
        {
            text = _("刷新设备列表"),
            callback = function()
                if self.device_hub_dialog then
                    UIManager:close(self.device_hub_dialog)
                    self.device_hub_dialog = nil
                end
                self:showDeviceConnectionHub()
            end,
        },
        {
            text = _("扫描蓝牙设备"),
            callback = function()
                if self.device_hub_dialog then
                    UIManager:close(self.device_hub_dialog)
                    self.device_hub_dialog = nil
                end
                self:scanBluetoothDevices()
            end,
        },
    })

    table.insert(button_rows, {
        {
            text = _("手动输入 MAC"),
            callback = function()
                if self.device_hub_dialog then
                    UIManager:close(self.device_hub_dialog)
                    self.device_hub_dialog = nil
                end
                self:promptManualMac()
            end,
        },
        {
            text = _("关闭"),
            callback = function()
                if self.device_hub_dialog then
                    UIManager:close(self.device_hub_dialog)
                    self.device_hub_dialog = nil
                end
            end,
        },
    })

    self.device_hub_dialog = ButtonDialog:new {
        title = table.concat(title_lines, "\n"),
        buttons = button_rows,
        tap_close_callback = function()
            self.device_hub_dialog = nil
        end,
    }
    UIManager:show(self.device_hub_dialog)
end

function KindleBtSetup:handleInventoryDevice(device)
    if device.status == "ready" and device.input_path then
        self:confirmWriteControllerSettings(device.input_path)
    elseif device.status == "scanned" and device.mac then
        self:confirmPairDevice(device.mac, device.name)
    else
        self:showInventoryDeviceDetails(device)
    end
end

function KindleBtSetup:showInventoryDeviceDetails(device)
    local lines = {
        Core.deviceLabel(device),
        self:getDeviceStatusText(device),
    }
    if device.mac then table.insert(lines, string.format(_("MAC：%s"), device.mac)) end
    if device.dev_type then table.insert(lines, string.format(_("类型：%s"), device.dev_type)) end
    if device.addr_type then table.insert(lines, string.format(_("地址类型：%s"), device.addr_type)) end
    if device.status == "paired" then
        table.insert(lines, "")
        table.insert(lines, _("请打开该蓝牙设备并确认它已连接，然后刷新设备列表。"))
    end

    local button_rows = {}
    if device.status == "scanned" and device.mac then
        table.insert(button_rows, {
            {
                text = _("配对"),
                callback = function()
                    if self.inventory_detail_dialog then
                        UIManager:close(self.inventory_detail_dialog)
                        self.inventory_detail_dialog = nil
                    end
                    self:confirmPairDevice(device.mac, device.name)
                end,
            },
        })
    end
    table.insert(button_rows, {
        {
            text = _("刷新设备列表"),
            callback = function()
                if self.inventory_detail_dialog then
                    UIManager:close(self.inventory_detail_dialog)
                    self.inventory_detail_dialog = nil
                end
                self:showDeviceConnectionHub()
            end,
        },
        {
            text = _("关闭"),
            callback = function()
                if self.inventory_detail_dialog then
                    UIManager:close(self.inventory_detail_dialog)
                    self.inventory_detail_dialog = nil
                end
            end,
        },
    })

    self.inventory_detail_dialog = ButtonDialog:new {
        title = table.concat(lines, "\n"),
        buttons = button_rows,
        tap_close_callback = function()
            self.inventory_detail_dialog = nil
        end,
    }
    UIManager:show(self.inventory_detail_dialog)
end

function KindleBtSetup:showPairedDevices()
    self:showDeviceConnectionHub()
end

function KindleBtSetup:showPairedDeviceDetails(device)
    local input_path = self:getInputDevicePathByName(device.name)
    local lines = {
        string.format(_("名称：%s"), device.name or _("未知")),
        string.format(_("MAC：%s"), device.mac or _("未知")),
        string.format(_("类型：%s"), device.dev_type or _("未知")),
        string.format(_("地址类型：%s"), device.addr_type or _("未知")),
        input_path and string.format(_("输入设备：%s"), input_path) or _("输入设备：未发现"),
    }

    local rows = {}
    if input_path then
        table.insert(rows, {
            {
                text = _("写入控制器插件设置"),
                callback = function()
                    if self.paired_detail_dialog then UIManager:close(self.paired_detail_dialog) end
                    self:confirmWriteControllerSettings(input_path)
                end,
            },
        })
    end
    table.insert(rows, {
        {
            text = _("关闭"),
            callback = function()
                if self.paired_detail_dialog then UIManager:close(self.paired_detail_dialog) end
            end,
        },
    })

    self.paired_detail_dialog = ButtonDialog:new {
        title = table.concat(lines, "\n"),
        buttons = rows,
        tap_close_callback = function()
            self.paired_detail_dialog = nil
        end,
    }
    UIManager:show(self.paired_detail_dialog)
end

function KindleBtSetup:confirmWriteControllerSettings(input_path)
    UIManager:show(ConfirmBox:new {
        text = string.format(_("将控制器插件的 device_path 设置为：\n%s\n\n现有按键映射会保留。"), input_path),
        ok_text = _("写入"),
        cancel_text = _("取消"),
        ok_callback = function()
            if self:updateControllerDevicePath(input_path) then
                UIManager:show(InfoMessage:new { text = _("已写入控制器插件设置"), timeout = 3 })
            else
                UIManager:show(InfoMessage:new { text = _("写入控制器插件设置失败"), timeout = 3 })
            end
        end,
    })
end

function KindleBtSetup:confirmRollback()
    local manifest, err = self:loadLatestManifest()
    if not manifest then
        UIManager:show(InfoMessage:new { text = err, timeout = 3 })
        return
    end

    UIManager:show(ConfirmBox:new {
        text = string.format(_("将从最近备份回滚系统配置：\n%s\n\n不会删除 Kindle 已配对蓝牙设备。是否继续？"), manifest.backup_dir),
        ok_text = _("回滚"),
        cancel_text = _("取消"),
        ok_callback = function()
            self:rollback(manifest)
        end,
    })
end

function KindleBtSetup:rollback(manifest)
    local messages = {}
    self:mountRootRw()

    for path, entry in pairs(manifest.files or {}) do
        if entry.existed then
            local backup_content = self:readFile(manifest.backup_dir .. "/" .. entry.backup)
            if backup_content ~= nil and self:writeFile(path, backup_content) then
                table.insert(messages, string.format(_("已还原：%s"), path))
            else
                table.insert(messages, string.format(_("还原失败：%s"), path))
            end
        else
            self:removePath(path)
            table.insert(messages, string.format(_("已删除新建文件：%s"), path))
        end
    end

    for path, marker in pairs(manifest.markers or {}) do
        if marker.created_by_plugin and not marker.existed then
            self:removePath(path)
            table.insert(messages, string.format(_("已删除本插件创建的标记：%s"), path))
        end
    end

    if self:restoreControllerDevicePath(manifest.controller_settings) then
        table.insert(messages, _("已恢复控制器插件 device_path"))
    else
        table.insert(messages, _("恢复控制器插件 device_path 失败"))
    end

    local udev_output = self:reloadUdev()
    if trim(udev_output) ~= "" then
        table.insert(messages, _("udev 输出：") .. "\n" .. trim(udev_output))
    else
        table.insert(messages, _("已重新加载 udev 规则"))
    end

    local result_dialog
    result_dialog = ButtonDialog:new {
        title = table.concat(messages, "\n"),
        buttons = {
            {
                {
                    text = _("关闭"),
                    callback = function() UIManager:close(result_dialog) end,
                },
            },
        },
    }
    UIManager:show(result_dialog)
end

function KindleBtSetup:addToMainMenu(menu_items)
    menu_items.kindle_bt_setup = {
        text = _("蓝牙连接向导"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = _("设备连接"),
                callback = function()
                    self:showDeviceConnectionHub()
                end,
            },
            {
                text = _("环境检查"),
                callback = function()
                    self:showEnvironmentReport()
                end,
            },
            {
                text = _("一键系统准备"),
                callback = function()
                    self:confirmPrepareSystem()
                end,
            },
            {
                text = _("扫描蓝牙设备"),
                callback = function()
                    self:scanBluetoothDevices()
                end,
            },
            {
                text = _("手动输入 MAC 配对"),
                callback = function()
                    self:promptManualMac()
                end,
            },
            {
                text = _("已配对设备"),
                callback = function()
                    self:showDeviceConnectionHub()
                end,
            },
            {
                text = _("一键回滚"),
                callback = function()
                    self:confirmRollback()
                end,
            },
        },
    }
end

return KindleBtSetup
