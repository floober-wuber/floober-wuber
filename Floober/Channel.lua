-- Wuber's channel, and the messages that go out: which channel to be on, and what waits to be sent.
local _, F = ...
local keyOf, wire = F.keyOf, F.wire

local Channel = {
	name = "",
	linked = false, -- my own message came back from it
	again = false, -- say it once more now, on this channel
}
F.Channel = Channel

-- Wuber's list of channels, "Wuber" .. word .. faction: everybody is on the first one that works (one may be full, locked or silent). It
-- works when my own message comes back from it: echoDue, when it must have; misses, how often it did not; linked, it did.
local WORDS = { "Ride", "Lift", "Road", "Trip", "Fare", "Route", "Wheel", "Lane", "Mile", "Path", "Hop", "Way" }
local ECHO, TRIES = 10, 3 -- s a message has to come back in; messages lost in a row before the next channel
Channel.WAIT = ("Floober needs some time to connect to a valid network. Please wait.\nIt tries up to %d channels, with up to %d s on each."):format(#WORDS, ECHO * TRIES)
local step, echoDue, misses = 0, nil, 0
local line, tokens = {}, 4 -- messages to send, oldest first; as Wuber: 4 at once, then one a second
local MOST = 255 -- bytes the game sends in one message
local stamp, joinAt = 0, -100
local DAY0 = 1793491200 -- Wuber numbers a driver's words by the server's seconds since then

---------------------------------------------------------------------------
-- What goes out
---------------------------------------------------------------------------

-- key -> when the game said that nobody of that name is playing: nothing is whispered to them for AWAY s (as in Wuber), or until they whisper
local absent, AWAY = {}, 300
local function isAbsent(name) return GetTime() - (absent[keyOf(name)] or -AWAY) < AWAY end
function Channel.setAbsent(key) absent[key] = GetTime() end
function Channel.setBack(key) absent[key] = nil end

function Channel.isIn() return GetChannelName(Channel.name) ~= 0 end
function Channel.queued() return #line end
function Channel.refill() tokens = math.min(4, tokens + 1) end -- each second

function Channel.send(text, target, first) -- (no target: on the channel; first: ahead of all that waits)
	local at = first and 1 or #line + 1
	if not text:find("^[DQX]~") then -- (about a ride: ahead of the cards and questions, or a yes comes after their Wuber gave up, 40 s)
		while at > 1 and line[at - 1].text:find("^[DQX]~") do at = at - 1 end
	end
	table.insert(line, at, { text = text, target = target })
end
function Channel.dropCards() -- those not sent yet
	for i = #line, 1, -1 do if line[i].text:find("^D~") then table.remove(line, i) end end
end
function Channel.pump()
	while line[1] and tokens >= 1 do
		local m = line[1]
		local id = not m.target and GetChannelName(Channel.name) or nil
		-- (not in the channel: this one is dropped, an announcement and a question are said again anyway)
		local why = id == 0 and "not in the channel" or m.target and isAbsent(m.target) and "offline or ignoring you" or #m.text > MOST and "too long" or nil
		if not why then
			local r = select(-1, true, C_ChatInfo.SendAddonMessage(F.PREFIX, m.text, m.target and "WHISPER" or "CHANNEL", m.target or id))
			if r == 3 or r == 8 then tokens = 0 return end -- (the game says: too fast)
			tokens = tokens - 1
			if not m.target then echoDue = echoDue or GetTime() + ECHO end
			if type(r) == "number" and r ~= 0 then why = "error " .. r end
		end
		wire(why and "|cffff6060NOT SENT (" .. why .. ") to|r" or "|cff40ff40SENT to|r", m.target or Channel.name, m.text)
		table.remove(line, 1)
	end
end
function Channel.numbered(kind, f, more) -- a driver's word: 26 fields, the last one its number; more: the fields behind it, if any
	stamp = math.max(stamp + 1, GetServerTime() - DAY0)
	f[26] = stamp
	for i = 1, 26 do f[i] = tostring(f[i] or "") end
	return kind .. "~1~" .. table.concat(f, "~") .. (more or "")
end

---------------------------------------------------------------------------
-- Which channel
---------------------------------------------------------------------------

-- Everybody starts on the first channel, so away from it Floober tries it again every BACK s (and walks on from there if it still fails).
local BACK, movedAt = 300, 0
local besideAt = -100 -- when it last tried to join that second channel

local function nameAt(n) return "Wuber" .. WORDS[n] .. F.faction end
function Channel.next()
	if Channel.name ~= "" then LeaveChannelByName(Channel.name) end
	step, movedAt = step % #WORDS + 1, GetTime()
	Channel.name = nameAt(step)
	joinAt, echoDue, misses, Channel.linked, Channel.again = -100, nil, 0, false, true
end
function Channel.echoed() -- my own message came back
	echoDue, misses, Channel.linked = nil, 0, true
end

local function checkEcho(t)
	if not echoDue or t < echoDue then return end
	echoDue, misses, Channel.linked, Channel.again = nil, misses + 1, false, true
	if misses >= TRIES then Channel.next() end
end
local function tryJoin(t)
	if t - joinAt < 10 then return end
	if joinAt >= 0 then Channel.next() end -- (asked, and not let in)
	joinAt = t
	JoinTemporaryChannel(Channel.name)
end
local function listenBeside(t) -- (heard only: nothing of mine is sent there)
	local beside = nameAt(step == 1 and 2 or 1)
	if F.atHome() and Channel.isIn() and GetChannelName(beside) == 0 and t - besideAt >= 30 then
		besideAt = t
		JoinTemporaryChannel(beside)
	end
end
function Channel.join() -- each second while the channel is needed
	local t = GetTime()
	if step > 1 and t - movedAt >= BACK then
		step = 0
		Channel.next()
	end
	if Channel.isIn() then
		joinAt = -100
		checkEcho(t)
	else
		tryJoin(t)
	end
	listenBeside(t)
end

function Channel.linkText()
	if not Channel.isIn() then return "Joining channel " .. Channel.name .. "..." end
	return Channel.name .. " : " .. (Channel.linked and "|cff40ff40connected|r, my messages get through."
		or misses > 0 and ("|cffff6060my message did not come back|r (try %d of %d)."):format(misses, TRIES) or "waiting for my message to come back...")
end
