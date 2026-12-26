-- sdf_demo: a window to play with the options, and a 3D2D board in the world.
-- Close the window to look around; the board stays. sdf_demo stop removes both.
local WHITE = Color(255, 255, 255)
local GREY = Color(150, 158, 170)
local BLUE = Color(40, 140, 255)
local ORANGE = Color(255, 160, 40)
local DARK = Color(20, 23, 29)
local BOARD_W, BOARD_H, BOARD_SCALE = 1000, 560, 0.1

sdffont.Create("sdffont_demo", {
	font = "Arial",
	weight = 700
})

sdffont.Create("sdffont_demo_file", {
	file = "resource/fonts/Roboto-BlackItalic.ttf",
	fallback = "Roboto Black"
})

surface.CreateFont("sdffont_demo_surface", {
	font = "Arial",
	weight = 700,
	size = 32,
	extended = true
})

local mat = Matrix()

-- A 32 px surface font scaled to size, for comparison. px, py: panel origin
local function scaled(text, size, x, y, px, py)
	local s = size / 32
	mat:Identity()
	mat:SetTranslation(Vector(px + x - px * s, py + y - py * s, 0))
	mat:SetScale(Vector(s, s, 1))
	cam.PushModelMatrix(mat, true)
	draw.SimpleText(text, "sdffont_demo_surface", 0, 0, WHITE)
	cam.PopModelMatrix()
end

local boardpos, boardang

local function placeBoard()
	local eye, yaw = EyePos(), EyeAngles().y
	local forward = Angle(0, yaw, 0):Forward()

	local tr = util.TraceLine{
		start = eye,
		endpos = eye + forward * 110,
		filter = LocalPlayer()
	}

	boardpos = tr.HitPos - forward * 2
	boardang = Angle(0, yaw - 90, 90)
end

local outline = {
	outline = 5,
	outlinecolor = BLUE
}

local glow = {
	glow = 9,
	glowcolor = Color(255, 160, 40)
}

local function board(depth, skybox, skybox3d)
	if depth or skybox or skybox3d then return end
	local t = RealTime()
	cam.Start3D2D(boardpos, boardang, BOARD_SCALE)
	surface.SetDrawColor(DARK)
	surface.DrawRect(-BOARD_W / 2, -BOARD_H / 2, BOARD_W, BOARD_H)
	surface.SetDrawColor(BLUE)
	surface.DrawRect(-BOARD_W / 2, -BOARD_H / 2, BOARD_W, 4)

	sdffont.Draw3D2D("Distance field text", "sdffont_demo", 100, 0, -265, WHITE, TEXT_ALIGN_CENTER, nil, outline)
	glow.glowcolor = HSVToColor(t * 40 % 360, 0.8, 1)
	glow.glow = 7 + math.sin(t * 3) * 3
	sdffont.Draw3D2D("Glow", "sdffont_demo", 90, -250, -150, WHITE, TEXT_ALIGN_CENTER, nil, glow)
	sdffont.Draw3D2D("Roboto file", "sdffont_demo_file", 80, 210, -145, ORANGE, TEXT_ALIGN_CENTER)

	sdffont.Draw3D2D("Hyvää yötä  Привет", "sdffont_demo", 64, 0, -50, WHITE, TEXT_ALIGN_CENTER)
	-- Same atlas at a size that changes every frame
	sdffont.Draw3D2D("Any size", "sdffont_demo", 60 + math.sin(t) * 35, 0, 70, WHITE, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)

	draw.SimpleText("surface font, 32 px, scaled up:", "sdffont_demo_surface", -480, 125, GREY)
	mat:Identity()
	mat:SetTranslation(Vector(-480, 155, 0))
	mat:SetScale(Vector(2.4, 2.4, 1))
	cam.PushModelMatrix(mat, true)
	draw.SimpleText("Walk closer", "sdffont_demo_surface", 0, 0, WHITE)
	cam.PopModelMatrix()
	sdffont.Draw3D2D("sdffont:", "sdffont_demo", 32, 40, 125, GREY)
	sdffont.Draw3D2D("Walk closer", "sdffont_demo", 76.8, 40, 155, WHITE)
	sdffont.Draw3D2D("Tiny print: put your nose on the board and this line is still sharp.", "sdffont_demo", 7, 0, 250, GREY, TEXT_ALIGN_CENTER)
	cam.End3D2D()
end

function sdffont.CloseDemo()
	hook.Remove("PostDrawTranslucentRenderables", "sdffont_demo")
	if IsValid(sdffont._demo) then sdffont._demo:Remove() end
end

local function slider(parent, name, low, high, value)
	local s = vgui.Create("DNumSlider", parent)
	s:Dock(TOP)
	s:SetText(name)
	s:SetMinMax(low, high)
	s:SetDecimals(1)
	s:SetValue(value)

	return s
end

function sdffont.OpenDemo()
	if IsValid(sdffont._demo) then sdffont._demo:Remove() end
	local f = vgui.Create("DFrame")
	sdffont._demo = f
	f:SetTitle("sdffont demo (the 3D2D board is in front of you)")
	f:SetSize(760, 620)
	f:SetPos(20, ScrH() / 2 - 310)
	f:SetSizable(true)
	f:SetMinimumSize(420, 420)
	f:MakePopup()
	-- Movement keys keep working while the window is open
	f:SetKeyboardInputEnabled(false)

	local controls = vgui.Create("DPanel", f)
	controls:Dock(BOTTOM)
	controls:SetTall(200)
	controls:DockPadding(10, 6, 10, 6)

	local entry = vgui.Create("DTextEntry", controls)
	entry:Dock(TOP)
	entry:SetValue("Hyvää! Привет")
	entry.OnGetFocus = function() f:SetKeyboardInputEnabled(true) end
	entry.OnLoseFocus = function() f:SetKeyboardInputEnabled(false) end

	local size = slider(controls, "Size", 8, 600, 110)
	local out = slider(controls, "Outline", 0, 12, 4)
	local gl = slider(controls, "Glow", 0, 12, 0)

	for _, s in ipairs{size, out, gl} do
		s:SetDark(true)
	end

	local buttons = vgui.Create("DPanel", controls)
	buttons:Dock(BOTTOM)
	buttons:SetTall(26)
	buttons:SetPaintBackground(false)
	local anim = vgui.Create("DCheckBoxLabel", buttons)
	anim:Dock(LEFT)
	anim:SetText("Animate size")
	anim:SetDark(true)
	anim:SizeToContents()
	local move = vgui.Create("DButton", buttons)
	move:Dock(RIGHT)
	move:SetWide(180)
	move:SetText("Move the board here")
	move.DoClick = placeBoard

	local view = vgui.Create("DPanel", f)
	view:Dock(FILL)
	view:DockMargin(0, 0, 0, 5)

	view.Paint = function(s, w, h)
		surface.SetDrawColor(DARK)
		surface.DrawRect(0, 0, w, h)
		local text = entry:GetValue()
		local z = size:GetValue()
		if anim:GetChecked() then z = z * (1 + math.sin(RealTime() * 1.5) * 0.6) end
		local px, py = s:LocalToScreen(0, 0)
		local half = h / 2
		-- mesh drawing is not clipped to the panel
		render.SetScissorRect(px, py, px + w, py + half, true)

		sdffont.Draw(text, "sdffont_demo", z, 14, 24, WHITE, nil, nil, {
			panel = s,
			outline = out:GetValue() > 0 and out:GetValue() or nil,
			outlinecolor = BLUE,
			glow = gl:GetValue() > 0 and gl:GetValue() or nil,
			glowcolor = ORANGE
		})

		render.SetScissorRect(px, py + half, px + w, py + h, true)
		scaled(text, z, 14, half + 24, px, py)
		render.SetScissorRect(0, 0, 0, 0, false)
		surface.SetDrawColor(60, 66, 78)
		surface.DrawRect(0, half, w, 1)
		draw.SimpleText("sdffont", "DermaDefaultBold", 8, 4, GREY)
		draw.SimpleText("surface font, 32 px, scaled", "DermaDefaultBold", 8, half + 4, GREY)
	end

	placeBoard()
	hook.Add("PostDrawTranslucentRenderables", "sdffont_demo", board)
end
