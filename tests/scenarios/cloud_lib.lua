--[[
A cloud for a scenario: KOReader's own Cloud storage plugin is on and speaks
WebDAV to a folder of the run, through a stand-in for http.request. What a
server does is here (a password, ETags, If-Match with 412, 409 for a folder
that is not there, the folder list, a new folder, a deletion); everything
KOReader does with it is its own code. Loaded before the first S.open:

  local C = dofile(S.PLUGIN .. "/tests/scenarios/cloud_lib.lua")(S, "<folder>")
  C.account()                     -- an account in KOReader's list of clouds
  C.requests                      -- { "GET name 200", ... }, in order
  C.log = "<file>"                -- they are made in child processes: noted in that file, and
                                     C.asked() and C.count() know them from there
  C.fail = function(method, name) return 401 | "timeout" | nil end
  C.meanwhile = function(name) end -- another device writes: once, before a PUT
  C.slow = 20                     -- a PUT stands still for so long after half of it
                                     (in a child process, which a tap can end), or
  C.slow = function(method, name) return 20 end  -- a request of any kind, before its answer
  C.read(name) / C.write(name, text) / C.names() -- the folder itself (a name
                                     may have a folder of its own: "backups/a.koa")
]]
local lfs = require("libs/libkoreader-lfs")
local ltn12 = require("ltn12")
local md5 = require("ffi/sha2").md5

local HOST, USER, PASSWORD = "http://cloud.test", "reader", "not-a-password"

return function(S, root)
    local C = { requests = {}, folder = "KOAssistant" }
    lfs.mkdir(root)
    lfs.mkdir(root .. "/Books")
    lfs.mkdir(root .. "/" .. C.folder)

    local function bytes(path)
        local f = lfs.attributes(path, "mode") == "file" and io.open(path, "rb")
        if not f then return nil end
        local text = f:read("*a")
        f:close()
        return text
    end
    local function put(path, text)
        local f = assert(io.open(path, "wb"))
        f:write(text)
        f:close()
    end
    local function tag(text) return '"' .. md5(text) .. '"' end

    function C.read(name) return bytes(root .. "/" .. C.folder .. "/" .. name) end
    function C.write(name, text) put(root .. "/" .. C.folder .. "/" .. name, text) end
    function C.names()
        local out = {}
        for entry in lfs.dir(root .. "/" .. C.folder) do
            if entry:sub(1, 1) ~= "." then out[#out + 1] = entry end
        end
        table.sort(out)
        return out
    end

    local function list(path, url)
        local out = { '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:">' }
        local function entry(name, folder, size, changed)
            out[#out + 1] = "<d:response><d:href>" .. name .. "</d:href><d:propstat><d:prop>"
                .. (folder and "<d:resourcetype><d:collection/></d:resourcetype>" or "<d:resourcetype/>")
                .. (changed and "<d:getlastmodified>" .. os.date("!%a, %d %b %Y %H:%M:%S GMT", changed) .. "</d:getlastmodified>" or "")
                .. "<d:getcontentlength>" .. (size or 0) .. "</d:getcontentlength></d:prop></d:propstat></d:response>"
        end
        entry(url, true)
        local names = {}
        for name in lfs.dir(path) do
            if name:sub(1, 1) ~= "." then names[#names + 1] = name end
        end
        table.sort(names)
        for _idx, name in ipairs(names) do
            local attr = lfs.attributes(path .. "/" .. name)
            entry(url .. name, attr.mode == "directory", attr.size, attr.modification)
        end
        out[#out + 1] = "</d:multistatus>"
        return table.concat(out)
    end

    local function note(line)
        if not C.log then
            C.requests[#C.requests + 1] = line
            return
        end
        local f = assert(io.open(C.log, "a"))
        f:write(line, "\n")
        f:close()
    end
    local http = require("socket.http")
    local blocked = http.request
    http.request = function(r, ...)
        if type(r) ~= "table" or r.url:sub(1, #HOST) ~= HOST then return blocked(r, ...) end
        local url = require("util").urlDecode(r.url:sub(#HOST + 1))
        local name = url:match("([^/]*)$")
        local path = root .. url:gsub("^/dav", "")
        local method = r.method or "GET"
        local sent = {}
        if r.source then ltn12.pump.all(r.source, (ltn12.sink.table(sent))) end
        local function answer(code, body, headers)
            note(method .. " " .. name .. " " .. code)
            if r.sink then
                if body and body ~= "" then r.sink(body) end
                r.sink(nil)
            end
            return 1, code, headers or {}, "HTTP/1.1 " .. code
        end
        local wrong = C.fail and C.fail(method, name)
        if type(wrong) == "string" then
            note(method .. " " .. name .. " " .. wrong)
            if r.sink then r.sink(nil) end
            return nil, wrong
        elseif wrong then
            return answer(wrong)
        end
        if r.user ~= USER or r.password ~= PASSWORD then return answer(401) end
        local waits = C.slow
        if type(waits) == "function" then
            waits = waits(method, name)
        elseif method ~= "PUT" then
            waits = nil
        end
        if waits and method ~= "PUT" then require("ffi/util").sleep(waits) end
        if method == "PROPFIND" then
            if lfs.attributes(path, "mode") ~= "directory" then return answer(404) end
            return answer(207, list(path:gsub("/$", ""), url))
        elseif method == "GET" then
            local text = bytes(path)
            if not text then return answer(404) end
            return answer(200, text, { etag = tag(text) })
        elseif method == "PUT" then
            if lfs.attributes(path:match("^(.*)/"), "mode") ~= "directory" then return answer(409) end
            if C.meanwhile then
                local other = C.meanwhile
                C.meanwhile = nil
                other(name)
            end
            local want, there = r.headers and r.headers["If-Match"], bytes(path)
            if want and there and want ~= tag(there) then return answer(412) end
            local text = table.concat(sent)
            if waits then
                put(path, text:sub(1, math.floor(#text / 2)))
                require("ffi/util").sleep(waits)
            end
            put(path, text)
            return answer(201)
        elseif method == "MKCOL" then
            if lfs.attributes(path, "mode") then return answer(405) end
            return answer(lfs.mkdir(path) and 201 or 409)
        elseif method == "DELETE" then
            return answer(os.remove(path) and 204 or 404)
        end
        return answer(405)
    end

    G_reader_settings:readSetting("plugins_disabled").cloudstorage = nil
    local NetworkMgr = require("ui/network/manager")
    NetworkMgr.isConnected = function() return C.offline ~= true end
    NetworkMgr.isOnline = NetworkMgr.isConnected

    --- An account in KOReader's own list, as its + writes one
    function C.account(name)
        local cloud = assert(S.ui and S.ui.cloudstorage, "KOReader's Cloud storage did not load")
        cloud:loadSettings()
        table.insert(cloud.servers, { name = name or "My Cloud", type = "webdav", address = HOST .. "/dav",
            username = USER, password = PASSWORD, url = "" })
        cloud.settings:flush()
    end

    --- The requests since the last time this or C.count was asked
    local known = 0
    function C.asked()
        local lines, text = C.requests, C.log and bytes(C.log) or ""
        for line in text:sub(known + 1):gmatch("[^\n]+") do lines[#lines + 1] = line end
        C.requests, known = {}, #text
        return lines
    end
    --- How many of a kind there were
    function C.count()
        local n = {}
        for _idx, line in ipairs(C.asked()) do
            local method = line:match("^%S+")
            n[method] = (n[method] or 0) + 1
        end
        return n
    end

    return C
end
