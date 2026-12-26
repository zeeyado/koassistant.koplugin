--[[
Who of the entries that have one name is likelier meant at the reader's place
(B1049). The card of a shared name shows them all, and a lookup asks which
one; this decides who stands first there.

The sign is a name that only one of them has: a book calls its people by their
other names too, and whom it has called by one of theirs on the last pages is
the one a shared name there means. Measured on the X-Rays of ten books, two
people at a time (docs/xray_panel_plan.md, section 8): the right one stands
first at about three places in four, at more where the two are never on one
page, at little more than half where they always are. Good enough to put
somebody first, not to leave anybody out.
]]

local XrayParser = require("koassistant.xray.xray_parser")

local XrayWho = {}

-- So many pages back a name still says who is around
XrayWho.NEAR = 10

--- The order the holders of one name stand in. Pure.
--- First whoever the book has called by a name of their own on the last pages,
--- the latest first. Then those it calls by no name of their own (where one of
--- them is meant nothing else can say so), then the ones last named long ago.
--- Who cannot be told apart keep their order.
--- @param n number how many there are
--- @param last table { [i] = the last page, up to this one, on which the book
---   calls the i-th by a name only they have }; nil for one it never does
--- @param here number the page
--- @return table the holders' numbers, the likeliest first
function XrayWho.order(n, last, here)
    local rank, out = {}, {}
    for i = 1, n do
        local back = last[i] and here - last[i]
        rank[i] = not back and XrayWho.NEAR + 1 or back <= XrayWho.NEAR and back or back + 1
        out[i] = i
    end
    table.sort(out, function(a, b)
        if rank[a] ~= rank[b] then return rank[a] < rank[b] end
        return a < b
    end)
    return out
end

--- What only one of the holders is called, as the book's text is searched for
--- it: the names two of them have are left out, and inside a longer name (the
--- shared one, or another entry's) a name says nothing.
--- @param data table the parsed X-Ray
--- @param items table the holders' entries, or names on its carried list
--- @return table { [i] = { set, handles } }, false for one with no such name
function XrayWho.ownNames(data, items)
    local sets, times = {}, {}
    for i, item in ipairs(items) do
        sets[i] = XrayParser.matchTermSet(item) or false
        for _idx, form in ipairs(sets[i] and sets[i].all or {}) do times[form] = (times[form] or 0) + 1 end
    end
    local out = {}
    for i, item in ipairs(items) do
        local own, longer = {}, {}
        for _idx, form in ipairs(sets[i] and sets[i].all or {}) do
            if times[form] == 1 then own[#own + 1] = form end
        end
        if #own > 0 then
            for form, n in pairs(times) do
                for _idx, name in ipairs(n > 1 and own or {}) do
                    if XrayParser.handleContainsWord(form, name) then
                        longer[#longer + 1] = form
                        break
                    end
                end
            end
            for _idx, form in ipairs(XrayParser.containingMatchHandles(data, item) or {}) do
                longer[#longer + 1] = form
            end
        end
        out[i] = #own > 0 and { set = { all = own, caps = sets[i].caps }, handles = longer }
    end
    return out
end

--- Whether the holders of a name are one thing that the X-Ray lists in more
--- than one category, under the same main name (a concept that is a term too).
--- Nobody has to say which of them is meant. Pure.
--- @param rows table sorted's
function XrayWho.oneThing(rows)
    local name, seen = nil, {}
    for _idx, r in ipairs(rows) do
        local main = r.name or r.stub and r.stub.name or XrayParser.getItemName(r.item, r.category_key)
        main = XrayParser.matchNormalize(tostring(main))
        if seen[r.category_key] or (name and main ~= name) then return false end
        name, seen[r.category_key] = main, true
    end
    return #rows > 1
end

--- The holders of one name, the one the page likelier means first. As they
--- came where the text says nothing: a book that is not open, one thing listed
--- twice.
--- What the text says comes from the book's name index, or from the last pages
--- themselves while the index does not have these names (not in a PDF: its
--- pages take too long to read under a tap).
--- @param ui table|nil the reader's
--- @param file string the book the name stands in
--- @param data table the parsed X-Ray the holders are from
--- @param rows table rows of XrayParser.searchAll and searchLedger, or hits
---   (XrayCard.memberHit): the entry in `item`, or a carried one in `stub`,
---   and its category_key
--- @return table the same rows
function XrayWho.sorted(ui, file, data, rows)
    local doc = ui and ui.document
    local XrayIndex = require("koassistant.xray.xray_index")
    if #rows < 2 or not (doc and doc.file == file and XrayIndex.supported(doc)) or XrayWho.oneThing(rows) then
        return rows
    end
    local page = require("koassistant.request.context_extractor").currentPage(ui)
    if not page then return rows end
    -- (two pages side by side: up to the end of what is on the screen)
    page = page + math.max(1, doc.getVisiblePageCount and doc:getVisiblePageCount() or 1) - 1

    local items = {}
    for i, r in ipairs(rows) do items[i] = r.stub or r.item end
    local names = XrayWho.ownNames(data, items)
    local forms, seen = {}, {}
    local function want(list)
        for _idx, form in ipairs(list) do
            if not seen[form] then
                seen[form] = true
                forms[#forms + 1] = form
            end
        end
    end
    for _idx, own in ipairs(names) do
        if own then
            want(own.set.all)
            want(own.handles)
        end
    end
    if #forms == 0 then return rows end
    local layout = XrayIndex.layout(file, XrayIndex.stamp(ui))
    if not layout or #XrayIndex.missing(layout, forms) > 0 then
        if XrayWho.NEAR >= XrayIndex.pagesInProcess(doc) then return rows end
        layout = { forms = XrayIndex.scan(doc, forms, page - XrayWho.NEAR, page) }
    end
    local last, out = {}, {}
    for i, own in ipairs(names) do
        last[i] = own and XrayIndex.prevPage(layout, own.set, own.handles, page + 1) or nil
    end
    for i, n in ipairs(XrayWho.order(#rows, last, page)) do out[i] = rows[n] end
    return out
end

return XrayWho
