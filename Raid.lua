-- Raid: who books a portal gets my yes, then the invite or a prank, until the ride is over.
local _, F = ...
local Channel, Announce = F.Channel, F.Announce
local clean, trimmed, keyOf, logged = F.clean, F.trimmed, F.keyOf, F.logged

local RAID, PARTY = 40, 5
local ANSWER = 60 -- s an invite stays open (the game's own wait)
local FIRST = 2 -- s between my message to them and the invite
local REINVITE = 3 -- s after an invite, before the same request once more brings another
local LIMIT = 120 -- s somebody may wait in the group, while FlooberDB.limit is on
local QEVERY = 6 -- s between two fake-queue updates in a prank (well under Wuber's 150 s give-up, so the ride stays alive)
local PRANKS = { queue = "fake queue", vip = "VIP cuts the line, never invite", troll = "never invite", surprise = "fake queue, then a free ride",
	falsestart = "false start in the group" } -- FlooberDB.prank -> what the page calls it
local NEVER = { vip = true, troll = true } -- the pranks that invite nobody
local NO_GIFT = { troll = true, surprise = true } -- the pranks without "Free ride": no ride at all, or the gift comes at the end
local VIP_WHISPER = "Sorry, a VIP popped"
local DEFAULT_WHISPER = "I'm inviting you to my group, then I'll teleport you. Destination: {dest}"
local LINE_WHISPER = "You're in line for {dest}!" -- the default with a prank that invites nobody: it promises nothing

local Raid = {
	LIMIT = LIMIT, NO_GIFT = NO_GIFT, VIP_WHISPER = VIP_WHISPER, DEFAULT_WHISPER = DEFAULT_WHISPER, LINE_WHISPER = LINE_WHISPER,
	on = false,
	note = "Stopped.",
	inviting = false, -- the box "Invite automatically"; not saved on purpose: nobody is invited because the game was started
}
F.Raid = Raid

local riders, waiting = {}, {} -- key -> { key, name, id, dest, price, toldAt, invitedAt, joined (since when), landed (their Wuber says so), calling (falseStart), left (my group, before the ride: see checkGroup) }; waiting: the keys to invite, oldest first

---------------------------------------------------------------------------
-- The group
---------------------------------------------------------------------------

local function members() return math.max(1, GetNumGroupMembers()) end
local function mayInvite() return not IsInGroup() or UnitIsGroupLeader("player") or IsInRaid() and UnitIsGroupAssistant("player") end
local function invitesOut()
	local n = 0
	for _, r in pairs(riders) do if r.invitedAt and not r.joined then n = n + 1 end end
	return n
end
local function room() return members() + invitesOut() < (IsInRaid() and RAID or PARTY) end
local function inMyGroup(key)
	for i = 1, GetNumGroupMembers() do
		local name, surname = UnitName((IsInRaid() and "raid" or "party") .. i) -- (the game gives the two parts apart, but for the player)
		if name and keyOf((surname or "") ~= "" and name .. " " .. surname or name) == key then return true end
	end
	return false
end
local function putOut(name) (C_PartyInfo.UninviteUnit or UninviteUnit)(name) end -- (the game wants a click of the player's for it)

---------------------------------------------------------------------------
-- The rides
---------------------------------------------------------------------------

function Raid.nextRide() -- whom to teleport now: who has been in the group longest
	local first
	for _, r in pairs(riders) do if r.joined and (not first or r.joined < first.joined) then first = r end end
	return first
end
function Raid.rides() -- the longest wait first
	local list = {}
	for _, r in pairs(riders) do list[#list + 1] = r end
	table.sort(list, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.key < b.key end)
	return list
end
function Raid.standing(r)
	return r.left and "|cffff6060left your group|r" or r.over and "|cffff6060time is up: to remove|r" or r.landed and "arrived" or r.fake and "fake queue: " .. r.fake
		or r.joined and "|cff40ff40to teleport|r" .. (r.calling and " (false start)" or "") or r.invitedAt and "invited" or "waiting"
end
local function owed() -- how many have my yes and are not there yet
	local n = 0
	for _, r in pairs(riders) do if not r.landed then n = n + 1 end end
	return n
end

local function leaveLine(key)
	for i = #waiting, 1, -1 do if waiting[i] == key then table.remove(waiting, i) end end
end
local function forget(key)
	riders[key] = nil
	leaveLine(key)
end
local function ask(r)
	for _, key in ipairs(waiting) do if key == r.key then return end end
	r.invitedAt = nil
	waiting[#waiting + 1] = r.key
end
local function sayYes(r, name) Channel.send("A~1~" .. r.id .. "~" .. r.price .. "~5", name) end
local function giveRide(r, name)
	r.gift = true
	Channel.send("S~1~" .. r.id .. "~gift", name) -- (their Wuber celebrates it, and asks for no gold)
	logged(name, "|cff40ff40gets a free ride|r: do not take their gold")
end
-- The end of a false start. Their Wuber hears no "busy" and no "closed" while it believes in a summon: without this they stay blocked.
local function callOff(r)
	if r.calling == "summoning" then Channel.send("S~1~" .. r.id .. "~failed", r.name) end
	r.calling = nil
end

function Raid.booked(name, key, f)
	local id = f[1] or ""
	if not id:find("^%a%a%a%a%a%a$") then return end
	local r = riders[key]
	if r and r.id == id and not r.left then -- (the same request once more: the yes, or the invite, did not reach them)
		if f[9] == "g" then return end -- (they sit in another group, no invite can reach them: they ask again once they are out)
		sayYes(r, name)
		if r.invitedAt and not r.joined and GetTime() - r.invitedAt >= REINVITE then
			r.fake = r.placeAt and 1 or nil -- (a prank's line does not start over)
			ask(r)
		end
		return
	end
	local dest = trimmed(f[2])
	if f[9] == "g" or dest == "" or #dest > 60 then return end
	-- the price they saw, which may be an earlier one than now (a yes at more than that is turned down by their Wuber)
	local seen = tonumber(f[3]) or -1
	if not (seen >= 0 and seen < 1e9) then seen = Announce.price end
	forget(key)
	r = { key = key, name = name, id = id, dest = dest, price = math.floor(seen), at = GetTime() }
	riders[key] = r
	sayYes(r, name)
	logged(name, "|cff40ff40I say yes|r" .. ((Raid.inviting or FlooberDB.prank) and "" or ", but no invite mode is on (tick a box)"))
	if FlooberDB.gift and not NO_GIFT[FlooberDB.prank or ""] then giveRide(r, name) end
	ask(r)
end
function Raid.cancelled(key, id) -- (by the passenger)
	if riders[key] and riders[key].id == id then forget(key) end
end
function Raid.landed(key, id) -- (their Wuber says so)
	if riders[key] and riders[key].id == id then riders[key].landed = true end
end
function Raid.outOfReach(name, key, why)
	if riders[key] and not riders[key].joined then
		logged(name, why .. ": ride cancelled")
		forget(key)
	end
end

function Raid.free(r) -- "Free": the ride is over, they can ask another driver
	if not r or riders[r.key] ~= r then return end
	local grouped = inMyGroup(r.key)
	forget(r.key)
	callOff(r)
	Channel.send("N~1~" .. r.id .. "~busy", r.name)
	Channel.pump()
	logged(r.name, "I free them")
	if grouped then putOut(r.name) end
end
function Raid.arrived(r) -- "Teleported"
	if not r or riders[r.key] ~= r then return end
	if r.over and not r.landed and r.placeAt then return putOut(r.name) end -- (a prank whose time is up: they stay in Waiting, see checkGroup)
	forget(r.key)
	if r.landed or not r.over then Channel.send("S~1~" .. r.id .. "~arrived", r.name) end -- (their Wuber goes on to the payment; not if they never got there)
	Channel.pump()
	putOut(r.name)
end

---------------------------------------------------------------------------
-- Whispers, invites and pranks
---------------------------------------------------------------------------

local function whisper(r, words)
	local say = C_ChatInfo.SendChatMessage or SendChatMessage
	say(words, "WHISPER", nil, r.name)
	F.wire("|cff40ff40SENT to|r", r.name, words, "whisper: " .. clean(words))
end
local function tell(r, t) -- in plain words, to them alone; what it promises is the player's to do (the text is the player's: FlooberDB.whisper)
	r.toldAt = t
	logged(r.name, "I send them the whisper")
	local own = FlooberDB.whisper
	if own == "" or own == DEFAULT_WHISPER then own = nil end -- (the box saves the default too)
	local msg = (own or NEVER[FlooberDB.prank or ""] and LINE_WHISPER or DEFAULT_WHISPER):gsub("{dest}", function() return r.dest end)
	whisper(r, msg)
end
local function inviteNow(r, t)
	leaveLine(r.key)
	r.fake, r.invitedAt = nil, t
	logged(r.name, "I invite them")
	C_PartyInfo.InviteUnit(r.name)
	Channel.send("S~1~" .. r.id .. "~invited", r.name)
end

-- Pranks, for a laugh: a place in line that counts down in their Wuber.
--   queue: from a random place, then I invite them for real
--   vip: from 3; at 1 "a VIP" throws them back to 17, each time: they are never invited
--   troll: from a random place, and from the end again each time: they are never invited
--   surprise: as queue, and just before the invite their Wuber hears that the ride is free
--   falsestart: no line. They are invited as usual, and in the group the summon is on its way, then it failed, again and again (falseStart)
-- A P every QEVERY s keeps their ride alive (their Wuber gives up after 150 s of nothing); they can cancel whenever they like.
local function itsTurn(r, t) -- (one message a second goes out: with many people, each hears a step less often)
	if Channel.queued() >= 5 and t - (r.placeAt or -60) < 60 then return false end
	r.placeAt = t
	return true
end
local function prankTick(r, t)
	if not r.toldAt then return tell(r, t) end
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
		if FlooberDB.prank == "surprise" and not r.gift then giveRide(r, r.name) end
		return inviteNow(r, t)
	end -- (else no room in the group yet: they stay the next one)
	if itsTurn(r, t) then
		Channel.send("P~1~" .. r.id .. "~" .. r.fake .. "~" .. r.fake * 30, r.name)
		logged(r.name, "fake queue: place " .. r.fake)
	end
end

local function falseStart(r, t) -- a step every QEVERY s, until they are teleported or freed, or the box is unticked
	if FlooberDB.prank ~= "falsestart" or r.landed then return callOff(r) end
	if r.calling and t - r.fakeAt < QEVERY then return end
	r.fake, r.fakeAt = nil, t
	if itsTurn(r, t) then
		r.calling = r.calling == "summoning" and "failed" or "summoning"
		Channel.send("S~1~" .. r.id .. "~" .. r.calling, r.name)
		logged(r.name, "false start: " .. r.calling)
	end
end

-- one at a time: my message, then the invite FIRST s later; a party takes five with those still open, and turns into a raid once the first is in
local function inviteTick(t)
	local r = riders[waiting[1] or ""]
	if r and r.joined then
		table.remove(waiting, 1)
	elseif r and (Raid.inviting or FlooberDB.prank == "falsestart") and mayInvite() and room() then
		if not r.toldAt then
			tell(r, t)
		elseif t - r.toldAt >= FIRST then
			inviteNow(r, t)
		end
	end
end

---------------------------------------------------------------------------
-- Each second
---------------------------------------------------------------------------

-- LIMIT is over: only the player is told, never the passenger, and the ride is the player's to end. The game lets nobody out of the group
-- without a click, so the button "Teleported" turns red (it names whoever has been in the group longest).
local function timeUp(r, t)
	r.over = t
	logged(r.name, "in the group for " .. LIMIT / 60 .. " min: |cffff6060click the red button to remove them|r")
	if UIErrorsFrame then UIErrorsFrame:AddMessage("Floober: time is up for " .. clean(r.name) .. ", remove them", 1, 0.4, 0.4) end
end
local function checkGroup(t) -- who came in, who stays too long, who is gone
	for key, r in pairs(riders) do
		if inMyGroup(key) then
			if not r.joined then logged(r.name, "is in the group") end
			r.joined, r.left = r.joined or t, nil
			if FlooberDB.limit and not r.over and t - r.joined >= LIMIT then timeUp(r, t) end
		elseif r.joined and r.placeAt and not r.landed then
			-- (out of a prank before the ride: their Wuber waits on for as long as it hears my card, so they stay in Waiting for "Free")
			r.left, r.joined, r.invitedAt, r.over = true, nil, nil, nil
			leaveLine(key)
		elseif r.joined or r.invitedAt and t - r.invitedAt >= ANSWER then
			forget(key) -- (left again, or never answered: a new request starts afresh)
		end
	end
end

local function headline()
	if not mayInvite() then return "You must be leader or assistant of the group to invite." end
	if not Channel.isIn() then return "Joining channel " .. Channel.name .. "..." end
	if #Announce.offers() == 0 then return "Tick at least one destination." end
	local prank = FlooberDB.prank
	return ("Announced: %s. Raid: %d/%d. Waiting: %d.%s%s"):format(Announce.going or "...", members(), RAID, owed(),
		(Raid.inviting or prank) and "" or " No invite mode on: tick a box to invite those who wait.",
		prank and " |cffff6060PRANK: " .. (PRANKS[prank] or "?") .. ".|r" or "")
end
local function noteText() -- and the first five rides
	local words, list = headline(), Raid.rides()
	for i, r in ipairs(list) do
		if i > 5 then return words .. ("\n... and %d more: see Waiting"):format(#list - 5) end
		words = words .. ("\n%s: %s%s, %s"):format(clean(r.name), r.dest, r.gift and " (free ride)" or "", Raid.standing(r))
	end
	return words
end

function Raid.tick()
	if not Raid.on then return end
	local t = GetTime()
	Channel.join()
	checkGroup(t)
	if IsInGroup() and not IsInRaid() and UnitIsGroupLeader("player") then (C_PartyInfo.ConvertToRaid or ConvertToRaid)() end
	if FlooberDB.prank and FlooberDB.prank ~= "falsestart" and mayInvite() then
		for _, r in pairs(riders) do if not (r.joined or r.invitedAt or r.left) then prankTick(r, t) end end
	else
		inviteTick(t)
	end
	for _, r in pairs(riders) do if r.joined then falseStart(r, t) end end
	Announce.tick(t, riders)
	Raid.note = noteText()
end

function Raid.stop()
	Channel.dropCards() -- (nobody is to book after this)
	for _, r in pairs(riders) do callOff(r) end
	for _, key in ipairs(waiting) do Channel.send("N~1~" .. riders[key].id .. "~closed", riders[key].name) end
	Announce.stop()
	Raid.on, Raid.note, riders, waiting = false, "Stopped.", {}, {}
end
function Raid.start()
	if F.realPeople() then Raid.note = F.REAL return end
	Raid.on = true
	Announce.newPrice() -- (whoever asks for a place before my first announcement gets a price too)
	Raid.tick()
end
