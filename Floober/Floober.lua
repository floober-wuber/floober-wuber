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
--
-- The files, in the order the game loads them (each uses only those before it, but for F.win, F.draw and F.faction):
--   Core: texts, names, the realm, the lines of the log pages    Channel: Wuber's channel, and what goes out
--   Announce: my driver card    Raid: the rides, invites and pranks    Drivers: other drivers, and the requests to them
--   Incoming: what comes in    Widgets, Window: the window    Floober: the game's events and the clock (this file)
local _, F = ...
local Channel, Raid, Drivers, Incoming = F.Channel, F.Raid, F.Drivers, F.Incoming

SLASH_FLOOBER1 = "/floober"
SlashCmdList.FLOOBER = F.open

local function eachSecond()
	Channel.refill()
	Raid.tick()
	Drivers.tick()
	Channel.pump()
	F.draw()
end

local on = {} -- event -> what it does
function on.PLAYER_LOGIN()
	FlooberDB = FlooberDB or {}
	if Raid.NO_GIFT[FlooberDB.prank or ""] then FlooberDB.gift = nil end -- (the two do not go together)
	F.faction = UnitFactionGroup("player") == "Alliance" and "A" or "H"
	FlooberDB.places = FlooberDB.places or (F.faction == "A" and { ["Stormwind"] = true, ["Ironforge"] = true, ["Darnassus"] = true }
		or { ["Orgrimmar"] = true, ["Undercity"] = true, ["Thunder Bluff"] = true })
	Channel.next()
	C_ChatInfo.RegisterAddonMessagePrefix(F.PREFIX)
	C_Timer.NewTicker(1, eachSecond)
end
function on.CHAT_MSG_ADDON(prefix, text, chan, name)
	if prefix == F.PREFIX then Incoming.message(text, chan, name) end
end
function on.CHAT_MSG_SYSTEM(text) Incoming.system(text) end
function on.CHAT_MSG_IGNORED(_, name) Incoming.ignoredBy(name) end
function on.PARTY_INVITE_REQUEST(name) Drivers.invited(name) end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("CHAT_MSG_SYSTEM")
pcall(frame.RegisterEvent, frame, "CHAT_MSG_IGNORED") -- (a whisper of mine to somebody who ignores me; an event the client does not know is an error)
frame:RegisterEvent("CHAT_MSG_ADDON")
frame:RegisterEvent("PARTY_INVITE_REQUEST")
frame:SetScript("OnEvent", function(_, event, ...) on[event](...) end)
