--[[
The AI's search of a book that is typeset as books are (B1075, B1076), in KOReader's own engine.

A model types plain words: a straight apostrophe, a plain hyphen, "Mr. Marrow". A book prints a
curly apostrophe, a hyphen that does not break, soft hyphens inside words, Arabic with its vowel
marks; and the search goes sentence by sentence, where every full stop used to end one. Each query
here is typed as a model types it and has one place in the book, both ways the search works: page
by page (a short range), and through KOReader's own document search (a long one, KOReader's
engine asked for the pages first).

Checked, each way:
- every such query finds its sentence, and the sentence is the book's, whole;
- a quotation that runs over two sentences is found as the two sentences;
- a full stop that does end a sentence still ends it: no hit holds the sentence after it.
]]
local S = dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/boot.lua")
local BookTools = require("koassistant.tools.book_tools")

-- What the book prints, and what is typed for it. `finds` = the sentences the hit is to be;
-- none = the printed sentence itself.
local LINES = {
    { "Then Mr. Marrow walked in from the cold.", { "Mr. Marrow", "Mr Marrow", "mr. marrow walked in" } },
    { "Long after that Mrs.\194\160Reddick laughed at the ferryman.", { "Mrs. Reddick", "Mrs. Reddick laughed" } },
    { "The doctor had come over from St. Brannock by boat.", { "St. Brannock" } },
    { "The road ends at 3.5 miles, where the chapel is.", { "3.5 miles" } },
    { "A certain J. R. Tolland wrote it down.", { "J. R. Tolland", "Tolland" } },
    { "The U.S. Navy had asked for the charts.", { "U.S. Navy" } },
    -- (an abbreviation no list of ours has)
    { "Nobody had told Comm. Harker about the tide.", { "Comm. Harker" } },
    { "She waited for the man ... who had promised a lantern.", { "man ... who had promised" } },
    { "They stood at Tam\226\128\153s gate until dusk.", { "Tam's gate", "Tam's" } },
    { "Ilse didn\226\128\153t knock a second time.", { "didn't knock", "didn't" } },
    { "The boat was O\226\128\153Dowd\226\128\153s and nobody else\226\128\153s.", { "O'Dowd", "O'Dowd's" } },
    { "L\226\128\153homme au chapeau \195\169tait assis pr\195\168s de l\226\128\153\195\169cluse.",
        { "l'homme au chapeau", "l'\195\169cluse", "\195\169tait assis" } },
    { "It was a well\226\128\145known ferry in those days.", { "well-known ferry", "well-known" } },
    { "The tide\226\128\144mill had been silent for years.", { "tide-mill" } },
    { "It was an in\194\173ter\194\173est\194\173ing proposal, he said.", { "interesting proposal", "interesting" } },
    { "Nobody came down the lane.", { "Nobody came down the lane. The lamp went out at nine." },
        "Nobody came down the lane. The lamp went out at nine." },
    { "The lamp went out at nine.", { "lamp went out" } },
    { "\216\176\217\142\217\135\217\142\216\168\217\142 \217\133\217\143\216\173\217\142\217\133\217\145\217\142\216\175\217\140"
        .. " \216\165\217\144\217\132\217\142\217\137 \216\167\217\132\217\146\217\133\217\142\216\175\217\144\217\138\217\134\217\142\216\169\217\144.",
        { "\217\133\216\173\217\133\216\175", "\216\167\217\132\217\133\216\175\217\138\217\134\216\169" } },
}
local FILL = {
    "The river rose in the night and fell again before the bakers were up.",
    "Somebody had left a basket of apples on the wall.",
    "On the far side the bells were ringing for no reason anyone could name.",
}

local parts, chapters, n = {}, {}, 0
for i, line in ipairs(LINES) do
    -- (the two sentences of the quotation stand side by side, as the book has them)
    local pair = LINES[i + 1] and line[3]
    if not (i > 1 and LINES[i - 1][3]) then
        local around = {}
        for _f = 1, 3 do n = n + 1; around[#around + 1] = FILL[n % #FILL + 1] end
        parts[#parts + 1] = "<p>" .. around[1] .. " " .. line[1] .. (pair and (" " .. LINES[i + 1][1]) or "")
            .. " " .. around[2] .. " " .. around[3] .. "</p>"
    end
    if i % 6 == 0 or i == #LINES then
        chapters[#chapters + 1] = "<h2>Chapter " .. (#chapters + 1) .. "</h2>" .. table.concat(parts, "\n")
        parts = {}
    end
end
local ui = S.open(S.makeEpub(S.BOOKS .. "/The Tollhouse", "the_tollhouse", "The Tollhouse", chapters))
local total = ui.document.info.number_of_pages
S.note(total .. " pages; a search by the engine: " .. tostring(type(ui.document.findAllText) == "function"))

local function plain(text) return (text:gsub("\194\173", ""):gsub("\194\160", " ")) end
for _w, way in ipairs({ { "page by page", 400 }, { "through KOReader's own search", 0 } }) do
    local tools = BookTools:new(ui, { enable_book_text_extraction = true, reading_scope = "full", scan_pages = way[2] })
    S.check(tools:useNativeSearch(total) == (way[2] == 0), way[1] .. ": this is the way taken")
    local asked, missed, wrong = 0, {}, {}
    for _i, line in ipairs(LINES) do
        for _q, query in ipairs(line[2]) do
            asked = asked + 1
            local block = tools:searchBook({ query = query }).queries[1]
            local want, hit = plain(line[3] or line[1]), nil
            for _h, result in ipairs(block.results) do
                if plain(result.snippet) == want then hit = result end
            end
            if #block.results == 0 then
                missed[#missed + 1] = query
            elseif not hit then
                wrong[#wrong + 1] = query .. " -> " .. block.results[1].snippet
            end
        end
    end
    S.check(#missed == 0, way[1] .. ": each of " .. asked .. " typed queries finds something"
        .. (#missed > 0 and (" (nothing for " .. #missed .. ": " .. table.concat(missed, " | ") .. ")") or ""))
    S.check(#wrong == 0, way[1] .. ": and what it finds is that sentence, whole"
        .. (#wrong > 0 and (" (not " .. #wrong .. ": " .. table.concat(wrong, " | ") .. ")") or ""))
end

S.closeAll()
S.finish()
