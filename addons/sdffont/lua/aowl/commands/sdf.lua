if CLIENT then return end

aowl.AddCommand("sdf", "Shows a demo of sharp scalable text, only to you. !sdf stop removes it", function(ply, line)
	if not IsValid(ply) then return end
	ply:ConCommand(string.Trim(line or ""):lower() == "stop" and "sdf_demo stop" or "sdf_demo")
end, "players", false, 0, 3)
