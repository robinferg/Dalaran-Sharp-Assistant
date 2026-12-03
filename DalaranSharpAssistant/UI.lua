-- Dalaran Sharp Assistant: the window.
-- Looks like part of the game: a dark panel with a banner and crest taken from the guild's
-- active tabard, so the colors change by themselves whenever the guild changes its tabard.
-- Nothing here hooks or changes Blizzard code.
local ADDON, ns = ...
local UI = {}
ns.UI = UI

local MEDIA = "Interface\\AddOns\\DalaranSharpAssistant\\Media\\"
local ICON = MEDIA .. "crest"
local WHITE = "Interface\\Buttons\\WHITE8x8"
local floor, time = math.floor, time

local function A() return ns.api end
local function DB() return A().DB() end

---------------------------------------------------------------------------
-- theme: colors and crest from the guild tabard
---------------------------------------------------------------------------
local theme = {
  bg = { 0.30, 0.18, 0.55 },      -- banner
  border = { 0.95, 0.80, 0.30 },  -- trim
  emblem = { 1, 1, 1 },
}
local crestFile, crestFn

local function okColor(r, g, b)
  return type(r) == "number" and type(g) == "number" and type(b) == "number" and r >= 0 and r <= 1 and g >= 0 and g <= 1 and b >= 0 and b <= 1
end

local function colorFrom(c)
  if type(c) ~= "table" then return nil end
  if c.GetRGB then
    local ok, r, g, b = pcall(c.GetRGB, c)
    if ok and okColor(r, g, b) then return { r, g, b } end
  end
  if okColor(c.r, c.g, c.b) then return { c.r, c.g, c.b } end
  if okColor(c[1], c[2], c[3]) then return { c[1], c[2], c[3] } end
end

-- Reads the active tabard. Tries three routes, in order, and keeps what works.
local function readTabard(emTex, bgTex, bdTex)
  local got = false
  if SetLargeGuildTabardTextures then
    local ok = pcall(SetLargeGuildTabardTextures, "player", emTex, bgTex, bdTex)
    if ok then
      local function vc(t)
        local ok2, r, g, b = pcall(t.GetVertexColor, t)
        if ok2 and okColor(r, g, b) and not (r == 1 and g == 1 and b == 1) then return { r, g, b } end
      end
      local bg, bd, em = vc(bgTex), vc(bdTex), vc(emTex)
      if bg or bd then
        theme.bg, theme.border, theme.emblem = bg or theme.bg, bd or theme.border, em or theme.emblem
        got = true
      end
    end
  end
  if not got and C_GuildInfo and C_GuildInfo.GetGuildTabardInfo then
    local ok, info = pcall(C_GuildInfo.GetGuildTabardInfo, "player")
    if ok and type(info) == "table" then
      local bg, bd, em = colorFrom(info.backgroundColor), colorFrom(info.borderColor), colorFrom(info.emblemColor)
      if bg or bd then
        theme.bg, theme.border, theme.emblem = bg or theme.bg, bd or theme.border, em or theme.emblem
        got = true
      end
    end
  end
  if not got and GetGuildLogoInfo then
    local r = { pcall(GetGuildLogoInfo, "player") }
    if r[1] and okColor(r[2], r[3], r[4]) and okColor(r[5], r[6], r[7]) then
      theme.bg, theme.border = { r[2], r[3], r[4] }, { r[5], r[6], r[7] }
      if okColor(r[8], r[9], r[10]) then theme.emblem = { r[8], r[9], r[10] } end
      got = true
    end
  end
  return got
end

local function lum(c) return 0.2126 * c[1] + 0.7152 * c[2] + 0.0722 * c[3] end
local function mix(c, to, t) return { c[1] + (to[1] - c[1]) * t, c[2] + (to[2] - c[2]) * t, c[3] + (to[3] - c[3]) * t } end
local function lift(c) -- brighten dark colors so text stays readable
  local l = lum(c)
  if l >= 0.55 then return c end
  return mix(c, { 1, 1, 1 }, math.min(0.85, (0.55 - l) * 1.6))
end
local function desat(c, t) local g = lum(c) return mix(c, { g, g, g }, t) end
local function hex(c)
  return string.format("%02x%02x%02x", floor(c[1] * 255 + 0.5), floor(c[2] * 255 + 0.5), floor(c[3] * 255 + 0.5))
end

-- derived palette
local pal = {}
local function buildPalette()
  pal.banner = theme.bg
  pal.bannerLow = mix(theme.bg, { 0, 0, 0 }, 0.45)
  pal.trim = desat(lift(theme.border), 0.35)
  pal.edge = mix(desat(theme.border, 0.6), { 0.1, 0.1, 0.12 }, 0.55)
  pal.accent = desat(lift(mix(theme.bg, theme.border, 0.55)), 0.4)
  pal.panel = mix(mix(theme.bg, { 0, 0, 0 }, 0.88), { 0.05, 0.05, 0.08 }, 0.4)
  pal.row = mix(pal.panel, { 1, 1, 1 }, 0.05)
  pal.rowHi = mix(pal.panel, pal.accent, 0.28)
  pal.head = "ffd100" -- the game's own title gold, easy to read on any banner
  pal.acc = hex(pal.accent)
end
buildPalette()

local function gold(t) return "|cff" .. pal.head .. t .. "|r" end
local function acc(t) return "|cff" .. pal.acc .. t .. "|r" end
local GREEN, AMBER, RED, GREY, WHITET = "|cff5be08a", "|cffffb347", "|cffff6b6b", "|cff8e9ac0", "|cffffffff"
-- the game font has no tick or dot characters, so status marks are small game textures
local OK_ICON = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14:14|t"
local BAD_ICON = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:14:14|t"
local WAIT_ICON = "|TInterface\\RaidFrame\\ReadyCheck-Waiting:14:14|t"
-- the game font has no tick or dot characters, so status marks are small game textures
local OK_ICON = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14:14|t"
local BAD_ICON = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:14:14|t"
local WAIT_ICON = "|TInterface\\RaidFrame\\ReadyCheck-Waiting:14:14|t"

---------------------------------------------------------------------------
-- small helpers
---------------------------------------------------------------------------
local function classHex(class)
  if not class or class == "" then return "e8ecf8" end
  local key = tostring(class):upper():gsub("%s", "")
  local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[key]
  if c and c.r then return hex({ c.r, c.g, c.b }) end
  return A().classHex[key] or "e8ecf8"
end
local function cname(name, class) return "|cff" .. classHex(class) .. name .. "|r" end

local ROLE_TAG = { Tank = "|cff7fb3ffTank|r", Healer = "|cff5be08aHealer|r", DPS = "|cffff8f8fDPS|r" }

local function ago(t)
  if not t or t == 0 then return "never" end
  local age = math.max(0, time() - t)
  if age < 60 then return "just now" end
  if age < 3600 then return floor(age / 60) .. " min ago" end
  if age < 172800 then return floor(age / 3600) .. " h ago" end
  return floor(age / 86400) .. " days ago"
end

local function whisper(name)
  if not name or name == "" then return end
  if ChatFrame_SendTell then pcall(ChatFrame_SendTell, name) elseif ChatFrame_OpenChat then pcall(ChatFrame_OpenChat, "/w " .. name .. " ") end
end

local function tip(owner, lines)
  if not GameTooltip then return end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:SetText(lines[1], 1, 1, 1)
  for i = 2, #lines do GameTooltip:AddLine(lines[i], 0.8, 0.85, 1, true) end
  GameTooltip:Show()
end
local function untip() if GameTooltip then GameTooltip:Hide() end end

local function setColor(tex, c, a) tex:SetVertexColor(c[1], c[2], c[3], a or 1) end

local function solid(parent, layer, c, a)
  local t = parent:CreateTexture(nil, layer or "BACKGROUND")
  t:SetTexture(WHITE)
  setColor(t, c, a)
  return t
end

local function button(parent, text, w, onClick, h)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w, h or 24)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

local function label(parent, font, justify)
  local f = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
  f:SetJustifyH(justify or "LEFT")
  return f
end

---------------------------------------------------------------------------
-- a scrolling list of rows
---------------------------------------------------------------------------
local function NewList(parent)
  local sf = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
  local child = CreateFrame("Frame", nil, sf)
  child:SetSize(100, 10)
  sf:SetScrollChild(child)
  local L = { sf = sf, child = child, rows = {}, n = 0, y = 0 }
  sf:SetScript("OnSizeChanged", function(_, w) if w and w > 30 then child:SetWidth(w - 4) end end)

  function L:Reset()
    for _, r in ipairs(self.rows) do r:Hide() end
    self.n, self.y = 0, 0
  end

  local function getRow(self)
    self.n = self.n + 1
    local r = self.rows[self.n]
    if not r then
      r = CreateFrame("Button", nil, self.child)
      r.bg = solid(r, "BACKGROUND", { 1, 1, 1 }, 0)
      r.bg:SetAllPoints()
      r.hl = r:CreateTexture(nil, "HIGHLIGHT")
      r.hl:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
      r.hl:SetBlendMode("ADD")
      r.hl:SetAllPoints()
      r.fs = {}
      r:SetScript("OnEnter", function(s) if s.tipFn then pcall(s.tipFn, s) elseif s.tipLines then tip(s, s.tipLines) end end)
      r:SetScript("OnLeave", untip)
      r:SetScript("OnClick", function(s) if s.onClick then s.onClick() end end)
      self.rows[self.n] = r
    end
    return r
  end

  -- cols: { { x =, w =, t = "text", j = "RIGHT" } ... }
  function L:Row(h, cols, opts)
    opts = opts or {}
    local r = getRow(self)
    r:SetHeight(h)
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", self.child, "TOPLEFT", 0, -self.y)
    r:SetPoint("TOPRIGHT", self.child, "TOPRIGHT", 0, -self.y)
    r.onClick = opts.click
    r.tipLines = opts.tip
    r.tipFn = opts.tipFn
    r:EnableMouse(opts.click ~= nil or opts.tip ~= nil or opts.tipFn ~= nil)
    r.hl:SetShown(opts.click ~= nil or opts.tipFn ~= nil)
    if opts.icon then
      if not r.icon then
        r.icon = r:CreateTexture(nil, "ARTWORK")
        r.icon:SetSize(34, 34)
        r.icon:SetPoint("LEFT", r, "LEFT", 8, 0)
        r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        r.iconBd = r:CreateTexture(nil, "OVERLAY")
        r.iconBd:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
        r.iconBd:SetBlendMode("ADD")
        r.iconBd:SetSize(62, 62)
        r.iconBd:SetPoint("CENTER", r.icon, "CENTER")
        r.iconBd:SetAlpha(0.35)
      end
      r.icon:SetTexture(opts.icon)
      r.icon:Show()
      r.iconBd:Show()
    elseif r.icon then
      r.icon:Hide()
      r.iconBd:Hide()
    end
    if opts.btn then
      if not r.btn then
        r.btn = CreateFrame("Button", nil, r, "UIPanelButtonTemplate")
        r.btn:SetSize(104, 22)
        r.btn:SetPoint("RIGHT", r, "RIGHT", -8, 0)
        r.btn:SetScript("OnClick", function(b) if b.fn then b.fn(b) end end)
      end
      r.btn:SetText(opts.btn.text)
      r.btn.fn = opts.btn.fn
      if opts.btn.enabled == false then r.btn:Disable() else r.btn:Enable() end
      r.btn:Show()
    elseif r.btn then
      r.btn:Hide()
    end
    if opts.bg then
      setColor(r.bg, opts.bg, opts.bgA or 1)
    elseif self.n % 2 == 0 then
      setColor(r.bg, { 1, 1, 1 }, 0.045)
    else
      setColor(r.bg, { 0, 0, 0 }, 0)
    end
    for i, c in ipairs(cols) do
      local fs = r.fs[i]
      if not fs then
        fs = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetWordWrap(false)
        r.fs[i] = fs
      end
      fs:SetFontObject(_G[c.font or "GameFontHighlightSmall"] or GameFontHighlightSmall)
      fs:ClearAllPoints()
      if c.right then fs:SetPoint("RIGHT", r, "RIGHT", -c.right, 0) else fs:SetPoint("LEFT", r, "LEFT", c.x or 6, c.y or 0) end
      fs:SetWidth(c.w or 200)
      fs:SetJustifyH(c.j or "LEFT")
      fs:SetText(c.t or "")
      fs:Show()
    end
    for i = #cols + 1, #r.fs do r.fs[i]:Hide() end
    if opts.sub then
      if not r.subfs then
        r.subfs = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.subfs:SetJustifyH("LEFT")
        r.subfs:SetWordWrap(false)
      end
      r.subfs:ClearAllPoints()
      r.subfs:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", opts.subX or 8, 5)
      r.subfs:SetWidth(opts.subW or 700)
      r.subfs:SetText(opts.sub)
      r.subfs:Show()
    elseif r.subfs then
      r.subfs:Hide()
    end
    r:Show()
    self.y = self.y + h
    return r
  end

  function L:Header(text, sub)
    local r = self:Row(26, { { x = 6, w = 400, t = gold(text), font = "GameFontNormal" }, { right = 10, w = 300, t = sub and (GREY .. sub .. "|r") or "", j = "RIGHT" } }, { bg = pal.bannerLow, bgA = 0.55 })
    r:EnableMouse(false)
    return r
  end

  function L:Note(text, h)
    local r = self:Row(h or 22, { { x = 8, w = 560, t = text } })
    r:EnableMouse(false)
    return r
  end

  function L:Finish()
    self.child:SetHeight(math.max(10, self.y + 4))
  end
  return L
end

---------------------------------------------------------------------------
-- the window
---------------------------------------------------------------------------
local W, H = 790, 560
local window, tabs, tabButtons, current
local native, tabTemplate = false, nil
local flashText, flashUntil

local function flash(msg, bad)
  if not window then return end
  window.flash:SetText((bad and RED or GREEN) .. msg .. "|r")
  flashUntil = time() + 8
end
UI.Flash = flash

local function refreshBanner()
  if not window then return end
  if window.titleText then window.titleText:SetText(gold("Dalaran Sharp") .. "  " .. WHITET .. "Assistant|r") end
  local rank = select(2, GetGuildInfo and GetGuildInfo("player"))
  window.subText:SetText((rank and (rank .. "  |  ") or "") .. (A().iAmOfficer() and "Officer tools" or "Member") .. "  |  " .. A().me())
end

local function applyTheme()
  local f = window
  if not f then return end
  local function sc(t, c, a) if t then setColor(t, c, a) end end
  sc(f.panelBg, pal.panel, 0.98)
  sc(f.bannerBg, pal.banner, 1)
  sc(f.bannerLow, pal.bannerLow, 1)
  sc(f.trim, pal.trim, 1)
  sc(f.trim2, pal.edge, 1)
  sc(f.edgeL, pal.edge, 1)
  sc(f.edgeR, pal.edge, 1)
  sc(f.edgeB, pal.edge, 1)
  sc(f.crestFill, theme.bg, 1)
  sc(f.crestEm, theme.emblem, 1)
  for _, t in ipairs(tabButtons or {}) do
    if native then
      if t:IsShown() then
        if t.id == current then
          if PanelTemplates_SelectTab then pcall(PanelTemplates_SelectTab, t) end
        elseif PanelTemplates_DeselectTab then
          pcall(PanelTemplates_DeselectTab, t)
        end
      end
    else
      if t.sel then t.sel:SetShown(t.id == current) end
      if t.bg then setColor(t.bg, t.id == current and pal.rowHi or pal.row, 1) end
    end
  end
end

local function refreshCrest()
  if not window then return end
  local ok = readTabard(window.crestEm, window.scratchBg, window.scratchBd)
  window.crestEm:SetShown(ok)
  window.crestFill:SetShown(ok)
  window.crestFrame:SetShown(ok)
  if not ok then window.crestIcon:Show() else window.crestIcon:Hide() end
  if ok then
    local function hex(c) return string.format("%02x%02x%02x", math.floor((c[1] or 0) * 255 + 0.5), math.floor((c[2] or 0) * 255 + 0.5), math.floor((c[3] or 0) * 255 + 0.5)) end
    pcall(function() A().DB().tabard = { bg = hex(theme.bg), border = hex(theme.border), emblem = hex(theme.emblem) } end)
  end
  buildPalette()
  applyTheme()
  return ok
end

---------------------------------------------------------------------------
-- tab: Me (what I share, and proof it arrived)
---------------------------------------------------------------------------
local TAB = {}

local function mkTop(content, h)
  local top = CreateFrame("Frame", nil, content)
  top:SetPoint("TOPLEFT", 0, 0)
  top:SetPoint("TOPRIGHT", 0, 0)
  top:SetHeight(h)
  return top
end

local function mkList(content, top)
  local L = NewList(content)
  L.sf:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -top)
  L.sf:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -24, 0)
  return L
end

-- Works out the one honest sentence about whether my info reached the officers.
local function deliveryStatus()
  local db, api = DB(), A()
  local ack = db.my.ack
  local cur = api.myHash()
  if api.iAmOfficer() then
    return GREEN, "You are an officer", "Your info is part of the guild data on your own screen. Use the Sync tab to send it to the spreadsheet."
  end
  if ack and ack.hash == cur then
    return GREEN, "Shared. Your officers have your latest info", "Received by " .. ack.by .. ", " .. ago(ack.t) .. ". Nothing else to do."
  end
  if ack then
    return AMBER, "Update on the way", "Your officers have an older copy (" .. ago(ack.t) .. "). The newest is sent automatically; press Share now to hurry it."
  end
  if not api.officersOnline() then
    return AMBER, "Waiting for an officer to come online", "No officer is on right now. Your info is sent by itself as soon as one is. You do not need to stay logged in."
  end
  return AMBER, "Sending to your officers", "An officer is online. This takes a few seconds. If it does not turn green within a minute, press Share now."
end

TAB.me = {
  label = "Me",
  icon = "me",
  live = true,
  build = function(content)
    local top = mkTop(content, 118)
    local box = CreateFrame("Frame", nil, top, "BackdropTemplate")
    box:SetPoint("TOPLEFT", 0, 0)
    box:SetPoint("TOPRIGHT", 0, 0)
    box:SetHeight(64)
    box:SetBackdrop({ bgFile = WHITE, edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    box:SetBackdropColor(0, 0, 0, 0.55)
    box:SetBackdropBorderColor(0.75, 0.75, 0.75, 1)
    box.bar = solid(box, "BORDER", pal.row, 1)
    box.bar:SetPoint("TOPLEFT", 4, -4)
    box.bar:SetPoint("BOTTOMLEFT", 4, 4)
    box.bar:SetWidth(4)
    box.title = label(box, "GameFontNormalLarge")
    box.title:SetPoint("TOPLEFT", 16, -10)
    box.title:SetPoint("RIGHT", -10, 0)
    box.sub = label(box, "GameFontHighlightSmall")
    box.sub:SetPoint("TOPLEFT", box.title, "BOTTOMLEFT", 0, -5)
    box.sub:SetPoint("RIGHT", -10, 0)
    box.sub:SetWordWrap(true)

    local info = label(top, "GameFontHighlight")
    info:SetPoint("TOPLEFT", 4, -74)
    info:SetPoint("RIGHT", -4, 0)

    local share = button(top, "Share now", 100, function()
      A().shareNow()
      flash("Sent. Officers who are online will confirm in a few seconds.")
    end)
    share:SetPoint("TOPLEFT", 4, -92)
    local rl = label(top, "GameFontNormalSmall")
    rl:SetPoint("LEFT", share, "RIGHT", 18, 0)
    rl:SetText("My role:")
    local prev = rl
    local roleBtn = {}
    for _, r in ipairs({ { "Tank", "Tank" }, { "Healer", "Healer" }, { "DPS", "DPS" }, { "Auto", nil } }) do
      local b = button(top, r[1], 62, function()
        A().setRole(r[2])
        UI.Refresh(true)
      end, 22)
      b:SetPoint("LEFT", prev, "RIGHT", prev == rl and 8 or 4, 0)
      b.role = r[2]
      roleBtn[#roleBtn + 1] = b
      prev = b
    end

    local L = mkList(content, 124)
    return {
      Refresh = function()
        local api, db = A(), DB()
        api.scanSelf()
        local p = db.profiles[api.me()] or {}
        local color, head, sub = deliveryStatus()
        local c = (color == GREEN) and { 0.2, 0.75, 0.45 } or { 0.95, 0.65, 0.2 }
        box.bar:SetVertexColor(c[1], c[2], c[3], 1)
        box.title:SetText(((color == GREEN) and OK_ICON or WAIT_ICON) .. "  " .. color .. head .. "|r")
        box.sub:SetText(sub)
        local className = (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[p.class or ""]) or ((p.class or ""):sub(1, 1) .. (p.class or ""):sub(2):lower())
        local spec = p.spec or ""
        if spec:lower() == className:lower() then spec = "" end
        info:SetText(string.format("%s   Level %s %s%s   %s   Item level %s", cname(api.me(), p.class), tostring(p.level or "?"), spec ~= "" and (spec .. " ") or "", className, ROLE_TAG[p.role] or "", tostring(p.ilvl or "?")))
        for _, b in ipairs(roleBtn) do
          if (db.my.role == b.role) then b:LockHighlight() else b:UnlockHighlight() end
        end
        L:Reset()
        L:Header("My professions", "what your officers can see")
        local names = {}
        for name in pairs(p.profs or {}) do names[#names + 1] = name end
        table.sort(names)
        if #names == 0 then L:Note(GREY .. "No professions found on this character.|r") end
        for _, name in ipairs(names) do
          local prof = p.profs[name]
          local n = prof.recipes and #prof.recipes or 0
          local mark, status
          if api.noWindow[name] then
            mark, status = GREY .. "–|r", GREY .. "nothing to read for this one|r"
          elseif not prof.checked then
            mark, status = RED .. "!|r", RED .. "not read yet: open " .. name .. " once (your professions book, then click it)|r"
          else
            local age = time() - prof.checked
            if age > api.staleDays * 86400 then
              mark, status = AMBER .. "!|r", AMBER .. "read " .. ago(prof.checked) .. ": open the window again to refresh|r"
            else
              mark, status = OK_ICON, GREEN .. "read " .. ago(prof.checked) .. "|r"
            end
          end
          L:Row(24, {
            { x = 8, w = 20, t = mark, font = "GameFontNormal" },
            { x = 30, w = 150, t = WHITET .. name .. "|r", font = "GameFontHighlight" },
            { x = 180, w = 90, t = (prof.skill or 0) .. " / " .. (prof.max or 0) },
            { x = 270, w = 90, t = n > 0 and (n .. " recipes") or "" },
            { x = 360, w = 360, t = status },
          })
        end
        L:Header("How this works")
        L:Note("1. This addon quietly sends your professions, recipes and item level to the guild officers.")
        L:Note("2. The banner above turns green when an officer confirms they got it.")
        L:Note("3. Learn a recipe and it updates on its own. Nothing else leaves the game. (Gear comes from Warcraft Logs.)")
        L:Finish()
      end,
    }
  end,
}

---------------------------------------------------------------------------
-- tab: Members (everyone in the guild, and who is using the addon)
---------------------------------------------------------------------------
local memFilter, memSearch = "all", ""

TAB.members = {
  label = "Members",
  icon = "members",
  officer = true,
  build = function(content)
    local top = mkTop(content, 58)
    local search = CreateFrame("EditBox", nil, top, "InputBoxTemplate")
    search:SetSize(180, 22)
    search:SetPoint("TOPLEFT", 8, -4)
    search:SetAutoFocus(false)
    local sl = label(top, "GameFontNormalSmall")
    sl:SetPoint("LEFT", search, "RIGHT", 8, 0)
    sl:SetText("search name or class")
    local btns = {}
    local x = 0
    local function mkFilter(id, text, w)
      local b = button(top, text, w, function() memFilter = id UI.Refresh(true) end, 22)
      b:SetPoint("TOPLEFT", 4 + x, -32)
      x = x + w + 4
      b.id = id
      btns[#btns + 1] = b
    end
    mkFilter("all", "Everyone", 80)
    mkFilter("online", "Online", 70)
    mkFilter("60", "Level 60", 80)
    mkFilter("raid", "Raid ready", 90)
    mkFilter("missing", "No addon data", 110)
    local summary = label(top, "GameFontHighlightSmall", "RIGHT")
    summary:SetPoint("TOPRIGHT", -6, -36)
    local L = mkList(content, 62)
    local function onText(self)
      memSearch = (self:GetText() or ""):lower()
      UI.Refresh(true)
    end
    search:SetScript("OnTextChanged", function(self, user) if user then onText(self) end end)
    search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    return {
      Refresh = function()
        local api, db = A(), DB()
        local roster = db.roster or {}
        local list, withData, onlineN = {}, 0, 0
        for _, m in ipairs(roster) do
          local prof = db.profiles[m.name]
          local isOn = api.online()[m.name]
          if prof then withData = withData + 1 end
          if isOn then onlineN = onlineN + 1 end
          local ok = true
          if memFilter == "online" then ok = isOn
          elseif memFilter == "60" then ok = (m.level or 0) >= 60
          elseif memFilter == "raid" then ok = (m.level or 0) >= 60 and prof and (prof.ilvl or 0) > 0
          elseif memFilter == "missing" then ok = not prof end
          if ok and memSearch ~= "" then
            ok = (m.name or ""):lower():find(memSearch, 1, true) or (m.class or ""):lower():find(memSearch, 1, true)
          end
          if ok then list[#list + 1] = { m = m, prof = prof, on = isOn } end
        end
        table.sort(list, function(a, b)
          if (a.on and 1 or 0) ~= (b.on and 1 or 0) then return a.on end
          if (a.m.level or 0) ~= (b.m.level or 0) then return (a.m.level or 0) > (b.m.level or 0) end
          return (a.m.name or "") < (b.m.name or "")
        end)
        for _, b in ipairs(btns) do if b.id == memFilter then b:LockHighlight() else b:UnlockHighlight() end end
        summary:SetText(string.format("%d members   %s%d online|r   %d have shared data", #roster, GREEN, onlineN, withData))
        L:Reset()
        L:Row(22, {
          { x = 28, w = 190, t = gold("Name") }, { x = 220, w = 40, t = gold("Lvl") }, { x = 262, w = 90, t = gold("Rank") },
          { x = 354, w = 70, t = gold("Item lvl") }, { x = 428, w = 300, t = gold("Professions") },
        }, { bg = pal.bannerLow, bgA = 0.55 })
        local shown = 0
        for _, e in ipairs(list) do
          shown = shown + 1
          if shown > 300 then break end
          local m, prof = e.m, e.prof
          local profs = {}
          for pname, info in pairs(prof and prof.profs or {}) do
            if not api.noWindow[pname] and (info.skill or 0) > 0 then profs[#profs + 1] = pname .. " " .. (info.skill or 0) end
          end
          table.sort(profs)
          L:Row(22, {
            { x = 8, w = 16, t = e.on and OK_ICON or "" },
            { x = 28, w = 190, t = cname(m.name, m.class) },
            { x = 220, w = 40, t = tostring(m.level or "") },
            { x = 262, w = 90, t = GREY .. (m.rank or "") .. "|r" },
            { x = 354, w = 70, t = prof and (prof.ilvl and prof.ilvl > 0 and tostring(prof.ilvl) or "") or (GREY .. "—|r") },
            { x = 428, w = 300, t = #profs > 0 and table.concat(profs, ", ") or (prof and "" or (GREY .. "no addon data yet|r")) },
          }, { click = function() whisper(m.name) end, tip = { m.name, "Click to whisper.", (m.note and m.note ~= "") and ("Note: " .. m.note) or "No guild note." } })
        end
        if shown == 0 then L:Note(GREY .. "Nobody matches that filter.|r") end
        L:Finish()
      end,
    }
  end,
}

---------------------------------------------------------------------------
-- tab: Teams (from the spreadsheet)
---------------------------------------------------------------------------
local teamPick

TAB.teams = {
  label = "Teams",
  icon = "crest",
  live = true,
  officer = true,
  build = function(content)
    local top = mkTop(content, 36)
    local btns = {}
    for i = 1, 4 do
      local b = button(top, "", 150, function(self) teamPick = self.team UI.Refresh(true) end, 24)
      b:SetPoint("TOPLEFT", 4 + (i - 1) * 154, -4)
      b:Hide()
      btns[i] = b
    end
    local L = mkList(content, 40)
    return {
      Refresh = function()
        local api = A()
        local hub = api.hub()
        L:Reset()
        if not hub then
          L:Header("No team data yet")
          L:Note("Teams come from the Guild Hub spreadsheet. An officer loads them once on the Sync tab,")
          L:Note("and every officer running the addon receives them automatically.")
          L:Finish()
          for _, b in ipairs(btns) do b:Hide() end
          return
        end
        local names = {}
        for _, t in ipairs(hub.teams) do names[#names + 1] = t.name end
        if not teamPick then teamPick = (hub.byName[api.me()] and hub.byName[api.me()].team) or names[1] end
        for i, b in ipairs(btns) do
          local t = hub.teams[i]
          if t then
            b.team = t.name
            b:SetText(t.name)
            b:Show()
            if t.name == teamPick then b:LockHighlight() else b:UnlockHighlight() end
          else
            b:Hide()
          end
        end
        local team
        for _, t in ipairs(hub.teams) do if t.name == teamPick then team = t end end
        if not team then L:Finish() return end
        local inRaid = {}
        local raidOn = IsInRaid and IsInRaid() and api.instanceKind() ~= "pvp"
        if raidOn then
          for i = 1, GetNumGroupMembers() do
            local n = api.canon((GetRaidRosterInfo(i)))
            if n then inRaid[n] = true end
          end
        end
        local members, onlineN, hereN = {}, 0, 0
        for _, r in ipairs(hub.roster) do
          if r.team == team.name then
            members[#members + 1] = r
            if api.online()[r.name] then onlineN = onlineN + 1 end
            if inRaid[r.name] then hereN = hereN + 1 end
          end
        end
        table.sort(members, function(a, b)
          if (a.group or 99) ~= (b.group or 99) then return (a.group == 0 and 99 or a.group or 99) < (b.group == 0 and 99 or b.group or 99) end
          return (a.name or "") < (b.name or "")
        end)
        L:Header(team.name:upper() .. (#team.leads > 0 and ("   led by " .. table.concat(team.leads, " & ")) or ""),
          string.format("%d members, %d online%s", #members, onlineN, raidOn and (", " .. hereN .. " in the raid") or ""))
        L:Row(22, {
          { x = 28, w = 190, t = gold("Name") }, { x = 220, w = 70, t = gold("Role") }, { x = 292, w = 150, t = gold("Spec") },
          { x = 444, w = 70, t = gold("Group") }, { x = 516, w = 200, t = gold("Status") },
        }, { bg = pal.bannerLow, bgA = 0.55 })
        for _, r in ipairs(members) do
          local isOn = api.online()[r.name]
          local status
          if raidOn then
            status = inRaid[r.name] and (GREEN .. "in the raid|r") or (isOn and (AMBER .. "online, not in raid|r") or (RED .. "offline|r"))
          else
            status = isOn and (GREEN .. "online|r") or (GREY .. "offline|r")
          end
          L:Row(22, {
            { x = 8, w = 16, t = isOn and OK_ICON or "" },
            { x = 28, w = 190, t = cname(r.name, r.class) },
            { x = 220, w = 70, t = ROLE_TAG[r.role] or (GREY .. "?|r") },
            { x = 292, w = 150, t = r.spec or "" },
            { x = 444, w = 70, t = (r.group and r.group > 0) and tostring(r.group) or (GREY .. "none|r") },
            { x = 516, w = 200, t = status },
          }, { click = function() whisper(r.name) end, tip = { r.name, "Click to whisper." } })
        end
        if #hub.assignments > 0 then
          L:Header("Boss assignments", hub.assignments[1].raid .. "  (" .. hub.assignments[1].team .. ")")
          for _, a in ipairs(hub.assignments) do
            local jobs = {}
            for _, j in ipairs(a.jobs) do jobs[#jobs + 1] = j.name .. ": " .. j.text end
            L:Row(22, { { x = 8, w = 160, t = acc(a.boss) }, { x = 170, w = 560, t = table.concat(jobs, "    ") } })
          end
        end
        L:Finish()
      end,
    }
  end,
}

---------------------------------------------------------------------------
-- tab: Crafters
---------------------------------------------------------------------------
local craftSearch = ""
local recipeIndex, indexStamp

local function buildIndex()
  local api, db = A(), DB()
  local stamp = 0
  for _, p in pairs(db.profiles) do stamp = stamp + (p.seen or 0) % 100000 end
  if recipeIndex and indexStamp == stamp then return recipeIndex end
  local idx = {}
  for who, p in pairs(db.profiles) do
    for pname, info in pairs(p.profs or {}) do
      for _, id in ipairs(info.recipes or {}) do
        local name = api.recipeName(id)
        if name then
          local key = pname .. "\1" .. name
          local e = idx[key]
          if not e then e = { name = name, prof = pname, who = {}, id = type(id) == "number" and id or nil } idx[key] = e end
          e.who[#e.who + 1] = { name = who, class = p.class, skill = info.skill or 0 }
        end
      end
    end
  end
  recipeIndex, indexStamp = idx, stamp
  return idx
end

local craftProf

-- A clickable link to the recipe: the item it makes when we know it, otherwise the recipe spell itself.
local function recipeLink(e)
  local ri = A().recipeInfo(e.id) or {}
  if ri.item then
    local nm = A().itemName(ri.item) or e.name
    return "|cffffffff|Hitem:" .. ri.item .. "::::::::|h[" .. nm .. "]|h|r"
  elseif e.id then
    return "|cff71d5ff|Hspell:" .. e.id .. "|h[" .. e.name .. "]|h|r"
  end
  return e.name
end

local WHISPER_LINES = {
  "Hey %s, are you able to make %s? Happy to bring the mats and tip.",
  "Hi %s! Saw you can craft %s. Any chance you could make one for me?",
  "Hey %s, got a minute to craft %s? I'll send the materials over.",
}

local function whisperCrafter(name, e)
  if not name then return end
  local first = (name:match("^(%S+)") or name)
  local msg = string.format(WHISPER_LINES[math.random(#WHISPER_LINES)], first, recipeLink(e))
  local ok = pcall(function()
    local eb = ChatEdit_ChooseBoxForSend and ChatEdit_ChooseBoxForSend()
    if not eb then error("no chat box") end
    ChatEdit_ActivateChat(eb)
    eb:SetAttribute("chatType", "WHISPER")
    eb:SetAttribute("tellTarget", name)
    if ChatEdit_UpdateHeader then ChatEdit_UpdateHeader(eb) end
    eb:SetText(msg)
  end)
  if not ok then whisper(name) end
end

local function onlineCrafters(e)
  local out = {}
  for _, w in ipairs(e.who) do if A().online()[w.name] then out[#out + 1] = w end end
  return out
end

local function recipeTip(e)
  return function(owner)
    local ri = A().recipeInfo(e.id) or {}
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    local shown
    if ri.item and GameTooltip.SetItemByID then shown = pcall(GameTooltip.SetItemByID, GameTooltip, ri.item) end
    if not shown and ri.item and GameTooltip.SetHyperlink then shown = pcall(GameTooltip.SetHyperlink, GameTooltip, "item:" .. ri.item) end
    if not shown and e.id and GameTooltip.SetHyperlink then shown = pcall(GameTooltip.SetHyperlink, GameTooltip, "spell:" .. e.id) end
    if not shown then GameTooltip:SetText(e.name, 1, 1, 1) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(e.prof .. " recipe", 1, 0.82, 0)
    if #ri.mats > 0 then
      GameTooltip:AddLine("Materials", 1, 0.82, 0)
      for _, m in ipairs(ri.mats) do
        local nm = A().itemName(m[1]) or ("item " .. m[1])
        local ic = A().itemIcon(m[1])
        GameTooltip:AddLine((ic and ("|T" .. ic .. ":14|t ") or "") .. m[2] .. " x " .. nm, 1, 1, 1)
      end
    else
      GameTooltip:AddLine("Materials show once someone who knows this recipe has opened it on this computer.", 0.6, 0.6, 0.6, true)
    end
    GameTooltip:AddLine(" ")
    local names = {}
    for _, w in ipairs(e.who) do names[#names + 1] = (A().online()[w.name] and "|cff40ff40" or "|cffaaaaaa") .. w.name .. "|r" end
    GameTooltip:AddLine("Crafters: " .. table.concat(names, ", "), 1, 1, 1, true)
    GameTooltip:Show()
  end
end

TAB.crafters = {
  label = "Crafters",
  icon = "crafters",
  officer = true,
  build = function(content)
    local top = mkTop(content, 34)
    local search = CreateFrame("EditBox", nil, top, "InputBoxTemplate")
    search:SetSize(230, 22)
    search:SetPoint("TOPLEFT", 14, -6)
    search:SetAutoFocus(false)
    local sl = label(top, "GameFontNormalSmall")
    sl:SetPoint("LEFT", search, "RIGHT", 8, 0)
    sl:SetText("search recipes, like  flask  or  mooncloth")
    search:SetScript("OnTextChanged", function(self, user)
      if user then craftSearch = (self:GetText() or ""):lower() UI.Refresh(true) end
    end)
    search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    local onlineOnly = false
    local cb = CreateFrame("CheckButton", nil, top, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    cb:SetPoint("RIGHT", top, "RIGHT", -150, 0)
    cb:SetScript("OnClick", function(self) onlineOnly = self:GetChecked() and true or false UI.Refresh(true) end)
    local cbl = label(top, "GameFontNormalSmall")
    cbl:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    cbl:SetText("crafter online now")
    local L = mkList(content, 38)

    local function whoText(list)
      table.sort(list, function(a, b)
        local ao, bo = A().online()[a.name] and 1 or 0, A().online()[b.name] and 1 or 0
        if ao ~= bo then return ao > bo end
        return a.skill > b.skill
      end)
      local out = {}
      for i, w in ipairs(list) do
        if i > 5 then out[#out + 1] = GREY .. "+" .. (#list - 5) .. " more|r" break end
        out[#out + 1] = (A().online()[w.name] and (OK_ICON .. " ") or "") .. cname(w.name, w.class)
      end
      return table.concat(out, "   ")
    end

    local function askMenu(owner, e)
      local on = onlineCrafters(e)
      if #on == 0 then flash("Nobody who crafts " .. e.name .. " is online right now.", true) return end
      if #on == 1 or not (MenuUtil and MenuUtil.CreateContextMenu) then whisperCrafter(on[1].name, e) return end
      MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle("Whisper a crafter of " .. e.name)
        for _, w in ipairs(on) do
          root:CreateButton(w.name .. "  (" .. w.skill .. ")", function() whisperCrafter(w.name, e) end)
        end
      end)
    end

    local function recipeRow(e)
      local ri = A().recipeInfo(e.id) or {}
      local on = onlineCrafters(e)
      L:Row(48, {
        { x = 52, w = 360, t = WHITET .. e.name .. "|r", font = "GameFontNormal", y = 8 },
        { x = 420, w = 150, t = GREY .. e.prof .. "|r", j = "RIGHT" },
      }, {
        icon = ri.icon or "Interface\\Icons\\INV_Misc_QuestionMark",
        sub = whoText(e.who), subX = 52, subW = 520,
        tipFn = recipeTip(e),
        btn = { text = (#on > 0) and ("Whisper (" .. #on .. ")") or "Offline", enabled = #on > 0, fn = function(b) askMenu(b, e) end },
      })
    end

    local function collect()
      local idx = buildIndex()
      local list = {}
      for _, e in pairs(idx) do
        local keep = true
        if craftProf and e.prof ~= craftProf then keep = false end
        if keep and craftSearch and #craftSearch >= 2 and not e.name:lower():find(craftSearch, 1, true) then keep = false end
        if keep and onlineOnly and #onlineCrafters(e) == 0 then keep = false end
        if keep then list[#list + 1] = e end
      end
      table.sort(list, function(a, b) if a.prof ~= b.prof then return a.prof < b.prof end return a.name < b.name end)
      return list
    end

    return {
      Refresh = function()
        local api, db = A(), DB()
        L:Reset()
        local searching = craftSearch and #craftSearch >= 2
        if searching or craftProf or onlineOnly then
          if craftProf then
            local r = L:Row(26, { { x = 8, w = 400, t = acc("<  All professions") .. "   " .. GREY .. "(" .. craftProf .. ")|r", font = "GameFontNormal" } }, { click = function() craftProf = nil UI.Refresh(true) end })
          end
          local hits = collect()
          L:Header(#hits .. " recipes", #hits > 60 and "showing the first 60. Search to narrow it down." or "hover for stats and materials")
          for i, e in ipairs(hits) do
            if i > 60 then break end
            recipeRow(e)
          end
          if #hits == 0 then L:Note(GREY .. "Nothing found. Only members who have shared their recipes can show up here.|r") end
        else
          local byProf, order = {}, {}
          for who, p in pairs(db.profiles) do
            for pname, info in pairs(p.profs or {}) do
              if not api.noWindow[pname] and (info.recipes and #info.recipes > 0) then
                if not byProf[pname] then byProf[pname] = {} order[#order + 1] = pname end
                table.insert(byProf[pname], { name = who, class = p.class, skill = info.skill or 0 })
              end
            end
          end
          table.sort(order)
          if #order == 0 then
            L:Header("No recipes shared yet")
            L:Note("Members share their recipes by opening each profession window once.")
          else
            L:Header("Who crafts what", "click a profession to browse its recipes")
            for _, pname in ipairs(order) do
              L:Row(44, {
                { x = 10, w = 200, t = acc(pname), font = "GameFontNormal" },
                { x = 300, w = 410, t = GREY .. #byProf[pname] .. " crafters|r", j = "RIGHT" },
              }, { sub = whoText(byProf[pname]), click = function() craftProf = pname UI.Refresh(true) end })
            end
          end
        end
        L:Finish()
      end,
    }
  end,
}

---------------------------------------------------------------------------
-- tab: Raids (attendance and loot)
---------------------------------------------------------------------------
TAB.raids = {
  label = "Raids",
  icon = "raids",
  officer = true,
  build = function(content)
    local top = mkTop(content, 34)
    local snap = button(top, "Log attendance now", 160, function()
      local api = A()
      if api.logAttendance("Manual check", false, true) then flash("Attendance logged for " .. GetNumGroupMembers() .. " raiders.") else flash("You need to be in a raid group (not a battleground).", true) end
      UI.Refresh(true)
    end)
    snap:SetPoint("TOPLEFT", 4, -4)
    local note = label(top, "GameFontHighlightSmall")
    note:SetPoint("LEFT", snap, "RIGHT", 12, 0)
    note:SetText("Boss kills and epic drops are logged by themselves inside raids.")
    local L = mkList(content, 38)
    return {
      Refresh = function()
        local db = DB()
        L:Reset()
        local nights, order = {}, {}
        for _, a in ipairs(db.attendance) do
          local key = date("%Y-%m-%d", a.t) .. " " .. (a.inst or "")
          if not nights[key] then nights[key] = { t = a.t, inst = a.inst, pulls = {}, loot = {} } order[#order + 1] = key end
          table.insert(nights[key].pulls, a)
        end
        for _, l in ipairs(db.loot) do
          local key = date("%Y-%m-%d", l.t) .. " " .. (l.inst or "")
          if not nights[key] then nights[key] = { t = l.t, inst = l.inst, pulls = {}, loot = {} } order[#order + 1] = key end
          table.insert(nights[key].loot, l)
        end
        table.sort(order, function(a, b) return nights[a].t > nights[b].t end)
        if #order == 0 then
          L:Header("No raids logged yet")
          L:Note("Once you raid, each boss pull shows up here with who was present, plus epic loot.")
        end
        for i, key in ipairs(order) do
          if i > 12 then break end
          local n = nights[key]
          local kills = 0
          for _, a in ipairs(n.pulls) do if (a.kill or 0) == 1 then kills = kills + 1 end end
          L:Header((n.inst ~= "" and n.inst or "Raid") .. "   " .. date("%a %b %d", n.t), kills .. " kills, " .. #n.pulls .. " pulls, " .. #n.loot .. " drops")
          table.sort(n.pulls, function(a, b) return a.t < b.t end)
          for _, a in ipairs(n.pulls) do
            L:Row(20, {
              { x = 8, w = 16, t = (a.kill or 0) == 1 and OK_ICON or BAD_ICON },
              { x = 28, w = 300, t = a.boss or "" },
              { x = 330, w = 120, t = GREY .. date("%H:%M", a.t) .. "|r" },
              { x = 450, w = 270, t = #(a.names or {}) .. " present" },
            }, { tip = { a.boss or "", table.concat(a.names or {}, ", ") } })
          end
          table.sort(n.loot, function(a, b) return a.t < b.t end)
          for _, l in ipairs(n.loot) do
            local q = ({ [4] = "a335ee", [5] = "ff8000" })[l.q or 4] or "a335ee"
            L:Row(20, {
              { x = 8, w = 16, t = GREY .. "+|r" },
              { x = 28, w = 300, t = "|cff" .. q .. (l.name or "") .. "|r" },
              { x = 330, w = 120, t = GREY .. (l.boss or "") .. "|r" },
              { x = 450, w = 270, t = l.player or "" },
            })
          end
        end
        L:Finish()
      end,
    }
  end,
}

---------------------------------------------------------------------------
-- tab: Sync (spreadsheet in and out, and the probe text)
---------------------------------------------------------------------------
local syncMode, probeText = "export", nil
local shownMode

TAB.sync = {
  label = "Sync",
  icon = "sync",
  live = true,
  officer = true,
  build = function(content)
    local top = mkTop(content, 150)
    local status = label(top, "GameFontHighlight")
    status:SetPoint("TOPLEFT", 4, -4)
    status:SetPoint("RIGHT", -4, 0)
    status:SetHeight(34)
    status:SetJustifyV("TOP")
    status:SetWordWrap(true)
    local bExport = button(top, "Send to sheet", 150, function() syncMode = "export" UI.Refresh(true, "mode") end)
    bExport:SetPoint("TOPLEFT", 4, -46)
    local bImport = button(top, "Load from sheet", 150, function() syncMode = "import" UI.Refresh(true, "mode") end)
    bImport:SetPoint("LEFT", bExport, "RIGHT", 6, 0)
    local steps = label(top, "GameFontHighlightSmall")
    steps:SetPoint("TOPLEFT", 4, -80)
    steps:SetPoint("RIGHT", -4, 0)
    steps:SetHeight(62)
    steps:SetJustifyV("TOP")
    steps:SetWordWrap(true)

    local sf = CreateFrame("ScrollFrame", nil, content, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -154)
    sf:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -24, 40)
    local edit = CreateFrame("EditBox", nil, sf)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    edit:SetFontObject(ChatFontSmall or GameFontHighlightSmall)
    edit:SetWidth(640)
    edit:SetMaxLetters(0)
    edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    sf:SetScript("OnSizeChanged", function(_, w) if w and w > 30 then edit:SetWidth(w - 4) end end)
    sf:SetScrollChild(edit)
    local boxFrame = CreateFrame("Frame", nil, content, "BackdropTemplate")
    boxFrame:SetPoint("TOPLEFT", sf, "TOPLEFT", -6, 6)
    boxFrame:SetPoint("BOTTOMRIGHT", sf, "BOTTOMRIGHT", 26, -6)
    boxFrame:SetBackdrop({ bgFile = WHITE, edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    boxFrame:SetBackdropColor(0, 0, 0, 0.55)
    boxFrame:SetBackdropBorderColor(0.75, 0.75, 0.75, 1)
    boxFrame:SetFrameLevel(math.max(0, (sf:GetFrameLevel() or 1) - 1))

    local act = button(content, "Select all", 190, function()
      local api = A()
      if syncMode == "import" then
        local ok, err = api.importSheet(edit:GetText() or "")
        if ok then
          api.announceHub()
          local hub = api.hub()
          flash("Loaded: " .. #hub.roster .. " players, " .. #hub.teams .. " teams. Other officers get it automatically.")
          teamPick = nil
          UI.Show("teams")
        else
          flash(err or "That did not work.", true)
        end
      else
        edit:SetFocus()
        edit:HighlightText()
        flash("Selected. Press Ctrl+C to copy.")
      end
    end)
    act:SetPoint("BOTTOMLEFT", 0, 6)

    return {
      Refresh = function(force)
        local api, db = A(), DB()
        local hub = api.hub()
        if force == nil and shownMode ~= syncMode then force = "mode" end
        shownMode = syncMode
        if hub then
          local age = math.max(0, time() - hub.time)
          status:SetText(GREEN .. "Sheet data loaded|r  from " .. (db.hubFrom or "?") .. ", " .. ago(hub.time) .. ".   " .. #hub.roster .. " players, " .. #hub.teams .. " teams.")
        else
          status:SetText(AMBER .. "No sheet data loaded yet.|r  Use Load from sheet below.")
        end
        if syncMode == "probe" then
          steps:SetText("This lists what this game client supports. Select it, copy it with Ctrl+C and paste it to Claude. Nothing is sent anywhere by itself.")
          act:SetText("Select all")
          if force == "text" then edit:SetText(probeText or "") end
        elseif syncMode == "import" then
          steps:SetText("1. In the sheet, open the menu  Guild Hub > Copy for addon.\n2. Click inside the box below and press Ctrl+V to paste.\n3. Press Load pasted text. You will see a green confirmation.")
          act:SetText("Load pasted text")
          if force == "text" or force == "mode" then edit:SetText("") end
        else
          local text = (force == "text" or force == "mode") and api.buildExport() or nil
          steps:SetText("Needs doing only now and then, by one officer.\n1. Press Select all, then Ctrl+C.   2. In the sheet: Guild Hub > Import from addon.   3. Paste.\n(The desktop helper can also do this for you after you log out.)")
          act:SetText("Select all")
          if text then edit:SetText(text) end
        end
        bExport:SetShown(syncMode ~= "probe")
        bImport:SetShown(syncMode ~= "probe")
      end,
      OnShow = function() end,
      Edit = edit,
    }
  end,
}

---------------------------------------------------------------------------
-- tab: Help
---------------------------------------------------------------------------
TAB.help = {
  label = "Help",
  icon = "help",
  build = function(content)
    local L = mkList(content, 0)
    return {
      Refresh = function()
        local api = A()
        L:Reset()
        L:Header("What this addon does")
        L:Note("Everyone who runs it quietly shares professions, recipes and item level with the guild officers.")
        L:Note("Officers use that to see who can craft what, who is ready to raid, and to plan teams.")
        L:Header("Is it working?")
        L:Note("Open the Me tab. A green banner means an officer has your latest info.")
        L:Note("Amber means it is on its way, or no officer is online yet. It sends by itself; you can leave it.")
        L:Note("Press Share now on the Me tab if you want to hurry it.")
        L:Header("Keeping recipes up to date")
        L:Note("Open each profession window once (your professions book, then click the profession).")
        L:Note("After that, new recipes are picked up by themselves. Fishing, Herbalism and Skinning need nothing.")
        L:Header("Commands")
        L:Note(acc("/dsa") .. "  open or close this window        " .. acc("/dsa role tank|healer|dps") .. "  set your role")
        L:Note(acc("/dsa spec <name>") .. "  set your spec        " .. acc("/dsa main <character>") .. "  mark this character as an alt")
        if api.iAmOfficer() then
          L:Note(acc("/dsa snap") .. "  log raid attendance now        " .. acc("/dsa probe") .. "  report what this game client supports")
          L:Header("Officers")
          L:Note("The Sync tab moves data to and from the Guild Hub spreadsheet, with numbered steps.")
          L:Note("Only one officer needs to load the sheet. The others receive it automatically.")
        end
        L:Header("Colors and crest")
        L:Note("The banner colors and crest follow the guild's active tabard, so they change when the tabard does.")
        L:Finish()
      end,
    }
  end,
}

---------------------------------------------------------------------------
-- build the frame
---------------------------------------------------------------------------
local function tabsFor()
  local out = {}
  local officer = A().iAmOfficer()
  local order = { "me", "members", "teams", "crafters", "raids", "sync", "help" }
  for _, id in ipairs(order) do
    if not TAB[id].officer or officer then out[#out + 1] = id end
  end
  if not officer and syncMode == "probe" then out[#out + 1] = "sync" end
  return out
end

local function selectTab(id, mode)
  local view = TAB[id]
  if not view then return end
  current = id
  for tid, t in pairs(TAB) do
    if t.frame then t.frame:SetShown(tid == id) end
  end
  if not view.frame then
    local content = CreateFrame("Frame", nil, window)
    view.frame = content
    view.obj = view.build(content)
  end
  view.frame:ClearAllPoints()
  if native then
    view.frame:SetPoint("TOPLEFT", window.Inset, "TOPLEFT", 8, -8)
    view.frame:SetPoint("BOTTOMRIGHT", window.Inset, "BOTTOMRIGHT", -8, 8)
  else
    local topY = (#tabsFor() > 1) and -130 or -100
    view.frame:SetPoint("TOPLEFT", window, "TOPLEFT", 14, topY)
    view.frame:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -14, 44)
  end
  view.frame:Show()
  DB().my.tab = id
  if id == "sync" and not mode then mode = (syncMode == "probe") and "text" or "mode" end
  UI.Refresh(true, mode)
end

local function layoutNativeTabs()
  for _, b in ipairs(tabButtons or {}) do b:Hide() end
  tabButtons = tabButtons or {}
  local ids = tabsFor()
  local prev
  for i, id in ipairs(ids) do
    local b = tabButtons[i]
    if not b then
      b = CreateFrame("Button", nil, window, tabTemplate)
      tabButtons[i] = b
    end
    b.id = id
    b:SetID(i)
    b:SetText("|T" .. MEDIA .. (TAB[id].icon or "crest") .. ":16:16|t " .. TAB[id].label)
    b:ClearAllPoints()
    if prev then b:SetPoint("LEFT", prev, "RIGHT", -4, 0) else b:SetPoint("TOPLEFT", window, "BOTTOMLEFT", 14, 3) end
    if PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, b, 6, nil, 70) end
    b:SetScript("OnClick", function() selectTab(id) end)
    b:Show()
    prev = b
  end
  if #ids <= 1 then for _, b in ipairs(tabButtons) do b:Hide() end end
  applyTheme()
end

local function layoutTabs()
  if native then return layoutNativeTabs() end
  for _, b in ipairs(tabButtons or {}) do b:Hide() end
  tabButtons = tabButtons or {}
  local ids = tabsFor()
  local x = 16
  for i, id in ipairs(ids) do
    local b = tabButtons[i]
    if not b then
      b = CreateFrame("Button", nil, window)
      b:SetSize(106, 30)
      b.bg = solid(b, "BACKGROUND", pal.row, 1)
      b.bg:SetAllPoints()
      b.sel = solid(b, "ARTWORK", pal.trim, 1)
      b.sel:SetPoint("BOTTOMLEFT")
      b.sel:SetPoint("BOTTOMRIGHT")
      b.sel:SetHeight(3)
      b.hl = solid(b, "HIGHLIGHT", pal.rowHi, 0.7)
      b.hl:SetAllPoints()
      b.icon = b:CreateTexture(nil, "OVERLAY")
      b.icon:SetSize(20, 20)
      b.icon:SetPoint("LEFT", 8, 0)
      b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
      b.text:SetPoint("LEFT", b.icon, "RIGHT", 5, 0)
      tabButtons[i] = b
    end
    b.id = id
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", window, "TOPLEFT", x, -92)
    b.text:SetText(TAB[id].label)
    b.icon:SetTexture(MEDIA .. (TAB[id].icon or "crest"))
    b:SetScript("OnClick", function() selectTab(id) end)
    b:Show()
    x = x + 108
  end
  window.tabBar:SetShown(#ids > 1)
  for _, b in ipairs(tabButtons) do if b:IsShown() then b:SetShown(#ids > 1) end end
  applyTheme()
end

-- Uses the game's own window frame and tabs when this client has them, and a plain
-- look-alike when it does not, so the window always opens.
local function makeWindowFrame()
  local tmpl
  for _, t in ipairs({ "PanelTabButtonTemplate", "CharacterFrameTabButtonTemplate" }) do
    local ok, b = pcall(CreateFrame, "Button", nil, UIParent, t)
    if ok and b then b:Hide() tmpl = t break end
  end
  if tmpl then
    for _, t in ipairs({ "ButtonFrameTemplate", "BasicFrameTemplateWithInset" }) do
      local ok, f = pcall(CreateFrame, "Frame", nil, UIParent, t)
      if ok and f and f.Inset then
        native, tabTemplate = true, tmpl
        _G.DalaranSharpAssistantWindow = f
        return f
      elseif ok and f then
        f:Hide()
      end
    end
  end
  return CreateFrame("Frame", "DalaranSharpAssistantWindow", UIParent)
end

local function createWindow()
  local f = makeWindowFrame()
  f:SetSize(W, H)
  f:SetPoint("CENTER")
  f:SetFrameStrata("DIALOG")
  f:SetMovable(true)
  f:EnableMouse(true)
  f:SetClampedToScreen(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:Hide()
  if UISpecialFrames then table.insert(UISpecialFrames, "DalaranSharpAssistantWindow") end

  local portrait
  if native then
    pcall(function() if ButtonFrameTemplate_HideButtonBar then ButtonFrameTemplate_HideButtonBar(f) end end)
    pcall(function()
      portrait = (f.GetPortrait and f:GetPortrait()) or f.portrait or (f.PortraitContainer and f.PortraitContainer.portrait)
      if portrait then portrait:Hide() end
    end)
    pcall(function()
      if f.SetTitle then f:SetTitle("Dalaran Sharp Assistant")
      elseif f.TitleText then f.TitleText:SetText("Dalaran Sharp Assistant")
      elseif f.TitleContainer and f.TitleContainer.TitleText then f.TitleContainer.TitleText:SetText("Dalaran Sharp Assistant") end
    end)
  else
    f.panelBg = solid(f, "BACKGROUND", pal.panel, 0.98)
    f.panelBg:SetAllPoints()
    f.bannerBg = solid(f, "BORDER", pal.banner, 1)
    f.bannerBg:SetPoint("TOPLEFT")
    f.bannerBg:SetPoint("TOPRIGHT")
    f.bannerBg:SetHeight(86)
    f.bannerLow = solid(f, "BORDER", pal.bannerLow, 1)
    f.bannerLow:SetPoint("TOPLEFT", 0, -56)
    f.bannerLow:SetPoint("TOPRIGHT", 0, -56)
    f.bannerLow:SetHeight(30)
    f.trim = solid(f, "ARTWORK", pal.trim, 1)
    f.trim:SetPoint("TOPLEFT", 0, -86)
    f.trim:SetPoint("TOPRIGHT", 0, -86)
    f.trim:SetHeight(2)
    f.trim2 = solid(f, "ARTWORK", pal.edge, 1)
    f.trim2:SetPoint("TOPLEFT", 0, 0)
    f.trim2:SetPoint("TOPRIGHT", 0, 0)
    f.trim2:SetHeight(1)
    f.edgeL = solid(f, "ARTWORK", pal.edge, 1)
    f.edgeL:SetPoint("TOPLEFT")
    f.edgeL:SetPoint("BOTTOMLEFT")
    f.edgeL:SetWidth(1)
    f.edgeR = solid(f, "ARTWORK", pal.edge, 1)
    f.edgeR:SetPoint("TOPRIGHT")
    f.edgeR:SetPoint("BOTTOMRIGHT")
    f.edgeR:SetWidth(1)
    f.edgeB = solid(f, "ARTWORK", pal.edge, 1)
    f.edgeB:SetPoint("BOTTOMLEFT")
    f.edgeB:SetPoint("BOTTOMRIGHT")
    f.edgeB:SetHeight(1)
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)
    close:SetScript("OnClick", function() f:Hide() end)
    f.tabBar = solid(f, "BACKGROUND", pal.bannerLow, 0.6)
    f.tabBar:SetPoint("TOPLEFT", 0, -90)
    f.tabBar:SetPoint("TOPRIGHT", 0, -90)
    f.tabBar:SetHeight(34)
  end

  -- crest: a shield filled with the tabard background color, the live emblem, and a gold frame.
  -- It lives in its own frame above the window art, so it sits in the portrait ring.
  f.crestAnchor = CreateFrame("Frame", nil, f)
  f.crestAnchor:SetFrameLevel((f:GetFrameLevel() or 1) + 20)
  if native then
    f.crestAnchor:SetSize(66, 66)
    if portrait then f.crestAnchor:SetPoint("CENTER", portrait, "CENTER", 0, 0) else f.crestAnchor:SetPoint("TOPLEFT", f, "TOPLEFT", -6, 8) end
  else
    f.crestAnchor:SetSize(80, 80)
    f.crestAnchor:SetPoint("TOPLEFT", 14, -3)
  end
  f.crestFill = f.crestAnchor:CreateTexture(nil, "ARTWORK")
  f.crestFill:SetTexture(MEDIA .. "crest_fill")
  f.crestFill:SetAllPoints(f.crestAnchor)
  f.crestEm = f.crestAnchor:CreateTexture(nil, "ARTWORK")
  f.crestEm:SetDrawLayer("ARTWORK", 1)
  f.crestEm:SetSize(native and 38 or 46, native and 38 or 46)
  f.crestEm:SetPoint("CENTER", f.crestAnchor, "CENTER", 0, 2)
  f.crestEm:Hide()
  f.crestFrame = f.crestAnchor:CreateTexture(nil, "ARTWORK")
  f.crestFrame:SetDrawLayer("ARTWORK", 2)
  f.crestFrame:SetTexture(MEDIA .. "crest_frame")
  f.crestFrame:SetAllPoints(f.crestAnchor)
  f.crestIcon = f.crestAnchor:CreateTexture(nil, "OVERLAY")
  f.crestIcon:SetTexture(ICON)
  f.crestIcon:SetAllPoints(f.crestAnchor)
  f.crestIcon:Hide()
  -- scratch textures the game fills with the tabard colors; never shown
  f.scratchBg = f:CreateTexture(nil, "BACKGROUND")
  f.scratchBg:Hide()
  f.scratchBd = f:CreateTexture(nil, "BACKGROUND")
  f.scratchBd:Hide()
  f.crestHit = CreateFrame("Frame", nil, f.crestAnchor)
  f.crestHit:SetAllPoints(f.crestAnchor)
  f.crestHit:EnableMouse(true)
  f.crestHit:SetScript("OnEnter", function(s) tip(s, { "Guild colors", "The crest follows the guild's active tabard. It updates by itself when the tabard changes." }) end)
  f.crestHit:SetScript("OnLeave", untip)

  if native then
    f.subText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.subText:SetPoint("TOPRIGHT", f, "TOPRIGHT", -34, -9)
    f.subText:SetJustifyH("RIGHT")
  else
    f.titleText = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    f.titleText:SetPoint("TOPLEFT", f.crestAnchor, "TOPRIGHT", 14, -14)
    f.subText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.subText:SetPoint("TOPLEFT", f.titleText, "BOTTOMLEFT", 0, -4)
  end

  f.flash = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  f.flash:SetPoint("BOTTOMLEFT", 16, native and 6 or 18)
  f.flash:SetPoint("RIGHT", -140, 0)
  f.flash:SetJustifyH("LEFT")
  local ver = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  ver:SetPoint("BOTTOMRIGHT", -16, native and 8 or 8)
  ver:SetText("v" .. A().version)

  f:SetScript("OnShow", function()
    refreshCrest()
    refreshBanner()
  end)
  window = f
  return f
end

local lastRefresh = 0
function UI.Refresh(force, mode)
  if not window or not window:IsShown() then return end
  if not force and time() - lastRefresh < 2 then return end
  lastRefresh = time()
  local view = current and TAB[current]
  if not force and not (view and view.live) then return end
  if view and view.obj and view.obj.Refresh then
    local ok, err = pcall(view.obj.Refresh, mode)
    if not ok then flash("display error: " .. tostring(err), true) end
  end
  if flashUntil and time() > flashUntil then window.flash:SetText("") flashUntil = nil end
  applyTheme()
end

-- view: nil (last tab), a tab id, or export / import / guild / probe
function UI.Show(view, text)
  if not window then createWindow() end
  local api = A()
  local officer = api.iAmOfficer()
  local id, mode = view, nil
  if syncMode == "probe" and view ~= "probe" then syncMode = "export" end
  if view == "export" or view == "import" then id, syncMode, mode = "sync", view, "mode"
  elseif view == "probe" then id, syncMode, probeText, mode = "sync", "probe", text or "", "text"
  elseif view == "guild" then id = "teams"
  end
  if not id then id = DB().my.tab end
  if not id or not TAB[id] or (TAB[id].officer and not officer and syncMode ~= "probe") then id = "me" end
  window:Show()
  refreshCrest()
  refreshBanner()
  layoutTabs()
  selectTab(id, mode)
  if id == "sync" and (mode == "text" or mode == "mode") then
    local e = TAB.sync.obj and TAB.sync.obj.Edit
    if e and syncMode ~= "import" then e:SetFocus() e:HighlightText() end
  end
end

---------------------------------------------------------------------------
-- minimap button
---------------------------------------------------------------------------
local function placeMinimap(b)
  local angle = math.rad(DB().my.mmAngle or 215)
  b:ClearAllPoints()
  b:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * 80, math.sin(angle) * 80)
end

local function makeMinimap()
  if not Minimap then return end
  local b = CreateFrame("Button", "DalaranSharpMinimapButton", Minimap)
  b:SetSize(32, 32)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  local ic = b:CreateTexture(nil, "ARTWORK")
  ic:SetTexture(ICON)
  ic:SetSize(20, 20)
  ic:SetPoint("CENTER", 0, 1)
  ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  local ring = b:CreateTexture(nil, "OVERLAY")
  ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  ring:SetSize(54, 54)
  ring:SetPoint("TOPLEFT")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  b:RegisterForDrag("LeftButton")
  b:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local cx, cy = GetCursorPosition()
      local s = Minimap:GetEffectiveScale()
      DB().my.mmAngle = math.deg(math.atan2(cy / s - my, cx / s - mx)) % 360
      placeMinimap(self)
    end)
  end)
  b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  b:SetScript("OnClick", function()
    if window and window:IsShown() then window:Hide() else UI.Show() end
  end)
  b:SetScript("OnEnter", function(self)
    tip(self, { "Dalaran Sharp Assistant", "Click to open or close.", "Drag to move this button." })
  end)
  b:SetScript("OnLeave", untip)
  placeMinimap(b)
end

function UI.Init()
  if not DB().my then return end
  pcall(makeMinimap)
  C_Timer.NewTicker(3, function() pcall(UI.Refresh) end)
end
