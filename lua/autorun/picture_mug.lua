AddCSLuaFile()

-- Picture mug: a mug with any picture on it. This file has what entities/sent_mug.lua and weapons/weapon_mug.lua share.
--
-- Spawn it from the entities menu and choose a picture, only from places which are on the gurl whitelist.
-- Use puts the mug in the hand, walk + use picks it up like a prop.
-- It is full of water, which can be drunk or poured out, and filled again in water, at a bucket or with the ladle.
--
-- Drinking is based on the Coffee Cup SWEP and uses its view model and sounds:
-- Zeni (Coding), Yagira & EgrOnWire (Model), TW1STaL1CKY (Animations), Divanios (Other help)

picture_mug = picture_mug or {}
local mug = picture_mug

mug.MODEL = "models/props_junk/garbage_coffeemug001a.mdl"
mug.EXAMPLE = "https://raw.githubusercontent.com/Metastruct/incubator/master/materials/sent_mug/nicaragua.png"
mug.EXAMPLE_TEXT = "nicaragua"
mug.MAX = 10 -- on the whole server, also in hands
mug.MAX_PLAYER = 3
mug.MAX_URL = 400
mug.COOLDOWN = 4 -- between changes, everybody downloads the picture
mug.MAX_TEXT = 32
mug.OWNER_ONLY = "Only the owner can change the picture"

-- The inside of the mug, it is round with the handle towards +y
mug.CENTER_Y = -0.895
mug.RADIUS = 1.95
mug.BOTTOM, mug.TOP, mug.RIM = -2.2, 1.9, 2.55 -- top is the surface when full

local classes = {"sent_mug", "weapon_mug"}

function mug.IsMug(ent)
	return IsValid(ent) and (ent:GetClass() == "sent_mug" or ent:GetClass() == "weapon_mug")
end

function mug.SetupDataTables(ent)
	ent:NetworkVar("Int", 0, "MugSlot") -- 1 to mug.MAX, 0 before it has one
	ent:NetworkVar("Float", 0, "Water") -- 0 to 1
	ent:NetworkVar("String", 0, "PictureURL")
	ent:NetworkVar("String", 1, "PictureText")
end

-- Returns if the picture is allowed and why not
function mug.CheckURL(url)
	if url == "" then return true end
	if #url > mug.MAX_URL then return false, "too long" end
	if not url:find("^https?://[^%s%c\"<>\\]+$") then return false, "not a web address" end
	if not (gurl and gurl.check_url) then return false, "gurl is missing" end

	return gurl.check_url(url)
end

function mug.CleanText(text)
	-- utf8 functions are slow with a long text
	text = utf8.force(text:sub(1, mug.MAX_TEXT * 4)):gsub("%c", " "):Trim()

	return utf8.len(text) > mug.MAX_TEXT and utf8.sub(text, 1, mug.MAX_TEXT) or text
end

-- Walk + use would also try to sit on it
hook.Add("CheckValidSit", "picture_mug", function(_, tr)
	if mug.IsMug(tr.Entity) then return false end
end)

-- How full the mug is when the surface is at z in the middle and rises by slope towards the lower side.
-- The mug is cut into strips along the tilt.
local STRIPS = 16
local strip_x, strip_weight, strips_total = {}, {}, 0

for i = 1, STRIPS do
	local x = (i - 0.5) / STRIPS * 2 - 1
	strip_x[i], strip_weight[i] = x * mug.RADIUS, math.sqrt(1 - x * x)
	strips_total = strips_total + strip_weight[i]
end

local function GetVolume(z, slope)
	local sum = 0

	for i = 1, STRIPS do
		sum = sum + strip_weight[i] * (math.Clamp(z + slope * strip_x[i], mug.BOTTOM, mug.RIM) - mug.BOTTOM)
	end

	return sum / strips_total / (mug.TOP - mug.BOTTOM)
end

-- How much stays in when the mug is tilted, up is the z of its up direction
function mug.GetHeldWater(up)
	if up < 0.05 then return 0 end
	local slope = math.sqrt(math.max(1 - up * up, 0)) / up

	return math.min(GetVolume(mug.RIM - mug.RADIUS * slope, slope), 1)
end

-- The other way around than GetVolume
function mug.GetSurface(level, slope)
	local low, high = mug.BOTTOM - mug.RADIUS * slope, mug.RIM + mug.RADIUS * slope

	for _ = 1, 12 do
		local z = (low + high) / 2

		if GetVolume(z, slope) < level then
			low = z
		else
			high = z
		end
	end

	return low
end

if SERVER then
	util.AddNetworkString("picture_mug")

	local function FindSlot(ignore)
		local used = {}

		for _, class in ipairs(classes) do
			for _, ent in ipairs(ents.FindByClass(class)) do
				if ent ~= ignore and not ent.mug_gone then
					used[ent:GetMugSlot()] = true
				end
			end
		end

		for i = 1, mug.MAX do
			if not used[i] then return i end
		end
	end

	-- Can the player have one more, and why not
	function mug.CanSpawn(ply)
		if not FindSlot() then return false, "There are already " .. mug.MAX .. " mugs" end
		local count = 0

		for _, class in ipairs(classes) do
			for _, ent in ipairs(ents.FindByClass(class)) do
				if ent.mug_owner == ply and not ent.mug_gone then
					count = count + 1
				end
			end
		end

		if count >= mug.MAX_PLAYER then return false, "You already have " .. count .. " mugs" end

		return true
	end

	-- Every mug has its own slot, this is what limits how many there can be
	function mug.Claim(ent)
		timer.Simple(0, function()
			if not IsValid(ent) or ent:GetMugSlot() > 0 then return end
			local slot = FindSlot(ent)

			if slot then
				ent:SetMugSlot(slot)
			else
				ent:Remove()
			end
		end)
	end

	function mug.Reset(ent)
		ent:SetWater(1)
		ent:SetPictureURL(mug.EXAMPLE)
		ent:SetPictureText(mug.EXAMPLE_TEXT)
	end

	-- The same mug as another entity
	function mug.Transfer(from, to)
		to:SetMugSlot(from:GetMugSlot())
		to:SetWater(from:GetWater())
		to:SetPictureURL(from:GetPictureURL())
		to:SetPictureText(from:GetPictureText())
		to.mug_owner = from.mug_owner
		from.mug_gone = true
		undo.ReplaceEntity(from, to)
		cleanup.ReplaceEntity(from, to)
	end

	function mug.CanEdit(ent, ply)
		if ent:IsWeapon() then return ent:GetOwner() == ply end

		return ent.mug_owner == ply or ply:IsAdmin()
	end

	-- Asks for the picture, or with new ones uses the last one right away
	function mug.AskPicture(ent, ply, new)
		net.Start("picture_mug")
		net.WriteUInt(ent:EntIndex(), 16)
		net.WriteBool(new or false)
		net.Send(ply)
	end

	net.Receive("picture_mug", function(bits, ply)
		if bits > (mug.MAX_URL + mug.MAX_TEXT * 4 + 16) * 8 then return end
		local ent, url, text = net.ReadEntity(), net.ReadString(), net.ReadString()
		if not mug.IsMug(ent) then return end
		if (ply.next_mug_picture or 0) > CurTime() then ply:ChatPrint("Wait a moment before changing the picture again") return end
		ply.next_mug_picture = CurTime() + mug.COOLDOWN

		if not mug.CanEdit(ent, ply) then ply:ChatPrint(mug.OWNER_ONLY) return end
		local ok, reason = mug.CheckURL(url)
		if not ok then ply:ChatPrint("That picture can't be used: " .. tostring(reason)) return end
		ent:SetPictureURL(url)
		ent:SetPictureText(mug.CleanText(text))

		-- it is theirs now
		if ent:IsWeapon() then
			ent.mug_owner = ply
		end
	end)

	local buckets = {
		["models/props_junk/metalbucket01a.mdl"] = true,
		["models/props_junk/metalbucket02a.mdl"] = true
	}

	function mug.IsBucket(ent)
		return IsValid(ent) and buckets[ent:GetModel()] or false
	end

	function mug.IsNearBucket(pos)
		for _, ent in ipairs(ents.FindInSphere(pos, 14)) do
			if mug.IsBucket(ent) and ent:WorldSpaceCenter():DistToSqr(pos) < 14 * 14 then return true end
		end

		return false
	end

	return
end

local show_pictures = CreateClientConVar("picture_mug_pictures", "1", true, false, "Download and show the pictures on mugs", 0, 1)

properties.Add("picture_mug", {
	MenuLabel = "Change picture",
	Order = 1,
	MenuIcon = "icon16/picture_edit.png",
	Filter = function(_, ent) return IsValid(ent) and ent:GetClass() == "sent_mug" end,
	Action = function(_, ent) mug.OpenMenu(ent) end
})

local next_send = 0

-- The newest one waits if the last one was a moment ago
local function SendPicture(ent, url, text)
	timer.Create("picture_mug_send", math.max(next_send - RealTime(), 0), 1, function()
		if not IsValid(ent) then return end
		next_send = RealTime() + mug.COOLDOWN + 0.5
		net.Start("picture_mug")
		net.WriteEntity(ent)
		net.WriteString(url)
		net.WriteString(text)
		net.SendToServer()
	end)
end

net.Receive("picture_mug", function()
	local index, new = net.ReadUInt(16), net.ReadBool()

	-- the message can be here before the mug
	timer.Create("picture_mug_ask", 0.1, 30, function()
		local ent = Entity(index)
		if not mug.IsMug(ent) then return end
		timer.Remove("picture_mug_ask")
		local url = cookie.GetString("picture_mug_url")

		if new and url and mug.CheckURL(url) then
			SendPicture(ent, url, cookie.GetString("picture_mug_text", ""))
		else
			mug.OpenMenu(ent)
		end
	end)
end)

-- Fits the picture and the text on one side of the mug
local SIZE = 512
local LABEL_ANGLE, LABEL_RADIUS = math.rad(130), 2.37
local LABEL_WIDTH, LABEL_HEIGHT = LABEL_ANGLE * LABEL_RADIUS, 4.6
local fonts = {}

for i, size in ipairs({110, 80, 58, 42, 30, 20}) do
	fonts[i] = "picture_mug_" .. size
	surface.CreateFont(fonts[i], {font = "Roboto", size = size, weight = 900, extended = true})
end

local function DrawLabel(material, w, h, text)
	if material then
		-- the label is not as wide as the texture
		local aspect = w / h * LABEL_HEIGHT / LABEL_WIDTH
		local width, height = SIZE * 0.96, SIZE * 0.92

		if aspect > width / height then
			height = width / aspect
		else
			width = height * aspect
		end

		surface.SetMaterial(material)
		surface.SetDrawColor(255, 255, 255)
		surface.DrawTexturedRect((SIZE - width) / 2, (SIZE - height) / 2, width, height)
	end

	if text == "" then return end
	local font

	for _, name in ipairs(fonts) do
		font = name
		surface.SetFont(font)
		if surface.GetTextSize(text) < SIZE * 0.95 then break end
	end

	draw.SimpleTextOutlined(text, font, SIZE / 2, SIZE * 0.83, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 5, color_black)
end

-- Returns a function which returns the size and material when it has loaded, false while loading and nil if it failed
local function LoadPicture(url)
	if url == "" or not show_pictures:GetBool() or not surface.URLImage or not mug.CheckURL(url) then return end
	-- it remembers failures until the player leaves, try again
	local key = urlimage and urlimage.cache and urlimage.FixupURL and urlimage.FixupURL(url)
	local cached = key and urlimage.cache[key]

	if cached and cached.error and not cached.processing then
		urlimage.cache[key] = nil
	end

	return surface.URLImage(url, "smooth")
end

local pictures = {} -- by slot
local queue = {}

local function BakePicture(picture)
	local w, h, material

	if picture.load then
		w, h, material = picture.load()
		if w == false then return end
	end

	queue[picture] = nil
	render.PushRenderTarget(picture.texture, 0, 0, SIZE, SIZE)
	render.OverrideAlphaWriteEnable(true, true)
	render.Clear(255, 255, 255, 0)
	render.OverrideBlend(true, BLEND_SRC_ALPHA, BLEND_ONE_MINUS_SRC_ALPHA, BLENDFUNC_ADD, BLEND_ONE, BLEND_ONE_MINUS_SRC_ALPHA, BLENDFUNC_ADD)
	cam.Start2D()
	local ok, err = pcall(DrawLabel, w and material, w, h, picture.text)
	cam.End2D()
	render.OverrideBlend(false)
	render.OverrideAlphaWriteEnable(false)
	render.PopRenderTarget()
	picture.ready = true
	if not ok then ErrorNoHalt("[Picture mug] ", err, "\n") end
end

local next_bake = 0

hook.Add("PreRender", "picture_mug", function()
	if next(queue) == nil or next_bake > RealTime() then return end
	next_bake = RealTime() + 0.1

	for picture in pairs(queue) do
		BakePicture(picture)
	end
end)

local function ReloadPictures()
	for _, picture in pairs(pictures) do
		picture.url = nil
	end
end

hook.Add("OnScreenSizeChanged", "picture_mug", ReloadPictures) -- render targets are lost
cvars.AddChangeCallback("picture_mug_pictures", ReloadPictures, "picture_mug")

local function GetPicture(ent)
	local slot = ent:GetMugSlot()
	if slot < 1 or slot > mug.MAX then return end
	local picture = pictures[slot]

	if not picture then
		local texture = GetRenderTargetEx("picture_mug_" .. slot, SIZE, SIZE, RT_SIZE_LITERAL, MATERIAL_RT_DEPTH_NONE, 0, 0, IMAGE_FORMAT_RGBA8888)

		picture = {
			texture = texture,
			material = CreateMaterial("picture_mug_" .. slot, "UnlitGeneric", {
				["$basetexture"] = texture:GetName(),
				["$translucent"] = "1",
				["$nocull"] = "1"
			})
		}

		pictures[slot] = picture
	end

	local url, text = ent:GetPictureURL(), ent:GetPictureText()

	if picture.url ~= url or picture.text ~= text then
		if picture.url ~= url then
			picture.ready = false
			picture.load = LoadPicture(url)
		end

		picture.url, picture.text = url, text
		queue[picture] = true
	end

	return picture.ready and picture
end

-- One for both sides, the picture is towards +x and -x
local labels

local function BuildLabels()
	labels = {}

	for side = 1, 2 do
		local vertices = {}
		local steps = 16

		local function Add(i, bottom)
			local u = i / steps
			local a = (side - 1) * math.pi + (u - 0.5) * LABEL_ANGLE
			local normal = Vector(math.cos(a), math.sin(a), 0)

			vertices[#vertices + 1] = {
				pos = Vector(normal.x * LABEL_RADIUS, mug.CENTER_Y + normal.y * LABEL_RADIUS, (0.5 - bottom) * LABEL_HEIGHT),
				normal = normal,
				u = u,
				v = bottom
			}
		end

		for i = 0, steps - 1 do
			Add(i, 0)
			Add(i, 1)
			Add(i + 1, 1)
			Add(i, 0)
			Add(i + 1, 1)
			Add(i + 1, 0)
		end

		labels[side] = Mesh()
		labels[side]:BuildFromTriangles(vertices)
	end
end

local white = CreateMaterial("picture_mug_white", "VertexLitGeneric", {
	["$basetexture"] = "models/debug/debugwhite",
	["$model"] = "1"
})

local water_material = CreateMaterial("picture_mug_water", "UnlitGeneric", {
	["$basetexture"] = "vgui/white",
	["$translucent"] = "1",
	["$vertexcolor"] = "1",
	["$vertexalpha"] = "1",
	["$nocull"] = "1"
})

local LABEL_DISTANCE, WATER_DISTANCE = 2000 * 2000, 500 * 500
mug.DRAW_DISTANCE = LABEL_DISTANCE
local tmpvec, tmpnormal = Vector(), Vector()

-- The model without the picture
function mug.DrawMug(ent, flags)
	render.MaterialOverride(white)
	ent:DrawModel(flags)
	render.MaterialOverride()
end

local function DrawWater(matrix, level, light)
	-- which way is up in the mug, the surface stays level when the mug does not
	local up_x, up_y = matrix:GetField(3, 1), matrix:GetField(3, 2)
	local up_z = math.max(matrix:GetField(3, 3), 0.1)
	local slope_x, slope_y = -up_x / up_z, -up_y / up_z
	local z = mug.GetSurface(level, math.sqrt(slope_x * slope_x + slope_y * slope_y))
	local shade = math.max(light.x, light.y, light.z)
	local r, g, b = 190 * shade, 220 * shade, 235 * shade
	local radius, center_y, bottom, rim = mug.RADIUS, mug.CENTER_Y, mug.BOTTOM + 0.05, mug.RIM - 0.05
	local segments = 20

	render.SetMaterial(water_material)
	mesh.Begin(MATERIAL_TRIANGLES, segments)

	for i = 0, segments - 1 do
		tmpvec:SetUnpacked(0, center_y, math.Clamp(z, bottom, rim))
		mesh.Position(tmpvec)
		mesh.Color(110 * shade, 150 * shade, 175 * shade, 150)
		mesh.AdvanceVertex()

		for j = i, i + 1 do
			local a = j / segments * math.pi * 2
			local x, y = math.cos(a) * radius, math.sin(a) * radius
			tmpvec:SetUnpacked(x, center_y + y, math.Clamp(z + slope_x * x + slope_y * y, bottom, rim))
			mesh.Position(tmpvec)
			mesh.Color(r, g, b, 180)
			mesh.AdvanceVertex()
		end
	end

	mesh.End()
end

-- Light is linear and colors are not
local function ToShade(light)
	return math.Clamp(light, 0.03, 1) ^ (1 / 2.2)
end

-- The picture and the water. The matrix is where the mug is drawn.
function mug.DrawContents(ent, matrix)
	local center = matrix:GetTranslation()
	local distance = center:DistToSqr(EyePos())
	if distance > LABEL_DISTANCE then return end
	local now = RealTime()

	if (ent.next_mug_light or 0) < now then
		ent.next_mug_light = now + 0.2
		tmpnormal:SetUnpacked(matrix:GetField(1, 1), matrix:GetField(2, 1), matrix:GetField(3, 1))
		tmpnormal:Normalize()
		ent.mug_light = ent.mug_light or {}
		local ambient = render.GetLightColor(center)

		for side = 1, 2 do
			local light = render.ComputeLighting(center, tmpnormal)
			light:Add(ambient)
			light:SetUnpacked(ToShade(light.x), ToShade(light.y), ToShade(light.z))
			ent.mug_light[side] = light
			tmpnormal:Mul(-1)
		end
	end

	cam.PushModelMatrix(matrix, true)

	if distance < WATER_DISTANCE and ent:GetWater() > 0.01 then
		DrawWater(matrix, ent:GetWater(), ent.mug_light[1])
	end

	local picture = GetPicture(ent)

	if picture then
		if not labels then BuildLabels() end

		for side = 1, 2 do
			picture.material:SetVector("$color", ent.mug_light[side])
			render.SetMaterial(picture.material)
			labels[side]:Draw()
		end
	end

	cam.PopModelMatrix()
end

local emitter
local GRAVITY = 600
local trace = {}
local trace_input = {mask = bit.bor(MASK_SOLID, MASK_WATER), output = trace, start = Vector(), endpos = Vector()}
local tmpgravity = Vector(0, 0, -GRAVITY)

local function AddDrop(pos, time, size, alpha)
	local drop = emitter:Add("effects/splash2", pos)
	if not drop then return end
	drop:SetVelocity(tmpvec)
	drop:SetGravity(tmpgravity)
	drop:SetDieTime(time)
	drop:SetStartAlpha(alpha)
	drop:SetEndAlpha(alpha * 0.6)
	drop:SetStartSize(size)
	drop:SetEndSize(size * 1.5)
	drop:SetColor(200, 225, 240)
end

-- Water falls from the lowest part of the rim
function mug.PourEffect(ent)
	local now = RealTime()
	if (ent.next_mug_drop or 0) > now then return end
	ent.next_mug_drop = now + 0.02
	local matrix = ent:GetWorldTransformMatrix()
	local x, y = -matrix:GetField(3, 1), -matrix:GetField(3, 2)
	local length = math.max(math.sqrt(x * x + y * y), 0.01)
	tmpvec:SetUnpacked(x / length * mug.RADIUS, mug.CENTER_Y + y / length * mug.RADIUS, mug.RIM)
	local lip = matrix * tmpvec
	if lip:DistToSqr(EyePos()) > WATER_DISTANCE then return end

	if not IsValid(emitter) then
		emitter = ParticleEmitter(lip)
	end

	emitter:SetPos(lip)
	trace_input.start:Set(lip)
	trace_input.endpos:Set(lip)
	trace_input.endpos.z = lip.z - 500
	trace_input.filter = ent
	util.TraceLine(trace_input)
	local height = math.max(lip.z - trace.HitPos.z, 1)

	for _ = 1, 3 do
		tmpvec:SetUnpacked(math.Rand(-4, 4), math.Rand(-4, 4), math.Rand(-20, 0))
		AddDrop(lip, math.sqrt(2 * height / GRAVITY), math.Rand(0.5, 0.9), 255)
	end

	if trace.Hit and height > 3 then
		tmpvec:SetUnpacked(math.Rand(-25, 25), math.Rand(-25, 25), math.Rand(15, 40))
		AddDrop(trace.HitPos, 0.25, math.Rand(0.4, 0.8), 130)
	end
end

function mug.OpenMenu(ent)
	if IsValid(mug.menu) then mug.menu:Remove() end
	local frame = vgui.Create("DFrame")
	mug.menu = frame
	frame:SetSize(420, 470)
	frame:Center()
	frame:SetTitle("Picture mug")
	frame:MakePopup()

	local function AddEntry(label, value)
		local text = frame:Add("DLabel")
		text:Dock(TOP)
		text:SetText(label)
		local entry = frame:Add("DTextEntry")
		entry:Dock(TOP)
		entry:DockMargin(0, 0, 0, 4)
		entry:SetUpdateOnType(true)
		entry:SetText(value)

		return entry
	end

	local url = AddEntry("Address of the picture (png or jpg)", ent:GetPictureURL())
	local text = AddEntry("Text over it", ent:GetPictureText())
	local info = frame:Add("DLabel")
	info:Dock(TOP)

	local apply = frame:Add("DButton")
	apply:Dock(BOTTOM)
	apply:DockMargin(0, 4, 0, 0)
	apply:SetTall(28)
	apply:SetText("Put it on the mug")

	local preview = frame:Add("DPanel")
	preview:Dock(FILL)
	local load, address

	local function GetURL()
		local value = url:GetText():Trim()

		return gurl and gurl.make_downloadable and gurl.make_downloadable(value) or value
	end

	local function Update()
		if not IsValid(frame) then return end
		address = GetURL()
		local ok, reason = mug.CheckURL(address)
		apply:SetEnabled(ok)
		load = ok and LoadPicture(address) or nil
		info:SetText(ok and "" or "Can't use this: " .. tostring(reason))
		preview.failed = nil
	end

	-- not for every letter
	url.OnValueChange = function() timer.Create("picture_mug_preview", 0.5, 1, Update) end

	preview.Paint = function(_, w, h)
		surface.SetDrawColor(255, 255, 255)
		surface.DrawRect(0, 0, w, h)

		if load and not preview.failed then
			local iw, ih, material = load()

			if iw then
				local scale = math.min(w / iw, h / ih)
				surface.SetMaterial(material)
				surface.DrawTexturedRect((w - iw * scale) / 2, (h - ih * scale) / 2, iw * scale, ih * scale)
			elseif iw == nil then
				preview.failed = true
				info:SetText("This is not a png or jpg picture, or it could not be downloaded")
			end
		end

		draw.SimpleTextOutlined(text:GetText(), fonts[4], w / 2, h * 0.85, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 3, color_black)
	end

	apply.DoClick = function()
		local value, words = GetURL(), mug.CleanText(text:GetText())
		if not mug.CheckURL(value) then Update() return end
		cookie.Set("picture_mug_url", value)
		cookie.Set("picture_mug_text", words)

		if IsValid(ent) then
			SendPicture(ent, value, words)
		end

		frame:Remove()
	end

	Update()
end
