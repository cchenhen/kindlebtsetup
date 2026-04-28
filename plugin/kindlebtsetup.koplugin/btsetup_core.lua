local Core = {}

local function trim(value)
    return tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

function Core.normalizeMac(value)
    if not value then return nil end

    local compact = tostring(value):upper():gsub("[%s:-]", "")
    if not compact:match("^%x%x%x%x%x%x%x%x%x%x%x%x$") then
        return nil
    end

    local parts = {}
    for index = 1, 12, 2 do
        table.insert(parts, compact:sub(index, index + 1))
    end
    return table.concat(parts, ":")
end

function Core.parseScanOutput(output)
    local devices = {}
    local seen = {}

    for raw_line in tostring(output or ""):gmatch("[^\r\n]+") do
        local mac_text = raw_line:match("(%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x)")
        if not mac_text then
            mac_text = raw_line:match("(%x%x%x%x%x%x%x%x%x%x%x%x)")
        end

        local mac = Core.normalizeMac(mac_text)
        if mac and not seen[mac] then
            local name = raw_line
            name = name:gsub("ACEBTCLI", "")
            name = name:gsub("[Aa]ddr:?%s*" .. mac_text:gsub("%-", "%%-"), "")
            name = name:gsub("[Mm][Aa][Cc]:?%s*" .. mac_text:gsub("%-", "%%-"), "")
            name = name:gsub(mac_text:gsub("%-", "%%-"), "")
            name = name:gsub("[Nn]ame:%s*", "")
            name = name:gsub("^[%s%p]+", "")
            name = name:gsub("^[Dd]evice%s+[Ff]ound%s+", "")
            name = name:gsub("^[Dd]evice%s+", "")
            name = name:gsub("^[%s%p]+", "")
            name = trim(name)
            if name == "" or name:match("^Device found") then
                name = nil
            end

            table.insert(devices, {
                mac = mac,
                name = name,
                raw = raw_line,
            })
            seen[mac] = true
        end
    end

    return devices
end

local function keyToString(key)
    if type(key) == "number" then
        return "[" .. tostring(key) .. "]"
    end
    return "[" .. string.format("%q", tostring(key)) .. "]"
end

function Core.serialize(value, level)
    level = level or 0
    local indent = string.rep("    ", level)
    local next_indent = string.rep("    ", level + 1)

    if type(value) == "table" then
        local keys = {}
        for key in pairs(value) do
            table.insert(keys, key)
        end
        table.sort(keys, function(left, right)
            if type(left) == type(right) then
                return tostring(left) < tostring(right)
            end
            return type(left) < type(right)
        end)

        local parts = { "{\n" }
        for _, key in ipairs(keys) do
            table.insert(parts, next_indent .. keyToString(key) .. " = " .. Core.serialize(value[key], level + 1) .. ",\n")
        end
        table.insert(parts, indent .. "}")
        return table.concat(parts)
    elseif type(value) == "string" then
        return string.format("%q", value)
    elseif type(value) == "number" or type(value) == "boolean" then
        return tostring(value)
    end

    return "nil"
end

function Core.mergeControllerSettings(existing, device_path)
    local merged = {}
    if type(existing) == "table" then
        for key, value in pairs(existing) do
            merged[key] = value
        end
    end
    merged.device_path = device_path
    return merged
end

function Core.shellQuote(value)
    local text = tostring(value or "")
    return "'" .. text:gsub("'", "'\\''") .. "'"
end

function Core.parseBtConfig(content)
    local devices = {}
    local current

    for line in tostring(content or ""):gmatch("[^\r\n]+") do
        local section = line:match("^%[([^%]]+)%]$")
        if section then
            local mac = Core.normalizeMac(section)
            if mac then
                current = { mac = mac }
                table.insert(devices, current)
            else
                current = nil
            end
        elseif current then
            local key, value = line:match("^([%w_]+)%s*=%s*(.-)%s*$")
            if key == "Name" then
                current.name = value
            elseif key == "DevType" then
                current.dev_type = value
            elseif key == "AddrType" then
                current.addr_type = value
            elseif key == "Service" then
                current.service = value
            end
        end
    end

    return devices
end

function Core.deviceLabel(device)
    local name = device and device.name
    local mac = device and device.mac
    if name and name ~= "" then
        return string.format("%s (%s)", name, mac or "unknown")
    end
    return mac or "unknown"
end

return Core
