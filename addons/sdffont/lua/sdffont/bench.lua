-- sdf_bench: frame time of surface fonts and sdffont
local TEXT = "Hyvää yötä! Привет"
local COL = Color(255, 255, 255)

sdffont.Create("sdffont_bench", {
	font = "Arial",
	weight = 700
})

surface.CreateFont("sdffont_bench_surface", {
	font = "Arial",
	weight = 700,
	size = 24,
	extended = true
})

-- 500 strings per frame. The tests take turns, so changes in the scene hit all of them.
local OUTLINE = {
	outline = 2
}

local tests = {
	{"nothing", function() end},
	{"surface font", function(x, y) draw.SimpleText(TEXT, "sdffont_bench_surface", x, y, COL) end},
	{"sdffont", function(x, y) sdffont.Draw(TEXT, "sdffont_bench", 24, x, y, COL) end},
	{"sdffont with outline", function(x, y) sdffont.Draw(TEXT, "sdffont_bench", 24, x, y, COL, nil, nil, OUTLINE) end}
}

local STRINGS, BLOCK, ROUNDS = 500, 30, 5

function sdffont.Benchmark()
	-- Not the surface font that stands in while the atlas is made
	if not sdffont.IsReady("sdffont_bench", TEXT) then
		if sdffont.Stats().broken then return print("sdffont does not work here: " .. tostring(sdffont.Stats().error)) end

		return timer.Create("sdffont_bench", 0.2, 1, sdffont.Benchmark)
	end

	local frame, last = 0, nil

	for _, test in ipairs(tests) do
		test.lua, test.time, test.frames = 0, 0, 0
	end

	hook.Add("HUDPaint", "sdffont_bench", function()
		local now = SysTime()
		local test = tests[math.floor(frame / BLOCK) % #tests + 1]

		-- The first frames of a block still belong to the test before it
		if last and frame % BLOCK > 5 then
			test.time, test.frames = test.time + now - last, test.frames + 1
		end

		last = now

		for i = 0, STRINGS - 1 do
			test[2](i % 8 * 230, math.floor(i / 8) * 18)
		end

		if frame % BLOCK > 5 then test.lua = test.lua + SysTime() - now end
		frame = frame + 1
		if frame < BLOCK * #tests * ROUNDS then return end
		hook.Remove("HUDPaint", "sdffont_bench")
		local base = tests[1].time / tests[1].frames

		for _, t in ipairs(tests) do
			local avg = t.time / t.frames
			print(("%-22s frame %.2f ms, %+.2f ms for %d strings, Lua part %.2f ms"):format(t[1], avg * 1000, (avg - base) * 1000, STRINGS, t.lua / t.frames * 1000))
		end
	end)
end
