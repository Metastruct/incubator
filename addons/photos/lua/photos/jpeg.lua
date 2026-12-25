-- Checks a JPEG and returns it without metadata, for photos which come straight from a friend.
-- The same file as scripts/photos/jpeg.lua in metastruct/ops/nginx, which does this for the uploads.
--
-- A small file can claim a gigantic picture, so the size is read from the frame header before any player decodes it.
-- Everything which isn't needed to show the picture (EXIF, comments, whatever follows the end) is left out.
local _M = {}

_M.MAX_SIDE = 4096
_M.MAX_PIXELS = 12000000

-- Returns the cleaned file, width, height; or nil and the reason
function _M.clean(d)
    if #d < 128 or d:sub(1, 3) ~= "\255\216\255" then return nil, "not a JPEG" end
    local out, at, w, h = { "\255\216" }, 3, nil, nil

    while true do
        local mark, kind = d:byte(at, at + 1)
        if mark ~= 0xFF or not kind then return nil, "broken JPEG" end

        if kind == 0xFF then -- padding
            at = at + 1
        else
            local a, b = d:byte(at + 2, at + 3)
            -- no markers without a length before the picture data
            if not b or kind == 0 or kind == 1 or (kind >= 0xD0 and kind <= 0xD9) then return nil, "broken JPEG" end
            local len = a * 256 + b
            if len < 2 or at + 1 + len > #d then return nil, "broken JPEG" end

            if kind >= 0xC0 and kind <= 0xCF and kind ~= 0xC4 and kind ~= 0xC8 and kind ~= 0xCC then
                if w then return nil, "more than one picture" end
                if kind > 0xC2 then return nil, "unusual kind of JPEG" end
                if len < 8 then return nil, "broken JPEG" end
                local h1, h2, w1, w2 = d:byte(at + 5, at + 8)
                w, h = w1 * 256 + w2, h1 * 256 + h2
                if w < 16 or h < 16 then return nil, "too small" end
                if w > _M.MAX_SIDE or h > _M.MAX_SIDE or w * h > _M.MAX_PIXELS then return nil, "too many pixels" end
            end

            -- APP0 (JFIF) and APP14 (Adobe) tell how the colors are stored
            local meta = kind == 0xFE or (kind >= 0xE1 and kind <= 0xEF and kind ~= 0xEE)
            if not meta then out[#out + 1] = d:sub(at, at + 1 + len) end
            at = at + 2 + len

            if kind == 0xDA then break end
        end
    end

    if not w then return nil, "broken JPEG" end

    -- The rest is picture data, for progressive ones with more segments in between. Ends at the end marker.
    local from = at
    while true do
        at = d:find("\255", at, true)
        local kind = at and d:byte(at + 1)
        if not kind then return nil, "the end is missing" end

        if kind == 0xD9 then break end

        if kind == 0 or kind == 0xFF or (kind >= 0xD0 and kind <= 0xD7) then
            at = at + (kind == 0xFF and 1 or 2)
        elseif kind == 0xC4 or kind == 0xDA or kind == 0xDB or kind == 0xDD then
            local a, b = d:byte(at + 2, at + 3)
            if not b or a * 256 + b < 2 then return nil, "broken JPEG" end
            at = at + 2 + a * 256 + b
        else
            return nil, "broken JPEG"
        end
    end

    out[#out + 1] = d:sub(from, at + 1)

    return table.concat(out), w, h
end

return _M
