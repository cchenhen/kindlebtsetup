package.path = "plugin/kindlebtsetup.koplugin/?.lua;" .. package.path

local Core = require("btsetup_core")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "assertion failed") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
    end
end

local function assert_truthy(value, message)
    if not value then
        error(message or "expected truthy value", 2)
    end
end

local function assert_nil(value, message)
    if value ~= nil then
        error((message or "expected nil") .. ", got " .. tostring(value), 2)
    end
end

local tests = {}

tests["normalizeMac accepts colon, dash, compact, and spaced forms"] = function()
    assert_equal(Core.normalizeMac("aa:bb:cc:dd:ee:ff"), "AA:BB:CC:DD:EE:FF")
    assert_equal(Core.normalizeMac("aa-bb-cc-dd-ee-ff"), "AA:BB:CC:DD:EE:FF")
    assert_equal(Core.normalizeMac("aabbccddeeff"), "AA:BB:CC:DD:EE:FF")
    assert_equal(Core.normalizeMac(" aa bb cc dd ee ff "), "AA:BB:CC:DD:EE:FF")
end

tests["normalizeMac rejects invalid addresses"] = function()
    assert_nil(Core.normalizeMac(""))
    assert_nil(Core.normalizeMac("00:11:22:33:44"))
    assert_nil(Core.normalizeMac("00:11:22:33:44:GG"))
    assert_nil(Core.normalizeMac("00112233445566"))
end

tests["parseScanOutput extracts devices from noisy ace_bt_cli output"] = function()
    local output = table.concat({
        "ACEBTCLI BT Client :: start",
        ">: classic scan",
        "ACEBTCLI Device found addr: 01:23:45:67:89:ab name: 8BitDo Micro",
        "ACEBTCLI Some unrelated line",
        "ACEBTCLI 98-76-54-32-10-ff Kindle Remote",
    }, "\n")

    local devices = Core.parseScanOutput(output)
    assert_equal(#devices, 2)
    assert_equal(devices[1].mac, "01:23:45:67:89:AB")
    assert_equal(devices[1].name, "8BitDo Micro")
    assert_equal(devices[2].mac, "98:76:54:32:10:FF")
    assert_equal(devices[2].name, "Kindle Remote")
end

tests["parseScanOutput de-duplicates by MAC"] = function()
    local output = table.concat({
        "Device 11:22:33:44:55:66 First Name",
        "Device 11-22-33-44-55-66 Better Name",
    }, "\n")

    local devices = Core.parseScanOutput(output)
    assert_equal(#devices, 1)
    assert_equal(devices[1].mac, "11:22:33:44:55:66")
    assert_equal(devices[1].name, "First Name")
end

tests["serialize produces loadable Lua data"] = function()
    local data = {
        files = {
            ["/tmp/a"] = { existed = true, backup = "a.bak" },
            ["/tmp/b"] = { existed = false },
        },
        flags = { marker = true },
    }

    local chunk, err = loadstring("return " .. Core.serialize(data))
    assert_truthy(chunk, err)
    local loaded = chunk()
    assert_equal(loaded.files["/tmp/a"].backup, "a.bak")
    assert_equal(loaded.files["/tmp/b"].existed, false)
    assert_equal(loaded.flags.marker, true)
end

tests["mergeControllerSettings preserves maps and updates device_path"] = function()
    local existing = {
        key_map = { [304] = "next_page" },
        joy_map = { [16] = { [-1] = "prev_page" } },
        device_path = "/dev/input/event2",
    }

    local merged = Core.mergeControllerSettings(existing, "/dev/input/event7")
    assert_equal(merged.device_path, "/dev/input/event7")
    assert_equal(merged.key_map[304], "next_page")
    assert_equal(merged.joy_map[16][-1], "prev_page")
end

tests["parseBtConfig reads paired device sections"] = function()
    local content = table.concat({
        "[General]",
        "Enabled=true",
        "[aa:bb:cc:dd:ee:ff]",
        "Name=8BitDo Micro",
        "DevType=Peripheral",
        "AddrType=public",
        "Service=HID",
    }, "\n")

    local devices = Core.parseBtConfig(content)
    assert_equal(#devices, 1)
    assert_equal(devices[1].mac, "AA:BB:CC:DD:EE:FF")
    assert_equal(devices[1].name, "8BitDo Micro")
    assert_equal(devices[1].dev_type, "Peripheral")
end

local passed = 0
for name, test in pairs(tests) do
    io.write("RUN ", name, "\n")
    test()
    passed = passed + 1
end

io.write(string.format("PASS %d tests\n", passed))
