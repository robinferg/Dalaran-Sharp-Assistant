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

-- inline icons: the game's own art only (class sheet, trade skill icons, ready-check marks)
local PROF_ICON = { alchemy = "Trade_Alchemy", blacksmithing = "Trade_BlackSmithing", cooking = "INV_Misc_Food_15", enchanting = "Trade_Engraving",
  engineering = "Trade_Engineering", firstaid = "Spell_Holy_SealOfSacrifice", fishing = "Trade_Fishing", herbalism = "Trade_Herbalism",
  leatherworking = "Trade_LeatherWorking", mining = "Trade_Mining", skinning = "INV_Misc_Pelt_Wolf_01", tailoring = "Trade_Tailoring" }
local function r0(x) return floor(x + 0.5) end
local function classIcon(class, size)
  size = size or 14
  local k = tostring(class or ""):upper():gsub("%s", "")
  local c = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[k]
  if not c then return "" end
  return string.format("|TInterface\\GLUES\\CHARACTERCREATE\\UI-CHARACTERCREATE-CLASSES:%d:%d:0:0:256:256:%d:%d:%d:%d|t ", size, size, r0(c[1] * 256), r0(c[2] * 256), r0(c[3] * 256), r0(c[4] * 256))
end
local function profIcon(prof, size)
  local k = tostring(prof or ""):lower():gsub("%s", "")
  local f = PROF_ICON[k]
  return f and string.format("|TInterface\\Icons\\%s:%d:%d:0:0:64:64:5:59:5:59|t ", f, size or 14, size or 14) or ""
end
local function roleIcon() return "" end
local function mark(path, size) size = size or 14 return "|T" .. path .. ":" .. size .. ":" .. size .. "|t" end
-- ledger fonts: dark ink on parchment, the quest-title face for headings
local BODY = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
local MORPH = "Fonts\\MORPHEUS.ttf"
if QuestTitleFont and QuestTitleFont.GetFont then
  local ok, file = pcall(QuestTitleFont.GetFont, QuestTitleFont)
  if ok and type(file) == "string" and file ~= "" then MORPH = file end
end
local function mkFont(name, file, size, r, g, b)
  local f = CreateFont(name)
  f:CopyFontObject(GameFontHighlightSmall)
  pcall(f.SetFont, f, file, size, "")
  f:SetTextColor(r, g, b)
  f:SetShadowOffset(0, 0)
  f:SetShadowColor(0, 0, 0, 0)
end
mkFont("DSA_Row", BODY, 12, 0.17, 0.11, 0.05)
mkFont("DSA_Body", BODY, 13, 0.17, 0.11, 0.05)
mkFont("DSA_Small", BODY, 11, 0.40, 0.30, 0.18)
mkFont("DSA_Btn", BODY, 12, 0.20, 0.11, 0.02)
mkFont("DSA_Head", MORPH, 18, 0.30, 0.13, 0.04)
mkFont("DSA_Nav", MORPH, 16, 0.22, 0.13, 0.05)
mkFont("DSA_Title", MORPH, 26, 0.24, 0.11, 0.03)

local function A() return ns.api end
-- the game's own book sounds, and a soft fade, so the ledger feels handled
local SND = { open = "IG_SPELLBOOK_OPEN", close = "IG_SPELLBOOK_CLOSE", page = "IG_ABILITY_PAGE_TURN", click = "IG_MAINMENU_OPTION_CHECKBOX_ON" }
local function snd(k)
  local id = SOUNDKIT and SOUNDKIT[SND[k] or ""]
  if id and PlaySound then pcall(PlaySound, id) end
end
local function fadeIn(frame, secs)
  if UIFrameFadeIn then pcall(UIFrameFadeIn, frame, secs or 0.25, 0, 1) end
end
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
  -- the ledger: cover leather and ribbons from the tabard, trim from its second color
  local function sat(c) return math.max(c[1], c[2], c[3]) - math.min(c[1], c[2], c[3]) end
  local emblemLed = sat(theme.emblem) > 0.15
  local coverBase = emblemLed and theme.emblem or theme.bg
  local trimBase = emblemLed and theme.bg or theme.border
  if sat(trimBase) < 0.12 then trimBase = { 0.92, 0.74, 0.34 } end
  pal.cover = mix(coverBase, { 0, 0, 0 }, 0.52)
  pal.ribbon = mix(coverBase, { 0, 0, 0 }, 0.30)
  local tb = math.max(trimBase[1], trimBase[2], trimBase[3], 0.01)
  pal.gold = mix({ trimBase[1] / tb, trimBase[2] / tb, trimBase[3] / tb }, { 1, 0.86, 0.5 }, 0.35)
  pal.wash = coverBase
  pal.head = "5a2408"
  pal.acc = hex(mix(coverBase, { 0, 0, 0 }, 0.62))
end
buildPalette()

local function gold(t) return "|cff" .. pal.head .. t .. "|r" end
local function acc(t) return "|cff" .. pal.acc .. t .. "|r" end
local GREEN, AMBER, RED, GREY, WHITET = "|cff1f6b2a", "|cff9a5a00", "|cff9c1c1c", "|cff6b5a45", "|cff2b1d0e"
-- status marks are the game's own ready-check icons
local OK_ICON = mark("Interface\\RAIDFRAME\\ReadyCheck-Ready", 14)
local BAD_ICON = mark("Interface\\RAIDFRAME\\ReadyCheck-NotReady", 14)
local WAIT_ICON = mark("Interface\\RAIDFRAME\\ReadyCheck-Waiting", 14)
local MAYBE_ICON = mark("Interface\\COMMON\\Indicator-Yellow", 14)

---------------------------------------------------------------------------
-- small helpers
---------------------------------------------------------------------------
local function classHex(class)
  if not class or class == "" then return "2b1d0e" end
  local key = tostring(class):upper():gsub("%s", "")
  local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[key]
  if c and c.r then return hex({ c.r * 0.55, c.g * 0.55, c.b * 0.55 }) end
  return "2b1d0e"
end
local function cname(name, class) return "|cff" .. classHex(class) .. name .. "|r" end

local ROLE_TAG = { Tank = "|cff1f4f9cTank|r", Healer = "|cff1f6b2aHealer|r", DPS = "|cff9c1c1cDPS|r" }

-- the Hub's calendar, read as days: who raids when, and who is away
local function dayKey(t) return date("%Y-%m-%d", t) end
local function niceDay(t) return date("%a %d %b", t) end
local function teamsOn(hub, t)
  local dow, out = date("%a", t), {}
  for _, tm in ipairs(hub.teams or {}) do
    for d in tostring(tm.name or ""):gmatch("[^/]+") do if d == dow then out[#out + 1] = tm.name end end
  end
  return out
end
local function awayOn(hub, key)
  local out = {}
  for _, z in ipairs(hub.away or {}) do if z.from <= key and key <= z.to then out[#out + 1] = z end end
  return out
end
local function hubClass(hub, name)
  local r = hub.byName and hub.byName[name]
  return (r and r.class and r.class ~= "" and r.class) or (hub.classes and hub.classes[name]) or nil
end
local function nextRaid(hub, team)
  for i = 0, 13 do
    local t = time() + i * 86400
    for _, n in ipairs(teamsOn(hub, t)) do if n == team then return t, i end end
  end
end
local function signupFor(hub, t)
  local key = dayKey(t)
  for _, ev in ipairs(hub.signups or {}) do if (ev.at or 0) > 0 and dayKey(ev.at) == key then return ev end end
end
local function nextSignup(hub)
  local best
  for _, ev in ipairs(hub.signups or {}) do
    if (ev.at or 0) > time() - 6 * 3600 and (not best or ev.at < best.at) then best = ev end
  end
  return best
end
local SIGN_TEXT = { yes = "signed up", maybe = "tentative", no = "declined" }
-- officers, raid leaders and lead assistants
local function isLead(hub)
  local api = A()
  if api.iAmOfficer() then return true end
  local me = api.me()
  for _, tm in ipairs(hub and hub.teams or {}) do
    for _, n in ipairs(tm.leads or {}) do if n == me then return true end end
    for _, n in ipairs(tm.assists or {}) do if n == me then return true end end
  end
  return false
end
local function groupSet()
  local set = {}
  if IsInRaid and IsInRaid() then
    for i = 1, (GetNumGroupMembers and GetNumGroupMembers() or 0) do
      local n = A().canon((GetRaidRosterInfo(i)))
      if n then set[n] = true end
    end
  end
  return set
end
local function teamMembers(hub, team)
  local out = {}
  for _, r in ipairs(hub.roster or {}) do if r.team == team then out[#out + 1] = r end end
  table.sort(out, function(a, b)
    if (a.group or 9) ~= (b.group or 9) then return (a.group or 9) < (b.group or 9) end
    return (a.name or "") < (b.name or "")
  end)
  return out
end
local function plusTag(hub, name)
  local n = hub and hub.plus and hub.plus[name]
  return (n and n > 0) and ("  " .. AMBER .. "+" .. n .. "|r") or ""
end
local function inDays(i) return i == 0 and "tonight" or i == 1 and "tomorrow" or ("in " .. i .. " days") end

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

-- a stamped plate in the tabard's trim color: left cap, stretched middle, right cap
local plates = {}
local function makeButton(parent, w, h)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, h or 24)
  b.L, b.M, b.R = b:CreateTexture(nil, "BACKGROUND"), b:CreateTexture(nil, "BACKGROUND"), b:CreateTexture(nil, "BACKGROUND")
  b.L:SetPoint("TOPLEFT") b.L:SetPoint("BOTTOMLEFT") b.L:SetWidth(10)
  b.R:SetPoint("TOPRIGHT") b.R:SetPoint("BOTTOMRIGHT") b.R:SetWidth(10)
  b.M:SetPoint("TOPLEFT", b.L, "TOPRIGHT") b.M:SetPoint("BOTTOMRIGHT", b.R, "BOTTOMLEFT")
  local function art(state)
    local f = MEDIA .. state
    b.L:SetTexture(f) b.M:SetTexture(f) b.R:SetTexture(f)
    b.L:SetTexCoord(0, 0.08, 0, 1) b.M:SetTexCoord(0.08, 0.92, 0, 1) b.R:SetTexCoord(0.92, 1, 0, 1)
  end
  function b:Tint()
    local c = self.locked and pal.ribbon or pal.gold
    for _, t in ipairs({ self.L, self.M, self.R }) do t:SetVertexColor(c[1], c[2], c[3], 1) end
    if self.locked then self.label:SetTextColor(1, 0.93, 0.75) else self.label:SetTextColor(0.20, 0.11, 0.02) end
  end
  art("gbtn_n")
  b.label = b:CreateFontString(nil, "OVERLAY", "DSA_Btn")
  b.label:SetPoint("CENTER", 0, 0)
  function b:SetText(t) self.label:SetText(t) end
  b:SetScript("OnEnter", function(s) if s:IsEnabled() then art("gbtn_h") end end)
  b:SetScript("OnLeave", function() art("gbtn_n") end)
  b:SetScript("OnMouseDown", function(s) if s:IsEnabled() then art("gbtn_d") s.label:SetPoint("CENTER", 0, -1) snd("click") end end)
  b:SetScript("OnMouseUp", function(s) art("gbtn_n") s.label:SetPoint("CENTER", 0, 0) end)
  local oldEnable, oldDisable = b.Enable, b.Disable
  function b:Enable() oldEnable(self) self:SetAlpha(1) end
  function b:Disable() oldDisable(self) self:SetAlpha(0.45) end
  function b:LockHighlight() self.locked = true self:Tint() end
  function b:UnlockHighlight() self.locked = false self:Tint() end
  b:Tint()
  plates[#plates + 1] = b
  return b
end

local function button(parent, text, w, onClick, h)
  local b = makeButton(parent, w, h or 24)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

local function label(parent, font, justify)
  local f = parent:CreateFontString(nil, "OVERLAY", font or "DSA_Body")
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
      r.hl:SetTexture(WHITE)
      r.hl:SetVertexColor(0.35, 0.2, 0.05, 0.14)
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
    if opts.bar then
      if not r.bar then
        r.bar = CreateFrame("StatusBar", nil, r)
        r.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
        r.bar:SetHeight(13)
        r.barBg = r.bar:CreateTexture(nil, "BACKGROUND")
        r.barBg:SetTexture(WHITE)
        r.barBg:SetVertexColor(0.25, 0.16, 0.06, 0.28)
        r.barBg:SetPoint("TOPLEFT", -1, 1)
        r.barBg:SetPoint("BOTTOMRIGHT", 1, -1)
        r.barText = r.bar:CreateFontString(nil, "OVERLAY", "DSA_Small")
        r.barText:SetPoint("CENTER", 0, 0)
        r.barText:SetTextColor(1, 0.95, 0.8)
        r.barText:SetShadowOffset(1, -1)
        r.barText:SetShadowColor(0, 0, 0, 0.9)
      end
      r.bar:ClearAllPoints()
      r.bar:SetPoint("LEFT", r, "LEFT", opts.bar.x, 0)
      r.bar:SetWidth(opts.bar.w)
      r.bar:SetMinMaxValues(0, math.max(1, opts.bar.max or 1))
      r.bar:SetValue(math.min(opts.bar.val or 0, opts.bar.max or 1))
      local full = (opts.bar.val or 0) >= (opts.bar.max or 1)
      local c = full and pal.ribbon or { 0.55, 0.40, 0.18 }
      r.bar:SetStatusBarColor(c[1], c[2], c[3], 1)
      r.barText:SetText((opts.bar.val or 0) .. " / " .. (opts.bar.max or 0))
      r.bar:Show()
    elseif r.bar then
      r.bar:Hide()
    end
    if opts.btn then
      if not r.btn then
        r.btn = makeButton(r, 104, 22)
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
    if r.line then r.line:Hide() end
    if opts.bg then
      setColor(r.bg, opts.bg, opts.bgA or 1)
    elseif self.n % 2 == 0 then
      setColor(r.bg, { 0.3, 0.18, 0.05 }, 0.07)
    else
      setColor(r.bg, { 0, 0, 0 }, 0)
    end
    for i, c in ipairs(cols) do
      local fs = r.fs[i]
      if not fs then
        fs = r:CreateFontString(nil, "OVERLAY", "DSA_Row")
        fs:SetWordWrap(false)
        r.fs[i] = fs
      end
      fs:SetFontObject(_G[c.font or "DSA_Row"] or DSA_Row)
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
        r.subfs = r:CreateFontString(nil, "OVERLAY", "DSA_Row")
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
    self.y = self.y + (self.y > 0 and 8 or 0)
    local r = self:Row(30, { { x = 6, w = 400, t = gold(text), font = "DSA_Head" }, { right = 10, w = 300, t = sub and (GREY .. sub .. "|r") or "", j = "RIGHT", font = "DSA_Small" } }, { bg = { 0, 0, 0 }, bgA = 0 })
    if not r.line then
      r.line = r:CreateTexture(nil, "ARTWORK")
      r.line:SetTexture(MEDIA .. "inkline")
      r.line:SetHeight(3)
      r.line:SetPoint("BOTTOMLEFT", 0, 0)
      r.line:SetPoint("BOTTOMRIGHT", 0, 0)
    end
    r.line:Show()
    r:EnableMouse(false)
    return r
  end

  function L:Note(text, h)
    local r = self:Row(h or 22, { { x = 8, w = math.max(240, (self.child:GetWidth() or 560) - 16), t = text } })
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
local W, H = 1100, 660
local HDR = { me = "hdr_me", members = "hdr_members", teams = "hdr_teams", crafters = "hdr_crafters", raids = "hdr_raids", sync = "hdr_sync", help = "hdr_help" }
local window, tabs, tabButtons, current
local native, tabTemplate = false, nil
local flashText, flashUntil

local function flash(msg, bad)
  if not window then return end
  window.flash:SetText((bad and RED or GREEN) .. msg .. "|r")
  if window.quip then window.quip:Hide() end
  flashUntil = time() + 8
end
UI.Flash = flash

local function refreshBanner()
  if not window then return end
  local rank = select(2, GetGuildInfo and GetGuildInfo("player"))
  if window.sideState then
    local off = DB().my and DB().my.paused
    window.sideState:SetText(off and (RED .. "Sharing OFF|r") or (GREEN .. "Sharing ON|r"))
  end
  window.subText:SetText((rank and (rank .. "  |  ") or "") .. (A().iAmOfficer() and "Officer" or "Member") .. "  |  " .. A().me())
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
  sc(f.cover, pal.cover, 1)
  for _, t in ipairs(f.goldBits or {}) do setColor(t, pal.gold, t.a or 1) end
  for _, b in ipairs(plates) do b:Tint() end
  for _, t in ipairs(tabButtons or {}) do
    if t:IsShown() then
      local on = t.id == current
      t.ribbon:SetShown(on)
      setColor(t.ribbon, pal.ribbon, 1)
      if on then t.text:SetTextColor(1, 0.93, 0.75) t.num:SetTextColor(1, 0.86, 0.55) else t.text:SetTextColor(0.22, 0.13, 0.05) t.num:SetTextColor(0.45, 0.34, 0.2) end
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
  title = "My Page",
  icon = "badge_officer",
  live = true,
  build = function(content)
    local top = mkTop(content, 118)
    top:ClearAllPoints()
    top:SetPoint("TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", -236, 0)
    -- a portrait plate with the character in 3D; drag to turn
    local plate = CreateFrame("Frame", nil, content, "BackdropTemplate")
    plate:SetPoint("TOPRIGHT", 0, 0)
    plate:SetSize(220, 330)
    plate:SetBackdrop({ bgFile = WHITE, edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    plate:SetBackdropColor(0.16, 0.11, 0.06, 0.55)
    plate:SetBackdropBorderColor(0.45, 0.33, 0.18, 1)
    local model
    pcall(function()
      model = CreateFrame("PlayerModel", nil, plate)
      model:SetPoint("TOPLEFT", 6, -6)
      model:SetPoint("BOTTOMRIGHT", -6, 44)
      model.face = 0.35
      model:EnableMouse(true)
      model:SetScript("OnMouseDown", function(m) m.drag = GetCursorPosition() end)
      model:SetScript("OnMouseUp", function(m) m.drag = nil end)
      model:SetScript("OnUpdate", function(m)
        if m.drag then
          local x = GetCursorPosition()
          m.face = m.face + (x - m.drag) * 0.012
          m.drag = x
          m:SetFacing(m.face)
        end
      end)
      model:SetScript("OnEnter", function(m) tip(m, { "Your character", "Drag left or right to turn." }) end)
      model:SetScript("OnLeave", untip)
    end)
    local plateName = label(plate, "DSA_Head", "CENTER")
    plateName:SetPoint("BOTTOM", 0, 22)
    plateName:SetTextColor(1, 0.9, 0.62)
    local plateSub = label(plate, "DSA_Small", "CENTER")
    plateSub:SetPoint("BOTTOM", 0, 8)
    plateSub:SetTextColor(0.9, 0.82, 0.62)
    local box = CreateFrame("Frame", nil, top, "BackdropTemplate")
    box:SetPoint("TOPLEFT", 0, 0)
    box:SetPoint("TOPRIGHT", 0, 0)
    box:SetHeight(64)
    box:SetBackdrop({ bgFile = WHITE, edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    box:SetBackdropColor(0.3, 0.18, 0.05, 0.10)
    box:SetBackdropBorderColor(0.45, 0.33, 0.18, 1)
    box.bar = solid(box, "BORDER", pal.row, 1)
    box.bar:SetPoint("TOPLEFT", 4, -4)
    box.bar:SetPoint("BOTTOMLEFT", 4, 4)
    box.bar:SetWidth(4)
    box.title = label(box, "DSA_Head")
    box.title:SetPoint("TOPLEFT", 16, -10)
    box.title:SetPoint("RIGHT", -10, 0)
    box.sub = label(box, "DSA_Row")
    box.sub:SetPoint("TOPLEFT", box.title, "BOTTOMLEFT", 0, -5)
    box.sub:SetPoint("RIGHT", -10, 0)
    box.sub:SetWordWrap(true)

    local info = label(top, "DSA_Body")
    info:SetPoint("TOPLEFT", 4, -74)
    info:SetPoint("RIGHT", -4, 0)

    local share = button(top, "Share now", 100, function()
      A().shareNow()
      flash("Sent. Officers who are online will confirm in a few seconds.")
    end)
    share:SetPoint("TOPLEFT", 4, -92)
    local rl = label(top, "DSA_Small")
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
    L.sf:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -260, 0)
    local modelSet
    return {
      Refresh = function()
        local api, db = A(), DB()
        api.scanSelf()
        if model and not modelSet then
          modelSet = pcall(function() model:SetUnit("player") model:SetFacing(model.face) end)
        end
        local p = db.profiles[api.me()] or {}
        local color, head, sub = deliveryStatus()
        local c = (color == GREEN) and { 0.2, 0.75, 0.45 } or { 0.95, 0.65, 0.2 }
        box.bar:SetVertexColor(c[1], c[2], c[3], 1)
        box.title:SetText(((color == GREEN) and OK_ICON or WAIT_ICON) .. "  " .. color .. head .. "|r")
        box.sub:SetText(sub)
        local className = (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[p.class or ""]) or ((p.class or ""):sub(1, 1) .. (p.class or ""):sub(2):lower())
        local spec = p.spec or ""
        if spec:lower() == className:lower() then spec = "" end
        info:SetText(string.format("%s%s   %s   Item level %s", classIcon(p.class, 16), cname(api.me(), p.class), ROLE_TAG[p.role] or "", tostring(p.ilvl or "?")))
        plateName:SetText(api.me())
        plateSub:SetText(string.format("Level %s %s%s", tostring(p.level or "?"), spec ~= "" and (spec .. " ") or "", className))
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
            mark, status = RED .. "!|r", RED .. "not read yet: open it once|r"
          else
            local age = time() - prof.checked
            if age > api.staleDays * 86400 then
              mark, status = AMBER .. "!|r", AMBER .. "read " .. ago(prof.checked) .. ": reopen it|r"
            else
              mark, status = OK_ICON, GREEN .. "read " .. ago(prof.checked) .. "|r"
            end
          end
          L:Row(26, {
            { x = 6, w = 20, t = mark, font = "DSA_Body" },
            { x = 26, w = 130, t = profIcon(name, 16) .. WHITET .. name .. "|r", font = "DSA_Body" },
            { x = 292, w = 76, t = n > 0 and (n .. " recipes") or "" },
            { x = 370, w = 150, t = status },
          }, { bar = { x = 160, w = 120, val = prof.skill or 0, max = prof.max or 0 } })
        end
        local hub = api.hub()
        local mine = hub and hub.byName and hub.byName[api.me()]
        if mine then
          L:Header("My raid", (mine.team and mine.team ~= "") and mine.team or "no team yet")
          if mine.team and mine.team ~= "" then
            local leads = {}
            for _, tm in ipairs(hub.teams or {}) do if tm.name == mine.team then leads = tm.leads or {} end end
            L:Row(22, { { x = 8, w = 110, t = GREY .. "Place|r" }, { x = 120, w = 400, t = WHITET .. "Group " .. tostring(mine.group or "?") .. "|r   " .. (ROLE_TAG[mine.role] or (mine.role or "")) .. "   " .. GREY .. (mine.spec or "") .. "|r" } })
            if #leads > 0 then L:Row(22, { { x = 8, w = 110, t = GREY .. "Led by|r" }, { x = 120, w = 400, t = WHITET .. table.concat(leads, " and ") .. "|r" } }) end
            local t, i = nextRaid(hub, mine.team)
            if t then
              L:Row(22, { { x = 8, w = 110, t = GREY .. "Next raid|r" }, { x = 120, w = 400, t = WHITET .. niceDay(t) .. "|r   " .. acc(inDays(i)) } })
              local gone = {}
              for _, z in ipairs(awayOn(hub, dayKey(t))) do
                local r = hub.byName[z.name]
                if r and r.team == mine.team then gone[#gone + 1] = z.name end
              end
              L:Row(22, { { x = 8, w = 110, t = GREY .. "Away that night|r" }, { x = 120, w = 400, t = #gone > 0 and (RED .. table.concat(gone, ", ") .. "|r") or (GREEN .. "nobody on the calendar|r") } })
            end
          end
          local myPlus = hub.plus and hub.plus[api.me()]
          if myPlus and myPlus > 0 then
            L:Row(22, { { x = 8, w = 110, t = GREY .. "Loot +1s|r" }, { x = 120, w = 400, t = AMBER .. "+" .. myPlus .. "|r  " .. GREY .. "from Gargul|r" } }, { tip = { "Loot +1s", "Each main-spec item you win adds one. A higher +1 means others roll ahead of you." } })
          end
          local jobs = 0
          for _, a in ipairs(hub.assignments or {}) do
            if a.team == mine.team then
              for _, j in ipairs(a.jobs or {}) do
                if j.name == api.me() or (mine.nick and mine.nick ~= "" and j.name == mine.nick) then
                  if jobs == 0 then L:Header("My assignments", a.raid) end
                  jobs = jobs + 1
                  L:Row(22, { { x = 8, w = 150, t = acc(a.boss or "") }, { x = 160, w = 370, t = WHITET .. (j.text or "") .. "|r" } }, { tip = { a.boss or "Assignment", j.text or "" } })
                end
              end
            end
          end
          local craft = {}
          for _, k in ipairs(hub.crafters or {}) do
            if k.name == api.me() then craft[#craft + 1] = k.prof .. ((k.spec and k.spec ~= "") and (" (" .. k.spec .. ")") or "") end
          end
          if #craft > 0 then L:Row(22, { { x = 8, w = 110, t = GREY .. "Guild crafter|r" }, { x = 120, w = 400, t = WHITET .. table.concat(craft, ", ") .. "|r" } }) end
        end
        L:Header("How this works")
        L:Note("1. This addon quietly sends your professions, recipes and item level to the guild officers.")
        L:Note("2. The banner above turns green when an officer confirms they got it.")
        L:Note("3. Learn a recipe and it updates on its own.")
        L:Note("4. Nothing else leaves the game. Gear comes from Warcraft Logs.")
        L:Finish()
      end,
    }
  end,
}

---------------------------------------------------------------------------
-- tab: Members (everyone in the guild, and who is using the addon)
---------------------------------------------------------------------------
local memFilter, memSearch, memPick = "all", "", nil
local function invite(name)
  if C_PartyInfo and C_PartyInfo.InviteUnit then pcall(C_PartyInfo.InviteUnit, name) elseif InviteUnit then pcall(InviteUnit, name) end
end

TAB.members = {
  label = "Members",
  title = "The Roster",
  icon = "role_tank",
  officer = true,
  build = function(content)
    local top = mkTop(content, 58)
    local search = CreateFrame("EditBox", nil, top, "InputBoxTemplate")
    search:SetSize(180, 22)
    search:SetPoint("TOPLEFT", 8, -4)
    search:SetAutoFocus(false)
    local sl = label(top, "DSA_Small")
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
    mkFilter("all", "Level 60", 80)
    mkFilter("online", "Online", 70)
    mkFilter("raid", "Raid ready", 90)
    mkFilter("missing", "No addon data", 110)
    local summary = label(top, "DSA_Row", "RIGHT")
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
        local roster = {}
        for _, m in ipairs(db.roster or {}) do if (m.level or 0) >= 60 then roster[#roster + 1] = m end end -- level 60s only
        local list, withData, onlineN = {}, 0, 0
        for _, m in ipairs(roster) do
          local prof = db.profiles[m.name]
          local isOn = api.online()[m.name]
          if prof then withData = withData + 1 end
          if isOn then onlineN = onlineN + 1 end
          local ok = true
          if memFilter == "online" then ok = isOn
          elseif memFilter == "raid" then ok = prof and (prof.ilvl or 0) > 0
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
        local picked
        if memPick then for _, m in ipairs(roster) do if m.name == memPick then picked = m end end end
        if picked then
          local m, prof = picked, db.profiles[picked.name]
          local isOn = api.online()[m.name]
          local cls = tostring(m.class or "")
          cls = cls:sub(1, 1):upper() .. cls:sub(2):lower()
          L:Row(26, { { x = 6, w = 300, t = acc("<  Back to the roster"), font = "DSA_Body" } }, { click = function() memPick = nil snd("page") UI.Refresh(true) end })
          L:Row(40, { { x = 6, w = 500, t = classIcon(m.class, 28) .. " " .. cname(m.name, m.class), font = "DSA_Title" } }, { bg = { 0, 0, 0 }, bgA = 0 })
          L:Note(string.format("Level %s %s   %s%s|r   %s", tostring(m.level or "?"), cls, GREY, m.rank or "", isOn and (GREEN .. "online now|r") or (GREY .. "offline|r")))
          L:Note((prof and (prof.role and (ROLE_TAG[prof.role] or prof.role) .. "   " or "") or "") .. "Item level " .. ((prof and (prof.ilvl or 0) > 0) and tostring(prof.ilvl) or (GREY .. "unknown|r")))
          L:Note(GREY .. ((m.note and m.note ~= "") and ("Guild note: " .. m.note) or "No guild note.") .. "|r")
          L:Row(30, { { x = 8, w = 300, t = "Send a whisper" } }, { btn = { text = "Whisper", fn = function() whisper(m.name) end } })
          L:Row(30, { { x = 8, w = 300, t = isOn and "Invite to your group" or (GREY .. "Invite to your group (offline)|r") } }, { btn = { text = "Invite", enabled = isOn and true or false, fn = function() invite(m.name) flash("Invited " .. m.name .. ".") end } })
          local hub = api.hub()
          local hr = hub and hub.byName and hub.byName[m.name]
          if hr then
            L:Header("Raid", (hr.team and hr.team ~= "") and hr.team or "no team")
            L:Row(22, { { x = 8, w = 110, t = GREY .. "Place|r" }, { x = 120, w = 500, t = WHITET .. ((hr.team and hr.team ~= "") and ("Group " .. tostring(hr.group or "?")) or "Not on a team") .. "|r   " .. (ROLE_TAG[hr.role] or (hr.role or "")) .. "   " .. GREY .. (hr.spec or "") .. "|r" } })
            L:Row(22, { { x = 8, w = 110, t = GREY .. "Status|r" }, { x = 120, w = 500, t = WHITET .. (hr.status or "") .. "|r" .. ((hr.main and hr.main ~= "") and ("   " .. GREY .. "alt of " .. hr.main .. "|r") or "") } })
            local alts = {}
            for _, r in ipairs(hub.roster or {}) do
              if r.main and r.main ~= "" and (r.main == m.name or (hr.nick and hr.nick ~= "" and r.main == hr.nick)) then alts[#alts + 1] = r.name end
            end
            if #alts > 0 then L:Row(22, { { x = 8, w = 110, t = GREY .. "Alts|r" }, { x = 120, w = 500, t = WHITET .. table.concat(alts, ", ") .. "|r" } }) end
            local today, gone = dayKey(time()), {}
            for _, z in ipairs(hub.away or {}) do
              if z.name == m.name and z.to >= today then gone[#gone + 1] = z.from .. (z.to ~= z.from and (" to " .. z.to) or "") .. ((z.note ~= "") and (" (" .. z.note .. ")") or "") end
            end
            local po = hub.plus and hub.plus[m.name]
            L:Row(22, { { x = 8, w = 110, t = GREY .. "Loot +1s|r" }, { x = 120, w = 500, t = (po and po > 0) and (AMBER .. "+" .. po .. "|r  " .. GREY .. "from Gargul|r") or (GREY .. "none|r") } })
            L:Row(22, { { x = 8, w = 110, t = GREY .. "Time away|r" }, { x = 120, w = 500, t = #gone > 0 and (AMBER .. table.concat(gone, "; ") .. "|r") or (GREY .. "nothing on the calendar|r") } })
          end
          L:Header("Professions", prof and "shared by their addon" or nil)
          local pn = {}
          for pname, info in pairs(prof and prof.profs or {}) do if (info.skill or 0) > 0 then pn[#pn + 1] = pname end end
          table.sort(pn)
          if not prof then L:Note(GREY .. "No addon data yet. They need the addon installed and to log in once.|r")
          elseif #pn == 0 then L:Note(GREY .. "No professions on record.|r") end
          for _, pname in ipairs(pn) do
            local info = prof.profs[pname]
            local n = info.recipes and #info.recipes or 0
            L:Row(26, {
              { x = 8, w = 150, t = profIcon(pname, 16) .. WHITET .. pname .. "|r", font = "DSA_Body" },
              { x = 300, w = 200, t = n > 0 and (n .. " recipes on record") or "" },
            }, { bar = { x = 164, w = 124, val = info.skill or 0, max = info.max or 300 } })
          end
          L:Finish()
          return
        end
        L:Row(22, {
          { x = 28, w = 190, t = gold("Name") }, { x = 220, w = 40, t = gold("Lvl") }, { x = 262, w = 90, t = gold("Rank") },
          { x = 354, w = 70, t = gold("Item lvl") }, { x = 428, w = 300, t = gold("Professions") },
        }, { bg = pal.wash, bgA = 0.16 })
        local shown = 0
        for _, e in ipairs(list) do
          shown = shown + 1
          if shown > 300 then break end
          local m, prof = e.m, e.prof
          local profs = {}
          for pname, info in pairs(prof and prof.profs or {}) do
            if not api.noWindow[pname] and (info.skill or 0) > 0 then profs[#profs + 1] = profIcon(pname, 13) .. pname .. " " .. (info.skill or 0) end
          end
          table.sort(profs)
          L:Row(22, {
            { x = 8, w = 16, t = e.on and OK_ICON or "" },
            { x = 28, w = 190, t = classIcon(m.class, 16) .. cname(m.name, m.class) },
            { x = 220, w = 40, t = tostring(m.level or "") },
            { x = 262, w = 90, t = GREY .. (m.rank or "") .. "|r" },
            { x = 354, w = 70, t = prof and (prof.ilvl and prof.ilvl > 0 and tostring(prof.ilvl) or "") or (GREY .. "—|r") },
            { x = 428, w = 300, t = #profs > 0 and table.concat(profs, ", ") or (prof and "" or (GREY .. "no addon data yet|r")) },
          }, { click = function() memPick = m.name snd("page") UI.Refresh(true) end, tip = { m.name, "Click to open their page.", (m.note and m.note ~= "") and ("Note: " .. m.note) or "No guild note." } })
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
  title = "Raid Teams",
  icon = "class_warrior",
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
        }, { bg = pal.wash, bgA = 0.16 })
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
  local all, stamp = api.crafterProfiles()
  if recipeIndex and indexStamp == stamp then return recipeIndex end
  local idx = {}
  for who, p in pairs(all) do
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
local craftPick

-- A clickable link to the recipe: the item it makes when we know it, otherwise the recipe spell itself.
local function recipeLink(e)
  local ri = A().recipeInfo(e.id) or {}
  if ri.item then
    local nm = A().itemName(ri.item) or e.name
    return "|cff2b1d0e|Hitem:" .. ri.item .. "::::::::|h[" .. nm .. "]|h|r"
  elseif e.id then
    return "|cff1f4f9c|Hspell:" .. e.id .. "|h[" .. e.name .. "]|h|r"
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
  title = "Guild Crafters",
  icon = "prof_blacksmithing",
  build = function(content)
    local top = mkTop(content, 34)
    local search = CreateFrame("EditBox", nil, top, "InputBoxTemplate")
    search:SetSize(230, 22)
    search:SetPoint("TOPLEFT", 14, -6)
    search:SetAutoFocus(false)
    local sl = label(top, "DSA_Small")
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
    local cbl = label(top, "DSA_Small")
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
        { x = 52, w = 360, t = WHITET .. e.name .. "|r", font = "DSA_Body", y = 8 },
        { x = 420, w = 150, t = profIcon(e.prof, 14) .. GREY .. e.prof .. "|r", j = "RIGHT" },
      }, {
        icon = ri.icon or "Interface\\Icons\\INV_Misc_QuestionMark",
        sub = whoText(e.who), subX = 52, subW = 520,
        tipFn = recipeTip(e),
        click = function() craftPick = e snd("page") UI.Refresh(true) end,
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
        if (search:GetText() or ""):lower() ~= (craftSearch or "") and not search:HasFocus() then search:SetText(craftSearch or "") end
        L:Reset()
        if craftPick then
          local e = craftPick
          local ri = api.recipeInfo(e.id) or {}
          L:Row(26, { { x = 6, w = 300, t = acc("<  Back to the recipes"), font = "DSA_Body" } }, { click = function() craftPick = nil snd("page") UI.Refresh(true) end })
          L:Row(52, { { x = 60, w = 560, t = WHITET .. e.name .. "|r", font = "DSA_Title" } }, { icon = ri.icon or "Interface\\Icons\\INV_Misc_QuestionMark", tipFn = recipeTip(e), bg = { 0, 0, 0 }, bgA = 0 })
          L:Note(profIcon(e.prof, 14) .. GREY .. e.prof .. "   Hover the recipe above for what it makes and what it needs.|r")
          local who = {}
          for _, w in ipairs(e.who or {}) do who[#who + 1] = w end
          table.sort(who, function(a, b)
            local ao, bo = api.online()[a.name] and 1 or 0, api.online()[b.name] and 1 or 0
            if ao ~= bo then return ao > bo end
            return (a.skill or 0) > (b.skill or 0)
          end)
          L:Header("Who makes it", #who .. (#who == 1 and " crafter" or " crafters"))
          for _, w in ipairs(who) do
            local on = api.online()[w.name]
            L:Row(28, {
              { x = 8, w = 18, t = on and OK_ICON or "" },
              { x = 30, w = 230, t = classIcon(w.class, 16) .. cname(w.name, w.class), font = "DSA_Body" },
              { x = 400, w = 120, t = on and (GREEN .. "online now|r") or (GREY .. "offline|r") },
            }, { bar = { x = 266, w = 120, val = w.skill or 0, max = 300 }, btn = { text = "Ask", enabled = on and true or false, fn = function() whisperCrafter(w.name, e) end } })
          end
          L:Finish()
          return
        end
        local searching = craftSearch and #craftSearch >= 2
        if searching or craftProf or onlineOnly then
          if craftProf then
            local r = L:Row(26, { { x = 8, w = 400, t = acc("<  All professions") .. "   " .. GREY .. "(" .. craftProf .. ")|r", font = "DSA_Body" } }, { click = function() craftProf = nil UI.Refresh(true) end })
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
          for who, p in pairs((api.crafterProfiles())) do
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
            L:Note(api.iAmOfficer() and "Members share their recipes by opening each profession window once." or "The guild's recipe list arrives by itself while an officer is online. It can take a few minutes the first time.")
          else
            L:Header("Who crafts what", "click a profession to browse its recipes")
            for _, pname in ipairs(order) do
              L:Row(44, {
                { x = 10, w = 200, t = acc(pname), font = "DSA_Body" },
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
  icon = "role_dps",
  officer = true,
  build = function(content)
    local top = mkTop(content, 34)
    local snap = button(top, "Log attendance now", 160, function()
      local api = A()
      if api.logAttendance("Manual check", false, true) then flash("Attendance logged for " .. GetNumGroupMembers() .. " raiders.") else flash("You need to be in a raid group (not a battleground).", true) end
      UI.Refresh(true)
    end)
    snap:SetPoint("TOPLEFT", 4, -4)
    local note = label(top, "DSA_Row")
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
  icon = "prof_engineering",
  live = true,
  officer = true,
  build = function(content)
    local top = mkTop(content, 150)
    local status = label(top, "DSA_Body")
    status:SetPoint("TOPLEFT", 4, -4)
    status:SetPoint("RIGHT", -4, 0)
    status:SetHeight(34)
    status:SetJustifyV("TOP")
    status:SetWordWrap(true)
    local bExport = button(top, "Send to sheet", 150, function() syncMode = "export" UI.Refresh(true, "mode") end)
    bExport:SetPoint("TOPLEFT", 4, -46)
    local bImport = button(top, "Load from sheet", 150, function() syncMode = "import" UI.Refresh(true, "mode") end)
    bImport:SetPoint("LEFT", bExport, "RIGHT", 6, 0)
    local steps = label(top, "DSA_Row")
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
    edit:SetFontObject(ChatFontSmall or DSA_Row)
    edit:SetWidth(640)
    edit:SetMaxLetters(0)
    edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    sf:SetScript("OnSizeChanged", function(_, w) if w and w > 30 then edit:SetWidth(w - 4) end end)
    sf:SetScrollChild(edit)
    local boxFrame = CreateFrame("Frame", nil, content, "BackdropTemplate")
    boxFrame:SetPoint("TOPLEFT", sf, "TOPLEFT", -6, 6)
    boxFrame:SetPoint("BOTTOMRIGHT", sf, "BOTTOMRIGHT", 26, -6)
    boxFrame:SetBackdrop({ bgFile = WHITE, edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    boxFrame:SetBackdropColor(0.10, 0.07, 0.04, 0.88)
    boxFrame:SetBackdropBorderColor(0.45, 0.33, 0.18, 1)
    boxFrame:SetFrameLevel(math.max(0, (sf:GetFrameLevel() or 1) - 1))

    local act = button(content, "Select all", 190, function()
      local api = A()
      if syncMode == "import" then
        local ok, err = api.importSheet(edit:GetText() or "")
        if ok then
          api.announceHub()
          local hub = api.hub()
          flash("Loaded: " .. #hub.roster .. " players, " .. #hub.teams .. " teams. The rest of the guild gets it automatically.")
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
  icon = "maybe",
  build = function(content)
    local L = mkList(content, 0)
    return {
      Refresh = function()
        local api = A()
        L:Reset()
        L:Header("What this addon does")
        L:Note("Everyone who runs it quietly shares professions, recipes and item level with the guild officers.")
        L:Note("Officers use that to see who is ready to raid and to plan teams.")
        L:Note("The Crafters tab shows everyone who can craft what, with a button to whisper a crafter who is online.")
        L:Note("It only works for members of " .. api.guildName .. ".")
        L:Header("Is it working?")
        L:Note("Open the Me tab. A green banner means an officer has your latest info.")
        L:Note("Amber means it is on its way, or no officer is online yet. It sends by itself; you can leave it.")
        L:Note("Press Share now on the Me tab if you want to hurry it.")
        L:Header("Keeping recipes up to date")
        L:Note("Open each profession window once (your professions book, then click the profession).")
        L:Note("After that, new recipes are picked up by themselves. Fishing, Herbalism and Skinning need nothing.")
        L:Header("Minimap button")
        local hidden = DB().my.mmHidden
        L:Row(30, { { x = 8, w = 520, t = hidden and "The minimap button is hidden. /dsa still opens this ledger." or "The minimap button is showing. Left-click it to open this ledger." } },
          { btn = { text = hidden and "Show it" or "Hide it", fn = function()
            DB().my.mmHidden = (not DB().my.mmHidden) or nil
            UI.Minimap()
            flash(DB().my.mmHidden and "Minimap button hidden." or "Minimap button shown.")
            UI.Refresh(true)
          end } })
        L:Header("Commands")
        L:Note(acc("/dsa") .. "  open or close this window        " .. acc("/dsa minimap") .. "  hide or show the minimap button")
        L:Note(acc("/dsa role tank|healer|dps") .. "  set your role")
        L:Note(acc("/dsa spec <name>") .. "  set your spec        " .. acc("/dsa main <character>") .. "  mark this character as an alt")
        if api.iAmOfficer() then
          L:Note(acc("/dsa snap") .. "  log raid attendance now        " .. acc("/dsa probe") .. "  report what this game client supports")
          L:Header("Officers")
          L:Note("The Sync tab moves data to and from the Guild Hub spreadsheet, with numbered steps.")
          L:Note("Only one officer needs to load the sheet. Everyone else in the guild receives it automatically.")
          L:Note("With the desktop helper running, the Hub's data loads by itself each time you log in or reload.")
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
---------------------------------------------------------------------------
-- tab: Reports (a bug or a request, straight from the game)
---------------------------------------------------------------------------
local repKind = "bug"
TAB.report = {
  label = "Reports",
  title = "Suggestion Box",
  live = true,
  build = function(content)
    local top = mkTop(content, 232)
    local intro = label(top, "DSA_Body")
    intro:SetPoint("TOPLEFT", 4, -2)
    intro:SetPoint("RIGHT", -4, 0)
    intro:SetWordWrap(true)
    intro:SetText("Found a bug, or want something added? Write it here. It goes to the officers and on to the addon's author. Your character name is sent with it.")
    local kb = {}
    local function kindBtn(id, text, x)
      local b = button(top, text, 120, function() repKind = id UI.Refresh(true) end, 24)
      b:SetPoint("TOPLEFT", x, -44)
      b.id = id
      kb[#kb + 1] = b
    end
    kindBtn("bug", "Something is broken", 4)
    kindBtn("request", "I have an idea", 130)
    local box = CreateFrame("Frame", nil, top, "BackdropTemplate")
    box:SetPoint("TOPLEFT", 4, -76)
    box:SetPoint("TOPRIGHT", -4, -76)
    box:SetHeight(112)
    box:SetBackdrop({ bgFile = WHITE, edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    box:SetBackdropColor(0.10, 0.07, 0.04, 0.88)
    box:SetBackdropBorderColor(0.45, 0.33, 0.18, 1)
    local edit = CreateFrame("EditBox", nil, box)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    edit:SetFontObject(ChatFontNormal or DSA_Row)
    edit:SetTextColor(1, 0.95, 0.85)
    edit:SetMaxLetters(600)
    edit:SetPoint("TOPLEFT", 10, -9)
    edit:SetPoint("TOPRIGHT", -10, -9)
    edit:SetHeight(94)
    edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    box:EnableMouse(true)
    box:SetScript("OnMouseDown", function() edit:SetFocus() end)
    local count = label(top, "DSA_Small", "RIGHT")
    count:SetPoint("TOPRIGHT", -8, -196)
    edit:SetScript("OnTextChanged", function(self) count:SetText(#(self:GetText() or "") .. " / 600") end)
    local send = button(top, "Send report", 130, function()
      local r, err = A().submitReport(repKind, edit:GetText())
      if not r then flash(err or "Could not send that.", true) return end
      edit:SetText("")
      edit:ClearFocus()
      snd("page")
      flash(r.ack and "Saved. It goes to the Hub with your next export." or "Sent. You will see a tick here once an officer has it.")
      UI.Refresh(true)
    end, 26)
    send:SetPoint("TOPLEFT", 4, -194)
    local L = mkList(content, 236)
    return {
      Refresh = function()
        for _, b in ipairs(kb) do if b.id == repKind then b:LockHighlight() else b:UnlockHighlight() end end
        local api = A()
        local mine, others = {}, {}
        for _, r in pairs(api.reports()) do
          if r.mine then mine[#mine + 1] = r elseif r.held then others[#others + 1] = r end
        end
        local byTime = function(a, b) return (a.t or 0) > (b.t or 0) end
        table.sort(mine, byTime)
        table.sort(others, byTime)
        L:Reset()
        L:Header("Your reports", #mine > 0 and (#mine .. " sent") or nil)
        if #mine == 0 then L:Note(GREY .. "Nothing sent yet.|r") end
        for _, r in ipairs(mine) do
          L:Row(24, {
            { x = 6, w = 18, t = r.ack and OK_ICON or WAIT_ICON },
            { x = 28, w = 60, t = (r.kind == "bug") and (RED .. "Bug|r") or (acc("Idea")) },
            { x = 92, w = 470, t = r.text },
            { right = 8, w = 150, j = "RIGHT", t = r.ack and (GREEN .. "received " .. ago(r.t) .. "|r") or (AMBER .. "waiting for an officer|r") },
          }, { tip = { (r.kind == "bug") and "Bug report" or "Request", r.text } })
        end
        if api.iAmOfficer() then
          L:Header("From the guild", #others > 0 and (#others .. " held for the Hub") or nil)
          if #others == 0 then L:Note(GREY .. "No reports from other members yet.|r") end
          for _, r in ipairs(others) do
            L:Row(24, {
              { x = 6, w = 150, t = WHITET .. (r.who or "?") .. "|r" },
              { x = 160, w = 50, t = (r.kind == "bug") and (RED .. "Bug|r") or (acc("Idea")) },
              { x = 214, w = 400, t = r.text },
              { right = 8, w = 100, j = "RIGHT", t = GREY .. ago(r.t) .. "|r" },
            }, { tip = { (r.who or "?") .. ": " .. ((r.kind == "bug") and "bug report" or "request"), r.text } })
          end
        end
        L:Finish()
      end,
    }
  end,
}

---------------------------------------------------------------------------
-- tab: Today (the front page)
---------------------------------------------------------------------------
TAB.home = {
  label = "Today",
  title = "Today",
  live = true,
  build = function(content)
    local L = mkList(content, 0)
    local function card(title, sub, line, go, tipText)
      L:Row(46, {
        { x = 12, w = 420, t = gold(title), font = "DSA_Head", y = 8 },
        { right = 12, w = 250, j = "RIGHT", t = sub or "", y = 8 },
      }, { sub = line, subX = 12, subW = 700, bg = pal.wash, bgA = 0.12, click = go and function() snd("page") UI.Show(go) end or nil, tip = go and { title, tipText or "Click to open." } or nil })
      L.y = L.y + 6
    end
    return {
      Refresh = function()
        local api, db = A(), DB()
        local hub = api.hub()
        local hour = tonumber(date("%H")) or 12
        local hello = hour < 5 and "Late night" or hour < 12 and "Good morning" or hour < 18 and "Good afternoon" or "Good evening"
        L:Reset()
        L:Row(40, { { x = 8, w = 700, t = WHITET .. hello .. ", " .. (api.me():match("^(%S+)") or api.me()) .. ".|r", font = "DSA_Title" } }, { bg = { 0, 0, 0 }, bgA = 0 })
        L:Row(22, { { x = 10, w = 700, t = GREY .. date("%A, %d %B") .. "|r" } }, { bg = { 0, 0, 0 }, bgA = 0 })
        L.y = L.y + 8
        local mine = hub and hub.byName and hub.byName[api.me()]
        if hub and mine and mine.team and mine.team ~= "" then
          local t, i = nextRaid(hub, mine.team)
          if t then
            local ev = signupFor(hub, t)
            local st = ev and ev.by[api.me()]
            local gone = 0
            for _, z in ipairs(awayOn(hub, dayKey(t))) do local r = hub.byName[z.name] if r and r.team == mine.team then gone = gone + 1 end end
            local line = WHITET .. mine.team .. ", group " .. tostring(mine.group or "?") .. "|r"
            if ev then line = line .. "    " .. (st and ((st == "no" and RED or GREEN) .. "You are " .. (SIGN_TEXT[st] or st) .. "|r") or (AMBER .. "You have not signed up yet|r")) end
            line = line .. "    " .. (gone > 0 and (RED .. gone .. " teammate" .. (gone == 1 and "" or "s") .. " away|r") or (GREEN .. "nobody away|r"))
            card("Next raid: " .. niceDay(t), acc(inDays(i)), line, "calendar", "Click to open the Raid Calendar.")
          end
        elseif hub then
          local ev = nextSignup(hub)
          if ev then card("Next event: " .. ev.title, acc(niceDay(ev.at)), GREEN .. ev.yes .. " signed up|r   " .. RED .. ev.no .. " declined|r", "calendar") end
        end
        local total, on, names = 0, 0, {}
        for _, m in ipairs(db.roster or {}) do
          if (m.level or 0) >= 60 then
            total = total + 1
            if api.online()[m.name] then on = on + 1 if #names < 7 then names[#names + 1] = cname(m.name, m.class) end end
          end
        end
        if total > 0 then
          card("Guild online", GREEN .. on .. "|r " .. GREY .. "of " .. total .. " level 60s|r", (#names > 0 and table.concat(names, "  ") or (GREY .. "Nobody at 60 is on right now.|r")) .. (on > #names and (GREY .. "  +" .. (on - #names) .. " more|r") or ""), api.iAmOfficer() and "members" or nil, "Click to open The Roster.")
        end
        if hub and #(hub.newRecipes or {}) > 0 then
          L:Header("New recipes in the guild", "learned in the last two weeks")
          local known = {}
          for _, e in pairs(buildIndex()) do known[e.prof .. "|" .. e.name:lower()] = e end
          for i, n in ipairs(hub.newRecipes) do
            if i > 6 then break end
            local e = known[n.prof .. "|" .. n.name:lower()]
            local base = e and recipeTip(e)
            L:Row(24, {
              { x = 8, w = 300, t = profIcon(n.prof, 14) .. WHITET .. n.name .. "|r" },
              { x = 312, w = 240, t = cname(n.who, hubClass(hub, n.who)) },
              { right = 8, w = 130, j = "RIGHT", t = GREY .. ago(n.t) .. "|r" },
            }, {
              click = function() craftSearch = e and "" or n.name:lower() craftProf = nil craftPick = e snd("page") UI.Show("crafters") end,
              tip = (not e) and { n.name, n.who .. " can now make this.", "Click to find it in Guild Crafters." } or nil,
              -- the real item or spell tooltip, the same one the Crafters chapter shows
              tipFn = e and function(owner)
                base(owner)
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("Learned by " .. n.who .. ". Click to open its page.", 0.8, 0.85, 1, true)
                GameTooltip:Show()
              end or nil,
            })
          end
        end
        local held = 0
        for _, r in pairs(api.reports()) do if r.held and not r.mine then held = held + 1 end end
        if api.iAmOfficer() and held > 0 then card("Suggestion box", acc(held .. " waiting"), GREY .. "Reports from members, held for the Hub.|r", "report") end
        if hub then
          L:Note(GREY .. "Guild data from the Hub: " .. ago(hub.time) .. ".|r")
        else
          L:Note(GREY .. "No Guild Hub data yet. It arrives by itself while an officer is online.|r")
        end
        L:Finish()
      end,
    }
  end,
}

---------------------------------------------------------------------------
-- tab: Raid Night (leads: who is here, invites, reminders)
---------------------------------------------------------------------------
local prepTeam
local reminded = {}
local function sendWhisper(name, msg)
  local fn = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
  if fn then pcall(fn, msg, "WHISPER", nil, name) end
end
TAB.prep = {
  label = "Raid Night",
  title = "Raid Night",
  live = true,
  lead = true,
  build = function(content)
    local top = mkTop(content, 66)
    local tb = {}
    for i = 1, 4 do
      local b = button(top, "", 120, function(self) prepTeam = self.team UI.Refresh(true) end, 24)
      b:SetPoint("TOPLEFT", 4 + (i - 1) * 124, -2)
      b:Hide()
      tb[i] = b
    end
    local state = { rows = {}, ev = nil, team = nil }
    local inv = button(top, "Invite the team", 140, function()
      local set, list = groupSet(), {}
      for _, r in ipairs(state.rows) do if r.on and not set[r.name] and not r.away and r.name ~= A().me() then list[#list + 1] = r.name end end
      if #list == 0 then flash("Nobody left to invite: everyone online is already in the group.", true) return end
      if IsInGroup and IsInGroup() and not (IsInRaid and IsInRaid()) then
        if C_PartyInfo and C_PartyInfo.ConvertToRaid then pcall(C_PartyInfo.ConvertToRaid) elseif ConvertToRaid then pcall(ConvertToRaid) end
      end
      local room = (IsInRaid and IsInRaid()) and 40 or 4
      local n = 0
      for i, name in ipairs(list) do
        if i > room then break end
        n = n + 1
        C_Timer.After(0.3 * i, function() invite(name) end)
      end
      flash("Invited " .. n .. ((#list > n) and (". Press again once someone has joined, to make it a raid and invite the other " .. (#list - n) .. ".") or "."))
    end, 26)
    inv:SetPoint("TOPLEFT", 4, -34)
    local rem = button(top, "Remind: no sign-up", 160, function()
      local ev = state.ev
      if not ev then flash("There is no sign-up event to remind people about.", true) return end
      local n = 0
      for _, r in ipairs(state.rows) do
        if r.on and not r.sign and r.name ~= A().me() and (not reminded[r.name] or time() - reminded[r.name] > 1800) then
          n = n + 1
          reminded[r.name] = time()
          local first = r.name:match("^(%S+)") or r.name
          C_Timer.After(0.5 * n, function() sendWhisper(r.name, "Hey " .. first .. ", could you sign up in Discord for " .. ev.title .. " (" .. niceDay(ev.at) .. ")? Thanks!") end)
        end
      end
      flash(n > 0 and ("Whispered " .. n .. " raider" .. (n == 1 and "" or "s") .. " who are online and have not answered.") or "Nobody to remind: everyone online has answered, or was reminded in the last half hour.", n == 0)
    end, 26)
    rem:SetPoint("LEFT", inv, "RIGHT", 6, 0)
    local rc = button(top, "Ready check", 110, function() if DoReadyCheck then pcall(DoReadyCheck) end end, 26)
    rc:SetPoint("LEFT", rem, "RIGHT", 6, 0)
    local L = mkList(content, 70)
    return {
      Refresh = function()
        local api = A()
        local hub = api.hub()
        L:Reset()
        for _, b in ipairs(tb) do b:Hide() end
        if not hub or #(hub.teams or {}) == 0 then
          state.rows, state.ev = {}, nil
          L:Header("No team data yet")
          L:Note("Teams come from the Guild Hub. They arrive by themselves once the desktop helper is running.")
          L:Finish()
          return
        end
        if not prepTeam then
          local tonight = teamsOn(hub, time())
          local mine = hub.byName[api.me()]
          prepTeam = tonight[1] or (mine and mine.team ~= "" and mine.team) or hub.teams[1].name
        end
        for i, b in ipairs(tb) do
          local t = hub.teams[i]
          if t then b.team = t.name b:SetText(t.name) b:Show() if t.name == prepTeam then b:LockHighlight() else b:UnlockHighlight() end end
        end
        local t, days = nextRaid(hub, prepTeam)
        local ev = (t and signupFor(hub, t)) or nextSignup(hub)
        local key = t and dayKey(t) or dayKey(time())
        local awaySet = {}
        for _, z in ipairs(awayOn(hub, key)) do awaySet[z.name] = z end
        local set = groupSet()
        local rows, nOn, nIn, nAway, nYes, nNone = {}, 0, 0, 0, 0, 0
        for _, r in ipairs(teamMembers(hub, prepTeam)) do
          local row = { name = r.name, r = r, on = api.online()[r.name] and true or false, inGroup = set[r.name] or false, away = awaySet[r.name], sign = ev and ev.by[r.name] or nil }
          if row.on then nOn = nOn + 1 end
          if row.inGroup then nIn = nIn + 1 end
          if row.away then nAway = nAway + 1 end
          if row.sign and row.sign ~= "no" then nYes = nYes + 1 elseif not row.sign then nNone = nNone + 1 end
          rows[#rows + 1] = row
        end
        state.rows, state.ev, state.team = rows, ev, prepTeam
        L:Header(prepTeam .. (t and (": " .. niceDay(t) .. ", " .. inDays(days)) or ""), ev and ev.title or "no sign-up event found")
        L:Row(24, { { x = 8, w = 700, t = string.format("%s%d online|r   %s%d in your raid|r   %s%d away|r   %s%d signed up|r   %s%d no answer|r", GREEN, nOn, WHITET, nIn, nAway > 0 and RED or GREY, nAway, GREEN, nYes, nNone > 0 and AMBER or GREY, nNone), font = "DSA_Body" } })
        L:Row(22, {
          { x = 30, w = 200, t = gold("Raider") }, { x = 236, w = 40, t = gold("Grp") }, { x = 280, w = 70, t = gold("Role") },
          { x = 356, w = 110, t = gold("Sign-up") }, { x = 470, w = 150, t = gold("Tonight") },
        }, { bg = pal.wash, bgA = 0.16 })
        for _, row in ipairs(rows) do
          local r = row.r
          local cls = hubClass(hub, r.name)
          local sign = row.sign == "yes" and (OK_ICON .. " " .. GREEN .. "in|r") or row.sign == "no" and (BAD_ICON .. " " .. RED .. "out|r") or row.sign == "maybe" and (MAYBE_ICON .. " " .. AMBER .. "maybe|r") or (ev and (WAIT_ICON .. " " .. AMBER .. "no answer|r") or "")
          local tonight = row.away and (RED .. "away" .. ((row.away.note ~= "") and (": " .. row.away.note) or "") .. "|r") or row.inGroup and (GREEN .. "in the raid|r") or row.on and (WHITET .. "online|r") or (GREY .. "offline|r")
          L:Row(24, {
            { x = 8, w = 18, t = row.on and OK_ICON or "" },
            { x = 30, w = 200, t = classIcon(cls, 16) .. cname(r.name, cls) .. plusTag(hub, r.name) },
            { x = 236, w = 40, t = tostring(r.group or "") },
            { x = 280, w = 70, t = ROLE_TAG[r.role] or (r.role or "") },
            { x = 356, w = 110, t = sign },
            { x = 470, w = 150, t = tonight },
          }, { btn = { text = "Invite", enabled = (row.on and not row.inGroup and r.name ~= api.me()) and true or false, fn = function() invite(r.name) flash("Invited " .. r.name .. ".") end }, tip = { r.name, (r.spec or "") .. "  " .. (r.status or ""), row.away and ("Away " .. row.away.from .. " to " .. row.away.to) or nil } })
        end
        if #rows == 0 then L:Note(GREY .. "Nobody is on this team in the Hub yet.|r") end
        L:Note(GREY .. "An amber +1 after a name is their Gargul tally: items already won on a main-spec roll.|r")
        L:Note(GREY .. "Reminders whisper only raiders who are online and have not answered, at most once every half hour.|r")
        L:Finish()
      end,
    }
  end,
}

---------------------------------------------------------------------------
-- tab: Calendar (raid nights and time away, from the Hub)
---------------------------------------------------------------------------
TAB.calendar = {
  label = "Calendar",
  title = "Raid Calendar",
  live = true,
  build = function(content)
    local L = mkList(content, 0)
    return {
      Refresh = function()
        local api = A()
        local hub = api.hub()
        L:Reset()
        if not hub then
          L:Header("No calendar yet")
          L:Note("Raid nights and time away come from the Guild Hub. They arrive by themselves once an officer's addon has them.")
          L:Finish()
          return
        end
        local mine = hub.byName and hub.byName[api.me()]
        if mine and mine.team and mine.team ~= "" then
          local t, i = nextRaid(hub, mine.team)
          L:Header("Your team", mine.team)
          if t then
            L:Row(26, { { x = 8, w = 600, t = WHITET .. "Next raid: " .. niceDay(t) .. "|r   " .. acc(inDays(i)), font = "DSA_Body" } })
          end
        end
        L:Header("The next three weeks", "raid nights, and who is away")
        local shown = 0
        for i = 0, 20 do
          local t = time() + i * 86400
          local teams, gone = teamsOn(hub, t), awayOn(hub, dayKey(t))
          if #teams > 0 or #gone > 0 then
            shown = shown + 1
            local raid = #teams > 0
            local miss = 0
            for _, z in ipairs(gone) do
              local r = hub.byName[z.name]
              for _, n in ipairs(teams) do if r and r.team == n then miss = miss + 1 end end
            end
            L:Row(28, {
              { x = 8, w = 150, t = (i == 0 and acc("Today, ") or "") .. WHITET .. niceDay(t) .. "|r", font = "DSA_Nav" },
              { x = 170, w = 220, t = raid and acc("Raid night: " .. table.concat(teams, " and ")) or (GREY .. "no raid|r"), font = "DSA_Body" },
              { right = 8, w = 240, j = "RIGHT", t = raid and (miss > 0 and (RED .. miss .. " raider" .. (miss == 1 and "" or "s") .. " away|r") or (GREEN .. "everyone available|r")) or "" },
            }, { bg = pal.wash, bgA = raid and 0.16 or 0.05 })
            local ev = signupFor(hub, t)
            if ev then
              local mine = ev.by[api.me()]
              L:Row(22, {
                { x = 30, w = 330, t = acc("Sign-ups") .. "  " .. WHITET .. ev.title .. "|r" },
                { x = 364, w = 200, t = GREEN .. ev.yes .. " in|r   " .. RED .. ev.no .. " out|r" },
                { right = 8, w = 180, j = "RIGHT", t = mine and ((mine == "no" and RED or GREEN) .. "you: " .. (SIGN_TEXT[mine] or mine) .. "|r") or (AMBER .. "you have not answered|r") },
              }, { tip = { ev.title, "Sign-ups come from Raid-Helper in Discord, by way of the Guild Hub.", "Answer in Discord; it shows here after the next sync." } })
              for _, n in ipairs(teams) do
                local quiet = {}
                for _, r in ipairs(teamMembers(hub, n)) do if not ev.by[r.name] then quiet[#quiet + 1] = r.name end end
                if #quiet > 0 then
                  L:Row(22, { { x = 30, w = 680, t = AMBER .. n .. ", no answer yet (" .. #quiet .. "):|r  " .. GREY .. table.concat(quiet, ", ") .. "|r" } }, { tip = { n .. ": no answer yet", table.concat(quiet, ", ") } })
                end
              end
            end
            for _, z in ipairs(gone) do
              local r = hub.byName[z.name]
              local hit = false
              for _, n in ipairs(teams) do if r and r.team == n then hit = true end end
              L:Row(22, {
                { x = 30, w = 200, t = classIcon(hubClass(hub, z.name), 14) .. cname(z.name, hubClass(hub, z.name)) },
                { x = 236, w = 90, t = GREY .. ((r and r.team) or "") .. "|r" },
                { x = 330, w = 300, t = GREY .. (z.note or "") .. "|r" },
                { right = 8, w = 110, j = "RIGHT", t = hit and (RED .. "misses the raid|r") or "" },
              }, { tip = { z.name, "Away " .. z.from .. (z.to ~= z.from and (" to " .. z.to) or ""), (z.note ~= "") and z.note or nil } })
            end
          end
        end
        if shown == 0 then L:Note(GREY .. "Nothing on the calendar.|r") end
        L:Note(GREY .. "Officers add time away on the Guild Hub website, on the Away calendar page.|r")
        L:Finish()
      end,
    }
  end,
}

local function tabsFor()
  local out = {}
  local officer = A().iAmOfficer()
  local order = { "home", "me", "calendar", "prep", "members", "teams", "crafters", "raids", "sync", "report", "help" }
  local lead = isLead(A().hub())
  for _, id in ipairs(order) do
    if (not TAB[id].officer or officer) and (not TAB[id].lead or lead) then out[#out + 1] = id end
  end
  if not officer and syncMode == "probe" then out[#out + 1] = "sync" end
  return out
end

local function selectTab(id, mode)
  local view = TAB[id]
  if not view then return end
  local turned = current ~= id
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
    view.frame:SetPoint("TOPLEFT", window.rightPage, "TOPLEFT", 30, -84)
    view.frame:SetPoint("BOTTOMRIGHT", window.rightPage, "BOTTOMRIGHT", -22, 38)
    window.titleText:SetText(view.title or view.label)
    if turned then fadeIn(view.frame, 0.3) end
  end
  view.frame:Show()
  DB().my.tab = id
  if id == "sync" and not mode then mode = (syncMode == "probe") and "text" or "mode" end
  UI.Refresh(true, mode)
end

local NUM = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII" }
local function layoutTabs()
  for _, b in ipairs(tabButtons or {}) do b:Hide() end
  tabButtons = tabButtons or {}
  local ids = tabsFor()
  for i, id in ipairs(ids) do
    local b = tabButtons[i]
    if not b then
      b = CreateFrame("Button", nil, window.leftPage)
      b:SetSize(196, 30)
      b.ribbon = b:CreateTexture(nil, "BACKGROUND")
      b.ribbon:SetTexture(MEDIA .. "ribbon")
      b.ribbon:SetPoint("TOPLEFT", -14, 1)
      b.ribbon:SetPoint("BOTTOMRIGHT", -4, -1)
      b.hl = b:CreateTexture(nil, "HIGHLIGHT")
      b.hl:SetTexture(WHITE)
      b.hl:SetVertexColor(0.35, 0.2, 0.05, 0.12)
      b.hl:SetPoint("TOPLEFT", 10, 0)
      b.hl:SetPoint("BOTTOMRIGHT", -14, 0)
      b.num = b:CreateFontString(nil, "OVERLAY", "DSA_Small")
      b.num:SetPoint("LEFT", 16, 0)
      b.num:SetWidth(26)
      b.num:SetJustifyH("LEFT")
      b.text = b:CreateFontString(nil, "OVERLAY", "DSA_Nav")
      b.text:SetPoint("LEFT", 46, 0)
      b:SetScript("OnEnter", function(s) s.text:SetPoint("LEFT", 52, 0) end)
      b:SetScript("OnLeave", function(s) s.text:SetPoint("LEFT", 46, 0) end)
      tabButtons[i] = b
    end
    b.id = id
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", window.leftPage, "TOPLEFT", 0, -138 - (i - 1) * 32)
    b.num:SetText(NUM[i] or tostring(i))
    b.text:SetText(TAB[id].label)
    b:SetScript("OnClick", function() if current ~= id then snd("page") end selectTab(id) end)
    b:Show()
  end
  applyTheme()
end

-- Uses the game's own window frame and tabs when this client has them, and a plain
-- look-alike when it does not, so the window always opens.
local function makeWindowFrame()
  if true then return CreateFrame("Frame", "DalaranSharpAssistantWindow", UIParent) end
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
    -- the cover: leather in the tabard's color, with a stamped trim
    f.cover = f:CreateTexture(nil, "BACKGROUND")
    f.cover:SetTexture(MEDIA .. "leather")
    f.cover:SetAllPoints()
    f.goldBits = {}
    local function goldLine(p1, x1, y1, p2, x2, y2, w, h)
      local t = f:CreateTexture(nil, "BORDER")
      t:SetTexture(WHITE)
      t:SetPoint(p1, x1, y1) t:SetPoint(p2, x2, y2)
      if w then t:SetWidth(w) end
      if h then t:SetHeight(h) end
      t.a = 0.7
      f.goldBits[#f.goldBits + 1] = t
    end
    goldLine("TOPLEFT", 38, -12, "TOPRIGHT", -38, -12, nil, 2)
    goldLine("BOTTOMLEFT", 38, 12, "BOTTOMRIGHT", -38, 12, nil, 2)
    goldLine("TOPLEFT", 12, -38, "BOTTOMLEFT", 12, 38, 2, nil)
    goldLine("TOPRIGHT", -12, -38, "BOTTOMRIGHT", -12, 38, 2, nil)
    local function goldCorner(p, x, y, u1, u2, v1, v2)
      local t = f:CreateTexture(nil, "BORDER")
      t:SetTexture(MEDIA .. "corner")
      t:SetSize(32, 32)
      t:SetPoint(p, x, y)
      t:SetTexCoord(u1, u2, v1, v2)
      f.goldBits[#f.goldBits + 1] = t
    end
    goldCorner("TOPLEFT", 8, -8, 0, 1, 0, 1)
    goldCorner("TOPRIGHT", -8, -8, 1, 0, 0, 1)
    goldCorner("BOTTOMLEFT", 8, 8, 0, 1, 1, 0)
    goldCorner("BOTTOMRIGHT", -8, 8, 1, 0, 1, 0)
    -- two parchment pages
    local SPLIT = 226
    f.leftPage = CreateFrame("Frame", nil, f)
    f.leftPage:SetPoint("TOPLEFT", 30, -30)
    f.leftPage:SetPoint("BOTTOMLEFT", 30, 30)
    f.leftPage:SetWidth(SPLIT - 30)
    f.rightPage = CreateFrame("Frame", nil, f)
    f.rightPage:SetPoint("TOPLEFT", SPLIT, -30)
    f.rightPage:SetPoint("BOTTOMRIGHT", -30, 30)
    local lp = f.leftPage:CreateTexture(nil, "BACKGROUND")
    lp:SetTexture(MEDIA .. "page")
    lp:SetAllPoints()
    lp:SetTexCoord(0, 0.42, 0, 1)
    local rp = f.rightPage:CreateTexture(nil, "BACKGROUND")
    rp:SetTexture(MEDIA .. "page")
    rp:SetAllPoints()
    local spine = f.rightPage:CreateTexture(nil, "BORDER")
    spine:SetTexture(MEDIA .. "spine")
    spine:SetPoint("TOPLEFT", f, "TOPLEFT", SPLIT - 22, -30)
    spine:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", SPLIT - 22, 30)
    spine:SetWidth(44)
    -- left page: the guild and the table of contents
    f.guildText = f.leftPage:CreateFontString(nil, "OVERLAY", "DSA_Head")
    f.guildText:SetPoint("TOP", 0, -78)
    f.guildText:SetText(A().guildName or "Guild")
    f.ledgerText = f.leftPage:CreateFontString(nil, "OVERLAY", "DSA_Small")
    f.ledgerText:SetPoint("TOP", f.guildText, "BOTTOM", 0, -4)
    f.ledgerText:SetText("G U I L D   L E D G E R")
    local l1 = f.leftPage:CreateTexture(nil, "ARTWORK")
    l1:SetTexture(MEDIA .. "inkline")
    l1:SetPoint("TOPLEFT", 18, -126) l1:SetPoint("TOPRIGHT", -22, -126) l1:SetHeight(3)
    local l2 = f.leftPage:CreateTexture(nil, "ARTWORK")
    l2:SetTexture(MEDIA .. "inkline")
    l2:SetPoint("BOTTOMLEFT", 18, 50) l2:SetPoint("BOTTOMRIGHT", -22, 50) l2:SetHeight(3)
    f.sideState = f.leftPage:CreateFontString(nil, "OVERLAY", "DSA_Body")
    f.sideState:SetPoint("BOTTOM", -2, 28)
    f.sideVer = f.leftPage:CreateFontString(nil, "OVERLAY", "DSA_Small")
    f.sideVer:SetPoint("BOTTOM", -2, 12)
    -- right page: chapter title
    f.titleText = f.rightPage:CreateFontString(nil, "OVERLAY", "DSA_Title")
    f.titleText:SetPoint("TOPLEFT", 30, -26)
    local l3 = f.rightPage:CreateTexture(nil, "ARTWORK")
    l3:SetTexture(MEDIA .. "inkline")
    l3:SetPoint("TOPLEFT", 26, -66) l3:SetPoint("TOPRIGHT", -22, -66) l3:SetHeight(3)
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)
    close:SetFrameLevel((f:GetFrameLevel() or 1) + 40)
    close:SetScript("OnClick", function() f:Hide() end)
  end

  -- crest: a shield filled with the tabard background color, the live emblem, and a gold frame.
  -- It lives in its own frame above the window art, so it sits in the portrait ring.
  f.crestAnchor = CreateFrame("Frame", nil, f)
  f.crestAnchor:SetFrameLevel((f:GetFrameLevel() or 1) + 25)
  if native then
    f.crestAnchor:SetSize(66, 66)
    if portrait then f.crestAnchor:SetPoint("CENTER", portrait, "CENTER", 0, 0) else f.crestAnchor:SetPoint("TOPLEFT", f, "TOPLEFT", -6, 8) end
  else
    f.crestAnchor:SetSize(58, 58)
    f.crestAnchor:SetPoint("TOP", f.leftPage, "TOP", -2, -14)
  end
  f.crestFill = f.crestAnchor:CreateTexture(nil, "ARTWORK")
  f.crestFill:SetTexture(MEDIA .. "crest_fill")
  f.crestFill:SetAllPoints(f.crestAnchor)
  f.crestEm = f.crestAnchor:CreateTexture(nil, "ARTWORK")
  f.crestEm:SetDrawLayer("ARTWORK", 1)
  f.crestEm:SetSize(native and 38 or 34, native and 38 or 34)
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
    f.subText = f:CreateFontString(nil, "OVERLAY", "DSA_Row")
    f.subText:SetPoint("TOPRIGHT", f, "TOPRIGHT", -34, -9)
    f.subText:SetJustifyH("RIGHT")
  else
    f.subText = f.rightPage:CreateFontString(nil, "OVERLAY", "DSA_Small")
    f.subText:SetPoint("BOTTOMRIGHT", f.rightPage, "TOPRIGHT", -48, -58)
    f.subText:SetJustifyH("RIGHT")
  end

  f.flash = f:CreateFontString(nil, "OVERLAY", "DSA_Body")
  f.flash:SetPoint("BOTTOMLEFT", f.rightPage, "BOTTOMLEFT", 30, 14)
  f.flash:SetPoint("RIGHT", f.rightPage, "RIGHT", -30, 0)
  f.flash:SetJustifyH("LEFT")
  if f.sideVer then f.sideVer:SetText("v" .. A().version) end

  f:SetScript("OnHide", function() snd("close") end)
  f:SetScript("OnShow", function()
    snd("open")
    fadeIn(f, 0.2)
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
  if flashUntil and time() > flashUntil then window.flash:SetText("") flashUntil = nil if window.quip then window.quip:Show() end end
  applyTheme()
end

-- view: nil (last tab), a tab id, or export / import / guild / probe
function UI.Show(view, text)
  local api = A()
  if not api.allowed() then
    api.say(api.guildCheck() == nil and "still waiting for the game to load your guild. Try again in a few seconds." or ("this addon is for members of " .. api.guildName .. ". It is switched off on this character."))
    return
  end
  if not window then createWindow() end
  local officer = api.iAmOfficer()
  local id, mode = view, nil
  if syncMode == "probe" and view ~= "probe" then syncMode = "export" end
  if view == "export" or view == "import" then id, syncMode, mode = "sync", view, "mode"
  elseif view == "probe" then id, syncMode, probeText, mode = "sync", "probe", text or "", "text"
  elseif view == "guild" then id = "teams"
  end
  if not id then id = DB().my.tab end
  if not id or not TAB[id] or (TAB[id].officer and not officer and syncMode ~= "probe") or (TAB[id].lead and not isLead(api.hub())) then id = "home" end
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
  -- sit on the rim of whatever size the minimap is (UI packs and minimap addons resize it)
  local radius = 80
  local w = Minimap.GetWidth and Minimap:GetWidth()
  if type(w) == "number" and w > 0 then radius = w / 2 + 10 end
  b:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local mmButton, mmIcon
local function paused() return DB().my and DB().my.paused end
local function styleMinimap()
  if not mmButton then return end
  if DB().my and DB().my.mmHidden then mmButton:Hide() else mmButton:Show() end
  if mmIcon then
    if mmIcon.SetDesaturated then mmIcon:SetDesaturated(paused() and true or false) end
    mmIcon:SetAlpha(paused() and 0.5 or 1)
  end
end
function UI.Minimap() styleMinimap() end

local function makeMinimap()
  if not Minimap then return end
  local b = CreateFrame("Button", "DalaranSharpMinimapButton", Minimap)
  mmButton = b
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  b:SetSize(32, 32)
  local bgt = b:CreateTexture(nil, "BACKGROUND")
  bgt:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  bgt:SetSize(22, 22)
  bgt:SetPoint("CENTER", 0, 1)
  local ic = b:CreateTexture(nil, "ARTWORK")
  ic:SetTexture(ICON)
  ic:SetSize(20, 20)
  ic:SetPoint("CENTER", 0, 1)
  ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  mmIcon = ic
  local ring = b:CreateTexture(nil, "OVERLAY")
  ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  ring:SetSize(54, 54)
  ring:SetPoint("TOPLEFT")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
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
  b:SetScript("OnClick", function(_, btn)
    if btn == "RightButton" then
      DB().my.paused = not DB().my.paused or nil
      print("|cff66ccffDalaran Sharp Assistant:|r sharing and syncing are " .. (DB().my.paused and "OFF." or "ON."))
      styleMinimap()
      if UI.Refresh then pcall(UI.Refresh) end
    elseif window and window:IsShown() then window:Hide() else UI.Show() end
  end)
  b:SetScript("OnEnter", function(self)
    tip(self, { "Dalaran Sharp Assistant", paused() and "Sharing and syncing: OFF" or "Sharing and syncing: ON", "Left-click: open or close.", "Right-click: turn sharing on or off.", "Drag: move this button." })
  end)
  b:SetScript("OnLeave", untip)
  placeMinimap(b)
  styleMinimap()
  -- follow the minimap when it is resized or rebuilt by another addon
  if Minimap.HookScript then pcall(Minimap.HookScript, Minimap, "OnSizeChanged", function() placeMinimap(b) end) end
  if C_Timer and C_Timer.After then
    C_Timer.After(2, function() placeMinimap(b) end)
    C_Timer.After(8, function() placeMinimap(b) end)
  end
end

---------------------------------------------------------------------------
-- a page in the game's own Options > AddOns list
---------------------------------------------------------------------------
local function makeOptionsPanel()
  local p = CreateFrame("Frame", "DalaranSharpAssistantOptions", UIParent)
  p.name = "Dalaran Sharp Assistant"
  p:Hide()
  local crest = p:CreateTexture(nil, "ARTWORK")
  crest:SetTexture(ICON)
  crest:SetSize(72, 72)
  crest:SetPoint("TOP", 0, -70)
  local title = p:CreateFontString(nil, "ARTWORK", "GameFontNormalHuge")
  pcall(title.SetFont, title, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 38, "")
  title:SetPoint("TOP", crest, "BOTTOM", 0, -18)
  title:SetText("Dalaran Sharp Assistant")
  local ver = p:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  ver:SetPoint("TOP", title, "BOTTOM", 0, -12)
  ver:SetText("Version: " .. tostring(A().version))
  local how = p:CreateFontString(nil, "ARTWORK", "GameFontHighlightLarge")
  how:SetPoint("TOP", ver, "BOTTOM", 0, -8)
  how:SetText("Open the guild ledger with /dsa")
  local open = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
  open:SetSize(360, 46)
  open:SetPoint("TOP", how, "BOTTOM", 0, -24)
  open:SetText("Open the Guild Ledger")
  if open.GetFontString and open:GetFontString() then pcall(open:GetFontString().SetFont, open:GetFontString(), STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 20, "") end
  open:SetScript("OnClick", function()
    if SettingsPanel and SettingsPanel.IsShown and SettingsPanel:IsShown() and HideUIPanel then pcall(HideUIPanel, SettingsPanel) end
    if InterfaceOptionsFrame and InterfaceOptionsFrame.IsShown and InterfaceOptionsFrame:IsShown() then pcall(InterfaceOptionsFrame.Hide, InterfaceOptionsFrame) end
    UI.Show()
  end)
  local mm = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
  mm:SetSize(240, 26)
  mm:SetPoint("TOP", open, "BOTTOM", 0, -16)
  local function mmText() mm:SetText((DB().my and DB().my.mmHidden) and "Show the minimap button" or "Hide the minimap button") end
  mm:SetScript("OnClick", function()
    if not DB().my then return end
    DB().my.mmHidden = (not DB().my.mmHidden) or nil
    UI.Minimap()
    mmText()
  end)
  p:SetScript("OnShow", mmText)
  mmText()
  local note = p:CreateFontString(nil, "ARTWORK", "GameFontDisable")
  note:SetPoint("TOP", mm, "BOTTOM", 0, -18)
  note:SetText("For members of " .. tostring(A().guildName or "the guild") .. ". Everything else is inside the ledger.")
  if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
    local cat = Settings.RegisterCanvasLayoutCategory(p, p.name)
    Settings.RegisterAddOnCategory(cat)
  elseif InterfaceOptions_AddCategory then
    InterfaceOptions_AddCategory(p)
  end
end

function UI.Init()
  if not DB().my then return end
  pcall(makeMinimap)
  pcall(makeOptionsPanel)
  C_Timer.NewTicker(3, function() pcall(UI.Refresh) end)
end
