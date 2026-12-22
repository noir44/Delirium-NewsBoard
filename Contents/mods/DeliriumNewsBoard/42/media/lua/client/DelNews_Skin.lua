if isServer() then return end
require "DelNews_Shared"

-- Standalone three-slice plates for the news window.
DelNews.Skin = {}
local S = DelNews.Skin

S.ACCENT = { r = 0.90, g = 0.50, b = 0.15 }
S.RIM = { r = 0.42, g = 0.33, b = 0.24 }
S.TEXT = { r = 0.95, g = 0.93, b = 0.88 }
S.DIM = { r = 0.66, g = 0.62, b = 0.56 }
S.DARK = { r = 0.12, g = 0.07, b = 0.03 }

-- Plate textures are 48 px high with 12 px ends.
local SRC_H, SRC_CAP = 48, 12
local plates = {}
for _, kind in ipairs({ "primary", "normal" }) do
	plates[kind] = {
		l = getTexture("media/textures/DelNews_Btn_" .. kind .. "_L.png"),
		m = getTexture("media/textures/DelNews_Btn_" .. kind .. "_M.png"),
		r = getTexture("media/textures/DelNews_Btn_" .. kind .. "_R.png"),
	}
end

function S.plate(ui, kind, x, y, w, h, shade, alpha)
	local p = plates[kind] or plates.normal
	shade, alpha = shade or 1, alpha or 1
	if not (p.l and p.m and p.r) then
		-- textures missing: a flat box still reads as a button
		local c = kind == "primary" and S.ACCENT or { r = 0.25, g = 0.25, b = 0.27 }
		ui:drawRect(x, y, w, h, alpha, c.r * shade, c.g * shade, c.b * shade)
		ui:drawRectBorder(x, y, w, h, alpha, S.RIM.r, S.RIM.g, S.RIM.b)
		return
	end
	local cap = math.floor(SRC_CAP * h / SRC_H + 0.5)
	if cap * 2 > w then cap = math.floor(w / 2) end
	ui:drawTextureScaled(p.l, x, y, cap, h, alpha, shade, shade, shade)
	ui:drawTextureScaled(p.m, x + cap, y, w - cap * 2, h, alpha, shade, shade, shade)
	ui:drawTextureScaled(p.r, x + w - cap, y, cap, h, alpha, shade, shade, shade)
end

function S.panel(ui, x, y, w, h, alpha)
	ui:drawRect(x, y, w, h, alpha or 0.55, 0.06, 0.055, 0.05)
	ui:drawRectBorder(x, y, w, h, 0.9, S.RIM.r, S.RIM.g, S.RIM.b)
end

-- Replaces ISButton's flat background with a plate; the title, image and
-- icon are still drawn by ISButton.render.
local function buttonPrerender(self)
	local over = self.enable and self.mouseOver and self:isMouseOver()
	local shade, alpha = 1, 1
	if not self.enable then
		shade, alpha = 0.55, 0.75
	elseif self.pressed then
		shade = 0.75
	end
	S.plate(self, self.skinKind, 0, 0, self.width, self.height, shade, alpha)
	if over and not self.pressed then
		self:drawRect(3, 3, self.width - 6, self.height - 6, 0.12, 1, 1, 1)
	end
	if self.joypadFocused then
		self:drawRectBorder(0, 0, self.width, self.height, 1, S.ACCENT.r, S.ACCENT.g, S.ACCENT.b)
	end
	self:updateTooltip()
end

function S.button(btn, kind)
	btn.skinKind = kind or "normal"
	btn.prerender = buttonPrerender
	local c = btn.skinKind == "primary" and S.DARK or S.TEXT
	btn.textColor = { r = c.r, g = c.g, b = c.b, a = 1 }
end
