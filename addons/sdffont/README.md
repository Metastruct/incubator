# sdffont

Prototype: distance field text for Garry's Mod, on the HUD and in 3D2D. It stays sharp at any size,
and one small atlas serves every size. Clientside only. The API may still change.

Try it: `sdf_demo` in the console, or `!sdf` in chat.

## How to use

```lua
-- Once. The name is yours, and creating a font costs nothing until it is drawn.
sdffont.Create("title", {
	font = "Arial", -- a font installed on the player's system
	weight = 700, -- 100 to 900, default 500
	italic = false,
})

-- Or a font file from the game. This looks the same for everybody.
sdffont.Create("logo", {
	file = "resource/fonts/Roboto-Black.ttf",
	fallback = "Roboto Black", -- surface font used until the atlas is ready
})

hook.Add("HUDPaint", "example", function()
	sdffont.Draw("Hyvää yötä", "title", 64, ScrW() / 2, 100, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_TOP, {
		outline = 3,
		outlinecolor = color_black
	})
end)

-- In 3D2D use Draw3D2D, it follows the distance and the viewing angle
cam.Start3D2D(pos, ang, 0.1)
sdffont.Draw3D2D("Привет", "title", 64, 0, 0, color_white, TEXT_ALIGN_CENTER)
cam.End3D2D()

-- In the Paint of a panel, pass the panel
function panel:Paint(w, h)
	sdffont.Draw("Hello", "title", 32, 5, 5, color_white, nil, nil, {panel = self})
end
```

| Function | |
| --- | --- |
| `sdffont.Create(name, def)` | see above |
| `sdffont.Draw(text, name, size, x, y, color, alignx, aligny, opts)` | 2D, returns width and height |
| `sdffont.Draw3D2D(...)` | the same arguments, inside `cam.Start3D2D` |
| `sdffont.GetTextSize(text, name, size)` | width and height |
| `sdffont.IsReady(name, text)` | false while a surface font stands in. Also starts loading the characters |
| `sdffont.Stats()` | pages, texture memory, last error |
| `sdffont.Clear()` | deletes the atlas and its cache |

- `size` is the line height, as in `surface.CreateFont`. Any number works, also one that changes
  every frame. `\n` starts a new line.
- `opts`: `outline` and `glow` (widths in the unit of `size`), `outlinecolor`, `glowcolor`, `panel`.

| Command | |
| --- | --- |
| `sdf_demo`, `!sdf` | a window with sliders and a 3D2D board. Closing the window keeps the board |
| `sdf_demo stop`, `!sdf stop` | removes both |
| `sdf_bench` | prints frame times, covers the screen for a few seconds |

## Limitations

- **Costs about twice a surface font**, and an outline or glow adds another pass. For small text that
  never changes size, `surface.CreateFont` is the better choice.
- Text looks different until the atlas is ready: the first use of a font takes about 0.4 s and uses a
  scaled surface font meanwhile. Later sessions load it from `data/sdffont/`. A new character shows
  the whole string in the surface font for a moment.
- Corners get slightly round, and curves show faint facets at very large sizes (seen at 900 px).
- Outline and glow reach at most about 1/9 of the line height.
- One softness per string: a long string seen from a steep angle is a bit soft at the near end.
- In panels the text is not clipped. Use `render.SetScissorRect`, as in `sdffont/demo.lua`.
- No colour emoji, no joined scripts such as Arabic, no combining characters.
- `font` needs the font on the player's system, otherwise a default is used. Fonts that only the game
  has loaded need `file`.
- All fonts share 8 pages. When they are full, new text uses surface fonts, and the cache is rebuilt
  next session.
- Not tested: the 32-bit branch, Linux and macOS clients, `mat_picmip` above 0, and alt-tab in
  fullscreen.

## How it works

A hidden `DHTML` panel draws each new character at 4x, computes an exact distance transform, packs
it into a 512x512 page and sends the page to Lua as a finished VTF. Lua writes it to `data/sdffont/`
and loads it as `../data/sdffont/pN`. The browser closes after 10 idle seconds. The next session
reads the files and needs no browser. New characters are added on demand.

## What the engine forced

Tested on the x64 `dev` branch, Windows, DX95, `mat_queue_mode 2`.

| Route from browser to texture | Alpha | Result |
| --- | --- | --- |
| `GetHTMLMaterial()` | survives | RGB is premultiplied, height is padded (256 became 512), and the texture belongs to the panel, so the browser must stay open |
| PNG in `data/` | exact | works, but has no control over texture format |
| VTF in `data/` | exact | used: own format, flags and mipmaps |

- **`$distancealpha` alone makes the fill see-through.** Opacity inside the letter is the raw
  distance, about 0.55 near the edge. With `$distancealphafromdetail`, a white base texture and the
  distance field in `$detail`, the fill is solid. `msa_standby.lua` uses the first form.
- **`$outline` is tinted by the vertex colour**, so white text with a blue outline is not possible in
  one pass. Outline and glow are separate passes with a moved edge.
- **Softness is not automatic.** `$scaleedgesoftnessbasedonscreenres` ignores the size of the text,
  so Lua works out the scale and sets the edge for each string.
- **A8** (1 byte per pixel, no compression) works in the detail slot.
- The VTF has the "no lod" flag, which should make it ignore `mat_picmip`. Not tested.
- Rewriting a VTF and calling `ITexture:Download()` updates the texture in place.
- `surface.DrawTexturedRectUV` shifts UVs on these materials (4 texels on a 256 texture), so the
  quads go through `mesh`. `mesh` ignores panel offsets, hence the `panel` option.
- The browser does not see fonts that only the game has loaded. `file` sends the font to it.

## Measured

Python1320's client, 1920x1200, 500 strings of 18 characters per frame, three runs:

| | Frame time added | Lua part |
| --- | --- | --- |
| `draw.SimpleText` | 1.7 to 2.6 ms | 1.5 ms |
| sdffont | 3.5 to 4.3 ms | 2.7 to 3.2 ms |
| sdffont with outline | 6.4 to 8.1 ms | 5.3 to 6.1 ms |

- About 0.008 ms per string, twice a surface font.
- Texture memory: 350 KB per page with mipmaps, at most 8 pages (2.8 MB). A page holds roughly one
  font with ASCII and some extra characters. Nothing is downloaded.
- New font file: 0.27 s until ready, with the browser already open. From the disk cache: 3 ms.
- Memory of the browser process while it is open was not measured.
