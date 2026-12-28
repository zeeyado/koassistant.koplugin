--[[
A device for the tests of what is stored, backed up and restored: a folder of its own with
the settings, KOReader's data, the plugin's folder and some books, and KOReader's part of
it on real files (its settings files with the copy ".old" beside them, its two places for a
book's metadata).

    local D = require("backup_device").new("backup_test")   -- nil without luafilesystem
    ...
    D.leave()

One Lua process runs every test file: the plugin's modules are loaded anew under the
stand-ins, and `leave` puts back what was there.
]]

local STAND_INS = { "datastorage", "luasettings", "docsettings", "dump", "ffi/sha2", "util", "libs/libkoreader-lfs",
    "readhistory" }

local Device = {}

-- Two sums over the bytes: tells one text from another
local function md5(s)
    local a, b = 7, 11
    for i = 1, #s do
        a = (a * 31 + s:byte(i)) % 4294967291
        b = (b * 131 + s:byte(i)) % 4294967279
    end
    return string.format("%08x%08x%016x", a, b, #s)
end

function Device.new(name)
    local has_lfs, lfs = pcall(require, "lfs")
    if not has_lfs then return nil end

    local D = { lfs = lfs }
    -- (a folder per run: several sessions run the suite at the same time, B938)
    D.TMP = string.format("/tmp/koa_%s_%d_%d", name, os.time(), math.random(1, 1e9))
    D.ROOT = D.TMP
    D.BOOKS = D.TMP .. "/books"

    function D.sh(command, ...) return os.execute(string.format(command, ...)) end
    function D.exists(path) return lfs.attributes(path, "mode") ~= nil end
    function D.read(path)
        local file = io.open(path, "rb")
        if not file then return nil end
        local text = file:read("*a")
        file:close()
        return text
    end
    function D.write(path, text)
        D.sh('mkdir -p "%s"', path:match("^(.+)/"))
        local file = assert(io.open(path, "wb"))
        file:write(text)
        file:close()
        return path
    end
    -- (in one order: two files with the same in them are the same)
    function D.dump(v)
        if type(v) ~= "table" then return type(v) == "string" and string.format("%q", v) or tostring(v) end
        local out = {}
        for k, x in pairs(v) do out[#out + 1] = "[" .. D.dump(k) .. "]=" .. D.dump(x) end
        table.sort(out)
        return "{" .. table.concat(out, ",") .. "}"
    end
    -- nil where there is no whole table in it
    function D.whole(path)
        local chunk = load(D.read(path) or "", "=file", "t", {})
        local ok, data = pcall(chunk or error)
        return chunk and ok and type(data) == "table" and data or nil
    end
    function D.tableIn(path) return D.whole(path) or {} end

    --- Every file in these folders by its path, as one table.
    function D.files(...)
        local out = {}
        local function walk(dir)
            if not D.exists(dir) then return end
            for entry in lfs.dir(dir) do
                local path = dir .. "/" .. entry
                if entry ~= "." and entry ~= ".." then
                    if lfs.attributes(path, "mode") == "directory" then walk(path) else out[path:sub(#D.TMP + 2)] = D.read(path) end
                end
            end
        end
        for _idx, dir in ipairs({ ... }) do walk(D.TMP .. "/" .. dir) end
        return out
    end

    --- As if nothing had written the file for some minutes: KOReader then keeps the file as
    --- ".old" at its next write.
    function D.age(path) assert(lfs.touch(path, os.time() - 600, os.time() - 600)) end

    -- KOReader's LuaSettings, on files: what it does with ".old", and that a write goes
    -- straight over the file and says nothing when it is cut short
    local LuaSettings = {}
    LuaSettings.__index = LuaSettings
    function LuaSettings.open(_self, path)
        return setmetatable({ file = path, data = D.whole(path) or D.tableIn(path .. ".old") }, LuaSettings)
    end
    function LuaSettings:readSetting(key, default)
        if self.data[key] == nil then return default end
        return self.data[key]
    end
    function LuaSettings:saveSetting(key, value) self.data[key] = value return self end
    function LuaSettings:delSetting(key) self.data[key] = nil return self end
    function LuaSettings:has(key) return self.data[key] ~= nil end
    function LuaSettings:flush()
        if not self.file then return self end
        local written = lfs.attributes(self.file, "modification")
        if written and written < os.time() - 60 then os.rename(self.file, self.file .. ".old") end
        local file = io.open(self.file, "wb")
        if file then
            file:write("return " .. D.dump(self.data) .. "\n")
            file:close()
        end
        return self
    end

    local before = { G = rawget(_G, "G_reader_settings") }
    for module, loaded in pairs(package.loaded) do
        if module:find("^koassistant%.") then before[module], package.loaded[module] = loaded, nil end
    end
    for _idx, module in ipairs(STAND_INS) do before[module], package.loaded[module] = package.loaded[module], nil end

    package.loaded["libs/libkoreader-lfs"] = lfs
    package.loaded["datastorage"] = { getDataDir = function() return D.ROOT .. "/data" end,
        getSettingsDir = function() return D.ROOT .. "/settings" end }
    package.loaded["luasettings"] = LuaSettings
    -- (a book's metadata beside it, or in a folder of KOReader's own)
    package.loaded["docsettings"] = {
        getSidecarDir = function(_self, path, location)
            location = location or _G.G_reader_settings:readSetting("document_metadata_folder") or "doc"
            return (location == "dir" and D.TMP .. "/data/docsettings" or "") .. (path:gsub("%.%w+$", "")) .. ".sdr"
        end,
        open = function(self, path) return LuaSettings:open(self:getSidecarDir(path) .. "/metadata.epub.lua") end,
    }
    package.loaded["dump"] = D.dump
    package.loaded["ffi/sha2"] = { md5 = md5 }
    package.loaded["util"] = {
        makePath = function(path) D.sh('mkdir -p "%s"', path) return true end,
        partialMD5 = function(path) return D.exists(path) and md5(D.read(path)) or nil end,
    }
    package.loaded["readhistory"] = { hist = {} }
    _G.G_reader_settings = setmetatable({ data = {} }, LuaSettings)

    function D.leave()
        for module in pairs(package.loaded) do
            if module:find("^koassistant%.") then package.loaded[module] = nil end
        end
        for _idx, module in ipairs(STAND_INS) do package.loaded[module] = nil end
        _G.G_reader_settings, before.G = before.G, nil
        for module, loaded in pairs(before) do package.loaded[module] = loaded end
        D.sh('rm -rf "%s"', D.TMP)
    end
    return D
end

return Device
