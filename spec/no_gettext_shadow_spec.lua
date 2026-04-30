local path = "plugin/kindlebtsetup.koplugin/main.lua"
local file = assert(io.open(path, "r"))
local content = file:read("*all")
file:close()

local line_number = 0
for line in content:gmatch("([^\n]*)\n?") do
    line_number = line_number + 1
    if line:match("^%s*for%s+_,") then
        error(string.format("gettext helper '_' must not be shadowed in %s:%d", path, line_number))
    end
end

io.write("PASS gettext shadow check\n")
