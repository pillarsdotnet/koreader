--[[--
Sync reading position against a calibre content server.

calibre already keeps a per-user, per-device last-read position and serves it
over HTTP, so this needs no sync server of its own and no second account: the
credentials are the ones the OPDS catalogue already uses.

Why not kosync against calibre? Because it cannot work. KOReader's kosync
client hashes before sending -- `md5(password)` is the credential on the wire
-- so a kosync endpoint inside calibre could never check it against calibre's
own stored password hashes, and would need a second credential store anyway.
Talking calibre's own protocol instead means one account, one service.

What this does and does not give you, measured against calibre 9.14:

  * `pos_frac` is a 0..1 fraction and is exactly KOReader's percentage, so
    percentage round-trips in both directions.
  * KOReader's precise position is an xpointer, not an EPUB CFI, and there is
    no column for it. It travels in the `cfi` column behind a `koreader:`
    label, so KOReader restores itself exactly while nothing else mistakes it
    for a CFI.
  * calibre's own web reader stores its position under its own device id, and
    rows are per-device, so neither overwrites the other. Whether that reader
    offers to jump to a percentage it cannot resolve a CFI for was not
    established; if it misbehaves, the labelled rows are easy to spot and
    delete.

@module calibresync
]]

local DataStorage = require("datastorage")
local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local LuaSettings = require("luasettings")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local CalibreApi = require("CalibreApi")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local CalibreSync = WidgetContainer:extend{
    name = "calibresync",
    is_doc_only = true,
    settings_file = DataStorage:getSettingsDir() .. "/calibresync.lua",
    settings = nil,
    -- Resolved per document and cached in its sidecar, so the library search
    -- runs once per book rather than once per open.
    book_id = nil,
    book_fmt = nil,
}

function CalibreSync:init()
    self.settings = LuaSettings:open(self.settings_file)
    self.ui.menu:registerToMainMenu(self)
end

function CalibreSync:isConfigured()
    return self.settings:readSetting("server") ~= nil
        and self.settings:readSetting("username") ~= nil
end

function CalibreSync:deviceName()
    return "KOReader on " .. (Device.model or "unknown")
end

-- ------------------------------------------------------------------ binding

--- Find this document in the library, remembering the answer.
-- The binding lives in the document's own sidecar rather than in the plugin's
-- settings, so moving or deleting the book takes its binding with it.
function CalibreSync:resolveBook(interactive)
    local cached = self.ui.doc_settings:readSetting("calibre_sync_book")
    if cached and cached.id and cached.fmt then
        self.book_id, self.book_fmt = cached.id, cached.fmt
        return true
    end
    local props = self.ui.doc_props or {}
    local title = props.display_title or props.title
    local author = props.authors
    local id, fmt, ambiguous = CalibreApi:findBook(
        self.settings:readSetting("server"),
        self.settings:readSetting("username"),
        self.settings:readSetting("password"),
        self.settings:readSetting("library") or "library",
        title, author)
    if not id then
        if interactive then
            UIManager:show(InfoMessage:new{
                text = T(_("Could not find this book in the calibre library:\n%1"), fmt or "?"),
            })
        end
        return false
    end
    self.book_id, self.book_fmt = id, fmt
    self.ui.doc_settings:saveSetting("calibre_sync_book", { id = id, fmt = fmt })
    if interactive then
        UIManager:show(InfoMessage:new{
            text = ambiguous
                and T(_("Bound to calibre book %1 (%2).\nMore than one edition matched; clear the binding if this is the wrong one."), id, fmt)
                or T(_("Bound to calibre book %1 (%2)."), id, fmt),
        })
    end
    return true
end

function CalibreSync:clearBinding()
    self.ui.doc_settings:saveSetting("calibre_sync_book", nil)
    self.book_id, self.book_fmt = nil, nil
    UIManager:show(InfoMessage:new{ text = _("Cleared this book's calibre binding.") })
end

-- ------------------------------------------------------------------ progress

function CalibreSync:getLastPercent()
    if self.ui.document.info.has_pages then
        return self.ui.paging:getLastPercent()
    end
    return self.ui.rolling:getLastPercent()
end

function CalibreSync:getLastProgress()
    if self.ui.document.info.has_pages then
        return self.ui.paging:getLastProgress()
    end
    return self.ui.rolling:getLastProgress()
end

function CalibreSync:push(interactive)
    if not self:isConfigured() or not self:resolveBook(interactive) then return end
    local ok, err = CalibreApi:putPosition(
        self.settings:readSetting("server"),
        self.settings:readSetting("username"),
        self.settings:readSetting("password"),
        self.settings:readSetting("library") or "library",
        self.book_id, self.book_fmt,
        self:deviceName(), self:getLastProgress(), self:getLastPercent())
    if interactive then
        UIManager:show(InfoMessage:new{
            text = ok and _("Pushed this position to calibre.")
                or T(_("Could not push: %1"), err or "unknown error"),
        })
    elseif not ok then
        logger.warn("calibresync: push failed:", err)
    end
end

--- Take the newest position from any device, if it is ahead of this one.
function CalibreSync:pull(interactive)
    if not self:isConfigured() or not self:resolveBook(interactive) then return end
    local list, err = CalibreApi:getPositions(
        self.settings:readSetting("server"),
        self.settings:readSetting("username"),
        self.settings:readSetting("password"),
        self.settings:readSetting("library") or "library",
        self.book_id, self.book_fmt)
    if not list then
        if interactive then
            UIManager:show(InfoMessage:new{ text = T(_("Could not read from calibre: %1"), err or "?") })
        end
        return
    end
    if #list == 0 then
        if interactive then
            UIManager:show(InfoMessage:new{ text = _("calibre has no stored position for this book.") })
        end
        return
    end
    local newest = list[1]
    local here = self:getLastPercent() or 0
    local there = newest.pos_frac or 0
    -- A position from this same device is this device's own last write; there
    -- is nothing to restore from it.
    if newest.device == self:deviceName() and not interactive then return end
    if there <= here + 0.0001 then
        if interactive then
            UIManager:show(InfoMessage:new{ text = _("calibre is not ahead of this device.") })
        end
        return
    end
    local prefix = CalibreApi.CFI_PREFIX
    local exact = newest.cfi and newest.cfi:sub(1, #prefix) == prefix
        and newest.cfi:sub(#prefix + 1) or nil
    local function apply()
        if exact then
            self.ui:handleEvent(require("ui/event"):new("GotoXPointer", exact))
        else
            -- Only a percentage came back -- from calibre's own reader, whose
            -- CFI this device cannot resolve. Percentage is the common ground.
            --
            -- GotoPercent takes 0..100 (its key bindings pass 11, 22, 33),
            -- while calibre's pos_frac and KOReader's getLastPercent are both
            -- 0..1. Getting that wrong lands every jump on page one, silently.
            self.ui:handleEvent(require("ui/event"):new("GotoPercent", there * 100))
        end
    end
    UIManager:show(require("ui/widget/confirmbox"):new{
        text = T(_("calibre has a newer position for this book:\n%1%% on %2.\n\nJump to it?"),
                 math.floor(there * 100 + 0.5), newest.device or _("another device")),
        ok_text = _("Jump"),
        ok_callback = apply,
    })
end

-- ------------------------------------------------------------------ events

function CalibreSync:onReaderReady()
    if self.settings:isTrue("auto_sync") then
        UIManager:nextTick(function()
            NetworkMgr:runWhenOnline(function() self:pull(false) end)
        end)
    end
end

function CalibreSync:onCloseDocument()
    if self.settings:isTrue("auto_sync") then self:push(false) end
end

function CalibreSync:onSuspend()
    if self.settings:isTrue("auto_sync") then self:push(false) end
end

-- ------------------------------------------------------------------ menu

function CalibreSync:editSettings()
    local dialog
    dialog = MultiInputDialog:new{
        title = _("Sync position with calibre"),
        -- description, not hint: a hint is placeholder text and disappears
        -- the moment a field has a value, so a dialog opened on saved
        -- settings showed four unlabelled boxes.
        fields = {
            { text = self.settings:readSetting("server") or "https://",
              description = _("Server address"),
              hint = _("https://books.example.org") },
            { text = self.settings:readSetting("username") or "",
              description = _("calibre username"),
              hint = _("Username") },
            { text = self.settings:readSetting("password") or "",
              description = _("calibre password"),
              hint = _("Password"), text_type = "password" },
            { text = self.settings:readSetting("library") or "library",
              description = _("Library id, as calibre names it (usually \"library\")"),
              hint = _("library") },
        },
        buttons = {{
            { text = _("Cancel"), id = "close",
              callback = function() UIManager:close(dialog) end },
            { text = _("Save"),
              callback = function()
                  local f = dialog:getFields()
                  local server = f[1]:gsub("/+$", "")
                  self.settings:saveSetting("server", server)
                  self.settings:saveSetting("username", f[2])
                  self.settings:saveSetting("password", f[3])
                  self.settings:saveSetting("library", f[4])
                  self.settings:flush()
                  UIManager:close(dialog)
                  local ok, err = CalibreApi:checkServer(server, f[2], f[3])
                  UIManager:show(InfoMessage:new{
                      text = ok and _("Connected to calibre.")
                          or T(_("Could not connect: %1"), err or "?"),
                  })
              end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function CalibreSync:addToMainMenu(menu_items)
    menu_items.calibresync = {
        text = _("Sync position with calibre"),
        sorting_hint = "tools",
        sub_item_table = {
            { text = _("Server and account"),
              keep_menu_open = true,
              callback = function() self:editSettings() end },
            { text = _("Sync automatically"),
              checked_func = function() return self.settings:isTrue("auto_sync") end,
              callback = function()
                  self.settings:toggle("auto_sync")
                  self.settings:flush()
              end },
            { text = _("Pull position now"),
              separator = true,
              callback = function() self:pull(true) end },
            { text = _("Push position now"),
              callback = function() self:push(true) end },
            { text = _("Clear this book's binding"),
              keep_menu_open = true,
              callback = function() self:clearBinding() end },
        },
    }
end

return CalibreSync
