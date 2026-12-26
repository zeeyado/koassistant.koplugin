--[[
Unit Tests for koassistant/request/attachments.lua (attach_plan.md v1)

Covers the pure attachment engine behind the Attach chip:
- budget truncation (head/tail keep, UTF-8 boundary safety, honest notes)
- staging list helpers (add/remove/count/clear, trusted-provider check)
- per-type builders: note, chat (skips is_context, role mapping), artifact
  (quiz refusal, empty refusal), pinned, file (partial read + real total)
- wire message framing (one framed section per attachment, notes included)

The UI side (chip, pickers) can't run under the harness; everything bug-prone
lives in the pure module and is exercised here.

Run: lua tests/run_tests.lua --unit
]]

package.path = package.path .. ";./?.lua;./?/init.lua"
require("tests.lib.mock_koreader")

local Attachments = require("koassistant.request.attachments")

local T = {
    passed = 0,
    failed = 0,
}

function T:test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("  ✓ %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("  ✗ %s: %s", name, tostring(err)))
    end
end

function T:assert(condition, message)
    if not condition then error(message or "Assertion failed", 2) end
end

function T:assertEquals(actual, expected, message)
    if actual ~= expected then
        error(string.format("%s\n  expected: %s\n  actual:   %s",
            message or "Values not equal", tostring(expected), tostring(actual)), 2)
    end
end

function T:runAll()
    print("\ntest_attachments.lua")

    -- ------------------------------------------------------------ truncate ---

    self:test("truncate: under budget → unchanged, no note", function()
        local text, note = Attachments.truncate("short text", 100, "head")
        self:assertEquals(text, "short text")
        self:assert(note == nil, "no note expected")
    end)

    self:test("truncate head: keeps beginning, honest note", function()
        local long = string.rep("a", 500)
        local text, note = Attachments.truncate(long, 100, "head")
        self:assert(#text <= 100, "over budget")
        self:assertEquals(text:sub(1, 5), "aaaaa")
        self:assert(note and note:find("first", 1, true), "note should say 'first'")
        self:assert(note:find("500", 1, true), "note should carry the real total")
    end)

    self:test("truncate tail: keeps end, honest note", function()
        local long = string.rep("a", 400) .. "THE_END"
        local text, note = Attachments.truncate(long, 50, "tail")
        self:assert(text:sub(-7) == "THE_END", "tail not kept")
        self:assert(note and note:find("most recent", 1, true), "note should say 'most recent'")
    end)

    self:test("truncate head: no broken UTF-8 sequence at the cut", function()
        local long = string.rep("é", 300) -- 2 bytes each
        local text = Attachments.truncate(long, 101, "head") -- odd budget forces a mid-char cut
        self:assertEquals(#text % 2, 0, "cut split a multi-byte char")
        local last = text:byte(#text)
        self:assert(last >= 0x80, "expected multibyte tail")
    end)

    self:test("truncate tail: no leading continuation bytes", function()
        local long = string.rep("é", 300)
        local text = Attachments.truncate(long, 101, "tail")
        local first = text:byte(1)
        self:assert(first < 0x80 or first >= 0xC0, "starts mid-sequence")
    end)

    self:test("truncate: malformed input (continuation-byte runs) stays bounded", function()
        -- Binary/corrupt input must pass through with bounded work, not trigger
        -- unbounded rescans (2026-07-17 review gate finding)
        local garbage = string.rep(string.char(0xAA), 5000)
        local text = Attachments.truncate(garbage, 100, "head")
        self:assert(#text <= 100, "over budget on malformed input")
        local tail_text = Attachments.truncate(garbage, 100, "tail")
        self:assert(#tail_text <= 100, "tail over budget on malformed input")
    end)

    self:test("truncate head: prefers cutting at a near line break", function()
        local long = string.rep("x", 90) .. "\n" .. string.rep("y", 200)
        local text = Attachments.truncate(long, 100, "head")
        self:assertEquals(#text, 90, "should cut at the line break")
    end)

    -- ------------------------------------------------------------- staging ---

    self:test("add/count/remove/clear lifecycle (module-resident)", function()
        Attachments.clear()
        self:assertEquals(Attachments.count(), 0)
        self:assert(Attachments.getList() == nil, "empty list reads as nil")
        Attachments.add({ type = "note", label = "a", text = "a" })
        Attachments.add({ type = "note", label = "b", text = "b" })
        self:assertEquals(Attachments.count(), 2)
        Attachments.remove(1)
        self:assertEquals(Attachments.count(), 1)
        self:assertEquals(Attachments.getList()[1].label, "b")
        Attachments.remove(1)
        self:assert(Attachments.getList() == nil, "empty list reads as nil again")
        Attachments.add({ type = "note", label = "c", text = "c" })
        Attachments.clear()
        self:assert(Attachments.getList() == nil and Attachments.count() == 0,
            "clear should empty the staging list")
    end)

    self:test("skippedBy: artifact writers, a dictionary action and the translate family take none (D12)", function()
        for _idx, flag in ipairs({ "use_response_caching", "cache_as_xray", "cache_as_analyze",
                "cache_as_summary", "dictionary_action", "translate_view" }) do
            self:assert(Attachments.skippedBy({ [flag] = true }), flag)
        end
        -- (a part of the book saved under a name of its own: B1003)
        self:assert(Attachments.skippedBy({ id = "counterarguments", _section_scope = { cache_key = "k" } }), "a saved part")
        self:assert(not Attachments.skippedBy({ id = "explain" }), "a plain action takes them")
        self:assert(not Attachments.skippedBy({ id = "explain", compact_view = true, minimal_buttons = true }),
            "in whatever window its answer opens (B687)")
        self:assert(not Attachments.skippedBy(nil), "no action (a freeform Send) takes them")
    end)

    self:test("dropFor (B525): an action that skips them drops them, a plain one keeps them", function()
        Attachments.clear()
        Attachments.add({ type = "note", label = "a", text = "a" })
        Attachments.add({ type = "note", label = "b", text = "b" })
        self:assertEquals(Attachments.dropFor({ id = "explain" }), 0, "a plain action")
        self:assertEquals(Attachments.count(), 2, "kept for it")
        self:assertEquals(Attachments.dropFor({ use_response_caching = true }), 2, "an artifact action")
        self:assertEquals(Attachments.count(), 0, "dropped: nothing rides the result chat's first reply")
        self:assertEquals(Attachments.dropFor({ use_response_caching = true }), 0, "nothing left to drop")
    end)

    self:test("isTrustedProvider matches the configured list", function()
        local features = { trusted_providers = { "ollama", "anthropic" } }
        self:assert(Attachments.isTrustedProvider(features, "anthropic"))
        self:assert(not Attachments.isTrustedProvider(features, "openai"))
        self:assert(not Attachments.isTrustedProvider({}, "anthropic"))
        self:assert(not Attachments.isTrustedProvider(nil, "anthropic"))
    end)

    -- ---------------------------------------------------------------- note ---

    self:test("makeNote: rejects empty/whitespace", function()
        local entry, err = Attachments.makeNote("   \n  ")
        self:assert(entry == nil and err ~= nil, "should refuse blank note")
    end)

    self:test("makeNote: label is first line, capped", function()
        local entry = Attachments.makeNote("This is the first line\nsecond line")
        self:assertEquals(entry.type, "note")
        self:assertEquals(entry.label, "This is the first line")
        local long_line = string.rep("w", 80)
        local entry2 = Attachments.makeNote(long_line)
        self:assert(#entry2.label <= 43, "label not capped") -- 40 + ellipsis bytes
    end)

    -- ---------------------------------------------------------------- chat ---

    self:test("makeChat: skips is_context, maps roles", function()
        local chat = {
            title = "My chat",
            messages = {
                { role = "user", content = "HUGE CONTEXT DUMP", is_context = true },
                { role = "user", content = "What is this book about?" },
                { role = "assistant", content = "It is about whales." },
            },
        }
        local entry = Attachments.makeChat(chat, "Moby-Dick")
        self:assert(entry, "entry expected")
        self:assert(not entry.text:find("HUGE CONTEXT DUMP", 1, true), "context message leaked")
        self:assert(entry.text:find("Reader: What is this book about?", 1, true), "user turn missing")
        self:assert(entry.text:find("Assistant: It is about whales.", 1, true), "assistant turn missing")
        self:assertEquals(entry.title, "My chat")
        self:assertEquals(entry.book_title, "Moby-Dick")
    end)

    self:test("makeChat: only-context chat refused", function()
        local entry, err = Attachments.makeChat({ messages = {
            { role = "user", content = "ctx", is_context = true },
        } })
        self:assert(entry == nil and err ~= nil)
    end)

    self:test("makeChat: truncation keeps the tail (conclusions)", function()
        local messages = {}
        for i = 1, 400 do
            table.insert(messages, { role = "user", content = "turn number " .. i .. " " .. string.rep("pad", 30) })
        end
        local entry = Attachments.makeChat({ title = "long", messages = messages })
        self:assert(entry.note, "expected truncation note")
        self:assert(entry.text:find("turn number 400", 1, true), "latest turn should survive")
        self:assert(not entry.text:find("turn number 1 ", 1, true), "earliest turn should be dropped")
    end)

    -- ------------------------------------------------------------ artifact ---

    self:test("makeArtifact: quiz keys refused (real ActionCache identifiers)", function()
        -- Authoritative literals: ARTIFACT_KEYS "quiz", SECTION_PREFIXES.quiz
        -- "quiz_section:" — NOT the action id "generate_quiz" (caught by the
        -- 2026-07-17 review gate: the first cut matched the wrong literal)
        local entry, err = Attachments.makeArtifact("Quiz", "quiz", { result = "{}" })
        self:assert(entry == nil and err ~= nil, "per-action quiz should be refused")
        local entry2, err2 = Attachments.makeArtifact("Section", "quiz_section:abc123", { result = "{}" })
        self:assert(entry2 == nil and err2 ~= nil, "section-quiz key prefix should be refused")
        local entry3, err3 = Attachments.makeArtifact("Section", "some_key", { result = "{}" }, nil, "quiz")
        self:assert(entry3 == nil and err3 ~= nil, "section_type quiz should be refused")
        -- Non-quiz keys must NOT be refused by the quiz guard
        local ok_entry = Attachments.makeArtifact("Summary", "summarize", { result = "plain text" })
        self:assert(ok_entry ~= nil, "non-quiz artifact should pass")
    end)

    self:test("makeArtifact: empty result refused, plain result attached", function()
        local none, err = Attachments.makeArtifact("Summary", "summarize", { result = "" })
        self:assert(none == nil and err ~= nil)
        local entry = Attachments.makeArtifact("Summary", "summarize", { result = "A fine summary." }, "Moby-Dick")
        self:assertEquals(entry.type, "artifact")
        self:assertEquals(entry.name, "Summary")
        self:assertEquals(entry.book_title, "Moby-Dick")
        self:assertEquals(entry.text, "A fine summary.")
    end)

    self:test("makePinned: uses pin result and name", function()
        local entry = Attachments.makePinned({
            name = "Key ideas", result = "Pinned content.", book_title = "Moby-Dick",
        })
        self:assertEquals(entry.type, "artifact")
        self:assertEquals(entry.name, "Key ideas")
        self:assertEquals(entry.text, "Pinned content.")
        local none, err = Attachments.makePinned({ name = "empty" })
        self:assert(none == nil and err ~= nil)
    end)

    -- ---------------------------------------------------------------- file ---

    self:test("makeFile: reads content, refuses missing/empty", function()
        local path = os.tmpname()
        local f = io.open(path, "w")
        f:write("File body line 1\nline 2")
        f:close()
        local entry = Attachments.makeFile(path)
        self:assert(entry, "entry expected")
        self:assertEquals(entry.type, "file")
        self:assertEquals(entry.filename, path:match("([^/]+)$"))
        self:assert(entry.text:find("File body line 1", 1, true))
        os.remove(path)
        local none, err = Attachments.makeFile(path)
        self:assert(none == nil and err ~= nil, "missing file should refuse")
    end)

    self:test("makeFile: text only; a byte order mark is dropped", function()
        local function file_with(bytes)
            local path = os.tmpname()
            local f = io.open(path, "wb")
            f:write(bytes)
            f:close()
            return path
        end
        local latin1 = file_with("caf\233 au lait\n")
        local none, err = Attachments.makeFile(latin1)
        os.remove(latin1)
        self:assert(none == nil and err and err:find("UTF-8", 1, true), "a Latin-1 file is refused")
        local utf16 = file_with("\255\254h\0i\0\n\0")
        none, err = Attachments.makeFile(utf16)
        os.remove(utf16)
        self:assert(none == nil and err and err:find("UTF-8", 1, true), "a UTF-16 file is refused")
        local bom = file_with("\239\187\191caf\195\169 au lait\n")
        local entry = Attachments.makeFile(bom)
        os.remove(bom)
        self:assert(entry, "UTF-8 with a BOM is attached")
        self:assertEquals(entry.text:sub(1, 3), "caf", "without the mark")
        self:assert(entry.text:find("caf\195\169", 1, true), "its text as written")
    end)

    self:test("makeFile: partial read reports the real file size", function()
        local path = os.tmpname()
        local f = io.open(path, "w")
        f:write(string.rep("z", Attachments.BUDGETS.file + 5000))
        f:close()
        local entry = Attachments.makeFile(path)
        os.remove(path)
        self:assert(#entry.text <= Attachments.BUDGETS.file, "over budget")
        self:assert(entry.note and entry.note:find(tostring(Attachments.BUDGETS.file + 5000), 1, true),
            "note should carry the real total size")
    end)

    -- ---------------------------------------------------------------- wire ---

    self:test("buildMessage: nil for empty", function()
        self:assert(Attachments.buildMessage(nil) == nil)
        self:assert(Attachments.buildMessage({}) == nil)
    end)

    self:test("buildMessage: one framed section per attachment", function()
        local msg = Attachments.buildMessage({
            { type = "notebook", label = "nb", text = "my notes" },
            { type = "artifact", name = "Summary", book_title = "Moby-Dick", label = "Summary", text = "sum" },
            { type = "chat", title = "Old chat", label = "Old chat", text = "Reader: hi" },
            { type = "file", filename = "notes.md", label = "notes.md", text = "file body" },
            { type = "note", label = "n", text = "remember this" },
        })
        self:assert(msg:find("[Attached: the reader's own notebook for this work]", 1, true), "notebook frame")
        self:assert(msg:find('[Attached: a saved AI artifact — "Summary" (about "Moby-Dick")]', 1, true), "artifact frame")
        self:assert(msg:find('conversation between the reader and the assistant — "Old chat"', 1, true), "chat frame")
        self:assert(msg:find("[Attached file: notes.md]", 1, true), "file frame")
        self:assert(msg:find("[Note from the reader]", 1, true), "note frame")
        self:assert(msg:find("remember this", 1, true), "note body")
    end)

    self:test("buildMessage: truncation note rides inside the section", function()
        local msg = Attachments.buildMessage({
            { type = "note", label = "n", text = "body", note = "[Attachment truncated: showing the first 4 of 9 characters]" },
        })
        self:assert(msg:find("[Attachment truncated:", 1, true), "note missing")
    end)

    -- ------------------------------------------------ buildPreviousResults ---

    -- Chat entries mimic ChatHistoryManager:getGeneralChats() output:
    -- newest first, prompt_action = the action's display text.
    local function newsChat(ts, reply, action)
        return {
            prompt_action = action or "Positive News",
            timestamp = ts,
            messages = {
                { role = "user", content = "ctx", is_context = true },
                { role = "user", content = "Get me positive news" },
                { role = "assistant", content = reply },
            },
        }
    end

    self:test("buildPreviousResults: filters by action text", function()
        local out = Attachments.buildPreviousResults({
            newsChat(200, "Story A"),
            newsChat(100, "Other action reply", "Recipe Ideas"),
        }, "Positive News", 3)
        self:assert(out and out:find("Story A", 1, true), "matching run missing")
        self:assert(not out:find("Other action reply", 1, true), "other action leaked in")
    end)

    self:test("buildPreviousResults: assistant turns only", function()
        local out = Attachments.buildPreviousResults({ newsChat(100, "Story A") },
            "Positive News", 3)
        self:assert(not out:find("Get me positive news", 1, true), "user turn leaked")
        self:assert(not out:find("ctx", 1, true), "context message leaked")
    end)

    self:test("buildPreviousResults: caps at max_runs, keeps newest", function()
        local out = Attachments.buildPreviousResults({
            newsChat(300, "Newest"), newsChat(200, "Middle"), newsChat(100, "Oldest"),
        }, "Positive News", 2)
        self:assert(out:find("Newest", 1, true) and out:find("Middle", 1, true),
            "newest two runs expected")
        self:assert(not out:find("Oldest", 1, true), "oldest should be dropped")
    end)

    self:test("buildPreviousResults: output ordered oldest to newest", function()
        local out = Attachments.buildPreviousResults({
            newsChat(200, "Newest"), newsChat(100, "Oldest"),
        }, "Positive News", 3)
        self:assert(out:find("Oldest", 1, true) < out:find("Newest", 1, true),
            "runs not in chronological order")
    end)

    self:test("buildPreviousResults: date header; fallback without timestamp", function()
        local dated = Attachments.buildPreviousResults(
            { newsChat(os.time({year=2026, month=7, day=16}), "A") }, "Positive News", 3)
        self:assert(dated:find("Result from 2026-07-16:", 1, true), "date header missing")
        local undated = Attachments.buildPreviousResults(
            { newsChat(nil, "B") }, "Positive News", 3)
        self:assert(undated:find("Earlier result:", 1, true), "fallback header missing")
    end)

    self:test("buildPreviousResults: nil on no matches / bad input", function()
        self:assert(Attachments.buildPreviousResults({}, "Positive News", 3) == nil,
            "empty list should be nil")
        self:assert(Attachments.buildPreviousResults(
            { newsChat(100, "A", "Recipe Ideas") }, "Positive News", 3) == nil,
            "no matching action should be nil")
        self:assert(Attachments.buildPreviousResults(nil, "Positive News", 3) == nil,
            "nil chats should be nil")
        self:assert(Attachments.buildPreviousResults({ newsChat(100, "A") }, "", 3) == nil,
            "empty action text should be nil")
    end)

    self:test("buildPreviousResults: skips corrupt and reply-less chats", function()
        local out = Attachments.buildPreviousResults({
            { prompt_action = "Positive News", messages = "corrupt" },
            { prompt_action = "Positive News", timestamp = 300, messages = {
                { role = "user", content = "question only" } } },
            newsChat(100, "Real reply"),
        }, "Positive News", 3)
        self:assert(out and out:find("Real reply", 1, true), "usable run missing")
        self:assert(not out:find("question only", 1, true), "reply-less chat leaked")
    end)

    self:test("buildPreviousResults: truncates tail-keep, newest survives", function()
        local out = Attachments.buildPreviousResults({
            newsChat(200, "NEWEST_MARKER " .. string.rep("n", 200)),
            newsChat(100, string.rep("o", Attachments.BUDGETS.chat + 1000)),
        }, "Positive News", 3)
        self:assert(#out <= Attachments.BUDGETS.chat + 100, "over budget")
        self:assert(out:find("NEWEST_MARKER", 1, true), "newest run lost to truncation")
        self:assert(out:find("[Older results truncated]", 1, true), "truncation note missing")
    end)

    -- ------------------------------------------- whose runs (ref #97) ---

    -- A chat keeps the id of the action that started it beside its name.
    local function runOf(id, reply, name, ts)
        local chat = newsChat(ts or 100, reply, name)
        chat.action_id = id
        return chat
    end

    self:test("whose runs: a renamed action keeps its runs", function()
        local out = Attachments.buildPreviousResults({
            runOf("ui_1700000000_123456", "Story under the old name", "Positive News"),
        }, "Good News", 3, "ui_1700000000_123456")
        self:assert(out and out:find("Story under the old name", 1, true),
            "the run made before the rename is not found")
    end)

    self:test("whose runs: another action of the same name has its own", function()
        local chats = {
            runOf("ui_2", "The other action's story", "Positive News", 200),
            runOf("ui_1", "My own story", "Positive News", 100),
        }
        local out = Attachments.buildPreviousResults(chats, "Positive News", 3, "ui_1")
        self:assert(out and out:find("My own story", 1, true), "its own run is missing")
        self:assert(not out:find("The other action's story", 1, true),
            "a same-named action's run leaked in")
    end)

    self:test("whose runs: a chat from before the id was kept is known by the name", function()
        local out = Attachments.buildPreviousResults({
            newsChat(200, "An older run"),
            newsChat(100, "Another action's older run", "Recipe Ideas"),
        }, "Positive News", 3, "ui_1")
        self:assert(out and out:find("An older run", 1, true), "the older run is not found")
        self:assert(not out:find("Another action's older run", 1, true), "another action's older run leaked in")
    end)

    self:test("whose runs: a place in custom_actions.lua is no id, the name decides", function()
        -- the file action was config_2, then got an id line of its own
        local named = Attachments.buildPreviousResults({
            runOf("config_2", "A run from before the id line", "Positive News"),
        }, "Positive News", 3, "config_news")
        self:assert(named and named:find("A run from before the id line", 1, true),
            "the run made before the action named itself is not found")
        -- the file was reordered: config_2 is another action now
        self:assert(Attachments.buildPreviousResults({
            runOf("config_2", "The action that stood second before", "Recipe Ideas"),
        }, "Positive News", 3, "config_2") == nil, "a place handed another action's run over")
        -- and a file action that names itself is known by that name alone
        local kept = Attachments.buildPreviousResults({
            runOf("config_news", "A named action's run", "Positive News"),
        }, "Good News", 3, "config_news")
        self:assert(kept and kept:find("A named action's run", 1, true), "a named file action lost its run at a rename")
    end)

    self:test("whose runs: isRunOf's corners", function()
        self:assert(Attachments.isRunOf(runOf("ui_1", "x", "A"), "A", nil) == false,
            "a chat with an id is nobody's without one")
        self:assert(Attachments.isRunOf(runOf("", "x", "A"), "A", "ui_1") == true,
            "an empty id is no id")
        self:assert(Attachments.isRunOf(runOf("news_update", "x", "Nachrichten"), "News Update", "news_update") == true,
            "a built-in is known in any language")
        self:assert(Attachments.isRunOf(nil, "A", "ui_1") == false, "nothing is no run")
        self:assert(Attachments.isRunOf(newsChat(1, "x", "A"), "", "ui_1") == false,
            "no name finds no older chat")
    end)

    -- ------------------------------------------- a picture's own list (B965) ---

    self:test("take: what is staged is handed over, and the next chat starts with nothing", function()
        Attachments.clear()
        self:assertEquals(#Attachments.take(), 0, "nothing staged: an empty list, never nil")
        Attachments.add(Attachments.makeNote("a"))
        Attachments.add({ type = "chat", label = "Who is Mara?", text = "x" })
        local list = Attachments.take()
        self:assertEquals(#list, 2)
        self:assertEquals(Attachments.count(), 0)
        self:assertEquals(Attachments.getList(), nil)
        Attachments.add(Attachments.makeNote("b"))
        self:assertEquals(#list, 2, "a later pick is not on the list handed over")
        Attachments.clear()
    end)

    self:test("the same functions on a list of one's own leave what is staged alone", function()
        Attachments.clear()
        Attachments.add({ type = "chat", label = "staged", text = "x" })
        local own = {}
        Attachments.add({ type = "chat", label = "Who is Mara?", text = "x" }, own)
        Attachments.add({ type = "artifact", label = "Summary", text = "x" }, own)
        self:assertEquals(Attachments.count(own), 2)
        self:assertEquals(Attachments.count(), 1)
        self:assertEquals(Attachments.labels(own), "Who is Mara?, Summary")
        self:assertEquals(Attachments.labels(), "staged")
        Attachments.remove(1, own)
        self:assertEquals(Attachments.labels(own), "Summary")
        local same = own
        Attachments.clear(own)
        self:assertEquals(#same, 0, "emptied in place: whoever holds the list sees it")
        self:assertEquals(Attachments.labels(own), "")
        self:assertEquals(Attachments.count(), 1)
        Attachments.clear()
    end)

    self:test("an Allow once at a pick stays with the entry, for the provider it named; two books' picks both go", function()
        local values = {}
        local saved = package.loaded["koassistant.storage.doc_settings"]
        package.loaded["koassistant.storage.doc_settings"] = {
            resolve = function(path)
                return { readSetting = function(_s, key) return values[path] and values[path][key] end }
            end,
        }
        local ok, err = pcall(function()
            local function summary(book)
                return { type = "artifact", label = "Summary", text = "x", path = book, used_book_text = true }
            end
            local granted = { once = { "book_text" }, asked = true }
            local one = Attachments.allowedOnce(summary("/a.epub"), granted, "anthropic")
            local two = Attachments.allowedOnce(summary("/b.epub"), granted, "anthropic")
            local three = Attachments.allowedOnce(summary("/c.epub"), { asked = false }, "anthropic")
            self:assertEquals(three.once, nil, "nothing was allowed once there")
            -- the request's own record holds one book's allowance: the last one asked about
            local features = { _data_once = { book = "/b.epub", kinds = { book_text = true } } }
            self:assertEquals(#(Attachments.forProvider({ one, two }, features, "anthropic") or {}), 2,
                "the first book's went out with the second's")
            self:assertEquals(Attachments.forProvider({ one }, features, "openai"), nil, "nobody else was named")
            self:assertEquals(Attachments.entryAllowed(three, {}, "anthropic"), false)
            -- a book's Never beats it
            values["/a.epub"] = { [require("koassistant.books.book_settings").PRIVACY_KEY_OF_KIND.book_text] = false }
            self:assertEquals(Attachments.entryAllowed(one, features, "anthropic"), false)
            -- a notebook the same way
            local notes = Attachments.allowedOnce({ type = "notebook", label = "Notebook", text = "x", path = "/d.epub" },
                { once = { "notebook" } }, "anthropic")
            self:assertEquals(Attachments.entryAllowed(notes, {}, "anthropic"), true)
            self:assertEquals(Attachments.entryAllowed(notes, {}, "openai"), false)
            values["/d.epub"] = { [require("koassistant.books.book_settings").PRIVACY_KEY_OF_KIND.notebook] = false }
            self:assertEquals(Attachments.entryAllowed(notes, {}, "anthropic"), false)
            -- what holds nothing of the reader's data needs nobody's yes
            self:assertEquals(Attachments.entryAllowed({ type = "chat", text = "x" }, {}, "anthropic"), true)
        end)
        package.loaded["koassistant.storage.doc_settings"] = saved
        if not ok then error(err, 0) end
    end)

    print(string.format("\n  Results: %d passed, %d failed", self.passed, self.failed))
    return self.failed == 0
end

-- Run directly
if arg and arg[0] and arg[0]:match("test_attachments%.lua$") then
    local success = T:runAll()
    os.exit(success and 0 or 1)
end

return T
