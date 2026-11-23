--[[--
HTTP layer for calibre's content-server sync endpoints.

calibre already stores a per-user, per-device reading position and serves it
over two endpoints, so syncing against it needs no server of its own:

    GET  /book-get-last-read-position/{library_id}/{book_id}-{fmt}
    POST /book-set-last-read-position/{library_id}/{book_id}/{fmt}

**A POST with an empty `cfi` deletes the row rather than storing it.** That is
not a quirk of the endpoint but of the layer beneath it --
`save_last_read_position_to_cursor` in `calibre/db/backend.py` reads:

    if cfi:   INSERT OR REPLACE INTO last_read_positions(...)
    else:     DELETE FROM last_read_positions WHERE book=? AND format=? ...

Verified against calibre 9.14 on 2026-11-23: a POST carrying `"cfi": null`
returns 200 and leaves the stored position empty. So this module never sends
an empty one.

Rows are keyed by device, and the GET returns every device's row for the book,
so writing from KOReader cannot overwrite what the browser's reader stored.

@module calibresync.CalibreApi
]]

local http = require("socket.http")
local ltn12 = require("ltn12")
local socket = require("socket")
local socketutil = require("socketutil")
local JSON = require("json")
local logger = require("logger")

local CalibreApi = {}

-- KOReader's position is an xpointer or a page number, not an EPUB CFI, and
-- calibre will not parse it as one. Labelling it says so plainly rather than
-- leaving something CFI-shaped in a CFI column for the next reader of this
-- database to puzzle over.
CalibreApi.CFI_PREFIX = "koreader:"

local function request(opts)
    local sink = {}
    socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT)
    local code, headers, status = socket.skip(1, http.request({
        url = opts.url,
        method = opts.method or "GET",
        headers = opts.headers,
        source = opts.body and ltn12.source.string(opts.body) or nil,
        sink = ltn12.sink.table(sink),
        user = opts.username,
        password = opts.password,
    }))
    socketutil:reset_timeout()
    return code, table.concat(sink), headers, status
end

local function json_decode(body)
    if not body or body == "" then return nil end
    local ok, decoded = pcall(JSON.decode, body)
    if not ok then
        logger.warn("calibresync: could not decode response:", body:sub(1, 200))
        return nil
    end
    return decoded
end

--- Check the credentials and that the library exists.
-- Returns ok, err.
function CalibreApi:checkServer(server, username, password)
    local code, body = request({
        url = server .. "/ajax/library-info",
        username = username,
        password = password,
    })
    if code == 401 then return false, "authentication failed" end
    if code ~= 200 then return false, "server returned " .. tostring(code) end
    local info = json_decode(body)
    if not info or not info.library_map then return false, "unexpected reply" end
    return true, nil, info.default_library, info.library_map
end

--- Find a book id by title and author.
-- calibre's search is the only way back from a downloaded file to the id the
-- sync endpoints need. The result is cached per document by the caller, so
-- this runs once per book rather than once per open.
-- Returns book_id, fmt or nil, err.
function CalibreApi:findBook(server, username, password, library_id, title, author)
    if not title or title == "" then return nil, "no title to search for" end
    -- doc_props.authors holds every author, newline separated. Pasting all of
    -- them into one author: term matches nothing, so only the first is used
    -- to narrow the search, and a title-only search is the fallback.
    local first_author = author and author:match("^[^\n]*") or nil
    local escape = require("socket.url").escape
    local queries = { 'title:"=' .. title .. '"' }
    if first_author and first_author ~= "" then
        table.insert(queries, 1, 'title:"=' .. title .. '" and author:"' .. first_author .. '"')
    end

    local ids
    for _, query in ipairs(queries) do
        local url = server .. "/ajax/search/" .. library_id
            .. "?query=" .. escape(query) .. "&num=5"
        local code, body = request({ url = url, username = username, password = password })
        if code ~= 200 then return nil, "search returned " .. tostring(code) end
        local res = json_decode(body)
        if res and res.book_ids and #res.book_ids > 0 then
            ids = res.book_ids
            break
        end
    end
    if not ids then return nil, "no match in the library" end
    -- An exact-title search can still match more than one edition. Taking the
    -- first is a guess, so it is recorded as one: the caller shows which book
    -- it bound to and lets it be cleared.
    local book_id = ids[1]
    local mcode, mbody = request({
        url = server .. "/ajax/book/" .. book_id .. "/" .. library_id,
        username = username, password = password,
    })
    if mcode ~= 200 then return nil, "metadata returned " .. tostring(mcode) end
    local meta = json_decode(mbody)
    local fmt = meta and meta.formats and meta.formats[1]
    if not fmt then return nil, "book has no format on the server" end
    return book_id, fmt, (#ids > 1)
end

--- Read every stored position for a book.
-- Returns a list of {device, cfi, pos_frac, epoch}, newest first, or nil.
function CalibreApi:getPositions(server, username, password, library_id, book_id, fmt)
    local url = server .. "/book-get-last-read-position/" .. library_id
        .. "/" .. book_id .. "-" .. fmt
    local code, body = request({ url = url, username = username, password = password })
    if code ~= 200 then return nil, "server returned " .. tostring(code) end
    local res = json_decode(body)
    if not res then return nil, "unexpected reply" end
    local list = res[book_id .. ":" .. fmt] or res[tostring(book_id) .. ":" .. fmt]
    if type(list) ~= "table" then return {} end
    table.sort(list, function(a, b) return (a.epoch or 0) > (b.epoch or 0) end)
    return list
end

--- Store this device's position.
-- `progress` is KOReader's own xpointer or page, carried in the cfi column
-- behind CFI_PREFIX; `percentage` is 0..1 and is the part calibre's own
-- reader can use.
function CalibreApi:putPosition(server, username, password, library_id, book_id, fmt,
                                device, progress, percentage)
    if not progress or progress == "" then
        -- Sending an empty cfi would delete the row, which is not what a
        -- caller that has nothing to report meant.
        return false, "refusing to send an empty position"
    end
    local payload = JSON.encode({
        device = device,
        cfi = CalibreApi.CFI_PREFIX .. tostring(progress),
        pos_frac = percentage or 0,
    })
    local url = server .. "/book-set-last-read-position/" .. library_id
        .. "/" .. book_id .. "/" .. fmt
    local code = request({
        url = url,
        method = "POST",
        headers = { ["Content-Type"] = "application/json",
                    ["Content-Length"] = tostring(#payload) },
        body = payload,
        username = username,
        password = password,
    })
    if code ~= 200 then return false, "server returned " .. tostring(code) end
    return true
end

return CalibreApi
