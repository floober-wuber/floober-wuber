-- What the other files share: how texts, prices and names are read, the player's own realm, and the lines of the pages
-- "Announcements" and "Live". Two values are set later on: F.faction ("A" or "H", at login) and F.win (once the window was opened).
local _, F = ...

F.PREFIX, F.VERSION = "WUBER", "3.0.1" -- Wuber's prefix, and the version whose messages these are
F.faction = ""

local function clean(text) return (tostring(text or ""):gsub("[~|%c]", " ")) end
local function trimmed(text) return clean(text):match("^%s*(.-)%s*$") end
local function coins(p) -- (copper; what others send may be anything, and %d takes no huge number)
	p = tonumber(p) or -1
	if not (p >= 0 and p < 1e9) then return "price?" end
	return p >= 10000 and ("%dg %02ds"):format(math.floor(p / 10000), math.floor(p / 100) % 100) or math.floor(p / 100) .. "s"
end
F.clean, F.trimmed, F.coins = clean, trimmed, coins

-- One spelling per player, by Wuber's own rule: "Ana Smith", "Ana-Smith" and "Ana Smith-Realm 7" (a realm holds a digit, or is ours)
local function bare(name)
	name = name:match("^(%S+ %S+)%-.+$") or name
	local function plain(s) return (s:lower():gsub("[%s%-']", "")) end
	local base, tail = name:match("^(.+)%-([^%-]+)$")
	if base and (tail:find("%d") or plain(tail) == plain(GetRealmName() or "")) then name = base end
	if not name:find(" ", 1, true) then name = name:gsub("^(.+)%-([^%-]+)$", "%1 %2") end
	return name
end
function F.keyOf(name) return (bare(name):lower()) end

---------------------------------------------------------------------------
-- The realm
---------------------------------------------------------------------------

-- The player's own realm, where they can teleport people: the raid and the many requests work nowhere else, and only there Floober listens to a
-- second channel and follows the names that drivers pass on.
local HOME = ""
function F.atHome() return true end
F.REAL = "Not available on this server."
function F.realPeople() return false end

---------------------------------------------------------------------------
-- The pages "Announcements" and "Live"
---------------------------------------------------------------------------

function F.logged(who, words) -- a line of the page "Announcements"
	if F.win then F.win.log:AddMessage(("%s  |cffffd100%s|r  %s"):format(date("%H:%M:%S"), clean(who), words)) end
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
function F.wire(how, who, text, words) -- a line of the page "Live": the message in plain words
	if not F.win then return end
	local kind, fields = text:match("^(%a)~[^~]*~?(.*)$")
	words = words or PLAIN[kind or ""] and PLAIN[kind](strsplit("~", fields)) or "other message: " .. clean(text)
	F.win.wire:AddMessage(("%s  %s |cffffd100%s|r  %s"):format(date("%H:%M:%S"), how, clean(who), words))
end
