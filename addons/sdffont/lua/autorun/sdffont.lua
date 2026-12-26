-- Text that stays sharp at any size, on the HUD and in 3D2D. See the README.md of this addon.
--
-- sdffont/sdffont.lua  the library
-- sdffont/demo.lua     sdf_demo, loaded when it is used
-- sdffont/bench.lua    sdf_bench, loaded when it is used

if SERVER then
	AddCSLuaFile()
	AddCSLuaFile("sdffont/sdffont.lua")
	AddCSLuaFile("sdffont/demo.lua")
	AddCSLuaFile("sdffont/bench.lua")

	return
end

include("sdffont/sdffont.lua")

concommand.Add("sdf_demo", function(_, _, args)
	if not sdffont.OpenDemo then include("sdffont/demo.lua") end

	if args[1] == "stop" then
		sdffont.CloseDemo()
	else
		sdffont.OpenDemo()
	end
end, function(cmd) return {cmd .. " stop"} end, "Shows distance field text in a window and on a board in the world. sdf_demo stop removes them.")

concommand.Add("sdf_bench", function()
	if not sdffont.Benchmark then include("sdffont/bench.lua") end
	sdffont.Benchmark()
end, nil, "Prints the frame time of distance field text next to surface fonts. Takes a few seconds and covers the screen.")
