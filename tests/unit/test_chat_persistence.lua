--[[
Unit Tests for ChatHistoryManager persistence

Tests save/load roundtrips, tag operations, rename operations,
and the critical bug scenario where full-replacement saves
must not lose tags or custom titles.

Run: lua tests/run_tests.lua --unit
]]

-- Setup test environment
local function setupPaths()
    local info = debug.getinfo(1, "S")
    local script_path = info.source:match("@?(.*)")
    local unit_dir = script_path:match("(.+)/[^/]+$") or "."
    local tests_dir = unit_dir:match("(.+)/[^/]+$") or "."
    local plugin_dir = tests_dir:match("(.+)/[^/]+$") or "."

    package.path = table.concat({
        plugin_dir .. "/?.lua",
        plugin_dir .. "/?/init.lua",
        tests_dir .. "/?.lua",
        tests_dir .. "/lib/?.lua",
        package.path,
    }, ";")
end
setupPaths()

-- ============================================================
-- In-memory storage mocks (must be installed BEFORE mock_koreader)
-- ============================================================

-- Deep copy utility (prevents reference-sharing bugs)
local function deepCopy(orig)
    if type(orig) ~= "table" then return orig end
    local copy = {}
    for k, v in pairs(orig) do
        copy[deepCopy(k)] = deepCopy(v)
    end
    return setmetatable(copy, getmetatable(orig))
end

-- Shared in-memory store keyed by file path
local mock_storage = {}

-- Reset all storage (call between tests for isolation)
local function resetStorage()
    mock_storage = {}
end

-- MockLuaSettings: in-memory key-value store per file path
local MockLuaSettings = {}
MockLuaSettings.__index = MockLuaSettings

function MockLuaSettings:open(path)
    if not mock_storage[path] then mock_storage[path] = {} end
    return setmetatable({ _path = path }, MockLuaSettings)
end

function MockLuaSettings:readSetting(key, default)
    local val = mock_storage[self._path][key]
    if val == nil then return default end
    return deepCopy(val)
end

function MockLuaSettings:saveSetting(key, value)
    mock_storage[self._path][key] = deepCopy(value)
end

function MockLuaSettings:flush() end

-- Install LuaSettings mock before anything else
package.loaded["luasettings"] = MockLuaSettings
-- (a store is written beside its file and moved over it: BookStore.writeKeyFile)
local real_rename = os.rename
os.rename = function(from, to) -- luacheck: ignore 122
    if not mock_storage[from] then return real_rename(from, to) end
    mock_storage[to], mock_storage[from] = mock_storage[from], nil
    return true
end

-- MockDocSettings: same interface, used for book chats
local MockDocSettings = {}
MockDocSettings.__index = MockDocSettings

function MockDocSettings:open(path)
    local store_key = "docsettings:" .. path
    if not mock_storage[store_key] then mock_storage[store_key] = {} end
    return setmetatable({ _path = store_key }, MockDocSettings)
end

function MockDocSettings:readSetting(key, default)
    local val = mock_storage[self._path][key]
    if val == nil then return default end
    return deepCopy(val)
end

function MockDocSettings:saveSetting(key, value)
    mock_storage[self._path][key] = deepCopy(value)
end

function MockDocSettings:flush() end

-- Track 37: chats live in <book>.sdr/koassistant_chats.lua (BookStore); the
-- store resolves the sidecar dir through DocSettings
function MockDocSettings:getSidecarDir(doc_path)
    return (doc_path:match("(.*)%.") or doc_path) .. ".sdr"
end

package.loaded["docsettings"] = MockDocSettings

-- Mock util (imported by ChatHistoryManager but not actually called)
package.loaded["util"] = {}

-- Mock ffi/sha2 (md5 used only in v1 path)
package.loaded["ffi/sha2"] = {
    md5 = function(str) return "mock_md5_" .. tostring(str):sub(1, 8) end
}

-- Mock G_reader_settings (global, used for storage version and chat index)
local g_reader_store = {}
_G.G_reader_settings = {
    readSetting = function(_self, key, default)
        if key == "chat_storage_version" then return 2 end  -- Force v2 path
        local val = g_reader_store[key]
        if val == nil then return default end
        return deepCopy(val)
    end,
    saveSetting = function(_self, key, value)
        g_reader_store[key] = deepCopy(value)
    end,
    flush = function() end,
}

-- Now load the standard mocks
require("mock_koreader")

-- Override lfs.attributes to accept test document paths
local mock_lfs = package.loaded["libs/libkoreader-lfs"]
local original_attributes = mock_lfs and mock_lfs.attributes
-- Track which paths should "exist" as files
local mock_file_paths = {}

local function registerMockFile(path)
    mock_file_paths[path] = true
end

-- Patch lfs.attributes to return file info for registered paths
if mock_lfs then
    mock_lfs.attributes = function(path, attr)
        if mock_file_paths[path] then
            if attr == "mode" then return "file" end
            return { mode = "file" }
        end
        if original_attributes then
            return original_attributes(path, attr)
        end
        return nil
    end
end

-- Now load ChatHistoryManager
local ChatHistoryManager = require("koassistant.chat.chat_history_manager")

-- ============================================================
-- Test Runner
-- ============================================================
local TestRunner = {
    passed = 0,
    failed = 0,
}

function TestRunner:test(name, fn)
    -- Reset storage before each test for isolation
    resetStorage()
    g_reader_store = {}

    local ok, err = pcall(fn)
    if ok then
        self.passed = self.passed + 1
        print(string.format("  \226\156\147 %s", name))
    else
        self.failed = self.failed + 1
        print(string.format("  \226\156\151 %s: %s", name, tostring(err)))
    end
end

function TestRunner:assertEqual(actual, expected, message)
    if actual ~= expected then
        error(string.format("%s: expected '%s', got '%s'",
            message or "Values not equal",
            tostring(expected),
            tostring(actual)), 2)
    end
end

function TestRunner:assertNotNil(value, message)
    if value == nil then
        error(string.format("%s: expected non-nil", message or "Assertion failed"), 2)
    end
end

function TestRunner:assertNil(value, message)
    if value ~= nil then
        error(string.format("%s: expected nil, got '%s'", message or "Assertion failed", tostring(value)), 2)
    end
end

function TestRunner:assertTrue(value, message)
    if not value then
        error(string.format("%s: expected true, got '%s'", message or "Assertion failed", tostring(value)), 2)
    end
end

function TestRunner:assertFalse(value, message)
    if value then
        error(string.format("%s: expected false, got '%s'", message or "Assertion failed", tostring(value)), 2)
    end
end

function TestRunner:assertTableLength(t, expected_len, message)
    local actual = #t
    if actual ~= expected_len then
        error(string.format("%s: expected length %d, got %d",
            message or "Table length mismatch",
            expected_len, actual), 2)
    end
end

-- ============================================================
-- Test Helpers
-- ============================================================

local function makeChatData(overrides)
    local chat = {
        id = overrides.id or ("test_" .. math.random(100000, 999999)),
        title = overrides.title or "Test Chat",
        document_path = overrides.document_path or "__GENERAL_CHATS__",
        timestamp = overrides.timestamp or os.time(),
        messages = overrides.messages or {
            { role = "user", content = "Hello" },
            { role = "assistant", content = "Hi there!" },
        },
        model = overrides.model or "test-model",
        metadata = overrides.metadata or {},
        tags = overrides.tags or {},
        book_title = overrides.book_title,
        book_author = overrides.book_author,
        prompt_action = overrides.prompt_action,
        launch_context = overrides.launch_context,
        domain = overrides.domain,
        original_highlighted_text = overrides.original_highlighted_text,
    }
    return chat
end

-- ============================================================
-- Tests: General Chat Save/Load Roundtrip
-- ============================================================

print("\n  -- General Chat Save/Load --")

TestRunner:test("save and load general chat roundtrip", function()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({ id = "chat_001", title = "My Chat", tags = {"important", "research"} })

    local result = mgr:saveGeneralChat(chat)
    TestRunner:assertNotNil(result, "saveGeneralChat should return chat ID")

    local loaded = mgr:getGeneralChatById("chat_001")
    TestRunner:assertNotNil(loaded, "Should load saved chat")
    TestRunner:assertEqual(loaded.title, "My Chat", "Title should match")
    TestRunner:assertEqual(loaded.model, "test-model", "Model should match")
    TestRunner:assertTableLength(loaded.tags, 2, "Tags should have 2 entries")
    TestRunner:assertEqual(loaded.tags[1], "important", "First tag should match")
    TestRunner:assertEqual(loaded.tags[2], "research", "Second tag should match")
    TestRunner:assertTableLength(loaded.messages, 2, "Messages should have 2 entries")
end)

TestRunner:test("save with empty tags returns empty array not nil", function()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({ id = "chat_002", tags = {} })

    mgr:saveGeneralChat(chat)
    local loaded = mgr:getGeneralChatById("chat_002")
    TestRunner:assertNotNil(loaded.tags, "Tags should not be nil")
    TestRunner:assertTableLength(loaded.tags, 0, "Tags should be empty")
end)

TestRunner:test("save with tags preserves order", function()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({ id = "chat_003", tags = {"zebra", "alpha", "middle"} })

    mgr:saveGeneralChat(chat)
    local loaded = mgr:getGeneralChatById("chat_003")
    TestRunner:assertEqual(loaded.tags[1], "zebra", "Tag order preserved: first")
    TestRunner:assertEqual(loaded.tags[2], "alpha", "Tag order preserved: second")
    TestRunner:assertEqual(loaded.tags[3], "middle", "Tag order preserved: third")
end)

-- ============================================================
-- Tests: Tag Operations
-- ============================================================

print("\n  -- Tag Operations --")

TestRunner:test("addTagToChat adds tag to existing chat", function()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({ id = "chat_tag_1", tags = {} })
    mgr:saveGeneralChat(chat)

    local ok = mgr:addTagToChat("__GENERAL_CHATS__", "chat_tag_1", "new-tag")
    TestRunner:assertTrue(ok, "addTagToChat should succeed")

    local loaded = mgr:getGeneralChatById("chat_tag_1")
    TestRunner:assertTableLength(loaded.tags, 1, "Should have 1 tag")
    TestRunner:assertEqual(loaded.tags[1], "new-tag", "Tag should match")
end)

TestRunner:test("addTagToChat rejects duplicate tag", function()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({ id = "chat_tag_2", tags = {"existing"} })
    mgr:saveGeneralChat(chat)

    local ok = mgr:addTagToChat("__GENERAL_CHATS__", "chat_tag_2", "existing")
    TestRunner:assertTrue(ok, "Duplicate tag should return true (idempotent)")

    local loaded = mgr:getGeneralChatById("chat_tag_2")
    TestRunner:assertTableLength(loaded.tags, 1, "Should still have only 1 tag")
end)

TestRunner:test("addTagToChat trims whitespace", function()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({ id = "chat_tag_3", tags = {} })
    mgr:saveGeneralChat(chat)

    mgr:addTagToChat("__GENERAL_CHATS__", "chat_tag_3", "  trimmed  ")
    local loaded = mgr:getGeneralChatById("chat_tag_3")
    TestRunner:assertEqual(loaded.tags[1], "trimmed", "Tag should be trimmed")
end)

TestRunner:test("addTagToChat rejects empty/whitespace-only tag", function()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({ id = "chat_tag_4", tags = {} })
    mgr:saveGeneralChat(chat)

    local ok = mgr:addTagToChat("__GENERAL_CHATS__", "chat_tag_4", "   ")
    TestRunner:assertFalse(ok, "Whitespace-only tag should be rejected")

    local loaded = mgr:getGeneralChatById("chat_tag_4")
    TestRunner:assertTableLength(loaded.tags, 0, "No tags should be added")
end)

TestRunner:test("removeTagFromChat removes correct tag", function()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({ id = "chat_tag_5", tags = {"keep", "remove", "also-keep"} })
    mgr:saveGeneralChat(chat)

    local ok = mgr:removeTagFromChat("__GENERAL_CHATS__", "chat_tag_5", "remove")
    TestRunner:assertTrue(ok, "removeTagFromChat should succeed")

    local loaded = mgr:getGeneralChatById("chat_tag_5")
    TestRunner:assertTableLength(loaded.tags, 2, "Should have 2 tags left")
    TestRunner:assertEqual(loaded.tags[1], "keep", "First remaining tag")
    TestRunner:assertEqual(loaded.tags[2], "also-keep", "Second remaining tag")
end)

TestRunner:test("removeTagFromChat preserves other tags", function()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({ id = "chat_tag_6", tags = {"a", "b", "c", "d"} })
    mgr:saveGeneralChat(chat)

    mgr:removeTagFromChat("__GENERAL_CHATS__", "chat_tag_6", "b")
    local loaded = mgr:getGeneralChatById("chat_tag_6")
    TestRunner:assertTableLength(loaded.tags, 3, "Should have 3 tags")
    TestRunner:assertEqual(loaded.tags[1], "a", "Tag a preserved")
    TestRunner:assertEqual(loaded.tags[2], "c", "Tag c preserved")
    TestRunner:assertEqual(loaded.tags[3], "d", "Tag d preserved")
end)

-- ============================================================
-- Tests: Rename Operations
-- ============================================================

print("\n  -- Rename Operations --")

TestRunner:test("renameChat updates title", function()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({ id = "chat_rename_1", title = "Original Title" })
    mgr:saveGeneralChat(chat)

    local ok = mgr:renameChat("__GENERAL_CHATS__", "chat_rename_1", "Custom Title")
    TestRunner:assertTrue(ok, "renameChat should succeed")

    local loaded = mgr:getGeneralChatById("chat_rename_1")
    TestRunner:assertEqual(loaded.title, "Custom Title", "Title should be updated")
end)

TestRunner:test("rename preserves other fields", function()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({
        id = "chat_rename_2",
        title = "Original",
        tags = {"important"},
        model = "my-model",
    })
    mgr:saveGeneralChat(chat)

    mgr:renameChat("__GENERAL_CHATS__", "chat_rename_2", "New Name")
    local loaded = mgr:getGeneralChatById("chat_rename_2")
    TestRunner:assertEqual(loaded.title, "New Name", "Title updated")
    TestRunner:assertTableLength(loaded.tags, 1, "Tags preserved")
    TestRunner:assertEqual(loaded.tags[1], "important", "Tag value preserved")
    TestRunner:assertEqual(loaded.model, "my-model", "Model preserved")
    TestRunner:assertTableLength(loaded.messages, 2, "Messages preserved")
end)

-- ============================================================
-- Tests: CRITICAL BUG SCENARIO - Full Replacement Preserves Tags/Title
-- ============================================================

print("\n  -- Full Replacement Bug Scenario --")

TestRunner:test("save -> addTag -> full replace save -> tags still present", function()
    local mgr = ChatHistoryManager:new()

    -- 1. Initial save
    local chat = makeChatData({ id = "bug_test_1", title = "Auto Title", tags = {} })
    mgr:saveGeneralChat(chat)

    -- 2. Add a tag (via partial update)
    mgr:addTagToChat("__GENERAL_CHATS__", "bug_test_1", "important")

    -- Verify tag is there
    local after_tag = mgr:getGeneralChatById("bug_test_1")
    TestRunner:assertTableLength(after_tag.tags, 1, "Tag should be present after addTag")

    -- 3. Full replacement save (simulating what dialogs.lua does - updated messages)
    local updated_chat = makeChatData({
        id = "bug_test_1",
        title = "Auto Title",
        tags = {},  -- BUG: caller passes empty tags
        messages = {
            { role = "user", content = "Hello" },
            { role = "assistant", content = "Hi!" },
            { role = "user", content = "Follow up" },
            { role = "assistant", content = "Sure!" },
        },
    })
    mgr:saveGeneralChat(updated_chat)

    -- 4. The tag should be GONE here because saveGeneralChat does full replacement
    -- This test documents the behavior: callers MUST preserve tags themselves
    local after_replace = mgr:getGeneralChatById("bug_test_1")
    -- NOTE: saveGeneralChat does full replacement (chats[id] = chat_data)
    -- so if caller doesn't include tags, they're lost.
    -- The FIX is in the callers (dialogs.lua) which now load existing tags before saving.
    TestRunner:assertTableLength(after_replace.tags, 0,
        "Full replacement with empty tags loses tags (caller must preserve)")
end)

TestRunner:test("save -> addTag -> reload+merge save -> tags preserved", function()
    local mgr = ChatHistoryManager:new()

    -- 1. Initial save
    local chat = makeChatData({ id = "bug_test_2", title = "Auto Title", tags = {} })
    mgr:saveGeneralChat(chat)

    -- 2. Add a tag
    mgr:addTagToChat("__GENERAL_CHATS__", "bug_test_2", "important")

    -- 3. CORRECT pattern: reload existing chat, merge, then full-replace save
    local existing = mgr:getGeneralChatById("bug_test_2")
    TestRunner:assertNotNil(existing, "Should load existing chat")
    local existing_tags = existing.tags or {}
    local existing_title = existing.title

    local updated_chat = makeChatData({
        id = "bug_test_2",
        title = existing_title,  -- Preserve custom title
        tags = existing_tags,    -- Preserve existing tags
        messages = {
            { role = "user", content = "Hello" },
            { role = "assistant", content = "Hi!" },
            { role = "user", content = "Follow up" },
            { role = "assistant", content = "Sure!" },
        },
    })
    mgr:saveGeneralChat(updated_chat)

    -- 4. Tags and title should be preserved
    local final = mgr:getGeneralChatById("bug_test_2")
    TestRunner:assertTableLength(final.tags, 1, "Tags preserved after reload+merge save")
    TestRunner:assertEqual(final.tags[1], "important", "Tag value preserved")
end)

TestRunner:test("save -> rename -> reload+merge save -> custom title preserved", function()
    local mgr = ChatHistoryManager:new()

    -- 1. Initial save
    local chat = makeChatData({ id = "bug_test_3", title = "Auto Title" })
    mgr:saveGeneralChat(chat)

    -- 2. Rename
    mgr:renameChat("__GENERAL_CHATS__", "bug_test_3", "My Custom Title")

    -- 3. CORRECT pattern: reload, merge, save
    local existing = mgr:getGeneralChatById("bug_test_3")
    local updated_chat = makeChatData({
        id = "bug_test_3",
        title = existing.title,  -- Should be "My Custom Title"
        messages = {
            { role = "user", content = "Hello" },
            { role = "assistant", content = "World" },
            { role = "user", content = "More" },
            { role = "assistant", content = "Content" },
        },
    })
    mgr:saveGeneralChat(updated_chat)

    local final = mgr:getGeneralChatById("bug_test_3")
    TestRunner:assertEqual(final.title, "My Custom Title", "Custom title preserved after reload+merge save")
end)

TestRunner:test("save -> addTag + rename -> reload+merge save -> both preserved", function()
    local mgr = ChatHistoryManager:new()

    -- 1. Initial save
    local chat = makeChatData({ id = "bug_test_4", title = "Auto", tags = {} })
    mgr:saveGeneralChat(chat)

    -- 2. Add tag AND rename
    mgr:addTagToChat("__GENERAL_CHATS__", "bug_test_4", "research")
    mgr:renameChat("__GENERAL_CHATS__", "bug_test_4", "Custom Name")

    -- 3. Reload, merge, save (the fixed pattern)
    local existing = mgr:getGeneralChatById("bug_test_4")
    local updated_chat = makeChatData({
        id = "bug_test_4",
        title = existing.title,
        tags = existing.tags,
        messages = {
            { role = "user", content = "Updated messages" },
            { role = "assistant", content = "Updated response" },
        },
    })
    mgr:saveGeneralChat(updated_chat)

    local final = mgr:getGeneralChatById("bug_test_4")
    TestRunner:assertEqual(final.title, "Custom Name", "Custom title preserved")
    TestRunner:assertTableLength(final.tags, 1, "Tags preserved")
    TestRunner:assertEqual(final.tags[1], "research", "Tag value preserved")
end)

-- ============================================================
-- Tests: DocSettings Path (Book Chats)
-- ============================================================

print("\n  -- DocSettings Path (Book Chats) --")

TestRunner:test("save and load book chat via DocSettings", function()
    local mgr = ChatHistoryManager:new()
    local doc_path = "/test/books/mybook.epub"
    registerMockFile(doc_path)

    local chat = makeChatData({
        id = "book_chat_1",
        title = "Book Chat",
        document_path = doc_path,
        tags = {"chapter1"},
        book_title = "Test Book",
        book_author = "Test Author",
    })

    local result = mgr:saveChatToDocSettings(nil, chat)
    TestRunner:assertNotNil(result, "saveChatToDocSettings should return chat ID")

    local loaded = mgr:getChatById(doc_path, "book_chat_1")
    TestRunner:assertNotNil(loaded, "Should load saved book chat")
    TestRunner:assertEqual(loaded.title, "Book Chat", "Title should match")
    TestRunner:assertTableLength(loaded.tags, 1, "Tags should have 1 entry")
    TestRunner:assertEqual(loaded.tags[1], "chapter1", "Tag should match")
    TestRunner:assertEqual(loaded.book_title, "Test Book", "Book title should match")
end)

TestRunner:test("updateChatInDocSettings preserves unmodified fields", function()
    local mgr = ChatHistoryManager:new()
    local doc_path = "/test/books/mybook2.epub"
    registerMockFile(doc_path)

    local chat = makeChatData({
        id = "book_chat_2",
        title = "Original Title",
        document_path = doc_path,
        tags = {"original-tag"},
        model = "original-model",
    })
    mgr:saveChatToDocSettings(nil, chat)

    -- Partial update: only change title
    local ok = mgr:updateChatInDocSettings(nil, "book_chat_2", { title = "New Title" }, doc_path)
    TestRunner:assertTrue(ok, "updateChatInDocSettings should succeed")

    local loaded = mgr:getChatById(doc_path, "book_chat_2")
    TestRunner:assertEqual(loaded.title, "New Title", "Title should be updated")
    TestRunner:assertTableLength(loaded.tags, 1, "Tags should be preserved")
    TestRunner:assertEqual(loaded.tags[1], "original-tag", "Tag value preserved")
    TestRunner:assertEqual(loaded.model, "original-model", "Model preserved")
end)

TestRunner:test("book chat: addTag then full replacement save preserves tags (reload pattern)", function()
    local mgr = ChatHistoryManager:new()
    local doc_path = "/test/books/mybook3.epub"
    registerMockFile(doc_path)

    -- 1. Initial save
    local chat = makeChatData({
        id = "book_chat_3",
        title = "Auto Title",
        document_path = doc_path,
        tags = {},
    })
    mgr:saveChatToDocSettings(nil, chat)

    -- 2. Add tag via partial update
    mgr:addTagToChat(doc_path, "book_chat_3", "important")

    -- 3. Verify tag is persisted
    local after_tag = mgr:getChatById(doc_path, "book_chat_3")
    TestRunner:assertTableLength(after_tag.tags, 1, "Tag should exist after addTag")

    -- 4. Reload, merge, full-replace save (the fixed caller pattern)
    local existing = mgr:getChatById(doc_path, "book_chat_3")
    local updated_chat = makeChatData({
        id = "book_chat_3",
        title = existing.title,
        document_path = doc_path,
        tags = existing.tags,
        messages = {
            { role = "user", content = "New message" },
            { role = "assistant", content = "New response" },
        },
    })
    mgr:saveChatToDocSettings(nil, updated_chat)

    -- 5. Tags should be preserved
    local final = mgr:getChatById(doc_path, "book_chat_3")
    TestRunner:assertTableLength(final.tags, 1, "Tags preserved after full-replace")
    TestRunner:assertEqual(final.tags[1], "important", "Tag value preserved")
end)

-- ============================================================
-- Tests: Library Chat Path
-- ============================================================

print("\n  -- Library Chat Path --")

TestRunner:test("save and load library chat", function()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({
        id = "multi_chat_1",
        title = "Library Chat",
        document_path = "__LIBRARY_CHATS__",
        tags = {"comparison"},
    })

    local result = mgr:saveLibraryChat(chat)
    TestRunner:assertNotNil(result, "saveLibraryChat should return chat ID")

    local loaded = mgr:getLibraryChatById("multi_chat_1")
    TestRunner:assertNotNil(loaded, "Should load saved library chat")
    TestRunner:assertEqual(loaded.title, "Library Chat", "Title should match")
    TestRunner:assertTableLength(loaded.tags, 1, "Tags should have 1 entry")
    TestRunner:assertEqual(loaded.tags[1], "comparison", "Tag should match")
end)

TestRunner:test("library chat: tags preserved through update cycle", function()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({
        id = "multi_chat_2",
        title = "Auto",
        document_path = "__LIBRARY_CHATS__",
        tags = {},
    })
    mgr:saveLibraryChat(chat)

    -- Add tag, rename
    mgr:addTagToChat("__LIBRARY_CHATS__", "multi_chat_2", "favorites")
    mgr:renameChat("__LIBRARY_CHATS__", "multi_chat_2", "Custom Name")

    -- Reload, merge, save
    local existing = mgr:getChatById("__LIBRARY_CHATS__", "multi_chat_2")
    local updated = makeChatData({
        id = "multi_chat_2",
        title = existing.title,
        document_path = "__LIBRARY_CHATS__",
        tags = existing.tags,
    })
    mgr:saveLibraryChat(updated)

    local final = mgr:getLibraryChatById("multi_chat_2")
    TestRunner:assertEqual(final.title, "Custom Name", "Title preserved")
    TestRunner:assertTableLength(final.tags, 1, "Tags preserved")
end)

-- ============================================================
-- Tests: getAllTags aggregation
-- ============================================================

print("\n  -- getAllTags Aggregation --")

TestRunner:test("getAllTags aggregates from multiple chats", function()
    local mgr = ChatHistoryManager:new()

    mgr:saveGeneralChat(makeChatData({ id = "agg_1", tags = {"alpha", "beta"} }))
    mgr:saveGeneralChat(makeChatData({ id = "agg_2", tags = {"gamma", "beta"} }))

    local all_tags = mgr:getAllTags()
    -- Should contain alpha, beta, gamma (deduplicated)
    local tag_set = {}
    for _idx, tag in ipairs(all_tags) do
        tag_set[tag] = true
    end
    TestRunner:assertTrue(tag_set["alpha"], "Should contain alpha")
    TestRunner:assertTrue(tag_set["beta"], "Should contain beta")
    TestRunner:assertTrue(tag_set["gamma"], "Should contain gamma")
end)

TestRunner:test("getAllTags deduplicates across chats", function()
    local mgr = ChatHistoryManager:new()

    mgr:saveGeneralChat(makeChatData({ id = "dedup_1", tags = {"shared"} }))
    mgr:saveGeneralChat(makeChatData({ id = "dedup_2", tags = {"shared"} }))
    mgr:saveGeneralChat(makeChatData({ id = "dedup_3", tags = {"shared", "unique"} }))

    local all_tags = mgr:getAllTags()
    -- Count occurrences of "shared"
    local shared_count = 0
    for _idx, tag in ipairs(all_tags) do
        if tag == "shared" then shared_count = shared_count + 1 end
    end
    TestRunner:assertEqual(shared_count, 1, "shared tag should appear exactly once")
end)

-- ============================================================
-- Tests: the one walk over every place that holds chats
-- ============================================================

print("\n  -- Every Chat, Wherever It Is Kept --")

local ONE, TWO, AWAY = "/test/walk/one.epub", "/test/walk/two.epub", "/test/walk/away.epub"

-- Two books, a book whose file is away, the general and the library's chats
local function shelf()
    local mgr = ChatHistoryManager:new()
    for _idx, path in ipairs({ ONE, TWO, AWAY }) do registerMockFile(path) end
    mgr:saveGeneralChat(makeChatData({ id = "g1", timestamp = 30, domain = "history", tags = { "later" } }))
    mgr:saveGeneralChat(makeChatData({ id = "g0", timestamp = 90, messages = {} }))
    mgr:saveLibraryChat(makeChatData({ id = "l1", timestamp = 50, document_path = "__LIBRARY_CHATS__" }))
    mgr:saveChatToDocSettings(nil, makeChatData({ id = "a1", timestamp = 20, document_path = ONE, tags = { "later", "maps" } }))
    mgr:saveChatToDocSettings(nil, makeChatData({ id = "a2", timestamp = 60, document_path = ONE, domain = "history" }))
    mgr:saveChatToDocSettings(nil, makeChatData({ id = "b1", timestamp = 40, document_path = TWO }))
    mgr:saveChatToDocSettings(nil, makeChatData({ id = "x1", timestamp = 70, document_path = AWAY, tags = { "gone" } }))
    mgr:starChat(ONE, "a1")
    mgr:starChat(TWO, "b1")
    mock_file_paths[AWAY] = nil
    return mgr
end

local function ids(entries)
    local out = {}
    for _idx, entry in ipairs(entries) do out[#out + 1] = entry.chat.id .. "@" .. entry.document_path:match("[^/]+$") end
    return table.concat(out, " ")
end

TestRunner:test("every list of chats beyond one book goes through one walk: the general chats, the library's, the books whose file is here", function()
    local mgr = shelf()
    local places = mgr:chatPlaces()
    TestRunner:assertEqual(places[1] .. " " .. places[2] .. " " .. #places, "__GENERAL_CHATS__ __LIBRARY_CHATS__ 4")
    local all = function() return true end
    TestRunner:assertEqual(ids(mgr:findChats(all)),
        "a2@one.epub l1@__LIBRARY_CHATS__ b1@two.epub g1@__GENERAL_CHATS__ a1@one.epub",
        "the newest first; no chat without a message, none of a book that is away")
    TestRunner:assertEqual(ids(mgr:findChats(all, { ONE })), "a2@one.epub a1@one.epub", "one place alone")
    TestRunner:assertEqual(ids(mgr:findChats(function(chat, path) return path == TWO or chat.id == "l1" end)),
        "l1@__LIBRARY_CHATS__ b1@two.epub")
    local seen = 0
    mgr:eachChat(function() seen = seen + 1 return seen == 2 end)
    TestRunner:assertEqual(seen, 2, "true ends the walk, the places after this one included")
end)

TestRunner:test("the starred, a tag's, a domain's chats and the newest one are that walk's", function()
    local mgr = shelf()
    TestRunner:assertEqual(ids(mgr:getStarredChats()), "b1@two.epub a1@one.epub")
    TestRunner:assertEqual(ids(mgr:getChatsByTag("later")), "g1@__GENERAL_CHATS__ a1@one.epub")
    TestRunner:assertEqual(ids(mgr:getChatsByTag("gone")) .. ids(mgr:getChatsByTag(nil)), "")
    TestRunner:assertEqual(table.concat(mgr:getAllTags(), " "), "later maps")
    local counts = mgr:getTagChatCounts()
    TestRunner:assertEqual(counts.later .. "," .. counts.maps .. "," .. tostring(counts.gone), "2,1,nil")
    local domains = mgr:getChatsByDomain()
    TestRunner:assertEqual(ids(domains.history) .. " | " .. ids(domains.untagged),
        "a2@one.epub g1@__GENERAL_CHATS__ | l1@__LIBRARY_CHATS__ b1@two.epub a1@one.epub")
    local chat, path = mgr:getMostRecentChat()
    TestRunner:assertEqual(chat.id .. "@" .. path, "a2@" .. ONE)
end)

TestRunner:test("the last chat, by Continue Last Chat's choice: the one that was open last, or the one with the newest message; of one book its own (B1144)", function()
    local mgr = shelf()
    local function last(pick, book)
        local chat, path = mgr:lastChat({ continue_last_chat = pick }, book)
        return chat and chat.id .. "@" .. path:match("[^/]+$") or "none"
    end
    mgr:setLastOpenedChat(TWO, "b1")
    TestRunner:assertEqual(last(nil), "b1@two.epub", "as it comes")
    TestRunner:assertEqual(last("opened"), "b1@two.epub")
    TestRunner:assertEqual(last("saved"), "a2@one.epub")
    -- the open book's: what was open last is another book's, so its newest one
    TestRunner:assertEqual(last("opened", ONE), "a2@one.epub")
    TestRunner:assertEqual(last("saved", TWO), "b1@two.epub")
    -- an older one of this book was open last
    mgr:setLastOpenedChat(ONE, "a1")
    TestRunner:assertEqual(last("opened", ONE) .. " " .. last("opened"), "a1@one.epub a1@one.epub", "both tiles go on with the same one")
    TestRunner:assertEqual(last("saved", ONE), "a2@one.epub")
    TestRunner:assertEqual(last("opened", TWO), "b1@two.epub")
    -- it is gone since: the book has others, and the tile of the last chat of all says there is none
    mgr:deleteChat(ONE, "a1")
    mgr:setLastOpenedChat(ONE, "a1")
    TestRunner:assertEqual(last("opened", ONE), "a2@one.epub")
    TestRunner:assertEqual(last("opened"), "none")
    -- a book without a chat, and a general chat open last
    mgr:setLastOpenedChat("__GENERAL_CHATS__", "g1")
    TestRunner:assertEqual(last("opened"), "g1@__GENERAL_CHATS__")
    registerMockFile("/books/three.epub")
    TestRunner:assertEqual(last("opened", "/books/three.epub") .. " " .. last("saved", "/books/three.epub"), "none none")
end)

TestRunner:test("before a child process walks over the chats, a book whose chats lie elsewhere is read here: that writes", function()
    local mgr = shelf()
    local BookStore = require("koassistant.storage.book_store")
    local has, read, came = BookStore.hasChatsFile, BookStore.readChats, {}
    BookStore.hasChatsFile = function(path) return path == ONE end
    BookStore.readChats = function(path) came[#came + 1] = path return {} end
    mgr:settlePlaces({ ONE, TWO })
    BookStore.hasChatsFile, BookStore.readChats = has, read
    TestRunner:assertEqual(table.concat(came, " "), TWO)
end)

TestRunner:test("with no chat at all: empty lists, no newest one", function()
    local mgr = ChatHistoryManager:new()
    TestRunner:assertEqual(#mgr:chatPlaces(), 2)
    TestRunner:assertEqual(#mgr:getStarredChats() .. "," .. #mgr:getAllTags() .. "," .. #mgr:getChatsByDomain().untagged, "0,0,0")
    TestRunner:assertNil((mgr:getMostRecentChat()))
end)

-- ============================================================
-- Tests: Edge Cases
-- ============================================================

print("\n  -- Edge Cases --")

TestRunner:test("getChatById returns nil for non-existent chat", function()
    local mgr = ChatHistoryManager:new()
    local result = mgr:getGeneralChatById("does_not_exist")
    TestRunner:assertNil(result, "Should return nil for non-existent chat")
end)

TestRunner:test("addTagToChat on non-existent chat returns false", function()
    local mgr = ChatHistoryManager:new()
    local ok = mgr:addTagToChat("__GENERAL_CHATS__", "does_not_exist", "tag")
    TestRunner:assertFalse(ok, "Should return false for non-existent chat")
end)

TestRunner:test("renameChat on non-existent chat returns false", function()
    local mgr = ChatHistoryManager:new()
    local ok = mgr:renameChat("__GENERAL_CHATS__", "does_not_exist", "new name")
    TestRunner:assertFalse(ok, "Should return false for non-existent chat")
end)

TestRunner:test("multiple tags added in sequence", function()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({ id = "multi_tag_1", tags = {} })
    mgr:saveGeneralChat(chat)

    mgr:addTagToChat("__GENERAL_CHATS__", "multi_tag_1", "first")
    mgr:addTagToChat("__GENERAL_CHATS__", "multi_tag_1", "second")
    mgr:addTagToChat("__GENERAL_CHATS__", "multi_tag_1", "third")

    local loaded = mgr:getGeneralChatById("multi_tag_1")
    TestRunner:assertTableLength(loaded.tags, 3, "Should have 3 tags")
    TestRunner:assertEqual(loaded.tags[1], "first", "Order preserved: first")
    TestRunner:assertEqual(loaded.tags[2], "second", "Order preserved: second")
    TestRunner:assertEqual(loaded.tags[3], "third", "Order preserved: third")
end)

TestRunner:test("removeTagFromChat on chat with no tags succeeds", function()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({ id = "no_tags_1" })
    chat.tags = nil  -- Explicitly no tags field
    mgr:saveGeneralChat(chat)

    local ok = mgr:removeTagFromChat("__GENERAL_CHATS__", "no_tags_1", "nonexistent")
    TestRunner:assertTrue(ok, "Removing from chat with no tags should succeed")
end)

-- ============================================================
-- Control state capture + persistence (controls parity §8c)
-- ============================================================

TestRunner:test("captureControlState: nil for a bare chat config", function()
    local cs = ChatHistoryManager.captureControlState({ features = {} })
    TestRunner:assertTrue(cs == nil, "Bare config should capture no control state")
end)

TestRunner:test("captureControlState: captures picks and baked flags", function()
    local cs = ChatHistoryManager.captureControlState({
        enable_web_search = false,
        features = {
            _session_quick_answer = true,
            _session_reasoning = { force = "off" },
            _session_model = { provider = "openai", model = "gpt-test" },
            _tools_active = false,
        },
    })
    TestRunner:assertTrue(cs ~= nil, "Should capture state")
    TestRunner:assertTrue(cs.quick_answer == true, "quick_answer captured")
    TestRunner:assertTrue(cs.reasoning and cs.reasoning.force == "off", "reasoning captured")
    TestRunner:assertTrue(cs.model and cs.model.provider == "openai"
        and cs.model.model == "gpt-test", "model captured")
    TestRunner:assertTrue(cs.web_search == false, "baked web flag captured")
    TestRunner:assertTrue(cs.tools == false, "baked tools flag captured")
end)

-- Web and Text of a chat that Quick holds off are kept as the chat has them, so
-- that Quick turned off after it is opened again brings them back; and one the
-- reader set against the preset stays theirs (B1052)
TestRunner:test("captureControlState: a quick chat keeps its own Web and Text", function()
    local capture = ChatHistoryManager.captureControlState
    local cs = capture({ enable_web_search = false, features = { _session_quick_answer = true,
        _tools_active = false, _before_quick = { web = true, tools = true } } })
    TestRunner:assertTrue(cs.web_search == true and cs.tools == true, "begun quick: its own values")
    TestRunner:assertTrue(cs.web_pinned == nil and cs.tools_pinned == nil, "nothing of the reader's against Quick")
    cs = capture({ enable_web_search = false, features = { _session_quick_answer = true,
        _tools_active = false, _quick_reply_orig = { enable_web_search = true, tools_active = false } } })
    TestRunner:assertTrue(cs.web_search == true and cs.tools == false, "after a quick reply")
    cs = capture({ enable_web_search = true, features = { _session_quick_answer = true,
        _session_web_touched = true, _tools_active = false } })
    TestRunner:assertTrue(cs.web_search == true and cs.web_pinned == true, "turned on in the input window, Quick on")
    TestRunner:assertTrue(cs.tools == false and cs.tools_pinned == nil, "the other button is not")
    cs = capture({ enable_web_search = false, features = { _session_quick_answer = true,
        _tools_active = true, _quick_reply_orig = { enable_web_search = false, tools_active = false } } })
    TestRunner:assertTrue(cs.tools == true and cs.tools_pinned == true, "turned on in the Reply box, Quick on")
    -- (not quick: what the chat runs with, as ever)
    cs = capture({ enable_web_search = true, features = { _session_web_touched = true, _tools_active = false } })
    TestRunner:assertTrue(cs.web_search == true and cs.web_pinned == nil and cs.tools == false, "a chat that is not quick")
    -- (a chat that follows the reader's setting goes on following it)
    cs = capture({ enable_web_search = false, features = { _session_quick_answer = true,
        _quick_reply_orig = {} } })
    TestRunner:assertTrue(cs.quick_answer == true and cs.web_search == nil, "following stays following")
end)

TestRunner:test("restorePins: a reopened chat has its own pins and nobody else's", function()
    local QuickPreset = require("koassistant.request.quick_preset")
    local f = { _session_web_touched = true, _session_tools_touched = true }
    QuickPreset.restorePins(f, nil, true)
    TestRunner:assertTrue(f._session_web_touched == nil and f._session_tools_touched == true, "its own")
    QuickPreset.restorePins(f, nil, nil)
    TestRunner:assertTrue(f._session_tools_touched == nil, "none")
end)

TestRunner:test("captureControlState: follow-sentinels do not capture as overrides", function()
    local cs = ChatHistoryManager.captureControlState({
        features = {
            _session_reasoning = { follow = true },
            _session_model = { follow = true },
        },
    })
    TestRunner:assertTrue(cs == nil,
        "Follow-sentinels alone should capture nothing (back-to-settings)")
end)

TestRunner:test("control_state roundtrips through general chat save", function()
    resetStorage()
    local mgr = ChatHistoryManager:new()
    local chat = makeChatData({ id = "cs_roundtrip_1" })
    chat.control_state = {
        quick_answer = true,
        model = { provider = "gemini", model = "gemini-test" },
        web_search = false,
    }
    mgr:saveGeneralChat(chat)

    local loaded = mgr:getChatById("__GENERAL_CHATS__", "cs_roundtrip_1")
    TestRunner:assertTrue(loaded ~= nil, "Chat should load")
    local cs = loaded.control_state
    TestRunner:assertTrue(cs ~= nil, "control_state should survive the roundtrip")
    TestRunner:assertTrue(cs.quick_answer == true, "quick_answer survives")
    TestRunner:assertTrue(cs.model and cs.model.provider == "gemini", "model survives")
    TestRunner:assertTrue(cs.web_search == false, "web_search false survives")
end)

TestRunner:test("all chats of a store deleted: the sync between devices hears of it, as of one", function()
    resetStorage()
    local BookSync = require("koassistant.storage.book_sync")
    local touched, heard = BookSync.touched, {}
    local mgr = ChatHistoryManager:new()
    mgr:saveGeneralChat(makeChatData({ id = "gone_1" }))
    mgr:saveLibraryChat(makeChatData({ id = "gone_2", document_path = "__LIBRARY_CHATS__" }))
    BookSync.touched = function(path, kind) heard[#heard + 1] = path .. " " .. kind end
    TestRunner:assertEqual(mgr:deleteAllChatsForDocument("__GENERAL_CHATS__"), 1, "general")
    TestRunner:assertEqual(mgr:deleteAllChatsForDocument("__LIBRARY_CHATS__"), 1, "library")
    TestRunner:assertEqual(mgr:deleteAllChatsForDocument("__GENERAL_CHATS__"), 0, "none left")
    BookSync.touched = touched
    TestRunner:assertEqual(table.concat(heard, ", "), "__GENERAL_CHATS__ chats, __LIBRARY_CHATS__ chats", "heard")
end)

os.rename = real_rename -- luacheck: ignore 122

-- ============================================================
-- Summary
-- ============================================================

print(string.format("\n  Chat Persistence: %d passed, %d failed",
    TestRunner.passed, TestRunner.failed))

return TestRunner.failed == 0
