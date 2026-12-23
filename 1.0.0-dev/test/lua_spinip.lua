-- spinip 的 **Lua 测试**
local spinip = require("spinip")

local function eq(a, b, what)
    if a ~= b then
        io.stderr:write("FAIL " .. what .. ": " .. tostring(a) .. " ~= " .. tostring(b) .. "\n")
        os.exit(1)
    end
    print("ok   " .. what)
end

local site = spinip.site("jsdelivr")
eq(site:find("cdn.jsdelivr.net") ~= nil, true, "站点库查到 jsdelivr")

eq(spinip.cidr("104.16.0.0/13"), "104.16.0.0/13", "CIDR 解析")
eq(spinip.classify("104.16.1.1"), "cloudflare", "IP 归类")
eq(#spinip.group("cdn") > 0, true, "分组展开")

print("all lua tests passed")
