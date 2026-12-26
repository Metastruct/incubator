-- Photos in the world share a few textures, so any number of photos needs the same amount of video memory.
--
-- A texture made from an image file reads the file again with ITexture:Download() and stretches the new picture to the
-- size the first one had. So every slot has a file of its own, and showing another photo is only writing that file.

local BLANK = "XQAAAQBzYgAAAAAAAAB/thvt8IRAWOOR3hAnVoocjtI2ZxoIIqv7iUjWNRHdRf9bq7dg0bxcqKvsuoVGh51XR4/fPw7P/pk/SO1HYEZOEf1cqQmtKxeP5kEs1JoY+C/+ju/+8RD3Y3bpFIMMWFvW98wCmo7epO4+wSIhvkPoRBL6Kc2bjEwSoCKXX7ANWXAtT/pstrtJnhaofYyfqXPSTLL3RY6WzHp0ftJSxdVfCWHMBLR96cHpoN4DUHaOb+k91TvWa52lGO8pbkyzm2bLJpqcVvNOjFdUs9GobM4lNdTHdc5iWJywG1B5GDz90HmLJsHeYIlQnFo3XuTuOUr7tXGrXBGcmwXbU/yvTxrzYznsAzu0Yh0RhFXysgXOGhKY3zi+aJwqfF3nuX0RMqoAQkB+QBjp56+LBFFqjpn+U3Bd/HE1t29HpM2DCgcLEhPWWj3wjy2k4KOZ5Pcv5VLhUVkZwjhKjq+gI1Pn4apF1lYOxqU2mbA5kajRcq+m/4YiU5S4crQltDsH5W+DaypYVVliRmLd1eZnmKD2VYiJhPp9dfXgqo+mxgZYtD0AyXPqjQhQpOqbHt+HfrQn749B+IU6USVOZwLzLdcbl4gZLLg+b0k37NlVpxFHLbtlHQA=" -- gray, 1536x1024
photos.SLOT_W, photos.SLOT_H = 1536, 1024
local CACHE, SLOTS = "cache/photos/", "cache/photos/slots/"
local MAX_CACHE = 200 -- files
local DISTANCE = 5000
local KEEP = 20 -- seconds, looking away for a moment doesn't need a new load

local show = CreateClientConVar("photos_show", "1", true, false, "Download and show the photos players have shared", 0, 1)
local count = CreateClientConVar("photos_textures", "16", true, false, "How many different photos are shown at once, the nearest ones. Each needs 8 MB of video memory, a lower number has an effect after joining again.", 4, 48)
local lit = CreateClientConVar("photos_lit", "0", true, false, "Photos obey the light and are dark in the dark, 0: always bright", 0, 1)
local shiny = CreateClientConVar("photos_shiny", "0.25", true, false, "How much the surroundings are reflected by photos, 0: not at all", 0, 1)

-- data/photos is only for what can't be downloaded again
for _, dir in ipairs({"cache/photos/slots", "photos/saved", "photos/friends"}) do
	file.CreateDir(dir)
end

-- A phrase the game or Garry's Mod already has in the language of the player, if there is one
function photos.Phrase(key, english)
	local phrase = language.GetPhrase(key)

	return phrase ~= key and phrase or english
end

local loading = photos.Phrase("ugc.loading", "Loading...")

-- the oldest ones
do
	local files = file.Find(CACHE .. "*.jpg", "DATA", "datedesc")

	for i = MAX_CACHE + 1, #files do
		file.Delete(CACHE .. files[i])
	end
end

-- Files: from our server once, then from the disk
local states = {} -- by name: false while loading, true, or the reason why not
local retry = {}

local function GetPath(name)
	if not photos.GetOwner(name) then return CACHE .. "link_" .. util.SHA256(name):sub(1, 32) .. ".jpg" end

	return CACHE .. name:gsub("/", "_")
end

-- Calls back with the data, or nil and why
function photos.Fetch(name, callback)
	local link = not photos.GetOwner(name)
	if link and not photos.IsLink(name) then return callback(nil, "This site is not on the whitelist") end
	local data = file.Read(GetPath(name), "DATA")
	if data and #data > 0 then return callback(data) end

	if link then
		return photos.FetchLink(name, function(jpeg, why)
			if jpeg then file.Write(GetPath(name), jpeg) end
			callback(jpeg, why)
		end)
	end

	http.Fetch(photos.URL .. name, function(body, _, _, code)
		if code ~= 200 then return callback(nil, code == 404 and "This photo was deleted" or "The photo server answered " .. code) end
		if #body > photos.MAX_UPLOAD or body:sub(1, 3) ~= "\255\216\255" then return callback(nil, "Not a photo") end
		file.Write(GetPath(name), body)
		callback(body)
	end, function() callback(nil, "Could not download") end)
end

function photos.GetLink(name)
	return photos.GetOwner(name) and photos.URL .. name or name
end

-- For the browser, from the disk if it is there
function photos.GetURL(name)
	return file.Exists(GetPath(name), "DATA") and "asset://garrysmod/data/" .. GetPath(name) or photos.GetLink(name)
end

function photos.Forget(name, deleted)
	file.Delete(GetPath(name))
	states[name] = deleted and "This photo was deleted" or nil
	-- it can still be in the world for a moment, don't download it again
	retry[name] = RealTime() + 30
end

-- Slots
local slots = photos.slots or {}
photos.slots = slots
local by_name = {}

for _, slot in pairs(slots) do
	if slot.name then by_name[slot.name] = slot end
end

local function UpdateMaterials(slot)
	local tint = Vector(1, 1, 1) * shiny:GetFloat()

	for _, material in ipairs({slot.lit, slot.unlit}) do
		material:SetTexture("$basetexture", slot.texture)
		material:SetVector("$envmaptint", tint)
	end
end

-- Also for a loader which isn't in the world
function photos.MakeTexture(id)
	local path = SLOTS .. id .. ".jpg"
	file.Write(path, util.Decompress(util.Base64Decode(BLANK)))
	local material = Material("../data/" .. path, "mips smooth")

	return {
		path = path,
		material = material,
		texture = material:GetTexture("$basetexture")
	}
end

function photos.LoadTexture(slot, data)
	file.Write(slot.path, data)
	slot.texture:Download()
end

local function MakeMaterial(id, shader)
	return CreateMaterial("photos_" .. id .. "_" .. shader, shader, {
		["$basetexture"] = "color/white",
		["$envmap"] = "env_cubemap",
		["$envmaptint"] = "[0 0 0]",
		["$model"] = "1"
	})
end

local function MakeSlot(id)
	local slot = photos.MakeTexture(id)
	slot.lit, slot.unlit = MakeMaterial(id, "VertexLitGeneric"), MakeMaterial(id, "UnlitGeneric")
	slots[id] = slot
	UpdateMaterials(slot)

	return slot
end

local function UpdateAll()
	for _, slot in pairs(slots) do
		UpdateMaterials(slot)
	end
end

cvars.AddChangeCallback("photos_shiny", UpdateAll, "photos")

local paper = {}

function photos.GetPaper()
	local shader = lit:GetBool() and "VertexLitGeneric" or "UnlitGeneric"

	if not paper[shader] then
		paper[shader] = CreateMaterial("photos_dark_" .. shader, shader, {
			["$basetexture"] = "color/white",
			["$color2"] = "[0.11 0.11 0.12]",
			["$model"] = "1"
		})
	end

	return paper[shader]
end

local empty

-- What to draw it with, and "ready" or what to write on it
function photos.GetMaterial(name)
	local slot = by_name[name]

	if slot then
		return lit:GetBool() and slot.lit or slot.unlit, "ready"
	end

	empty = empty or CreateMaterial("photos_empty", "UnlitGeneric", {["$basetexture"] = "color/white", ["$color2"] = "[0.03 0.03 0.04]", ["$model"] = "1"})

	-- or the nearer ones use all the textures
	return empty, isstring(states[name]) and states[name] or states[name] == false and loading or "Come closer"
end

-- The texture as a 2D material, for a window. nil when it isn't loaded.
function photos.GetLoaded(name)
	local slot = by_name[name]
	if not slot then return end
	slot.used = RealTime()

	return slot.material
end

function photos.IsShown(ent)
	if not show:GetBool() then return false end
	local time = RealTime()

	if (ent.next_blocked or 0) < time then
		ent.next_blocked = time + 2
		local author = player.GetByAccountID(ent:GetAccount())
		ent.photo_blocked = IsValid(author) and author ~= LocalPlayer() and author:GetFriendStatus() == "blocked"
	end

	return not ent.photo_blocked
end

local function StartFetch(name)
	states[name] = false

	photos.Fetch(name, function(data, why)
		states[name] = data and true or why

		if why then
			-- other sites could take it badly
			retry[name] = RealTime() + (photos.GetOwner(name) and 30 or 300)
		end
	end)
end

local function FindSlot(wanted)
	local oldest

	for id = 1, count:GetInt() do
		local slot = slots[id]
		if not slot then return MakeSlot(id) end

		if not slot.name or not wanted[slot.name] and (slot.used or 0) < RealTime() - 1 then
			if not oldest or not slot.name or oldest.name and (slot.used or 0) < oldest.used then oldest = slot end
		end
	end

	return oldest
end

local distances, names, wanted = {}, {}, {}
local function ByDistance(a, b) return distances[a] < distances[b] end
local next_update = 0

hook.Add("PreRender", "photos", function()
	local time = RealTime()
	if next_update > time then return end
	next_update = time + 0.15
	table.Empty(distances)
	table.Empty(names)
	table.Empty(wanted)

	if show:GetBool() then
		local eye, forward = EyePos(), EyeAngles():Forward()

		for _, ent in ipairs(ents.FindByClass("sent_photo")) do
			local dir = ent:GetPos() - eye
			local distance = dir:Length()

			if distance < DISTANCE and not ent:IsDormant() and photos.IsShown(ent) then
				-- the ones behind the player can wait
				if distance > 200 and dir:Dot(forward) < 0 then distance = distance * 3 end
				local name = ent:GetFile()

				if not distances[name] then
					names[#names + 1] = name
					distances[name] = distance
				else
					distances[name] = math.min(distances[name], distance)
				end
			end
		end

		table.sort(names, ByDistance)
	end

	for i = 1, math.min(#names, count:GetInt()) do
		wanted[names[i]] = true
	end

	for _, slot in pairs(slots) do
		if slot.name and wanted[slot.name] then slot.used = time end

		-- keeps the memory for the next one, but not the picture
		if slot.name and not wanted[slot.name] and (slot.used or 0) < time - KEEP then
			by_name[slot.name] = nil
			slot.name = nil
		end
	end

	-- loading takes a moment, so one at a time
	for i = 1, math.min(#names, count:GetInt()) do
		local name = names[i]
		local state = states[name]

		if state == nil or isstring(state) and (retry[name] or 0) < time then
			StartFetch(name)
		elseif state == true and not by_name[name] then
			local data = file.Read(GetPath(name), "DATA")

			if not data then
				states[name] = nil
			else
				local slot = FindSlot(wanted)
				if not slot then return end
				if slot.name then by_name[slot.name] = nil end
				photos.LoadTexture(slot, data)
				slot.name, slot.used = name, time
				by_name[name] = slot

				return
			end
		end
	end
end)

concommand.Add("photos_status", function()
	local used, made = 0, 0

	for _, slot in pairs(slots) do
		made = made + 1
		if slot.name then used = used + 1 end
	end

	print(("%d photos in the world, %d textures (about %d MB of video memory), %d of them in use, at most %d"):format(#ents.FindByClass("sent_photo"), made, made * photos.SLOT_W * photos.SLOT_H * 4 * 4 / 3 / 1024 ^ 2, used, count:GetInt()))

	for name, state in pairs(states) do
		print("", name, state == true and (by_name[name] and "shown" or "on the disk") or state or "loading")
	end
end, nil, "Photos: how many textures are used")
