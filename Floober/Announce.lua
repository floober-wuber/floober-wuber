-- My driver card: the place and the price it announces on the channel, and who gets which card.
local _, F = ...
local Channel, clean = F.Channel, F.clean

local AGAIN = 60 -- s between two announcements (their Wuber forgets a driver after 150 s of nothing)
-- s the same place is announced, before the next one and a new price (turnFor). Wuber shows a driver as paused, and nobody can book them, once
-- they keep coming back to places they named in the last WINDOW s (noteStand in its Net.Beacons: it takes four places and nine moves). So
-- the turns are as short as they can be with hardly any place coming back in that time, and LONG allows eight moves at most.
local SHORT, LONG, WINDOW = 120, 240, 1800
local QUIET = 5 -- s in which nobody gets a second answer (as in Wuber)
local WANT = 180 -- s in which who asked for a place keeps my card for it, whatever the channel hears meanwhile
-- { Wuber's name for it, which every Wuber reads whatever its language; the only side it is for }
local PLACES = {
	{ "Orgrimmar", "H" }, { "Undercity", "H" }, { "Thunder Bluff", "H" }, { "Stormwind", "A" }, { "Ironforge", "A" }, { "Darnassus", "A" },
	{ "Stonard", "H" }, { "Kargath", "H" }, { "Revantusk Village", "H" }, { "Theramore", "A" }, { "Southshore", "A" }, { "Menethil Harbor", "A" },
	{ "Shadowprey Village", "H" }, { "Mulgore", "H" }, { "Azshara" }, { "The Riverglades" },
	{ "Booty Bay" }, { "Gadgetzan" }, { "Everlook" }, { "Marshal's Refuge" }, { "Light's Hope Chapel" }, { "Blackrock Mountain" },
	{ "Zul'Farrak" }, { "Stratholme" }, { "Scholomance" }, { "Dire Maul" },
}
local NOVA = "~~~~X" -- field 30 of a card: how my character glows for who runs Wuber; X is SUPERNOVA, their strongest (normally earned with tips)
local FIRST = { -- the big cities and the dungeons: they go first (nextPlace)
	["Orgrimmar"] = true, ["Undercity"] = true, ["Thunder Bluff"] = true, ["Stormwind"] = true, ["Ironforge"] = true, ["Darnassus"] = true,
	["Blackrock Mountain"] = true, ["Zul'Farrak"] = true, ["Stratholme"] = true, ["Scholomance"] = true, ["Dire Maul"] = true,
}

local Announce = { SHORT = SHORT, LONG = LONG, price = 10000, going = nil } -- as last announced: the price (copper) and the place
F.Announce = Announce

local turnAt = 0 -- since when that place is announced
local firstAt, otherAt = 0, 0 -- which of the ticked ones in FIRST, and of the other ticked places, had the last turn
local inRow = 0 -- turns of FIRST since another place had one
local told, saidAt = {}, nil -- told: key -> when they last got my card; saidAt: my last announcement on the channel
-- key -> { name, place, price, at }: who asked for a place, and the card they got for it. Their Wuber books by the place and the price they
-- read: a card that changed before their click finds them nobody. (Nobody else keeps a card: my place would go back and forth for them, see SHORT.)
local wants = {}

function Announce.places() -- the names of those my side can go to
	local list = {}
	for _, p in ipairs(PLACES) do
		if not p[2] or p[2] == F.faction then list[#list + 1] = p[1] end
	end
	return list
end
function Announce.offers() -- the ticked ones
	local list = {}
	for _, place in ipairs(Announce.places()) do
		if FlooberDB.places[place] then list[#list + 1] = place end
	end
	return list
end
function Announce.prices() -- silver; Wuber 3.0.1 hides every driver under 1g, and counts fares up to 50s apart as alike
	local low, high = math.max(100, FlooberDB.low or 100), math.max(100, FlooberDB.high or 150)
	return math.min(low, high), math.max(low, high)
end
function Announce.newPrice() Announce.price = math.random(Announce.prices()) * 100 end

local function card(place, copper) -- (no map and no position: I am not there yet, and Wuber knows the place by its name)
	return Channel.numbered("D", { place, "", "", "", copper, clean(FlooberDB.title), "open", 1, "", F.faction, F.VERSION, "", "", 1,
		GetRealmName():gsub("[^%w ]", ""):sub(1, 32), 0 }, FlooberDB.nova and NOVA)
end
local function sendCard(key, name) -- to one player alone
	local w = wants[key]
	Channel.send(card(w.place, w.price), name)
end
local function ticked() -- the offers: those in FIRST, and the others
	local first, others = {}, {}
	for _, place in ipairs(Announce.offers()) do
		local list = FIRST[place] and first or others
		list[#list + 1] = place
	end
	return first, others
end
local function turnFor() -- how long a place is announced, by how many turns go by until it comes back
	local first, others = ticked()
	if #first + #others < 4 then return SHORT end
	local round = #first > 0 and #first or #others
	if #first > 0 and #others > 0 then round = round + math.floor(#first / math.ceil(#first / #others)) end -- (the others in between: nextPlace)
	return math.max(SHORT, math.min(LONG, math.ceil(WINDOW / round / AGAIN) * AGAIN))
end
local function nextPlace() -- a big city or a dungeon first; the others come in between, none of them more often than any of those
	local first, others = ticked()
	if #others == 0 or #first > 0 and (inRow == 0 or inRow * #others < #first) then
		firstAt, inRow = firstAt % #first + 1, inRow + 1
		return first[firstAt]
	end
	otherAt, inRow = otherAt % #others + 1, 0
	return others[otherAt]
end
local function announce(riders)
	if #Announce.offers() == 0 then return end
	saidAt = GetTime()
	if not Announce.going or saidAt - turnAt >= turnFor() or not FlooberDB.places[Announce.going] then
		Announce.newPrice()
		Announce.going, turnAt = nextPlace(), saidAt
	end
	Channel.send(card(Announce.going, Announce.price))
	for key, w in pairs(wants) do -- (their Wuber keeps my last word only: said again to who has another card than this one)
		if riders[key] or saidAt - w.at >= WANT then wants[key] = nil
		elseif w.place ~= Announce.going or w.price ~= Announce.price then sendCard(key, w.name) end
	end
end

function Announce.tick(t, riders) -- riders: key -> who booked me already
	if Channel.isIn() and (Channel.again or not saidAt or t - saidAt >= AGAIN) then
		Channel.again = false
		announce(riders)
	end
end
function Announce.stop()
	if saidAt then Channel.send(Channel.numbered("X", {})) end
	wants, told, saidAt = {}, {}, nil
end
function Announce.forget(key) wants[key] = nil end

function Announce.asked(name, key) -- a passenger looks for drivers: my card, to them alone (for the place they asked for lately, if any)
	if not saidAt or GetTime() - (told[key] or -100) < QUIET then return end
	told[key] = GetTime()
	local w = wants[key]
	if w and GetTime() - w.at < WANT then sendCard(key, name) else Channel.send(card(Announce.going, Announce.price), name) end
end
function Announce.wanted(name, key, f) -- "I want to go to": place, copper (0: no more; their Wuber says so by itself once it has my card), side
	local place, w = clean(f[1]), wants[key]
	if f[3] ~= F.faction or (tonumber(f[2]) or 0) <= 0 or place == "" or #place > 32 or w and w.place == place and GetTime() - w.at < 30 then return end
	wants[key] = { name = name, place = place, price = Announce.price, at = GetTime() }
	sendCard(key, name)
end
