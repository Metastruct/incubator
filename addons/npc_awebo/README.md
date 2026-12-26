# npc_awebo

An angry willow ptarmigan in winter plumage for Garry's Mod, using `models/pigeon.mdl`.

- `lua/entities/npc_awebo.lua`: the whole entity
- `materials/awebo/`: texture, loaded with URLImage through `sv_downloadurl`
- `sound/awebo/`: sounds, downloaded through `sv_downloadurl` to `data/cache/sound/awebo/`

## Behaviour

It warns, attacks your face, backs off and sometimes sits on your head. Look away for a while and it calms down.
Petting it (+use) makes it look at you (20%), attack (40%) or fly away (40%). Running at it startles it away about a third of the time.

The HUD hint is an example of `hookgroup`: `HUDPaint` is hooked only while a bird is in PVS.

## Convars

- `awebo_damage` (server, 2): most HP one peck takes, random from 1 up to this; 0 for none
- `awebo_range` (server, 420): territory radius
- `awebo_volume` (client, 1)

## Changing assets

The CDN caches files for a year. After changing a sound, raise `SND_VERSION`.
After changing the texture, give it a new filename and update `TEXTURE`.

## Credits

Sounds: "Ranking Best AWEBO BIRD Sounds", https://www.youtube.com/watch?v=SC_0XrwOQjA
