AddCSLuaFile()

-- See autorun/photos.lua

ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Photo"
ENT.Author = "Python1320"
ENT.Spawnable = false -- comes from the camera
ENT.DoNotDuplicate = true
ENT.DisableDuplicator = true
ENT.RenderGroup = RENDERGROUP_OPAQUE

function ENT:SetupDataTables()
	self:NetworkVar("String", 0, "File")
	self:NetworkVar("String", 1, "Author")
	self:NetworkVar("Float", 0, "Aspect")
	self:NetworkVar("Float", 1, "Size")
	self:NetworkVar("Int", 0, "Time")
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
		self:SetSize(size)
		local mins, maxs = self:GetPhotoBounds()
		self:PhysicsInitBox(mins, maxs)
		self:SetMoveType(MOVETYPE_VPHYSICS)
		self:SetSolid(SOLID_VPHYSICS)
		self:EnableCustomCollisions(true)
		-- can be grabbed but nothing bumps into it
		self:SetCollisionGroup(COLLISION_GROUP_WORLD)
		local phys = self:GetPhysicsObject()
		if IsValid(phys) then phys:EnableMotion(false) end
	end

	function ENT:Use(ply)
		if not ply:IsPlayer() then return end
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

-- A picture on the front and paper on the back, 1 unit wide and high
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
local gray = Color(70, 66, 60)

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
	cam.Start3D2D(self:LocalToWorld(Vector(side * (photos.THICK / 2 + 0.05), 0, 0)), self:LocalToWorldAngles(Angle(0, side * 90, 90)), w / 600)

	if is_front then
		DrawCentered(state, "photos_back", 0, color_white)
	else
		DrawCentered(self:GetAuthor(), "photos_back", -26, gray)
		DrawCentered(os.date("%Y-%m-%d %H:%M", self:GetTime()), "photos_back_small", 18, gray)
	end

	cam.End3D2D()
end
