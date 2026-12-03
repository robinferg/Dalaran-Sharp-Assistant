-- Dalaran Sharp Assistant (one addon for the whole guild)
--   every member : quietly shares their professions, recipes and gear with the officers
--   officers     : the full window below, plus the desktop helper upload
--   game -> sheet : /dsa > Export, paste into Guild Hub > Import from addon
--   sheet -> game : Guild Hub > Copy for addon, paste into /dsa > Import
--   officer -> officer : sheet data is passed on automatically over the guild channel
-- This addon never hooks or modifies Blizzard code.
local ADDON = ...
local VERSION = "2.1.0"
local PREFIX = "DSHUB"
local CHUNK = 220
local LOOT_MIN_QUALITY = 4 -- epic and above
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
  local gear = {}
  for _, slot in ipairs(GEAR_SLOTS) do
    local link = GetInventoryItemLink("player", slot)
    if link and not secret(link) then
      local id, name = link:match("item:(%d+)"), link:match("%[(.-)%]")
      if id then gear[#gear + 1] = { slot = slot, id = tonumber(id), name = name or "" } end
    end
  end
  p.gear = gear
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
  local gear = {}
  for _, g in ipairs(p.gear or {}) do gear[#gear + 1] = g.slot .. "=" .. g.id .. "=" .. clean(g.name) end
  parts[#parts + 1] = "E;" .. tconcat(gear, ",")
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
local onHubMessage -- defined further down, with the spreadsheet data code
local lastFullSend, lastHello, helloHash, tokens = 0, 0, nil, 4

local function sendRaw(text)
  if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) or not IsInGuild() then return true end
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

local function onAddonMessage(prefix, text, channel, sender)
  if prefix ~= PREFIX or secret(text) or secret(sender) then return end
  sender = short(sender)
  if not sender or sender == me then return end
  local kind, rest = text:match("^(%u)%^(.*)$")
  -- Members only ever answer a request for their own data; officers collect everything.
  if kind ~= "Q" and not iAmOfficer() then return end
  if kind == "V" or kind == "W" or kind == "Y" then return onHubMessage(kind, rest, sender) end
  if kind == "H" then
    local known = DB.profiles[sender]
    if known and known.hash == rest then known.seen = time() return end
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
      end
    end
  end
end

---------------------------------------------------------------------------
-- guild roster, attendance, loot
---------------------------------------------------------------------------
local lastRosterScan = 0
local function scanRoster()
  if not IsInGuild() or time() - lastRosterScan < 5 then return end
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
      roster[#roster + 1] = { name = name, rank = rank, rankIndex = rankIndex, level = level, class = classLocal or classFile, note = note, officerNote = officerNote, days = days }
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
  local h = { time = 0, teams = {}, roster = {}, byName = {}, crafters = {}, tiers = {}, assignments = {} }
  for _, line in ipairs(lines) do
    local f = {}
    for v in (line .. "^"):gmatch("(.-)%^") do f[#f + 1] = v end
    local kind = f[1]
    if kind == "DSSHEET1" then
      h.time = tonumber(f[2]) or 0
    elseif kind == "T" then
      h.teams[#h.teams + 1] = { name = f[2], leads = split(f[3], ";") }
    elseif kind == "R" then
      local r = { name = f[2], nick = f[3], class = f[4], role = f[5], spec = f[6], team = f[7], group = tonumber(f[8]), status = f[9], main = f[10], matched = f[11] == "1" }
      h.roster[#h.roster + 1] = r
      h.byName[r.name] = r
    elseif kind == "K" then
      h.crafters[#h.crafters + 1] = { prof = f[2], name = f[3], spec = f[4] }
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

local hubSent, hubAsked, hubParts = {}, {}, {}

local function announceHub()
  if hub and hub.time > 0 then enqueue("V^" .. hub.time) end
end

local function importSheet(text, from)
  local parsed, err = parseSheet(text)
  if not parsed then return false, err end
  if from and hub and parsed.time <= hub.time then return false, "older" end
  DB.hubRaw, DB.hubFrom, hub = text, from or me, parsed
  return true
end

onHubMessage = function(kind, rest, sender)
  if not isOfficer(sender) then return end
  if kind == "V" then
    local stamp = tonumber(rest)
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

local function buildExport()
  scanSelf()
  local out = {}
  local function add(...) out[#out + 1] = tconcat({ ... }, "^") end
  add("DSHUB1", clean(DB.guild or ""), clean(me), time(), VERSION)

  local inGuild = {}
  for _, m in ipairs(DB.roster or {}) do
    inGuild[m.name] = true
    add("M", clean(m.name), clean(m.rank), m.rankIndex or 0, m.level or 0, clean(m.class), clean(m.note), clean(m.officerNote), m.days or 0)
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
      for _, id in ipairs(info.recipes or {}) do list[#list + 1] = recipeName(id) end
      add("P", clean(name), clean(prof), info.skill or 0, info.max or 0, tconcat(list, ";"), info.t or 0)
    end
    local gear = {}
    for _, g in ipairs(p.gear or {}) do gear[#gear + 1] = (SLOT_NAMES[g.slot] or g.slot) .. "=" .. g.id .. "=" .. clean(g.name) end
    if #gear > 0 then add("E", clean(name), tconcat(gear, ";")) end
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
  add("  Gear, item level and professions are sent automatically. Nothing else leaves the game.")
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
-- window: Export | Import | Guild
---------------------------------------------------------------------------
local window
local view = "export"
local TITLE = "|cff66ccffDalaran Sharp Assistant|r  "

local function showWindow(newView, text)
  if not window then
    local f = CreateFrame("Frame", "DalaranSharpAssistantWindow", UIParent, "BackdropTemplate")
    f:SetSize(620, 460)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    f:SetBackdropColor(0.04, 0.05, 0.09, 0.96)
    f:SetBackdropBorderColor(0.4, 0.8, 1, 1)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)

    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    f.title:SetPoint("TOPLEFT", 16, -14)
    f.status = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.status:SetPoint("TOPLEFT", 16, -40)
    f.status:SetPoint("RIGHT", -16, 0)
    f.status:SetJustifyH("LEFT")
    f.hint = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.hint:SetPoint("BOTTOMLEFT", 16, 44)
    f.hint:SetPoint("RIGHT", -16, 0)
    f.hint:SetJustifyH("LEFT")

    local scroll = CreateFrame("ScrollFrame", "DalaranSharpAssistantScroll", f, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 16, -74)
    scroll:SetPoint("BOTTOMRIGHT", -36, 66)
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    edit:SetFontObject(ChatFontSmall)
    edit:SetWidth(560)
    edit:SetMaxLetters(0)
    edit:SetScript("OnEscapePressed", function() f:Hide() end)
    scroll:SetScrollChild(edit)
    f.edit = edit

    local function button(text, width, point, x, y, onClick)
      local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
      b:SetSize(width, 24)
      b:SetPoint(point, x, y)
      b:SetText(text)
      b:SetScript("OnClick", onClick)
      return b
    end
    f.bGuild = button("Guild", 70, "TOPRIGHT", -16, -10, function() showWindow("guild") end)
    f.bImport = button("Import", 70, "TOPRIGHT", -90, -10, function() showWindow("import") end)
    f.bExport = button("Export", 70, "TOPRIGHT", -164, -10, function() showWindow("export") end)
    f.action = button("Select all", 190, "BOTTOMLEFT", 16, 14, function()
      if view == "import" then
        local ok, err = importSheet(edit:GetText() or "")
        if ok then
          say("spreadsheet data imported. Sharing it with the other officers now.")
          announceHub()
          showWindow("guild")
        else
          say("|cffff6b6b" .. (err or "Import failed.") .. "|r")
        end
      else
        edit:SetFocus()
        edit:HighlightText()
      end
    end)
    f.bAttend = button("Log raid attendance", 190, "BOTTOMLEFT", 214, 14, function()
      if logAttendance("Manual check", false, true) then say("Attendance logged for " .. GetNumGroupMembers() .. " raiders.") else say("You need to be in a raid group (not a battleground) to log attendance.") end
    end)
    button("Close", 120, "BOTTOMRIGHT", -16, 14, function() f:Hide() end)
    window = f
  end
  view = newView or view
  local f = window
  local officer = iAmOfficer()
  if not officer and view ~= "probe" then view = "mine" end -- members only ever see their own data
  for _, b in ipairs({ f.bGuild, f.bImport, f.bExport, f.bAttend }) do b:SetShown(officer) end
  f.action:SetShown(view ~= "mine")
  f.action:SetText(view == "import" and "Import pasted text" or "Select all")
  if view == "mine" then
    f.title:SetText(TITLE .. "my data")
    f.status:SetText("What your guild officers can see from you. Open a profession window once and it is shared for you.")
    f.hint:SetText("Nothing to copy or paste. You can close this window.")
    f.edit:SetText(buildMineView())
  elseif view == "probe" then
    f.title:SetText(TITLE .. "probe")
    f.status:SetText("Press Ctrl+C and paste this to Claude. It lists what this game client supports.")
    f.hint:SetText("Nothing here is sent anywhere. It only leaves the game if you paste it.")
    f.edit:SetText(text or "")
  elseif view == "import" then
    f.title:SetText(TITLE .. "import from sheet")
    f.status:SetText("In the sheet choose  Guild Hub > Copy for addon.  Click in the box below, press Ctrl+V, then press Import pasted text.")
    f.hint:SetText("Only one officer needs to do this. Everyone else running the addon receives it.")
    f.edit:SetText("")
  elseif view == "guild" then
    f.title:SetText(TITLE .. "guild")
    f.status:SetText("Teams, crafters and assignments from the spreadsheet.  [T] tank  [H] healer  [D] dps  (off) offline")
    f.hint:SetText("Change anything in the sheet, then Copy for addon and Import again to refresh this.")
    f.edit:SetText(buildGuildView())
  else
    view = "export"
    f.title:SetText(TITLE .. "export to sheet")
    f.hint:SetText("Press Ctrl+C, then in the sheet use  Guild Hub > Import from addon  and paste.")
    local export, shared = buildExport()
    f.status:SetText(string.format("Roster: |cffffffff%d|r members   Characters with detail: |cffffffff%d|r   Boss pulls: |cffffffff%d|r   Drops: |cffffffff%d|r", #(DB.roster or {}), shared, #DB.attendance, #DB.loot))
    f.edit:SetText(export)
  end
  f:Show()
  f.edit:SetFocus()
  if view == "export" or view == "probe" then f.edit:HighlightText() else f.edit:SetCursorPosition(0) end
  if view == "mine" then f.edit:ClearFocus() end
end

---------------------------------------------------------------------------
-- slash command
---------------------------------------------------------------------------
SLASH_DSASSISTANT1, SLASH_DSASSISTANT2, SLASH_DSASSISTANT3 = "/dsa", "/hub", "/sharp"
SlashCmdList.DSASSISTANT = function(input)
  local cmd, arg = (input or ""):match("^(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()
  if cmd == "" or cmd == "export" or cmd == "import" or cmd == "guild" then
    if C_GuildInfo and C_GuildInfo.GuildRoster then pcall(C_GuildInfo.GuildRoster) end
    if QueryGuildRecipes then pcall(QueryGuildRecipes) end
    pcall(scanGuildSkills)
    pcall(scanTradeSkill)
    showWindow(cmd == "" and (hub and "guild" or "export") or cmd)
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
  elseif cmd == "snap" then
    say(logAttendance("Manual check", false, true) and "Attendance logged." or "You need to be in a raid group (not a battleground) to log attendance.")
  elseif cmd == "clearlogs" then
    DB.attendance, DB.loot = {}, {}
    say("Attendance and loot logs cleared.")
  else
    say("/dsa  opens the window (/hub and /sharp work too). Members see their own shared data; officers get Export, Import and Guild views.")
    say("/dsa spec <name>,  /dsa role tank|healer|dps,  /dsa main <character>")
    say("/dsa snap  logs raid attendance now,  /dsa clearlogs  empties the logs")
    say("/dsa probe  reports what this game client supports")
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
  C_Timer.NewTicker(1.2, pump)
  C_Timer.After(20, function() scanSelf() pcall(scanTradeSkill) sendHello() announceHub() end)
  C_Timer.After(45, function() if not InCombatLockdown() then pcall(remindStale) end end)
  C_Timer.NewTicker(1800, function() if not InCombatLockdown() then pcall(remindStale) end end)
  C_Timer.NewTicker(40, function() pcall(askMissing) end)
  C_Timer.NewTicker(90, function()
    if not InCombatLockdown() then scanSelf() sendHello() end
  end)
  C_Timer.NewTicker(1800, announceHub)
  C_Timer.After(8, function()
    say(iAmOfficer() and "loaded. Type |cffffffff/dsa|r for the guild panel." or "loaded. It shares your professions with the guild officers by itself. |cffffffff/dsa|r shows what is shared.")
  end)
end

-- The game only writes saved data to disk at logout or reload, so the officers' export is
-- prepared here, line by line, for the desktop helper to pick up and upload to the sheet.
function handlers.PLAYER_LOGOUT()
  if not DB or not me or not iAmOfficer() then return end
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
