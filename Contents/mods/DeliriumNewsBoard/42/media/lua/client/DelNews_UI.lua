-- Delirium-News: news button and window.
if isServer() then return end
require "ISUI/ISPanel"
require "ISUI/ISButton"
require "ISUI/ISRichTextPanel"
require "DelNews_Client"
require "DelNews_Skin"

DelNewsUI = {}
local UI = DelNewsUI

local S = DelNews.Skin
local PAD, FRAME = 10, 6
local tm = getTextManager()
local SMALL = tm:getFontHeight(UIFont.Small)
local MEDIUM = tm:getFontHeight(UIFont.Medium)
local HEADER = math.max(52, SMALL + MEDIUM + 14)
local ROW = math.max(30, SMALL + 12)

local function fit(text, width)
	if tm:MeasureStringX(UIFont.Small, text) <= width then return text end
	local lo, hi = 0, #text
	while lo < hi do
		local mid = math.floor((lo + hi + 1) / 2)
		if tm:MeasureStringX(UIFont.Small, string.sub(text, 1, mid) .. "...") <= width then
			lo = mid
		else
			hi = mid - 1
		end
	end
	return string.sub(text, 1, lo) .. "..."
end

---- rich text with pictures --------------------------------------------------

DelNewsRichText = ISRichTextPanel:derive("DelNewsRichText")

-- Only indices go into rich text. Spaces in paths and missing textures never
-- reach vanilla IMAGE/IMAGECENTRE, which dereference getTexture unconditionally.
local function updatePicture(pic)
	local name = pic.name
	local img = DelNewsClient.images[name]
	pic.tex = img and img.state == "ready" and img.tex
	if pic.tex then return end
	local key = "IGUI_DelNews_ImageLoading"
	if not DelNews.isValidImageName(name) or (img and img.state == "missing") then
		key = "IGUI_DelNews_ImageMissing"
	elseif img and img.state == "failed" then
		key = "IGUI_DelNews_ImageFailed"
	end
	pic.label = getText(key, name)
end

local function hexToRgb(r, g, b)
	return string.format("<RGB:%.3f,%.3f,%.3f>", tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255)
end

function DelNewsRichText:buildText(lines)
	self.sources = {}
	self.serverPics = {}
	if not lines then return getText("IGUI_DelNews_Empty") end
	local function imageTag(spec, fromMod)
		local path = DelNewsClient.parseImageSpec(spec) -- ignore legacy width and height
		local tex = fromMod and path ~= "" and DelNewsClient.modTexture(path)
		local pic
		if tex then
			pic = { tex = tex }
		else
			local name = fromMod and DelNewsClient.baseName(path) or path
			pic = self.serverPics[name]
			if not pic then
				pic = { name = name }
				self.serverPics[name] = pic
				updatePicture(pic)
			end
		end
		self.sources[#self.sources + 1] = pic
		return " <DNIMG:" .. tostring(#self.sources) .. "> "
	end
	local function serverTag(spec) return imageTag(spec, false) end
	local function modTag(spec) return imageTag(spec, true) end
	local out = {}
	for _, line in ipairs(lines) do
		line = string.gsub(line, "<HEX:(%x%x)(%x%x)(%x%x)>", hexToRgb)
		line = string.gsub(line, "<LINK:([^>]+)>", " <PUSHRGB:0.31,0.69,0.96> %1 <POPRGB> ")
		line = string.gsub(line, "<IMG:([^>]*)>", serverTag)
		line = string.gsub(line, "<IMAGECENTRE:([^>]*)>", modTag)
		line = string.gsub(line, "<IMAGE:([^>]*)>", modTag)
		out[#out + 1] = line
	end
	return table.concat(out, " <LINE> ")
end

function DelNewsRichText:paginate()
	self.blocks = {}
	self.pictureW = math.max(1, self.width - self.marginLeft - self.marginRight)
	self.pictureH = math.max(1, math.floor(self.pictureW * 9 / 16 + 0.5))
	self.portraitH = math.max(1, math.floor(self.pictureW * 4 / 3 + 0.5))
	ISRichTextPanel.paginate(self)
end

-- Every picture is as wide as the text. Portrait ones (newspaper pages) get a
-- 3:4 block, read by scrolling the news; the rest, and pictures still loading,
-- a 16:9 one. The shape is fixed here, so a late portrait texture re-paginates.
local function isPortrait(tex)
	return tex ~= nil and tex ~= false and tex:getHeight() > tex:getWidth()
end

function DelNewsRichText:blockHeight(pic)
	pic.portrait = isPortrait(pic.tex)
	return pic.portrait and self.portraitH or self.pictureH
end

function DelNewsRichText:processCommand(command, x, y, lineImageHeight, lineHeight)
	if string.sub(command, 1, 6) == "DNIMG:" then
		local index = tonumber(string.sub(command, 7))
		local pic = index and self.sources[index]
		if not pic then return x, y, lineImageHeight end
		if x and x > 0 then y = y + lineHeight end
		local h = self:blockHeight(pic)
		self.blocks[#self.blocks + 1] = { pic = pic, y = y + self.marginTop, h = h }
		-- Advance the entire block even if this is the very last token.
		return 0, y + h + FRAME, 0
	end
	-- Vanilla also matches substrings inside malformed commands.
	if string.find(command, "IMAGE:") or string.find(command, "IMAGECENTRE:") then
		return x, y, lineImageHeight
	end
	return ISRichTextPanel.processCommand(self, command, x, y, lineImageHeight, lineHeight)
end

-- Pictures keep their proportions inside the block. In a 16:9 block close
-- shapes fill it and lose the edges (cover); a crop over MAX_CROP (squares,
-- panoramas) would cut the news away, so those are shown whole on a dark
-- backing (contain). Portrait blocks hold newspaper pages printed to the very
-- edge (a 2:3 page in 3:4 would lose the masthead), so they never crop.
local MAX_CROP = 0.25

function UI.pictureRect(tw, th, w, h, maxCrop)
	local frame, pic = w / h, tw / th
	if 1 - math.min(frame, pic) / math.max(frame, pic) <= maxCrop + 1e-6 then
		-- source area of the frame's shape, centred
		local sw, sh = tw, th
		if pic > frame then sw = th * frame else sh = tw / frame end
		return "cover", (tw - sw) / 2, (th - sh) / 2, sw, sh
	end
	local s = math.min(w / tw, h / th)
	local dw, dh = tw * s, th * s
	return "contain", (w - dw) / 2, (h - dh) / 2, dw, dh
end

local function drawPicture(ui, tex, x, y, w, h)
	-- Loose png files are never trimmed, so getWidth = the file's pixels;
	-- drawSubTexture counts in the same units.
	local tw, th = tex:getWidth(), tex:getHeight()
	if not tw or not th or tw <= 0 or th <= 0 then return end
	local mode, a, b, c, d = UI.pictureRect(tw, th, w, h, h > w and 0 or MAX_CROP)
	if mode == "cover" then
		ui:drawSubTexture(tex, a, b, c, d, x, y, w, h, 1, 1, 1, 1)
	else
		ui:drawRect(x, y, w, h, 1, 0.03, 0.03, 0.03)
		ui:drawTextureScaled(tex, x + a, y + b, c, d, 1, 1, 1, 1)
	end
end

function DelNewsRichText:render()
	ISRichTextPanel.render(self)
	if not self.blocks or #self.blocks == 0 then return end
	local x, w = self.marginLeft, self.pictureW
	local top = -self:getYScroll()
	self:setStencilRect(0, 0, self.width, self.height)
	for _, block in ipairs(self.blocks) do
		local y, h, pic = block.y, block.h, block.pic
		if y >= top + self.height then break end
		if y + h > top then
			if pic.tex then
				drawPicture(self, pic.tex, x, y, w, h)
			else
				S.panel(self, x, y, w, h)
				local label = fit(pic.label, w - PAD * 2)
				self:drawTextCentre(label, x + w / 2, y + (h - SMALL) / 2, S.DIM.r, S.DIM.g, S.DIM.b, 1, UIFont.Small)
			end
		end
	end
	self:clearStencilRect()
end

---- window -------------------------------------------------------------------

local TabList = ISPanel:derive("DelNewsTabList")

function TabList:onMouseDown(x, y)
	local i = math.floor(y / ROW) + 1
	if x < self.rowWidth and self.titles[i] and i ~= self.parent.selected then
		self.parent.selected = i
		self.parent:showTab(true)
	end
	return true
end

function TabList:onMouseWheel(delta)
	self:setYScroll(self:getYScroll() - delta * ROW)
	return true
end

function TabList:render()
	local scroll = -self:getYScroll()
	local first = math.floor(scroll / ROW) + 1
	local last = math.min(#self.titles, math.ceil((scroll + self.height) / ROW))
	local hover = self:isMouseOver() and self:getMouseX() < self.rowWidth and math.floor(self:getMouseY() / ROW) + 1
	local w, h = self.rowWidth, ROW - 4
	self:setStencilRect(0, 0, w, self.height)
	for i = first, last do
		local y = (i - 1) * ROW
		local active = i == self.parent.selected
		if active then
			S.plate(self, "primary", 0, y, w, h)
		elseif hover == i then
			S.plate(self, "normal", 0, y, w, h, 1.15)
		end
		local c = active and S.DARK or S.TEXT
		self:drawText(self.labels[i], PAD, y + (h - SMALL) / 2, c.r, c.g, c.b, 1, UIFont.Small)
	end
	self:clearStencilRect()
end

DelNewsPanel = ISPanel:derive("DelNewsPanel")

local function addPane(parent, class)
	local pane = class:new(0, 0, 100, 100)
	pane:initialise()
	pane:noBackground()
	parent:addChild(pane)
	pane:addScrollBars()
	-- layout() sizes both bars explicitly, so don't apply resize deltas twice.
	pane.vscroll:setAnchorsTBLR(true, false, true, false)
	return pane
end

function DelNewsPanel:createChildren()
	self.tabs = addPane(self, TabList)
	self.tabs.titles = {}
	self.text = addPane(self, DelNewsRichText)
	self.text.autosetheight = false
	self.text.clip = true
	self.text.defaultFont = UIFont.Small
	self.text:setMargins(PAD, PAD, PAD + self.text.vscroll.width, PAD)

	local title = getText("IGUI_DelNews_Close")
	local w = math.max(130, tm:MeasureStringX(UIFont.Small, title) + 32)
	self.closeButton = ISButton:new(0, 0, w, math.max(32, SMALL + 12), title, self, DelNewsPanel.onClose)
	self.closeButton:initialise()
	S.button(self.closeButton, "normal")
	self:addChild(self.closeButton)
	self:layout()
end

function DelNewsPanel:onClose()
	self:setVisible(false)
end

function DelNewsPanel:rebuildTabs()
	local titles = {}
	local old = self.tabs.titles[self.selected]
	local match
	for i, tab in ipairs(DelNewsClient.doc and DelNewsClient.doc.tabs or {}) do
		local title = tab.title
		if not title or string.match(title, "^%s*$") then title = tostring(i) end
		titles[i] = title
		if title == old and (not match or i == self.selected) then match = i end
	end
	self.tabs.titles = titles
	self.selected = match or (titles[self.selected] and self.selected or 1)
	self:layout()
	return old ~= titles[self.selected]
end

local function placePane(pane, x, y, w, h)
	pane:setX(x + FRAME)
	pane:setY(y + FRAME)
	pane:setWidth(w - FRAME * 2)
	pane:setHeight(h - FRAME * 2)
	pane.vscroll:setX(pane.width - pane.vscroll.width)
	pane.vscroll:setHeight(pane.height)
end

function DelNewsPanel:layout()
	local top = HEADER + PAD * 2
	local bottom = self.height - PAD - self.closeButton.height
	self.closeButton:setX(self.width - self.closeButton.width - PAD)
	self.closeButton:setY(bottom)
	self.bodyH = bottom - PAD - top
	self.sideW = math.min(math.floor(self.width * 0.31), math.max(180, SMALL * 11))
	local mid = self.sideW + PAD * 2
	placePane(self.tabs, PAD, top, self.sideW, self.bodyH)
	placePane(self.text, mid, top, self.width - mid - PAD, self.bodyH)

	local list = self.tabs
	local scroll = list:getYScroll()
	list:setScrollHeight(#list.titles * ROW)
	list:setYScroll(scroll)
	list.rowWidth = list.width
	if list:getScrollHeight() > list.height then list.rowWidth = list.width - list.vscroll.width end
	list.labels = {}
	for i, title in ipairs(list.titles) do list.labels[i] = fit(title, list.rowWidth - PAD * 2) end
end

function DelNewsPanel:prerender()
	ISPanel.prerender(self)
	local w = self.width - PAD * 2
	local top = HEADER + PAD * 2
	S.panel(self, PAD, PAD, w, HEADER, 0.7)
	S.panel(self, PAD, top, self.sideW, self.bodyH)
	S.panel(self, self.sideW + PAD * 2, top, w - self.sideW - PAD, self.bodyH)
	self:drawRect(PAD, PAD, 4, HEADER, 1, S.ACCENT.r, S.ACCENT.g, S.ACCENT.b)
	local x, right = PAD + 14, PAD + w - 12
	local title = getText("IGUI_DelNews_Button")
	self:drawText(title, x, PAD + 6, S.TEXT.r, S.TEXT.g, S.TEXT.b, 1, UIFont.Medium)
	local after = x + tm:MeasureStringX(UIFont.Medium, title) + PAD
	if self.isNew then
		local badge = getText("IGUI_DelNews_New")
		self:drawText(badge, after, PAD + 6 + MEDIUM - SMALL, S.ACCENT.r, S.ACCENT.g, S.ACCENT.b, 1, UIFont.Small)
		after = after + tm:MeasureStringX(UIFont.Small, badge) + PAD
	end
	local hint = fit(getText("IGUI_DelNews_Hint"), right - after)
	self:drawTextRight(hint, right, PAD + 6, S.DIM.r, S.DIM.g, S.DIM.b, 1, UIFont.Small)
	self:drawText(self.caption or "", x, PAD + 8 + MEDIUM, S.DIM.r, S.DIM.g, S.DIM.b, 1, UIFont.Small)
end

function DelNewsPanel:showTab(resetScroll)
	local doc = DelNewsClient.doc
	local tab = doc and doc.tabs and doc.tabs[self.selected]
	local pane = self.text
	local scroll = pane:getYScroll()
	self.caption = fit(self.tabs.titles[self.selected] or "", self.width - PAD * 2 - 26)
	pane:setText(pane:buildText(tab and tab.lines))
	-- Bad markup must not take the whole window down.
	if not pcall(function() pane:paginate() end) then
		pane:setText(getText("IGUI_DelNews_BadMarkup"))
		pane:paginate()
	end
	pane:setYScroll(resetScroll and 0 or scroll)
end

function DelNewsPanel:resizeToScreen()
	local sh, sw = getCore():getScreenHeight(), getCore():getScreenWidth()
	local w, h = math.min(1070, sw - 40), math.min(660, sh - 40)
	self:setWidth(w)
	self:setHeight(h)
	self:setX(math.floor((sw - w) / 2))
	self:setY(math.floor((sh - h) / 2))
	self:layout()
end

function DelNewsPanel:new()
	local o = ISPanel:new(0, 0, 600, 500)
	setmetatable(o, self)
	self.__index = self
	o.backgroundColor = { r = 0.07, g = 0.065, b = 0.06, a = 0.94 }
	o.borderColor = { r = S.RIM.r, g = S.RIM.g, b = S.RIM.b, a = 1 }
	o.moveWithMouse = true
	o.selected = 1
	return o
end

---- button -------------------------------------------------------------------

-- Round envelope icon. By default right under the vanilla left sidebar
-- (ISEquippedItem); players can drag it anywhere (it can end up behind the
-- chat on some layouts), right click puts it back.
-- Not a child of the sidebar: vanilla rebuilds it (resolution, sidebar size
-- option, respawn) and its shrinkWrap() would pick our button up as its own.
-- Always on top: an ordinary element sits under the chat window as soon as the
-- chat is brought to front, and every click then goes to the chat instead.
DelNewsButton = ISButton:derive("DelNewsButton")

local SIDEBAR_GAP = 15   -- vanilla UI_BORDER_SPACING + 5 between sidebar icons
local DRAG_THRESHOLD = 6
local POS_FILE = "DelNews_button.txt"   -- client Zomboid/Lua, per player machine

local customPos = nil    -- { x, y } once dragged, nil = follow the sidebar

local function loadPos()
	local r = getFileReader(POS_FILE, false)
	if not r then return end
	local line = r:readLine()
	r:close()
	local x, y = string.match(line or "", "^(%-?%d+),(%-?%d+)$")
	if x then customPos = { x = tonumber(x), y = tonumber(y) } end
end

local function savePos()
	local w = getFileWriter(POS_FILE, true, false)
	if not w then return end
	if customPos then
		w:write(string.format("%d,%d", customPos.x, customPos.y))
	else
		w:write("auto")
	end
	w:close()
end

local function clampToScreen(x, y, size)
	x = math.max(0, math.min(x, getCore():getScreenWidth() - size))
	y = math.max(0, math.min(y, getCore():getScreenHeight() - size))
	return math.floor(x), math.floor(y)
end

function DelNewsButton:prerender()
	local doc = DelNewsClient.doc
	local tex = self.texNormal
	if doc and doc.unread and math.floor(getTimestampMs() / 500) % 2 == 0 then
		tex = self.texUnread
	end
	local a = (self:isMouseOver() or self.dragging) and 1 or 0.85
	self:drawTextureScaled(tex, 0, 0, self.width, self.height, a, 1, 1, 1)
end

function DelNewsButton:render()
end

function DelNewsButton:onMouseDown(x, y)
	self.dragStart = { mx = getMouseX(), my = getMouseY(), x = self:getAbsoluteX(), y = self:getAbsoluteY() }
	self.dragging = false
	return ISButton.onMouseDown(self, x, y)
end

local function dragMove(self)
	local s = self.dragStart
	if not s or not self.pressed then return end
	local dx, dy = getMouseX() - s.mx, getMouseY() - s.my
	if not self.dragging and math.abs(dx) + math.abs(dy) >= DRAG_THRESHOLD then
		self.dragging = true
	end
	if self.dragging then
		local x, y = clampToScreen(s.x + dx, s.y + dy, self.width)
		customPos = { x = x, y = y }
		self:setX(x)
		self:setY(y)
	end
end

function DelNewsButton:onMouseMove(dx, dy)
	ISButton.onMouseMove(self, dx, dy)
	dragMove(self)
end

-- A fast drag leaves the button's rectangle; keep following the mouse.
function DelNewsButton:onMouseMoveOutside(dx, dy)
	ISButton.onMouseMoveOutside(self, dx, dy)
	dragMove(self)
end

local function endDrag(self)
	local dragged = self.dragging
	self.dragStart = nil
	self.dragging = false
	if dragged then savePos() end
	return dragged
end

function DelNewsButton:onMouseUp(x, y)
	if endDrag(self) then
		self.pressed = false   -- a drag is not a click
		return
	end
	ISButton.onMouseUp(self, x, y)
end

function DelNewsButton:onMouseUpOutside(x, y)
	endDrag(self)
	ISButton.onMouseUpOutside(self, x, y)
end

function DelNewsButton:onRightMouseUp(x, y)
	customPos = nil
	savePos()
	return true
end

local function placeButton()
	local b = UI.button
	if not b or b.dragging then return end
	local bar = ISEquippedItem and ISEquippedItem.instance
	-- Vanilla icons are TEXTURE_WIDTH wide and 0.75 of that high.
	local size = 36
	if bar and bar:getWidth() >= 16 then size = math.floor(bar:getWidth() * 0.75) end
	if b.width ~= size then b:setWidth(size); b:setHeight(size) end

	local x, y
	if customPos then
		x, y = clampToScreen(customPos.x, customPos.y, size)
	elseif bar and bar:getIsVisible() then
		x = bar:getAbsoluteX() + (bar:getWidth() - size) / 2
		y = bar:getAbsoluteY() + bar:getHeight() + SIDEBAR_GAP
	else
		if b:getIsVisible() then b:setVisible(false) end
		return
	end
	b:setX(x)
	b:setY(y)
	if not b:getIsVisible() then b:setVisible(true) end
end

local function ensureUI()
	if not UI.panel then
		UI.panel = DelNewsPanel:new()
		UI.panel:initialise()
		UI.panel:addToUIManager()
		UI.panel:setVisible(false)
		UI.panel:resizeToScreen()
	end
	if not UI.button then
		loadPos()
		UI.button = DelNewsButton:new(0, 0, 36, 36, "", nil, function() UI.toggle() end)
		UI.button.texNormal = getTexture("media/ui/DelNews_Btn.png")
		UI.button.texUnread = getTexture("media/ui/DelNews_BtnNew.png")
		UI.button:initialise()
		UI.button:setDisplayBackground(false)
		UI.button:setTooltip(getText("IGUI_DelNews_ButtonTip"))
		UI.button:addToUIManager()
		UI.button:setAlwaysOnTop(true)   -- needs the java object, so after addToUIManager
		placeButton()
	end
end

function UI.open()
	ensureUI()
	UI.panel:resizeToScreen()
	UI.panel:setVisible(true)
	UI.panel:bringToTop()
	UI.panel.isNew = DelNewsClient.doc and DelNewsClient.doc.unread
	UI.panel:showTab(true)
	DelNewsClient.markRead()
end

function UI.toggle()
	ensureUI()
	if UI.panel:getIsVisible() then
		UI.panel:setVisible(false)
	else
		UI.open()
	end
end

---- hooks called by DelNews_Client -------------------------------------------

function UI.onDocChanged(autoOpen)
	ensureUI()
	local changedTab = UI.panel:rebuildTabs()
	if UI.panel:getIsVisible() then
		UI.panel.isNew = DelNewsClient.doc and DelNewsClient.doc.unread
		UI.panel:showTab(changedTab)
		DelNewsClient.markRead()
	elseif autoOpen then
		UI.open()
	end
end

function UI.onImageChanged(name)
	local pane = UI.panel and UI.panel.text
	local pic = pane and pane.serverPics and pane.serverPics[name]
	if not pic then return end
	updatePicture(pic)
	if isPortrait(pic.tex) == (pic.portrait == true) then return end
	-- The block changes shape: lay the tab out again, keeping the scroll.
	local scroll = pane:getYScroll()
	if pcall(function() pane:paginate() end) then pane:setYScroll(scroll) end
end

Events.OnPreUIDraw.Add(placeButton)

Events.OnResolutionChange.Add(function()
	placeButton()
	if UI.panel then
		UI.panel:resizeToScreen()
		if UI.panel:getIsVisible() then UI.panel:showTab(false) end
	end
end)
