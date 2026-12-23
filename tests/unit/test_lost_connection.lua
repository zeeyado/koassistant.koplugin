--[[
A connection that breaks in the middle of an answer (B193): what the fetch
child writes into the pipe (BaseHandler:backgroundRequest), on both transports.

- on the transport every device uses: the pieces that came, then its status
  line, which says that the connection was lost; a server that never answered
  is still "Cannot reach <address>"
- on the Mac's https transport the same line, where a broken answer passed for
  a whole one: a closing chunk that never came, a chunk cut short, fewer bytes
  than the server announced, a silence that ran out
- a body that came to its end has no such line, however it is framed
- a checkpoint build that hears it waits for the connection and goes on
- an answer asked for in one piece (gpt_query.lua's reader of the pipe): half a
  JSON is no answer and says the same words; a complete one is an answer,
  however its connection ended

What the reader of a stream does with that line (the text stays, under a
notice): tests/unit/test_stream_ratelimit_marker.lua.

Run: lua tests/unit/test_lost_connection.lua  (or lua tests/run_tests.lua --unit)
]]

local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."
    package.path = table.concat({
        plugin_dir .. "/?.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()
require("mock_koreader")

local BaseHandler = require("koassistant.api.base")
local ffi, ffiutil = require("ffi"), require("ffi/util")
local http, socket, ltn12 = require("socket.http"), require("socket"), require("ltn12")
local TestRunner = require("test_runner"):new()

print("")
print(string.rep("=", 50))
print("  A connection that breaks in the middle of an answer")
print(string.rep("=", 50))

local URL = "https://api.example.com/v1/messages"
local PIECES = { 'data: {"delta":{"text":"The toll"}}\n\n', 'data: {"delta":{"text":" was set"}}\n\n' }
local WHOLE = table.concat(PIECES)
local STATUS = "\r\n" .. BaseHandler.PROTOCOL_NON_200
local LOST = STATUS .. "Connection lost before the answer was complete\n\n"

--- What the child wrote into the pipe, with nothing of the network real
local function childWrites(set_up)
    local saved = { os = ffi.os, write = ffiutil.writeToFD, request = http.request, skip = socket.skip,
        sink = ltn12.sink.file, source = ltn12.source.string,
        connect = BaseHandler.connectSSLInSubprocess, resolve = BaseHandler.resolveForSubprocess }
    local out = {}
    ffiutil.writeToFD = function(_fd, text) out[#out + 1] = text end
    -- (LuaSocket's own contracts: a file sink writes and closes, skip drops the first values)
    ltn12.sink.file = function(file)
        return function(piece) if piece then return file:write(piece) end return file:close() end
    end
    ltn12.source.string = function(text) return text end
    socket.skip = function(_n, _first, ...) return ... end
    BaseHandler.resolveForSubprocess = function() return "127.0.0.1" end
    set_up()
    local ok, err = pcall(function() BaseHandler:backgroundRequest(URL, {}, "{}")(1, 1) end)
    ffi.os, ffiutil.writeToFD, http.request, socket.skip = saved.os, saved.write, saved.request, saved.skip
    ltn12.sink.file, ltn12.source.string = saved.sink, saved.source
    BaseHandler.connectSSLInSubprocess, BaseHandler.resolveForSubprocess = saved.connect, saved.resolve
    if not ok then error(err, 0) end
    return table.concat(out)
end

--- The transport every device uses: `pieces` reach the sink, then http.request ends
local function onDevice(pieces, reason)
    return childWrites(function()
        ffi.os = "Linux"
        http.request = function(request)
            for _idx, piece in ipairs(pieces) do request.sink(piece) end
            if reason then return nil, reason end
            request.sink(nil)
            return 1, 200, {}, "HTTP/1.1 200 OK"
        end
    end)
end

--- The Mac's https transport: `wire` = what the server sent, then the socket ends for `reason`
local function onMac(headers, wire, reason)
    return childWrites(function()
        ffi.os = "OSX"
        local left = "HTTP/1.1 200 OK\r\n" .. headers .. "\r\n" .. wire
        BaseHandler.connectSSLInSubprocess = function()
            return {
                send = function() return 1 end,
                close = function() end,
                receive = function(_sock, what)
                    if what == "*l" then
                        local line, rest = left:match("^(.-)\r?\n(.*)$")
                        if line then left = rest; return line end
                    elseif #left >= what then
                        local bytes = left:sub(1, what)
                        left = left:sub(what + 1)
                        return bytes
                    end
                    local partial = left
                    left = ""
                    return nil, reason or "closed", partial
                end,
            }
        end
    end)
end

local function chunked(pieces, last)
    local out = {}
    for _idx, piece in ipairs(pieces) do out[#out + 1] = string.format("%x\r\n%s\r\n", #piece, piece) end
    return table.concat(out) .. (last or "0\r\n\r\n")
end
local CHUNKED = "Transfer-Encoding: chunked\r\n"

TestRunner:test("on a device: what had come, then the line that says the connection was lost", function()
    TestRunner:assertEqual(onDevice(PIECES, "closed"), WHOLE .. LOST, "the pieces stay in the pipe, in front of it")
    TestRunner:assertEqual(onDevice(PIECES, "timeout"),
        WHOLE .. STATUS .. "Connection lost before the answer was complete (timeout)\n\n", "a reason that says more is named")
    TestRunner:assertEqual(onDevice(PIECES), WHOLE, "an answer that came to its end has no such line")
end)

TestRunner:test("on a device: a server that never answered was not reached", function()
    TestRunner:assertEqual(onDevice({}, "connection refused"),
        STATUS .. "Cannot reach " .. URL .. ": connection refused\n\n", "the address and the reason, as before")
    TestRunner:assertEqual(onDevice({ "" }, "closed"), STATUS .. "Cannot reach " .. URL .. ": closed\n\n",
        "an empty piece is nothing")
end)

TestRunner:test("on the Mac's https: an answer in chunks that breaks off", function()
    TestRunner:assertEqual(onMac(CHUNKED, chunked(PIECES)), WHOLE, "a whole one has no such line")
    TestRunner:assertEqual(onMac(CHUNKED, chunked(PIECES, "")), WHOLE .. LOST, "no closing chunk")
    TestRunner:assertEqual(onMac(CHUNKED, chunked({ PIECES[1] }, "24\r\ndata: {\"del")),
        PIECES[1] .. 'data: {"del' .. LOST, "a chunk cut short, with what came of it")
    TestRunner:assertEqual(onMac(CHUNKED, chunked(PIECES, ""), "timeout"),
        WHOLE .. STATUS .. "Connection lost before the answer was complete (timeout)\n\n", "a silence that ran out")
    TestRunner:assertEqual(onMac(CHUNKED, chunked(PIECES, "not a size\r\n")),
        WHOLE .. STATUS .. "Connection lost before the answer was complete (unreadable chunk)\n\n",
        "a size that is none (it raised an error of the plugin's own)")
end)

TestRunner:test("on the Mac's https: an answer in one body", function()
    local length = "Content-Length: " .. #WHOLE .. "\r\n"
    TestRunner:assertEqual(onMac(length, WHOLE), WHOLE, "all the bytes it announced")
    TestRunner:assertEqual(onMac(length, WHOLE, "timeout"), WHOLE, "also where the server keeps the connection")
    TestRunner:assertEqual(onMac(length, PIECES[1]), PIECES[1] .. LOST, "fewer")
    TestRunner:assertEqual(onMac("", WHOLE), WHOLE, "with no length its end is the connection's")
    TestRunner:assertEqual(onMac("", PIECES[1], "timeout"),
        PIECES[1] .. STATUS .. "Connection lost before the answer was complete (timeout)\n\n", "a silence is no end")
end)

TestRunner:test("the line stays one line, whatever the socket says", function()
    TestRunner:assertEqual(BaseHandler.lostConnection("bad\r\nrecord"),
        "Connection lost before the answer was complete (bad record)")
    TestRunner:assertEqual(BaseHandler.lostConnection(), "Connection lost before the answer was complete")
end)

TestRunner:test("a checkpoint build waits for the connection and goes on", function()
    local XrayAuto = require("koassistant.xray.xray_auto")
    local kind, transient = XrayAuto.classifyStopReason(BaseHandler.lostConnection("closed"))
    TestRunner:assertEqual(kind, "network", "a lost connection")
    TestRunner:assertEqual(transient, true, "a wait heals it")
    TestRunner:assertEqual((XrayAuto.classifyStopReason("anthropic/x: " .. BaseHandler.lostConnection("timeout"))),
        "timeout", "a silence stays one")
end)

--- An answer in one piece: `written` = what the child wrote into the pipe.
--- The reader of it is gpt_query.lua's own, taken where a machine translation
--- is handed it; what it reads from is a stand-in.
local function wholeAnswer(written)
    local GPT, MT = "koassistant.request.gpt_query", "koassistant.request.machine_translate"
    local before = { gpt = package.loaded[GPT], bit = package.loaded["bit"], ui = package.loaded["ui/uimanager"],
        cast = ffi.cast, string = ffi.string, read = ffi.C.read, fcntl = ffi.C.fcntl, run = ffiutil.runInSubProcess }
    local MachineTranslate = require(MT)
    local send = MachineTranslate.send
    local queue, got = {}, nil
    package.loaded["ui/uimanager"] = { show = function() end, close = function() end,
        scheduleIn = function(_self, _s, fn) queue[#queue + 1] = fn end, unschedule = function() end }
    package.loaded["bit"] = { bor = function(a) return a end }
    ffi.cast = function(_type, v) return v end
    ffi.C.fcntl = function() return -1 end
    local left = written
    ffi.C.read = function()
        local n = #left
        left = nil or ""
        return n
    end
    ffi.string = function() return written end
    ffiutil.runInSubProcess = function() return 4242, 7 end
    package.loaded[GPT] = nil
    local ok, err = pcall(function()
        local readWhole
        MachineTranslate.send = function(_job, _config, _done, reader) readWhole = reader end
        require(GPT).query({}, { features = { _machine_translate = {} } }, function() end)
        readWhole(function() end, "anthropic", function(success, content, why)
            got = { success = success, content = content, why = why }
        end, function(parsed)
            local text = type(parsed.content) == "table" and parsed.content[1].text
            return text ~= nil, text or "Unexpected response format"
        end, { features = { _suppress_loading_dialog = true } }, "claude-sonnet-5-6")
        for _round = 1, 5 do
            if got then break end
            table.remove(queue, 1)()
        end
    end)
    MachineTranslate.send = send
    package.loaded[GPT], package.loaded["bit"], package.loaded["ui/uimanager"] = before.gpt, before.bit, before.ui
    ffi.cast, ffi.string, ffi.C.read, ffi.C.fcntl = before.cast, before.string, before.read, before.fcntl
    ffiutil.runInSubProcess = before.run
    if not ok then error(err, 0) end
    return assert(got, "the request has come to its end")
end

local ANSWER = '{"type":"message","content":[{"type":"text","text":"The toll was set by hand."}],"stop_reason":"end_turn"}'

TestRunner:test("an answer in one piece: half of it is none, and the reason is the connection", function()
    TestRunner:assertEqual(wholeAnswer(ANSWER).content, "The toll was set by hand.", "the stand-in: a whole one is read")
    local got = wholeAnswer(ANSWER:sub(1, 60) .. LOST)
    TestRunner:assertFalse(got.success)
    TestRunner:assertTrue(got.why:find("Connection lost before the answer was complete", 1, true) ~= nil, got.why)
end)

TestRunner:test("an answer in one piece that had come whole is one, however its connection ended", function()
    local got = wholeAnswer(ANSWER .. LOST)
    TestRunner:assertTrue(got.success, tostring(got.why))
    TestRunner:assertEqual(got.content, "The toll was set by hand.")
    -- a refusal stays one: by its own sentence, or by its status alone
    got = wholeAnswer('{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}' .. LOST)
    TestRunner:assertFalse(got.success)
    TestRunner:assertTrue(got.why:find("Overloaded", 1, true) ~= nil, got.why)
    got = wholeAnswer(ANSWER .. STATUS .. "Error 502: Bad Gateway\n\n")
    TestRunner:assertFalse(got.success, "a status that is no success is none, whatever stands above it")
    got = wholeAnswer("{}" .. LOST)
    TestRunner:assertFalse(got.success)
    TestRunner:assertTrue(got.why:find("Connection lost", 1, true) ~= nil, "an empty one says nothing: " .. got.why)
end)

return TestRunner:summary()
