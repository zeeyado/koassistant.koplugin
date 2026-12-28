--[[
A provider that is made up, in place of the network: what tests/model_audit.lua
sends goes to a function, which answers. For tests/unit/test_vision_probe.lua and
tests/unit/test_model_audit.lua.
]]

local json = require("json")

--- @param reply function  (body, n, request) -> status, answer: the decoded body (nil for a
---   list that is asked for), the how-manieth request it is, and the answer as a table or a text
--- @param fn function  (sent, lines): sent = { { url, body, raw, headers }, ... }, lines = what
---   was printed
return function(reply, fn)
    local https, ltn12 = require("ssl.https"), require("ltn12")
    local saved = { request = https.request, sink = ltn12.sink.table, source = ltn12.source and ltn12.source.string,
        mime = package.loaded["mime"], socket = package.loaded["socket"], print = print }
    local lines, sent = {}, {}
    package.loaded["mime"] = { b64 = function(data) return "b64" .. #data end }
    ltn12.sink.table = function(t) return function(chunk) if chunk then t[#t + 1] = chunk end return 1 end, t end
    ltn12.source = ltn12.source or {}
    ltn12.source.string = function(s) return s end
    package.loaded["socket"] = setmetatable({ gettime = function() return 0 end, sleep = function() end },
        { __index = saved.socket })
    https.request = function(request)
        local body = request.source and json.decode(request.source) or nil
        sent[#sent + 1] = { url = request.url, body = body, raw = request.source, headers = request.headers }
        local code, answer = reply(body, #sent, request)
        request.sink(type(answer) == "string" and answer or json.encode(answer))
        return 1, code, {}
    end
    print = function(...) lines[#lines + 1] = table.concat({ ... }, "\t") end  -- luacheck: ignore
    local ok, err = pcall(fn, sent, lines)
    print = saved.print  -- luacheck: ignore
    https.request, ltn12.sink.table, ltn12.source.string = saved.request, saved.sink, saved.source
    package.loaded["mime"], package.loaded["socket"] = saved.mime, saved.socket
    if not ok then error(err, 0) end
end
