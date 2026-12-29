-- Mock KOReader modules for standalone testing
-- This file must be required BEFORE any plugin modules

-- Debug flag for mocks
local VERBOSE_MOCKS = os.getenv("KOASSISTANT_VERBOSE_MOCKS")

-- Mock logger (used by handlers for warnings and debug output)
package.loaded["logger"] = {
    warn = function(...)
        local args = {...}
        local msg = table.concat(vim and vim.tbl_map(tostring, args) or {}, " ")
        for i, v in ipairs(args) do
            msg = (i == 1 and "" or msg .. " ") .. tostring(v)
        end
        print("[WARN]", ...)
    end,
    dbg = function(...)
        if VERBOSE_MOCKS then
            print("[DBG]", ...)
        end
    end,
    info = function(...)
        print("[INFO]", ...)
    end,
    err = function(...)
        print("[ERROR]", ...)
    end,
}

-- Mock ffi (used by base.lua for streaming - we don't support streaming in tests)
package.loaded["ffi"] = {
    C = {
        close = function() end,
        read = function() return 0 end,
    },
    typeof = function() return function() end end,
    new = function() return {} end,
    cdef = function() end,
}

-- Mock ffi/util (used by base.lua for subprocess streaming)
package.loaded["ffi/util"] = {
    runInSubProcess = function()
        error("Streaming is not supported in standalone tests. Use non-streaming mode.")
    end,
    terminateSubProcess = function() end,
    isSubProcessDone = function() return true end,
    getNonBlockingReadSize = function() return 0 end,
    readAllFromFD = function() return "" end,
    writeToFD = function() end,
    template = function(str, ...)
        -- Simple template substitution. Varargs like the real ffi/util template —
        -- T(str, v1, v2, ...) — NOT a table second arg.
        local args = { ... }
        return (str:gsub("%%(%d+)", function(i)
            return tostring(args[tonumber(i)] or "")
        end))
    end,
    -- Working implementations matching the real ffi/util contracts, so tests
    -- can drive real file-moving code (update_checker preserve/restore):
    -- realpath answers nil for what is not there (it follows no link here);
    -- copyFile returns an error string on failure, nothing on success;
    -- execute returns the exit status number (0 = success).
    realpath = function(path)
        local file = io.open(path, "rb")
        if not file then return nil end
        file:close()
        return path
    end,
    copyFile = function(from, to)
        local fin, ferr = io.open(from, "rb")
        if not fin then return ferr or ("cannot open " .. tostring(from)) end
        local data = fin:read("*a")
        fin:close()
        local fout, terr = io.open(to, "wb")
        if not fout then return terr or ("cannot write " .. tostring(to)) end
        fout:write(data or "")
        fout:close()
    end,
    execute = function(...)
        local parts = {}
        for i = 1, select("#", ...) do
            parts[#parts + 1] = '"' .. tostring((select(i, ...))) .. '"'
        end
        local ok, _how, code = os.execute(table.concat(parts, " "))
        if type(ok) == "number" then return ok end -- Lua 5.1 semantics
        if ok then return 0 end
        return code or 1
    end,
}

-- Mock network libraries if not available (unit tests don't need real network)
-- Only mock if the real modules can't be loaded (preserves integration test functionality)
if not pcall(require, "socket") then
    package.loaded["socket"] = {
        tcp = function() return { connect = function() end, settimeout = function() end } end,
        gettime = function() return os.clock() end,
    }
    package.loaded["socket.http"] = {
        request = function() return nil, "mocked - no network in unit tests" end,
    }
    package.loaded["ssl.https"] = {
        request = function() return nil, "mocked - no network in unit tests" end,
    }
    package.loaded["ltn12"] = {
        sink = { table = function() return function() end, {} end },
        source = { string = function() return function() end end },
        pump = { all = function() return true end },
    }
end

-- Use dkjson instead of KOReader's json
-- dkjson is a pure Lua JSON library available via luarocks
local json_ok, dkjson = pcall(require, "dkjson")
if json_ok then
    -- KOReader's decoder refuses a text that goes on after its first value (an object
    -- closed too early, a closer too many); dkjson reads the first value and stops.
    -- A parser's repair steps are tested against what the app sees, so the stand-in
    -- refuses such a text too, by raising as KOReader's does (B931). One difference
    -- stays: two whole objects in a row give KOReader's decoder the last one.
    local strict = setmetatable({}, { __index = dkjson })
    function strict.decode(text, ...)
        local value, pos, err = dkjson.decode(text, ...)
        if err == nil and type(text) == "string" and type(pos) == "number" and text:find("%S", pos) then
            error("unexpected character @ character: " .. pos, 0)
        end
        return value, pos, err
    end
    package.loaded["json"] = strict
else
    -- Fallback: try cjson
    local cjson_ok, cjson = pcall(require, "cjson")
    if cjson_ok then
        package.loaded["json"] = cjson
    else
        error([[
JSON library not found. Please install one:
  luarocks install dkjson    (recommended, pure Lua)
  luarocks install lua-cjson (faster, requires compilation)
]])
    end
end

-- Mock gettext (internationalization)
package.loaded["gettext"] = function(str)
    return str
end

-- Mock lfs (luafilesystem - used by behavior_loader and domain_loader)
-- Try to use real lfs if available, otherwise use io.popen fallback
local lfs_ok, real_lfs = pcall(require, "lfs")
if lfs_ok then
    -- Real lfs available - use it directly
    package.loaded["libs/libkoreader-lfs"] = real_lfs
else
    -- Fallback using io.popen for basic directory operations
    local mock_lfs = {
        attributes = function(path)
            local handle = io.popen('test -d "' .. path .. '" && echo dir || (test -f "' .. path .. '" && echo file || echo none)')
            if not handle then return nil end
            local result = handle:read("*l")
            handle:close()
            if result == "dir" then return { mode = "directory" }
            elseif result == "file" then return { mode = "file" }
            else return nil end
        end,
        dir = function(path)
            local handle = io.popen('ls -1 "' .. path .. '" 2>/dev/null')
            if not handle then return function() return nil end end
            local entries = {}
            for line in handle:lines() do
                table.insert(entries, line)
            end
            handle:close()
            -- Include . and .. like real lfs.dir
            table.insert(entries, 1, ".")
            table.insert(entries, 2, "..")
            local i = 0
            return function()
                i = i + 1
                return entries[i]
            end
        end,
    }
    package.loaded["libs/libkoreader-lfs"] = mock_lfs
end

-- Mock UI widgets (for koassistant/request/stream_handler.lua)
-- These are not used in unit tests, but need to exist so the module loads
package.loaded["ui/widget/inputtext"] = {
    extend = function() return {} end,
}
package.loaded["ui/widget/inputdialog"] = {}
-- koassistant/books/book_settings.lua requires ButtonDialog at module top level; the
-- missing stub silently broke every require-chain through it under plain lua
-- (test_book_tool_runner crashed on load — masked by the returns-nil-counts-
-- as-passing harness loophole — and the model audit's real-spec tool legs fell
-- back to stubs). Widget-shaped: :new{} returns a table.
package.loaded["ui/widget/buttondialog"] = {
    new = function(self, o) return o or {} end,
}
package.loaded["ui/uimanager"] = {
    show = function() end,
    close = function() end,
    scheduleIn = function() end,
}
package.loaded["ui/font"] = {
    getFace = function() return {} end,
}
package.loaded["ui/size"] = {
    padding = { default = 0, large = 0, button = 0 },
    margin = { default = 0 },
    line = { thick = 1, medium = 1 },
    border = { default = 1, window = 1 },
}
package.loaded["device"] = {
    screen = {
        getWidth = function() return 800 end,
        getHeight = function() return 600 end,
        scaleBySize = function(_self, size) return size end,
    },
    isTouchDevice = function() return false end,
    hasKeys = function() return false end,
}
package.loaded["ui/constants"] = {
    DIALOG_WIDTH = 600,
}

-- Mock datastorage (used by koassistant/chat/export.lua). The settings folder is
-- this run's own and nobody makes it: several sessions run the suite at once, and
-- what one run wrote there stayed for the next. A test that keeps something in it
-- makes a folder of its own (test_setting_refusal's withStore).
local SETTINGS_DIR = string.format("/tmp/koreader/settings_%d_%d", os.time(), math.random(1, 1e9))
package.loaded["datastorage"] = {
    getDataDir = function() return "/tmp/koreader" end,
    getSettingsDir = function() return SETTINGS_DIR end,
}

-- Keep unit tests hermetic: the capability resolution layer must never read the
-- developer's real custom_models.lua / derived caps cache (false = "loaded, empty";
-- tests inject their own layers via the _set*ForTests seams).
do
    local mo_ok, ModelOverrides = pcall(require, "koassistant.request.model_overrides")
    if mo_ok and type(ModelOverrides) == "table" and ModelOverrides._setUserForTests then
        ModelOverrides._setUserForTests(false)
        ModelOverrides._setDerivedForTests(false)
    end
end

-- The same for the keys file: no unit test reads the developer's real apikeys.lua.
-- A key there changed what a test saw (with an image provider's key the X-Ray
-- entry's menu gained a row, and one test failed wherever the file was: B962). A
-- preload entry answers every require("apikeys") that finds no table in
-- package.loaded with an empty one, so a test's own table there still wins, and a
-- test that clears it afterwards gets this one back, never the file. For unit tests
-- alone: the tools that send real requests (the integration tests, the model audit,
-- inspect.lua) load these stand-ins too and need the real file. The runner calls
-- hideRealKeys around its unit files; a unit file run on its own gets it here.
-- (The Setup Wizard reads the file by its path: its flow test hides it through lfs.)
local function hideRealKeys()
    package.preload["apikeys"] = function() return {} end
    package.loaded["apikeys"] = nil
end
local function showRealKeys()
    package.preload["apikeys"] = nil
    package.loaded["apikeys"] = nil
end
if type(arg) == "table" and tostring(arg[0] or ""):find("tests/unit/", 1, true) then
    hideRealKeys()
end

-- ============================================================================
-- Widget-zoo stubs (test-suite audit 2026-08-17): the 22 modules that block
-- requiring koassistant/ui/dialogs.lua under these mocks. Load-time only — the
-- dialogs file stores the classes and instantiates lazily, so trivial
-- class-shaped tables suffice; tests never render widgets.
-- ============================================================================
local function uiClassStub(name)
    local C = { _mock_widget = name }
    function C:new(o)
        o = o or {}
        setmetatable(o, { __index = self })
        return o
    end
    function C:extend(o)
        o = o or {}
        setmetatable(o, { __index = self })
        return o
    end
    return C
end

for _idx, name in ipairs({
    "ui/widget/buttontable", "ui/widget/checkbutton", "ui/widget/focusmanager", "ui/widget/infomessage",
    "ui/widget/multiinputdialog", "ui/widget/notification", "ui/widget/scrolltextwidget", "ui/widget/scrollhtmlwidget",
    "ui/widget/spinwidget", "ui/widget/textboxwidget", "ui/widget/titlebar", "ui/widget/verticalgroup",
    "ui/widget/container/centercontainer", "ui/widget/container/framecontainer",
    "ui/widget/container/inputcontainer", "ui/widget/container/movablecontainer",
    "ui/widget/container/widgetcontainer",
    "ui/geometry", "ui/gesturerange",
}) do
    if not package.loaded[name] then
        package.loaded[name] = uiClassStub(name)
    end
end

-- BiDi helpers: every BD.fn(x) passes the text through unchanged
if not package.loaded["ui/bidi"] then
    package.loaded["ui/bidi"] = setmetatable({}, {
        __index = function() return function(x) return x end end,
    })
end

-- Blitbuffer: constants and constructors alike resolve to an inert value
if not package.loaded["ffi/blitbuffer"] then
    local inert = setmetatable({}, { __call = function() return 0 end })
    package.loaded["ffi/blitbuffer"] = setmetatable({}, {
        __index = function() return inert end,
    })
end

if not package.loaded["ffi/sha2"] then
    package.loaded["ffi/sha2"] = setmetatable({}, {
        __index = function() return function() return "mockhash" end end,
    })
end

-- Frontend util: permissive — any util.fn(...) is a callable no-op
if not package.loaded["util"] then
    local function deepCopy(value)
        if type(value) ~= "table" then return value end
        local copy = {}
        for k, v in pairs(value) do copy[k] = deepCopy(v) end
        return copy
    end
    package.loaded["util"] = setmetatable({ tableDeepCopy = deepCopy }, {
        __index = function() return function() return nil end end,
    })
end

-- LuaSettings: functional in-memory store (dialogs reads settings through it)
if not package.loaded["luasettings"] then
    package.loaded["luasettings"] = {
        open = function(_, _path)
            local store = {}
            local inst
            inst = {
                data = store,
                readSetting = function(_, k) return store[k] end,
                saveSetting = function(_, k, v) store[k] = v; return inst end,
                delSetting = function(_, k) store[k] = nil; return inst end,
                has = function(_, k) return store[k] ~= nil end,
                flush = function() end,
                close = function() end,
            }
            return inst
        end,
    }
end

-- luamd markdown renderer (apps/filemanager/lib/md)
if not package.loaded["apps/filemanager/lib/md"] then
    package.loaded["apps/filemanager/lib/md"] = {
        render = function() return nil, "mock markdown unavailable" end,
    }
end

-- Verification message
if VERBOSE_MOCKS then
    print("[MOCK] KOReader mocks loaded successfully")
    print("[MOCK] JSON library: " .. (json_ok and "dkjson" or "cjson"))
end

return {
    VERBOSE_MOCKS = VERBOSE_MOCKS,
    hideRealKeys = hideRealKeys,
    showRealKeys = showRealKeys,
}
