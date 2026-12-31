-- Drivers: who announced themselves, and how they react to requests: one to one of them, or many
local _, F = ...
local Channel, Raid = F.Channel, F.Raid
local clean, trimmed, coins, keyOf = F.clean, F.trimmed, F.coins, F.keyOf

local PACK, MOST = 10, 1000 -- most requests waiting in my own outbox at once (the game lets one message a second through); most in all
local LAST, SILENT = 30, 150 -- s for the answers after the last pack; s after which a driver who says nothing is gone
local SILENT_HOME = 660 -- the same at home, as Wuber 3.0.1 has it (its drivers may be silent for 9 minutes)
local WHY = { closed = "closed", price = "price too low", busy = "busy", hold = "later", full = "full", blocked = "blocked",
	invite = "invite refused" }
local ONE = 15 -- s between two single requests to a driver (their Wuber hears a passenger 4 times at once, then once every 15 s)
local STATES, WORD = { "open", "busy", "paused", "closed", "silent" }, { open = "|cff40ff40open|r", busy = "|cffffc040busy|r",
	paused = "|cffffc040paused|r", closed = "|cffa0a0a0closed|r", silent = "|cffff6060silent|r" }

local Drivers = {
	MOST = MOST, LAST = LAST, ONE = ONE,
	place = nil, -- the many requests go to the drivers who stand there only; nil: to all
}
F.Drivers = Drivers

-- key -> { key, name, dest, price, hour, state, version, at }: every driver heard, by their own last word (hour: WUBER HOUR, with fares
-- under 1g), and of the last single request to them { id, askedAt, heard, said, refused }
local drivers = {}
local checked -- { key, name, dest, price } and, as with a driver, { id, askedAt, heard, said, refused }
local bots, order = {}, {} -- key -> { name, id, sent, heard, yes, no, invites, why }; order: the keys as they were first asked
local asked = {} -- request id -> { key, heard }
local left, endAt, quietAt, askedAt, note = 0, nil, 0, -100, ""

---------------------------------------------------------------------------
-- Who drives
---------------------------------------------------------------------------

local function stateOf(d) return d.state ~= "closed" and GetTime() - d.at > (F.atHome() and SILENT_HOME or SILENT) and "silent" or d.state end
local function takes(d) -- (a request to them makes sense)
	local state = stateOf(d)
	return (state == "open" or state == "busy") and d.price ~= nil and d.dest ~= ""
end
function Drivers.list(which)
	local list = {}
	for _, d in pairs(drivers) do if not which or which(d) then list[#list + 1] = d end end
	table.sort(list, function(a, b) return a.key < b.key end)
	return list
end
function Drivers.aimed() return Drivers.list(function(d) return takes(d) and (not Drivers.place or d.dest == Drivers.place) end) end
function Drivers.knows(key) return drivers[key] ~= nil end

function Drivers.said(name, key, f)
	if f[10] ~= F.faction then return end
	local d, price = drivers[key] or { key = key }, tonumber(f[5])
	d.name, d.dest, d.state, d.version, d.hour, d.at = name, f[1] or "", f[7] or "", f[11] or "", f[33] == "1", GetTime()
	d.price = price and price >= 0 and price < 1e9 and price or nil
	drivers[key] = d
end
function Drivers.closed(key)
	if drivers[key] then drivers[key].state, drivers[key].at = "closed", GetTime() end
end

---------------------------------------------------------------------------
-- One request
---------------------------------------------------------------------------

local function letters(n)
	local s = ""
	for _ = 1, n do
		local k = math.random(0, 51)
		s = s .. string.char(k < 26 and 65 + k or 71 + k)
	end
	return s
end
local function request(d)
	local id = letters(6)
	Channel.send(table.concat({ "R", 1, id, d.dest, d.price, 0, 0, F.VERSION }, "~"), d.name) -- (0, 0: no rank, no rides)
	return id
end
local function cancel(id, name, first) Channel.send("C~1~" .. id, name, first) end

function Drivers.running() return left > 0 or endAt ~= nil end
function Drivers.cannotAsk()
	return Raid.on and "Stop the raid first." or IsInGroup() and "Leave your group first."
		or Drivers.running() and "Stop the mass requests first."
end
function Drivers.mayProbe(d) return takes(d) and not (d.askedAt and GetTime() - d.askedAt < ONE) end
function Drivers.probe(d)
	if Drivers.cannotAsk() or not Drivers.mayProbe(d) then return end
	d.id, d.askedAt, d.heard, d.said, d.refused = request(d), GetTime(), false, nil, nil
	Channel.pump()
end

-- "Check": one request to anybody by name. Whoever runs Wuber answers it, a driver or not ("closed").
function Drivers.check(name)
	name = trimmed(name)
	local key = keyOf(name)
	if name == "" or Drivers.cannotAsk() or checked and checked.key == key and GetTime() - checked.askedAt < ONE then return end
	local d = drivers[key] and takes(drivers[key]) and drivers[key] or { dest = GetRealZoneText(), price = 10000 }
	checked = { key = key, name = name, dest = d.dest, price = d.price, askedAt = GetTime() }
	checked.id = request(checked)
	Channel.pump()
end
local function giveUp(d)
	if d and d.id and not d.said and GetTime() - d.askedAt >= LAST then
		d.said = "no answer"
		cancel(d.id, d.name)
	end
end

---------------------------------------------------------------------------
-- Many requests
---------------------------------------------------------------------------

function Drivers.otherPlace(by) -- the next (1) or the one before (-1) of the places where a driver is open now, "all" among them
	if Drivers.running() then return end
	local list, seen, at = {}, {}, 0
	for _, d in ipairs(Drivers.list(takes)) do
		if not seen[d.dest] then seen[d.dest], list[#list + 1] = true, d.dest end
	end
	table.sort(list)
	for i, dest in ipairs(list) do if dest == Drivers.place then at = i end end
	Drivers.place = list[(at + by) % (#list + 1)] -- (0: no such place, so all)
end

function Drivers.finish(words)
	for _, key in ipairs(order) do cancel(bots[key].id, bots[key].name) end
	left, endAt, quietAt, note = 0, nil, GetTime() + LAST, words
end

local function askBot(d, t) -- one of the many, if their Wuber takes it by now
	local b = bots[d.key]
	if not b then
		b = { name = d.name, sent = 0, heard = 0, yes = 0, no = 0, invites = 0, why = {}, at = -1e9 }
		bots[d.key], order[#order + 1] = b, d.key
	end
	if b.sent < 4 or t - b.at >= ONE then
		b.id = request(d)
		asked[b.id] = { key = d.key }
		b.sent, b.at, left = b.sent + 1, t, left - 1
	end
end
-- One tick's worth of requests: to each open driver, but no faster than their Wuber accepts (4 new ride ids at once, then one every
-- ONE s), so every request counts instead of being refused. One player cannot go past that rate: a real load test needs several.
local function pack()
	local list = Drivers.aimed()
	if #list == 0 then return Drivers.finish("No open driver left" .. (Drivers.place and " at " .. clean(Drivers.place) or "") .. ".") end
	local t = GetTime()
	for _, d in ipairs(list) do
		if left <= 0 or Channel.queued() >= PACK then break end -- (left to send, and the game's own outbox not already full)
		askBot(d, t)
	end
	note = left > 0 and ("%d requests left to send (one every %d s per driver)."):format(left, ONE) or "All sent, waiting for the last answers."
	if left == 0 then endAt = GetTime() + LAST end
end

function Drivers.start(count)
	local why = F.realPeople() and F.REAL or Drivers.cannotAsk()
	if why then note = why
	elseif #Drivers.list(takes) == 0 then note = "No driver heard so far. Wait a few seconds."
	elseif #Drivers.aimed() == 0 then note = "No open driver at " .. clean(Drivers.place) .. " so far."
	else
		bots, order, asked = {}, {}, {}
		left = math.max(1, math.min(MOST, count))
		note = "Sending."
	end
end

---------------------------------------------------------------------------
-- Each second
---------------------------------------------------------------------------

local function askWhoDrives(t)
	if not (Drivers.running() or F.win and F.win:IsShown()) or Raid.on then return end
	Channel.join()
	if Channel.isIn() and (Channel.again or t - askedAt >= 60) then -- (who is open? every driver answers on the channel; with an id only two or three would)
		askedAt, Channel.again = t, false
		Channel.send("Q~1~~~~~~~" .. F.VERSION)
	end
end
function Drivers.tick()
	local t = GetTime()
	askWhoDrives(t)
	for _, d in pairs(drivers) do giveUp(d) end
	giveUp(checked)
	if left > 0 then
		pack() -- (every second; pack itself paces each driver, so new ones that open get asked too)
	elseif endAt and t >= endAt and Channel.queued() == 0 then
		Drivers.finish("Done.")
	end
end

---------------------------------------------------------------------------
-- Their answers
---------------------------------------------------------------------------

function Drivers.reason(why) return WHY[why] or clean(why or "?") end

local function oneAnswered(d, kind, name, f) -- to a single request
	if not d.heard then
		d.heard, d.refused = true, kind == "N"
		d.said = ("%s, %d s"):format(kind == "A" and "yes" or "no (" .. Drivers.reason(f[2]) .. ")", math.floor(GetTime() - d.askedAt))
	end
	if kind == "A" then cancel(d.id, name) end -- (nobody takes the ride: they need not wait)
end
local function botAnswered(a, b, kind, name, f) -- to one of the many
	if kind == "A" then cancel(f[1], name, true) end -- (at once, before the invite is turned down: two turned down without it put me on hold there)
	if a.heard then return end -- (a driver may say yes, then no as my next request takes its place: the first word counts)
	a.heard, b.heard = true, b.heard + 1
	if kind == "A" then
		b.yes = b.yes + 1
	else
		b.no = b.no + 1
		local why = f[2] or "?"
		b.why[why] = (b.why[why] or 0) + 1
	end
end
function Drivers.answered(kind, name, key, f)
	local d = checked and checked.id == f[1] and checked.key == key and checked or drivers[key]
	if d and d.id and d.id == f[1] then return oneAnswered(d, kind, name, f) end
	local a = asked[f[1] or ""]
	local b = a and a.key == key and bots[key]
	if b then botAnswered(a, b, kind, name, f) end
end

function Drivers.invited(name)
	local key = keyOf(name)
	local b = bots[key]
	local mass = b and (Drivers.running() or GetTime() <= quietAt)
	local function one(d) return d and d.key == key and d.askedAt and not d.refused and GetTime() - d.askedAt < 2 * LAST end -- (after a no, the invite is their own)
	if not mass and not one(drivers[key]) and not one(checked) then return end
	if mass then b.invites = b.invites + 1 end
	local function no()
		DeclineGroup()
		StaticPopup_Hide("PARTY_INVITE")
	end
	C_Timer.After(2, no) -- (after my C: to turn down two invites of a ride not called off puts me on hold there)
end

---------------------------------------------------------------------------
-- What the window says of them
---------------------------------------------------------------------------

function Drivers.listText(list)
	if not Channel.linked then return Channel.linkText() .. (#list == 0 and "\n" .. Channel.WAIT or "") end
	if #list == 0 then return "Connected, but no driver has announced themselves. It takes a Warlock who is open in Wuber." end
	local count, words = {}, {}
	for _, d in ipairs(list) do
		local state = stateOf(d)
		count[state] = (count[state] or 0) + 1
	end
	for _, state in ipairs(STATES) do if count[state] then words[#words + 1] = WORD[state] .. " " .. count[state] end end
	return ("Announced drivers: %d (%s)"):format(#list, table.concat(words, ", "))
end
local function placeOf(d) return d.dest ~= "" and clean(d.dest) or "place?" end
local function fare(d)
	local p = d.price
	return coins(p) .. (p and p > 0 and p < 10000 and not d.hour and " (hidden from passengers)" or "") -- (as Wuber 3.0.1 does under 1g)
end
function Drivers.rowText(d)
	local ago = math.floor(GetTime() - d.at)
	return clean(d.name) .. "  " .. (WORD[stateOf(d)] or "state?") .. (d.askedAt and "  Test: " .. (d.said or "waiting") or ""),
		("%s, %s, Wuber %s, %s ago"):format(placeOf(d), fare(d), d.version ~= "" and clean(d.version) or "?",
			ago < 120 and ago .. " s" or math.floor(ago / 60) .. " min")
end
function Drivers.cardText(key) -- as they said it last (nothing is kept of the other faction's)
	local d = drivers[key]
	return d and ("%s, %s, %s"):format(placeOf(d), fare(d), WORD[d.state] or "state?") or "other faction"
end
function Drivers.checkText()
	local d = checked
	if not d then return "Type a player's name to see whether they run Wuber." end
	return clean(d.name) .. ": " .. (d.heard and "|cff40ff40Wuber is running|r (answer: " .. d.said .. ")"
		or d.said and "|cffff6060no answer|r. Offline, or Wuber is not running." or "waiting, 30 s at most")
end

local function totals() -- of the many requests: all of them, why the refused ones were refused, and a line for each of the first ten drivers
	local all, why, each = { sent = 0, heard = 0, yes = 0, no = 0, invites = 0 }, {}, {}
	for i, key in ipairs(order) do
		local b = bots[key]
		for what, n in pairs(all) do all[what] = n + b[what] end
		for reason, n in pairs(b.why) do why[reason] = (why[reason] or 0) + n end
		if i <= 10 then each[i] = ("%s: %d requests, %d yes, %d no, %d invites"):format(b.name, b.sent, b.yes, b.no, b.invites) end
	end
	return all, why, each
end
function Drivers.testText()
	local all, why, each = totals()
	local lines, reasons = { note ~= "" and note or ("Drivers heard: %d"):format(#Drivers.list(takes)) }, {}
	for reason, n in pairs(why) do reasons[#reasons + 1] = Drivers.reason(reason) .. " " .. n end
	table.sort(reasons)
	if #order > 0 then
		lines[2] = ("Requests %d, yes %d, no %d, no answer %d, invites %d"):format(all.sent, all.yes, all.no, all.sent - all.heard, all.invites)
		if #reasons > 0 then lines[3] = "Refused: " .. table.concat(reasons, ", ") end
	end
	for _, words in ipairs(each) do lines[#lines + 1] = words end
	if #order > #each then lines[#lines + 1] = ("... and %d more"):format(#order - #each) end
	return table.concat(lines, "\n")
end
