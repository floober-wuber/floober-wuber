-- What comes in: Wuber's messages, and what the game says of players who cannot be reached
local _, F = ...
local Channel, Announce, Raid, Drivers = F.Channel, F.Announce, F.Raid, F.Drivers
local clean, trimmed, keyOf, logged = F.clean, F.trimmed, F.keyOf, F.logged

local Incoming = { spoke = 0 } -- how many characters were heard with Wuber's prefix since the game started
F.Incoming = Incoming

local function itsMe(key) return key == keyOf(UnitName("player")) end

local speakers = {} -- key -> true, all of these
local SAYS = { X = "no longer drives", Q = "looks for a driver", A = "tells me yes", C = "cancels their request", S = "follows the ride with me",
	L = "has arrived", K = "gives me names of drivers" }
local function journal(name, key, kind, f)
	if not speakers[key] then speakers[key], Incoming.spoke = true, Incoming.spoke + 1 end
	if not F.win then return end
	local words = SAYS[kind]
	if kind == "D" then words = "drives to: " .. Drivers.cardText(key)
	elseif kind == "W" then words = tonumber(f[2]) == 0 and "no longer looks for a driver" or "wants to go to: " .. clean(f[1])
	elseif kind == "R" then words = "asks me for a portal: " .. clean(f[2])
	elseif kind == "N" then words = "tells me no (" .. Drivers.reason(f[2]) .. ")" end
	logged(name, words or "other Wuber message (" .. clean(kind) .. ")")
end

local hinted = {} -- key -> when I asked them whether they drive
local function named(f) -- "Name Surname:minutes since they were heard", 8 at most; only their own card lists them
	for i = 1, math.min(#f, 8) do
		local name, age = f[i]:match("^(.-):(%d+)$")
		name = trimmed(name or f[i])
		local key = keyOf(name)
		if name ~= "" and #name <= 64 and (tonumber(age) or 0) <= 30 and not Drivers.knows(key) and not itsMe(key)
			and GetTime() - (hinted[key] or -600) >= 600 then
			hinted[key] = GetTime()
			Channel.send("Q~1~~~~~~~" .. F.VERSION, name)
		end
	end
end

-- What each kind of message does, after its line in the journal: said anywhere, or to me alone
local ANYWHERE = {
	X = function(_, key) Drivers.closed(key) end,
	Q = function(name, key) if Raid.on then Announce.asked(name, key) end end,
	W = function(name, key, f) if Raid.on then Announce.wanted(name, key, f) end end,
}
local WHISPERED = {
	K = function(_, _, f) if F.atHome() and not Raid.on then named(f) end end, -- (a driver asks for no driver)
	R = function(name, key, f)
		if Raid.on then Raid.booked(name, key, f) else Channel.send("N~1~" .. clean(f[1]) .. "~closed", name) end
	end,
	C = function(_, key, f) Raid.cancelled(key, f[1]) end,
	L = function(_, key, f) Raid.landed(key, f[1]) end,
	A = function(name, key, f) Drivers.answered("A", name, key, f) end,
	N = function(name, key, f) Drivers.answered("N", name, key, f) end,
}

local function mine(text, chan) -- my own message, back from the channel: it works
	if chan ~= "CHANNEL" then return end
	Channel.echoed()
	local place = text:match("^D~1~([^~]*)")
	if place then logged("Me", "I announce: " .. clean(place)) end
end
function Incoming.message(text, chan, name)
	local key = keyOf(name)
	if itsMe(key) then return mine(text, chan) end
	F.wire("|cff60c0ffRECEIVED from|r", name .. (chan == "CHANNEL" and " (channel)" or ""), text)
	Channel.setBack(key) -- (heard anywhere: they are online)
	local f = { strsplit("~", text) }
	local kind = table.remove(f, 1)
	if table.remove(f, 1) ~= "1" then return end
	if kind == "D" then Drivers.said(name, key, f) end -- (first: the journal reads it from there)
	journal(name, key, kind, f)
	local act = ANYWHERE[kind]
	if not act then
		if chan ~= "WHISPER" then return end
		act = WHISPERED[kind]
	end
	if act then act(name, key, f) end
	Channel.pump()
end

---------------------------------------------------------------------------
-- Who cannot be reached
---------------------------------------------------------------------------

-- Two of the game's own lines, in whatever language it runs: nobody of that name is playing; that player has me on their ignore list
local function pattern(said) return "^" .. said:gsub("[%.%-%+%*%?%(%)%[%]%^%$]", "%%%0"):gsub("%%s", "(.+)") .. "$" end
local NOBODY = pattern(ERR_CHAT_PLAYER_NOT_FOUND_S or "No player named '%s' is currently playing.")
local IGNORED = pattern(ERR_IGNORING_YOU_S or "%s is ignoring you.")

local function unreadable(text) return issecretvalue and issecretvalue(text) end -- (in some fights an addon may not read it)
local function outOfReach(name, why) -- nothing more is whispered to them for a while, and their ride is over
	local key = keyOf(name)
	Channel.setAbsent(key)
	Announce.forget(key)
	Raid.outOfReach(name, key, why)
end
function Incoming.ignoredBy(name)
	if name and not unreadable(name) then outOfReach(name, "is ignoring you") end
end
function Incoming.system(text)
	if unreadable(text) then return end
	local offline, ignoring = text:match(NOBODY), text:match(IGNORED)
	if offline then outOfReach(offline, "is not online") elseif ignoring then outOfReach(ignoring, "is ignoring you") end
end
