-- Dalaran Sharp Assistant (one addon for the whole guild)
--   every member : quietly shares their professions, recipes and item level with the officers
--   officers     : the full window below, plus the desktop helper upload
--   game -> sheet : /dsa > Export, paste into Guild Hub > Import from addon
--   sheet -> game : Guild Hub > Copy for addon, paste into /dsa > Import
--   hub -> everyone : the desktop helper writes the Hub's data into HubData.lua; whoever loads it (an officer)
--                     passes it on over the guild channel, so every member can look up who crafts what
--   Only works for characters in the guild named below. On any other character it stays switched off.
-- This addon never hooks or modifies Blizzard code.
local ADDON, ns = ...
local VERSION = "2.13.2"
local PREFIX = "DSHUB"
local CHUNK = 220
local LOOT_MIN_QUALITY = 4 -- epic and above
local GUILD_NAME = "Dalaran Sharp" -- the addon does nothing on a character that is not in this guild
local OFFICER_RANK = 3 -- guild rank index: 0-1 guild masters, 2 officers, 3 leads
local STALE_DAYS = 14   -- ask a member to reopen a profession window after this long
-- Professions with no window to open (nothing to craft), so we never ask anyone to open them.
local NO_WINDOW = { ["Fishing"] = true, ["Herbalism"] = true, ["Skinning"] = true }

local DB
local frame = CreateFrame("Frame")
local me
local floor, time, tconcat = math.floor, time, table.concat

---------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------
local function secret(v) return issecretvalue and issecretvalue(v) or false end

local function clean(v)
  if v == nil or secret(v) then return "" end
  return (tostring(v):gsub("[%^~;,=|\r\n]", " "))
end

-- Characters are known by their full "First Last" name, exactly as the guild roster shows it.
local known = {} -- [full name] = guild rank index (0 = guild master)
local online = {}

-- Officers get the full window and keep everyone's data; everyone else just shares their own.
local function isOfficer(name)
  local rank = known[name]
  return rank ~= nil and rank <= OFFICER_RANK
end
local function iAmOfficer() return isOfficer(me) end

local function canon(name)
  if not name or secret(name) or name == "" then return nil end
  if known[name] then return name end
  local spaced = name:gsub("%-", " ")
  if known[spaced] then return spaced end
  local cut = name:match("^(.-)%-[^%-]*$")
  if cut and known[cut] then return cut end
  return name
end
local short = canon

local function fullName(unit)
  local first, last = UnitName(unit)
  if not first or secret(first) then return nil end
  if last and not secret(last) and last ~= "" then return first .. " " .. last end
  local full = GetUnitName and GetUnitName(unit, true)
  if full and not secret(full) and full ~= "" then return full end
  return first
end

local function pack(...) return { n = select("#", ...), ... } end

local function split(text, sep)
  local out = {}
  for v in (text or ""):gmatch("[^" .. sep .. "]+") do out[#out + 1] = v end
  return out
end

-- "raid", "party", "pvp", "none" ...
local function instanceKind()
  local ok, _, kind = pcall(GetInstanceInfo)
  return ok and kind or "none"
end

local function say(msg) print("|cff66ccffDalaran Sharp Assistant:|r " .. msg) end

local function try(fn, ...)
  local ok, a, b, c, d, e = pcall(fn, ...)
  if ok then return a, b, c, d, e end
end

-- The guild lock. true: this character is in the guild. false: it is not. nil: the game has not said yet.
local function guildCheck()
  if not IsInGuild or not IsInGuild() then return false end
  local g = try(GetGuildInfo, "player")
  if not g or secret(g) or g == "" then return nil end
  return g == GUILD_NAME
end
local function allowed() return guildCheck() == true and not (DB and DB.my and DB.my.paused) end
local function isPaused() return DB and DB.my and DB.my.paused and true or false end

local function checksum(s)
  local h = 5381
  for i = 1, #s do h = (h * 33 + s:byte(i)) % 2147483647 end
  return string.format("%08x", h)
end

---------------------------------------------------------------------------
-- my own character
---------------------------------------------------------------------------
local ROLE = { TANK = "Tank", HEALER = "Healer", DAMAGER = "DPS" }
local GEAR_SLOTS = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }

local function scanSpec(p)
  local SI = C_SpecializationInfo
  local idx = (SI and SI.GetSpecialization and SI.GetSpecialization()) or (GetSpecialization and GetSpecialization())
  if not idx then return end
  local getInfo = (SI and SI.GetSpecializationInfo) or GetSpecializationInfo
  if not getInfo then return end
  local _, name, _, _, role = getInfo(idx)
  if name and not secret(name) then p.autoSpec = name end
  if role and ROLE[role] then p.autoRole = ROLE[role] end
end

local function scanGear(p)
  p.gear = {} -- the item list is no longer shared: Warcraft Logs already has gear. Only item level is kept.
  if GetAverageItemLevel then
    local _, equipped = GetAverageItemLevel()
    if equipped and not secret(equipped) then p.ilvl = floor(equipped + 0.5) end
  end
end

local function scanProfessionList(p)
  if not (GetProfessions and GetProfessionInfo) then return end
  local list = { GetProfessions() }
  for i = 1, 6 do
    local idx = list[i]
    if idx then
      local name, _, skill, max = GetProfessionInfo(idx)
      if name and not secret(name) then
        local prof = p.profs[name] or { recipes = {} }
        prof.skill, prof.max = skill or prof.skill or 0, max or prof.max or 0
        p.profs[name] = prof
      end
    end
  end
end

-- Cooldown recipes (transmutes and the like): remembers when each one is ready again, as a clock time.
-- The client call differs between game versions, so each is tried in turn and a failure is ignored.
local CD_PATTERN = { "^Transmute", "Mooncloth", "Salt Shaker", "^Refine Deeprock", "^Brilliant Glass" }
local function recipeCooldown(id)
  local T = C_TradeSkillUI
  if T and T.GetRecipeCooldown then
    local ok, a = pcall(T.GetRecipeCooldown, id)
    if ok and type(a) == "number" and not secret(a) then return a end
  end
  if C_Spell and C_Spell.GetSpellCooldown then
    local ok, c = pcall(C_Spell.GetSpellCooldown, id)
    if ok and type(c) == "table" and not secret(c.duration) then
      if (c.duration or 0) > 1.5 and c.startTime and c.startTime > 0 then return math.max(0, c.startTime + c.duration - GetTime()) end
      return 0
    end
  elseif GetSpellCooldown then
    local ok, start, dur = pcall(GetSpellCooldown, id)
    if ok and type(dur) == "number" and not secret(dur) then
      if dur > 1.5 and start and start > 0 then return math.max(0, start + dur - GetTime()) end
      return 0
    end
  end
end

local function scanCooldowns(p)
  p.cds = p.cds or {}
  for _, prof in pairs(p.profs or {}) do
    for _, id in ipairs(prof.recipes or {}) do
      local name = type(id) == "number" and DB.names[id]
      if name then
        for _, pat in ipairs(CD_PATTERN) do
          if name:find(pat) then
            local left = recipeCooldown(id)
            if left then
              name = name:gsub("[=|;,~^]", " ")
              p.cds[name] = left > 0 and (time() + math.floor(left)) or 0
            end
            break
          end
        end
      end
    end
  end
end

local function scanSelf()
  local p = DB.profiles[me] or {}
  DB.profiles[me] = p
  p.profs = p.profs or {}
  p.class = select(2, UnitClass("player"))
  p.level = UnitLevel("player")
  p.version = VERSION
  pcall(scanSpec, p)
  pcall(scanGear, p)
  pcall(scanProfessionList, p)
  pcall(scanCooldowns, p)
  p.spec = DB.my.spec or p.autoSpec or ""
  p.role = DB.my.role or p.autoRole or ""
  p.main = DB.my.main or ""
  p.seen = time()
  return p
end

-- Whose profession link was last seen in chat, in case the client does not name the owner.
-- (Read from chat text only: this addon does not hook or modify any Blizzard function.)
local lastTradeGUID, lastTradeTime

-- Returns isLinked, ownerName for the open profession window.
local function linkedOwner()
  local T = C_TradeSkillUI
  if not T.IsTradeSkillLinked then return false end
  local isLinked, name = T.IsTradeSkillLinked()
  if not isLinked then return false end
  if (not name or name == "" or secret(name)) and lastTradeGUID and time() - lastTradeTime < 120 and GetPlayerInfoByGUID then
    name = select(6, GetPlayerInfoByGUID(lastTradeGUID))
  end
  return true, short(name)
end

-- My professions by skill line id, so each recipe can be filed under the right one.
local function mySkillLines()
  local map = {}
  if GetProfessions and GetProfessionInfo then
    local list = pack(GetProfessions())
    for i = 1, list.n do
      if list[i] then
        local name, _, skill, max, _, _, line = GetProfessionInfo(list[i])
        if name and line and not secret(name) then map[line] = name end
      end
    end
  end
  return map
end

-- What a recipe makes, its icon and its materials. Read from the game when the profession window
-- is open and kept in DB.recipeCache so it still shows for recipes you cannot open yourself.
local function itemName(itemID)
  if not itemID then return nil end
  DB.itemNames = DB.itemNames or {}
  local n = DB.itemNames[itemID]
  if n then return n end
  if C_Item and C_Item.GetItemNameByID then n = try(C_Item.GetItemNameByID, itemID) end
  if not n and C_Item and C_Item.GetItemInfo then n = try(C_Item.GetItemInfo, itemID) end
  if not n and GetItemInfo then n = try(GetItemInfo, itemID) end
  if n and not secret(n) and n ~= "" then DB.itemNames[itemID] = clean(n) return DB.itemNames[itemID] end
end

local function itemIcon(itemID)
  if not itemID then return nil end
  local ic
  if C_Item and C_Item.GetItemIconByID then ic = try(C_Item.GetItemIconByID, itemID) end
  if not ic and GetItemIcon then ic = try(GetItemIcon, itemID) end
  return ic
end

local function cacheRecipe(id, r)
  local T = C_TradeSkillUI
  if not T or type(id) ~= "number" then return end
  DB.recipeCache = DB.recipeCache or {}
  local c = DB.recipeCache[id]
  if c and c.done then return c end
  c = c or {}
  if r and r.icon and not secret(r.icon) then c.ic = r.icon end
  if T.GetRecipeOutputItemData then
    local out = try(T.GetRecipeOutputItemData, id)
    if type(out) == "table" and tonumber(out.itemID) then c.i = tonumber(out.itemID) end
  end
  if T.GetRecipeSchematic then
    local sch = try(T.GetRecipeSchematic, id, false)
    if type(sch) == "table" then
      if not c.i and tonumber(sch.outputItemID) then c.i = tonumber(sch.outputItemID) end
      local mats = {}
      for _, slot in ipairs(sch.reagentSlotSchematics or {}) do
        local rg = slot.reagents and slot.reagents[1]
        if rg and tonumber(rg.itemID) then mats[#mats + 1] = { tonumber(rg.itemID), tonumber(slot.quantityRequired) or 1 } end
      end
      if #mats > 0 then c.m = mats end
    end
  end
  if not c.d and C_Spell and C_Spell.GetSpellDescription then
    local d = try(C_Spell.GetSpellDescription, id)
    if type(d) == "string" and not secret(d) and d ~= "" then c.d = d end
  end
  c.done = (c.i and c.m) and true or nil
  if c.ic or c.i or c.m or c.d then DB.recipeCache[id] = c end
  return c
end

local function recipeInfo(id)
  if type(id) ~= "number" then return nil end
  local c = DB.recipeCache and DB.recipeCache[id]
  if not (c and c.done) and C_TradeSkillUI then
    local r = C_TradeSkillUI.GetRecipeInfo and try(C_TradeSkillUI.GetRecipeInfo, id)
    c = cacheRecipe(id, type(r) == "table" and r or nil) or c
  end
  local icon = c and c.ic
  if not icon and c and c.i then icon = itemIcon(c.i) end
  if not icon then
    if C_Spell and C_Spell.GetSpellTexture then icon = try(C_Spell.GetSpellTexture, id) end
    if not icon and GetSpellTexture then icon = try(GetSpellTexture, id) end
  end
  return { icon = icon, item = c and c.i, mats = c and c.m or {}, desc = c and c.d }
end

-- Records the recipes I know, or the recipes of the guild member whose
-- profession link is open.  Works with or without a profession window open.
local function scanTradeSkill()
  local p = DB.profiles[me]
  local T = C_TradeSkillUI
  if not p or not (T and T.GetAllRecipeIDs and T.GetRecipeInfo) then return end
  if T.IsTradeSkillGuild and T.IsTradeSkillGuild() then return end
  local isLinked, owner = linkedOwner()
  local info = (T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()) or {}
  local baseName = info.parentProfessionName or info.professionName
  if not baseName or baseName == "" or secret(baseName) then baseName = nil end
  local lines = isLinked and {} or mySkillLines()
  local groups = {}
  for _, id in ipairs(T.GetAllRecipeIDs() or {}) do
    local r = T.GetRecipeInfo(id)
    if r and r.learned and r.name and not secret(r.name) then
      local profName = baseName
      if not profName and T.GetTradeSkillLineForRecipe then
        local line, lineName, parent = T.GetTradeSkillLineForRecipe(id)
        profName = lines[parent or -1] or lines[line or -1]
        if not profName and isLinked then profName = lineName end
      end
      if profName and profName ~= "" then
        groups[profName] = groups[profName] or {}
        table.insert(groups[profName], id)
        DB.names[id] = clean(r.name)
        pcall(cacheRecipe, id, r)
      end
    end
  end
  for profName, learned in pairs(groups) do
    table.sort(learned)
    local skill = (baseName == profName and info.skillLevel and info.skillLevel > 0) and info.skillLevel or nil
    -- A half-loaded profession window lists too few recipes. Keep the old list unless the smaller
    -- number shows up twice in a row (so a real change still gets through).
    local oldList = isLinked and (DB.linked[owner or ""] and DB.linked[owner or ""][profName]) or p.profs[profName]
    local oldCount = oldList and oldList.recipes and #oldList.recipes or 0
    if oldCount >= 5 and #learned < oldCount * 0.7 and oldList.pending ~= #learned then
      oldList.pending = #learned
      learned = nil
    end
    if not learned then
      -- skipped as a probable partial scan
    elseif isLinked then
      if owner and owner ~= "" and owner ~= me then
        DB.linked[owner] = DB.linked[owner] or {}
        local old = DB.linked[owner][profName]
        DB.linked[owner][profName] = { skill = skill or (old and old.skill) or 0, max = info.maxSkillLevel or 0, recipes = learned, t = time() }
        if not old or #old.recipes ~= #learned then say("saved " .. #learned .. " " .. profName .. " recipes for " .. owner .. ".") end
      end
    else
      local prof = p.profs[profName] or {}
      local changed = tconcat(prof.recipes or {}, ",") ~= tconcat(learned, ",")
      prof.recipes, prof.pending = learned, nil
      if skill then prof.skill, prof.max = skill, info.maxSkillLevel or prof.max end
      prof.skill, prof.max = prof.skill or 0, prof.max or 0
      prof.checked = time()                 -- last time this window was read (kept on this computer only)
      if changed or not prof.t then prof.t = time() p.scanned = time() end
      p.profs[profName] = prof
    end
  end
end

---------------------------------------------------------------------------
-- profile <-> string (sent between guild members)
---------------------------------------------------------------------------
local function packProfile(p)
  local parts = { tconcat({ "I", clean(p.class), p.level or 0, clean(p.spec), clean(p.role), p.ilvl or 0, clean(p.main), clean(p.version) }, ";") }
  parts[#parts + 1] = "T;" .. (p.scanned or 0) -- when the recipe lists last changed, so officers can tell which copy is newest
  local names = {}
  for name in pairs(p.profs or {}) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local prof = p.profs[name]
    parts[#parts + 1] = tconcat({ "P", clean(name), prof.skill or 0, prof.max or 0, tconcat(prof.recipes or {}, ",") }, ";")
  end
  local cd = {}
  for name, at in pairs(p.cds or {}) do cd[#cd + 1] = name .. "=" .. at end
  if #cd > 0 then table.sort(cd) parts[#parts + 1] = "C;" .. tconcat(cd, "|") end
  return tconcat(parts, "~")
end

local function unpackProfile(s)
  local p = { profs = {}, gear = {} }
  for section in s:gmatch("[^~]+") do
    local kind, rest = section:match("^(%u);(.*)$")
    if kind == "I" then
      local f = {}
      for v in (rest .. ";"):gmatch("(.-);") do f[#f + 1] = v end
      p.class, p.level, p.spec, p.role, p.ilvl, p.main, p.version = f[1], tonumber(f[2]) or 0, f[3] or "", f[4] or "", tonumber(f[5]) or 0, f[6] or "", f[7] or ""
    elseif kind == "T" then
      p.scanned = tonumber(rest) or 0
    elseif kind == "P" then
      local name, skill, max, list = rest:match("^(.-);(%d+);(%d+);(.*)$")
      if name then
        local recipes = {}
        for v in list:gmatch("[^,]+") do recipes[#recipes + 1] = tonumber(v) or v end
        p.profs[name] = { skill = tonumber(skill), max = tonumber(max), recipes = recipes }
      end
    elseif kind == "C" then
      p.cds = {}
      for name, at in rest:gmatch("([^=|]+)=(%d+)") do p.cds[name] = tonumber(at) end
    elseif kind == "E" then
      for slot, id, name in rest:gmatch("(%d+)=(%d+)=([^,]*)") do
        p.gear[#p.gear + 1] = { slot = tonumber(slot), id = tonumber(id), name = name }
      end
    end
  end
  return p
end

---------------------------------------------------------------------------
-- sharing between guild members
---------------------------------------------------------------------------
local queue, partial, asked, answered, askedMissing = {}, {}, {}, {}, {}
local acked = {} -- [member] = { hash, t }: the last receipt an officer sent for that member
local onHubMessage -- defined further down, with the spreadsheet data code
local lastFullSend, lastHello, helloHash, tokens = 0, 0, nil, 4

local function sendRaw(text)
  if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) or not allowed() then return true end
  local ok, result = pcall(C_ChatInfo.SendAddonMessage, PREFIX, text, "GUILD")
  if not ok then return true end -- blocked outright: drop it
  return result == nil or result == true or result == 0
end

local function pump()
  tokens = math.min(4, tokens + 1)
  if InCombatLockdown() then return end
  while tokens > 0 and queue[1] do
    local item = queue[1]
    if sendRaw(item.text) or time() - item.t > 120 then
      table.remove(queue, 1)
      tokens = tokens - 1
    else
      break
    end
  end
end

local function enqueue(text) queue[#queue + 1] = { text = text, t = time() } end

-- An officer who has received (or already holds) a member's latest info tells them so,
-- so the member can see it worked. Only one officer needs to answer: the others hear it and stay quiet.
local function ackLater(target, hash, window)
  if not iAmOfficer() or not target or not hash then return end
  C_Timer.After(1 + math.random() * 5, function()
    local a = acked[target]
    if a and a.hash == hash and time() - a.t < (window or 120) then return end
    acked[target] = { hash = hash, t = time() }
    enqueue("K^" .. target .. "^" .. hash)
  end)
end

local function myHash() return checksum(packProfile(DB.profiles[me])) end

local function sendHello()
  local hash = myHash()
  if hash == helloHash and time() - lastHello < 1700 then return end
  lastHello, helloHash = time(), hash
  enqueue("H^" .. hash)
end

local function sendFull()
  if time() - lastFullSend < 120 then return end
  lastFullSend = time()
  local data = packProfile(DB.profiles[me])
  local id = checksum(data .. time()):sub(1, 4)
  local n = math.ceil(#data / CHUNK)
  for i = 1, n do
    enqueue(tconcat({ "D", id, i, n, data:sub((i - 1) * CHUNK + 1, i * CHUNK) }, "^"))
  end
end

-- Reports: a bug or a request typed in the addon travels to the officers. Their export carries it
-- to the Guild Hub, which files it. The sender sees a receipt once an officer holds it.
local reportPartial, reportAcked = {}, {}
local function sendReport(r)
  r.tries, r.lastTry = (r.tries or 0) + 1, time()
  local n = math.max(1, math.ceil(#r.text / 170))
  for i = 1, n do
    enqueue(tconcat({ "F", r.id, i, n, r.kind, r.t, r.ver or "", r.text:sub((i - 1) * 170 + 1, i * 170) }, "^"))
  end
end

local function submitReport(kind, text)
  if not allowed() then return nil, "This only works for guild members." end
  text = tostring(text or ""):gsub("[%^|\r\n]", " ")
  text = text:gsub("%s+", " ")
  text = text:gsub("^ ", ""):sub(1, 600)
  if #text < 8 then return nil, "Write a little more first." end
  local id = checksum(me .. text .. time()):sub(1, 8)
  local r = { id = id, who = me, kind = (kind == "bug") and "bug" or "request", text = text, t = time(), ver = VERSION, mine = true }
  if iAmOfficer() then r.held, r.ack = true, me end
  DB.reports[id] = r
  sendReport(r)
  return r
end

local function resendReports()
  for id, r in pairs(DB.reports or {}) do
    if time() - (r.t or 0) > 45 * 86400 then
      DB.reports[id] = nil
    elseif r.mine and not r.ack and time() - (r.lastTry or 0) > 900 and (r.tries or 0) < 60 then
      sendReport(r)
    end
  end
end

local function onAddonMessage(prefix, text, channel, sender)
  if prefix ~= PREFIX or secret(text) or secret(sender) or not allowed() then return end
  sender = short(sender)
  if not sender or sender == me then return end
  local kind, rest = text:match("^(%u)%^(.*)$")
  -- Members only ever answer a request for their own data; officers collect everything.
  -- The Hub's data (U, V, W, Y) goes to everyone in the guild.
  if kind == "U" or kind == "V" or kind == "W" or kind == "Y" then return onHubMessage(kind, rest, sender) end
  if kind == "G" then
    local id = rest:match("^(%w+)$")
    if id and isOfficer(sender) then
      reportAcked[id] = time()
      local r = DB.reports[id]
      if r and r.mine and not r.ack then r.ack = sender end
    end
    return
  end
  if kind ~= "Q" and kind ~= "K" and not iAmOfficer() then return end
  if kind == "F" then
    local id, i, n, k, t, ver, chunk = rest:match("^(%w+)%^(%d+)%^(%d+)%^(%a+)%^(%d+)%^([^%^]*)%^(.*)$")
    i, n = tonumber(i), tonumber(n)
    if not id or not i or not n or n > 8 or i > n then return end
    local key = sender .. ">" .. id
    local buf = reportPartial[key]
    if not buf then buf = { n = n, parts = {}, got = 0 } reportPartial[key] = buf end
    if not buf.parts[i] then buf.parts[i] = chunk buf.got = buf.got + 1 end
    if buf.got == buf.n then
      reportPartial[key] = nil
      if not DB.reports[id] then
        DB.reports[id] = { id = id, who = sender, kind = (k == "bug") and "bug" or "request", text = tconcat(buf.parts), t = tonumber(t) or time(), ver = ver, held = true }
      end
      C_Timer.After(1 + math.random() * 5, function()
        if reportAcked[id] and time() - reportAcked[id] < 60 then return end
        reportAcked[id] = time()
        enqueue("G^" .. id)
      end)
    end
    return
  end
  if kind == "H" then
    local known = DB.profiles[sender]
    if known and known.hash == rest then known.seen = time() ackLater(sender, rest, 1500) return end
    C_Timer.After(3 + math.random() * 9, function()
      local now = DB.profiles[sender]
      if (now and now.hash == rest) or partial[sender] or (asked[sender] and time() - asked[sender] < 60) then return end
      asked[sender] = time()
      enqueue("Q^" .. sender)
    end)
  elseif kind == "Q" then
    if rest == me then
      sendFull()
    else
      asked[rest] = time()
      if iAmOfficer() then -- a member who is offline cannot answer: an officer who holds their data does it for them
        C_Timer.After(6 + math.random() * 10, function()
          if answered[rest] and time() - answered[rest] < 90 then return end
          if online[rest] then return end
          local p = DB.profiles[rest]
          if not p then return end
          local data = packProfile(p)
          local id = checksum(data .. time()):sub(1, 4)
          local n = math.ceil(#data / CHUNK)
          answered[rest] = time()
          for i = 1, n do
            enqueue(tconcat({ "R", rest, id, i, n, data:sub((i - 1) * CHUNK + 1, i * CHUNK) }, "^"))
          end
        end)
      end
    end
  elseif kind == "R" and isOfficer(sender) then
    local origin, id, i, n, chunk = rest:match("^(.-)%^(%w+)%^(%d+)%^(%d+)%^(.*)$")
    i, n = tonumber(i), tonumber(n)
    if not origin or origin == me or not i or n > 400 then return end
    local key = sender .. ">" .. origin
    local buf = partial[key]
    if not buf or buf.id ~= id then buf = { id = id, n = n, parts = {}, got = 0 } partial[key] = buf end
    if not buf.parts[i] then buf.parts[i] = chunk buf.got = buf.got + 1 end
    if buf.got == buf.n then
      partial[key] = nil
      answered[origin] = time()
      local data = tconcat(buf.parts)
      local ok, p = pcall(unpackProfile, data)
      local cur = DB.profiles[origin]
      if ok and p and (not cur or (p.scanned or 0) > (cur.scanned or 0) or (cur.seen or 0) < time() - 30 * 86400) then
        p.hash, p.seen, p.relayedFrom = checksum(data), time(), sender
        DB.profiles[origin] = p
      end
    end
  elseif kind == "D" then
    local id, i, n, chunk = rest:match("^(%w+)%^(%d+)%^(%d+)%^(.*)$")
    i, n = tonumber(i), tonumber(n)
    if not id or not i or n > 400 then return end
    local buf = partial[sender]
    if not buf or buf.id ~= id then buf = { id = id, n = n, parts = {}, got = 0 } partial[sender] = buf end
    if not buf.parts[i] then buf.parts[i] = chunk buf.got = buf.got + 1 end
    if buf.got == buf.n then
      partial[sender] = nil
      local data = tconcat(buf.parts)
      local ok, p = pcall(unpackProfile, data)
      answered[sender] = time()
      if ok and p then
        p.hash, p.seen = checksum(data), time()
        DB.profiles[sender] = p
        ackLater(sender, p.hash, 120)
      end
    end
  elseif kind == "K" and isOfficer(sender) then
    local target, hash = rest:match("^(.-)%^(%w+)$")
    if target then
      acked[target] = { hash = hash, t = time() }
      if target == me then DB.my.ack = { by = sender, t = time(), hash = hash } end
    end
  end
end

---------------------------------------------------------------------------
-- guild roster, attendance, loot
---------------------------------------------------------------------------
local lastRosterScan = 0
local function scanRoster()
  if not allowed() then -- not in the guild (or not known yet): nobody is a member or an officer
    if guildCheck() == false then known, online = {}, {} end
    return
  end
  if time() - lastRosterScan < 5 then return end
  local total = GetNumGuildMembers()
  if not total or total == 0 then return end
  lastRosterScan = time()
  local roster, names, here = {}, {}, {}
  for i = 1, total do
    local name, rank, rankIndex, level, classLocal, _, note, officerNote, isOnline, _, classFile = GetGuildRosterInfo(i)
    if name and not secret(name) and name ~= "" then
      names[name], here[name] = rankIndex or 99, isOnline and true or nil
      local online = isOnline
      local days = 0
      if not online and GetGuildRosterLastOnline then
        local y, m, d = GetGuildRosterLastOnline(i)
        days = (y or 0) * 365 + (m or 0) * 30 + (d or 0)
      end
      roster[#roster + 1] = { name = name, rank = rank, rankIndex = rankIndex, level = level, class = classLocal or classFile, note = note, officerNote = officerNote, days = days, online = isOnline and 1 or 0 }
    end
  end
  known, online = names, here
  DB.roster = roster
  DB.rosterTime = time()
  DB.guild = try(GetGuildInfo, "player") or DB.guild
end

local function raidNames()
  local names = {}
  for i = 1, GetNumGroupMembers() do
    local name, _, _, level, _, classFile, _, _, _, _, _, combatRole = GetRaidRosterInfo(i)
    name = canon(name)
    if name then
      names[#names + 1] = name
      DB.seen[name] = { class = classFile, level = level, role = ROLE[combatRole or ""], t = time() }
    end
  end
  return names
end

local function instanceName()
  local name = try(GetInstanceInfo)
  if not name or secret(name) or name == "" then name = try(GetRealZoneText) end
  return (name and not secret(name)) and name or "Unknown"
end

-- Boss pulls are logged in raid instances only.  A manual check works anywhere
-- except battlegrounds, where "the raid" is forty strangers.
local function logAttendance(boss, kill, manual)
  if not IsInRaid() then return false end
  local kind = instanceKind()
  if kind == "pvp" or kind == "arena" or (not manual and kind ~= "raid") then return false end
  local names = raidNames()
  if #names == 0 then return false end
  local log = DB.attendance
  log[#log + 1] = { t = time(), inst = instanceName(), boss = boss, kill = kill and 1 or 0, names = names }
  while #log > 400 do table.remove(log, 1) end
  DB.lastBoss, DB.lastBossTime = boss, time()
  return true
end

local recentLoot = {}
local function logLoot(player, link)
  if not IsInRaid() or instanceKind() ~= "raid" or not player or not link or secret(link) or secret(player) then return end
  local id = tonumber(link:match("item:(%d+)"))
  if not id then return end
  local quality = tonumber(link:match("|cnIQ(%d)"))
  if not quality and C_Item and C_Item.GetItemQualityByID then quality = try(C_Item.GetItemQualityByID, link) end
  if not quality then
    local color = link:match("|cff(%x%x%x%x%x%x)")
    quality = color and ({ a335ee = 4, ff8000 = 5 })[color:lower()]
  end
  if not quality or secret(quality) or quality < LOOT_MIN_QUALITY then return end
  player = short(player)
  local key = player .. ":" .. id
  if recentLoot[key] and time() - recentLoot[key] < 8 then return end
  recentLoot[key] = time()
  local boss = (DB.lastBossTime and time() - DB.lastBossTime < 600) and DB.lastBoss or ""
  local log = DB.loot
  local slot = ""
  if C_Item and C_Item.GetItemInfoInstant then
    local ok, _, _, _, equipLoc = pcall(C_Item.GetItemInfoInstant, id)
    if ok and equipLoc and not secret(equipLoc) then slot = equipLoc end
  end
  log[#log + 1] = { t = time(), inst = instanceName(), boss = boss, player = player, id = id, name = link:match("%[(.-)%]") or "", q = quality, slot = slot }
  while #log > 2000 do table.remove(log, 1) end
end

local lootPatterns
local function parseLootChat(msg)
  if secret(msg) or not IsInRaid() then return end
  if not lootPatterns then
    local function pattern(fmt)
      if not fmt then return nil end
      fmt = fmt:gsub("%%%d?%$?s", "\1"):gsub("%%%d?%$?d", "\2")
      fmt = fmt:gsub("[%(%)%.%+%-%*%?%[%]%^%$%%]", "%%%0")
      return "^" .. fmt:gsub("\1", "(.+)"):gsub("\2", "(%%d+)")
    end
    lootPatterns = { other = { pattern(LOOT_ITEM_MULTIPLE), pattern(LOOT_ITEM) }, self = { pattern(LOOT_ITEM_SELF_MULTIPLE), pattern(LOOT_ITEM_SELF) } }
  end
  for _, pat in ipairs(lootPatterns.other) do
    local who, link = msg:match(pat)
    if who and link and link:find("item:") then return logLoot(who, link) end
  end
  for _, pat in ipairs(lootPatterns.self) do
    local link = msg:match(pat)
    if link then return logLoot(me, link) end
  end
end

---------------------------------------------------------------------------
-- guild profession roster (skill levels for every member, if the client has it)
---------------------------------------------------------------------------
local function scanGuildSkills()
  if not (GetNumGuildTradeSkill and GetGuildTradeSkillInfo) then return end
  local total = GetNumGuildTradeSkill() or 0
  local header, found, sample = nil, {}, {}
  for i = 1, total do
    local r = pack(GetGuildTradeSkillInfo(i))
    if i <= 4 then
      local cells = {}
      for k = 1, math.min(r.n, 14) do cells[k] = tostring(r[k]) end
      sample[#sample + 1] = tconcat(cells, " ; ")
    end
    local headerName, playerName, playerFull, skill = r[4], r[8], r[9], r[13]
    if headerName and not secret(headerName) and headerName ~= "" then
      header = headerName
    elseif header and (playerFull or playerName) then
      local who = canon(playerFull or playerName)
      if who then found[#found + 1] = { who, header, tonumber(skill) or 0 } end
    end
  end
  DB.debug.guildSkillRows, DB.debug.guildSkillSample = total, sample
  if #found > 0 then DB.guildSkills, DB.guildSkillsTime = found, time() end
end

---------------------------------------------------------------------------
-- data from the spreadsheet
---------------------------------------------------------------------------
local hub -- parsed sheet data, or nil
local function parseSheet(text)
  local lines = {}
  for line in (text or ""):gmatch("[^\r\n]+") do
    line = line:match("^%s*(.-)%s*$")
    if line ~= "" then lines[#lines + 1] = line end
  end
  if not lines[1] or not lines[1]:find("^DSSHEET1%^") then return nil, "That is not the text from Guild Hub > Copy for addon." end
  if not lines[#lines]:find("^END%^") then return nil, "The text was cut off. Copy it again from the sheet." end
  local h = { time = 0, teams = {}, roster = {}, byName = {}, crafters = {}, tiers = {}, assignments = {}, profs = {}, classes = {}, away = {}, signups = {}, newRecipes = {}, plus = {} }
  for _, line in ipairs(lines) do
    local f = {}
    for v in (line .. "^"):gmatch("(.-)%^") do f[#f + 1] = v end
    local kind = f[1]
    if kind == "DSSHEET1" then
      h.time = tonumber(f[2]) or 0
    elseif kind == "T" then
      h.teams[#h.teams + 1] = { name = f[2], leads = split(f[3] or "", ";"), assists = split(f[4] or "", ";") }
    elseif kind == "R" then
      local r = { name = f[2], nick = f[3], class = f[4], role = f[5], spec = f[6], team = f[7], group = tonumber(f[8]), status = f[9], main = f[10], matched = f[11] == "1" }
      h.roster[#h.roster + 1] = r
      h.byName[r.name] = r
    elseif kind == "K" then
      h.crafters[#h.crafters + 1] = { prof = f[2], name = f[3], spec = f[4] }
    elseif kind == "P" then -- P^name^profession^skill^max^recipe ids^when read^class : everyone's recipes, as the Hub holds them
      if f[2] and f[2] ~= "" and f[3] and f[3] ~= "" then
        local recipes = {}
        for v in (f[6] or ""):gmatch("[^,]+") do recipes[#recipes + 1] = tonumber(v) or v end
        h.profs[f[2]] = h.profs[f[2]] or {}
        h.profs[f[2]][f[3]] = { skill = tonumber(f[4]) or 0, max = tonumber(f[5]) or 0, recipes = recipes, t = tonumber(f[7]) or 0 }
        if f[8] and f[8] ~= "" then h.classes[f[2]] = f[8] end
      end
    elseif kind == "S" then -- S^title^start^name=status;... : Raid-Helper sign-ups for one event
      local by, yes, no = {}, 0, 0
      for _, pair in ipairs(split(f[4] or "", ";")) do
        local who, st = pair:match("^(.-)=(%a+)$")
        if who and who ~= "" then
          by[who] = st
          if st == "no" then no = no + 1 else yes = yes + 1 end
        end
      end
      h.signups[#h.signups + 1] = { title = f[2] or "", at = tonumber(f[3]) or 0, by = by, yes = yes, no = no }
    elseif kind == "O" then -- O^name^count : Gargul +1 totals
      if f[2] and f[2] ~= "" then h.plus[f[2]] = tonumber(f[3]) or 0 end
    elseif kind == "N" then -- N^recipe^profession^crafter^when : recipes learned lately
      if f[2] and f[2] ~= "" then h.newRecipes[#h.newRecipes + 1] = { name = f[2], prof = f[3] or "", who = f[4] or "", t = tonumber(f[5]) or 0 } end
    elseif kind == "Z" then -- Z^name^first day^last day^note : time away, from the Hub's calendar
      if f[2] and f[2] ~= "" and (f[3] or ""):find("^%d%d%d%d%-%d%d%-%d%d$") then
        h.away[#h.away + 1] = { name = f[2], from = f[3], to = ((f[4] or ""):find("^%d%d%d%d%-%d%d%-%d%d$")) and f[4] or f[3], note = f[5] or "" }
      end
    elseif kind == "I" then
      h.tiers[tonumber(f[2]) or f[4]] = { tier = tonumber(f[3]) or 2, name = f[4] }
    elseif kind == "B" then
      local jobs = {}
      for _, job in ipairs(split(f[5], ";")) do
        local who, what = job:match("^(.-)=(.*)$")
        if who then jobs[#jobs + 1] = { name = who, text = what } end
      end
      h.assignments[#h.assignments + 1] = { raid = f[2], team = f[3], boss = f[4], jobs = jobs }
    end
  end
  return h
end

local function loadHub()
  if DB.hubRaw then
    local ok, parsed = pcall(parseSheet, DB.hubRaw)
    hub = ok and parsed or nil
  end
end

-- Packs the sheet text for the guild addon channel (compressed when the client can).
local function encodeHub(raw)
  local E = C_EncodingUtil
  if E and E.CompressString and E.EncodeBase64 then
    local ok, packed = pcall(function() return E.EncodeBase64(E.CompressString(raw)) end)
    if ok and type(packed) == "string" and #packed > 0 then return "z" .. packed end
  end
  return "r" .. raw:gsub("\r", ""):gsub("\n", "\\n")
end

local function decodeHub(data)
  local kind, body = data:sub(1, 1), data:sub(2)
  if kind == "z" then
    local E = C_EncodingUtil
    if not (E and E.DecodeBase64 and E.DecompressString) then return nil end
    local ok, raw = pcall(function() return E.DecompressString(E.DecodeBase64(body)) end)
    return ok and raw or nil
  end
  return (body:gsub("\\n", "\n"))
end

local hubSent, hubAsked, hubParts, hubTold = {}, {}, {}, {}

-- Officers say which version of the Hub data they hold; anyone holding an older one asks for it.
local function announceHub()
  if hub and hub.time > 0 and iAmOfficer() then
    hubTold[hub.time] = time()
    enqueue("V^" .. hub.time)
  end
end

-- Everyone asks once after logging in, so nobody waits for the next half-hourly announcement.
local function askHub()
  enqueue("U^" .. (hub and hub.time or 0))
end

local function importSheet(text, from)
  local parsed, err = parseSheet(text)
  if not parsed then return false, err end
  if from and hub and parsed.time <= hub.time then return false, "older" end
  DB.hubRaw, DB.hubFrom, hub = text, from or me, parsed
  return true
end

-- The desktop helper writes the Hub's data into HubData.lua in this addon's folder. If that copy is
-- newer than the one we hold, take it and tell the guild.
local function loadHubFile()
  local file = DalaranSharpHubData
  DalaranSharpHubData = nil
  if type(file) ~= "table" or type(file.lines) ~= "table" or #file.lines < 2 or not allowed() then return end
  local ok, done = pcall(importSheet, tconcat(file.lines, "\n"), "the Guild Hub")
  if ok and done then
    DB.hubFile = time()
    say("guild data loaded from the Guild Hub" .. (iAmOfficer() and ". It is being passed on to the guild." or "."))
    announceHub()
    if ns.UI and ns.UI.Refresh then pcall(ns.UI.Refresh, true) end
  end
end

onHubMessage = function(kind, rest, sender)
  if kind == "U" then -- someone asks whether there is anything newer than what they hold
    local stamp = tonumber(rest) or 0
    if not iAmOfficer() or not hub or hub.time <= stamp then return end
    local mine = hub.time
    C_Timer.After(1 + math.random() * 6, function()
      if not hub or hub.time ~= mine or (hubTold[mine] and time() - hubTold[mine] < 45) then return end
      announceHub()
    end)
    return
  end
  -- Requests may come from any member; the data itself is only ever accepted from an officer.
  if kind ~= "W" and not isOfficer(sender) then return end
  if kind == "V" then
    local stamp = tonumber(rest)
    if stamp then hubTold[stamp] = time() end
    if not stamp or (hub and hub.time >= stamp) then return end
    C_Timer.After(2 + math.random() * 6, function()
      if (hub and hub.time >= stamp) or hubParts[stamp] or (hubAsked[stamp] and time() - hubAsked[stamp] < 90) then return end
      hubAsked[stamp] = time()
      enqueue("W^" .. stamp)
    end)
  elseif kind == "W" then
    local stamp = tonumber(rest)
    hubAsked[stamp or 0] = time()
    if not (hub and stamp and hub.time == stamp) or not isOfficer(me) then return end
    C_Timer.After(math.random() * 4, function()
      if hubSent[stamp] and time() - hubSent[stamp] < 180 then return end
      hubSent[stamp] = time()
      local data = encodeHub(DB.hubRaw)
      local n = math.ceil(#data / CHUNK)
      for i = 1, n do enqueue(tconcat({ "Y", stamp, i, n, data:sub((i - 1) * CHUNK + 1, i * CHUNK) }, "^")) end
    end)
  elseif kind == "Y" then
    local stamp, i, n, chunk = rest:match("^(%d+)%^(%d+)%^(%d+)%^(.*)$")
    stamp, i, n = tonumber(stamp), tonumber(i), tonumber(n)
    if not stamp or not i or n > 2000 then return end
    hubSent[stamp] = time() -- someone is already sending this version
    if hub and hub.time >= stamp then return end
    local buf = hubParts[stamp]
    if not buf or buf.from ~= sender then buf = { from = sender, n = n, parts = {}, got = 0 } hubParts[stamp] = buf end
    if not buf.parts[i] then buf.parts[i] = chunk buf.got = buf.got + 1 end
    if buf.got == buf.n then
      hubParts[stamp] = nil
      local raw = decodeHub(tconcat(buf.parts))
      if raw and importSheet(raw, sender) then say("guild data updated from " .. sender .. ".") end
    end
  end
end

-- Who can craft what: what members sent this character directly, topped up with what the Hub holds.
local crafterCache, crafterStamp
local function crafterProfiles()
  local stamp = (hub and hub.time or 0)
  for _, p in pairs(DB.profiles) do stamp = stamp + (p.seen or 0) % 100000 end
  if crafterCache and crafterStamp == stamp then return crafterCache, stamp end
  local out = {}
  for name, p in pairs(DB.profiles) do
    local profs = {}
    for prof, info in pairs(p.profs or {}) do profs[prof] = info end
    out[name] = { class = p.class, profs = profs }
  end
  for name, profs in pairs(hub and hub.profs or {}) do
    local e = out[name]
    if not e then
      local r = hub.byName[name]
      e = { class = hub.classes[name] or (r and r.class), profs = {} }
      out[name] = e
    end
    for prof, info in pairs(profs) do
      local mine = e.profs[prof]
      if not mine or #(mine.recipes or {}) == 0 or (name ~= me and #info.recipes > #mine.recipes) then e.profs[prof] = info end
    end
  end
  -- only level 60s: anyone the guild roster shows below 60 is left out
  local lvl = {}
  for _, m in ipairs(DB.roster or {}) do lvl[m.name] = m.level or 0 end
  for name in pairs(out) do if lvl[name] and lvl[name] < 60 then out[name] = nil end end
  crafterCache, crafterStamp = out, stamp
  return out, stamp
end

local CLASS_HEX = { DRUID = "ff7c0a", HUNTER = "aad372", MAGE = "3fc7eb", PALADIN = "f48cba", PRIEST = "ffffff", ROGUE = "fff468", SHAMAN = "2e8bff", WARLOCK = "9e9ff5", WARRIOR = "c69b6d" }
local ROLE_TAG = { Tank = "|cff7fb3ff[T]|r", Healer = "|cff5be08a[H]|r", DPS = "|cffff8f8f[D]|r" }

local function colored(r)
  local hex = CLASS_HEX[(r.class or ""):upper()] or "e8ecf8"
  return (ROLE_TAG[r.role] or "[?]") .. " |cff" .. hex .. r.name .. "|r"
end

-- The in-game view of the spreadsheet: teams, who is missing tonight, crafters, assignments.
local function buildGuildView()
  if not hub then
    return "No spreadsheet data yet.\n\nIn the sheet choose  Guild Hub > Copy for addon,  then open  Import  here and paste it.\nOnce one officer has done that, every officer running this addon receives it automatically."
  end
  local out = {}
  local function add(text) out[#out + 1] = text or "" end
  local age = math.max(0, time() - hub.time)
  add(string.format("|cfff5c542Sheet data|r from %s, %s old", DB.hubFrom or "?", age < 3600 and (math.floor(age / 60) .. " min") or age < 172800 and (math.floor(age / 3600) .. " h") or (math.floor(age / 86400) .. " days")))
  local inRaid = {}
  if IsInRaid() and instanceKind() ~= "pvp" then
    for i = 1, GetNumGroupMembers() do
      local name = canon((GetRaidRosterInfo(i)))
      if name then inRaid[name] = true end
    end
  end
  local myTeam = hub.byName[me] and hub.byName[me].team
  for _, team in ipairs(hub.teams) do
    add()
    add("|cfff5c542" .. team.name:upper() .. "|r" .. (#team.leads > 0 and ("   led by " .. tconcat(team.leads, " & ")) or ""))
    local groups, count, missing = {}, 0, {}
    for _, r in ipairs(hub.roster) do
      if r.team == team.name then
        count = count + 1
        local g = r.group or 0
        groups[g] = groups[g] or {}
        table.insert(groups[g], colored(r) .. (online[r.name] and "" or " |cff8e9ac0(off)|r"))
        if next(inRaid) and team.name == myTeam and not inRaid[r.name] then missing[#missing + 1] = r.name end
      end
    end
    for g = 1, 8 do
      if groups[g] then add("  Group " .. g .. ":  " .. tconcat(groups[g], ",  ")) end
    end
    if groups[0] then add("  No group:  " .. tconcat(groups[0], ",  ")) end
    add("  " .. count .. " / 20")
    if #missing > 0 then add("  |cffff6b6bNot in the raid yet:|r " .. tconcat(missing, ", ")) end
  end
  if #hub.crafters > 0 then
    add()
    add("|cfff5c542GUILD CRAFTERS|r")
    local byProf, order = {}, {}
    for _, c in ipairs(hub.crafters) do
      if not byProf[c.prof] then byProf[c.prof] = {} order[#order + 1] = c.prof end
      table.insert(byProf[c.prof], c.name .. ((c.spec and c.spec ~= "") and (" (" .. c.spec .. ")") or "") .. (online[c.name] and "" or " |cff8e9ac0(off)|r"))
    end
    for _, prof in ipairs(order) do add("  " .. prof .. ":  " .. tconcat(byProf[prof], ",  ")) end
  end
  if #hub.assignments > 0 then
    add()
    add("|cfff5c542ASSIGNMENTS|r  " .. hub.assignments[1].raid .. "  (" .. hub.assignments[1].team .. ")")
    for _, a in ipairs(hub.assignments) do
      local jobs = {}
      for _, j in ipairs(a.jobs) do jobs[#jobs + 1] = j.name .. ": " .. j.text end
      add("  |cff66ccff" .. a.boss .. "|r  " .. tconcat(jobs, "   "))
    end
  end
  return tconcat(out, "\n")
end

---------------------------------------------------------------------------
-- keeping recipe data fresh without nagging
---------------------------------------------------------------------------
-- Which of my professions have no recipe list yet, or one that was last read long ago?
local function staleProfessions()
  local out = {}
  local p = DB.profiles[me]
  if not p then return out end
  local names = {}
  for name in pairs(p.profs or {}) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local prof = p.profs[name]
    local never = not prof.recipes or #prof.recipes == 0
    local old = prof.checked and time() - prof.checked > STALE_DAYS * 86400
    if not NO_WINDOW[name] and (never or old or not prof.checked) then out[#out + 1] = { name = name, never = never } end
  end
  return out
end

local lastRemind = 0
local function remindStale(force)
  if not force and time() - lastRemind < 3 * 3600 then return end
  local list = staleProfessions()
  if #list == 0 then return end
  lastRemind = time()
  local names = {}
  for _, e in ipairs(list) do names[#names + 1] = e.name end
  say("please open your |cffffffff" .. tconcat(names, "|r, |cffffffff") .. "|r window once so your guild can see your recipes. It only takes a second.")
end

-- Officers slowly ask for anyone they hold no recipes for. A member who is online answers
-- for themselves; for an offline member, an officer who has their data answers for them.
local function askMissing()
  if not iAmOfficer() or InCombatLockdown() or #queue > 6 then return end
  for name in pairs(known) do
    if name ~= me then
      local p = DB.profiles[name]
      local has = false
      for _, prof in pairs(p and p.profs or {}) do
        if prof.recipes and #prof.recipes > 0 then has = true break end
      end
      if not has and (not askedMissing[name] or time() - askedMissing[name] > 6 * 3600) then
        askedMissing[name] = time()
        enqueue("Q^" .. name)
        return
      end
    end
  end
end

---------------------------------------------------------------------------
-- export
---------------------------------------------------------------------------
local SLOT_NAMES = { [1] = "Head", [2] = "Neck", [3] = "Shoulder", [5] = "Chest", [6] = "Waist", [7] = "Legs", [8] = "Feet", [9] = "Wrist", [10] = "Hands", [11] = "Ring 1", [12] = "Ring 2", [13] = "Trinket 1", [14] = "Trinket 2", [15] = "Back", [16] = "Main Hand", [17] = "Off Hand", [18] = "Ranged" }

local function recipeName(id)
  if type(id) ~= "number" then return id end
  local name = DB.names[id]
  if not name and C_Spell and C_Spell.GetSpellName then name = try(C_Spell.GetSpellName, id) end
  if not name and GetSpellInfo then name = try(GetSpellInfo, id) end
  if not name and C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo then
    local r = try(C_TradeSkillUI.GetRecipeInfo, id)
    name = r and r.name
  end
  if name and not secret(name) and name ~= "" then
    DB.names[id] = clean(name)
    return DB.names[id]
  end
  return "Recipe " .. id
end

-- What the Hub shows on hover: "description~2*Mat one|1*Mat two". Empty when the game has not told us yet.
local function recipeDetail(id)
  if type(id) ~= "number" then return "" end
  local ri = recipeInfo(id) or {}
  local desc = clean(ri.desc or ""):gsub("#", " ")
  local mats = {}
  for _, m in ipairs(ri.mats or {}) do
    local nm = itemName(m[1])
    if nm then mats[#mats + 1] = (tonumber(m[2]) or 1) .. "*" .. (clean(nm):gsub("#", " ")) end
  end
  if desc == "" and #mats == 0 then return "" end
  return desc .. "~" .. tconcat(mats, "|")
end

-- Gargul (the loot addon), when this officer runs it too: +1 totals and what was awarded to whom.
-- Gargul keeps names as "name-realm" in lower case; the Hub matches them to the roster.
local function gargulLines(add)
  local gdb = _G.GargulDB
  if type(gdb) ~= "table" then return end
  local function bare(n) return clean((tostring(n or ""):gsub("%-[^%-]*$", ""))) end
  local po = gdb.PlusOnes
  if type(po) == "table" and type(po.Totals) == "table" then
    add("OT", (type(po.MetaData) == "table" and tonumber(po.MetaData.updatedAt)) or time())
    for key, n in pairs(po.Totals) do
      n = tonumber(n)
      if type(key) == "string" and n and n ~= 0 then add("O", bare(key), n) end
    end
  end
  if type(gdb.AwardHistory) == "table" then
    local cutoff, count = time() - 60 * 86400, 0
    for _, a in pairs(gdb.AwardHistory) do
      if count >= 600 then break end
      if type(a) == "table" and a.awardedTo and (tonumber(a.timestamp) or 0) > cutoff then
        count = count + 1
        local item = tostring(a.itemLink or ""):match("%[(.-)%]") or ""
        add("G", tonumber(a.timestamp) or 0, bare(a.awardedTo), tonumber(a.itemID) or 0, clean(item), a.OS and 1 or 0, a.SR and 1 or 0)
      end
    end
  end
end

local function buildExport()
  scanSelf()
  local out = {}
  local function add(...) out[#out + 1] = tconcat({ ... }, "^") end
  add("DSHUB1", clean(DB.guild or ""), clean(me), time(), VERSION)

  if DB.tabard and DB.tabard.bg then add("B", DB.tabard.bg, DB.tabard.border or "", DB.tabard.emblem or "") end
  local inGuild = {}
  for _, m in ipairs(DB.roster or {}) do
    inGuild[m.name] = true
    add("M", clean(m.name), clean(m.rank), m.rankIndex or 0, m.level or 0, clean(m.class), clean(m.note), clean(m.officerNote), m.days or 0, m.online or 0)
  end
  local names, listed = {}, {}
  local function consider(name)
    if not listed[name] and (name == me or inGuild[name] or not next(inGuild)) then
      listed[name] = true
      names[#names + 1] = name
    end
  end
  for name in pairs(DB.profiles) do consider(name) end
  for name in pairs(DB.linked) do consider(name) end
  table.sort(names)
  for _, name in ipairs(names) do
    local p = DB.profiles[name] or { version = "link" }
    local source = (name == me and "self") or (DB.profiles[name] and "addon") or "link"
    -- professions: their own addon data, topped up with anything read from a clicked link
    local profs = {}
    for prof, info in pairs(p.profs or {}) do profs[prof] = info end
    for prof, info in pairs(DB.linked[name] or {}) do
      if not profs[prof] or #(profs[prof].recipes or {}) == 0 then profs[prof] = info end
    end
    add("C", clean(name), clean(p.class), p.level or 0, clean(p.spec), clean(p.role), p.ilvl or 0, "", p.seen or 0, source)
    for prof, info in pairs(profs) do
      local list = {}
      for _, id in ipairs(info.recipes or {}) do local d = recipeDetail(id)
        list[#list + 1] = recipeName(id) .. (type(id) == "number" and ("#" .. id .. (d ~= "" and ("#" .. d) or "")) or "") end
      add("P", clean(name), clean(prof), info.skill or 0, info.max or 0, tconcat(list, ";"), info.t or 0)
    end
  end
  for _, name in ipairs(names) do
    local p = DB.profiles[name]
    if p and p.cds then
      for recipe, at in pairs(p.cds) do add("X", clean(name), clean(recipe), at > 0 and math.max(0, at - time()) or 0, at) end
    end
  end
  for name, seen in pairs(DB.seen) do
    if not listed[name] and inGuild[name] and seen.role then
      add("C", clean(name), clean(seen.class), seen.level or 0, "", seen.role, 0, "", seen.t or 0, "raid")
    end
  end
  for _, row in ipairs(DB.guildSkills or {}) do
    if inGuild[row[1]] then add("S", clean(row[1]), clean(row[2]), row[3] or 0) end
  end
  for _, a in ipairs(DB.attendance) do
    add("A", a.t, clean(a.inst), clean(a.boss), a.kill or 0, tconcat(a.names, ";"))
  end
  for _, l in ipairs(DB.loot) do
    add("L", l.t, clean(l.inst), clean(l.boss), clean(l.player), l.id, clean(l.name), l.q or 0, clean(l.slot))
  end
  pcall(gargulLines, add)
  for _, r in pairs(DB.reports or {}) do
    if r.held then
      local body = tostring(r.text or ""):gsub("[%^|\r\n]", " ")
      add("F", r.id, clean(r.who), r.kind or "request", r.t or 0, clean(r.ver), body)
    end
  end
  add("END", #out + 1)
  return tconcat(out, "\n"), #names
end


---------------------------------------------------------------------------
-- /dsa probe: reports what this game client supports, so features are built
-- on facts.  Nothing here changes anything in game.
---------------------------------------------------------------------------
local PROBE_API = {
  "issecretvalue", "LibStub", "ChatThrottleLib",
  "GetGuildTabardFiles", "SetLargeGuildTabardTextures", "SetSmallGuildTabardTextures", "C_GuildInfo.GetGuildTabardInfo", "GetGuildLogoInfo", "C_Club.GetClubInfo", "GetNumGuildMembers", "GetGuildRosterInfo", "GetGuildRosterLastOnline", "C_GuildInfo.GuildRoster", "C_GuildInfo.QueryGuildMembersForRecipe", "C_GuildInfo.QueryGuildMemberRecipes", "QueryGuildRecipes", "GetGuildRecipeInfoPostQuery", "CanViewGuildRecipes",
  "C_GuildInfo.GetGuildRankOrder", "C_GuildInfo.CanViewOfficerNote", "GetNumGuildTradeSkill", "GetGuildTradeSkillInfo", "C_Club.GetGuildClubId",
  "GetProfessions", "GetProfessionInfo", "GetNumSkillLines", "GetSkillLineInfo",
  "C_TradeSkillUI.GetAllRecipeIDs", "C_TradeSkillUI.GetRecipeInfo", "C_TradeSkillUI.IsTradeSkillLinked", "C_TradeSkillUI.IsTradeSkillGuild",
  "C_TradeSkillUI.GetBaseProfessionInfo", "C_TradeSkillUI.GetChildProfessionInfo", "C_TradeSkillUI.GetTradeSkillListLink", "C_TradeSkillUI.OpenTradeSkill",
  "C_TradeSkillUI.GetRecipeCooldown", "C_Spell.GetSpellCooldown", "GetSpellCooldown", "C_Spell.GetSpellInfo",
  "C_TradeSkillUI.GetRecipeSchematic", "C_TradeSkillUI.GetRecipeOutputItemData", "GetNumTradeSkills", "GetTradeSkillInfo", "GetNumCrafts", "GetCraftInfo",
  "C_PartyInfo.InviteUnit", "InviteUnit", "C_PartyInfo.ConvertToRaid", "ConvertToRaid", "SetRaidSubgroup", "SwapRaidSubgroup", "PromoteToAssistant",
  "GetRaidRosterInfo", "UnitIsGroupLeader", "UnitIsGroupAssistant", "DoReadyCheck", "GetLootMethod", "C_PartyInfo.GetLootMethod", "SetLootMethod",
  "GetMasterLootCandidate", "GiveMasterLoot", "C_LootHistory.GetSortedDropsForEncounter", "C_LootHistory.GetItem",
  "NotifyInspect", "CanInspect", "ClearInspectPlayer", "GetInspectSpecialization", "C_PaperDollInfo.GetInspectItemLevel", "GetInventoryItemLink", "GetInventoryItemID",
  "C_SpecializationInfo.GetSpecialization", "C_SpecializationInfo.GetSpecializationInfo", "GetSpecialization", "GetSpecializationInfo", "GetTalentTabInfo",
  "GetNumTalentTabs", "C_ClassTalents.GetActiveConfigID", "GetAverageItemLevel", "UnitGroupRolesAssigned",
  "C_Item.GetItemInfo", "C_Item.GetItemQualityByID", "C_Item.GetItemInfoInstant", "C_Item.RequestLoadItemDataByID", "GetItemInfo", "C_Spell.GetSpellName", "GetSpellInfo",
  "C_ChatInfo.SendAddonMessage", "C_ChatInfo.SendAddonMessageLogged", "C_ChatInfo.SendChatMessage", "SendChatMessage", "C_ChatInfo.InChatMessagingLockdown",
  "C_EncodingUtil.CompressString", "C_EncodingUtil.EncodeBase64", "C_EncodingUtil.SerializeCBOR", "C_EncodingUtil.SerializeJSON",
  "TooltipDataProcessor.AddTooltipPostCall", "C_TooltipInfo.GetHyperlink", "GameTooltip.SetHyperlink",
  "EJ_GetInstanceByIndex", "EJ_GetEncounterInfoByIndex", "C_EncounterJournal.GetLootInfoByIndex", "EJ_GetNumLoot",
  "C_Calendar.OpenCalendar", "C_Calendar.GetNumDayEvents", "C_Calendar.GetDayEvent", "C_Calendar.EventGetNumInvites", "C_Calendar.CreateGuildSignUpEvent",
  "CombatLogGetCurrentEventInfo", "C_DamageMeter.GetAvailableCombatSessions", "GetPlayerInfoByGUID", "C_PlayerInfo.GUIDIsPlayer", "Ambiguate",
  "C_AddOns.IsAddOnLoaded", "C_AddOns.GetAddOnMetadata", "C_Timer.After", "C_Timer.NewTicker", "Settings.RegisterCanvasLayoutCategory",
  "CreateDataProvider", "ScrollUtil.InitScrollBoxListWithScrollBar", "UIDropDownMenu_Initialize", "MenuUtil.CreateContextMenu", "LibDBIcon10_Minimap",
}
local PROBE_EVENTS = {
  "ENCOUNTER_START", "ENCOUNTER_END", "ENCOUNTER_LOOT_RECEIVED", "BOSS_KILL", "CHAT_MSG_LOOT", "LOOT_OPENED", "LOOT_HISTORY_UPDATE_DROP", "START_LOOT_ROLL",
  "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "GUILD_RECIPE_KNOWN_BY_MEMBERS", "CHAT_MSG_SKILL", "PLAYER_LOGOUT", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED", "CRAFT_SHOW", "NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED",
  "INSPECT_READY", "GROUP_ROSTER_UPDATE", "RAID_ROSTER_UPDATE", "GUILD_ROSTER_UPDATE", "READY_CHECK", "READY_CHECK_FINISHED", "PLAYER_REGEN_ENABLED",
  "CHAT_MSG_ADDON", "CHAT_MSG_ADDON_LOGGED", "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CHAT_MSG_WHISPER", "CHAT_MSG_RAID",
  "CALENDAR_UPDATE_EVENT_LIST", "PLAYER_EQUIPMENT_CHANGED", "UPDATE_INSTANCE_INFO", "ZONE_CHANGED_NEW_AREA", "TRADE_ACCEPT_UPDATE", "UI_INFO_MESSAGE",
}

local function show(v)
  if v == nil then return "nil" end
  if secret(v) then return "<secret>" end
  return (tostring(v):gsub("|", "||"):gsub("[\r\n]", " "))
end

local function buildProbe()
  local out = {}
  local function line(k, ...)
    local vals = {}
    for i = 1, select("#", ...) do vals[i] = show((select(i, ...))) end
    out[#out + 1] = k .. " = " .. tconcat(vals, " ; ")
  end
  local function call(k, fn, ...)
    if type(fn) ~= "function" then line(k, "(missing)") return end
    local r = pack(pcall(fn, ...))
    if r[1] then line(k, unpack(r, 2, r.n)) else line(k, "ERROR " .. show(r[2])) end
  end
  local function exists(path)
    local obj = _G
    for part in path:gmatch("[^%.]+") do
      if type(obj) ~= "table" then return false end
      obj = obj[part]
    end
    return obj ~= nil
  end

  line("PROBE", "Dalaran Sharp Assistant " .. VERSION, date and date("%Y-%m-%d %H:%M") or "")
  call("build", GetBuildInfo)
  line("project", WOW_PROJECT_ID, WOW_PROJECT_CAMELOT, WOW_PROJECT_MAINLINE, WOW_PROJECT_CLASSIC)
  call("locale", GetLocale)
  out[#out + 1] = ""
  out[#out + 1] = "[names]"
  call("UnitName", UnitName, "player")
  call("UnitFullName", UnitFullName, "player")
  call("GetUnitName(true)", GetUnitName, "player", true)
  call("realm", GetRealmName)
  call("normalizedRealm", GetNormalizedRealmName)
  call("guild", GetGuildInfo, "player")
  call("UnitClass", UnitClass, "player")
  call("UnitLevel", UnitLevel, "player")
  call("maxLevel", GetMaxPlayerLevel)
  call("IsGuildLeader", IsGuildLeader)
  call("CanEditOfficerNote", C_GuildInfo and C_GuildInfo.CanEditOfficerNote or CanEditOfficerNote)
  call("CanViewOfficerNote", C_GuildInfo and C_GuildInfo.CanViewOfficerNote or CanViewOfficerNote)

  out[#out + 1] = ""
  out[#out + 1] = "[guild crest]"
  call("GetGuildTabardFiles", GetGuildTabardFiles)
  call("C_GuildInfo.GetGuildTabardInfo", C_GuildInfo and C_GuildInfo.GetGuildTabardInfo, "player")
  pcall(function()
    local id = C_Club and C_Club.GetGuildClubId and C_Club.GetGuildClubId()
    line("guild club id", id)
    local info = id and C_Club.GetClubInfo and C_Club.GetClubInfo(id)
    if type(info) == "table" then
      for _, k in ipairs({ "name", "avatarId", "icon", "emblemId", "clubType" }) do line("club." .. k, info[k]) end
    end
  end)
  pcall(function()
    local t = UIParent:CreateTexture()
    line("SetLargeGuildTabardTextures", type(SetLargeGuildTabardTextures))
    if type(SetLargeGuildTabardTextures) == "function" then
      local bg, em, bd = UIParent:CreateTexture(), UIParent:CreateTexture(), UIParent:CreateTexture()
      local ok, err = pcall(SetLargeGuildTabardTextures, "player", em, bg, bd)
      line("draws on textures", ok, err, em:GetTexture(), bg:GetTexture(), bd:GetTexture())
    end
  end)

  out[#out + 1] = ""
  out[#out + 1] = "[guild roster]"
  pcall(function()
    local total, online = GetNumGuildMembers()
    line("members", total, online)
    local myGuid = UnitGUID and UnitGUID("player") or "?"
    local spaces, hyphens, sixty, shown = 0, 0, 0, 0
    for i = 1, total or 0 do
      local r = pack(GetGuildRosterInfo(i))
      local name = r[1]
      if name and not secret(name) then
        if name:find(" ") then spaces = spaces + 1 end
        if name:find("-") then hyphens = hyphens + 1 end
        if r[4] == 60 then sixty = sixty + 1 end
        if r[17] == myGuid then line("my row", unpack(r, 1, r.n)) end
        if shown < 6 and (name:find(" ") or shown < 3) then
          shown = shown + 1
          line("row " .. i, r[1], r[2], r[3], r[4], r[5], r[11], "note:" .. show(r[7]))
        end
      end
    end
    line("names with a space", spaces)
    line("names with a hyphen", hyphens)
    line("level 60 members", sixty)
    for i = 1, 10 do
      local rank = GuildControlGetRankName and GuildControlGetRankName(i)
      if rank and rank ~= "" then line("rank " .. i, rank) end
    end
  end)

  out[#out + 1] = ""
  out[#out + 1] = "[group]"
  call("IsInRaid", IsInRaid)
  call("IsInGroup", IsInGroup)
  call("GetNumGroupMembers", GetNumGroupMembers)
  call("GetInstanceInfo", GetInstanceInfo)
  call("GetLootMethod", (C_PartyInfo and C_PartyInfo.GetLootMethod) or GetLootMethod)
  pcall(function()
    for i = 1, math.min(4, GetNumGroupMembers() or 0) do call("raid " .. i, GetRaidRosterInfo, i) end
  end)

  out[#out + 1] = ""
  out[#out + 1] = "[my character]"
  call("GetProfessions", GetProfessions)
  pcall(function()
    local list = pack(GetProfessions())
    for i = 1, list.n do if list[i] then call("profession " .. i, GetProfessionInfo, list[i]) end end
  end)
  call("GetSpecialization", (C_SpecializationInfo and C_SpecializationInfo.GetSpecialization) or GetSpecialization)
  call("GetNumTalentTabs", GetNumTalentTabs)
  pcall(function() for i = 1, 3 do if GetTalentTabInfo then call("talent tab " .. i, GetTalentTabInfo, i) end end end)
  call("GetAverageItemLevel", GetAverageItemLevel)
  call("head link", GetInventoryItemLink, "player", 1)
  call("UnitGroupRolesAssigned", UnitGroupRolesAssigned, "player")
  pcall(function()
    local T = C_TradeSkillUI
    if T and T.GetBaseProfessionInfo then
      local info = T.GetBaseProfessionInfo()
      if type(info) == "table" then
        local keys = {}
        for k, v in pairs(info) do keys[#keys + 1] = k .. ":" .. show(v) end
        table.sort(keys)
        line("open profession window", tconcat(keys, ", "))
        call("IsTradeSkillLinked", T.IsTradeSkillLinked)
        local ids = T.GetAllRecipeIDs and T.GetAllRecipeIDs() or {}
        line("recipe ids", #ids)
      end
    end
  end)

  out[#out + 1] = ""
  out[#out + 1] = "[seen this session]"
  local d = DB.debug or {}
  line("link types in chat", d.linkTypes and tconcat(d.linkTypes, ",") or "none yet")
  line("last profession link", d.tradeLink or "none yet")
  line("last loot message", d.lootMsg or "none yet")
  line("last addon sender", d.addonSender or "none yet")
  line("last guild chat sender", d.guildSender or "none yet")
  line("last encounter", d.encounter or "none yet")
  line("guild profession roster rows", d.guildSkillRows or "not checked")
  for i, row in ipairs(d.guildSkillSample or {}) do line("guild profession row " .. i, row) end
  line("sheet data", hub and (#hub.roster .. " raiders, from " .. tostring(DB.hubFrom)) or "none")
  line("linked professions saved", (function() local n = 0 for _ in pairs(DB.linked) do n = n + 1 end return n end)())

  out[#out + 1] = ""
  out[#out + 1] = "[other addons]"
  pcall(function()
    local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    local meta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    for _, name in ipairs({ "Gargul", "BigWigs", "DBM-Core", "MethodRaidTools", "MRT", "Details", "WeakAuras", "RCLootCouncil", "Questie", "TomTom" }) do
      local ok, isLoaded = pcall(loaded, name)
      if ok and isLoaded then line(name, "loaded", meta and meta(name, "Version")) end
    end
    local G = _G.Gargul
    line("Gargul global", type(G))
    if type(G) == "table" then
      local keys = {}
      for k, v in pairs(G) do if type(k) == "string" and #keys < 80 then keys[#keys + 1] = k .. ":" .. type(v):sub(1, 1) end end
      table.sort(keys)
      line("Gargul keys", tconcat(keys, " "))
    end
    for _, name in ipairs({ "GargulDB", "GargulHistoryDB" }) do
      local t = _G[name]
      if type(t) == "table" then
        local keys = {}
        for k in pairs(t) do if type(k) == "string" and #keys < 60 then keys[#keys + 1] = k end end
        table.sort(keys)
        line(name .. " keys", tconcat(keys, " "))
      end
    end
  end)

  out[#out + 1] = ""
  out[#out + 1] = "[functions]"
  local yes, no = {}, {}
  for _, path in ipairs(PROBE_API) do
    local list = exists(path) and yes or no
    list[#list + 1] = path
  end
  out[#out + 1] = "HAS: " .. tconcat(yes, ", ")
  out[#out + 1] = "MISSING: " .. tconcat(no, ", ")

  out[#out + 1] = ""
  out[#out + 1] = "[events]"
  local tester, good, bad = CreateFrame("Frame"), {}, {}
  for _, event in ipairs(PROBE_EVENTS) do
    local list = pcall(tester.RegisterEvent, tester, event) and good or bad
    list[#list + 1] = event
  end
  pcall(tester.UnregisterAllEvents, tester)
  out[#out + 1] = "OK: " .. tconcat(good, ", ")
  out[#out + 1] = "REJECTED: " .. tconcat(bad, ", ")
  out[#out + 1] = "END OF PROBE"
  return tconcat(out, "\n")
end

-- Notes raw samples of things the probe reports on.
local function noteChat(kind, msg, sender)
  local d = DB.debug
  if kind == "guild" and sender and not secret(sender) then d.guildSender = sender end
  if not msg or secret(msg) then return end
  local guid = msg:match("|Htrade:([^:|]+)")
  if guid then lastTradeGUID, lastTradeTime = guid, time() end
  for linkType in msg:gmatch("|H(%a+):") do
    d.linkTypes = d.linkTypes or {}
    local known = false
    for _, t in ipairs(d.linkTypes) do if t == linkType then known = true end end
    if not known and #d.linkTypes < 20 then d.linkTypes[#d.linkTypes + 1] = linkType end
    if linkType == "trade" or linkType == "profession" or linkType == "tradeskill" then d.tradeLink = msg:sub(1, 300) end
  end
end

-- What a regular member sees: what is being shared, and what still needs a window opened.
local function buildMineView()
  scanSelf()
  local p = DB.profiles[me]
  local out = {}
  local function add(text) out[#out + 1] = text or "" end
  add("|cfff5c542Shared with your guild officers|r")
  add("  " .. me .. ", level " .. (p.level or "?") .. " " .. (p.spec ~= "" and p.spec or "") .. " " .. (p.class or ""))
  add("  Professions, recipes and item level are sent automatically. Nothing else leaves the game.")
  add()
  add("|cfff5c542Professions|r")
  local names = {}
  for name in pairs(p.profs or {}) do names[#names + 1] = name end
  table.sort(names)
  if #names == 0 then add("  None found.") end
  for _, name in ipairs(names) do
    local prof = p.profs[name]
    local n = prof.recipes and #prof.recipes or 0
    local when
    if NO_WINDOW[name] then when = "nothing to read"
    elseif not prof.checked then when = "|cffff6b6bnot read yet: open the window once|r"
    else
      local age = time() - prof.checked
      when = age < 3600 and "read just now" or age < 172800 and ("read " .. math.floor(age / 3600) .. " h ago") or ("read " .. math.floor(age / 86400) .. " days ago")
      if age > STALE_DAYS * 86400 then when = "|cffffb347" .. when .. ": open the window again|r" end
    end
    add(string.format("  %s  %s/%s   %d recipes   %s", name, tostring(prof.skill or 0), tostring(prof.max or 0), n, when))
  end
  add()
  add("To update a profession, open its window (your profession book, then click the profession). That is all.")
  add("New recipes are picked up by themselves whenever you learn them.")
  return tconcat(out, "\n")
end

---------------------------------------------------------------------------
-- window: all drawing lives in UI.lua; this hands it what it needs
---------------------------------------------------------------------------
ns.api = {
  DB = function() return DB end,
  me = function() return me end,
  hub = function() return hub end,
  online = function() return online end,
  known = function() return known end,
  iAmOfficer = iAmOfficer,
  isOfficer = isOfficer,
  canon = canon,
  say = say,
  secret = secret,
  scanSelf = scanSelf,
  submitReport = submitReport,
  reports = function() return DB.reports or {} end,
  scanTradeSkill = scanTradeSkill,
  scanRoster = scanRoster,
  staleProfessions = staleProfessions,
  recipeName = recipeName,
  recipeInfo = recipeInfo,
  itemName = itemName,
  itemIcon = itemIcon,
  buildExport = buildExport,
  buildProbe = buildProbe,
  importSheet = importSheet,
  crafterProfiles = crafterProfiles,
  allowed = allowed,
  isPaused = isPaused,
  guildCheck = guildCheck,
  guildName = GUILD_NAME,
  announceHub = announceHub,
  logAttendance = logAttendance,
  myHash = myHash,
  noWindow = NO_WINDOW,
  staleDays = STALE_DAYS,
  version = VERSION,
  classHex = CLASS_HEX,
  instanceKind = instanceKind,
  shareNow = function()
    lastFullSend, lastHello, helloHash = 0, 0, nil
    scanSelf()
    sendHello()
    sendFull()
  end,
  setRole = function(role)
    DB.my.role = role
    scanSelf()
    lastHello, helloHash = 0, nil
    sendHello()
  end,
  officersOnline = function()
    for name, rank in pairs(known) do
      if rank <= OFFICER_RANK and online[name] and name ~= me then return true end
    end
    return false
  end,
}

local function showWindow(newView, text)
  if ns.UI and ns.UI.Show then
    local ok, err = pcall(ns.UI.Show, newView, text)
    if not ok then say("|cffff6b6bwindow error: " .. tostring(err) .. "|r") end
  else
    say("the window file (UI.lua) did not load.")
  end
end

---------------------------------------------------------------------------
-- slash command
---------------------------------------------------------------------------
SLASH_DSASSISTANT1, SLASH_DSASSISTANT2, SLASH_DSASSISTANT3 = "/dsa", "/hub", "/sharp"
SlashCmdList.DSASSISTANT = function(input)
  local cmd, arg = (input or ""):match("^(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()
  local g = guildCheck()
  if g == true and (cmd == "off" or cmd == "on" or cmd == "pause" or cmd == "resume") then
    DB.my.paused = (cmd == "off" or cmd == "pause") or nil
    say(DB.my.paused and "sharing and syncing are OFF. Nothing is sent or received until you turn it on with /dsa on." or "sharing and syncing are ON.")
    if UI and UI.Refresh then pcall(UI.Refresh) end
    return
  end
  if g == true and cmd == "minimap" then
    DB.my.mmHidden = not DB.my.mmHidden or nil
    say("minimap button " .. (DB.my.mmHidden and "hidden. Type /dsa minimap to show it again." or "shown."))
    if UI and UI.Minimap then pcall(UI.Minimap) end
    return
  end
  if g ~= true then
    say(g == nil and "still waiting for the game to load your guild. Try again in a few seconds." or ("this addon is for members of " .. GUILD_NAME .. ". It is switched off on this character."))
    return
  end
  if cmd == "" or cmd == "export" or cmd == "import" or cmd == "guild" then
    if C_GuildInfo and C_GuildInfo.GuildRoster then pcall(C_GuildInfo.GuildRoster) end
    if QueryGuildRecipes then pcall(QueryGuildRecipes) end
    pcall(scanGuildSkills)
    pcall(scanTradeSkill)
    showWindow(cmd ~= "" and cmd or nil)
    remindStale(true)
  elseif cmd == "spec" then
    DB.my.spec = arg ~= "" and arg or nil
    say("Spec set to " .. (DB.my.spec or "automatic") .. ".")
  elseif cmd == "role" then
    local role = ({ tank = "Tank", healer = "Healer", heal = "Healer", dps = "DPS" })[arg:lower()]
    DB.my.role = role
    say("Role set to " .. (role or "automatic (use tank, healer or dps)") .. ".")
  elseif cmd == "main" then
    DB.my.main = arg ~= "" and arg or nil
    say(DB.my.main and ("This character is marked as an alt of " .. DB.my.main .. ".") or "This character is marked as a main.")
  elseif cmd == "probe" then
    pcall(scanGuildSkills)
    local ok, text = pcall(buildProbe)
    showWindow("probe", ok and text or ("PROBE FAILED: " .. tostring(text)))
  elseif cmd == "scan" then
    local T = C_TradeSkillUI
    if not T then say("No C_TradeSkillUI on this client.") return end
    local ids = T.GetAllRecipeIDs and T.GetAllRecipeIDs() or {}
    local learned, firstErr = 0, nil
    for _, id in ipairs(ids) do
      local ok, r = pcall(T.GetRecipeInfo, id)
      if ok and r and r.learned then learned = learned + 1 elseif not ok then firstErr = firstErr or tostring(r) end
    end
    local info = (T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()) or {}
    local isG = T.IsTradeSkillGuild and T.IsTradeSkillGuild()
    local lk = linkedOwner and linkedOwner()
    say("Profession window: " .. tostring(info.professionName) .. " / parent " .. tostring(info.parentProfessionName) .. ", " .. #ids .. " recipes listed, " .. learned .. " learned, guild view " .. tostring(isG) .. ", linked " .. tostring(lk) .. (firstErr and (", error: " .. firstErr) or ""))
    pcall(scanTradeSkill)
    local sample
    for _, id in ipairs(ids) do local r = T.GetRecipeInfo(id) if r and r.learned then sample = id break end end
    if sample then
      local ri = recipeInfo(sample)
      say("recipe details: " .. tostring(DB.names[sample]) .. " icon " .. tostring(ri and ri.icon) .. ", makes item " .. tostring(ri and ri.item) .. ", " .. #(ri and ri.mats or {}) .. " materials")
    end
    for name, info2 in pairs(DB.profiles[me] and DB.profiles[me].profs or {}) do say("saved: " .. name .. " " .. #(info2.recipes or {}) .. " recipes") end
  elseif cmd == "who" then
    local rank = known[me]
    say("You are " .. tostring(me) .. ", guild rank index " .. tostring(rank) .. (iAmOfficer() and " (officer: you collect members' data)." or " (NOT an officer: you only share your own data; officers are rank index " .. OFFICER_RANK .. " or lower)."))
    local n, withProfs = 0, 0
    for name, p in pairs(DB.profiles) do
      if name ~= me then
        n = n + 1
        local c = 0
        for _, info in pairs(p.profs or {}) do c = c + #(info.recipes or {}) end
        if c > 0 then withProfs = withProfs + 1 end
        say(name .. ": " .. (p.version and ("addon v" .. p.version) or "addon") .. ", " .. c .. " recipes, heard " .. date("%m/%d %H:%M", p.seen or 0))
      end
    end
    say(n .. " other member(s) heard from, " .. withProfs .. " with recipes. Anyone missing was not online with the addon while you were, or has not opened their profession windows yet.")
  elseif cmd == "snap" then
    say(logAttendance("Manual check", false, true) and "Attendance logged." or "You need to be in a raid group (not a battleground) to log attendance.")
  elseif cmd == "clearlogs" then
    DB.attendance, DB.loot = {}, {}
    say("Attendance and loot logs cleared.")
  else
    say("/dsa  opens the window (/hub and /sharp work too). Everyone sees what they share; officers also get Members, Teams, Crafters, Raids and Sync.")
    say("/dsa spec <name>,  /dsa role tank|healer|dps,  /dsa main <character>")
    say("/dsa snap  logs raid attendance now,  /dsa clearlogs  empties the logs")
    say("/dsa probe  reports what this game client supports,  /dsa who  shows whose data you have received")
    return
  end
  if cmd == "spec" or cmd == "role" or cmd == "main" then scanSelf() sendHello() end
end

---------------------------------------------------------------------------
-- events
---------------------------------------------------------------------------
local handlers = {}

function handlers.ADDON_LOADED(name)
  if name ~= ADDON then return end
  DalaranSharpAssistantDB = DalaranSharpAssistantDB or {}
  DB = DalaranSharpAssistantDB
  DB.debug = {}
  DB.profiles, DB.names, DB.attendance, DB.loot, DB.my, DB.linked = DB.profiles or {}, DB.names or {}, DB.attendance or {}, DB.loot or {}, DB.my or {}, DB.linked or {}
  DB.seen = DB.seen or {}
  DB.reports = DB.reports or {}
end

function handlers.PLAYER_LOGIN()
  me = fullName("player")
  local first = UnitName("player")
  if first and first ~= me and DB.profiles[first] then -- data saved under the first name by an older version
    DB.profiles[me] = DB.profiles[me] or DB.profiles[first]
    DB.profiles[first] = nil
  end
  if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX) end
  loadHub()
  scanSelf()
  pcall(scanRoster)
  if ns.UI and ns.UI.Init then pcall(ns.UI.Init) end
  C_Timer.NewTicker(1.2, pump)
  C_Timer.After(20, function()
    if not allowed() then return end
    scanSelf() pcall(scanTradeSkill) sendHello()
    pcall(loadHubFile)
    announceHub()
    askHub()
  end)
  C_Timer.After(45, function() if allowed() and not InCombatLockdown() then pcall(remindStale) end end)
  C_Timer.NewTicker(1800, function() if allowed() and not InCombatLockdown() then pcall(remindStale) end end)
  C_Timer.NewTicker(40, function() pcall(askMissing) end)
  C_Timer.NewTicker(90, function()
    if allowed() and not InCombatLockdown() then scanSelf() sendHello() pcall(resendReports) end
  end)
  C_Timer.NewTicker(1800, announceHub)
  C_Timer.After(8, function()
    if not allowed() then return end
    say(iAmOfficer() and "loaded. Type |cffffffff/dsa|r for the guild panel." or "loaded. It shares your professions with the guild by itself. |cffffffff/dsa|r shows what is shared and who crafts what.")
  end)
end

-- The game only writes saved data to disk at logout or reload, so the officers' export is
-- prepared here, line by line, for the desktop helper to pick up and upload to the sheet.
function handlers.PLAYER_LOGOUT()
  if not DB or not me or not iAmOfficer() or not allowed() then return end
  local ok, text = pcall(buildExport)
  if ok and text then
    local lines = {}
    for line in text:gmatch("[^\n]+") do lines[#lines + 1] = line end
    DB.exportLines, DB.exportTime = lines, time()
  end
end

handlers.GUILD_ROSTER_UPDATE = function() pcall(scanRoster) end
handlers.GUILD_TRADESKILL_UPDATE = function() pcall(scanGuildSkills) end
handlers.CHAT_MSG_ADDON = function(prefix, text, channel, sender, ...)
  if prefix == PREFIX and not secret(sender) then DB.debug.addonSender = sender end
  pcall(onAddonMessage, prefix, text, channel, sender, ...)
end
handlers.CHAT_MSG_LOOT = function(msg)
  if not secret(msg) then DB.debug.lootMsg = msg:sub(1, 300) end
  pcall(parseLootChat, msg)
end
handlers.CHAT_MSG_GUILD = function(msg, sender) pcall(noteChat, "guild", msg, sender) end
handlers.CHAT_MSG_OFFICER = function(msg, sender) pcall(noteChat, "officer", msg, sender) end
handlers.CHAT_MSG_WHISPER = function(msg, sender) pcall(noteChat, "whisper", msg, sender) end
handlers.CHAT_MSG_RAID = function(msg, sender) pcall(noteChat, "raid", msg, sender) end
handlers.ENCOUNTER_LOOT_RECEIVED = function(_, _, link, _, player) pcall(logLoot, player, link) end
handlers.ENCOUNTER_END = function(id, name, difficulty, size, success)
  DB.debug.encounter = tconcat({ show(id), show(name), show(difficulty), show(size), show(success) }, " ; ")
  pcall(logAttendance, (name and not secret(name)) and name or "Unknown boss", success == 1)
end
local function tradeSkillChanged()
  pcall(scanTradeSkill)
  sendHello()
end
handlers.TRADE_SKILL_SHOW = function() C_Timer.After(1, tradeSkillChanged) end
handlers.TRADE_SKILL_LIST_UPDATE = function() C_Timer.After(0.5, tradeSkillChanged) end
handlers.NEW_RECIPE_LEARNED = handlers.TRADE_SKILL_LIST_UPDATE
handlers.TRADE_SKILL_DATA_SOURCE_CHANGED = handlers.TRADE_SKILL_LIST_UPDATE

frame:SetScript("OnEvent", function(_, event, ...)
  local h = handlers[event]
  if h then h(...) end
end)
for event in pairs(handlers) do pcall(frame.RegisterEvent, frame, event) end
