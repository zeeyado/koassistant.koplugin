--[[
"Up to your position" at the beginning of a book, in KOReader's own engine (B1000).

The engine answers a range from a place to itself with one letter, so the book up to its first
page was that letter; and a page that is a picture is a page with a place and no text. The unit
suite's stand-in answers the same way (tests/unit/test_nothing_read_yet.lua); this scenario holds
it to the engine with small books made here: one that opens with its text, one behind a cover
picture, one behind two pictures, and one of pictures alone.

Checked, from each of a book's first pages: the text a run up to the reader's place is given, and
which of the question's two wordings goes with an empty one: nothing read yet, or a file that
holds no text.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local ContextExtractor = require("koassistant.request.context_extractor")
local UIManager = S.UIManager

local PICTURE = '<div><svg xmlns="http://www.w3.org/2000/svg" width="560" height="740" viewBox="0 0 560 740">'
    .. '<rect x="10" y="10" width="540" height="720" fill="#888888"/></svg></div>'
local function chapter(n)
    local parts = { "<h2>Chapter " .. n .. "</h2>" }
    for i = 1, 12 do
        parts[#parts + 1] = "<p>Ilse Marrow put the toll ledger on the table and looked at the lamp for a long moment. "
            .. "The road below the ferry had flooded again, and nobody in the house wanted to say so first. This is line "
            .. i .. " of chapter " .. n .. ".</p>"
    end
    return table.concat(parts, "\n")
end

-- What a run "up to your position" is given on a page, and what the question before it would say
local function run(ui, page)
    ui.rolling:onGotoPage(page)
    S.settle()
    UIManager:forceRePaint()
    local data = ContextExtractor:new(ui, { enable_book_text_extraction = true })
        :extractForAction({ use_book_text = true, prompt = "{book_text_section}" })
    return (tostring(data.book_text or ""):gsub("%s+", "")), not data.book_text_extraction_empty and "no question"
        or data.extraction_empty_at_start and "nothing read yet" or "no text in the file"
end

for _i, book in ipairs({
    { "opens_with_text", "a book that opens with its text", 0, { chapter(1), chapter(2) } },
    { "cover", "a book behind a cover picture", 1, { PICTURE, chapter(1), chapter(2) } },
    { "two_pictures", "a book behind two pictures", 2, { PICTURE, PICTURE, chapter(1), chapter(2) } },
    { "pictures", "a book of pictures alone", nil, { PICTURE, PICTURE, PICTURE, PICTURE } },
}) do
    local id, what, pictures, files = book[1], book[2], book[3], book[4]
    local ui = S.open(S.makeEpub(S.BOOKS .. "/Beginnings " .. id, id, "The Ferry Ledger " .. id, files))
    local total = ui.document.info.number_of_pages
    S.note(what .. ": " .. total .. " pages")
    if pictures then
        for page = 1, pictures + 1 do
            local text, question = run(ui, page)
            S.check(text == "" and question == "nothing read yet", what .. ", page " .. page
                .. ": nothing read yet (" .. question .. ", " .. #text .. " letters)")
        end
        local text, question = run(ui, pictures + 2)
        S.check(text:find("^Chapter1IlseMarrow") and #text > 500 and question == "no question",
            what .. ", page " .. (pictures + 2) .. ": the page before it (" .. #text .. " letters)")
    else
        for _j, page in ipairs({ 1, total }) do
            local text, question = run(ui, page)
            S.check(text == "" and question == "no text in the file", what .. ", page " .. page
                .. ": the file holds no text (" .. question .. ", " .. #text .. " letters)")
        end
    end
    S.close()
end

S.finish()
