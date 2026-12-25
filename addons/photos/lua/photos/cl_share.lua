-- The window for choosing a photo, and the one for looking at one

local COLUMNS, ROWS, THUMB_W, THUMB_H = 4, 3, 256, 160
local PER_PAGE = COLUMNS * ROWS
local MAX_MINE = 30 -- the server keeps as many
local MINE = "photos/mine.json"
local Phrase = photos.Phrase
local GOOD, BAD = NOTIFY_GENERIC, NOTIFY_ERROR

local function Notify(text, kind)
	notification.AddLegacy(text, kind or GOOD, 5)
	surface.PlaySound(kind == BAD and "buttons/button10.wav" or "buttons/button14.wav")
end

photos.Notify = Notify

local function Send(what, write)
	net.Start("photos")
	net.WriteUInt(what, 3)
	if write then write() end
	net.SendToServer()
end

-- What the player has uploaded, the newest first
local mine = util.JSONToTable(file.Read(MINE, "DATA") or "") or {}

local function SaveMine()
	file.Write(MINE, util.TableToJSON(mine))
end

local function ForgetMine(name, deleted)
	for i = #mine, 1, -1 do
		if mine[i].file == name then table.remove(mine, i) end
	end

	SaveMine()
	photos.Forget(name, deleted)
end

local function Spawn(entry)
	Send(photos.SPAWN, function()
		net.WriteString(entry.file)
		net.WriteUInt(entry.w, 13)
		net.WriteUInt(entry.h, 13)
		net.WriteUInt(entry.time, 32)
	end)
end

function photos.Delete(name)
	Send(photos.DELETE, function() net.WriteString(name) end)
	ForgetMine(name, true)
end

-- Uploading
local uploading

local function Upload(token)
	local job = uploading

	HTTP({
		method = "POST",
		url = photos.URL .. "upload",
		type = "image/jpeg",
		body = job.data,
		headers = {Authorization = "Bearer " .. token},
		success = function(code, body)
			uploading = nil
			local result = util.JSONToTable(body or "")

			if code ~= 200 or not result or not result.ok then
				return Notify("The photo was not uploaded: " .. (result and result.error or "error " .. code), BAD)
			end

			local entry = {file = result.file, w = result.width, h = result.height, time = job.time}
			ForgetMine(entry.file)
			table.insert(mine, 1, entry)
			mine[MAX_MINE + 1] = nil
			SaveMine()
			Spawn(entry)
			Notify("Photo shared, use it for more options")
			if job.done then job.done() end
		end,
		failed = function(reason)
			uploading = nil
			Notify("The photo was not uploaded: " .. tostring(reason), BAD)
		end
	})
end

function photos.Upload(data, time, done)
	if uploading and uploading.started > RealTime() - 60 then return Notify("Still uploading the last photo", BAD) end

	uploading = {
		data = data,
		time = time,
		done = done,
		started = RealTime()
	}

	Send(photos.TOKEN)
end

-- Thumbnails: one texture reads the files and all are painted into one render target
local loader, atlas, atlas_material
local paint_queue = {}

local function Paint(material, x, y, w, h)
	render.PushRenderTarget(atlas)
	cam.Start2D()
	surface.SetDrawColor(255, 255, 255)
	surface.SetMaterial(material)
	surface.DrawTexturedRect(x, y, w, h)
	cam.End2D()
	render.PopRenderTarget()
end

-- Too large ones are made smaller
local function Shrink(data, w, h)
	local scale = math.min(photos.SLOT_W / w, photos.SLOT_H / h, 1)
	w, h = math.floor(w * scale), math.floor(h * scale)
	local target = GetRenderTargetEx("photos_shrink", photos.SLOT_W, photos.SLOT_H, RT_SIZE_LITERAL, MATERIAL_RT_DEPTH_NONE, 0, 0, IMAGE_FORMAT_RGBA8888)
	photos.LoadTexture(loader, data)
	render.PushRenderTarget(target)
	render.Clear(0, 0, 0, 255)
	cam.Start2D()
	surface.SetDrawColor(255, 255, 255)
	surface.SetMaterial(loader.material)
	surface.DrawTexturedRect(0, 0, w, h)
	cam.End2D()

	local small = render.Capture({
		format = "jpeg",
		quality = 92,
		x = 0,
		y = 0,
		w = w,
		h = h
	})

	render.PopRenderTarget()

	return small
end

local jobs = {}
local next_job = 0

hook.Add("PostRender", "photos_share", function()
	if next_job > RealTime() then return end
	local job = table.remove(jobs, 1) or table.remove(paint_queue, 1)
	if not job then return end
	next_job = RealTime() + 0.05 -- decoding a large one takes about as long
	loader = loader or photos.MakeTexture("loader")
	atlas = atlas or GetRenderTargetEx("photos_atlas", COLUMNS * THUMB_W, ROWS * THUMB_H, RT_SIZE_LITERAL, MATERIAL_RT_DEPTH_NONE, 0, 0, IMAGE_FORMAT_RGBA8888)
	atlas_material = atlas_material or CreateMaterial("photos_atlas", "UnlitGeneric", {["$basetexture"] = atlas:GetName(), ["$vertexcolor"] = "1"})
	job()
end)

-- Calls back with data which can be uploaded, or nil and why
function photos.Prepare(data, callback)
	local jpeg = photos.jpeg
	local max_side, max_pixels = jpeg.MAX_SIDE, jpeg.MAX_PIXELS
	jpeg.MAX_SIDE, jpeg.MAX_PIXELS = 32768, 200000000
	local clean, w, h = jpeg.clean(data)
	jpeg.MAX_SIDE, jpeg.MAX_PIXELS = max_side, max_pixels
	if not clean then return callback(nil, w) end
	if w <= max_side and h <= max_side and w * h <= max_pixels and #clean <= photos.MAX_UPLOAD then return callback(clean) end

	jobs[#jobs + 1] = function()
		local small = Shrink(clean, w, h)
		callback(small, "could not make it smaller")
	end
end

-- Where the photos in the window come from. Every entry has read(callback) and time.
local sources = {
	{
		name = "Screenshots",
		icon = "icon16/camera.png",
		none = "No screenshots yet, take a photo with the camera first",
		list = function()
			local entries = {}

			for i, name in ipairs(file.Find("screenshots/*.jpg", "GAME", "datedesc")) do
				local path = "screenshots/" .. name

				entries[i] = {
					title = name,
					time = file.Time(path, "GAME"),
					read = function(callback) callback(file.Read(path, "GAME")) end
				}
			end

			return entries
		end
	},
	{
		name = "Shared By Me",
		icon = "icon16/world.png",
		none = "You haven't shared photos yet",
		list = function()
			local entries = {}

			for i, data in ipairs(mine) do
				entries[i] = {
					title = "Shared photo",
					time = data.time,
					shared = data,
					read = function(callback) photos.Fetch(data.file, callback) end
				}
			end

			return entries
		end
	},
	{
		name = "From Friends",
		icon = "icon16/user_go.png",
		none = "Friends can send you photos directly when both have photos_p2p on (experimental)",
		list = function()
			local entries = {}

			for i, name in ipairs(file.Find("photos/friends/*.jpg", "DATA", "datedesc")) do
				local path = "photos/friends/" .. name

				entries[i] = {
					title = name,
					time = file.Time(path, "DATA"),
					read = function(callback) callback(file.Read(path, "DATA")) end
				}
			end

			return entries
		end
	}
}

local window

local function ShareEntry(entry)
	if entry.shared then return Spawn(entry.shared) end

	entry.read(function(data)
		if not data then return Notify("Could not read the photo", BAD) end

		photos.Prepare(data, function(clean, why)
			if not clean then return Notify("This photo can't be shared: " .. tostring(why), BAD) end
			Notify("Uploading...")
			photos.Upload(clean, entry.time, function() if IsValid(window) then window:Reload() end end)
		end)
	end)
end

local function SendEntry(entry)
	entry.read(function(data)
		if not data then return Notify("Could not read the photo", BAD) end
		photos.Prepare(data, function(clean, why)
			if not clean then return Notify("This photo can't be sent: " .. tostring(why), BAD) end
			photos.SendToFriends(clean)
		end)
	end)
end

function photos.OpenShare()
	if IsValid(window) then window:Remove() end
	local source, page, entries, selected = sources[1], 1, {}, nil
	window = vgui.Create("DFrame")
	window:SetTitle("Share Photos")
	window:SetIcon("icon16/camera.png")
	window:SetSize(math.min(COLUMNS * 212 + 14, ScrW()), math.min(ROWS * 137 + 122, ScrH()))
	window:Center()
	window:MakePopup()
	local tabs = vgui.Create("Panel", window)
	tabs:Dock(TOP)
	tabs:SetTall(26)
	local grid = vgui.Create("Panel", window)
	grid:Dock(FILL)
	grid:DockMargin(0, 4, 0, 4)
	local bottom = vgui.Create("Panel", window)
	bottom:Dock(BOTTOM)
	bottom:SetTall(28)
	local none = vgui.Create("DLabel", grid)
	none:Dock(FILL)
	none:SetContentAlignment(5)
	none:SetMouseInputEnabled(false)
	local cells, ready = {}, {}

	local function Button(parent, text, icon, dock, wide, click, tooltip)
		local button = vgui.Create("DButton", parent)
		button:SetText(text)
		button:SetIcon(icon)
		button:Dock(dock)
		button:SetWide(wide)
		button:DockMargin(0, 0, 4, 0)
		button.DoClick = click
		if tooltip then button:SetTooltip(tooltip) end

		return button
	end

	local share, send, delete, previous, next_page

	local function Update()
		share:SetEnabled(selected ~= nil)
		share:SetText(selected and selected.shared and "Present" or "Share And Present")
		send:SetVisible(photos.IsP2PEnabled())
		send:SetEnabled(selected ~= nil)
		delete:SetVisible(selected ~= nil and selected.shared ~= nil)
		previous:SetEnabled(page > 1)
		next_page:SetEnabled(page * PER_PAGE < #entries)
		bottom:InvalidateLayout()
	end

	local function ShowPage(new)
		page, selected = new, nil
		table.Empty(paint_queue)

		for i = 1, PER_PAGE do
			local entry = entries[(page - 1) * PER_PAGE + i]
			ready[i] = false
			cells[i]:SetVisible(entry ~= nil)
			cells[i].entry = entry

			if entry then
				cells[i]:SetTooltip(entry.title .. "\n" .. os.date("%Y-%m-%d %H:%M", entry.time))

				paint_queue[#paint_queue + 1] = function()
					if not IsValid(window) then return end

					entry.read(function(data)
						-- may have been downloaded meanwhile
						paint_queue[#paint_queue + 1] = function()
							if not IsValid(window) or cells[i].entry ~= entry or not data then return end
							photos.LoadTexture(loader, data)
							Paint(loader.material, (i - 1) % COLUMNS * THUMB_W, math.floor((i - 1) / COLUMNS) * THUMB_H, THUMB_W, THUMB_H)
							ready[i] = true
						end
					end)
				end
			end
		end

		none:SetText(#entries == 0 and source.none or "")
		Update()
	end

	function window:Reload()
		entries = source.list()
		ShowPage(1)
	end

	for _, tab in ipairs(sources) do
		local button = Button(tabs, tab.name, tab.icon, LEFT, 130, function()
			source = tab
			window:Reload()
		end)

		button.Think = function(self) self:SetToggle(source == tab) end
		button:SetIsToggle(true)
	end

	for i = 1, PER_PAGE do
		local cell = vgui.Create("DButton", grid)
		cell:SetText("")
		cells[i] = cell

		cell.DoClick = function(self)
			selected = self.entry
			Update()
		end

		cell.DoDoubleClick = function(self)
			selected = self.entry
			share:DoClick()
		end

		cell.Paint = function(self, w, h)
			local chosen = selected and selected == self.entry
			surface.SetDrawColor(chosen and Color(90, 170, 255) or self:IsHovered() and Color(130, 130, 130) or Color(50, 50, 54))
			surface.DrawRect(0, 0, w, h)

			if not ready[i] or not atlas_material then
				draw.SimpleText(Phrase("ugc.loading", "Loading..."), "DermaDefault", w / 2, h / 2, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)

				return
			end

			local x, y = (i - 1) % COLUMNS, math.floor((i - 1) / COLUMNS)
			surface.SetDrawColor(255, 255, 255)
			surface.SetMaterial(atlas_material)
			surface.DrawTexturedRectUV(3, 3, w - 6, h - 6, x / COLUMNS, y / ROWS, (x + 1) / COLUMNS, (y + 1) / ROWS)
		end
	end

	grid.PerformLayout = function(_, w, h)
		local wide, tall = w / COLUMNS, h / ROWS

		for i, cell in ipairs(cells) do
			cell:SetPos((i - 1) % COLUMNS * wide + 2, math.floor((i - 1) / COLUMNS) * tall + 2)
			cell:SetSize(wide - 4, tall - 4)
		end
	end

	previous = Button(bottom, Phrase("paginate.previous", "Previous"), "icon16/arrow_left.png", LEFT, 100, function() ShowPage(page - 1) end)
	next_page = Button(bottom, Phrase("paginate.next", "Next"), "icon16/arrow_right.png", LEFT, 100, function() ShowPage(page + 1) end)
	share = Button(bottom, "Share And Present", "icon16/picture_go.png", RIGHT, 150, function() if selected then ShareEntry(selected) end end, "Uploads the photo to our server and puts it in front of you, everybody can see it")
	send = Button(bottom, "Send To Friends", "icon16/user_go.png", RIGHT, 130, function() if selected then SendEntry(selected) end end, "Straight to your Steam friends on this server who also have photos_p2p on. Not uploaded.")

	delete = Button(bottom, Phrase("GameUI_Delete", "Delete"), "icon16/bin.png", RIGHT, 80, function()
		if not selected or not selected.shared then return end
		photos.Delete(selected.shared.file)
		window:Reload()
	end, "From our server, and everywhere it is presented")

	window:Reload()
end

concommand.Add("photos_share", photos.OpenShare, nil, "Choose a screenshot to share")

-- Looking at one
local viewer

function photos.Open(ent)
	if not IsValid(ent) or ent:GetClass() ~= "sent_photo" then return end
	if IsValid(viewer) then viewer:Remove() end
	local name, author, time = ent:GetFile(), ent:GetAuthor(), ent:GetTime()
	local aspect = math.max(ent:GetAspect(), 0.1)
	local tall = math.min(ScrH() * 0.75, ScrW() * 0.8 / aspect)
	viewer = vgui.Create("DFrame")
	viewer:SetTitle(("Photo by %s, %s"):format(author, os.date("%Y-%m-%d %H:%M", time)))
	viewer:SetIcon("icon16/picture.png")
	viewer:SetSize(math.max(tall * aspect, 560) + 10, tall + 66)
	viewer:Center()
	viewer:MakePopup()
	local bottom = vgui.Create("Panel", viewer)
	bottom:Dock(BOTTOM)
	bottom:SetTall(28)
	bottom:DockMargin(0, 4, 0, 0)
	local picture = vgui.Create("Panel", viewer)
	picture:Dock(FILL)

	picture.Paint = function(_, w, h)
		local material = photos.GetLoaded(name)
		if not material then return draw.SimpleText(Phrase("ugc.loading", "Loading..."), "DermaLarge", w / 2, h / 2, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER) end
		local wide = math.min(w, h * aspect)
		surface.SetDrawColor(255, 255, 255)
		surface.SetMaterial(material)
		surface.DrawTexturedRect((w - wide) / 2, (h - wide / aspect) / 2, wide, wide / aspect)
	end

	local function Button(text, icon, click, tooltip)
		local button = vgui.Create("DButton", bottom)
		button:SetText(text)
		button:SetIcon(icon)
		button:SizeToContentsX(24)
		button:Dock(LEFT)
		button:DockMargin(0, 0, 4, 0)
		button.DoClick = click
		if tooltip then button:SetTooltip(tooltip) end
	end

	Button(Phrase("GameUI_Save", "Save"), "icon16/disk.png", function()
		photos.Fetch(name, function(data, why)
			if not data then return Notify(why, BAD) end
			local path = "photos/saved/" .. os.date("%Y-%m-%d_%H-%M-%S", time) .. "_" .. name:match("/(%x%x%x%x%x%x%x%x)") .. ".jpg"
			file.Write(path, data)
			Notify("Saved to garrysmod/data/" .. path)
		end)
	end)

	Button(Phrase("GameUI_Workshop_CopyToClipboard", "Copy Link"), "icon16/link.png", function()
		SetClipboardText(photos.URL .. name)
		Notify("Link copied")
	end)

	Button("Author", "icon16/user.png", function()
		gui.OpenURL("https://steamcommunity.com/profiles/[U:1:" .. photos.GetOwner(name) .. "]")
	end, "Steam profile")

	if not photos.CanEdit(ent, LocalPlayer()) then return end

	Button(Phrase("addons.size", "Size"), "icon16/arrow_out.png", function()
		local menu = DermaMenu()

		for i, size in ipairs(photos.SIZES) do
			menu:AddOption(Phrase(size[3], size[1]), function()
				Send(photos.RESIZE, function()
					net.WriteEntity(ent)
					net.WriteUInt(i, 2)
				end)
			end)
		end

		menu:Open()
	end)

	Button(Phrase("remove", "Remove"), "icon16/cross.png", function()
		Send(photos.REMOVE, function() net.WriteEntity(ent) end)
		viewer:Remove()
	end, "Only this one here, the photo stays in Shared By Me")

	Button(Phrase("GameUI_Delete", "Delete"), "icon16/bin.png", function()
		Derma_Query("Delete this photo from the server?", "Delete Photo", Phrase("GameUI_Delete", "Delete"), function()
			photos.Delete(name)
			if IsValid(viewer) then viewer:Remove() end
		end, Phrase("GameUI_Cancel", "Cancel"))
	end, "From our server, and everywhere it is presented")
end

properties.Add("photos_open", {
	MenuLabel = "Open Photo",
	Order = 1,
	MenuIcon = "icon16/picture.png",
	Filter = function(_, ent) return IsValid(ent) and ent:GetClass() == "sent_photo" end,
	Action = function(_, ent) photos.Open(ent) end
})

net.Receive("photos", function()
	local what = net.ReadUInt(3)

	if what == photos.TOKEN then
		local token = net.ReadString()
		if not uploading then return end

		if token == "" then
			uploading = nil

			return Notify("That was a lot of photos, wait a little", BAD)
		end

		Upload(token)
	elseif what == photos.OPEN then
		photos.Open(net.ReadEntity())
	elseif what == photos.SIGNAL then
		local ply = net.ReadEntity()
		photos.OnSignal(ply, net.ReadData(net.ReadUInt(14)))
	end
end)

-- The camera tells when it has taken one
local told

hook.Add("CameraPhotoTaken", "photos", function()
	if told then return end
	told = true
	notification.AddLegacy("Photo taken. Hold the context menu key and choose Share Photos to show it to others.", NOTIFY_HINT, 7)
end)
