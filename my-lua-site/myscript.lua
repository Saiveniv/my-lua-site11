print("Привет! Это твой Lua скрипт.")
-- Minimal hit log overlay: pill-shaped logs under crosshair with faux blur
-- Requires: callbacks on_frame, on_player_attacked

local cfg = {
    hit_logs = {
        enabled = true,
        duration = 4.0,      -- seconds before fade-out
        offset = 60,         -- pixels below crosshair (positive = down)
        blur_strength = 6,   -- layers for faux blur
        max_entries = 4,
        text_color = render.color(240, 240, 240, 255),
        accent_color = render.color(140, 140, 140, 255),
        bg_color = render.color(12, 12, 12, 235)
    },
    hit_sound = {
        enabled = true,
        selected = 1,
        sounds = {
            {name = "shot", path = "c:/Games/Rust/scripts/sounds/1.wav"},
            {name = "win 11", path = "c:/Games/Rust/scripts/sounds/hit1.wav"},
            {name = "klok", path = "c:/Games/Rust/scripts/sounds/28_29256.wav"},
            {name = "goodbue", path = "c:/Games/Rust/scripts/sounds/killsound_a84b2.wav"}
        },
        folder = "c:/Games/Rust/scripts/sounds"
    },
    hit_flash = {
        enabled = false,
        duration = 1.5
    },
    target_esp = {
        enabled = true,
        duration = 3.0,
        size = 14,
        color = render.color(255, 120, 120, 255),
        line = true
    },
    lightning = {
        enabled = true,
        duration = 0.9,
        height = 14.0,
        segments = 24,
        jitter = 0.8,
        selected_color = 2,
        colors = {
            {name = "white", col = render.color(255, 255, 255, 255)},
            {name = "blue",  col = render.color(120, 200, 255, 255)},
            {name = "red",   col = render.color(255, 70, 70, 255)},
            {name = "black", col = render.color(10, 10, 10, 255)}
        }
    },
    watermark = {
        enabled = true,
        show_fps = false,
        show_ping = false,
        show_time = true,
        show_role = false,
        role_index = 3,
        roles = {
            {name = "OWNER"},
            {name = "ADMIN"},
            {name = "USER"},
            {name = "BETA"}
        },
        color = render.color(220, 220, 220, 230),
        bg = render.color(15, 15, 15, 200)
    },
    menu = {
        dim_alpha = 60,
        anim = true,
        open_speed = 0.5
    }
}

local hit_logs = {}
local lightning_hits = {}
local hit_flash_effects = {}
local target_mark = {entity = nil, time = 0, last_screen = nil, last_check = 0}
local menu_open_time = 0
local menu_was_open = false
local load_start_time = time.get_real_time_since_startup()
local menu_tab = 1
local menu_tabs = {
    {name = "Hit"},
    {name = "Lightning"},
    {name = "UI"}
}
local temp_cfg = nil
local prev_lmb = false
local is_dragging_slider = false
local dragging_slider_id = ""
local dragging_menu = false
local drag_offset = math.vec2(0, 0)
local menu_pos = nil
local log_anchor = nil
local log_dragging = false
local log_drag_offset = math.vec2(0, 0)
local anim_time = 0
local sounds_loaded = false

local function is_hovered(px, py, w, h)
    local m = input.get_mouse_pos()
    return m.x >= px and m.x <= px + w and m.y >= py and m.y <= py + h
end

local function draw_loading()
    local elapsed = time.get_real_time_since_startup() - load_start_time
    local dur = 3.0
    if elapsed > dur then return false end

    local t = math.max(0, 1 - (elapsed / dur))
    local sw, sh = render.get_width(), render.get_height()
    local alpha = math.floor(200 * t)
    render.draw_rect_filled(math.vec2(0, 0), math.vec2(sw, sh), render.color(0, 0, 0, alpha))
    local title = "Saiveni.LUA"
    local ts = render.get_text_size(title, 22)
    local tx = (sw - ts.x) * 0.5
    local ty = (sh - ts.y) * 0.5
    render.draw_text(math.vec2(tx, ty), title, render.color(230, 230, 230, math.floor(255 * t)), 22)

    -- progress bar
    local bar_w = 240
    local bar_h = 8
    local bar_x = (sw - bar_w) * 0.5
    local bar_y = ty + ts.y + 12
    local fill = math.floor((1 - t) * bar_w)
    render.draw_rect_filled(math.vec2(bar_x, bar_y), math.vec2(bar_w, bar_h), render.color(30, 30, 30, 200), 4)
    render.draw_rect_filled(math.vec2(bar_x, bar_y), math.vec2(fill, bar_h), render.color(255, 255, 255, 230), 4)
    render.draw_rect(math.vec2(bar_x, bar_y), math.vec2(bar_w, bar_h), render.color(255, 255, 255, 240), 4)
    return true
end

local function get_menu_open_t()
    if menu_state.get_is_open() and not menu_was_open then
        menu_open_time = time.get_real_time_since_startup()
    end
    menu_was_open = menu_state.get_is_open()
    if not menu_was_open then return 0 end
    local speed = cfg.menu.open_speed or 0.5
    return math.min(1, (time.get_real_time_since_startup() - menu_open_time) * speed)
end

local function deepcopy_cfg(src)
    if type(src) ~= "table" then return src end
    local dst = {}
    for k, v in pairs(src) do
        if type(v) == "table" then
            dst[k] = deepcopy_cfg(v)
        else
            dst[k] = v
        end
    end
    return dst
end

local function save_temp_cfg()
    temp_cfg = deepcopy_cfg(cfg)
    if menu_state.add_notify then menu_state.add_notify("Config saved (session)", 2) end
end

local function load_temp_cfg()
    if not temp_cfg then
        if menu_state.add_notify then menu_state.add_notify("No temp config", 2) end
        return
    end
    for k, v in pairs(temp_cfg) do
        cfg[k] = deepcopy_cfg(v)
    end
    if menu_state.add_notify then menu_state.add_notify("Config loaded", 2) end
end

local function find_closest_enemy()
    if not world or type(world.get_players) ~= "function" then return nil end
    local lp = player.get_local()
    if not lp or lp:is_dead() then return nil end
    local players = world.get_players()
    local best
    local best_dist = math.huge
    for _, p in ipairs(players) do
        if p ~= lp and not p:is_dead() then
            local pos = p:get_base_pos()
            if pos then
                local d = distance(lp:get_base_pos(), pos)
                if d < best_dist then
                    best = p
                    best_dist = d
                end
            end
        end
    end
    return best
end

local function draw_target_marker()
    if not cfg.target_esp.enabled then return end

    local now = time.get_real_time_since_startup()
    local need_new = (target_mark.entity == nil) or target_mark.entity:is_dead() or (now - target_mark.time > cfg.target_esp.duration)
    if need_new or (now - target_mark.last_check > 0.2) then
        target_mark.last_check = now
        local found = find_closest_enemy()
        if not found then
            target_mark.entity = nil
            target_mark.last_screen = nil
            return
        end
        target_mark.entity = found
        target_mark.time = now
        target_mark.last_screen = nil
    end

    local head = target_mark.entity:get_bone_pos(47) or target_mark.entity:get_base_pos()
    if not head then return end
    local pos2d = camera.world_to_screen(head)
    if pos2d then
        target_mark.last_screen = pos2d
    else
        pos2d = target_mark.last_screen
        if not pos2d then return end
    end

    local c = cfg.target_esp.color
    if cfg.target_esp.line then
        local cx = render.get_width() * 0.5
        local cy = render.get_height() * 0.5
        render.draw_line(math.vec2(cx, cy), pos2d, c)
    end
end

local function add_hit_flash()
    if not cfg.hit_flash.enabled then return end
    table.insert(hit_flash_effects, {start_time = time.get_time()})
end

local function draw_hit_flash()
    if not cfg.hit_flash.enabled then return end
    if #hit_flash_effects == 0 then return end

    local screen_w = render.get_width()
    local screen_h = render.get_height()
    local now = time.get_time()

    for i = #hit_flash_effects, 1, -1 do
        local fx = hit_flash_effects[i]
        local elapsed = now - fx.start_time
        local progress = elapsed / cfg.hit_flash.duration
        if progress >= 1 then
            table.remove(hit_flash_effects, i)
        else
            local intensity = math.sin(progress * math.pi) * (1.0 - progress)
            local tint_a = math.floor(30 * intensity)
            local border_size = 2 + math.floor(3 * intensity)
            local border_a = math.floor(150 * intensity)

            render.draw_rect_filled(math.vec2(0, 0), math.vec2(screen_w, screen_h), render.color(255, 80, 80, tint_a))

            render.draw_rect_filled(math.vec2(0, 0), math.vec2(screen_w, border_size), render.color(255, 50, 50, border_a))
            render.draw_rect_filled(math.vec2(0, screen_h - border_size), math.vec2(screen_w, border_size), render.color(255, 50, 50, border_a))
            render.draw_rect_filled(math.vec2(0, border_size), math.vec2(border_size, screen_h - border_size * 2), render.color(255, 50, 50, border_a))
            render.draw_rect_filled(math.vec2(screen_w - border_size, border_size), math.vec2(border_size, screen_h - border_size * 2), render.color(255, 50, 50, border_a))
        end
    end
end

local function refresh_sound_list()
    local folder = cfg.hit_sound.folder
    if not folder or #folder == 0 then return end
    if type(io) ~= "table" or type(io.popen) ~= "function" then return end
    local list = {}
    local cmd = string.format('dir /b "%s\\*.wav"', folder)
    local ok, p = pcall(function() return io.popen(cmd) end)
    if ok and p then
        for file in p:lines() do
            table.insert(list, {name = file, path = folder .. "/" .. file})
        end
        p:close()
    end
    if #list > 0 then
        cfg.hit_sound.sounds = list
        cfg.hit_sound.selected = 1
    end
end

local function draw_guides()
    if not menu_state.get_is_open() then return end
    local w = render.get_width()
    local h = render.get_height()
    local cx = w * 0.5
    local lx = w * 0.25
    local rx = w * 0.75
    local col = render.color(100, 100, 100, 80)
    render.draw_line(math.vec2(cx, 0), math.vec2(cx, h), col)
    render.draw_line(math.vec2(lx, 0), math.vec2(lx, h), col)
    render.draw_line(math.vec2(rx, 0), math.vec2(rx, h), col)

    -- dim background
    local open_t = get_menu_open_t()
    render.draw_rect_filled(math.vec2(0, 0), math.vec2(w, h), render.color(0, 0, 0, math.floor((cfg.menu.dim_alpha or 60) * open_t)))
    local flash_a = math.floor(120 * (1 - open_t))
    if flash_a > 0 then
        render.draw_rect_filled(math.vec2(0, 0), math.vec2(w, h), render.color(255, 255, 255, flash_a))
    end

    if cfg.menu.anim then
        -- animated diagonal lines
        local spacing = 25
        local offset = (anim_time * 60) % spacing
        local line_col = render.color(120, 120, 120, 80)
        for i = -h, w + h, spacing do
            local x1 = i + offset
            local x2 = x1 + h
            local offs = {{0,0},{1,1},{-1,-1}}
            for _, off in ipairs(offs) do
                render.draw_line(math.vec2(x1 + off[1], 0 + off[2]), math.vec2(x2 + off[1], h + off[2]), line_col)
            end
        end

        -- short fading lines
        local count = 12
        for i = 1, count do
            local t = anim_time * 2 + i * 0.6
            local alpha = math.floor((math.sin(t) * 0.5 + 0.5) * 100)
            local y = (i / (count + 1)) * h
            local len = 110 + (math.sin(t * 1.3) * 30)
            local x0 = (w - len) * 0.5
            local offs = {{0,0},{1,0},{-1,0}}
            for _, off in ipairs(offs) do
                render.draw_line(math.vec2(x0, y + off[2]), math.vec2(x0 + len, y + off[2]), render.color(180, 180, 180, alpha))
            end
        end
    end
end

local function snap_to_grid(val, step)
    step = step or 10
    return math.floor(val / step + 0.5) * step
end

local function snap_to_guides(x, threshold)
    threshold = threshold or 8
    local w = render.get_width()
    local guides = {w * 0.25, w * 0.5, w * 0.75}
    for _, gx in ipairs(guides) do
        if math.abs(x - gx) <= threshold then
            return gx
        end
    end
    return x
end

local last_time = 0
local fps = 0
local wm_pos = nil
local wm_drag = false
local wm_drag_offset = math.vec2(0, 0)
local function draw_watermark(clicked)
    if not cfg.watermark.enabled then return end
    local now = time.get_real_time_since_startup()
    local dt = now - (last_time or now)
    if dt > 0 then fps = 1 / dt end
    last_time = now

    local parts = {}
    if cfg.watermark.show_fps then table.insert(parts, string.format("FPS: %.0f", fps)) end
    if cfg.watermark.show_ping then table.insert(parts, "Ping: N/A") end
    if cfg.watermark.show_time then
        local total = math.floor(now)
        local hrs = math.floor(total / 3600)
        local mins = math.floor((total % 3600) / 60)
        local secs = total % 60
        local clock_str = string.format("%02d:%02d:%02d", hrs, mins, secs)
        table.insert(parts, "Time: " .. clock_str)
    end
    if cfg.watermark.show_role then
        local roles = cfg.watermark.roles or {{name = "USER"}}
        local idx = math.max(1, math.min(#roles, cfg.watermark.role_index or 1))
        local role = roles[idx] and roles[idx].name or "USER"
        table.insert(parts, role)
    end
    if #parts == 0 then return end

    local text = table.concat(parts, "  |  ")
    local label = "Saiveni.LUA"
    local lts = render.get_text_size(label, 10)
    local ts = render.get_text_size(text, 11)
    local pad = 10
    local w = math.max(ts.x, lts.x) + pad * 2
    local h = ts.y + lts.y + 10
    if wm_pos == nil then
        wm_pos = math.vec2((render.get_width() - w) * 0.5, render.get_height() - h - 12)
    end

    local x = wm_pos.x
    local y = wm_pos.y

    if menu_state.get_is_open() then
        local m = input.get_mouse_pos()
        local lmb = input.get_mouse_button(0)
        if lmb and is_hovered(x, y, w, h) and not wm_drag then
            wm_drag = true
            wm_drag_offset = math.vec2(m.x - x, m.y - y)
        elseif not lmb then
            wm_drag = false
        end
        if wm_drag then
            wm_pos.x = snap_to_guides(snap_to_grid(m.x - wm_drag_offset.x))
            wm_pos.y = snap_to_grid(m.y - wm_drag_offset.y)
        end
    end

    local radius = 10
    local pulse = (math.sin(now * 2) * 0.5 + 0.5)
    local glow_a = math.floor(30 + 40 * pulse)
    render.draw_rect_filled(math.vec2(x, y), math.vec2(w, h), cfg.watermark.bg, radius)
    render.draw_rect(math.vec2(x, y), math.vec2(w, h), render.color(100, 100, 100, 200), radius)
    render.draw_rect(math.vec2(x - 1, y - 1), math.vec2(w + 2, h + 2), render.color(180, 180, 255, glow_a), radius + 1)
    -- moving sheen (clamped inside)
    local sheen_w = 36
    local period = (w - sheen_w)
    local t = (now * 60) % (period * 2)
    local sx = t <= period and (x + t) or (x + (period * 2 - t))
    render.draw_rect_filled(math.vec2(sx, y + 1), math.vec2(sheen_w, h - 2), render.color(220, 220, 255, math.floor(45 * pulse)), radius)
    -- label centered
    render.draw_text(math.vec2(x + (w - lts.x) * 0.5 + 1, y + 3 + 1), label, render.color(0, 0, 0, 120), 10)
    render.draw_text(math.vec2(x + (w - lts.x) * 0.5, y + 3), label, render.color(245, 245, 245, 255), 10)
    -- stats
    render.draw_text(math.vec2(x + pad + 1, y + 3 + lts.y + 2 + 1), text, render.color(0, 0, 0, 120), 11)
    render.draw_text(math.vec2(x + pad, y + 3 + lts.y + 2), text, render.color(245, 245, 245, 255), 11)
end

local function draw_button(text, x, y, w, h, clicked)
    local hovered = is_hovered(x, y, w, h)
    local radius = 6
    render.draw_rect_filled(math.vec2(x, y), math.vec2(w, h), render.color(18, 18, 18, hovered and 230 or 200), radius)
    render.draw_rect(math.vec2(x, y), math.vec2(w, h), render.color(90, 90, 90, hovered and 255 or 200), radius)
    local ts = render.get_text_size(text, 8)
    render.draw_text(math.vec2(x + (w - ts.x) * 0.5, y + (h - ts.y) * 0.5 - 1), text, render.color(230, 230, 230, 255), 8)
    if hovered and clicked then return true end
    return false
end

local function open_sound_folder()
    local path = cfg.hit_sound.folder
    if not path or #path == 0 then
        menu_state.add_notify("No folder path set", 2.5)
        return
    end
    local ok = false
    local cmd = string.format('explorer "%s"', path)
    local success, res = pcall(function()
        return os.execute(cmd)
    end)
    if success and res then
        ok = true
    end
    if not ok then
        clipboard.set(path)
        menu_state.add_notify("Open failed, path copied: " .. path, 3)
    end
end

local function distance(a, b)
    local dx = a.x - b.x
    local dy = a.y - b.y
    local dz = a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function draw_cycle(label, options, index, x, y, clicked)
    local w = 90
    local h = 14
    local radius = 5
    local left_w = 14
    local right_w = 14
    local mid_w = w - left_w - right_w
    local hovered_left = is_hovered(x, y, left_w, h)
    local hovered_right = is_hovered(x + w - right_w, y, right_w, h)

    render.draw_text(math.vec2(x, y - 14), label, render.color(225, 225, 225, 230), 8)

    render.draw_rect_filled(math.vec2(x, y), math.vec2(w, h), render.color(25, 25, 25, 220), radius)
    render.draw_rect(math.vec2(x, y), math.vec2(w, h), render.color(90, 90, 90, 200), radius)

    -- left button
    render.draw_rect_filled(math.vec2(x, y), math.vec2(left_w, h), render.color(22, 22, 22, hovered_left and 230 or 200), radius)
    render.draw_text(math.vec2(x + 3, y - 1), "<", render.color(220, 220, 220, 255), 8)

    -- right button
    render.draw_rect_filled(math.vec2(x + w - right_w, y), math.vec2(right_w, h), render.color(22, 22, 22, hovered_right and 230 or 200), radius)
    render.draw_text(math.vec2(x + w - right_w + 3, y - 1), ">", render.color(220, 220, 220, 255), 8)

    local name = options[index] and options[index].name or "-"
    local ts = render.get_text_size(name, 8)
    local tx = x + (w - ts.x) * 0.5
    local ty = y + (h - ts.y) * 0.5 - 1
    render.draw_text(math.vec2(tx, ty), name, render.color(225, 225, 225, 255), 8)

    if hovered_left and clicked then
        index = index - 1
    elseif hovered_right and clicked then
        index = index + 1
    end
    if index < 1 then index = #options end
    if index > #options then index = 1 end

    return index, y + h + 10
end

local function add_hit_log(target)
    if not cfg.hit_logs.enabled then return end
    local lp = player.get_local()
    if lp == nil or lp:is_dead() then return end
    if target == nil or target:is_dead() then return end

    local dist = distance(lp:get_base_pos(), target:get_base_pos())
    local dist_txt = string.format("%.1fm", dist)

    -- API не дает hitbox, поэтому метка зоны условная.
    local where_txt = "HIT"

    table.insert(hit_logs, 1, {
        text = where_txt .. " · " .. dist_txt,
        time = time.get_real_time_since_startup(),
        color = cfg.hit_logs.text_color
    })

    if #hit_logs > cfg.hit_logs.max_entries then
        table.remove(hit_logs)
    end
end

local function draw_pill(x, y, w, h, color, alpha, blur_layers)
    local round = h * 0.5
    local base_color = render.color(color.r, color.g, color.b, alpha)

    -- Faux blur: layered translucent grow
    local layers = math.max(1, math.floor(blur_layers))
    for i = layers, 1, -1 do
        local grow = i * 1.5
        local a = math.floor(alpha * (i / (layers * 2)))
        render.draw_rect_filled(
            math.vec2(x - grow, y - grow),
            math.vec2(w + grow * 2, h + grow * 2),
            render.color(10, 10, 10, a),
            round + grow
        )
    end

    -- Main pill
    render.draw_rect_filled(math.vec2(x, y), math.vec2(w, h), cfg.hit_logs.bg_color, round)
    render.draw_rect(math.vec2(x, y), math.vec2(w, h), base_color, round)

    -- Accent line on the left
    local accent_w = 4
    render.draw_rect_filled(math.vec2(x, y), math.vec2(accent_w, h), render.color(cfg.hit_logs.accent_color.r, cfg.hit_logs.accent_color.g, cfg.hit_logs.accent_color.b, alpha), round)
end

local function play_hit_sound()
    if not cfg.hit_sound.enabled then return end
    local sounds = cfg.hit_sound.sounds
    local idx = cfg.hit_sound.selected or 1
    local entry = sounds[idx] or sounds[1]
    if entry and entry.path and #entry.path > 0 then
        sound.play_sound(entry.path)
    end
end

local function spawn_lightning(target)
    if not cfg.lightning.enabled then return end
    if target == nil or target:is_dead() then return end
    local head = target:get_bone_pos(47)
    if head == nil then return end

    table.insert(lightning_hits, {
        head = head,
        time = time.get_real_time_since_startup()
    })
end

local function draw_lightning()
    if not cfg.lightning.enabled then return end
    if #lightning_hits == 0 then return end

    local now = time.get_real_time_since_startup()
    local colors = cfg.lightning.colors
    local base_color = (colors and colors[cfg.lightning.selected_color or 1] and colors[cfg.lightning.selected_color or 1].col) or render.color(120, 200, 255, 255)
    local cr, cg, cb, ca = base_color.r, base_color.g, base_color.b, base_color.a
    local i = 1
    while i <= #lightning_hits do
        local hit = lightning_hits[i]
        local life = now - hit.time
        if life > cfg.lightning.duration then
            table.remove(lightning_hits, i)
        else
            local fade = 1 - (life / cfg.lightning.duration)
            local alpha = math.floor(fade * ca)
            local top = math.vec3(hit.head.x, hit.head.y + cfg.lightning.height, hit.head.z)

            local function rand_offset(scale)
                return (math.random() * 2 - 1) * scale
            end

            local strands = 3
            for strand = 1, strands do
                local prev3d = top
                for s = 1, cfg.lightning.segments do
                    local t = s / cfg.lightning.segments
                    local jitter = cfg.lightning.jitter * (1 - t)
                    local pos3d = math.vec3(
                        hit.head.x + rand_offset(jitter) * (1 + strand * 0.15),
                        hit.head.y + cfg.lightning.height * (1 - t) + rand_offset(jitter * 0.6),
                        hit.head.z + rand_offset(jitter) * (1 + strand * 0.15)
                    )

                    local p1 = camera.world_to_screen(prev3d)
                    local p2 = camera.world_to_screen(pos3d)
                    if p1 and p2 then
                        local offsets = {
                            {0, 0},
                            {1, 1}, {-1, -1},
                            {2, 0}, {-2, 0}, {0, 2}, {0, -2},
                            {3, 0}, {-3, 0}, {0, 3}, {0, -3}
                        }
                        for _, off in ipairs(offsets) do
                            local ox, oy = off[1], off[2]
                            local a = (ox == 0 and oy == 0) and alpha or math.floor(alpha * 0.7)
                            render.draw_line(math.vec2(p1.x + ox, p1.y + oy), math.vec2(p2.x + ox, p2.y + oy), render.color(cr, cg, cb, a))
                        end
                    end
                    prev3d = pos3d
                end
            end
            i = i + 1
        end
    end
end

local function draw_checkbox(label, value, x, y, clicked)
    local size = 10
    local radius = 6
    local hovered = is_hovered(x, y, size + 6 + render.get_text_size(label, 10).x, size)

    render.draw_rect_filled(math.vec2(x, y), math.vec2(size, size), render.color(22, 22, 22, 220), radius)
    render.draw_rect(math.vec2(x, y), math.vec2(size, size), render.color(110, 110, 110, hovered and 255 or 200), radius)
    if value then
        render.draw_rect_filled(math.vec2(x + 3, y + 3), math.vec2(size - 6, size - 6), render.color(180, 180, 180, 230), radius - 2)
    end

    render.draw_text(math.vec2(x + size + 6, y - 1), label, render.color(225, 225, 225, 255), 8)

    if hovered and clicked then
        value = not value
    end
    return value, y + size + 14
end

local function draw_slider(label, value, min_val, max_val, x, y, id, format)
    local w = 90
    local h = 5
    local handle = 7
    local radius = 8
    local btn = 12
    local step = 2
    local hovered = is_hovered(x, y - handle * 0.5, w, handle)
    local m = input.get_mouse_pos()
    local lmb = input.get_mouse_button(0)
    local click_once = lmb and not prev_lmb

    if lmb and hovered and not is_dragging_slider then
        is_dragging_slider = true
        dragging_slider_id = id
    end

    if is_dragging_slider and dragging_slider_id == id then
        local rel = math.max(0, math.min(w, m.x - x))
        value = min_val + (rel / w) * (max_val - min_val)
        if not lmb then
            is_dragging_slider = false
            dragging_slider_id = ""
        end
    end

    local t = (value - min_val) / (max_val - min_val)
    local fill_w = w * t

    render.draw_text(math.vec2(x, y - 16), label, render.color(225, 225, 225, 230), 10)
    render.draw_rect_filled(math.vec2(x, y), math.vec2(w, h), render.color(25, 25, 25, 220), radius)
    render.draw_rect_filled(math.vec2(x, y), math.vec2(fill_w, h), render.color(110, 110, 110, 220), radius)

    local hx = x + fill_w - handle * 0.5
    render.draw_rect_filled(math.vec2(hx, y - handle * 0.25), math.vec2(handle, handle), render.color(28, 28, 28, 240), radius)
    render.draw_rect(math.vec2(hx, y - handle * 0.25), math.vec2(handle, handle), render.color(130, 130, 130, 255), radius)

    local val_text = string.format(format or "%.1f", value)
    render.draw_text(math.vec2(x + w + 6, y - 3), val_text, render.color(220, 220, 220, 255), 8)

    return value, y + 30
end

local function draw_menu(clicked)
    if not menu_state.get_is_open() then return end

    local mw = 360
    local mh = 475
    if menu_pos == nil then
        menu_pos = math.vec2((render.get_width() - mw) * 0.5, render.get_height() * 0.05)
    end
    local m = input.get_mouse_pos()
    local lmb = input.get_mouse_button(0)

    if lmb and clicked and is_hovered(menu_pos.x, menu_pos.y, mw, 40) then
        dragging_menu = true
        drag_offset = math.vec2(m.x - menu_pos.x, m.y - menu_pos.y)
    elseif not lmb then
        dragging_menu = false
    end

    if dragging_menu then
        menu_pos.x = m.x - drag_offset.x
        menu_pos.y = m.y - drag_offset.y
    end

    local x = menu_pos.x
    local y = menu_pos.y
    local radius = 18

    -- Card with subtle shadow
    local shadow_alpha = 60
    render.draw_rect_filled(math.vec2(x - 4, y - 4), math.vec2(mw + 8, mh + 8), render.color(0, 0, 0, shadow_alpha), radius + 6)
    render.draw_rect_filled(math.vec2(x, y), math.vec2(mw, mh), render.color(18, 18, 18, 230), radius)
    render.draw_rect(math.vec2(x, y), math.vec2(mw, mh), render.color(80, 80, 80, 200), radius)
    local panel_glow = math.floor(50 * get_menu_open_t())
    render.draw_rect(math.vec2(x - 3, y - 3), math.vec2(mw + 6, mh + 6), render.color(180, 180, 220, panel_glow), radius + 3)

    -- Header
    local title = "SaiveniLUA"
    local ts = render.get_text_size(title, 14)
    render.draw_text(math.vec2(x + (mw - ts.x) * 0.5, y + 12), title, render.color(235, 235, 235, 255), 14)
    render.draw_rect_filled(math.vec2(x + 16, y + 34), math.vec2(mw - 32, 1), render.color(90, 90, 90, 180))

    local cy = y + 44
    local tab_h = 22
    local tab_w = 110
    local tx = x + 16
    for i, tab in ipairs(menu_tabs) do
        local hovered = is_hovered(tx, cy, tab_w, tab_h)
        local active = (menu_tab == i)
        render.draw_rect_filled(math.vec2(tx, cy), math.vec2(tab_w, tab_h), render.color(30, 30, 30, active and 230 or 180), 6)
        render.draw_rect(math.vec2(tx, cy), math.vec2(tab_w, tab_h), render.color(90, 90, 90, hovered and 255 or 200), 6)
        local ts = render.get_text_size(tab.name, 11)
        render.draw_text(math.vec2(tx + (tab_w - ts.x) * 0.5, cy + (tab_h - ts.y) * 0.5 - 1), tab.name, render.color(230, 230, 230, 255), 11)
        if hovered and clicked then
            menu_tab = i
        end
        tx = tx + tab_w + 6
    end
    cy = cy + tab_h + 8

    if menu_tab == 1 then
        cfg.hit_logs.enabled, cy = draw_checkbox("Enable", cfg.hit_logs.enabled, x + 16, cy, clicked)
        cfg.hit_logs.duration, cy = draw_slider("Duration (s)", cfg.hit_logs.duration, 1, 8, x + 16, cy, "dur", "%.1f")
        cfg.hit_logs.offset, cy = draw_slider("Offset (px)", cfg.hit_logs.offset, -50, 200, x + 16, cy, "offset", "%.0f")
        cfg.hit_logs.blur_strength, cy = draw_slider("Blur layers", cfg.hit_logs.blur_strength, 1, 12, x + 16, cy, "blur", "%.0f")
        cfg.hit_logs.max_entries, cy = draw_slider("Max entries", cfg.hit_logs.max_entries, 1, 6, x + 16, cy, "max", "%.0f")
        cy = cy + 4
        cfg.hit_flash.enabled, cy = draw_checkbox("Hit flash", cfg.hit_flash.enabled, x + 16, cy, clicked)
        cfg.hit_flash.duration, cy = draw_slider("Flash dur (s)", cfg.hit_flash.duration, 0.5, 2.5, x + 32, cy, "flash_dur", "%.2f")
        cy = cy + 2
        cfg.target_esp.enabled, cy = draw_checkbox("Target line", cfg.target_esp.enabled, x + 16, cy, clicked)
        cfg.target_esp.duration, cy = draw_slider("T.duration", cfg.target_esp.duration, 0.5, 5.0, x + 32, cy, "t_dur", "%.2f")
        cfg.target_esp.line, cy = draw_checkbox("T.line", cfg.target_esp.line, x + 32, cy, clicked)
        cy = cy + 2
        cfg.hit_sound.enabled, cy = draw_checkbox("Hit sound (hit.wav)", cfg.hit_sound.enabled, x + 16, cy, clicked)
        cfg.hit_sound.selected, cy = draw_cycle("Sound", cfg.hit_sound.sounds, cfg.hit_sound.selected, x + 16, cy, clicked)
        if draw_button("Open folder", x + 16, cy, 110, 20, clicked) then
            open_sound_folder()
        end
        if draw_button("Refresh", x + 136, cy, 80, 20, clicked) then
            refresh_sound_list()
        end
        if draw_button("Test sound", x + 222, cy, 90, 20, clicked) then
            play_hit_sound()
        end
    elseif menu_tab == 2 then
        cfg.lightning.enabled, cy = draw_checkbox("Lightning hit", cfg.lightning.enabled, x + 16, cy, clicked)
        cfg.lightning.duration, cy = draw_slider("L.duration (s)", cfg.lightning.duration, 0.2, 1.8, x + 16, cy, "l_dur", "%.2f")
        cfg.lightning.height, cy = draw_slider("L.height", cfg.lightning.height, 4.0, 24.0, x + 16, cy, "l_h", "%.1f")
        cfg.lightning.segments, cy = draw_slider("L.segments", cfg.lightning.segments, 8, 40, x + 16, cy, "l_seg", "%.0f")
        cfg.lightning.jitter, cy = draw_slider("L.jitter", cfg.lightning.jitter, 0.1, 1.5, x + 16, cy, "l_j", "%.2f")
        cfg.lightning.selected_color, cy = draw_cycle("L.color", cfg.lightning.colors, cfg.lightning.selected_color, x + 16, cy, clicked)
    else
        cfg.watermark.enabled, cy = draw_checkbox("Watermark", cfg.watermark.enabled, x + 16, cy, clicked)
        cfg.watermark.show_fps, cy = draw_checkbox("Show FPS", cfg.watermark.show_fps, x + 32, cy, clicked)
        cfg.watermark.show_ping, cy = draw_checkbox("Show Ping", cfg.watermark.show_ping, x + 32, cy, clicked)
        cfg.watermark.show_time, cy = draw_checkbox("Show Time", cfg.watermark.show_time, x + 32, cy, clicked)
        cfg.watermark.show_role, cy = draw_checkbox("Show Role", cfg.watermark.show_role, x + 32, cy, clicked)
        cy = cy + 8
        cfg.menu.dim_alpha, cy = draw_slider("Dim alpha", cfg.menu.dim_alpha, 0, 150, x + 16, cy, "dim_alpha", "%.0f")
        cfg.menu.anim, cy = draw_checkbox("Menu anim", cfg.menu.anim, x + 16, cy, clicked)
        if draw_button("Save session", x + 16, cy, 120, 20, clicked) then
            save_temp_cfg()
        end
        if draw_button("Load session", x + 146, cy, 120, 20, clicked) then
            load_temp_cfg()
        end
    end
end

local function draw_hit_logs()
    if not cfg.hit_logs.enabled then return end

    if log_anchor == nil then
        log_anchor = math.vec2(render.get_width() * 0.5, render.get_height() * 0.5)
    end

    local now = time.get_real_time_since_startup()
    local cx = log_anchor.x
    local cy_base = log_anchor.y
    local cy = cy_base + cfg.hit_logs.offset
    local font_size = 12

    -- dragging anchor when menu open
    if menu_state.get_is_open() then
        local dummy_w = 180
        local dummy_h = 24
        local rx = cx - dummy_w * 0.5
        local ry = cy_base - dummy_h * 0.5
        local m = input.get_mouse_pos()
        local lmb = input.get_mouse_button(0)
        if lmb and is_hovered(rx, ry, dummy_w, dummy_h) and not log_dragging then
            log_dragging = true
            log_drag_offset = math.vec2(m.x - cx, m.y - cy_base)
        elseif not lmb then
            log_dragging = false
        end
        if log_dragging then
            log_anchor.x = snap_to_guides(snap_to_grid(m.x - log_drag_offset.x))
            log_anchor.y = snap_to_grid(m.y - log_drag_offset.y)
            cx = log_anchor.x
            cy_base = log_anchor.y
            cy = cy_base + cfg.hit_logs.offset
        end

        render.draw_rect_filled(math.vec2(rx, ry), math.vec2(dummy_w, dummy_h), render.color(30, 30, 30, 120), 6)
        render.draw_rect(math.vec2(rx, ry), math.vec2(dummy_w, dummy_h), render.color(90, 90, 90, 200), 6)
        local t = "Hit log anchor"
        local ts = render.get_text_size(t, 10)
        render.draw_text(math.vec2(rx + (dummy_w - ts.x) * 0.5, ry + (dummy_h - ts.y) * 0.5 - 1), t, render.color(220, 220, 220, 220), 10)
    end

    -- prune expired
    local i = 1
    while i <= #hit_logs do
        if now - hit_logs[i].time > cfg.hit_logs.duration then
            table.remove(hit_logs, i)
        else
            i = i + 1
        end
    end

    if #hit_logs == 0 then return end

    -- layout horizontally centered
    local widths = {}
    local total_w = 0
    local h = 24
    for idx, log in ipairs(hit_logs) do
        local ts = render.get_text_size(log.text, font_size)
        local w = ts.x + 28
        widths[idx] = w
        total_w = total_w + w
    end
    local gap = 10
    total_w = total_w + gap * (#hit_logs - 1)

    local start_x = cx - total_w * 0.5
    for idx, log in ipairs(hit_logs) do
        local life = now - log.time
        local fade = 1 - (life / cfg.hit_logs.duration)
        local alpha = math.floor(fade * 255)
        local w = widths[idx]
        local bounce = math.max(0, 1 - life * 5)
        local grow = 1 + 0.06 * bounce
        local gw = w * grow
        local gx = start_x - (gw - w) * 0.5
        local gy = cy - (h * (grow - 1)) * 0.5
        draw_pill(gx, gy, gw, h, log.color, alpha, cfg.hit_logs.blur_strength)
        local glow_a = math.floor(alpha * 0.35)
        render.draw_rect_filled(math.vec2(gx - 2, gy - 2), math.vec2(gw + 4, h + 4), render.color(log.color.r, log.color.g, log.color.b, glow_a), h * 0.5 + 4)
        render.draw_text(math.vec2(gx + 12, gy + 5), log.text, render.color(log.color.r, log.color.g, log.color.b, alpha), font_size)
        start_x = start_x + w + gap
    end
end

register_callback("on_frame", function()
    local lmb = input.get_mouse_button(0)
    local clicked = lmb and not prev_lmb
    prev_lmb = lmb

    anim_time = anim_time + time.get_delta_time()

    if draw_loading() then return end

    draw_guides()
    if not sounds_loaded then
        refresh_sound_list()
        sounds_loaded = true
    end
    draw_hit_logs()
    draw_hit_flash()
    draw_target_marker()
    draw_lightning()
    draw_watermark(clicked)
    draw_menu(clicked)
end)

register_callback("on_player_attacked", function(target)
    add_hit_log(target)
    add_hit_flash()
    play_hit_sound()
    spawn_lightning(target)
end)