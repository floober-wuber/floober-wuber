-- /floober, for a server of bots that run Wuber. It stands alone: no Wuber on this client. It speaks Wuber's own
-- messages (read from Wuber 3.0.1, GPL-3.0) on Wuber's own channel, so to the bots it is one more Wuber player.
--   drivers: lists everybody who announced themselves as a driver, how they stand and when they last spoke; "Test" sends one request
--   waiting: who has my yes, the longest wait first; "Free" ends that ride and takes them out of the group
--   live: every message that goes out or comes in, in plain words
--   raid: announces the ticked places in turn (a Wuber driver goes to one at a time), and answers whoever asks on the channel
--     for a place nobody goes to with that very place. Says yes to whoever books, tells them
--     where they go, then invites them while the player's box for it is ticked (it never is when the game starts). The player teleports
--     them: Floober cannot. "Teleported" ends the ride and takes them out of the group
--   test: many requests to the drivers that are open, in turn, and what they answer; every invite is turned down
-- The game puts this character's name on every message; no addon can change that. The title is what Wuber lets any driver choose.

local PREFIX, VERSION = "WUBER", "3.0.1" -- Wuber's prefix, and the version whose messages these are
local DAY0 = 1793491200 -- Wuber numbers a driver's words by the server's seconds since then

local win
local function clean(text) return (tostring(text or ""):gsub("[~|%c]", " ")) end
local function logged(who, words) -- a line of the page "Announcements"
	if win then win.log:AddMessage(("%s  |cffffd100%s|r  %s"):format(date("%H:%M:%S"), clean(who), words)) end
end
local function coins(p) -- (copper; what others send may be anything, and %d takes no huge number)
	p = tonumber(p) or -1
	if not (p >= 0 and p < 1e9) then return "price?" end
	return p >= 10000 and ("%dg %02ds"):format(math.floor(p / 10000), math.floor(p / 100) % 100) or math.floor(p / 100) .. "s"
end
-- What each kind of message says, from its fields after the version (any of them may be missing: clean makes that "")
local PLAIN = {
	D = function(place, _, _, _, p, _, state) return "driver card: " .. clean(place) .. ", " .. coins(p) .. ", " .. clean(state) end,
	X = function() return "stops driving" end,
	Q = function() return "who drives?" end,
	W = function(place, p) return tonumber(p) == 0 and "no longer looks for a driver" or "wants to go to " .. clean(place) end,
	K = function(...) return "names of drivers: " .. clean((strjoin(", ", ...):gsub(":%d+", ""))) end,
	R = function(_, place, p) return "asks for a ride to " .. clean(place) .. ", " .. coins(p) end,
	A = function(_, p) return "|cff40ff40yes|r, " .. coins(p) end,
	N = function(_, why) return "|cffff6060no|r: " .. clean(why) end,
	C = function() return "cancels the ride" end,
	S = function(_, stage) return "ride: " .. clean(stage) end,
	P = function(_, place) return "place in line: " .. clean(place) end,
	L = function() return "has arrived" end,
	G = function() return "portal clicks" end,
	T = function() return "rates the ride" end,
}
local function wire(how, who, text, words) -- a line of the page "Live": the message in plain words
	if not win then return end
	local kind, fields = text:match("^(%a)~[^~]*~?(.*)$")
	words = words or PLAIN[kind or ""] and PLAIN[kind](strsplit("~", fields)) or "other message: " .. clean(text)
	win.wire:AddMessage(("%s  %s |cffffd100%s|r  %s"):format(date("%H:%M:%S"), how, clean(who), words))
end
-- One spelling per player, by Wuber's own rule: "Ana Smith", "Ana-Smith" and "Ana Smith-Realm 7" (a realm holds a digit, or is ours)
local function bare(name)
	name = name:match("^(%S+ %S+)%-.+$") or name
	local function plain(s) return (s:lower():gsub("[%s%-']", "")) end
	local base, tail = name:match("^(.+)%-([^%-]+)$")
	if base and (tail:find("%d") or plain(tail) == plain(GetRealmName() or "")) then name = base end
	if not name:find(" ", 1, true) then name = name:gsub("^(.+)%-([^%-]+)$", "%1 %2") end
	return name
end
local function keyOf(name) return (bare(name):lower()) end
local function letters(n)
	local s = ""
	for _ = 1, n do
		local k = math.random(0, 51)
		s = s .. string.char(k < 26 and 65 + k or 71 + k)
	end
	return s
end

-- The player's own realm, where they can teleport people: the raid and the many requests work nowhere else, and only there Floober listens to a
-- second channel, asks for whispered answers and follows the names that drivers pass on.
local HOME = ""
local function atHome() return true end
local REAL = "Not available on this server."
local function realPeople() return false end

---------------------------------------------------------------------------
-- Wuber's channel and messages
---------------------------------------------------------------------------

-- Wuber's list of channels, "Wuber" .. word .. faction: everybody is on the first one that works (one may be full, locked or silent). It
-- works when my own message comes back from it: echoDue, when it must have; misses, how often it did not; linked, it did.
local WORDS = { "Ride", "Lift", "Road", "Trip", "Fare", "Route", "Wheel", "Lane", "Mile", "Path", "Hop", "Way" }
local ECHO, TRIES = 10, 3 -- s a message has to come back in; messages lost in a row before the next channel
local faction, channel, step = "", "", 0
local echoDue, misses, linked, again = nil, 0, false, false -- again: say it once more now, on this channel
local line, tokens = {}, 4 -- messages to send, oldest first; as Wuber: 4 at once, then one a second
local stamp, joinAt = 0, -100

-- key -> when the game said that nobody of that name is playing: nothing is whispered to them for AWAY s (as in Wuber), or until they whisper
local absent, AWAY = {}, 300
local function isAbsent(name) return GetTime() - (absent[keyOf(name)] or -AWAY) < AWAY end

local function send(text, target) -- (no target: on the channel)
	local at = #line + 1
	if not text:find("^[DQX]~") then -- (about a ride: ahead of the cards and questions, or a yes comes after their Wuber gave up, 40 s)
		while at > 1 and line[at - 1].text:find("^[DQX]~") do at = at - 1 end
	end
	table.insert(line, at, { text = text, target = target })
end
local function pump()
	while line[1] and tokens >= 1 do
		local m = line[1]
		local id = not m.target and GetChannelName(channel) or nil
		-- (not in the channel: this one is dropped, an announcement and a question are said again anyway)
		local why = id == 0 and "not in the channel" or m.target and isAbsent(m.target) and "offline or ignoring you" or nil
		if not why then
			local r = select(-1, true, C_ChatInfo.SendAddonMessage(PREFIX, m.text, m.target and "WHISPER" or "CHANNEL", m.target or id))
			if r == 3 or r == 8 then tokens = 0 return end -- (the game says: too fast)
			tokens = tokens - 1
			if not m.target then echoDue = echoDue or GetTime() + ECHO end
			if type(r) == "number" and r ~= 0 then why = "error " .. r end
		end
		wire(why and "|cffff6060NOT SENT (" .. why .. ") to|r" or "|cff40ff40SENT to|r", m.target or channel, m.text)
		table.remove(line, 1)
	end
end
local function numbered(kind, f) -- a driver's word: 26 fields, the last one its number
	stamp = math.max(stamp + 1, GetServerTime() - DAY0)
	f[26] = stamp
	for i = 1, 26 do f[i] = tostring(f[i] or "") end
	return kind .. "~1~" .. table.concat(f, "~")
end

-- Everybody starts on the first channel, so away from it Floober tries it again every BACK s (and walks on from there if it still fails).
local BACK, movedAt = 300, 0
local besideAt = -100 -- when it last tried to join that second channel
local function inChannel() return GetChannelName(channel) ~= 0 end
local function nextChannel()
	if channel ~= "" then LeaveChannelByName(channel) end
	step, movedAt = step % #WORDS + 1, GetTime()
	channel = "Wuber" .. WORDS[step] .. faction
	joinAt, echoDue, misses, linked, again = -100, nil, 0, false, true
end
local function join() -- each second while the channel is needed
	local t = GetTime()
	if step > 1 and t - movedAt >= BACK then
		step = 0
		nextChannel()
	end
	if inChannel() then
		joinAt = -100
		if echoDue and t >= echoDue then
			echoDue, misses, linked, again = nil, misses + 1, false, true
			if misses >= TRIES then nextChannel() end
		end
	elseif t - joinAt >= 10 then
		if joinAt >= 0 then nextChannel() end -- (asked, and not let in)
		joinAt = t
		JoinTemporaryChannel(channel)
	end
	local beside = "Wuber" .. WORDS[step == 1 and 2 or 1] .. faction -- (heard only: nothing of mine is sent there)
	if atHome() and inChannel() and GetChannelName(beside) == 0 and t - besideAt >= 30 then
		besideAt = t
		JoinTemporaryChannel(beside)
	end
end
local function linkText()
	if not inChannel() then return "Joining channel " .. channel .. "..." end
	return channel .. " : " .. (linked and "|cff40ff40connected|r, my messages get through."
		or misses > 0 and ("|cffff6060my message did not come back|r (try %d of %d)."):format(misses, TRIES) or "waiting for my message to come back...")
end

---------------------------------------------------------------------------
-- Raid: who books a portal is invited
---------------------------------------------------------------------------

local RAID, PARTY = 40, 5
local ANSWER = 60 -- s an invite stays open (the game's own wait)
local AGAIN = 60 -- s between two announcements (their Wuber forgets a driver after 150 s of nothing)
local TURN = 180 -- s the same place is announced, before the next one and a new price
local WANT = 180 -- s in which who looks for a driver keeps the same card of mine, whatever the channel hears meanwhile
local FIRST = 2 -- s between my message to them and the invite
local LIMIT = 120 -- s somebody may wait in the group, while FlooberDB.limit is on
local QEVERY = 6 -- s between two fake-queue updates in a prank (well under Wuber's 150 s give-up, so the ride stays alive)
local PRANKS = { queue = "fake queue", vip = "VIP cuts the line, never invite", troll = "never invite" } -- FlooberDB.prank -> what the page calls it
local NEVER = { vip = true, troll = true } -- the pranks that invite nobody
local VIP_WHISPER = "Sorry, a VIP popped"
local DEFAULT_WHISPER = "I'm inviting you to my group, then I'll teleport you. Destination: {dest}"
local LINE_WHISPER = "You're in line for {dest}!" -- the default with a prank that invites nobody: it promises nothing
-- { Wuber's name for it, which every Wuber reads whatever its language; the only side it is for }
local PLACES = {
	{ "Orgrimmar", "H" }, { "Undercity", "H" }, { "Thunder Bluff", "H" }, { "Stormwind", "A" }, { "Ironforge", "A" }, { "Darnassus", "A" },
	{ "Stonard", "H" }, { "Kargath", "H" }, { "Revantusk Village", "H" }, { "Theramore", "A" }, { "Southshore", "A" }, { "Menethil Harbor", "A" },
	{ "Booty Bay" }, { "Gadgetzan" }, { "Everlook" }, { "Marshal's Refuge" }, { "Light's Hope Chapel" }, { "Blackrock Mountain" },
	{ "Zul'Farrak" }, { "Stratholme" }, { "Scholomance" }, { "Dire Maul" },
}

local raidOn, raidNote = false, "Stopped."
local inviting = false -- the box "Invite automatically"; not saved on purpose: nobody is invited because the game was started
local riders, waiting = {}, {} -- key -> { key, name, id, dest, price, toldAt, invitedAt, joined (since when), landed (their Wuber says so) }; waiting: the keys to invite, oldest first
local told, saidAt = {}, nil -- told: key -> when they last got my card; saidAt: my last announcement on the channel
local price, going, turnAt = 10000, nil, 0 -- as last announced: the price (copper), the place, and since when
local bigAt, smallAt = 0, 0 -- which of the ticked big cities, and of the other ticked places, had the last turn
local BIG = { ["Orgrimmar"] = true, ["Undercity"] = true, ["Thunder Bluff"] = true, ["Stormwind"] = true, ["Ironforge"] = true, ["Darnassus"] = true }
-- key -> { name, place, price, at }: who looks for a driver, and the card they got. Their Wuber books by the place and the price they read:
-- a card that changed before their click finds them nobody. The place is the one they asked for, else the one announced just then.
local wants = {}

local function members() return math.max(1, GetNumGroupMembers()) end
local function mayInvite() return not IsInGroup() or UnitIsGroupLeader("player") or IsInRaid() and UnitIsGroupAssistant("player") end
local function invitesOut()
	local n = 0
	for _, r in pairs(riders) do if r.invitedAt and not r.joined then n = n + 1 end end
	return n
end
local function nextRide() -- whom to teleport now: who has been in the group longest
	local first
	for _, r in pairs(riders) do if r.joined and (not first or r.joined < first.joined) then first = r end end
	return first
end
local function rides() -- the longest wait first
	local list = {}
	for _, r in pairs(riders) do list[#list + 1] = r end
	table.sort(list, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.key < b.key end)
	return list
end
local function standing(r)
	return r.over and "|cffff6060time is up: to remove|r" or r.landed and "arrived" or r.fake and "fake queue: " .. r.fake
		or r.joined and "|cff40ff40to teleport|r" or r.invitedAt and "invited" or "waiting"
end
local function owed() -- how many have my yes and are not there yet
	local n = 0
	for _, r in pairs(riders) do if not r.landed then n = n + 1 end end
	return n
end
local function prices() -- silver; Wuber 3.0.1 hides every driver under 1g, and counts fares up to 50s apart as alike
	local low, high = math.max(100, FlooberDB.low or 100), math.max(100, FlooberDB.high or 150)
	return math.min(low, high), math.max(low, high)
end
local function inMyGroup(key)
	for i = 1, GetNumGroupMembers() do
		local name, surname = UnitName((IsInRaid() and "raid" or "party") .. i) -- (the game gives the two parts apart, but for the player)
		if name and keyOf((surname or "") ~= "" and name .. " " .. surname or name) == key then return true end
	end
	return false
end

local function offers()
	local list = {}
	for _, p in ipairs(PLACES) do
		if FlooberDB.places[p[1]] and (not p[2] or p[2] == faction) then list[#list + 1] = p[1] end
	end
	return list
end
local function card(place, copper) -- (no map and no position: I am not there yet, and Wuber knows the place by its name)
	return numbered("D", { place, "", "", "", copper, clean(FlooberDB.title), "open", 1, "", faction, VERSION, "", "", 1,
		GetRealmName():gsub("[^%w ]", ""):sub(1, 32), 0 })
end
local function cardFor(key) -- to one player alone
	local w = wants[key]
	return card(w.place, w.price)
end
local function nextPlace() -- a big city every other turn, the other places in between
	local big, small = {}, {}
	for _, place in ipairs(offers()) do
		local list = BIG[place] and big or small
		list[#list + 1] = place
	end
	if #small == 0 or #big > 0 and not BIG[going or ""] then
		bigAt = bigAt % #big + 1
		return big[bigAt]
	end
	smallAt = smallAt % #small + 1
	return small[smallAt]
end
local function announce()
	if #offers() == 0 then return end
	saidAt = GetTime()
	if not going or saidAt - turnAt >= TURN or not FlooberDB.places[going] then
		price, going, turnAt = math.random(prices()) * 100, nextPlace(), saidAt
	end
	send(card(going, price))
	for key, w in pairs(wants) do -- (their Wuber keeps my last word only: said again to who has another card than this one)
		if riders[key] or saidAt - w.at >= WANT then wants[key] = nil
		elseif w.place ~= going or w.price ~= price then send(cardFor(key), w.name) end
	end
end
local function wanted(name, key, f) -- "I want to go to": place, copper (0: no more; their Wuber says so by itself once it has my card), side
	local place, w = clean(f[1]), wants[key]
	if f[3] ~= faction or (tonumber(f[2]) or 0) <= 0 or place == "" or #place > 32 or w and w.place == place and GetTime() - w.at < 30 then return end
	wants[key] = { name = name, place = place, price = price, at = GetTime() }
	send(cardFor(key), name)
end

local function forget(key)
	riders[key] = nil
	for i = #waiting, 1, -1 do if waiting[i] == key then table.remove(waiting, i) end end
end
local function ask(r)
	for _, key in ipairs(waiting) do if key == r.key then return end end
	r.invitedAt = nil
	waiting[#waiting + 1] = r.key
end

local function booked(name, key, f)
	local id = f[1] or ""
	if not id:find("^%a%a%a%a%a%a$") then return end
	local r = riders[key]
	if r and r.id == id then -- (the same request once more: the yes, or the invite, did not reach them)
		send("A~1~" .. id .. "~" .. r.price .. "~5", name)
		if not r.joined and f[9] == "g" then ask(r) end
		return
	end
	local dest = clean(f[2]):match("^%s*(.-)%s*$")
	if f[9] == "g" or dest == "" or #dest > 60 then return end
	-- the price they saw, which may be an earlier one than now (a yes at more than that is turned down by their Wuber)
	local seen = tonumber(f[3]) or -1
	if not (seen >= 0 and seen < 1e9) then seen = price end
	forget(key)
	r = { key = key, name = name, id = id, dest = dest, price = math.floor(seen), at = GetTime() }
	riders[key] = r
	send("A~1~" .. id .. "~" .. r.price .. "~5", name)
	logged(name, "|cff40ff40I say yes|r" .. ((inviting or FlooberDB.prank) and "" or ", but no invite mode is on (tick a box)"))
	if FlooberDB.gift and FlooberDB.prank ~= "troll" then
		r.gift = true
		send("S~1~" .. id .. "~gift", name) -- (their Wuber celebrates it, and asks for no gold)
		logged(name, "|cff40ff40gets a free ride|r: do not take their gold")
	end
	ask(r)
end

local function whisper(r, words)
	local say = C_ChatInfo.SendChatMessage or SendChatMessage
	say(words, "WHISPER", nil, r.name)
	wire("|cff40ff40SENT to|r", r.name, words, "whisper: " .. clean(words))
end
local function tell(r) -- in plain words, to them alone; what it promises is the player's to do (the text is the player's: FlooberDB.whisper)
	local own = FlooberDB.whisper
	if own == "" or own == DEFAULT_WHISPER then own = nil end -- (the box saves the default too)
	local msg = (own or NEVER[FlooberDB.prank or ""] and LINE_WHISPER or DEFAULT_WHISPER):gsub("{dest}", function() return r.dest end)
	whisper(r, msg)
end
local function room() return members() + invitesOut() < (IsInRaid() and RAID or PARTY) end
local function inviteNow(r, t)
	for i = #waiting, 1, -1 do if waiting[i] == r.key then table.remove(waiting, i) end end
	r.fake, r.invitedAt = nil, t
	logged(r.name, "I invite them")
	C_PartyInfo.InviteUnit(r.name)
	send("S~1~" .. r.id .. "~invited", r.name)
end
local function putOut(name) (C_PartyInfo.UninviteUnit or UninviteUnit)(name) end -- (the game wants a click of the player's for it)
local function free(r) -- "Free": the ride is over, they can ask another driver
	if not r or riders[r.key] ~= r then return end
	local grouped = inMyGroup(r.key)
	forget(r.key)
	send("N~1~" .. r.id .. "~busy", r.name)
	pump()
	logged(r.name, "I free them")
	if grouped then putOut(r.name) end
end
local function arrived(r) -- "Teleported"
	if not r or riders[r.key] ~= r then return end
	forget(r.key)
	if r.landed or not r.over then send("S~1~" .. r.id .. "~arrived", r.name) end -- (their Wuber goes on to the payment; not if they never got there)
	pump()
	putOut(r.name)
end

-- Pranks, for a laugh: a place in line that counts down in their Wuber.
--   queue: from a random place, then I invite them for real
--   vip: from 3; at 1 "a VIP" throws them back to 17, each time: they are never invited
--   troll: from a random place, and from the end again each time: they are never invited
-- A P every QEVERY s keeps their ride alive (their Wuber gives up after 150 s of nothing); they can cancel whenever they like.
local function prankTick(r, t)
	if not r.toldAt then
		r.toldAt = t
		logged(r.name, "I send them the whisper")
		tell(r)
		return
	end
	if r.fake and t - r.fakeAt < QEVERY then return end
	r.fakeAt = t
	if not r.fake then
		r.fake = FlooberDB.prank == "vip" and 3 or math.random(10, 40)
	elseif r.fake > 1 then
		r.fake = r.fake - math.max(1, math.floor(r.fake / 8))
	elseif FlooberDB.prank == "troll" then
		r.fake = math.random(10, 40)
	elseif FlooberDB.prank == "vip" then
		r.fake = 17
		whisper(r, VIP_WHISPER)
	elseif room() then
		return inviteNow(r, t)
	end -- (else no room in the group yet: they stay the next one)
	if #line < 5 or t - (r.placeAt or -60) >= 60 then -- (one message a second goes out: with many people, each hears a place less often)
		r.placeAt = t
		send("P~1~" .. r.id .. "~" .. r.fake .. "~" .. r.fake * 30, r.name)
		logged(r.name, "fake queue: place " .. r.fake)
	end
end

-- LIMIT is over: only the player is told, never the passenger, and the ride is the player's to end. The game lets nobody out of the group
-- without a click, so the button "Teleported" turns red (it names whoever has been in the group longest).
local function timeUp(r, t)
	r.over = t
	logged(r.name, "in the group for " .. LIMIT / 60 .. " min: |cffff6060click the red button to remove them|r")
	if UIErrorsFrame then UIErrorsFrame:AddMessage("Floober: time is up for " .. clean(r.name) .. ", remove them", 1, 0.4, 0.4) end
end

local function raidTick()
	if not raidOn then return end
	local t = GetTime()
	join()
	for key, r in pairs(riders) do
		if inMyGroup(key) then
			if not r.joined then logged(r.name, "is in the group") end
			r.joined = r.joined or t
			if FlooberDB.limit and not r.over and t - r.joined >= LIMIT then timeUp(r, t) end
		elseif r.joined or r.invitedAt and t - r.invitedAt >= ANSWER then
			forget(key) -- (left again, or never answered: a new request starts afresh)
		end
	end
	if IsInGroup() and not IsInRaid() and UnitIsGroupLeader("player") then (C_PartyInfo.ConvertToRaid or ConvertToRaid)() end
	-- one at a time: my message, then the invite FIRST s later; a party takes five with those still open, and turns into a raid once the first is in
	if FlooberDB.prank and mayInvite() then
		for _, r in pairs(riders) do if not r.joined and not r.invitedAt then prankTick(r, t) end end
	else
		local r = riders[waiting[1] or ""]
		if r and r.joined then
			table.remove(waiting, 1)
		elseif r and inviting and mayInvite() and room() then
			if not r.toldAt then
				r.toldAt = t
				logged(r.name, "I send them the whisper")
				tell(r)
			elseif t - r.toldAt >= FIRST then
				inviteNow(r, t)
			end
		end
	end
	if inChannel() and (again or not saidAt or t - saidAt >= AGAIN) then
		again = false
		announce()
	end
	local list = rides()
	raidNote = not mayInvite() and "You must be leader or assistant of the group to invite."
		or not inChannel() and "Joining channel " .. channel .. "..."
		or #offers() == 0 and "Tick at least one destination."
		or ("Announced: %s. Raid: %d/%d. Waiting: %d.%s%s"):format(going or "...", members(), RAID, owed(),
			(inviting or FlooberDB.prank) and "" or " No invite mode on: tick a box to invite those who wait.",
			FlooberDB.prank and " |cffff6060PRANK: " .. (PRANKS[FlooberDB.prank] or "?") .. ".|r" or "")
	for i, x in ipairs(list) do
		if i > 5 then raidNote = raidNote .. ("\n... and %d more: see Waiting"):format(#list - 5) break end
		raidNote = raidNote .. ("\n%s: %s%s, %s"):format(clean(x.name), x.dest, x.gift and " (free ride)" or "", standing(x))
	end
end

local function raidStop()
	for i = #line, 1, -1 do if line[i].text:find("^D~") then table.remove(line, i) end end -- (nobody is to book after this)
	for _, key in ipairs(waiting) do send("N~1~" .. riders[key].id .. "~closed", riders[key].name) end
	if saidAt then send(numbered("X", {})) end
	raidOn, riders, waiting, wants, told, saidAt, raidNote = false, {}, {}, {}, {}, nil, "Stopped."
end
local function raidStart()
	if realPeople() then raidNote = REAL return end
	raidOn, price = true, math.random(prices()) * 100 -- (whoever asks for a place before my first announcement gets a price too)
	raidTick()
end

---------------------------------------------------------------------------
-- Drivers: who announced themselves, and how they react to requests: one to one of them, or many
---------------------------------------------------------------------------

local PACK, MOST = 10, 1000 -- most requests waiting in my own outbox at once (the game lets one message a second through); most in all
local LAST, SILENT = 30, 150 -- s for the answers after the last pack; s after which a driver who says nothing is gone
local SILENT_HOME = 660 -- the same at home, as Wuber 3.0.1 has it (its drivers may be silent for 9 minutes)
local WHY = { closed = "closed", price = "price too low", busy = "busy", hold = "later", full = "full", blocked = "blocked",
	invite = "invite refused" }
local ONE = 15 -- s between two single requests to a driver (their Wuber hears a passenger 4 times at once, then once every 15 s)
local STATES, WORD = { "open", "busy", "paused", "closed", "silent" }, { open = "|cff40ff40open|r", busy = "|cffffc040busy|r",
	paused = "|cffffc040paused|r", closed = "|cffa0a0a0closed|r", silent = "|cffff6060silent|r" }

-- key -> { key, name, dest, price, hour, state, version, at }: every driver heard, by their own last word (hour: WUBER HOUR, with fares
-- under 1g), and of the last single request to them { id, askedAt, heard, said }
local drivers = {}
local bots, order = {}, {} -- key -> { name, id, sent, heard, yes, no, invites, why }; order: the keys as they were first asked
local asked = {} -- request id -> { key, heard }
local left, endAt, quietAt, askedAt, note = 0, nil, 0, -100, ""

local function running() return left > 0 or endAt ~= nil end
local function stateOf(d) return d.state ~= "closed" and GetTime() - d.at > (atHome() and SILENT_HOME or SILENT) and "silent" or d.state end
local function takes(d) -- (a request to them makes sense)
	local state = stateOf(d)
	return (state == "open" or state == "busy") and d.price ~= nil and d.dest ~= ""
end
local function listed(which)
	local list = {}
	for _, d in pairs(drivers) do if not which or which(d) then list[#list + 1] = d end end
	table.sort(list, function(a, b) return a.key < b.key end)
	return list
end
local function open() return listed(takes) end

local place -- the many requests go to the drivers who stand there only; nil: to all
local function aimed() return listed(function(d) return takes(d) and (not place or d.dest == place) end) end
local function otherPlace(by) -- the next (1) or the one before (-1) of the places where a driver is open now, "all" among them
	if running() then return end
	local list, seen, at = {}, {}, 0
	for _, d in ipairs(open()) do
		if not seen[d.dest] then seen[d.dest], list[#list + 1] = true, d.dest end
	end
	table.sort(list)
	for i, dest in ipairs(list) do if dest == place then at = i end end
	place = list[(at + by) % (#list + 1)] -- (0: no such place, so all)
end

local function driverSaid(name, key, f)
	if f[10] ~= faction then return end
	local d, price = drivers[key] or { key = key }, tonumber(f[5])
	d.name, d.dest, d.state, d.version, d.hour, d.at = name, f[1] or "", f[7] or "", f[11] or "", f[33] == "1", GetTime()
	d.price = price and price >= 0 and price < 1e9 and price or nil
	drivers[key] = d
end

local function request(d)
	local id = letters(6)
	send(table.concat({ "R", 1, id, d.dest, d.price, 0, 0, VERSION }, "~"), d.name) -- (0, 0: no rank, no rides)
	return id
end
local function cannotAsk()
	return raidOn and "Stop the raid first." or IsInGroup() and "Leave your group first."
		or running() and "Stop the mass requests first."
end
local function mayProbe(d) return takes(d) and not (d.askedAt and GetTime() - d.askedAt < ONE) end
local function probe(d)
	if cannotAsk() or not mayProbe(d) then return end
	d.id, d.askedAt, d.heard, d.said = request(d), GetTime(), false, nil
	pump()
end

-- "Check": one request to anybody by name. Whoever runs Wuber answers it, a driver or not ("closed").
local checked -- { key, name, dest, price } and, as with a driver, { id, askedAt, heard, said }
local function check(name)
	name = clean(name):match("^%s*(.-)%s*$")
	local key, d = keyOf(name), nil
	if name == "" or cannotAsk() or checked and checked.key == key and GetTime() - checked.askedAt < ONE then return end
	d = drivers[key] and takes(drivers[key]) and drivers[key] or { dest = GetRealZoneText(), price = 10000 }
	checked = { key = key, name = name, dest = d.dest, price = d.price, askedAt = GetTime() }
	checked.id = request(checked)
	pump()
end
local function giveUp(d)
	if d and d.id and not d.said and GetTime() - d.askedAt >= LAST then
		d.said = "no answer"
		send("C~1~" .. d.id, d.name)
	end
end

local function finish(words)
	for _, key in ipairs(order) do send("C~1~" .. bots[key].id, bots[key].name) end
	left, endAt, quietAt, note = 0, nil, GetTime() + LAST, words
end

-- One tick's worth of requests: to each open driver, but no faster than their Wuber accepts (4 new ride ids at once, then one every
-- ONE s), so every request counts instead of being refused. One player cannot go past that rate: a real load test needs several.
local function pack()
	local list = aimed()
	if #list == 0 then return finish("No open driver left" .. (place and " at " .. clean(place) or "") .. ".") end
	local t = GetTime()
	for _, d in ipairs(list) do
		if left <= 0 or #line >= PACK then break end -- (left to send, and the game's own outbox not already full)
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
	note = left > 0 and ("%d requests left to send (one every %d s per driver)."):format(left, ONE) or "All sent, waiting for the last answers."
	if left == 0 then endAt = GetTime() + LAST end
end

local function testTick()
	local t = GetTime()
	if (running() or win and win:IsShown()) and not raidOn then
		join()
		if inChannel() and (again or t - askedAt >= 60) then -- (who is open? every driver answers on the channel; with an id only three would)
			askedAt, again = t, false
			send("Q~1~~~~~~~" .. VERSION .. (atHome() and "~" .. letters(4) or ""))
		end
	end
	for _, d in pairs(drivers) do giveUp(d) end
	giveUp(checked)
	if left > 0 then
		pack() -- (every second; pack itself paces each driver, so new ones that open get asked too)
	elseif endAt and t >= endAt and #line == 0 then
		finish("Done.")
	end
end

local function testStart(count)
	local why = realPeople() and REAL or cannotAsk()
	if why then note = why
	elseif #open() == 0 then note = "No driver heard so far. Wait a few seconds."
	elseif #aimed() == 0 then note = "No open driver at " .. clean(place) .. " so far."
	else
		bots, order, asked = {}, {}, {}
		left = math.max(1, math.min(MOST, count))
		note = "Sending."
	end
end

local function answered(kind, name, key, f)
	local d = checked and checked.id == f[1] and checked.key == key and checked or drivers[key]
	if d and d.id and d.id == f[1] then
		if not d.heard then
			d.heard = true
			d.said = ("%s, %d s"):format(kind == "A" and "yes" or "no (" .. (WHY[f[2]] or clean(f[2] or "?")) .. ")", math.floor(GetTime() - d.askedAt))
		end
		if kind == "A" then send("C~1~" .. d.id, name) end -- (nobody takes the ride: they need not wait)
		return
	end
	local a = asked[f[1] or ""]
	local b = a and a.key == key and bots[key]
	if not b then return end
	if not a.heard then a.heard, b.heard = true, b.heard + 1 end
	if kind == "A" then
		b.yes = b.yes + 1
		if not running() then send("C~1~" .. f[1], name) end -- (a late yes: they need not wait)
	else
		b.no = b.no + 1
		local why = f[2] or "?"
		b.why[why] = (b.why[why] or 0) + 1
	end
end

local function invited(name)
	local key = keyOf(name)
	local b = bots[key]
	local mass = b and (running() or GetTime() <= quietAt)
	local function one(d) return d and d.key == key and d.askedAt and GetTime() - d.askedAt < 2 * LAST end
	if not mass and not one(drivers[key]) and not one(checked) then return end
	if mass then b.invites = b.invites + 1 end
	local function no()
		DeclineGroup()
		StaticPopup_Hide("PARTY_INVITE")
	end
	if mass then no() else C_Timer.After(2, no) end -- (after my C: to turn down two invites of a ride not called off puts me on hold there)
end

local function listText(list)
	if not linked then return linkText() end
	if #list == 0 then return "Connected, but no driver has announced themselves. It takes a Warlock who is open in Wuber." end
	local count, words = {}, {}
	for _, d in ipairs(list) do
		local state = stateOf(d)
		count[state] = (count[state] or 0) + 1
	end
	for _, state in ipairs(STATES) do if count[state] then words[#words + 1] = WORD[state] .. " " .. count[state] end end
	return ("Announced drivers: %d (%s)"):format(#list, table.concat(words, ", "))
end
local function fare(d)
	local p = d.price
	return coins(p) .. (p and p > 0 and p < 10000 and not d.hour and " (hidden from passengers)" or "") -- (as Wuber 3.0.1 does under 1g)
end
local function rowText(d)
	local ago = math.floor(GetTime() - d.at)
	return clean(d.name) .. "  " .. (WORD[stateOf(d)] or "state?") .. (d.askedAt and "  Test: " .. (d.said or "waiting") or ""),
		("%s, %s, Wuber %s, %s ago"):format(d.dest ~= "" and clean(d.dest) or "place?", fare(d), d.version ~= "" and clean(d.version) or "?",
			ago < 120 and ago .. " s" or math.floor(ago / 60) .. " min")
end

local function testText()
	local sent, heard, yes, no, invites, why, each = 0, 0, 0, 0, 0, {}, {}
	for i, key in ipairs(order) do
		local b = bots[key]
		sent, heard, yes, no, invites = sent + b.sent, heard + b.heard, yes + b.yes, no + b.no, invites + b.invites
		for reason, n in pairs(b.why) do why[reason] = (why[reason] or 0) + n end
		if i <= 10 then each[i] = ("%s: %d requests, %d yes, %d no, %d invites"):format(b.name, b.sent, b.yes, b.no, b.invites) end
	end
	local lines, reasons = { note ~= "" and note or ("Drivers heard: %d"):format(#open()) }, {}
	for reason, n in pairs(why) do reasons[#reasons + 1] = (WHY[reason] or clean(reason)) .. " " .. n end
	table.sort(reasons)
	if #order > 0 then
		lines[2] = ("Requests %d, yes %d, no %d, no answer %d, invites %d"):format(sent, yes, no, sent - heard, invites)
		if #reasons > 0 then lines[3] = "Refused: " .. table.concat(reasons, ", ") end
	end
	for _, words in ipairs(each) do lines[#lines + 1] = words end
	if #order > #each then lines[#lines + 1] = ("... and %d more"):format(#order - #each) end
	return table.concat(lines, "\n")
end

---------------------------------------------------------------------------
-- What comes in
---------------------------------------------------------------------------

local speakers, spoke = {}, 0 -- key -> true, everybody heard with Wuber's prefix since the game started; how many they are
local SAYS = { X = "no longer drives", Q = "looks for a driver", A = "tells me yes", C = "cancels their request", S = "follows the ride with me",
	L = "has arrived", K = "gives me names of drivers" }
local function journal(name, key, kind, f)
	if not speakers[key] then speakers[key], spoke = true, spoke + 1 end
	if not win then return end
	local words, d = SAYS[kind], drivers[key]
	if kind == "D" then
		words = "drives to: " .. (d and ("%s, %s, %s"):format(d.dest ~= "" and clean(d.dest) or "place?", fare(d), WORD[d.state] or "state?") or "other faction")
	elseif kind == "W" then words = tonumber(f[2]) == 0 and "no longer looks for a driver" or "wants to go to: " .. clean(f[1])
	elseif kind == "R" then words = "asks me for a portal: " .. clean(f[2])
	elseif kind == "N" then words = "tells me no (" .. (WHY[f[2]] or clean(f[2] or "?")) .. ")" end
	logged(name, words or "other Wuber message (" .. clean(kind) .. ")")
end
local function checkText()
	local d = checked
	if not d then return "Type a player's name to see whether they run Wuber." end
	return clean(d.name) .. ": " .. (d.heard and "|cff40ff40Wuber is running|r (answer: " .. d.said .. ")"
		or d.said and "|cffff6060no answer|r. Offline, or Wuber is not running." or "waiting, 30 s at most")
end

local hinted = {} -- key -> when I asked them whether they drive
local function named(f) -- "Name Surname:minutes since they were heard", 8 at most; only their own card lists them
	for i = 1, math.min(#f, 8) do
		local name, age = f[i]:match("^(.-):(%d+)$")
		name = clean(name or f[i]):match("^%s*(.-)%s*$")
		local key = keyOf(name)
		if name ~= "" and #name <= 64 and (tonumber(age) or 0) <= 30 and not drivers[key] and key ~= keyOf(UnitName("player"))
			and GetTime() - (hinted[key] or -600) >= 600 then
			hinted[key] = GetTime()
			send("Q~1~~~~~~~" .. VERSION, name)
		end
	end
end
local function heard(text, chan, name)
	local key = keyOf(name)
	if key == keyOf(UnitName("player")) then
		if chan == "CHANNEL" then
			echoDue, misses, linked = nil, 0, true
			local place = text:match("^D~1~([^~]*)")
			if place then logged("Me", "I announce: " .. clean(place)) end
		end
		return
	end
	wire("|cff60c0ffRECEIVED from|r", name .. (chan == "CHANNEL" and " (channel)" or ""), text)
	if chan == "WHISPER" then absent[key] = nil end
	local f = { strsplit("~", text) }
	local kind = table.remove(f, 1)
	if table.remove(f, 1) ~= "1" then return end
	if kind == "D" then driverSaid(name, key, f) end
	journal(name, key, kind, f)
	if kind == "X" then if drivers[key] then drivers[key].state, drivers[key].at = "closed", GetTime() end
	elseif kind == "Q" then
		if raidOn and saidAt and GetTime() - (told[key] or -100) >= 30 then -- (a passenger looks for drivers: my card, to them alone)
			told[key] = GetTime()
			local w = wants[key]
			if not w or GetTime() - w.at >= WANT then wants[key] = { name = name, place = going, price = price, at = GetTime() } end
			send(cardFor(key), name)
		end
	elseif kind == "W" then if raidOn then wanted(name, key, f) end
	elseif chan ~= "WHISPER" then return
	elseif kind == "K" then if atHome() and not raidOn then named(f) end -- (a driver asks for no driver)
	elseif kind == "R" then if raidOn then booked(name, key, f) else send("N~1~" .. clean(f[1]) .. "~closed", name) end
	elseif kind == "C" then if riders[key] and riders[key].id == f[1] then forget(key) end
	elseif kind == "L" then if riders[key] and riders[key].id == f[1] then riders[key].landed = true end
	elseif kind == "A" or kind == "N" then answered(kind, name, key, f) end
	pump()
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------

local ROWS = 13 -- drivers, or people who wait, shown at a time

local function drawList()
	local list, why = listed(), cannotAsk()
	win.from = math.max(0, math.min(win.from, #list - ROWS))
	win.listStatus:SetText(listText(list) .. (why and "\nTo test a driver: " .. why or ""))
	for i, row in ipairs(win.rows) do
		local d = list[win.from + i]
		row.d = d
		row:SetShown(d ~= nil)
		if d then
			local top, under = rowText(d)
			row.top:SetText(top)
			row.under:SetText(under)
			row.act:SetEnabled(not why and mayProbe(d))
		end
	end
	win.up:SetShown(#list > ROWS)
	win.down:SetShown(#list > ROWS)
	win.where:SetText(#list > ROWS and ("%d to %d of %d"):format(win.from + 1, win.from + ROWS, #list) or "")
end

local function drawWaiting()
	local list = rides()
	win.waitFrom = math.max(0, math.min(win.waitFrom, #list - ROWS))
	win.waitStatus:SetText(not raidOn and "Nobody can book you: start the Raid first." or #list == 0 and "Nobody is waiting for you."
		or ("Waiting for you: %d, the longest wait first."):format(#list) .. (#list > ROWS and (" Shown: %d to %d (mouse wheel)."):format(win.waitFrom + 1, win.waitFrom + ROWS) or ""))
	for i, row in ipairs(win.waits) do
		local r = list[win.waitFrom + i]
		row.d = r
		row:SetShown(r ~= nil)
		if r then
			local s = math.floor(GetTime() - r.at)
			row.top:SetText(clean(r.name) .. "  " .. standing(r))
			row.under:SetText(("%s, %s, for %d min %02d s"):format(r.dest, r.gift and "free ride" or coins(r.price), math.floor(s / 60), s % 60))
		end
	end
end

local function draw()
	if not (win and win:IsShown()) then return end
	for i, page in ipairs(win.pages) do
		page:SetShown(i == win.page)
		page.tab:SetEnabled(i ~= win.page)
	end
	drawList()
	drawWaiting()
	win.spoke:SetText(("%s\nServer: %s%s. Characters heard with Wuber: %d."):format(linkText(), GetRealmName() or "?", atHome() and " (wider scan)" or "", spoke))
	win.checked:SetText(cannotAsk() or checkText())
	win.raid:SetText(raidOn and "Stop" or "Start")
	win.raidStatus:SetText(raidNote)
	local mode = inviting and "invite" or FlooberDB.prank or nil
	for name, b in pairs(win.modes) do -- (the one that is on can always be unticked; a gift is no gift to somebody who never rides)
		b:SetChecked(name == mode)
		b.allow(name == mode or not mode and not (name == "troll" and FlooberDB.gift))
	end
	win.gift:SetChecked(FlooberDB.gift == true)
	win.gift.allow(mode ~= "troll")
	win.ride = nextRide()
	win.done:SetShown(win.ride ~= nil)
	if win.ride then
		win.done:SetText((win.ride.over and "|cffff6060Time is up: remove %s from the group|r" or "Teleported, remove %s from the group"):format(clean(win.ride.name)))
	end
	win.limit:SetChecked(FlooberDB.limit == true)
	win.place:SetText(("Destination: %s (open drivers: %d)"):format(place and clean(place) or "all", #aimed()))
	win.before:SetEnabled(not running())
	win.after:SetEnabled(not running())
	win.go:SetText(running() and "Stop" or "Send")
	win.status:SetText(testText())
end

local function build()
	win = CreateFrame("Frame", "FlooberFrame", UIParent, "BasicFrameTemplateWithInset")
	win:SetSize(460, 640)
	win:SetPoint("CENTER")
	win:SetClampedToScreen(true)
	win:SetMovable(true)
	win:EnableMouse(true)
	win:RegisterForDrag("LeftButton")
	win:SetScript("OnDragStart", win.StartMoving)
	win:SetScript("OnDragStop", win.StopMovingOrSizing)
	tinsert(UISpecialFrames, "FlooberFrame") -- (Escape closes it)
	local at = win -- what the next text, button or box goes on
	local function text(font, y, words, width)
		local s = at:CreateFontString(nil, "OVERLAY", font)
		s:SetPoint("TOPLEFT", 18, y)
		s:SetWidth(width or 424)
		s:SetJustifyH("LEFT")
		s:SetText(words)
		return s
	end
	local function button(width, words, click)
		local b = CreateFrame("Button", nil, at, "UIPanelButtonTemplate")
		b:SetSize(width, 24)
		b:SetText(words)
		b:SetScript("OnClick", function() click() draw() end)
		return b
	end
	local function box(width, most, words, y)
		local b = CreateFrame("EditBox", nil, at, "InputBoxTemplate")
		b:SetSize(width, 24)
		b:SetPoint("TOPLEFT", 24, y)
		b:SetMaxLetters(most)
		b:SetAutoFocus(false)
		b:SetText(words)
		b:SetScript("OnEnterPressed", b.ClearFocus)
		return b
	end
	-- Floober's own hover note: the game's is see-through, and the words of the window showed behind its text
	local WIDE = 320
	local hover = CreateFrame("GameTooltip", "FlooberTooltip", UIParent, "GameTooltipTemplate")
	local back = hover:CreateTexture(nil, "BACKGROUND", nil, -8)
	back:SetPoint("TOPLEFT", 3, -3)
	back:SetPoint("BOTTOMRIGHT", -3, 3)
	back:SetColorTexture(0.04, 0.04, 0.07, 1)
	local function tip(frame, ...) -- beside the window, level with the frame it is about; the first line white, the rest a little darker
		local lines = { ... }
		frame:SetScript("OnEnter", function(self)
			hover:SetOwner(self, "ANCHOR_NONE")
			hover:ClearAllPoints()
			local y = self:GetTop() - win:GetTop()
			if win:GetRight() + WIDE + 30 > UIParent:GetRight() then -- (no room on the right)
				hover:SetPoint("TOPRIGHT", win, "TOPLEFT", -4, y)
			else
				hover:SetPoint("TOPLEFT", win, "TOPRIGHT", 4, y)
			end
			hover:SetMinimumWidth(WIDE)
			for i, line in ipairs(lines) do
				local c = i == 1 and 1 or 0.9
				hover:AddLine(line, c, c, c, true)
			end
			hover:Show()
		end)
		frame:SetScript("OnLeave", function() hover:Hide() end)
	end
	local function tick(x, y, words, width, click, ...) -- a box and its words, which take the click too; then its hover note
		local b = CreateFrame("CheckButton", nil, at, "UICheckButtonTemplate")
		b:SetSize(26, 26)
		b:SetPoint("TOPLEFT", x, y)
		b:SetHitRectInsets(0, -width, 0, 0)
		b:SetMotionScriptsWhileDisabled(true) -- (the note says why it is greyed)
		b:SetScript("OnClick", function(self) click(self:GetChecked() and true or false) draw() end)
		tip(b, ...)
		local label = text("GameFontHighlight", y - 6, words, width)
		label:SetPoint("TOPLEFT", x + 30, y - 6)
		function b.allow(yes)
			b:SetEnabled(yes)
			label:SetFontObject(yes and GameFontHighlight or GameFontDisable)
		end
		return b
	end
	text("GameFontHighlight", -6, "Floober")
	win.pages, win.page, win.from = {}, 1, 0
	local x = 18
	for i, tab in ipairs({ { "Drivers", 60 }, { "Announcements", 106 }, { "Raid", 44 }, { "Waiting", 62 }, { "Mass requests", 102 }, { "Live", 40 } }) do
		local page = CreateFrame("Frame", nil, win)
		page:SetAllPoints()
		page.tab = button(tab[2], tab[1], function() win.page = i end)
		page.tab:SetPoint("TOPLEFT", x, -32)
		x = x + tab[2] + 2
		win.pages[i] = page
	end
	local function feed(y) -- lines that scroll, the newest at the bottom, down to the bottom of the window whatever its height
		local f = CreateFrame("ScrollingMessageFrame", nil, at)
		f:SetPoint("TOPLEFT", 18, y)
		f:SetPoint("BOTTOMRIGHT", -18, 18)
		f:SetFontObject(GameFontHighlightSmall)
		f:SetJustifyH("LEFT")
		f:SetFading(false)
		f:SetMaxLines(500)
		f:EnableMouseWheel(true)
		f:SetScript("OnMouseWheel", function(self, delta) if delta > 0 then self:ScrollUp() else self:ScrollDown() end end)
		return f
	end

	local function rows(page, words, click, ...) -- ROWS times two lines and a button, for who is in row.d; then the button's hover note
		local list = {}
		for i = 1, ROWS do
			local row = CreateFrame("Frame", nil, page)
			row:SetSize(442, 38)
			row:SetPoint("TOPLEFT", 0, -98 - (i - 1) * 38)
			at = row
			row.top, row.under = text("GameFontHighlight", -2, "", 340), text("GameFontDisableSmall", -19, "", 340)
			row.top:SetWordWrap(false)
			row.under:SetWordWrap(false)
			row.act = button(72, words, function() if row.d then click(row.d) end end)
			row.act:SetPoint("TOPLEFT", 370, -5)
			row.act:SetMotionScriptsWhileDisabled(true) -- (the note says why it is greyed)
			tip(row.act, ...)
			list[i] = row
		end
		at = page
		return list
	end

	at = win.pages[1]
	win.listStatus = text("GameFontHighlightSmall", -66, "")
	win.rows = rows(at, "Test", probe, "Sends this driver one ride request, to see whether they answer.",
		"The answer shows next to their name: yes, no (and why), or no answer after " .. LAST .. " s.",
		"Floober then cancels it: you don't take the ride, and their invite is declined.",
		"The driver sees a real request, so don't test strangers.",
		"Greyed out if they are closed, paused or silent, for " .. ONE .. " s after a test, and while you are in a group or run Raid or Mass requests.")
	win.where = text("GameFontHighlightSmall", -604, "", 160)
	win.up, win.down = button(72, "Up", function() win.from = win.from - ROWS end), button(72, "Down", function() win.from = win.from + ROWS end)
	win.up:SetPoint("TOPLEFT", 294, -598)
	win.down:SetPoint("TOPLEFT", 370, -598)
	at:EnableMouseWheel(true)
	at:SetScript("OnMouseWheel", function(_, delta) win.from = win.from - 3 * delta draw() end)

	at = win.pages[2]
	win.spoke = text("GameFontHighlightSmall", -66, "")
	win.who = box(180, 60, "", -96)
	win.check = button(103, "Check", function()
		win.who:ClearFocus()
		check(win.who:GetText())
	end)
	win.check:SetPoint("LEFT", win.who, "RIGHT", 12, 0)
	win.checked = text("GameFontHighlightSmall", -126, "")
	win.log = feed(-156)

	at = win.pages[3]
	text("GameFontNormal", -70, "Invite to the raid whoever asks for a portal")
	text("GameFontHighlightSmall", -90, "Subtitle under your name on your card (empty: your name)")
	win.title = box(180, 24, FlooberDB.title or "", -104)
	win.title:SetScript("OnTextChanged", function(self) FlooberDB.title = self:GetText() end)
	tip(win.title, "Your real name is always visible to passengers.",
		"The subtitle is only a label under it, never instead of it.",
		"Another driver's name is replaced by yours; a price or a link is refused.")
	win.raid = button(150, "", function()
		if raidOn then raidStop() elseif running() then raidNote = "Stop the mass requests first." else raidStart() end
	end)
	win.raid:SetPoint("LEFT", win.title, "RIGHT", 12, 0)
	tip(win.raid, "Your real name is always visible to passengers.")
	text("GameFontHighlightSmall", -134, "Random price between, in silver (100 = 1g, the minimum):")
	local low, high = prices()
	win.low, win.high = box(50, 5, tostring(low), -148), box(50, 5, tostring(high), -148)
	win.high:SetPoint("TOPLEFT", 94, -148)
	for name, b in pairs({ low = win.low, high = win.high }) do
		b:SetNumeric(true)
		b:SetScript("OnTextChanged", function(self) FlooberDB[name] = self:GetNumber() end)
	end
	win.limit = tick(228, -147, "Time limit: " .. LIMIT / 60 .. " min", 170, function(on) FlooberDB.limit = on or nil end,
		"After " .. LIMIT / 60 .. " minutes in your group, the button below turns red: one click removes that passenger.",
		"The game doesn't let an addon remove anybody without your click.",
		"The passenger is told nothing, and Floober doesn't end their ride.",
		"Goes with every mode. People you invited yourself are left alone.")
	-- (their Wuber takes no other request while a ride is on, whoever drives; they can cancel it at any time)
	local forever = "|cffff4040BLOCKS the passenger with no time limit: they can't book another ride until they cancel, or you click Free or Stop.|r"
	win.modes = {}
	local function mode(name, x, y, words, width, ...)
		win.modes[name] = tick(x, y, words, width, function(on)
			inviting = on and name == "invite"
			FlooberDB.prank = on and name ~= "invite" and name or nil
		end, ...)
	end
	mode("invite", 16, -178, "Invite automatically whoever I said yes to", 380, "The passenger gets your whisper, then the group invite.",
		"|cffff4040BLOCKS the passenger like any ride: they can't book another one until this one ends, or they cancel.|r",
		"Only one mode can be on.")
	win.done = button(424, "", function() arrived(win.ride) end) -- (who it names, even if another is next by now)
	win.done:SetPoint("TOPLEFT", 18, -212)
	text("GameFontHighlightSmall", -244, "Whisper sent before the invite ({dest} = the destination):")
	win.whisper = box(360, 120, (FlooberDB.whisper and FlooberDB.whisper ~= "" and FlooberDB.whisper) or DEFAULT_WHISPER, -258)
	win.whisper:SetScript("OnTextChanged", function(self) FlooberDB.whisper = self:GetText() end)
	tip(win.whisper, "Your own text is sent in every mode.",
		"While the default text is here, VIP and Troll send \"" .. LINE_WHISPER .. "\" instead, since they invite nobody.")
	text("GameFontNormal", -288, "Pranks, for a laugh:")
	mode("queue", 16, -304, "Fake queue", 170, "In Wuber, the passenger reads \"You're 23rd in line\" (a random place) with a timer.",
		"The place goes down to \"You're next\", then the group invite is sent.",
		"|cffff4040BLOCKS the passenger 1 to 2 minutes longer than a normal ride: they can't book another one unless they cancel.|r",
		"Only one mode can be on.")
	mode("vip", 228, -304, "VIP cuts the line", 170, "In Wuber, the passenger goes from 3rd in line to \"You're next\", then back to 17th, each time.",
		"Each time they go back, they get the whisper \"" .. VIP_WHISPER .. "\".", "No group invite is sent.", forever,
		"Only one mode can be on.")
	mode("troll", 16, -326, "Troll", 170, "In Wuber, the passenger sees a random place in line with a timer.",
		"It goes down to \"You're next\", then starts again from another place.", "No group invite is sent.", forever,
		"Only one mode can be on, without Free ride.")
	win.gift = tick(228, -326, "Free ride", 170, function(on) FlooberDB.gift = on or nil end,
		"In Wuber, every passenger you say yes to reads that you gifted them the ride, and has nothing to pay.",
		"They are marked \"free ride\" in your lists.", "|cff40ff40Doesn't block the passenger by itself: that depends on the mode.|r", "With VIP, there is still no invite. Not with Troll.")
	win.raidStatus = text("GameFontHighlightSmall", -520, "")
	text("GameFontHighlightSmall", -354, "Destinations, " .. TURN / 60 .. " min each, a big city every other turn:")
	local n = 0
	for _, p in ipairs(PLACES) do
		if not p[2] or p[2] == faction then
			local b, x, y = CreateFrame("CheckButton", nil, at, "UICheckButtonTemplate"), 16 + n % 3 * 142, -370 - math.floor(n / 3) * 24
			b:SetSize(24, 24)
			b:SetPoint("TOPLEFT", x, y)
			b:SetHitRectInsets(0, -112, 0, 0)
			b:SetChecked(FlooberDB.places[p[1]] == true)
			b:SetScript("OnClick", function(self) FlooberDB.places[p[1]] = self:GetChecked() and true or nil draw() end)
			local words = text("GameFontHighlightSmall", y - 6, p[1], 114)
			words:SetPoint("TOPLEFT", x + 26, y - 6)
			words:SetWordWrap(false)
			n = n + 1
		end
	end

	at = win.pages[4]
	win.waitStatus, win.waitFrom = text("GameFontHighlightSmall", -66, ""), 0
	at:EnableMouseWheel(true)
	at:SetScript("OnMouseWheel", function(_, delta) win.waitFrom = win.waitFrom - 3 * delta draw() end)
	win.waits = rows(at, "Free", free, "Ends this ride: their Wuber says you are busy, and they can ask another driver.",
		"If they are in your group, it also removes them.",
		"Their place goes to the next one who asks.")

	at = win.pages[5]
	text("GameFontNormal", -70, "Mass requests: how many (1 to " .. MOST .. ")")
	win.count = box(50, 4, "100", -88)
	win.count:SetNumeric(true)
	win.go = button(150, "", function()
		win.count:ClearFocus()
		if running() then finish("Stopped.") else testStart(win.count:GetNumber()) end
	end)
	win.go:SetPoint("LEFT", win.count, "RIGHT", 12, 0)
	tip(win.go, "Your real name is always visible to passengers.")
	win.before, win.after = button(28, "<", function() otherPlace(-1) end), button(28, ">", function() otherPlace(1) end)
	win.before:SetPoint("TOPLEFT", 18, -122)
	win.after:SetPoint("TOPLEFT", 48, -122)
	win.place = text("GameFontHighlightSmall", -128, "", 358)
	win.place:SetPoint("TOPLEFT", 84, -128)
	local rules = text("GameFontHighlightSmall", -158, table.concat({ -- (as Wuber 3.0.1 has them: Net.Requests, Net.RingGuard)
		"|cffffd100Wuber's limits, for each driver:|r",
		"- 4 requests at once, then one every " .. ONE .. " s. Faster ones are refused (\"later\").",
		"- One request per passenger: a new one replaces the one before.",
		"- 20 passengers waiting at most, then \"full\".",
		"- Over 30 messages a minute, the driver ignores you for 5 minutes.",
		("Floober keeps to this pace: 100 requests to one driver take about %d minutes."):format(96 * ONE / 60) }, "\n"))
	rules:SetSpacing(2)
	win.status = text("GameFontHighlightSmall", -158, "")
	win.status:SetPoint("TOPLEFT", rules, "BOTTOMLEFT", 0, -14) -- (under the rules, however many lines they take)

	at = win.pages[6]
	text("GameFontHighlightSmall", -66, "Every message Floober sends and receives, as it happens.")
	win.wire = feed(-88)
end

SLASH_FLOOBER1 = "/floober"
SlashCmdList.FLOOBER = function()
	if not win then build() end
	win:Show()
	draw()
end

-- Two of the game's own lines, in whatever language it runs: nobody of that name is playing; that player has me on their ignore list
local function pattern(said) return "^" .. said:gsub("[%.%-%+%*%?%(%)%[%]%^%$]", "%%%0"):gsub("%%s", "(.+)") .. "$" end
local NOBODY = pattern(ERR_CHAT_PLAYER_NOT_FOUND_S or "No player named '%s' is currently playing.")
local IGNORED = pattern(ERR_IGNORING_YOU_S or "%s is ignoring you.")
local function outOfReach(name, why) -- nothing more is whispered to them for a while, and their ride is over
	local key = keyOf(name)
	absent[key], wants[key] = GetTime(), nil
	if riders[key] and not riders[key].joined then
		logged(name, why .. ": ride cancelled")
		forget(key)
	end
end
local function systemSaid(text)
	if issecretvalue and issecretvalue(text) then return end -- (in some fights an addon may not read it)
	local offline, ignoring = text:match(NOBODY), text:match(IGNORED)
	if offline then outOfReach(offline, "is not online") elseif ignoring then outOfReach(ignoring, "is ignoring you") end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("CHAT_MSG_SYSTEM")
pcall(frame.RegisterEvent, frame, "CHAT_MSG_IGNORED") -- (a whisper of mine to somebody who ignores me; an event the client does not know is an error)
frame:RegisterEvent("CHAT_MSG_ADDON")
frame:RegisterEvent("PARTY_INVITE_REQUEST")
frame:SetScript("OnEvent", function(_, event, a, b, c, d)
	if event == "CHAT_MSG_ADDON" then
		if a == PREFIX then heard(b, c, d) end
	elseif event == "CHAT_MSG_SYSTEM" then
		systemSaid(a)
	elseif event == "CHAT_MSG_IGNORED" then
		if b and not (issecretvalue and issecretvalue(b)) then outOfReach(b, "is ignoring you") end
	elseif event == "PARTY_INVITE_REQUEST" then
		invited(a)
	else
		FlooberDB = FlooberDB or {}
		if FlooberDB.prank == "troll" then FlooberDB.gift = nil end -- (the two do not go together)
		faction = UnitFactionGroup("player") == "Alliance" and "A" or "H"
		FlooberDB.places = FlooberDB.places or (faction == "A" and { ["Stormwind"] = true, ["Ironforge"] = true, ["Darnassus"] = true }
			or { ["Orgrimmar"] = true, ["Undercity"] = true, ["Thunder Bluff"] = true })
		nextChannel()
		C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
		C_Timer.NewTicker(1, function()
			tokens = math.min(4, tokens + 1)
			raidTick()
			testTick()
			pump()
			draw()
		end)
	end
end)
