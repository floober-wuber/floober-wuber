-- The window: one function builds each page, one draws it again
local _, F = ...
local Channel, Announce, Raid, Drivers, Widgets = F.Channel, F.Announce, F.Raid, F.Drivers, F.Widgets
local clean, coins = F.clean, F.coins
local text, button, box, tip, tick = Widgets.text, Widgets.button, Widgets.box, Widgets.tip, Widgets.tick
local ROWS = Widgets.ROWS

local win -- the same as F.win

---------------------------------------------------------------------------
-- What it shows now
---------------------------------------------------------------------------

local function drawDrivers()
	local list, why = Drivers.list(), Drivers.cannotAsk()
	win.from = math.max(0, math.min(win.from, #list - ROWS))
	win.listStatus:SetText(Drivers.listText(list) .. (why and "\nTo test a driver: " .. why or ""))
	Widgets.fillRows(win.rows, list, win.from, function(row, d)
		local top, under = Drivers.rowText(d)
		row.top:SetText(top)
		row.under:SetText(under)
		row.act:SetEnabled(not why and Drivers.mayProbe(d))
	end)
	win.up:SetShown(#list > ROWS)
	win.down:SetShown(#list > ROWS)
	win.where:SetText(#list > ROWS and ("%d to %d of %d"):format(win.from + 1, win.from + ROWS, #list) or "")
end

local function drawWaiting()
	local list = Raid.rides()
	win.waitFrom = math.max(0, math.min(win.waitFrom, #list - ROWS))
	win.waitStatus:SetText(not Raid.on and "Nobody can book you: start the Raid first." or #list == 0 and "Nobody is waiting for you."
		or ("Waiting for you: %d, the longest wait first."):format(#list) .. (#list > ROWS and (" Shown: %d to %d (mouse wheel)."):format(win.waitFrom + 1, win.waitFrom + ROWS) or ""))
	Widgets.fillRows(win.waits, list, win.waitFrom, function(row, r)
		local s = math.floor(GetTime() - r.at)
		row.top:SetText(clean(r.name) .. "  " .. Raid.standing(r))
		row.under:SetText(("%s, %s, for %d min %02d s"):format(r.dest, r.gift and "free ride" or coins(r.price), math.floor(s / 60), s % 60))
	end)
end

local function drawAnnouncements()
	win.spoke:SetText(("%s\nServer: %s%s. Characters heard with Wuber: %d."):format(Channel.linkText(), GetRealmName() or "?", F.atHome() and " (wider scan)" or "", F.Incoming.spoke))
	win.checked:SetText(Drivers.cannotAsk() or Drivers.checkText())
	win.wait:SetText(not Channel.linked and F.Incoming.spoke == 0 and Channel.WAIT or "")
end

local function drawModes()
	local mode = Raid.inviting and "invite" or FlooberDB.prank or nil
	for name, b in pairs(win.modes) do -- (the one that is on can always be unticked; Raid.NO_GIFT: a gift is no gift to somebody who never rides, and no surprise twice)
		b:SetChecked(name == mode)
		b.allow(name == mode or not mode and not (Raid.NO_GIFT[name] and FlooberDB.gift))
	end
	win.gift:SetChecked(FlooberDB.gift == true)
	win.gift.allow(not Raid.NO_GIFT[mode or ""])
	win.nova:SetChecked(FlooberDB.nova == true)
end
local function drawRaid()
	win.raid:SetText(Raid.on and "Stop" or "Start")
	win.raidStatus:SetText(Raid.note)
	drawModes()
	win.ride = Raid.nextRide()
	win.done:SetShown(win.ride ~= nil)
	if win.ride then
		win.done:SetText((win.ride.over and "|cffff6060Time is up: remove %s from the group|r" or "Teleported, remove %s from the group"):format(clean(win.ride.name)))
	end
	win.limit:SetChecked(FlooberDB.limit == true)
end

local function drawMass()
	win.place:SetText(("Destination: %s (open drivers: %d)"):format(Drivers.place and clean(Drivers.place) or "all", #Drivers.aimed()))
	win.before:SetEnabled(not Drivers.running())
	win.after:SetEnabled(not Drivers.running())
	win.go:SetText(Drivers.running() and "Stop" or "Send")
	win.status:SetText(Drivers.testText())
end

function F.draw()
	if not (win and win:IsShown()) then return end
	for i, page in ipairs(win.pages) do
		page:SetShown(i == win.page)
		page.tab:SetEnabled(i ~= win.page)
	end
	drawDrivers()
	drawWaiting()
	drawAnnouncements()
	drawRaid()
	drawMass()
end

---------------------------------------------------------------------------
-- The pages
---------------------------------------------------------------------------

local function onWheel(page, scroll) -- scroll: gets how many rows further down
	page:EnableMouseWheel(true)
	page:SetScript("OnMouseWheel", function(_, delta) scroll(-3 * delta) F.draw() end)
end

local function buildDrivers(page)
	local function scroll(by) win.from = win.from + by end
	win.listStatus = text(page, "GameFontHighlightSmall", -66, "")
	win.rows = Widgets.rows(page, "Test", Drivers.probe, "Sends this driver one ride request, to see whether they answer.",
		"The answer shows next to their name: yes, no (and why), or no answer after " .. Drivers.LAST .. " s.",
		"Floober then cancels it: you don't take the ride, and their invite is declined.",
		"The driver sees a real request, so don't test strangers.",
		"Greyed out if they are closed, paused or silent, for " .. Drivers.ONE .. " s after a test, and while you are in a group or run Raid or Mass requests.")
	win.where = text(page, "GameFontHighlightSmall", -604, "", 160)
	win.up, win.down = button(page, 72, "Up", function() scroll(-ROWS) end), button(page, 72, "Down", function() scroll(ROWS) end)
	win.up:SetPoint("TOPLEFT", 294, -598)
	win.down:SetPoint("TOPLEFT", 370, -598)
	onWheel(page, scroll)
end

local function buildAnnouncements(page)
	win.spoke = text(page, "GameFontHighlightSmall", -66, "")
	win.who = box(page, 180, 60, "", -96)
	win.check = button(page, 103, "Check", function()
		win.who:ClearFocus()
		Drivers.check(win.who:GetText())
	end)
	win.check:SetPoint("LEFT", win.who, "RIGHT", 12, 0)
	win.checked = text(page, "GameFontHighlightSmall", -126, "")
	win.log = Widgets.feed(page, -156)
	win.wait = text(page, "GameFontHighlightSmall", -156, "") -- (where the first line will be)
end

-- The page "Raid", from the top down
local function raidCard(page) -- the subtitle, and the button that starts it all
	text(page, "GameFontNormal", -70, "Invite to the raid whoever asks for a portal")
	text(page, "GameFontHighlightSmall", -90, "Subtitle under your name on your card (empty: your name)")
	win.title = box(page, 180, 24, FlooberDB.title or "", -104)
	win.title:SetScript("OnTextChanged", function(self) FlooberDB.title = self:GetText() end)
	tip(win.title, "Your real name is always visible to passengers.",
		"The subtitle is only a label under it, never instead of it.",
		"Another driver's name is replaced by yours; a price or a link is refused.")
	win.raid = button(page, 150, "", function()
		if Raid.on then Raid.stop() elseif Drivers.running() then Raid.note = "Stop the mass requests first." else Raid.start() end
	end)
	win.raid:SetPoint("LEFT", win.title, "RIGHT", 12, 0)
	tip(win.raid, "Your real name is always visible to passengers.")
end
local function raidLimits(page) -- the price and the time
	text(page, "GameFontHighlightSmall", -134, "Random price between, in silver (100 = 1g, the minimum):")
	local low, high = Announce.prices()
	win.low, win.high = box(page, 50, 5, tostring(low), -148), box(page, 50, 5, tostring(high), -148)
	win.high:SetPoint("TOPLEFT", 94, -148)
	for name, b in pairs({ low = win.low, high = win.high }) do
		b:SetNumeric(true)
		b:SetScript("OnTextChanged", function(self) FlooberDB[name] = self:GetNumber() end)
	end
	local minutes = Raid.LIMIT / 60
	win.limit = tick(page, 228, -147, "Time limit: " .. minutes .. " min", 170, function(on) FlooberDB.limit = on or nil end,
		"After " .. minutes .. " minutes in your group, the button below turns red: one click removes that passenger.",
		"The game doesn't let an addon remove anybody without your click.",
		"The passenger is told nothing, and Floober doesn't end their ride.",
		"Goes with every mode. People you invited yourself are left alone.")
end

local function mode(page, name, x, y, words, width, ...)
	win.modes[name] = tick(page, x, y, words, width, function(on)
		Raid.inviting = on and name == "invite"
		FlooberDB.prank = on and name ~= "invite" and name or nil
	end, ...)
end
local function raidInvite(page)
	mode(page, "invite", 16, -178, "Invite automatically whoever I said yes to", 380, "The passenger gets your whisper, then the group invite.",
		"|cffff4040BLOCKS the passenger like any ride: they can't book another one until this one ends, or they cancel.|r",
		"Only one mode can be on.")
	win.done = button(page, 424, "", function() Raid.arrived(win.ride) end) -- (who it names, even if another is next by now)
	win.done:SetPoint("TOPLEFT", 18, -212)
	text(page, "GameFontHighlightSmall", -244, "Whisper sent before the invite ({dest} = the destination):")
	win.whisper = box(page, 360, 120, (FlooberDB.whisper and FlooberDB.whisper ~= "" and FlooberDB.whisper) or Raid.DEFAULT_WHISPER, -258)
	win.whisper:SetScript("OnTextChanged", function(self) FlooberDB.whisper = self:GetText() end)
	tip(win.whisper, "Your own text is sent in every mode.",
		"While the default text is here, VIP and Troll send \"" .. Raid.LINE_WHISPER .. "\" instead, since they invite nobody.")
end
local function raidPranks(page)
	-- (their Wuber takes no other request while a ride is on, whoever drives; they can cancel it at any time)
	local forever = "|cffff4040BLOCKS the passenger with no time limit: they can't book another ride until they cancel, or you click Free or Stop.|r"
	text(page, "GameFontNormal", -288, "Pranks, for a laugh:")
	mode(page, "queue", 16, -304, "Fake queue", 170, "In Wuber, the passenger reads \"You're 23rd in line\" (a random place) with a timer.",
		"The place goes down to \"You're next\", then the group invite is sent.",
		"|cffff4040BLOCKS the passenger 1 to 2 minutes longer than a normal ride: they can't book another one unless they cancel.|r",
		"Only one mode can be on.")
	mode(page, "vip", 228, -304, "VIP cuts the line", 170, "In Wuber, the passenger goes from 3rd in line to \"You're next\", then back to 17th, each time.",
		"Each time they go back, they get the whisper \"" .. Raid.VIP_WHISPER .. "\".", "No group invite is sent.", forever,
		"Only one mode can be on.")
	mode(page, "troll", 16, -326, "Troll", 170, "In Wuber, the passenger sees a random place in line with a timer.",
		"It goes down to \"You're next\", then starts again from another place.", "No group invite is sent.", forever,
		"Only one mode can be on, without Free ride.")
	win.gift = tick(page, 228, -326, "Free ride", 170, function(on) FlooberDB.gift = on or nil end,
		"In Wuber, every passenger you say yes to reads that you gifted them the ride, and has nothing to pay.",
		"They are marked \"free ride\" in your lists.", "|cff40ff40Doesn't block the passenger by itself: that depends on the mode.|r", "With VIP, there is still no invite. Not with Troll or Surprise gift.")
	mode(page, "surprise", 16, -348, "Surprise gift", 170, "In Wuber, the passenger waits in a fake queue: a random place that goes down to \"You're next\".",
		"Then Wuber tells them you gifted them the ride, with nothing to pay, and the group invite is sent.",
		"|cffff4040BLOCKS the passenger 1 to 2 minutes longer than a normal ride: they can't book another one unless they cancel.|r",
		"Only one mode can be on, without Free ride.")
	mode(page, "falsestart", 228, -348, "False start", 170, "The passenger gets your whisper, then the group invite.",
		"In your group, Wuber tells them their summon is under way, then that it didn't go through, again and again.",
		"|cffff4040BLOCKS the passenger in your group with no time limit: they wait for a summon that never comes, until you teleport or free them, or they cancel.|r",
		"Stop, or unticking this box, ends the loop but leaves them in your group.", "Only one mode can be on.")
	win.nova = tick(page, 16, -370, "SUPERNOVA glow", 170, function(on) FlooberDB.nova = on or nil end,
		"While the Raid runs, players near you who have Wuber see your character in SUPERNOVA, its strongest glow.",
		"|cffff4040MISLEADS everybody who sees it: that glow is normally earned with tips, so they trust you for something you didn't earn.|r",
		"|cff40ff40Doesn't block anybody by itself: that depends on the mode.|r",
		"It comes and goes with your next announcement, within a minute. Goes with every mode.")
end
local function raidPlaces(page)
	text(page, "GameFontHighlightSmall", -398, "Destinations, " .. Announce.SHORT / 60 .. " to " .. Announce.LONG / 60 .. " min each, big cities and dungeons first:")
	for i, place in ipairs(Announce.places()) do
		local x, y = 16 + (i - 1) % 3 * 142, -414 - math.floor((i - 1) / 3) * 24
		local b = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
		b:SetSize(24, 24)
		b:SetPoint("TOPLEFT", x, y)
		b:SetHitRectInsets(0, -112, 0, 0)
		b:SetChecked(FlooberDB.places[place] == true)
		b:SetScript("OnClick", function(self) FlooberDB.places[place] = self:GetChecked() and true or nil F.draw() end)
		local words = text(page, "GameFontHighlightSmall", y - 6, place, 114)
		words:SetPoint("TOPLEFT", x + 26, y - 6)
		words:SetWordWrap(false)
	end
end
local function buildRaid(page)
	win.modes = {}
	raidCard(page)
	raidLimits(page)
	raidInvite(page)
	raidPranks(page)
	win.raidStatus = text(page, "GameFontHighlightSmall", -588, "")
	raidPlaces(page)
end

local function buildWaiting(page)
	win.waitStatus, win.waitFrom = text(page, "GameFontHighlightSmall", -66, ""), 0
	onWheel(page, function(by) win.waitFrom = win.waitFrom + by end)
	win.waits = Widgets.rows(page, "Free", Raid.free, "Ends this ride: their Wuber says you are busy, and they can ask another driver.",
		"If they are in your group, it also removes them.",
		"Their place goes to the next one who asks.")
end

local function buildMass(page)
	local ONE = Drivers.ONE
	text(page, "GameFontNormal", -70, "Mass requests: how many (1 to " .. Drivers.MOST .. ")")
	win.count = box(page, 50, 4, "100", -88)
	win.count:SetNumeric(true)
	win.go = button(page, 150, "", function()
		win.count:ClearFocus()
		if Drivers.running() then Drivers.finish("Stopped.") else Drivers.start(win.count:GetNumber()) end
	end)
	win.go:SetPoint("LEFT", win.count, "RIGHT", 12, 0)
	tip(win.go, "Your real name is always visible to passengers.")
	win.before = button(page, 28, "<", function() Drivers.otherPlace(-1) end)
	win.after = button(page, 28, ">", function() Drivers.otherPlace(1) end)
	win.before:SetPoint("TOPLEFT", 18, -122)
	win.after:SetPoint("TOPLEFT", 48, -122)
	win.place = text(page, "GameFontHighlightSmall", -128, "", 358)
	win.place:SetPoint("TOPLEFT", 84, -128)
	local rules = text(page, "GameFontHighlightSmall", -158, table.concat({ -- (as Wuber 3.0.1 has them: Net.Requests, Net.RingGuard)
		"|cffffd100Wuber's limits, for each driver:|r",
		"- 4 requests at once, then one every " .. ONE .. " s. Faster ones are refused (\"later\").",
		"- One request per passenger: a new one replaces the one before.",
		"- 20 passengers waiting at most, then \"full\".",
		"- Over 30 messages a minute, the driver ignores you for 5 minutes.",
		("Floober keeps to this pace: 100 requests to one driver take about %d minutes."):format(96 * ONE / 60) }, "\n"))
	rules:SetSpacing(2)
	win.status = text(page, "GameFontHighlightSmall", -158, "")
	win.status:SetPoint("TOPLEFT", rules, "BOTTOMLEFT", 0, -14) -- (under the rules, however many lines they take)
end

local function buildLive(page)
	text(page, "GameFontHighlightSmall", -66, "Every message Floober sends and receives, as it happens.")
	win.wire = Widgets.feed(page, -88)
end

local PAGES = { -- { the words of its tab, how wide that is, what builds it }
	{ "Drivers", 60, buildDrivers }, { "Announcements", 106, buildAnnouncements }, { "Raid", 44, buildRaid },
	{ "Waiting", 62, buildWaiting }, { "Mass requests", 102, buildMass }, { "Live", 40, buildLive },
}

---------------------------------------------------------------------------
-- The window itself
---------------------------------------------------------------------------

local function build()
	win = CreateFrame("Frame", "FlooberFrame", UIParent, "BasicFrameTemplateWithInset")
	F.win = win
	win:SetSize(460, 708)
	win:SetPoint("CENTER")
	win:SetClampedToScreen(true)
	win:SetMovable(true)
	win:EnableMouse(true)
	win:RegisterForDrag("LeftButton")
	win:SetScript("OnDragStart", win.StartMoving)
	win:SetScript("OnDragStop", win.StopMovingOrSizing)
	tinsert(UISpecialFrames, "FlooberFrame") -- (Escape closes it)
	Widgets.createHover()
	text(win, "GameFontHighlight", -6, "Floober")
	win.pages, win.page, win.from = {}, 1, 0
	local x = 18
	for i, tab in ipairs(PAGES) do
		local page = CreateFrame("Frame", nil, win)
		page:SetAllPoints()
		page.tab = button(win, tab[2], tab[1], function() win.page = i end)
		page.tab:SetPoint("TOPLEFT", x, -32)
		x = x + tab[2] + 2
		win.pages[i] = page
	end
	for i, tab in ipairs(PAGES) do tab[3](win.pages[i]) end
end

function F.open()
	if not win then build() end
	win:Show()
	F.draw()
end
