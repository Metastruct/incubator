AddCSLuaFile()

-- See autorun/photos.lua

ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Photo"
ENT.Author = "Python1320"
ENT.Spawnable = false -- comes from the camera
ENT.RenderGroup = RENDERGROUP_OPAQUE

function ENT:SetupDataTables()
	self:NetworkVar("String", 0, "File")
	self:NetworkVar("String", 1, "Author")
	self:NetworkVar("Float", 0, "Aspect")
	self:NetworkVar("Float", 1, "Size")
	self:NetworkVar("Int", 0, "Time")
	self:NetworkVar("Int", 1, "Spawner") -- account id
	-- autorun/photos.lua has already checked what is in a dupe and set it
	if SERVER then self.RestoreNetworkVars = function() end end
end

-- The account id of who it is by
function ENT:GetAccount()
	return photos.GetOwner(self:GetFile()) or self:GetSpawner()
end

-- Width and height
function ENT:GetPhotoSize()
	local size, aspect = self:GetSize(), math.max(self:GetAspect(), 0.1)
	if aspect > 1 then return size, size / aspect end

	return size * aspect, size
end

function ENT:GetPhotoBounds()
	local w, h = self:GetPhotoSize()
	local thick = photos.THICK

	return Vector(-thick, -w, -h) / 2, Vector(thick, w, h) / 2
end

-- It is thinner than the model
function ENT:TestCollision(start, delta)
	local mins, maxs = self:GetPhotoBounds()
	local pos, normal, fraction = util.IntersectRayWithOBB(start, delta, self:GetPos(), self:GetAngles(), mins, maxs)
	if not pos then return end

	return {HitPos = pos, Normal = normal, Fraction = fraction}
end

if SERVER then
	function ENT:Initialize()
		self:SetModel("models/hunter/plates/plate.mdl")
		self:DrawShadow(false)
		self:SetUseType(SIMPLE_USE)
		self:Resize(self:GetSize())
	end

	function ENT:Resize(size)
		if self:IsPlayerHolding() then return end
		self:SetSize(size)
		local mins, maxs = self:GetPhotoBounds()
		self:PhysicsInitBox(mins, maxs)
		self:SetMoveType(MOVETYPE_VPHYSICS)
		self:SetSolid(SOLID_VPHYSICS)
		self:EnableCustomCollisions(true)
		-- can be grabbed but nothing bumps into it
		self:SetCollisionGroup(COLLISION_GROUP_WORLD)
		local phys = self:GetPhysicsObject()
		if not IsValid(phys) then return end
		phys:SetMass(10)
		phys:EnableMotion(false)
	end

	-- Into the hands, returns if it worked
	function ENT:Grab(ply)
		if self:IsPlayerHolding() or not photos.CanEdit(self, ply) and not (self.CPPICanPickup and self:CPPICanPickup(ply)) then return false end
		if hook.Run("AllowPlayerPickup", ply, self) == false then return false end
		local phys = self:GetPhysicsObject()
		if not IsValid(phys) then return false end
		phys:EnableMotion(true)
		phys:Wake()
		self.grabbed = true
		ply:PickupObject(self)

		return true
	end

	-- Stays where it is let go
	function ENT:Think()
		if self.grabbed and not self:IsPlayerHolding() then
			self.grabbed = nil
			local phys = self:GetPhysicsObject()
			if IsValid(phys) then phys:EnableMotion(false) end
		end

		self:NextThink(CurTime())

		return true
	end

	function ENT:Use(ply)
		if not ply:IsPlayer() or self:Grab(ply) then return end
		net.Start("photos")
		net.WriteUInt(photos.OPEN, 3)
		net.WriteEntity(self)
		net.Send(ply)
	end

	return
end

function ENT:Initialize()
	self:EnableCustomCollisions(true)
	self:DrawShadow(false)
end

function ENT:Think()
	local w, h = self:GetPhotoSize()

	if self.bounds_w ~= w or self.bounds_h ~= h then
		self.bounds_w, self.bounds_h = w, h
		self:SetRenderBounds(self:GetPhotoBounds())
		self.matrix = Matrix()
		self.matrix:SetScale(Vector(1, w, h))
	end

	self:SetNextClientThink(CurTime() + 0.5)

	return true
end

-- A picture on the front and the buttons on the back, 1 unit wide and high
local front, back

local function MakeSide(x)
	local mesh = Mesh()
	local corners = {{-1, 1}, {1, 1}, {1, -1}, {-1, 1}, {1, -1}, {-1, -1}}
	local vertices = {}

	-- seen from the side it faces, left to right and down
	for i, corner in ipairs(corners) do
		vertices[i] = {
			pos = Vector(x * photos.THICK / 2, corner[1] * x * 0.5, corner[2] * 0.5),
			normal = Vector(x, 0, 0),
			u = (corner[1] + 1) / 2,
			v = (1 - corner[2]) / 2,
			userdata = {0, x, 0, 1},
			color = color_white
		}
	end

	mesh:BuildFromTriangles(vertices)

	return mesh
end

function ENT:GetRenderMesh()
	return self.render_mesh
end

local render_mesh = {}
local TEXT_DISTANCE = 220
local light, gray = Color(225, 225, 230), Color(150, 150, 158)

-- On the back, which is always 600 wide
local BUTTON_Y, BUTTON_W, BUTTON_H = 28, 200, 60
local USE_DISTANCE = 100

local buttons = {
	{
		text = "Download",
		x = -210,
		color = Color(45, 85, 135),
		hover = Color(65, 120, 190),
		click = function(ent) photos.Save(ent:GetFile(), ent:GetTime()) end
	},
	{
		text = photos.Phrase("GameUI_Delete", "Delete"),
		x = 10,
		color = Color(110, 45, 45),
		hover = Color(170, 60, 60),
		can = function(ent) return photos.CanEdit(ent, LocalPlayer()) end,
		click = function(ent) photos.AskRemove(ent) end
	}
}

local function GetButtonX(ent, button)
	-- alone in the middle
	return button == buttons[1] and not buttons[2].can(ent) and -BUTTON_W / 2 or button.x
end

-- The button on the back the player is looking at
local function GetButton(ent)
	local ply = LocalPlayer()
	local tr = ply:GetEyeTrace()
	if tr.Entity ~= ent or tr.HitPos:DistToSqr(tr.StartPos) > USE_DISTANCE * USE_DISTANCE then return end
	local pos = ent:WorldToLocal(tr.HitPos)
	if pos.x > -photos.THICK / 2 + 0.1 then return end
	local scale = ent:GetPhotoSize() / 600
	local x, y = -pos.y / scale, -pos.z / scale
	if y < BUTTON_Y or y > BUTTON_Y + BUTTON_H then return end

	for _, button in ipairs(buttons) do
		local left = GetButtonX(ent, button)
		if x >= left and x <= left + BUTTON_W and (not button.can or button.can(ent)) then return button end
	end
end

hook.Add("PlayerBindPress", "photos", function(ply, bind, pressed)
	if not pressed or not bind:find("+use", 1, true) then return end
	local ent = ply:GetEyeTrace().Entity
	if not IsValid(ent) or ent:GetClass() ~= "sent_photo" then return end
	local button = GetButton(ent)
	if not button then return end
	button.click(ent)

	return true
end)

surface.CreateFont("photos_back", {font = "Roboto", size = 40, weight = 500, extended = true})
surface.CreateFont("photos_back_small", {font = "Roboto", size = 28, weight = 400, extended = true})

local function DrawCentered(text, font, y, color)
	draw.SimpleText(text, font, 0, y, color, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
end

function ENT:Draw(flags)
	if not self.matrix or not photos.IsShown(self) then return end

	if not front then
		front, back = MakeSide(1), MakeSide(-1)
	end

	local eye = self:WorldToLocal(EyePos())
	local is_front = eye.x > 0
	local material, state = photos.GetMaterial(self:GetFile())
	render_mesh.Mesh = is_front and front or back
	render_mesh.Material = is_front and material or photos.GetPaper()
	render_mesh.Matrix = self.matrix
	self.render_mesh = render_mesh
	self:DrawModel(flags)
	if is_front and state == "ready" or eye:LengthSqr() > TEXT_DISTANCE * TEXT_DISTANCE then return end
	if flags and bit.band(flags, STUDIO_SHADOWDEPTHTEXTURE) ~= 0 then return end
	local side = is_front and 1 or -1
	local w = self:GetPhotoSize()
	cam.Start3D2D(self:LocalToWorld(Vector(side * (photos.THICK / 2 + 0.2), 0, 0)), self:LocalToWorldAngles(Angle(0, side * 90, 90)), w / 600)

	if is_front then
		DrawCentered(state, "photos_back", 0, color_white)
	else
		DrawCentered(self:GetAuthor(), "photos_back", -56, light)
		DrawCentered(os.date("%Y-%m-%d %H:%M", self:GetTime()), "photos_back_small", -12, gray)
		local hovered = GetButton(self)

		for _, button in ipairs(buttons) do
			if not button.can or button.can(self) then
				local x = GetButtonX(self, button)
				draw.RoundedBox(8, x, BUTTON_Y, BUTTON_W, BUTTON_H, button == hovered and button.hover or button.color)
				draw.SimpleText(button.text, "photos_back_small", x + BUTTON_W / 2, BUTTON_Y + BUTTON_H / 2, light, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
			end
		end
	end

	cam.End3D2D()
end
