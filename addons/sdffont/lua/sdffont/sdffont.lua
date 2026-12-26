--[[
	sdffont: distance field text (clientside prototype)

	Glyphs are drawn in a hidden DHTML panel, turned into a distance field in
	JavaScript, packed into 512x512 A8 VTF pages in data/sdffont/ and drawn with
	UnlitGeneric + $distancealphafromdetail. One page serves every size.
	See README.md for why it is done this way.

	sdffont.Create("title", {font = "Roboto", weight = 700})
	sdffont.Draw("Hello", "title", 64, x, y, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, {outline = 2})
	sdffont.Draw3D2D(...)                 same arguments, inside cam.Start3D2D
	sdffont.GetTextSize("Hello", "title", 64)
	sdffont.IsReady("title", "Hello")
]]

sdffont = sdffont or {}
local sdffont = sdffont

local VERSION = 1 -- change when the page or index format changes
local DIR = "sdffont/"
local INDEX = DIR .. "index.json"
local PAGE = 512
local EM = 48 -- texels per em in the atlas
local SPREAD = 6 -- texels of distance on each side of the edge
local MAX_PAGES = 8
local MAX_LAYOUTS = 512
local PANEL_IDLE = 10 -- seconds until the browser is closed
local TIMEOUT = 20
local MAX_TRIES = 3
local AA_PIXELS = 1.4 -- width of the soft edge on screen

local BASIC = {}

for cp = 32, 126 do
	BASIC[#BASIC + 1] = cp
end

local JS = [==[
<!doctype html><html><head><meta charset="utf-8"></head><body><script>
var EM = %d, R = %d, PS = %d, SS = 4;
var page = null, pack = null, loaded = {};

function fromB64(s) {
	var b = atob(s), a = new Uint8Array(b.length);
	for (var i = 0; i < b.length; i++) a[i] = b.charCodeAt(i);
	return a;
}
function toB64(a) {
	var s = [];
	for (var i = 0; i < a.length; i += 8192) s.push(String.fromCharCode.apply(null, a.subarray(i, i + 8192)));
	return btoa(s.join(''));
}

// VTF 7.2, A8, full mip chain, smallest mip first
function vtf(px) {
	var mips = [px], w = PS;
	while (w > 1) {
		var src = mips[mips.length - 1], h = w >> 1, dst = new Uint8Array(h * h);
		for (var y = 0; y < h; y++) for (var x = 0; x < h; x++) {
			var i = y * 2 * w + x * 2;
			dst[y * h + x] = (src[i] + src[i + 1] + src[i + w] + src[i + w + 1] + 2) >> 2;
		}
		mips.push(dst);
		w = h;
	}
	var total = 80;
	mips.forEach(function(m) { total += m.length; });
	var out = new Uint8Array(total), v = new DataView(out.buffer);
	out.set([86, 84, 70, 0]);
	v.setUint32(4, 7, true); v.setUint32(8, 2, true); v.setUint32(12, 80, true);
	v.setUint16(16, PS, true); v.setUint16(18, PS, true);
	// trilinear, clamp s/t, anisotropic, no lod (ignores mat_picmip), eight bit alpha
	v.setUint32(20, 0x2 | 0x4 | 0x8 | 0x10 | 0x200 | 0x2000, true);
	v.setUint16(24, 1, true);
	v.setFloat32(32, 1, true); v.setFloat32(36, 1, true); v.setFloat32(40, 1, true);
	v.setFloat32(48, 1, true);
	v.setUint32(52, 8, true); // IMAGE_FORMAT_A8
	out[56] = mips.length;
	v.setUint32(57, 0xFFFFFFFF, true);
	v.setUint16(63, 1, true);
	var o = 80;
	for (var i = mips.length - 1; i >= 0; i--) { out.set(mips[i], o); o += mips[i].length; }
	return out;
}

// exact squared distance transform (Felzenszwalb and Huttenlocher)
var INF = 1e20, F, D, V, Z;
function edt1(g, off, stride, n) {
	var k = 0, q, s;
	V[0] = 0; Z[0] = -INF; Z[1] = INF;
	for (q = 0; q < n; q++) F[q] = g[off + q * stride];
	for (q = 1; q < n; q++) {
		do {
			var r = V[k];
			s = (F[q] - F[r] + q * q - r * r) / (q - r) / 2;
		} while (s <= Z[k] && --k > -1);
		k++;
		V[k] = q; Z[k] = s; Z[k + 1] = INF;
	}
	for (q = 0, k = 0; q < n; q++) {
		while (Z[k + 1] < q) k++;
		var p = V[k];
		g[off + q * stride] = F[p] + (q - p) * (q - p);
	}
}
function edt(g, w, h) {
	var n = Math.max(w, h);
	F = new Float64Array(n); V = new Int32Array(n); Z = new Float64Array(n + 1);
	for (var x = 0; x < w; x++) edt1(g, x, w, h);
	for (var y = 0; y < h; y++) edt1(g, y * w, 1, w);
}

var cv = document.createElement('canvas'), cx = cv.getContext('2d', { willReadFrequently: true });

function raster(css, ch) {
	cx.font = css;
	cx.textBaseline = 'alphabetic';
	var m = cx.measureText(ch), pad = (R + 1) * SS, g = { adv: m.width / SS / EM, w: 0, h: 0 };
	var l = Math.ceil(m.actualBoundingBoxLeft), r = Math.ceil(m.actualBoundingBoxRight);
	var a = Math.ceil(m.actualBoundingBoxAscent), d = Math.ceil(m.actualBoundingBoxDescent);
	if (!(l + r > 0) || !(a + d > 0)) return g;
	var cw = Math.ceil((l + r + pad * 2) / SS), chh = Math.ceil((a + d + pad * 2) / SS);
	if (cw > PS || chh > PS) return g;
	var W = cw * SS, H = chh * SS;
	cv.width = W; cv.height = H; // also resets the context
	cx.font = css;
	cx.textBaseline = 'alphabetic';
	cx.fillText(ch, pad + l, pad + a);
	var src = cx.getImageData(0, 0, W, H).data, n = W * H, any = false;
	var outer = new Float64Array(n), inner = new Float64Array(n);
	for (var i = 0; i < n; i++) {
		var al = src[i * 4 + 3] / 255;
		if (al > 0) any = true;
		if (al >= 1) { outer[i] = 0; inner[i] = INF; }
		else if (al <= 0) { outer[i] = INF; inner[i] = 0; }
		else { var e = 0.5 - al; outer[i] = e > 0 ? e * e : 0; inner[i] = e < 0 ? e * e : 0; }
	}
	if (!any) return g;
	edt(outer, W, H); edt(inner, W, H);
	var px = new Uint8Array(cw * chh), c = SS >> 1;
	for (var y = 0; y < chh; y++) for (var x = 0; x < cw; x++) {
		// average of the four samples around the texel centre
		var s = 0;
		for (var k = 0; k < 4; k++) {
			var j = (y * SS + c - (k >> 1)) * W + x * SS + c - (k & 1);
			s += Math.sqrt(inner[j]) - Math.sqrt(outer[j]);
		}
		px[y * cw + x] = Math.max(0, Math.min(255, Math.round(255 * (0.5 + s / 4 / SS / (2 * R)))));
	}
	g.w = cw; g.h = chh; g.px = px;
	g.ox = -(pad + l) / SS / EM;
	g.oy = -(pad + a) / SS / EM;
	return g;
}

function place(w, h) {
	for (var i = 0; i < pack.shelves.length; i++) {
		var s = pack.shelves[i];
		if (h <= s[1] && h * 1.35 >= s[1] && s[2] + w <= PS) { var x = s[2]; s[2] += w; return [x, s[0]]; }
	}
	if (pack.y + h > PS) return null;
	pack.shelves.push([pack.y, h, w]);
	pack.y += h;
	return [0, pack.y - h];
}

function run(job) {
	var t0 = performance.now(), css = job.css.replace('SIZE', EM * SS + 'px');
	var res = { id: job.id, glyphs: [], kern: [] }, out = [], dirty = false;
	function flush() { if (dirty) out.push([pack.n, toB64(vtf(page))]); dirty = false; }

	cx.font = css;
	cx.textBaseline = 'alphabetic';
	var m = cx.measureText('Hg');
	res.asc = (m.fontBoundingBoxAscent || EM * SS * 0.93) / SS / EM;
	res.desc = (m.fontBoundingBoxDescent || EM * SS * 0.24) / SS / EM;

	var gl = job.chars.map(function(c) { var g = raster(css, String.fromCodePoint(c)); g.c = c; return g; });
	gl.sort(function(a, b) { return b.h - a.h; });
	gl.forEach(function(g) {
		if (!g.w) { res.glyphs.push([g.c, g.adv]); return; }
		var p = place(g.w, g.h);
		if (!p) {
			flush();
			pack = { n: pack.n + 1, y: 0, shelves: [] };
			page = new Uint8Array(PS * PS);
			p = place(g.w, g.h);
		}
		for (var y = 0; y < g.h; y++) page.set(g.px.subarray(y * g.w, (y + 1) * g.w), (p[1] + y) * PS + p[0]);
		dirty = true;
		res.glyphs.push([g.c, g.adv, pack.n, p[0], p[1], g.w, g.h, g.ox, g.oy]);
	});
	flush();

	// kerning: pairs with at least one new character
	cx.font = css;
	var adv = {}, all = job.known.concat(job.chars), isNew = {};
	job.chars.forEach(function(c) { isNew[c] = true; });
	all = all.filter(function(c) { return c > 32; }).slice(-220);
	all.forEach(function(c) { adv[c] = cx.measureText(String.fromCodePoint(c)).width; });
	all.forEach(function(a) {
		all.forEach(function(b) {
			if (!isNew[a] && !isNew[b]) return;
			var k = (cx.measureText(String.fromCodePoint(a, b)).width - adv[a] - adv[b]) / SS / EM;
			if (Math.abs(k) > 0.004) res.kern.push(a, b, Math.round(k * 1e4) / 1e4);
		});
	});

	res.pack = pack;
	res.ms = performance.now() - t0;
	out.forEach(function(p) { sdf.page(p[0], p[1]); });
	sdf.done(JSON.stringify(res));
}

function job(j) {
	// before anything can fail: Lua sends this only once per browser
	if (j.pack) { pack = j.pack; page = j.page ? fromB64(j.page).slice(-PS * PS) : new Uint8Array(PS * PS); }
	function go() { try { run(j); } catch (e) { sdf.fail(j.id, String(e)); } }
	if (!j.data || loaded[j.family]) return go();
	var f = new FontFace(j.family, 'url(data:font/ttf;base64,' + j.data + ')');
	f.load().then(function() { document.fonts.add(f); loaded[j.family] = true; go(); },
		function(e) { sdf.fail(j.id, 'font file: ' + e); });
}
(function wait() { if (window.sdf && sdf.ready) sdf.ready(); else setTimeout(wait, 30); })();
</script></body></html>]==]

-- State ---------------------------------------------------------------------

-- Survives a Lua reload, so textures are not created twice
local state = sdffont._state or {}
sdffont._state = state
state.fonts = state.fonts or {} -- name -> font
state.pages = state.pages or {} -- number -> {mat2d, mat3d, tex}
state.queue = {}

-- The queue is gone, so characters that were on their way must be asked for again
for _, set in pairs(state.sets or {}) do
	set.pending, set.layouts, set.layoutcount = {}, {}, 0
end

local function newIndex()
	return {
		version = VERSION,
		em = EM,
		spread = SPREAD,
		pack = {
			n = 1,
			y = 0,
			shelves = {}
		},
		sets = {}
	}
end

-- index.sets[key] = {asc, desc, glyphs = {{cp, adv, page, x, y, w, h, ox, oy}, ...}, kern = {a, b, k, ...}}
local function loadIndex()
	local index = util.JSONToTable(file.Read(INDEX, "DATA") or "")
	if not index or index.version ~= VERSION or index.em ~= EM or index.spread ~= SPREAD then return newIndex() end
	if not index.pack or not index.sets or index.pack.n > MAX_PAGES then return newIndex() end

	for _, set in pairs(index.sets) do
		for _, g in ipairs(set.glyphs) do
			if g[3] and not file.Exists(DIR .. "p" .. g[3] .. ".vtf", "DATA") then return newIndex() end
		end
	end

	return index
end

local function addGlyphs(set, glyphs, kern)
	for _, g in ipairs(glyphs) do
		set.map[g[1]] = {
			adv = g[2],
			page = g[3],
			x = g[4],
			y = g[5],
			w = g[6],
			h = g[7],
			ox = g[8],
			oy = g[9]
		}
	end

	for i = 1, #kern, 3 do
		set.kernmap[kern[i] * 0x110000 + kern[i + 1]] = kern[i + 2]
	end
end

local function getSet(key)
	state.index = state.index or loadIndex()
	state.sets = state.sets or {}
	local set = state.sets[key]
	if set then return set end
	set = {
		map = {},
		kernmap = {},
		pending = {},
		layouts = {},
		layoutcount = 0
	}

	local saved = state.index.sets[key]

	if saved then
		set.asc, set.desc = saved.asc, saved.desc
		addGlyphs(set, saved.glyphs, saved.kern)
	end

	state.sets[key] = set

	return set
end

local function getPage(n)
	local page = state.pages[n]
	if page then return page end
	page = {}

	for i, ignorez in ipairs{1, 0} do
		page[i] = CreateMaterial("sdffont_p" .. n .. "_" .. i .. "_v" .. VERSION, "UnlitGeneric", {
			["$basetexture"] = "vgui/white",
			["$detail"] = "../data/" .. DIR .. "p" .. n,
			["$detailscale"] = 1,
			["$detailblendfactor"] = 1,
			["$distancealpha"] = 1,
			["$distancealphafromdetail"] = 1,
			["$softedges"] = 1,
			["$edgesoftnessstart"] = 0.55,
			["$edgesoftnessend"] = 0.45,
			["$translucent"] = 1,
			["$vertexcolor"] = 1,
			["$vertexalpha"] = 1,
			["$nocull"] = 1,
			["$ignorez"] = ignorez,
			["$nofog"] = ignorez
		})
	end

	page.tex = page[1]:GetTexture("$detail")
	-- The engine may still hold an older version of the file from this session
	page.tex:Download()
	state.pages[n] = page

	return page
end

-- Browser side --------------------------------------------------------------

local startNext

local function closePanel()
	if IsValid(state.panel) then state.panel:Remove() end
	state.panel = nil
	state.ready = false
	state.job = nil
end

closePanel()

local function jobFailed(why)
	local job = state.job
	closePanel()
	state.tries = (state.tries or 0) + 1
	state.lasterror = why
	MsgN("[sdffont] ", why, state.tries >= MAX_TRIES and " (giving up, using surface fonts)" or "")

	if state.tries >= MAX_TRIES then
		state.broken = true
		state.queue = {}

		return
	end

	if job then table.insert(state.queue, 1, job) end
	timer.Simple(2, startNext)
end

-- One bad font must not stop the others: its characters stay pending, so it keeps the surface font
local function dropJob(why)
	local job = state.job
	state.job = nil
	state.lasterror = why
	MsgN("[sdffont] ", job and job.def.family or "?", ": ", why)
	startNext()
end

local function onPage(n, data)
	if n > MAX_PAGES then return end
	file.CreateDir(DIR:sub(1, -2))
	file.Write(DIR .. "p" .. n .. ".vtf", util.Base64Decode(data))
	if state.pages[n] then state.pages[n].tex:Download() end
end

local function onDone(json)
	local job, res = state.job, util.JSONToTable(json)
	if not job or not res or res.id ~= job.id then return end
	state.job = nil
	state.tries = 0
	state.lastms = res.ms

	if res.pack.n > MAX_PAGES then
		-- Atlas is full. The cache is thrown away at the next start.
		state.broken = true
		state.index.pack = res.pack
		state.lasterror = "atlas is full"
	else
		local set = getSet(job.key)
		local index = state.index
		set.asc, set.desc = res.asc, res.desc
		addGlyphs(set, res.glyphs, res.kern)

		local saved = index.sets[job.key] or {
			glyphs = {},
			kern = {}
		}

		index.sets[job.key] = saved
		saved.asc, saved.desc = res.asc, res.desc
		table.Add(saved.glyphs, res.glyphs)
		table.Add(saved.kern, res.kern)
		index.pack = res.pack

		for _, cp in ipairs(job.chars) do
			set.pending[cp] = nil
		end

		set.layouts, set.layoutcount = {}, 0
	end

	file.Write(INDEX, util.TableToJSON(state.index))
	startNext()
end

local function openPanel()
	local p = vgui.Create("DHTML")

	if not IsValid(p) then
		state.broken = true

		return
	end

	state.panel = p
	p:SetSize(8, 8)
	p:SetPaintedManually(true)
	p:SetMouseInputEnabled(false)
	p:SetKeyboardInputEnabled(false)
	p.ConsoleMessage = function(_, msg) state.lasterror = tostring(msg) end

	-- Ignore anything from a panel that has been replaced
	local function bind(name, fn)
		p:AddFunction("sdf", name, function(...) if state.panel == p then fn(...) end end)
	end

	bind("ready", function()
		state.ready = true
		state.sentpage = false
		startNext()
	end)

	bind("page", onPage)
	bind("done", onDone)
	bind("fail", function(_, why) dropJob(why) end)
	p:SetHTML(JS:format(EM, SPREAD, PAGE))
end

function startNext()
	if state.broken or state.job then return end
	local job = state.queue[1]

	if not job then
		timer.Create("sdffont_idle", PANEL_IDLE, 1, function() if not state.job then closePanel() end end)

		return
	end

	timer.Remove("sdffont_idle")

	timer.Create("sdffont_timeout", TIMEOUT, 1, function()
		if state.job or state.queue[1] then jobFailed("the browser did not answer") end
	end)

	if not IsValid(state.panel) then return openPanel() end
	if not state.ready then return end
	table.remove(state.queue, 1)
	state.job = job
	local def, set = job.def, getSet(job.key)
	local data = def.file and file.Read(def.file, "GAME")
	if def.file and not data then return dropJob("no such file: " .. def.file) end

	local msg = {
		id = job.id,
		chars = job.chars,
		known = {},
		family = def.family,
		css = ("%s %d SIZE %q, sans-serif"):format(def.italic and "italic" or "normal", def.weight, def.family)
	}

	for cp in pairs(set.map) do
		msg.known[#msg.known + 1] = cp
	end

	if not state.sentpage then
		-- A fresh browser continues on the last page
		local index = state.index
		msg.pack = index.pack
		local old = index.pack.y > 0 and file.Read(DIR .. "p" .. index.pack.n .. ".vtf", "DATA")
		msg.page = old and util.Base64Encode(old, true) or nil
		state.sentpage = true
	end

	if data then msg.data = util.Base64Encode(data, true) end

	state.panel:QueueJavascript("job(" .. util.TableToJSON(msg) .. ")")
end

local function request(font, chars)
	if state.broken then return end
	local set, new = font.set, {}

	for _, cp in ipairs(chars) do
		if not set.map[cp] and not set.pending[cp] then
			set.pending[cp] = true
			new[#new + 1] = cp
		end
	end

	if #new == 0 then return end
	state.nextid = (state.nextid or 0) + 1

	state.queue[#state.queue + 1] = {
		id = state.nextid,
		key = font.key,
		def = font.def,
		chars = new
	}

	timer.Create("sdffont_start", 0, 1, startNext)
end

-- Layout --------------------------------------------------------------------

-- Positions are in line heights, so one layout serves every size.
-- Returns nil while characters are missing.
local function getLayout(font, text)
	local set = font.set
	local layout = set.layouts[text]
	if layout then return layout end
	-- A failed layout asked for its glyphs already; layouts are dropped when they arrive
	if layout == false then return end
	local cps, missing = {}, nil

	-- Invalid UTF-8 makes utf8.codes throw
	for _, cp in utf8.codes(utf8.force(text)) do
		cps[#cps + 1] = cp

		if cp ~= 10 and cp ~= 13 and not set.map[cp] then
			missing = missing or {}
			missing[#missing + 1] = cp
		end
	end

	if set.layoutcount >= MAX_LAYOUTS then set.layouts, set.layoutcount = {}, 0 end
	set.layoutcount = set.layoutcount + 1

	if missing then
		if not set.asc then table.Add(missing, BASIC) end
		set.layouts[text] = false
		request(font, missing)

		return
	end

	local inv = 1 / (set.asc + set.desc)
	local x, line, w, prev = 0, 0, 0, nil

	layout = {
		pages = {},
		lines = {}
	}

	for _, cp in ipairs(cps) do
		if cp == 10 then
			layout.lines[line] = x
			x, prev, line = 0, nil, line + 1
		elseif cp ~= 13 then
			local g = set.map[cp]
			if prev then x = x + (set.kernmap[prev * 0x110000 + cp] or 0) * inv end

			if g.page then
				local quads = layout.pages[g.page]

				if not quads then
					quads = {}
					layout.pages[g.page] = quads
				end

				local n = #quads
				local x0, y0 = x + g.ox * inv, line + (set.asc + g.oy) * inv
				quads[n + 1] = x0
				quads[n + 2] = y0
				quads[n + 3] = x0 + g.w / EM * inv
				quads[n + 4] = y0 + g.h / EM * inv
				quads[n + 5] = g.x / PAGE
				quads[n + 6] = g.y / PAGE
				quads[n + 7] = (g.x + g.w) / PAGE
				quads[n + 8] = (g.y + g.h) / PAGE
				quads[n + 9] = line
			end

			x = x + g.adv * inv
			w = math.max(w, x)
			prev = cp
		end
	end

	layout.lines[line] = x
	layout.w, layout.h = w, line + 1
	set.layouts[text] = layout

	return layout
end

-- Fallback ------------------------------------------------------------------

local fallbacks = {}

local function fallbackFont(font)
	local name = "sdffont_fb_" .. font.key

	if not fallbacks[name] then
		fallbacks[name] = true

		surface.CreateFont(name, {
			font = font.def.fallback or font.def.family,
			size = EM,
			weight = font.def.weight,
			italic = font.def.italic,
			extended = true,
			antialias = true
		})
	end

	return name
end

local mat, matpos, matscale = Matrix(), Vector(), Vector(1, 1, 1)

-- px, py: panel origin, which the surface library adds before the matrix
local function drawFallback(text, font, size, x, y, col, ax, ay, px, py)
	local s = size / EM
	surface.SetFont(fallbackFont(font))
	local w, h = surface.GetTextSize(text)
	-- Panels clip before the matrix is applied, so nothing may start left of 0
	local left = ax == TEXT_ALIGN_CENTER and w / 2 or ax == TEXT_ALIGN_RIGHT and w or 0
	x = x - left * s
	if ay == TEXT_ALIGN_CENTER then y = y - h * s / 2 elseif ay == TEXT_ALIGN_BOTTOM then y = y - h * s end
	mat:Identity()
	matpos:SetUnpacked(px + x - px * s, py + y - py * s, 0)
	matscale:SetUnpacked(s, s, 1)
	mat:SetTranslation(matpos)
	mat:SetScale(matscale)
	cam.PushModelMatrix(mat, true)
	draw.DrawText(text, fallbackFont(font), left, 0, col, ax)
	cam.PopModelMatrix()
end

-- Drawing -------------------------------------------------------------------

local meshBegin, meshEnd, meshPosition = mesh.Begin, mesh.End, mesh.Position
local meshTexCoord, meshColor, meshAdvance = mesh.TexCoord, mesh.Color, mesh.AdvanceVertex
local max, min = math.max, math.min
local MAX_QUADS = 2048

local function pass(layout, which, size, x, y, ax, edge0, edge1, col)
	local r, g, b, a = col.r, col.g, col.b, col.a or 255
	local lines = layout.lines
	local align = ax == TEXT_ALIGN_CENTER and 0.5 or ax == TEXT_ALIGN_RIGHT and 1 or 0

	for n, quads in pairs(layout.pages) do
		local page = getPage(n)
		local m = page[which]
		m:SetFloat("$edgesoftnessstart", edge1)
		m:SetFloat("$edgesoftnessend", edge0)
		render.SetMaterial(m)

		for first = 1, #quads, MAX_QUADS * 9 do
			local last = min(#quads, first + MAX_QUADS * 9 - 1)
			meshBegin(MATERIAL_QUADS, (last - first + 1) / 9)

			for i = first, last, 9 do
				local ox = x - lines[quads[i + 8]] * align * size
				local x0, y0 = ox + quads[i] * size, y + quads[i + 1] * size
				local x1, y1 = ox + quads[i + 2] * size, y + quads[i + 3] * size
				local u0, v0, u1, v1 = quads[i + 4], quads[i + 5], quads[i + 6], quads[i + 7]
				meshPosition(x0, y0, 0)
				meshTexCoord(0, u0, v0)
				meshColor(r, g, b, a)
				meshAdvance()
				meshPosition(x1, y0, 0)
				meshTexCoord(0, u1, v0)
				meshColor(r, g, b, a)
				meshAdvance()
				meshPosition(x1, y1, 0)
				meshTexCoord(0, u1, v1)
				meshColor(r, g, b, a)
				meshAdvance()
				meshPosition(x0, y1, 0)
				meshTexCoord(0, u0, v1)
				meshColor(r, g, b, a)
				meshAdvance()
			end

			meshEnd()
		end
	end
end

-- pixels: screen pixels per drawing unit
local function drawText(which, pixels, text, name, size, x, y, col, ax, ay, opts)
	local font = state.fonts[name]
	if not font then error("sdffont: unknown font " .. tostring(name), 3) end
	text = tostring(text)
	if text == "" then return 0, 0 end
	col = col or color_white
	local layout = getLayout(font, text)

	local px, py = 0, 0
	if opts and opts.panel then px, py = opts.panel:LocalToScreen(0, 0) end

	if not layout then
		drawFallback(text, font, size, x, y, col, ax, ay, px, py)

		return sdffont.GetTextSize(text, name, size)
	end

	x, y = x + px, y + py
	local w, h = layout.w * size, layout.h * size
	if ay == TEXT_ALIGN_CENTER then y = y - h / 2 elseif ay == TEXT_ALIGN_BOTTOM then y = y - h end
	-- Distance field value per drawing unit, and half of the soft edge
	local set = font.set
	local perunit = (set.asc + set.desc) * EM / size / (2 * SPREAD)
	local soft = min(AA_PIXELS * perunit / pixels / 2, 0.45)

	if opts then
		if opts.glow then
			local edge = max(0.5 - opts.glow * perunit, 0.01)
			pass(layout, which, size, x, y, ax, edge, 0.5 + soft, opts.glowcolor or color_black)
		end

		if opts.outline then
			local edge = max(0.5 - opts.outline * perunit, soft + 0.01)
			pass(layout, which, size, x, y, ax, edge - soft, edge + soft, opts.outlinecolor or color_black)
		end
	end

	pass(layout, which, size, x, y, ax, 0.5 - soft, 0.5 + soft, col)

	return w, h
end

-- Public --------------------------------------------------------------------

--[[
	def.font      family name of a font installed on the system
	def.file      or a font file in the game, such as "resource/fonts/x.ttf".
	              The browser cannot see fonts that only the game has loaded.
	def.weight    100 to 900, default 500
	def.italic
	def.fallback  surface font family used until the atlas is ready
]]
function sdffont.Create(name, def)
	def = def or {}

	local d = {
		family = def.font or def.file and "f" .. util.CRC(def.file) or "Arial",
		file = def.file,
		weight = def.weight or 500,
		italic = def.italic or false,
		fallback = def.fallback or def.font
	}

	local key = util.CRC(table.concat({d.family, d.file or "", d.weight, tostring(d.italic)}, "|"))

	state.fonts[name] = {
		def = d,
		key = "k" .. key,
		set = getSet("k" .. key)
	}
end

function sdffont.IsReady(name, text)
	return getLayout(state.fonts[name], text or "A") ~= nil
end

function sdffont.GetTextSize(text, name, size)
	local font = state.fonts[name]
	if text == "" then return 0, size end
	local layout = getLayout(font, text)
	if layout then return layout.w * size, layout.h * size end
	surface.SetFont(fallbackFont(font))
	local w, h = surface.GetTextSize(text)

	return w * size / EM, h * size / EM
end

-- 2D. size is the line height in pixels, like the size of surface.CreateFont.
-- opts: outline, glow (width in the same unit as size), outlinecolor, glowcolor
-- opts.panel: needed inside a panel's Paint. The text is not clipped to the panel.
function sdffont.Draw(text, name, size, x, y, col, ax, ay, opts)
	return drawText(1, max(cam.GetModelMatrix():GetScale().x, 0.0001), text, name, size, x, y, col, ax, ay, opts)
end

local point = Vector()

-- Inside cam.Start3D2D. The soft edge follows the distance and the viewing angle.
function sdffont.Draw3D2D(text, name, size, x, y, col, ax, ay, opts)
	local m = cam.GetModelMatrix()
	local view = render.GetViewSetup()
	point:SetUnpacked(x, y, 0)
	local dir = m * point
	dir:Sub(view.origin)
	local depth = max(dir:Dot(view.angles:Forward()), 1)
	local pixels = m:GetScale().x * view.width / 2 / math.tan(math.rad(view.fov / 2)) / depth
	dir:Normalize()
	-- Seen from the side the text gets narrower on one axis: meet in the middle
	pixels = pixels * math.sqrt(max(math.abs(dir:Dot(m:GetUp())), 0.12))

	return drawText(2, max(pixels, 0.0001), text, name, size, x, y, col, ax, ay, opts)
end

function sdffont.Stats()
	local pages = table.Count(state.pages)

	return {
		pages = pages,
		vram = pages * 349525,
		browser = IsValid(state.panel) or false,
		broken = state.broken or false,
		error = state.lasterror,
		lastms = state.lastms
	}
end

-- Throws the cache away
function sdffont.Clear()
	closePanel()

	for _, f in ipairs(file.Find(DIR .. "*", "DATA")) do
		file.Delete(DIR .. f)
	end

	state.index = newIndex()
	state.sets, state.queue = {}, {}
	state.broken, state.tries = nil, 0

	for _, font in pairs(state.fonts) do
		font.set = getSet(font.key)
	end
end
