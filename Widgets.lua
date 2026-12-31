-- The pieces the window is made of. Each goes on the frame it is given; every click draws the window again (F.draw, in Window.lua).
local _, F = ...

local ROWS = 13 -- drivers, or people who wait, shown at a time
local WIDE = 320 -- of the hover note

local Widgets = { ROWS = ROWS }
F.Widgets = Widgets

function Widgets.text(on, font, y, words, width)
	local s = on:CreateFontString(nil, "OVERLAY", font)
	s:SetPoint("TOPLEFT", 18, y)
	s:SetWidth(width or 424)
	s:SetJustifyH("LEFT")
	s:SetText(words)
	return s
end
function Widgets.button(on, width, words, click)
	local b = CreateFrame("Button", nil, on, "UIPanelButtonTemplate")
	b:SetSize(width, 24)
	b:SetText(words)
	b:SetScript("OnClick", function() click() F.draw() end)
	return b
end
function Widgets.box(on, width, most, words, y)
	local b = CreateFrame("EditBox", nil, on, "InputBoxTemplate")
	b:SetSize(width, 24)
	b:SetPoint("TOPLEFT", 24, y)
	b:SetMaxLetters(most)
	b:SetAutoFocus(false)
	b:SetText(words)
	b:SetScript("OnEnterPressed", b.ClearFocus)
	return b
end

-- Floober's own hover note: the game's is see-through, and the words of the window showed behind its text
local hover
function Widgets.createHover()
	hover = CreateFrame("GameTooltip", "FlooberTooltip", UIParent, "GameTooltipTemplate")
	local back = hover:CreateTexture(nil, "BACKGROUND", nil, -8)
	back:SetPoint("TOPLEFT", 3, -3)
	back:SetPoint("BOTTOMRIGHT", -3, 3)
	back:SetColorTexture(0.04, 0.04, 0.07, 1)
end
function Widgets.tip(frame, ...) -- beside the window, level with the frame it is about; the first line white, the rest a little darker
	local lines = { ... }
	frame:SetScript("OnEnter", function(self)
		local win = F.win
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

function Widgets.tick(on, x, y, words, width, click, ...) -- a box and its words, which take the click too; then its hover note
	local b = CreateFrame("CheckButton", nil, on, "UICheckButtonTemplate")
	b:SetSize(26, 26)
	b:SetPoint("TOPLEFT", x, y)
	b:SetHitRectInsets(0, -width, 0, 0)
	b:SetMotionScriptsWhileDisabled(true) -- (the note says why it is greyed)
	b:SetScript("OnClick", function(self) click(self:GetChecked() and true or false) F.draw() end)
	Widgets.tip(b, ...)
	local label = Widgets.text(on, "GameFontHighlight", y - 6, words, width)
	label:SetPoint("TOPLEFT", x + 30, y - 6)
	function b.allow(yes)
		b:SetEnabled(yes)
		label:SetFontObject(yes and GameFontHighlight or GameFontDisable)
	end
	return b
end

function Widgets.feed(on, y) -- lines that scroll, the newest at the bottom, down to the bottom of the window whatever its height
	local f = CreateFrame("ScrollingMessageFrame", nil, on)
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

function Widgets.rows(on, words, click, ...) -- ROWS times two lines and a button, for who is in row.d; then the button's hover note
	local list = {}
	for i = 1, ROWS do
		local row = CreateFrame("Frame", nil, on)
		row:SetSize(442, 38)
		row:SetPoint("TOPLEFT", 0, -98 - (i - 1) * 38)
		row.top = Widgets.text(row, "GameFontHighlight", -2, "", 340)
		row.under = Widgets.text(row, "GameFontDisableSmall", -19, "", 340)
		row.top:SetWordWrap(false)
		row.under:SetWordWrap(false)
		row.act = Widgets.button(row, 72, words, function() if row.d then click(row.d) end end)
		row.act:SetPoint("TOPLEFT", 370, -5)
		row.act:SetMotionScriptsWhileDisabled(true) -- (the note says why it is greyed)
		Widgets.tip(row.act, ...)
		list[i] = row
	end
	return list
end
function Widgets.fillRows(rows, list, from, fill) -- the rows show what is in list after the first "from"; fill writes one of them
	for i, row in ipairs(rows) do
		row.d = list[from + i]
		row:SetShown(row.d ~= nil)
		if row.d then fill(row, row.d) end
	end
end
