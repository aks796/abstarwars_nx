-- absw_ctl.lua -- the Switch controller bridge, inside Angry Birds Star Wars' Lua.
--
-- absw_lua.c loads this once per Lua universe (it defines the global table
-- __absw) and then, once per game update, calls
--     __absw.frame(cmd, px, py, zoom, flags, focus, reveal)
-- from inside the game's own Lua (a math.* call of the game's). It reads the
-- game's globals -- the same ones its touch code reads -- and returns what the
-- port's controls need as one line of tokens:
--     game mode sw sh ready bx by lx ly pull aiming special tx ty sig req
--     fstate clock lkey flags n, then n items:
--     x y w h ax ay shape prio id vis dis key role spr
-- (positions are fractions of the game's screen, -1 when absent; tx ty = a
-- button for the port to touch; sig names the screen or popup on top; req =
-- lines for the log ('note:...'), comma-separated, '-' for nothing; fstate =
-- the focused button as drawn now, id:scale:pu:pv in thousandths (a button
-- held down by a finger grows about its pivot, pu pv in its box), '-' none;
-- clock = the game's own clock; lkey = in a level, the key of its button on
-- its episode's page (the focus comes back there), 0 none; flags: 1 the pause
-- page is on top, 2 a page is turning, 4 the main menu, 8 a slider of the
-- main menu is open, 16 the screen has pages, 32 it is turning toward the
-- focused button, 128 the level's own menu (power-ups, the Mighty Falcon: '-'
-- / B close it), 256 a screen to tap anywhere (a tutorial, a comic: A taps
-- it), 512 the episodes' carousel gliding under the controller (A waits);
-- special: 1 a flying bird's power unused, 2 one aimed where it is
-- touched (Han Solo's and Lando's blasters, Leia's gravity ray, Obi-Wan's
-- Force push); for items: ax, ay = where to tap, shape 1 round (+2 a card of
-- the episode strip: a push along it stays on it; +4 the world in the middle
-- of the episodes' carousel: no ring, left / right turn the carousel), prio = how good a first
-- focus it is, id = the same item across updates, vis = 0 when it is off the
-- screen (another page), dis = 1 a locked button, key = the same button when
-- its screen is made again, role = 0 a button, 1 the screen's back / close
-- button (B presses it), 2 / 3 page arrows (L / R; not focus stops), spr =
-- its picture SPRITE:flip or '-' (the focus ring follows its outline). In:
-- flags 1 items wanted, 2 the log, 4 the focused button's state wanted, 8 the
-- free shop, 16 a finger is on the screen, 32 a button was pressed; focus =
-- the focused item's id (0: none), reveal = the item a push put the focus on,
-- off the screen (its page turns to it). The script also carries out the
-- camera, pause, restart, paging and slider requests.
--
-- What it reads (Star Wars 1.5.11's scripts: the Angry Birds Space 2.x
-- generation -- research/research_level.md and research_menus.md):
--   the screen  one root, menuManager.currentRoot: the GameScene frame for
--               the main menu, the episode selection, a level selection,
--               the credits and every level (each a physics level of
--               levelName; the menus' buttons are frames following physics
--               objects); popups, the shop, a level's end are pushed onto it
--               as its last children; ui.Frame.onPointerEvent hands a child
--               (x - self.x, y - self.y), topmost first, visible and active
--               only. ScallableButton (the menus' buttons) hit-tests its
--               sprite's w, h about its pivot times its scale (times
--               worldScale and its block's scale inWorld, times hitAreaScale);
--               a locked level / episode is disabled = true (it still answers
--               a touch: a click and nothing)
--   pages       the episode selection's and level selections' pages are the
--               level's cameras (originalCameras; currentCamera and
--               cameraAnimationSlider show two at a time): a button's page is
--               the camera nearest its object; pages are turned as Angry
--               Birds Space's port turns them (changeCameras, the slider
--               eased from one to the next)
--   the level   GameScene.update: levelStartPosition (the slingshot),
--               currentBirdName / objects.world[name], birdReady,
--               selectedBird, flyingBird, birdSpecialtyAvailable; a touch
--               within shootRange of the bird grabs it, the band follows the
--               finger through the aiming aid (g_aimingAidCursor.cursorToUse,
--               0.1 s behind the finger -- not the controller's), and a
--               release more than 3 units from the slingshot shoots; the
--               shot's power grows up to 10 units (limitDragVector)
--   the camera  doItAllCamera: cameraAnimationSlider runs 0 (the slingshot's
--               camera) to 1 (the castle's); currentZoomedScale the zoom
--   the HUD     the root's pauseButton, MEButton, PowerupSlider, and gameHud
--               (ui.GameHud) holding pausePage (ui.PausePage);
--               togglePausePage(), gameHud:returnToGame(); a restart is
--               EID_LEVEL_RESTART_CLICKED
--   the shop    the old Fusion store: natives iapGetItemCount / iapGetItemAt
--               / iapBuyItem, answered by inAppPurchaseBuyCallback
-- Every access to the game is guarded: a missing global or a changed
-- function makes this report less, never break the game. From Angry Birds
-- Forever's and Seasons' ports (abf_ctl.lua, abse_ctl.lua: the report, the
-- focus machinery) and Angry Birds Space's (abs_ctl.lua: camera pages, the
-- camera, the aim). MIT.

local A = {}
__absw = A

local type, pcall, tostring, tonumber, pairs, ipairs, getmetatable, setmetatable = type, pcall, tostring,
  tonumber, pairs, ipairs, getmetatable, setmetatable
local rawget, rawset, getfenv, setfenv, real_G = rawget, rawset, getfenv, setfenv, _G
local sfind, slower, supper, sfmt, ssub = string.find, string.lower, string.upper, string.format, string.sub

-- The game's scripts do not keep their globals in the Lua state's globals
-- table: the engine gives gamelogic.lua an environment of its own (`this`;
-- the real globals hold it as `gamelua`, which the menus use). This script
-- reads the game's names through ENV: the game's environment first, then the
-- state's globals; it writes the game's globals with gset (an assignment here
-- would land in ENV). While __absw.frame runs, a name read is kept for the
-- rest of it (NONE: kept as missing); the hooks this script puts into the
-- game run in the game's own update and read afresh (GC.live false).
local GAME -- the game's environment, once found
local frame_no = 0
local GC = {c = {}, at = -1, none = {}, live = false, idx = function(g, k) return g[k] end}
local ENV = setmetatable({}, {__index = function(_, k)
  if GC.live then
    if GC.at ~= frame_no then
      GC.c, GC.at = {}, frame_no
    else
      local c = GC.c[k]
      if c ~= nil then
        if c == GC.none then return nil end
        return c
      end
    end
  end
  local g = GAME
  local v
  if g then
    v = rawget(g, k)
    if v == nil then
      local mt = getmetatable(g)
      if mt and mt.__index then
        local ok, v2 = pcall(GC.idx, g, k)
        if ok then v = v2 end
      end
    end
  end
  if v == nil then v = rawget(real_G, k) end
  if GC.live then
    if v == nil then GC.c[k] = GC.none else GC.c[k] = v end
  end
  return v
end})
setfenv(1, ENV)

local function gset(k, v)
  if GAME then rawset(GAME, k, v) end
  GC.c[k] = nil
end
-- after a game function that sets the cameras (changeCameras): read afresh
local function camera_changed()
  GC.c.currentCamera, GC.c.cameraAnimationSlider, GC.c.cameraAnimationSliderTarget = nil, nil, nil
end

local function find_game()
  local gl = rawget(real_G, 'gamelua')
  if type(gl) == 'table' and type(rawget(gl, 'menuManager')) == 'table' then return gl, 0 end
  for lvl = 2, 24 do
    -- (a level that was a tail call has no environment: skip it; the stack
    -- ends at "invalid level")
    local ok, e = pcall(getfenv, lvl)
    if not ok and sfind(tostring(e), 'invalid level', 1, true) then break end
    if ok and type(e) == 'table' and e ~= real_G and type(rawget(e, 'menuManager')) == 'table' then
      return e, lvl
    end
  end
  if type(rawget(real_G, 'menuManager')) == 'table' then return real_G, 0 end
  return nil
end
local concat = table.concat
local mabs, mmin, mmax, mexp, msqrt = math.abs, math.min, math.max, math.exp, math.sqrt

local MODE_MENU, MODE_AIM, MODE_FLIGHT, MODE_WAIT, MODE_PAUSED, MODE_ENDED = 1, 2, 3, 4, 5, 6
-- (tables, not locals: the main chunk is near Lua 5.1's 200 locals)
-- (a command may carry a number: cmd + n * 256 -- a carousel turn's time in ms)
local CMD = {SLING = 1, CASTLE = 2, PAUSE = 3, RESTART = 4, PAGE_NEXT = 5, PAGE_PREV = 6, POWERUPS = 7,
             CLOSE_SIDE = 8, CAMERA_DEFAULT = 9, SPIN_LEFT = 10, SPIN_RIGHT = 11}
local FLAG = {PAUSE_PAGE = 1, TURNING = 2, MAIN_MENU = 4, SIDE_OPEN = 8, PAGED = 16, REVEALING = 32, CREDITS = 64,
              HUD_MENU = 128, TAP_ANYWHERE = 256, GLIDING = 512, FULL_SCAN = 1024}
local ROLE_BUTTON, ROLE_BACK, ROLE_PREV, ROLE_NEXT, ROLE_TAB_PREV, ROLE_TAB_NEXT = 0, 1, 2, 3, 4, 5
-- in: flags from the port
local IN = {ITEMS = 1, LOG = 2, FSTATE = 4, FREE_SHOP = 8, TOUCH = 16, INPUT = 32}
local function bit(v, b) return v % (b + b) >= b end

local function num(v)
  if type(v) == 'number' then return v end
  return nil
end

local function call(f, ...)
  if type(f) ~= 'function' then return nil end
  local ok, r, r2 = pcall(f, ...)
  if ok then return r, r2 end
  return nil
end

local function screen_w()
  local w = num(screenWidth)
  if w and w > 0 then return w end
  return 1280
end

local function screen_h()
  local h = num(screenHeight)
  if h and h > 0 then return h end
  return 720
end

local function p2s(x, y)
  if type(physicsToScreenTransform) ~= 'function' then return nil end
  local ok, sx, sy = pcall(physicsToScreenTransform, x, y)
  if ok and type(sx) == 'number' and type(sy) == 'number' then return sx, sy end
  return nil
end

local function frame_dt()
  local dt = num(g_dt) or 1 / 60
  if dt <= 0 or dt > 0.1 then dt = 1 / 60 end
  return dt
end

local touch_now = false -- a finger is on the screen (this update)
local reqs = {}
local function note(s) reqs[#reqs + 1] = 'note:' .. tostring(s):gsub('[^%w_:%.%-;=+]', '_') end
-- The moment-to-moment log (each screen's buttons, page turns, the camera):
-- only with config.ini [debug] log_lua, for bug reports.
local verbose = false
local function vnote(s) if verbose then note(s) end end
-- a name for the log: letters, digits and dots
local function lname(v) return (ssub(tostring(v), 1, 28):gsub('[^%w]', '.')) end

-- With [debug] log_lua, where an update's time goes (os.clock: the
-- monotonic clock), every 10 s: PROF.mark(name) closes the section up to
-- here.
local PROF = {t = {}, last = 0, at = 0, n = 0, on = false}
local oclock = os and os.clock
function PROF.start()
  PROF.on = verbose and oclock ~= nil
  if PROF.on then PROF.last = oclock() end
end
function PROF.mark(name)
  if not PROF.on then return end
  local now = oclock()
  PROF.t[name] = (PROF.t[name] or 0) + (now - PROF.last)
  PROF.last = now
end
function PROF.report()
  if not PROF.on then return end
  PROF.n = PROF.n + 1
  if PROF.n < 600 then return end
  local parts = {}
  for k, v in pairs(PROF.t) do parts[#parts + 1] = sfmt('%s=%.3f', k, v * 1000 / PROF.n) end
  table.sort(parts)
  note('profile, ms an update: ' .. concat(parts, ';'))
  PROF.t, PROF.n = {}, 0
end

-- ------------------------------------------------------------ the UI tree
local function mm() if type(menuManager) == 'table' then return menuManager end end

-- the one root (the GameScene frame, or a scene of its own: the trophy room)
local function root_page()
  local m = mm()
  local r = m and m.currentRoot
  if type(r) == 'table' then return r end
  return nil
end

-- the menu manager is between screens: a scene changing (the root swapped
-- on the next update), or input off (a tutorial's sweep)
local function busy()
  local m = mm()
  if not m then return true end
  return m.sceneChanging == true or m.queudRoot ~= nil or type(m.currentRoot) ~= 'table' or m.allowInput == false
end

local function base_handler()
  if type(ui) == 'table' and type(ui.Frame) == 'table' then return ui.Frame.onPointerEvent end
  return nil
end

-- (ui.Frame.onPointerEvent passes touches only to children visible and
-- active, both true)
local function live(f)
  return type(f) == 'table' and f.visible == true and f.active == true
end

-- a frame that answers pointer events itself (a button of some kind)
local function handles(f, base)
  local h = f.onPointerEvent
  return type(h) == 'function' and h ~= base
end

-- a direct child by name (the game's getChild searches every descendant
-- when it is not one: the whole tree, each update -- round 1's slow menus)
local function child(f, name)
  if type(f) ~= 'table' then return nil end
  local ch = f.children
  if type(ch) == 'table' then
    for i = #ch, 1, -1 do
      local c = ch[i]
      if type(c) == 'table' and c.name == name then return c end
    end
  end
  return nil
end

-- the class (or one it is made from) is c
local function is_a(f, c)
  if type(c) ~= 'table' then return false end
  local m = getmetatable(f)
  for _ = 1, 6 do
    if m == nil then return false end
    if m == c then return true end
    local mi = rawget(m, '__index')
    if mi == c then return true end
    m = getmetatable(m)
  end
  return false
end

-- the screens (levelName: the level, or menu level, the root shows) -- once
-- an update (the scan asks for each button)
local ML = {at = -1}
local function menu_level()
  if ML.at == frame_no then return ML.v end
  local ln = levelName
  local v
  if ln == 'LevelSelection' then
    v = 'levels'
  elseif type(ln) == 'string' and sfind(ln, '^EpisodeSelection') then
    v = 'episodes'
  elseif ln == 'MainMenu' then
    v = 'main'
  elseif ln == 'Credits' then
    v = 'credits'
  end
  ML.at, ML.v = frame_no, v
  return v
end

local function in_level()
  local r = root_page()
  if not r or r.name ~= 'GameScene' then return false end
  return call(isInGameMode) == true
end

local function names_of(f)
  return slower(tostring(f.originalReturnValue or f.returnValue or '') .. ' ' .. tostring(f.name or '') .. ' ' ..
                tostring(f.image or f.enabledImage or ''))
end

-- how good a first focus a button is
-- (links, ads and the Toons TV channel last; the pause page: Restart first;
-- a level's end: Next)
local PRIO = {
  {'facebook', 0}, {'twitter', 0}, {'channel', 0}, {'url_button', 0}, {'open_ad_link', 0}, {'show_video', 0},
  {'buttonrestart', 10},
  {'next_level', 9}, {'next_screen', 9},
  {'goto_episode_selection', 8}, -- the main menu's Play
  {'claim', 9}, {'_ok', 8}, {'ok_', 8}, {'play', 8}, {'next', 8}, {'continue', 8},
  {'resume', 8}, {'confirm', 8}, {'accept', 8}, {'collect', 8}, {'yes', 7}, {'restart', 5}, {'retry', 5},
  {'close', 1}, {'exit', 1}, {'back', 1}, {'cancel', 1}, {'shop', 1},
}
-- the game's own pick on a page of levels or episodes (the newest open level,
-- the episode the screen opens on): over any other button there
local PICK = 9

-- the level selection's buttons (LevelButton: GOTO_LEVEL, its object's
-- startNumber, disabled when locked); the level's name
local function level_of(f)
  local po = f.physicsObject
  local n = type(po) == 'table' and num(po.startNumber)
  local ac = actions
  local ml = type(ac) == 'table' and ac.myLevels
  local fl = type(ml) == 'table' and currentFolder and ml[currentFolder]
  if n and type(fl) == 'table' and type(fl[n]) == 'string' then return fl[n], n end
  return nil, n
end

-- A level selection's newest open level (the open GOTO_LEVEL button with the
-- highest startNumber): the first focus there -- found once an update.
local newest_of = {at = -1}
local function newest_level()
  if newest_of.at == frame_no then return newest_of.b end
  local best, bk
  local r = root_page()
  local ch = r and r.children
  if type(ch) == 'table' then
    for i = 1, #ch do
      local f = ch[i]
      if type(f) == 'table' and f.returnValue == 'GOTO_LEVEL' and f.disabled ~= true then
        local _, n = level_of(f)
        if n and (not bk or n > bk) then best, bk = f, n end
      end
    end
  end
  newest_of.at, newest_of.b = frame_no, best
  return best
end

local cumulative_scale -- (below: the scales above a frame)
local CP -- (below: the camera pages)
local SC -- (below: the scan's facts and the modal frames)

-- the level's own menu ('-': the power-ups, the Mighty Falcon): its first
-- focus is the first power-up
local hud_menu -- (below)
local function hud_prio(f)
  local n = slower(tostring(f.name or ''))
  if f.returnValue == 'ACTIVATE_POWERUP' then return 8 end
  if n == 'mebutton' then return 6 end
  return 1
end

-- by its names alone (what the scan keeps for each button) -- once per
-- name: a button's names matched against every word of PRIO was most of a
-- full scan's time (round 1)
local NP_CACHE = {}
local function name_prio(f)
  local s = names_of(f)
  local c = NP_CACHE[s]
  if c then return c end
  c = 3
  for _, p in ipairs(PRIO) do
    if sfind(s, p[1], 1, true) then
      c = p[2]
      break
    end
  end
  NP_CACHE[s] = c
  return c
end

-- np: name_prio(f), when the caller has it
local function prio_of(f, np)
  if hud_menu and hud_menu.on then return hud_prio(f) end
  -- (the exit prompt's confirm quits the game; an ad's video cannot play)
  local ev = events
  if type(ev) == 'table' and ev.EID_EXIT_CONFIRMED ~= nil and f.returnValue == ev.EID_EXIT_CONFIRMED then return 0 end
  if f.returnValue == 'WATCH_AD' then return 0 end
  local ml = menu_level()
  if ml == 'levels' and f.returnValue == 'GOTO_LEVEL' and f.disabled ~= true and newest_level() == f then return PICK end
  if ml == 'episodes' and f.episodeName ~= nil and CP.opened_on and CP.page_of(f) == CP.opened_on then return PICK end
  return np or name_prio(f)
end

-- The frame's box (its rest box, as the game hit-tests it) in its parent's
-- coordinates, and where to touch it.
--   A picture (ui.Image and the buttons made from it) is drawn with its
-- sprite's pivot at (x, y); its w, h, px, py are the sprite's (setImage:
-- res.getSpriteBounds / getSpritePivot). ImageButton.hitTest takes them times
-- its own scale; ScallableButton.hitTest (the menus' buttons, the level and
-- episode buttons) times its scale and hitAreaScale, and for a button in the
-- world (inWorld: it follows a physics object) times worldScale and its
-- block's scale too. A ScallableButton held down grows (scaleX up to
-- maxScale): its rest box is the one at minScale. A frame's offsets are not
-- scaled by the frames above it (Frame.draw / onPointerEvent).
--   An episode's planet is hit-tested at 0.8 of its picture (hitAreaScale):
-- the ring goes round the picture (the box without it).
local good_box = setmetatable({}, {__mode = 'k'})
local function box(f)
  local x, y = num(f.x) or 0, num(f.y) or 0
  local w, h = num(f.w) or 0, num(f.h) or 0
  if (w <= 0 or h <= 0) and type(f.image) == 'string' and f.image ~= '' and type(res) == 'table' then
    local bw, bh = call(res.getSpriteBounds, f.image)
    w, h = num(bw) or 0, num(bh) or 0
  end
  if w > 0 and h > 0 then
    local sx, sy = num(f.scaleX) or 1, num(f.scaleY) or 1
    local mn = num(f.minScale)
    if mn and mn > 0 and num(f.maxScale) then
      -- (held down it grows: the box at rest)
      sx = sx >= 0 and mn or -mn
      sy = sy >= 0 and mn or -mn
    end
    if f.inWorld then
      local ws = num(worldScale) or 1
      local po = f.physicsObject
      local bt = blockTable
      local def = type(po) == 'table' and type(bt) == 'table' and type(bt.blocks) == 'table' and
                    bt.blocks[po.definition]
      local ds = type(def) == 'table' and num(def.scale) or 1
      sx, sy = sx * ws * ds, sy * ws * ds
    end
    local ha = num(f.hitAreaScale)
    if ha and ha >= 1 then sx, sy = sx * ha, sy * ha end
    local px, py = num(f.px) or w * 0.5, num(f.py) or h * 0.5
    local ax, ay = mabs(sx), mabs(sy)
    if ax > 0 and ay > 0 then
      local x0 = sx >= 0 and x - px * ax or x - (w - px) * ax
      local y0 = sy >= 0 and y - py * ay or y - (h - py) * ay
      local g = good_box[f]
      if not g then
        g = {}
        good_box[f] = g
      end
      g[1], g[2], g[3], g[4] = x0 - x, y0 - y, w * ax, h * ay
      return x0, y0, w * ax, h * ay, x0 + w * ax * 0.5, y0 + h * ay * 0.5
    end
  end
  local g = good_box[f]
  if g then return x + g[1], y + g[2], g[3], g[4], x + g[1] + g[3] * 0.5, y + g[2] + g[4] * 0.5 end
  return nil
end

cumulative_scale = function(f)
  return num(f.scaleX) or 1, num(f.scaleY) or 1
end

local items, nitems, big
-- every button of the screen, all its pages (a level selection has up to 40
-- levels and its comics)
local MAXB = 256

-- stable ids for the frames seen (weak: a frame that goes, goes)
local ids, next_id = setmetatable({}, {__mode = 'k'}), 10
local function id_of(f)
  local i = ids[f]
  if not i then
    i = next_id
    next_id = next_id + 1
    ids[f] = i
  end
  return i
end

-- what the last scan saw of each item, by id: its page and place
local seen, seen_next = {}, {}

-- the frames behind the ids (the focused one's sprite)
local frame_of = setmetatable({}, {__mode = 'v'})
-- this scan's items for the log: id=name;x.y
local desc = {}

-- A key for the button that stays the same when its screen is made again:
-- a level's button by its level's name (the button is named after its
-- physics object), an episode by its folder, others by name, else what it
-- returns and its picture -- two hashes, 12 bits each, in 24 bits
-- (lua_Number is a 4-byte float here: integers are exact to 2^24).
local level_keys = {}
-- this scan: a level's end screen -- its buttons' keys get the screen's own
-- address, so a new end screen never comes back to the button used on the
-- last one (Restart): it starts on its best, Next
local key_salt

local KEY_CACHE = {}
local function key_of(f)
  local s
  local lv = f.returnValue == 'GOTO_LEVEL' and level_of(f)
  if lv then
    s = 'L:' .. lv
  elseif type(f.episodeName) == 'string' then
    s = 'E:' .. f.episodeName
  elseif type(f.name) == 'string' and f.name ~= '' and f.name ~= 'UNDEFINED' then
    s = f.name
  else
    s = tostring(f.originalReturnValue or f.returnValue or '') .. '|' .. tostring(f.image or '')
  end
  if key_salt then s = s .. key_salt end
  local k = KEY_CACHE[s]
  if k then return k end
  local a, b = 0, 0
  for i = 1, #s do
    local c = s:byte(i)
    a = (a * 251 + c) % 4093
    b = (b * 241 + c) % 4091
  end
  k = a * 4096 + b + 1
  KEY_CACHE[s] = k
  return k
end

-- an item: the frame and its box; its line is made once the scan is done
local function add_item(f, x, y, w, h, tx, ty, shape, prio, id, vis, dis, key, role, spr, fa)
  if nitems >= MAXB then return end
  nitems = nitems + 1
  local it = fa and fa.item
  if not it then
    it = {}
    if fa then fa.item = it end
  end
  it.f, it.x, it.y, it.w, it.h, it.tx, it.ty, it.shape, it.prio, it.id = f, x, y, w, h, tx, ty, shape, prio, id
  it.vis, it.dis, it.key, it.role, it.spr, it.bscore, it.layer = vis, dis, key, role, spr, nil, nil
  items[nitems] = it
end

local function item_line(it)
  local sw, sh = screen_w(), screen_h()
  return sfmt('%.4f %.4f %.4f %.4f %.4f %.4f %d %d %d %d %d %d %d %s', it.x / sw, it.y / sh, it.w / sw, it.h / sh,
              it.tx / sw, it.ty / sh, it.shape, it.prio, it.id, it.vis, it.dis, it.key, it.role, it.spr)
end

-- a button's picture for the focus ring's shape: SPRITE:flip, '-' none
-- (an episode button draws its planet, self.sprite)
local SPR_CACHE = {}
local function sprite_of(f)
  local img = f.episodeName ~= nil and type(f.sprite) == 'string' and f.sprite or f.image
  if type(img) ~= 'string' or img == '' then return '-' end
  local clean = SPR_CACHE[img]
  if not clean then
    clean = ssub(img:gsub('[^%w_]', ''), 1, 39)
    SPR_CACHE[img] = clean
  end
  img = clean
  if img == '' then return '-' end
  local csx, csy = cumulative_scale(f)
  return sfmt('%s:%d', img, (csx < 0 and 1 or 0) + (csy < 0 and 2 or 0))
end

-- An item (its middle x, y; its size w, h) on the screen: its middle on the
-- screen, and inside its scrolling frame's clip give or take 30% of its size.
local function on_screen(clip, x, y, w, h)
  if x < 0 or y < 0 or x > screen_w() or y > screen_h() then return false end
  if clip then
    local mx, my = (w or 0) * 0.3, (h or 0) * 0.3
    return x >= clip[1] - mx and y >= clip[2] - my and x <= clip[3] + mx and y <= clip[4] + my
  end
  return true
end

-- The arrows of a scrolling page (the PC edition's LEFT_CLICKED /
-- RIGHT_CLICKED buttons, SCROLL_LEFT / SCROLL_RIGHT): not focus stops, but
-- L / R press them. (An episode's planet answers LEFT_CLICKED / RIGHT_CLICKED
-- while it is not the one in the middle: it is not an arrow.)
local function arrow_role(f)
  if f.episodeName ~= nil then return nil end
  local rv = tostring(f.returnValue or '')
  if rv == 'SCROLL_LEFT' or rv == 'LEFT_CLICKED' or rv == 'TROPHYROOM_LEFT_CLICKED' then return ROLE_PREV end
  if rv == 'SCROLL_RIGHT' or rv == 'RIGHT_CLICKED' or rv == 'TROPHYROOM_RIGHT_CLICKED' then return ROLE_NEXT end
  return nil
end

-- The screen's back or close button (B presses it, as a finger would): one
-- per screen, the best of the candidates (buttons() gives the role to the
-- best, topmost first among equals):
--   3  the episode / level selection's and the credits' back button (the
--      root's pauseButton there: BTN_BACK, PAUSE_CLICKED goes back); on the
--      pause page Resume (BACK_TO_GAME); on the main menu only an open
--      slider's button (it closes the slider; nothing quits from there)
--   2  BACK..., RETURN_TO... (a level's end: back to its levels), EXIT...
--      (the shop)
--   1  a popup's close button: CLOSE..., ..._CLOSE, CANCEL
local side_btn -- this scan: the main menu's open slider's button
local main_menu -- this scan: the main menu is the page
local pause_open -- this scan: a level's pause page is up
local function back_static(f)
  local rv = type(f.returnValue) == 'string' and supper(f.returnValue) or ''
  if f.name == 'backButton' or f.clickSound == 'menu_back' then return 3 end
  if rv == 'BACK' or sfind(rv, '^BACK_TO_') or sfind(rv, '^RETURN_TO_') or sfind(rv, '^EXIT') or
     rv == 'SUBPAGE_BACK_CLICKED' then
    return 2
  end
  if sfind(rv, '^CLOSE') or sfind(rv, '_CLOSE$') or rv == 'CANCEL' then return 1 end
  return 0
end
-- st: back_static(f), when the caller has it; layer: the root's child it is
-- in (a popup over the main menu has its own back button)
local function back_score(f, st, layer)
  if main_menu and not (layer and SC.modal(layer)) then return f == side_btn and 3 or 0 end
  if pause_open then return (f.name == 'buttonResume' or f.returnValue == 'BACK_TO_GAME') and 3 or 0 end
  if f.name == 'pauseButton' and f.returnValue == 'PAUSE_CLICKED' and menu_level() then return 3 end
  return st or back_static(f)
end

local sig_frame -- the topmost frame that takes every touch, this scan
local sig_child  -- the topmost child of the root holding buttons (an overlay of the page), this scan
local pager      -- the topmost scrolling frame (ScrollFrame) seen, this scan

local function is_pager(f)
  return type(f.scroll) == 'table' and type(f.next) == 'function' and type(f.previous) == 'function'
end

-- The game's popups and pages that take every touch (their onPointerEvent
-- answers anything not their own with -1 / 'BLOCK'): what is under one takes
-- no touch -- even with no buttons of its own (a tutorial before its close
-- button shows: A taps it). Pushed onto the root (EID_PUSH_FRAME) as its last
-- children, or the pause page in the HUD. (by class name, in ui or the
-- game's globals: level_end.lua's and MEPage.lua's are plain globals)
local MODAL_CLASSES = {'PausePage', 'AnimatedTutorial', 'LevelEnd', 'LevelEndRoot', 'LevelComplete', 'LevelFailed',
                       'EagleScore', 'EggsteroidComplete', 'EpisodeComplete', 'EpisodeThreeStars',
                       'EpisodeAllFeathers', 'Prompt', 'ConfirmPrompt', 'ImagePrompt', 'CrimsonSupportPrompt',
                       'PowerupIAPPopup', 'RewardPopup', 'VideoRewardPopup', 'PowerUpMachineFrame', 'Shop',
                       'EaglePurchasePage', 'KeyBoard', 'StartSequencePage', 'GetFullVersionPage',
                       'TimedGetFullVersionPage', 'TrialVersionPopup', 'RegistrationDialog', 'ChannelIntroPopup',
                       'MERewardPopup', 'PurchaseFrame', 'comicPage1', 'WarpTransition'}
SC = {fact = setmetatable({}, {__mode = 'k'})}
function SC.modal(f)
  local U = ui
  if type(U) ~= 'table' then return false end
  local set = SC.modal_set
  if not set or SC.modal_ui ~= U or frame_no - (SC.modal_at or 0) > 600 then
    set = {}
    local shop = rawget(U, 'Shop')
    for _, n in ipairs(MODAL_CLASSES) do
      local c = rawget(U, n) or (GAME and rawget(GAME, n)) or rawget(real_G, n)
      if type(c) == 'table' then set[c] = true end
    end
    if type(shop) == 'table' and type(rawget(shop, 'PurchaseFrame')) == 'table' then set[shop.PurchaseFrame] = true end
    -- (made again now and then: the game defines some as it goes)
    SC.modal_set, SC.modal_ui, SC.modal_at = set, U, frame_no
    SC.modal_of = setmetatable({}, {__mode = 'k'})
  end
  -- (a frame's class does not change: once per frame per set)
  local known = SC.modal_of[f]
  if known ~= nil then return known end
  local r = false
  local m = getmetatable(f)
  for _ = 1, 6 do
    if m == nil then break end
    local mi = rawget(m, '__index')
    if set[m] or (mi ~= nil and set[mi]) then
      r = true
      break
    end
    m = getmetatable(m)
  end
  if type(f) == 'table' then SC.modal_of[f] = r end
  return r
end

-- A frame that is only a container of buttons, never one itself: a slider
-- (the main menu's MainMenuSlider, the HUD's power-ups: a state 'OPEN' /
-- 'CLOSED'... and toggle()). (A ToggleButton's state is a number.)
local function container_only(f)
  return type(f.state) == 'string' and type(f.toggle) == 'function'
end
-- The main menu's sliders pass touches to their buttons only while open
-- (MainMenuSlider.onPointerEvent): closed, their buttons all sit under the
-- slider's button, still visible -- not stops.
local function shut_slider(f)
  if not container_only(f) or f.state == 'OPEN' then return false end
  local U = ui
  return type(U) == 'table' and is_a(f, rawget(U, 'MainMenuSlider'))
end

-- A frame's own facts, made again every 10 to 20 s (the frames' times
-- spread, so they are not all made in one update) -- at once when its
-- picture, what it answers, or its lock changes (round 1 made them every
-- half second, each button's name matched against every first-focus word).
local function facts(f, base)
  local fa = SC.fact[f]
  if fa and fa.till > frame_no and fa.salt == key_salt and fa.base == base and fa.img == f.image and
     fa.rv == f.returnValue and fa.en == f.enabled and fa.ds == f.disabled then
    return fa
  end
  if not fa then
    fa = {}
    SC.fact[f] = fa
  end
  SC.spread = ((SC.spread or 0) + 37) % 600
  fa.till = frame_no + 600 + SC.spread
  fa.salt, fa.base = key_salt, base
  fa.img, fa.rv, fa.en, fa.ds = f.image, f.returnValue, f.enabled, f.disabled
  fa.line = nil
  fa.h = handles(f, base)
  fa.co = fa.h and container_only(f)
  fa.modal = SC.modal(f)
  if fa.h and not fa.co then
    fa.id = id_of(f)
    fa.key = key_of(f)
    fa.role = arrow_role(f) or ROLE_BUTTON
    fa.spr = sprite_of(f)
    fa.np = name_prio(f)
    fa.bs = back_static(f)
    fa.lvl = f.returnValue == 'GOTO_LEVEL' and level_of(f) or nil
  end
  return fa
end

-- A level button with nothing on the screen: a comic not reached yet is
-- there, disabled, with no locked picture (originalImageLocked nil), and
-- LevelButton draws nothing for it.
local function undrawn(f)
  return f.disabled == true and f.returnValue == 'GOTO_LEVEL' and f.originalImageLocked == nil and
           type(f.physicsObject) == 'table'
end

local STK = {}      -- the frames above the one collect is in (the light pass sums their places)
local LSC          -- (below: the light pass between full scans)
local GL           -- (below: the episodes' carousel)
local tap_anywhere -- this scan: a modal frame with no buttons is on top
local only_frames  -- this scan: only these frames' buttons (the level's own menu)
local skip_frames  -- this scan: frames whose buttons are not stops (a level's HUD: + pauses, '-' its menu)

-- Collect the buttons under f, topmost first; ox, oy = where f's coordinate
-- space starts on screen. Returns whether f (or a frame in it) takes every
-- touch: then what is under it is hidden and not collected.
local collect
collect = function(f, ox, oy, depth, clip, base, sf, layer)
  if depth > 20 or not live(f) then return false end
  STK[depth] = f
  local fx, fy = num(f.x) or 0, num(f.y) or 0
  local cx, cy, cclip, csf = ox + fx, oy + fy, clip, sf
  if type(f.scroll) == 'table' then
    if is_pager(f) then csf = f end
    -- a ScrollFrame: its children are moved by the scroll, shown inside its
    -- clip (screen coordinates), else its box
    cx = cx - (num(f.scroll.x) or 0)
    cy = cy - (num(f.scroll.y) or 0)
    local w, h = num(f.w) or 0, num(f.h) or 0
    local fc = f.clip
    if type(fc) == 'table' and num(fc.x) and num(fc.y) and num(fc.w) and num(fc.h) and fc.w > 0 and fc.h > 0 then
      cclip = {fc.x, fc.y, fc.x + fc.w, fc.y + fc.h}
    elseif w > 0 and h > 0 then
      cclip = {ox + fx, oy + fy, ox + fx + w, oy + fy + h}
    end
    if is_pager(f) and not pager then pager = f end
  end
  local fa = facts(f, base)
  local before = nitems
  local blocks = false
  local ch = f.children
  if fa.co and type(f.name) == 'string' then LSC.sliders[f.name] = f end
  if type(ch) == 'table' and not shut_slider(f) then
    for i = #ch, 1, -1 do
      local c = ch[i]
      if collect(c, cx, cy, depth + 1, cclip, base, csf, depth == 0 and c or layer) then
        blocks = true
        break
      end
    end
  end
  local btn = fa.h and not fa.co and depth > 0
  local inner = nitems > before -- buttons inside f (f is a container of them)
  if fa.modal and depth > 0 then
    blocks = true
    if not inner and not tap_anywhere and nitems == 0 then tap_anywhere = f end
  end
  local allowed = (not only_frames or only_frames[f] or only_frames[layer]) and
                    not (skip_frames and (skip_frames[f] or skip_frames[layer]))
  if btn and type(f.name) == 'string' then LSC.buttons[f.name] = f end
  if btn and allowed then
    local x, y, w, h, tx, ty = box(f)
    if x then
      x, y, tx, ty = ox + x, oy + y, ox + tx, oy + ty
      if w * h >= big then blocks = true end
      -- (a locked level or episode is a stop for the focus too, as on a
      -- console -- A on it does what a touch does: a click -- but never the
      -- first one; a button switched off (enabled false) is a stop only when
      -- it still answers a touch: disabledReturnValue)
      local dis = (f.enabled == false or f.disabled == true) and 1 or 0
      -- (not stops: an ad's slot; the main menu's TIE fighters, flying
      -- decorations a tap shoots down; the episodes' holographic Emperor, the
      -- Star Wars II advert, which can stay in the background)
      local stop = (f.enabled ~= false or f.disabledReturnValue ~= nil) and not undrawn(f) and
                     f.returnValue ~= 'OPEN_AD_LINK' and f.returnValue ~= 'CLICKED_TIE' and
                     f.returnValue ~= 'EMPEROR_CLICKED'
      -- a button of a page of cameras: on the screen when its page is (its
      -- object does not move: its page kept with its facts)
      local page
      if CP.now then
        if fa.page_at ~= fa.till then fa.page, fa.page_at = CP.page_of(f), fa.till end
        page = fa.page
      end
      -- the episodes' carousel: only the world in the middle is a stop (+4:
      -- no ring, left / right turn the carousel -- GL), the first focus; the
      -- others come to the middle
      local carousel = f.episodeName ~= nil and page ~= nil and menu_level() == 'episodes'
      if carousel and page ~= CP.now then stop = false end
      if nitems == before and w * h < big and not (num(f.alpha) and f.alpha <= 0.05) and stop then
        local round = (w / h > 0.8 and w / h < 1.25) and 1 or 0
        local cxm, cym = x + w * 0.5, y + h * 0.5
        local vis = on_screen(clip, cxm, cym, w, h) and 1 or 0
        if page then vis = page == CP.now and 1 or 0 end
        local centre = carousel
        if centre then
          round = round + 4
        elseif f.episodeName ~= nil then
          round = round + 2 -- (a card on the episode strip -- a push along it stays on it)
        end
        local id = fa.id
        local role = fa.role
        local key = fa.key
        if fa.lvl then level_keys[fa.lvl] = key end
        frame_of[id] = f
        local pr = (dis == 1 or role == ROLE_PREV or role == ROLE_NEXT) and 0 or prio_of(f, fa.np)
        if centre then pr = PICK end
        local se = fa.seen
        if not se then
          se = {}
          fa.seen = se
        end
        se.p, se.page, se.x, se.y, se.w, se.h, se.clip, se.vis, se.prio = sf, page, cxm, cym, w, h, clip, vis, pr
        seen_next[id] = se
        add_item(f, x, y, w, h, tx, ty, round, pr, id, vis, dis, key, role, fa.spr, fa)
        local it = items[nitems]
        it.layer = layer or f
        if role == ROLE_BUTTON then it.bscore = back_score(f, fa.bs, it.layer) end
        -- (for the light pass: the frames above it, its box about its place,
        -- its page and clip, its seen entry)
        local anc = fa.anc
        if not anc then
          anc = {}
          fa.anc = anc
        end
        for k = 0, depth - 1 do anc[k + 1] = STK[k] end
        for k = depth + 1, #anc do anc[k] = nil end
        it.anc, it.fx0, it.fy0, it.page, it.clip, it.seen = anc, x - (ox + fx), y - (oy + fy), page, clip, se
        it.ws, it.fa = num(worldScale), fa
        LSC.remember(it)
        if verbose then
          local nm = type(f.name) == 'string' and f.name ~= 'UNDEFINED' and f.name or f.returnValue or f.image
          desc[#desc + 1] = sfmt('%d=%s;%.0f.%.0f%s%s%s%s', id, lname(nm), cxm, cym, dis == 1 and '+locked' or '',
                                 vis == 1 and '' or '+off', page and ('+p' .. page) or '',
                                 role >= ROLE_PREV and '+arrow' or '')
        end
      end
    end
  end
  if depth == 1 and inner and not sig_child then sig_child = f end
  if blocks and not sig_frame then sig_frame = f end
  return blocks
end

local open_slider, is_main_menu
local tab_roles -- (below)

-- Between full scans. The whole scan runs when the screen may have changed
-- (LSC.quick: the root, its children, the one on top and what of it shows,
-- the level and episode, the pause page, the level's menu, the main menu's
-- sliders), for a moment after a button is pressed or a finger touches, and
-- twice a second. The updates between move each item with the frames above
-- it and its own place (world buttons follow the camera), and measure the
-- focused one again (its ring); its line is made again only when it moved.
-- (Round 1 scanned every frame of the screen every update: up to 9.6 ms of
-- an update on a level selection's 47 buttons, the game at about 48 fps.)
LSC = {at = -100, burst = 0, sig = 'none', q = {}, qs = {}, sliders = {}, buttons = {}, list = '', hud = nil, pp = nil}
function LSC.quick(q)
  local m = mm()
  local root = root_page()
  q[1] = root or false
  q[2] = busy()
  local ch = root and root.children
  local n = type(ch) == 'table' and #ch or 0
  q[3] = n
  local top = n > 0 and ch[n] or false
  q[4] = top
  local shown = 0
  local tc = type(top) == 'table' and top.children
  if type(tc) == 'table' then
    -- (a popup's own parts too -- a modal frame of one or two: RewardPopup's
    -- check button shows at the end of its slide, and the scan came up to
    -- 2 s later: the ring reached it late, round 4)
    local deep = #tc <= 2 and SC.modal(top)
    for i = 1, #tc do
      local c = tc[i]
      if live(c) then
        shown = shown + 1
        local gc = deep and c.children
        if type(gc) == 'table' then
          for j = 1, #gc do
            if live(gc[j]) then shown = shown + 1000 end
          end
        end
      end
    end
  end
  q[5] = shown
  q[6] = levelName or false
  q[7] = currentFolder or false
  q[8] = m and m.rootCount or false
  local pp = LSC.pp
  q[9] = type(pp) == 'table' and pp.visible == true
  q[10] = hud_menu and hud_menu.on or false
  local sl = LSC.sliders
  q[11] = type(sl.optionsSlider) == 'table' and sl.optionsSlider.state or false
  q[12] = type(sl.rightSlider) == 'table' and sl.rightSlider.state or false
  -- (the episodes' carousel: the world in the middle is the page shown or
  -- turned to -- a scan when it changes, without the burst after)
  q[13] = menu_level() == 'episodes' and CP.page_now() or false
  return q
end

function LSC.light()
  local ff = SC.focus_f
  local ws = num(worldScale)
  -- Nothing moved (no item's place, no frame's above them, the zoom, the
  -- page, the focus): nothing to do -- a still screen costs a look at each
  -- item's place.
  local moved = ws ~= LSC.lws or CP.now ~= LSC.lpage or ff ~= LSC.lff
  if not moved then
    for i = 1, nitems do
      local it = items[i]
      local f = it.f
      if f.x ~= it.lfx or f.y ~= it.lfy then
        moved = true
        break
      end
      local anc = it.anc
      for k = 1, #anc do
        local a = anc[k]
        local sc = a.scroll
        if a.x ~= it.lax[k] or a.y ~= it.lay[k] or (type(sc) == 'table' and (sc.x ~= it.lsx[k] or sc.y ~= it.lsy[k])) then
          moved = true
          break
        end
      end
      if moved then break end
    end
  end
  LSC.lws, LSC.lpage, LSC.lff = ws, CP.now, ff
  if not moved then
    -- (a button held down grows, but its box is the one at rest: the ring's
    -- press is focus_state's)
    LSC.still = true
    return
  end
  LSC.still = false
  local thin = LSC.thin
  for i = 1, nitems do
    local it = items[i]
    local f = it.f
    if not thin or f == ff then LSC.place(it, f, ff, ws) end
  end
end

-- an item's place again (the light pass)
function LSC.place(it, f, ff, ws)
  do
    local ox, oy = 0, 0
    local anc = it.anc
    for k = 1, #anc do
      local a = anc[k]
      ox, oy = ox + (num(a.x) or 0), oy + (num(a.y) or 0)
      local sc = a.scroll
      if type(sc) == 'table' then ox, oy = ox - (num(sc.x) or 0), oy - (num(sc.y) or 0) end
    end
    local fx, fy = num(f.x) or 0, num(f.y) or 0
    LSC.remember(it)
    local x, y, w, h, tx, ty
    if f == ff or (f.inWorld and ws ~= it.ws) then
      -- (the focused one measured again; a world button when the zoom moved)
      local x0, y0, w0, h0, tx0, ty0 = box(f)
      if x0 then
        x, y, w, h, tx, ty = ox + x0, oy + y0, w0, h0, ox + tx0, oy + ty0
        it.fx0, it.fy0, it.ws = x0 - fx, y0 - fy, ws
      end
    end
    if not x then
      x, y, w, h = ox + fx + it.fx0, oy + fy + it.fy0, it.w, it.h
      tx, ty = x + w * 0.5, y + h * 0.5
    end
    it.x, it.y, it.w, it.h, it.tx, it.ty = x, y, w, h, tx, ty
    local cx, cy = x + w * 0.5, y + h * 0.5
    if it.page then
      it.vis = it.page == CP.now and 1 or 0
    else
      it.vis = on_screen(it.clip, cx, cy, w, h) and 1 or 0
    end
    local e = it.seen
    if e then e.x, e.y, e.w, e.h, e.vis = cx, cy, w, h, it.vis end
  end
end

-- what the light pass compares next time: the item's place, its frames'
function LSC.remember(it)
  local f = it.f
  it.lfx, it.lfy = f.x, f.y
  local anc = it.anc
  local lax, lay, lsx, lsy = it.lax, it.lay, it.lsx, it.lsy
  if not lax then
    lax, lay, lsx, lsy = {}, {}, {}, {}
    it.lax, it.lay, it.lsx, it.lsy = lax, lay, lsx, lsy
  end
  for k = 1, #anc do
    local a = anc[k]
    local sc = a.scroll
    lax[k], lay[k] = a.x, a.y
    if type(sc) == 'table' then lsx[k], lsy[k] = sc.x, sc.y end
  end
end

-- each item's line, made again only when something in it changed; the
-- list the same string when none did
function LSC.lines()
  if LSC.still and LSC.n == nitems then return LSC.list end
  local sw, sh = screen_w(), screen_h()
  local changed = LSC.n ~= nitems or LSC.sw ~= sw or LSC.sh ~= sh
  for i = 1, nitems do
    local it = items[i]
    local holder = it.fa or it
    local c = holder.line
    if not (c and c[1] == it.x and c[2] == it.y and c[3] == it.w and c[4] == it.h and c[5] == it.tx and
            c[6] == it.ty and c[7] == it.prio and c[8] == it.vis and c[9] == it.role and c[11] == it.shape and
            c[12] == it.dis and c[13] == it.key and c[14] == it.id and c[15] == it.spr) then
      c = c or {}
      holder.line = c
      it.line = c
      c[11], c[12], c[13], c[14], c[15] = it.shape, it.dis, it.key, it.id, it.spr
      c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9] = it.x, it.y, it.w, it.h, it.tx, it.ty, it.prio, it.vis, it.role
      c[10] = item_line(it)
      changed = true
    end
  end
  if changed then
    local lines = {}
    for i = 1, nitems do lines[i] = (items[i].fa or items[i]).line[10] end
    LSC.list, LSC.n, LSC.sw, LSC.sh = concat(lines, ' '), nitems, sw, sh
    LSC.ver = (LSC.ver or 0) + 1
  end
  return LSC.list
end

local function buttons(full)
  local q = LSC.quick(LSC.qs)
  local same, page_same = LSC.q[1] ~= nil, true
  for i = 1, #q do
    if q[i] ~= LSC.q[i] then
      if i == 13 then page_same = false else same = false end
    end
    LSC.q[i] = q[i]
  end
  if not same then LSC.burst = frame_no + 30 end
  same = same and page_same
  pcall(CP.scan_start)
  PROF.mark('c_quick')
  -- (a full scan: the screen changed, every 4th update for half a second
  -- after a change or a button press (things open and settle), every 2 s)
  local due = full or not same or LSC.sig == 'busy' or frame_no - LSC.at >= 120 or
                (frame_no <= LSC.burst and frame_no - LSC.at >= 4)
  if not due then
    -- (a page of cameras turning moves every button: two updates of three
    -- move only the focused one -- the ring's -- the others on the third)
    LSC.thin = CP.now ~= nil and frame_no % 3 ~= 0 and (CP.turn ~= nil or GL.on or not CP.settled())
    pcall(LSC.light)
    PROF.mark('d_light')
    local l = LSC.lines()
    PROF.mark('f_lines')
    return nitems, l, LSC.sig
  end
  LSC.at = frame_no
  LSC.full = frame_no
  LSC.still = false
  items, nitems = {}, 0
  LSC.n = -1 -- (a new list)
  big = screen_w() * screen_h() * 0.7
  sig_frame, sig_child, pager = nil, nil, nil
  tap_anywhere, only_frames, skip_frames = false, nil, nil
  seen_next = {}
  desc = {}
  local root = root_page()
  if root ~= LSC.root or LSC.rc ~= (mm() and mm().rootCount) or LSC.lv ~= levelName then
    LSC.root, LSC.rc, LSC.lv, LSC.sliders, LSC.buttons = root, mm() and mm().rootCount, levelName, {}, {}
  end
  main_menu = is_main_menu()
  local hudf = root and child(root, 'gameHud')
  local pp = hudf and child(hudf, 'pausePage')
  LSC.hud, LSC.pp = hudf, pp
  pause_open = type(pp) == 'table' and pp.visible == true
  side_btn = nil
  if main_menu then
    local ok, _, b = pcall(open_slider)
    if ok then side_btn = b end
  end
  key_salt = nil
  if root then
    local le = child(root, 'LevelEnd')
    if le then key_salt = tostring(le) end
  end
  if busy() then
    LSC.sig = 'busy'
    return 0, '', 'busy'
  end
  local base = base_handler()
  local scan_root = root
  if pause_open then
    -- the pause page alone (the HUD's other parts may lie over it)
    scan_root = pp
  elseif hud_menu and hud_menu.on and root then
    only_frames = {}
    for _, n in ipairs({'PowerupSlider', 'MEButton'}) do
      local c = child(root, n)
      if c then only_frames[c] = true end
    end
  elseif root and in_level() then
    -- a level's HUD is not focus stops (+ pauses, '-' opens its menu): a
    -- level ending showed only the pause button, and A paused it
    skip_frames = {}
    for _, n in ipairs({'pauseButton', 'MEButton', 'PowerupSlider', 'restartButton'}) do
      local c = child(root, n)
      if c then skip_frames[c] = true end
    end
  end
  PROF.mark('e_full_pre')
  if scan_root then
    if scan_root == pp then
      STK[0] = hudf
      pcall(collect, pp, num(hudf.x) or 0, num(hudf.y) or 0, 1, nil, base, nil, pp)
    else
      pcall(collect, scan_root, 0, 0, 0, nil, base, nil, nil)
    end
  end
  PROF.mark('e_full_collect')
  seen = seen_next
  -- the back button: the best candidate of the topmost layer that has one (a
  -- popup's or a pushed screen's before the page's under it), the first
  -- among equals
  local bi, bs, bl = nil, 0, nil
  for i = 1, nitems do
    local it = items[i]
    local sc = it.bscore or 0
    if sc > 0 and it.role == ROLE_BUTTON then
      if not bl then bl = it.layer end
      if it.layer == bl and sc > bs then bi, bs = i, sc end
    end
  end
  if bi then items[bi].role = ROLE_BACK end
  pcall(tab_roles)
  -- The screen's name: the level (or menu level) the root shows -- one
  -- GameScene shows them all -- its episode folder, and the overlay the
  -- buttons are in (a popup, the pause page, a level's end). A new name is a
  -- new screen for the focus.
  local lv = ssub(tostring(levelName or (root and root.name) or 'none'):gsub('[^%w_]', ''), 1, 10)
  local fd = ssub(tostring(currentFolder or ''):gsub('[^%w_]', ''), 1, 8)
  local sig = lv .. '.' .. fd .. '/' .. (sig_child and ssub(tostring(sig_child), 8) or '-')
  if pause_open then sig = lv .. '.' .. fd .. '/pause' end
  sig = ssub(sig:gsub('%s', ''), 1, 31)
  LSC.sig = sig
  PROF.mark('e_full_post')
  local l = LSC.lines()
  PROF.mark('f_lines')
  return nitems, l, sig
end

-- Tabs: the shop's shortcut buttons (SHORTCUT_CLICKED: anchorIndex, the
-- page of the shop's scrollFrame they turn to). The ones either side of the
-- page showing are what L / R press (the game's own tab, with its click),
-- and stay focus stops.
tab_roles = function()
  local r = root_page()
  local shop = r and child(r, 'shop')
  local sf = type(shop) == 'table' and shop.scrollFrame
  local cur = type(sf) == 'table' and (num(sf.target_anchor) or num(sf.current_anchor))
  if not cur then return end
  local prev, nxt
  for i = 1, nitems do
    local it = items[i]
    local k = num(it.f.anchorIndex)
    if it.f.returnValue == 'SHORTCUT_CLICKED' and k and it.role == ROLE_BUTTON then
      if k < cur and (not prev or k > num(prev.f.anchorIndex)) then prev = it end
      if k > cur and (not nxt or k < num(nxt.f.anchorIndex)) then nxt = it end
    end
  end
  if prev then prev.role = ROLE_TAB_PREV end
  if nxt then nxt.role = ROLE_TAB_NEXT end
  return prev ~= nil or nxt ~= nil
end

-- ------------------------------------------------- pages of cameras
-- The episode selection and a level selection are levels of their own
-- whose pages are the level's cameras (originalCameras; camera.lua shows two
-- at a time: the pair currentCamera, cameraAnimationSlider 0 for the first
-- and 1 for the second). A button is the frame of its object (named after
-- it), so its page is the camera nearest that object -- not where it is on
-- the screen, which a page turning blurs. (Angry Birds Space's port, where
-- this was tuned on hardware.)
CP = {cams = nil, pages = {}, now = nil, opened_on = nil, turn = nil, last_flip = -100, PAGE_SECS = 0.6,
      PAGE_SWEEP = 1e-4, why = ''}
function CP.settled()
  local sl = num(cameraAnimationSlider) or 0
  return mabs(num(sweepSpeed) or 0) < 1 and (sl <= 0.001 or sl >= 0.999)
end
-- the screen has pages of cameras
function CP.paged()
  local ml = menu_level()
  return (ml == 'levels' or ml == 'episodes') and type(originalCameras) == 'table' and #originalCameras >= 2
end
-- Cameras at one place are one page: each camera's page is the first
-- camera at its place.
function CP.list()
  local cams = originalCameras
  if cams == CP.cams and #CP.pages == #cams then return CP.pages end
  CP.cams, CP.pages = cams, {}
  for i, c in ipairs(cams) do
    local page = i
    if type(c) == 'table' and num(c.px) and num(c.py) then
      local near = screen_w() / mmax(num(c.sx) or 0.4, 0.05) * 0.2
      for j = 1, i - 1 do
        local o = cams[j]
        if type(o) == 'table' and num(o.px) and num(o.py) and mabs(o.px - c.px) < near and mabs(o.py - c.py) < near then
          page = CP.pages[j]
          break
        end
      end
    end
    CP.pages[i] = page
  end
  return CP.pages
end
-- the page shown, or being turned to
function CP.page_now()
  if not CP.paged() then return nil end
  if GL.on and GL.cur then return CP.list()[GL.cur.to] end
  local cur = num(currentCamera)
  if not cur or cur < 0 then return nil end
  -- at rest, where the slider is (its target can be left over); turning,
  -- where it is going
  local t = num(cameraAnimationSlider) or 0
  if not CP.settled() then t = num(cameraAnimationSliderTarget) or t end
  return CP.list()[cur + 1 + (t >= 0.5 and 1 or 0)]
end
function CP.page_of(f)
  local o = objects
  local w = type(o) == 'table' and type(o.world) == 'table' and type(f.name) == 'string' and o.world[f.name]
  if type(w) ~= 'table' or not num(w.x) or not num(w.y) then return nil end
  local ptw = num(physicsToWorld) or 20
  local x, y = w.x * ptw, w.y * ptw
  local best, bd
  for i, c in ipairs(originalCameras) do
    if type(c) == 'table' and num(c.px) and num(c.py) then
      local dx, dy = c.px - x, c.py - y
      local d = dx * dx + dy * dy
      if not bd or d < bd then best, bd = i, d end
    end
  end
  return best and CP.list()[best]
end
-- each scan: the page shown (the first one a screen showed: its pick)
function CP.scan_start()
  CP.now = CP.page_now()
  local m = mm()
  local ln, fd, rc = levelName, currentFolder, m and m.rootCount
  local os_ = CP.opened
  if CP.now then
    if not (os_ and os_[1] == ln and os_[2] == fd and os_[3] == rc) and CP.settled() then
      CP.opened = {ln, fd, rc}
      CP.opened_on = CP.now
    end
  else
    CP.opened, CP.opened_on = nil, nil
  end
end

-- ------------------------------------------------- the camera function
-- The controller's own camera moves (a page turn, the episodes' carousel)
-- are made at the start of the game's camera function (GameScene.update:
-- cameraFunction(dt); doItAllCamera), never from this script's update.
-- doItAllCamera takes the pair of cameras (getTempBirdCamera / Castle) as it
-- starts and the slider later, and this script runs from a math call
-- that can come in between: round 2's carousel changed the pair there, and
-- going forward each new pair's first update drew the old pair at the new
-- slider -- the view a world back for a frame (Ryujinx: 1525 then 1058 then
-- 1532). While the controller turns the cameras, cameraFunction is CW.fn.
local CW = {}
CW.fn = function(...)
  if GL.on then
    pcall(GL.apply)
  elseif CP.turn then
    pcall(CP.apply)
  end
  local f = CW.orig
  if type(f) ~= 'function' then f = doItAllCamera end
  if type(f) == 'function' then return f(...) end
end
function CW.take()
  if type(doItAllCamera) == 'function' then CW.orig = doItAllCamera end
  if cameraFunction ~= CW.fn then gset('cameraFunction', CW.fn) end
end
function CW.give()
  if cameraFunction == CW.fn then gset('cameraFunction', CW.orig or doItAllCamera) end
end
-- the game took its camera back (another camera function: a finger, a new
-- screen)
function CW.lost() return cameraFunction ~= CW.fn end

-- The controller turns a page itself: the pair of cameras (changeCameras(i):
-- cameras i + 1 and i + 2) set to the page it is on and the next, then
-- cameraAnimationSlider eased from one to the other over PAGE_SECS with
-- isSwipingCamera held and a sweepSpeed too small to move it, so the view
-- never leaves the stretch between the two pages (the game's own turn,
-- updatePCCameraPanningToDirection, overshoots and swings back). At the
-- first or the last page it stays. (Made by CP.apply in the camera function.)
function CP.flip(right)
  if not CP.paged() then return false end
  -- one turn at a time: the next once the last has come to rest
  if CP.turn or frame_no - CP.last_flip < 6 or (frame_no - CP.last_flip < 300 and not CP.settled()) then return true end
  local cams, cur = originalCameras, num(currentCamera)
  local step = right and 1 or -1
  local at, nt
  if type(cams) == 'table' and #cams >= 2 and cur and cur >= 0 then
    at = cur + 1 + ((num(cameraAnimationSlider) or 0) >= 0.5 and 1 or 0)
    local pages = CP.list()
    nt = at + step
    while nt >= 1 and nt <= #cams and pages[nt] == pages[at] do nt = nt + step end
    if nt < 1 or nt > #cams then return true end -- the first or the last page
  end
  if not nt or type(changeCameras) ~= 'function' then
    -- not the cameras this expects: the game's own turn
    if type(updatePCCameraPanningToDirection) ~= 'function' then return false end
    CP.last_flip = frame_no
    pcall(updatePCCameraPanningToDirection, right and true or false)
    return true
  end
  -- the pair ending on it, its other camera on this page
  local i = right and nt - 2 or nt - 1
  local from, to = right and 0 or 1, right and 1 or 0
  local sweep = right and -CP.PAGE_SWEEP or CP.PAGE_SWEEP -- the slider runs against the sweep
  CP.last_flip = frame_no
  CP.turn = {cam = i, from = from, to = to, sweep = sweep, started = false, n = 0, last = from, src = at, dest = nt,
             secs = CP.PAGE_SECS, asked = frame_no}
  CW.take()
  local pages = CP.list()
  vnote(sfmt('%s: page %s to %s (%s)', lname(currentFolder or levelName), tostring(pages[at] or at),
             tostring(pages[nt] or nt), CP.why))
  -- the level's stars stir, as for the game's own turn
  local o = objects
  if type(o) == 'table' and type(o.levelStars) == 'table' and type(applyImpulse) == 'function' then
    for k, v in pairs(o.levelStars) do
      if type(v) == 'table' and num(v.x) then pcall(applyImpulse, k, step * 2 * math.random(), 0, v.x, v.y) end
    end
  end
  return true
end

-- the turn under way, at the start of the camera function
function CP.apply()
  local t = CP.turn
  if not t then return end
  if not t.started then
    if num(currentCamera) ~= t.cam then
      local ok = pcall(changeCameras, t.cam)
      camera_changed()
      if not ok or num(currentCamera) ~= t.cam then
        CP.turn = nil
        CW.give()
        return
      end
    end
    t.started, t.t0, t.last = true, num(time), t.from
    gset('cameraAnimationSlider', t.from)
    gset('cameraAnimationSliderTarget', t.to)
    gset('sweepSpeed', t.sweep)
    gset('isSwipingCamera', true)
    return
  end
  local sl = num(cameraAnimationSlider)
  if not CP.paged() or num(currentCamera) ~= t.cam or not sl or mabs(sl - t.last) > 1e-3 or
     mabs((num(sweepSpeed) or 0) - t.sweep) > 1e-3 then
    CP.turn = nil -- (a finger took it over, or the screen went)
    CW.give()
    return
  end
  t.n = t.n + 1
  local k
  local now = num(time)
  if now and t.t0 and now > t.t0 then k = (now - t.t0) / t.secs else k = t.n / (t.secs * 60) end
  if k >= 1 then
    gset('cameraAnimationSlider', t.to)
    gset('cameraAnimationSliderTarget', t.to)
    gset('sweepSpeed', 0)
    gset('isSwipingCamera', false)
    CP.turn = nil
    CW.give()
    return
  end
  local e = 1 - (1 - k) * (1 - k)
  local v = t.from + (t.to - t.from) * e
  gset('cameraAnimationSlider', v)
  gset('cameraAnimationSliderTarget', t.to)
  gset('sweepSpeed', t.sweep)
  gset('isSwipingCamera', true)
  t.last = v
end

-- each update of this script: the turn given up when the game has taken its
-- camera back (the camera function no longer ours: a finger, a new screen),
-- or never started (2 s)
function CP.update()
  local t = CP.turn
  if not t then return end
  if CW.lost() or not CP.paged() or (not t.started and frame_no - t.asked > 120) then
    CP.turn = nil
    CW.give()
  end
end

-- ------------------------------------------------- the episodes' carousel
-- The episode selection with the controller turns as Angry Birds Space's
-- port's planets do (tuned on hardware; round 2 here: each push turned a
-- whole page and the next waited for it to rest -- held, the worlds stopped
-- at each one). A push turns at once toward the next world, in secs (C:
-- 0.34 s for a push; held, the pushes come sooner and sooner, each turn
-- lasting twice the time since the last). A push while it moves goes one
-- world past the last one asked for (never more than two ahead of where the
-- view is) and starts at the speed the view has -- a cubic from that speed
-- to rest, the game's own ease-out from rest -- so the worlds glide by. The
-- view is the cameras' slider: camera.lua shows the pair currentCamera (0
-- the first, 1 the second), and the controller moves it across pairs with
-- changeCameras as a finger's swipe does, held with isSwipingCamera and a
-- sweep too small to move it (at rest the game eases it to the nearer end).
-- (Made by GL.apply in the camera function: CW above.)
GL = {on = false, cur = nil, SECS = 0.34}
local function gl_now() return num(time) or frame_no / 60 end
-- where the view is, in cameras (1 .. n)
function GL.pos()
  local cur, sl = num(currentCamera), num(cameraAnimationSlider)
  if not cur or not sl then return nil end
  return cur + 1 + sl
end
-- the view to x (cameras, 1 .. n)
function GL.set(x)
  local cams = originalCameras
  local n = type(cams) == 'table' and #cams or 0
  if n < 2 then return false end
  x = mmax(1, mmin(n, x))
  local i = mmin(n - 1, math.floor(x)) -- the pair's first camera
  if num(currentCamera) ~= i - 1 then
    local ok = pcall(changeCameras, i - 1)
    camera_changed()
    if not ok or num(currentCamera) ~= i - 1 then return false end
  end
  gset('cameraAnimationSlider', x - i)
  gset('cameraAnimationSliderTarget', x - i)
  return true
end
function GL.stop()
  GL.on, GL.cur = false, nil
  CW.give()
end
-- where the turn under way is now: x (cameras), its speed (cameras a
-- second), and whether it is over
local function gl_at(g, now)
  local t = (now - g.t0) / g.secs
  if t >= 1 then return g.to, 0, true end
  if t < 0 then t = 0 end
  local e = g.s * t + (3 - 2 * g.s) * t * t + (g.s - 2) * t * t * t
  local d1 = g.s + 2 * (3 - 2 * g.s) * t + 3 * (g.s - 2) * t * t
  return g.from + (g.to - g.from) * e, (g.to - g.from) * d1 / g.secs, false
end
-- a push: step 1 the next world, -1 the one before
function GL.spin(step, secs)
  local cams = originalCameras
  local n = type(cams) == 'table' and #cams or 0
  if n < 2 or type(changeCameras) ~= 'function' then return false end
  secs = mmax(0.15, mmin(0.6, secs or GL.SECS))
  local now = gl_now()
  -- where it is and where it is going now, and how fast (cameras a second)
  local a, v, to = GL.pos(), 0, nil
  local g = GL.on and GL.cur
  if g then
    local x, vv, over = gl_at(g, now)
    a = x
    if not over then v, to = vv, g.to end
  end
  if not a then return false end
  local target
  if to and v * step > 0.05 then
    target = to + step
    if (target - a) * step > 2 then target = to end
  else
    v = 0
    target = step > 0 and math.floor(a + 1e-4) + 1 or math.ceil(a - 1e-4) - 1
    if mabs(a - target) < 0.5 then target = target + step end
  end
  target = mmax(1, mmin(n, target))
  local d = target - a
  if mabs(d) < 1e-3 then return true end -- the first or the last world
  local s = 3 -- (from rest: the game's ease-out, 3t - 3t^2 + t^3)
  if v ~= 0 then s = mmax(0, mmin(3, v * secs / d)) end
  CP.turn = nil
  GL.cur = {from = a, to = target, t0 = now, secs = secs, s = s, last = nil,
            sweep = step > 0 and -CP.PAGE_SWEEP or CP.PAGE_SWEEP, asked = frame_no}
  if not GL.on then vnote(sfmt('episodes: the carousel turns from %.2f to %d', a, target)) end
  GL.on = true
  CW.take()
  return true
end
-- the turn under way, at the start of the camera function
function GL.apply()
  local g = GL.cur
  if not GL.on or not g then return end
  local p = GL.pos()
  if menu_level() ~= 'episodes' or not p or (g.last and mabs(p - g.last) > 2e-3) then
    -- (another screen, or a finger took the view)
    GL.stop()
    return
  end
  local x, _, over = gl_at(g, gl_now())
  if over then
    GL.set(g.to)
    gset('sweepSpeed', 0)
    gset('isSwipingCamera', false)
    GL.stop()
    return
  end
  if GL.set(x) then
    gset('sweepSpeed', g.sweep)
    gset('isSwipingCamera', true)
    g.last = GL.pos()
  else
    GL.stop()
  end
end
-- each update of this script: the carousel given up on another screen, a
-- finger, or when the game has taken its camera back
function GL.update()
  local g = GL.cur
  if not GL.on or not g then return end
  if menu_level() ~= 'episodes' or busy() or GL.touch or CW.lost() or
     (not g.last and frame_no - g.asked > 120) then
    GL.stop()
  end
end

local turn_why -- what turned the page last (for the log)

-- A push moved the focus onto an item off the screen: a page of cameras
-- turns a page at a time toward it; a ScrollFrame (the shop, the trophy
-- room) goes straight to the stop (anchor) that shows it -- of those that
-- show it whole, the one nearest where the page is heading. Asked for every
-- update until the item is on the screen.
local REVEAL_VELOCITY = 14 -- ScrollFrame's ease toward its stop (next / previous use 8)
local last_reveal = -100
local revealing -- the page and stop the focus last turned toward
local turning
local function reveal(id)
  local e = seen[id]
  if not e or e.vis == 1 then return end
  if e.page then
    local now = CP.page_now()
    if now and e.page ~= now then
      CP.why = sfmt('the focus, id %d, is on page %d', id, e.page)
      -- (further than the next page: quicker turns)
      local pages = CP.list()
      local far = false
      for _, p in ipairs(pages) do
        if (e.page > now and p > now + 1 and p <= e.page) or (e.page < now and p < now - 1 and p >= e.page) then far = true end
      end
      CP.PAGE_SECS = far and 0.4 or 0.6
      if CP.flip(e.page > now) then revealing = {cp = true} end
    end
    return
  end
  if type(e.p) ~= 'table' then return end
  local p = e.p
  local c = e.clip
  local lo, hi = c and c[1] or 0, c and c[3] or screen_w()
  local tlo, thi = c and c[2] or 0, c and c[4] or screen_h()
  local an, sc = p.anchors, p.scroll
  if type(an) == 'table' and #an > 0 and type(sc) == 'table' and p.dragging ~= true then
    local cx, cy = num(sc.x) or 0, num(sc.y) or 0
    local hw, hh = (e.w or 0) * 0.5, (e.h or 0) * 0.5
    local t = num(p.target_anchor) or num(p.current_anchor) or 1
    local best, bd
    for k = 1, #an do
      local a = an[k]
      if type(a) == 'table' then
        local ix = e.x + (cx - (num(a.x) or 0))
        local iy = e.y + (cy - (num(a.y) or 0))
        local tx, ty = 0.6 * hw + 1, 0.6 * hh + 1
        local inx = (hi - lo >= 2 * hw) and (ix - hw >= lo - tx and ix + hw <= hi + tx) or (ix >= lo and ix <= hi)
        local iny = (thi - tlo >= 2 * hh) and (iy - hh >= tlo - ty and iy + hh <= thi + ty) or (iy >= tlo and iy <= thi)
        if inx and iny and ix >= 0 and ix <= screen_w() and iy >= 0 and iy <= screen_h() then
          local d = mabs(k - t)
          if not bd or d < bd then best, bd = k, d end
        end
      end
    end
    if best then
      if best ~= p.target_anchor then
        turn_why = sfmt('the focus (id %d at %.0f.%.0f)', id, e.x, e.y)
        p.target_anchor = best
      end
      if (num(p.velocity) or 0) < REVEAL_VELOCITY then p.velocity = REVEAL_VELOCITY end
      revealing = {p = p, k = best}
      return
    end
  end
  if turning(p) or frame_no - last_reveal < 20 then return end
  local back = e.x < lo or e.y < tlo
  local on = e.x > hi or e.y > thi
  if back or on then
    last_reveal = frame_no
    turn_why = sfmt('the focus (id %d at %.0f.%.0f)', id, e.x, e.y)
    if on then pcall(p.next, p) else pcall(p.previous, p) end
  end
end

-- A ScrollFrame is turning while a finger drags it, while its anchors
-- differ, or while its scroll has not reached the target anchor's place; a
-- page of cameras while a turn is under way or the camera has not come to
-- rest.
turning = function(p)
  if p == CP then return CP.turn ~= nil or not CP.settled() end
  if type(p) ~= 'table' then return false end
  if p.dragging == true then return true end
  local c, t = num(p.current_anchor), num(p.target_anchor)
  if c ~= nil and t ~= nil and c ~= t then return true end
  if not t or type(p.anchors) ~= 'table' or type(p.scroll) ~= 'table' then return false end
  local a = p.anchors[t]
  if type(a) ~= 'table' then return false end
  local dx, dy = (num(a.x) or 0) - (num(p.scroll.x) or 0), (num(a.y) or 0) - (num(p.scroll.y) or 0)
  return dx * dx + dy * dy > 4
end

-- a visible button (any depth) whose returnValue / name / image mentions word:
-- its middle on screen
local function find_button(f, ox, oy, word, depth, base)
  if depth > 20 or not live(f) then return nil end
  if depth > 0 and handles(f, base) and sfind(names_of(f), word, 1, true) then
    local x, y, w, h, tx, ty = box(f)
    if x then return ox + tx, oy + ty end
  end
  local ch = f.children
  if type(ch) == 'table' then
    local fx, fy = num(f.x) or 0, num(f.y) or 0
    if depth == 0 then fx, fy = 0, 0 end
    if type(f.scroll) == 'table' then
      fx = fx - (num(f.scroll.x) or 0)
      fy = fy - (num(f.scroll.y) or 0)
    end
    for i = #ch, 1, -1 do
      local x, y = find_button(ch[i], ox + fx, oy + fy, word, depth + 1, base)
      if x then return x, y end
    end
  end
  return nil
end

local function tap_button(root, word)
  local ok, x, y = pcall(find_button, root, 0, 0, word, 0, base_handler())
  if ok and x then return x / screen_w(), y / screen_h() end
  return nil
end

-- ------------------------------------------------------------ the camera
-- The right stick moves the camera the way a finger's drag does (GameScene
-- .update): cameraAnimationSlider runs from the slingshot's camera (0) to the
-- castle's (1); a drag moves it by the drag's pixels over the distance
-- between them, holds isSwipingCamera (the view follows the slider at once)
-- and lets go of a target the camera follows, unless it is the flying bird.
-- Let go, a finger's camera slides back to the nearer end; the stick's stays
-- where it was put (isSwipingCamera held each update) until the game takes
-- the camera (a bird to follow) or a bird is picked up. Zoom:
-- currentZoomedScale, which each end caps at its own scale (getTempBirdCamera
-- / getTempCastleCamera), between minWorldScale and the camera's. (Angry
-- Birds Space's port.) The stick's speeds ease in and out as in Angry Birds
-- Forever's port: 1.15 screens a second at full stick, x(1 + 1.2 dt) a
-- second's zoom.
local CAM = {
  PAN_SPEED = 1.15, -- screen widths per second, full stick
  ZOOM_SPEED = 1.2, -- zoom per second, full stick: x(1 + 1.2 dt) each update
  EASE = 26,        -- 1/s: how quickly the camera's speed follows the stick
  x = 0, y = 0, z = 0,  -- the right stick and the zoom buttons
  vx = 0, vz = 0,       -- the camera's own speeds (eased toward the stick's)
  moving = false, touch = false, parked = false,
  y_sling_at = -1000,   -- when Y last sent the camera to the slingshot
  -- (doItAllCamera follows the slider exactly only while isSwipingCamera is
  -- held with a sweep going; at a sweep of 0 it sets isSwipingCamera false
  -- and eases the view toward the slider's nearer end: a sweep too small to
  -- move the slider)
  SWEEP = 1e-4,
}
local stick_camera, shot_camera, camera_command
do
local function curve(v, p)
  if v == 0 then return 0 end
  local a = mabs(v) ^ p
  return v < 0 and -a or a
end

-- the level's two cameras (objects.birdCameraData / castleCameraData for the
-- device model)
local function cams()
  local o = objects
  local dm = deviceModel
  if type(o) ~= 'table' or dm == nil then return nil end
  local b = type(o.birdCameraData) == 'table' and o.birdCameraData[dm]
  local c = type(o.castleCameraData) == 'table' and o.castleCameraData[dm]
  if type(b) == 'table' and type(c) == 'table' and num(b.px) and num(c.px) and num(b.sx) and num(c.sx) then
    return b, c
  end
  return nil
end

local shot -- the last shot: {bird, at, steered, lx, ly, still, done}

stick_camera = function()
  if CAM.touch then
    -- a finger works it
    CAM.vx, CAM.vz, CAM.moving, CAM.parked = 0, 0, false, false
    return
  end
  if CAM.x == 0 and CAM.y == 0 and CAM.z == 0 and CAM.vx == 0 and CAM.vz == 0 and not CAM.parked then
    -- the stick at rest and the view the game's (most updates)
    CAM.moving = false
    return
  end
  local dt = frame_dt()
  local b, c = cams()
  local ws = num(worldScale)
  if not b or not ws or ws <= 0 then return end
  local dx, dy = c.px - b.px, (num(c.py) or 0) - (num(b.py) or 0)
  local horiz = mabs(dy) < mabs(dx)
  if CAM.md_level ~= levelName then
    local md = type(getLevelMetadata) == 'function' and call(getLevelMetadata, levelName)
    CAM.md_level, CAM.md_horiz = levelName, type(md) == 'table' and md.horizontalCameraSweep and true or false
  end
  if CAM.md_horiz then horiz = true end
  -- one axis at a time unless pushed well between them; in a level whose
  -- cameras stand one above the other the stick's up / down pans, and
  -- ZL / ZR zoom
  local sx, sy = CAM.x, CAM.y
  if mabs(sy) < mabs(sx) * 0.45 then sy = 0 elseif mabs(sx) < mabs(sy) * 0.45 then sx = 0 end
  local pan = horiz and sx or sy
  local zoomv = CAM.z + (horiz and sy or 0)
  local want_vx, want_vz = curve(pan, 1.6) * CAM.PAN_SPEED, curve(zoomv, 1.5) * CAM.ZOOM_SPEED
  local k = 1 - mexp(-CAM.EASE * dt)
  CAM.vx = CAM.vx + (want_vx - CAM.vx) * k
  CAM.vz = CAM.vz + (want_vz - CAM.vz) * k
  if want_vx == 0 and mabs(CAM.vx) < 0.01 then CAM.vx = 0 end
  if want_vz == 0 and mabs(CAM.vz) < 0.01 then CAM.vz = 0 end
  if CAM.vx == 0 and CAM.vz == 0 then
    CAM.moving = false
    if CAM.parked then
      -- the view stays where the stick put it, until the game takes the
      -- camera (a bird to follow) or a bird is picked up
      if cameraTargetObject ~= nil or selectedBird ~= nil or cameraFunction ~= doItAllCamera then
        CAM.parked = false
        if num(sweepSpeed) == CAM.SWEEP then gset('sweepSpeed', 0) end
      else
        gset('isSwipingCamera', true)
        gset('sweepSpeed', CAM.SWEEP)
      end
    end
    return
  end
  -- the pan: the slider, the way a finger's drag moves it (signed by where
  -- the castle is: the stick right shows what is right)
  local dist = horiz and mabs(dx) or mabs(dy)
  if CAM.vx ~= 0 and dist > 1 and not ignoreCameraSweep then
    local toward
    if horiz then
      toward = dx > 0 and CAM.vx or -CAM.vx
    else
      local _, yb = p2s(b.px / (num(physicsToWorld) or 20), b.py / (num(physicsToWorld) or 20))
      local _, yc = p2s(c.px / (num(physicsToWorld) or 20), c.py / (num(physicsToWorld) or 20))
      toward = (yc and yb and yc > yb) and -CAM.vx or CAM.vx -- the stick up looks up
    end
    local sl = (num(cameraAnimationSlider) or 0) + toward * screen_w() * dt / (dist * ws)
    sl = mmax(0, mmin(1, sl))
    gset('cameraAnimationSlider', sl)
    gset('cameraAnimationSliderTarget', sl)
    gset('sweepSpeed', CAM.SWEEP)
    gset('isSwipingCamera', true)
    if type(doItAllCamera) == 'function' then gset('cameraFunction', doItAllCamera) end
    local tgt = cameraTargetObject
    if type(tgt) == 'table' then
      -- (the flying bird too: the stick looks away from it)
      call(setCameraTargetObject, nil)
    end
    gset('allowResetToBirdCamera', false)
    CAM.parked = true
  end
  -- the zoom
  if CAM.vz ~= 0 and num(currentZoomedScale) then
    local sl = num(cameraAnimationSlider) or 0
    local cap = sl < 0.5 and b.sx or c.sx
    local lo = num(minWorldScale) or 0
    if lo > cap then lo = cap end
    local z = mmin(currentZoomedScale, mmax(b.sx, c.sx))
    local z2 = z * (1 + CAM.vz * dt)
    if CAM.vz > 0 and z2 > cap then z2 = mmax(mmin(z, cap), cap) end
    if CAM.vz < 0 and z2 < lo then z2 = mmin(z, lo) end
    if z2 > cap then z2 = cap end
    gset('currentZoomedScale', z2)
    gset('maxZoomLevel', z2 >= mmax(b.sx, c.sx) - 1e-6)
    gset('oldZoomLevel', zoomLevel) -- (no pinch in between)
    if type(doItAllCamera) == 'function' and cameraFunction == levelStartCamera then
      gset('cameraFunction', doItAllCamera)
    end
  end
  CAM.y_sling_at = -1000
  if shot then shot.steered = true end
  if not CAM.moving then
    CAM.moving = true
    vnote(sfmt('camera: the stick (slider %.2f, zoom %s in %s..%s)', num(cameraAnimationSlider) or -1,
               tostring(currentZoomedScale), tostring(minWorldScale), tostring(mmax(b.sx, c.sx))))
  end
end

-- the shot's bird is in the air (it moved in the last fifth of a second)
local STILL = 0.012 -- physics units an update: under this the bird is lying still
local function bird_flying(sh, fb)
  return sh and sh.bird == fb and not (sh.still and frame_no - sh.still >= 12)
end

local function to_slingshot(why)
  local b, c = cams()
  CAM.parked = false
  if num(sweepSpeed) == CAM.SWEEP then gset('sweepSpeed', 0) end
  if b and type(moveToBirdCamera) == 'function' then
    pcall(moveToBirdCamera, mabs(c.px - b.px))
  else
    call(updatePCCameraPanningToDirection, false)
  end
  vnote('camera: ' .. why)
end

-- Y: the game's own camera again. A bird in the air: followed. Otherwise
-- the slingshot's view; already there (or Y again within 0.75 s), the zoom
-- the level started with (the larger of the two ends' scales, as the game's
-- double tap sets it).
local function default_camera()
  CAM.vx, CAM.vz, CAM.moving, CAM.parked = 0, 0, false, false
  gset('isSwipingCamera', false)
  if num(sweepSpeed) == CAM.SWEEP then gset('sweepSpeed', 0) end
  local fb = flyingBird
  if type(fb) == 'table' and fb.name ~= nil and bird_flying(shot, fb) then
    call(setCameraTargetObject, fb)
    if type(doItAllCamera) == 'function' then gset('cameraFunction', doItAllCamera) end
    vnote('camera: Y -- the flying bird')
    return
  end
  if shot then shot.done = true end
  local b, c = cams()
  local sl = num(cameraAnimationSlider) or 0
  local at_sling = sl <= 0.02 and (num(cameraAnimationSliderTarget) or 0) == 0 and cameraTargetObject == nil
  if (at_sling or frame_no - CAM.y_sling_at < 45) and b then
    gset('currentZoomedScale', mmax(b.sx, c.sx))
    gset('maxZoomLevel', true)
    gset('oldZoomLevel', zoomLevel)
    CAM.y_sling_at = -1000
    vnote('camera: Y at the slingshot -- the starting zoom')
    return
  end
  to_slingshot('Y -- the slingshot')
  CAM.y_sling_at = frame_no
end

-- After a shot the game follows the bird and goes back to the slingshot 2 s
-- after nothing moves (GameScene: allowResetToBirdCamera, cameraResetTimer)
-- -- not while the bird's power is unused. The stick turns that off (the
-- player's view stays); something that keeps moving keeps the camera at
-- the target: 8 s after the launch, with the next bird waiting and the
-- camera not steered since, the camera goes back anyway.
shot_camera = function(cmd, aiming)
  local fb = flyingBird
  if type(fb) == 'table' and (not shot or shot.bird ~= fb) then shot = {bird = fb, at = frame_no} end
  local sh = shot
  if sh and type(fb) == 'table' and sh.bird == fb and num(fb.x) and num(fb.y) then
    if sh.lx and (fb.x - sh.lx) ^ 2 + (fb.y - sh.ly) ^ 2 > STILL * STILL then
      sh.still = nil
    elseif sh.lx and not sh.still then
      sh.still = frame_no
    end
    sh.lx, sh.ly = fb.x, fb.y
  end
  if cmd == CMD.CAMERA_DEFAULT then
    default_camera()
    return
  end
  if not sh or sh.done then return end
  if CAM.moving or CAM.touch or cmd == CMD.SLING or cmd == CMD.CASTLE then sh.steered = true end
  if aiming == 1 then sh.done = true return end
  if sh.steered then return end
  local sl = num(cameraAnimationSlider)
  if sl and sl <= 0.03 and cameraTargetObject == nil and frame_no - sh.at > 60 then
    sh.done = true -- (the game brought it back)
    return
  end
  if frame_no - sh.at < 480 or birdReady ~= true or (type(fb) == 'table' and bird_flying(sh, fb)) then return end
  sh.done = true
  to_slingshot('back to the slingshot 8 s after the shot (something still moving)')
end

-- L / the D-pad: the slingshot's view, the castle's
camera_command = function(cmd)
  if cmd == CMD.SLING then
    to_slingshot('the slingshot')
  elseif cmd == CMD.CASTLE then
    CAM.parked = false
    call(setCameraTargetObject, nil)
    call(updatePCCameraPanningToDirection, true)
    vnote('camera: the target')
  end
end
end

-- ------------------------------------------------------ the controller's aim
-- The band and the shot follow the aiming aid (g_aimingAidCursor.cursorToUse),
-- which updateDraggingCursorLagOnly makes each update from the finger -- the
-- place it had at least 0.1 s before (a phone's aiming aid). The port's
-- finger is the stick's pull: there the cursor is the finger's place now, so
-- the band, the trajectory and the shot follow the stick at once and A
-- shoots where the band shows (Angry Birds Space's port had the lag cut the
-- same way). A finger on the screen keeps the game's own aid.
local function hook_aim()
  local g = GAME
  if not g then return end
  local orig = rawget(g, 'updateDraggingCursorLagOnly')
  if type(orig) ~= 'function' or rawget(g, '__absw_aim') == orig then return end
  local wrapped = function(...)
    local r = orig(...)
    if not touch_now and selectedBird ~= nil then
      local cp, ac = cursorPhysics, g_aimingAidCursor
      if type(cp) == 'table' and num(cp.x) and num(cp.y) and type(ac) == 'table' then
        ac.cursorToUse = {x = cp.x, y = cp.y}
      end
    end
    return r
  end
  rawset(g, 'updateDraggingCursorLagOnly', wrapped)
  rawset(g, '__absw_aim', wrapped)
  note('aiming: the aiming aid follows the controller at once')
end

-- A flying bird's power aimed where it is touched: the tap's place sets it
-- (GameScene.update: screenToPhysicsTransform(cursor)): Han Solo's and
-- Lando's blasters (LAZER_SHOT), Leia's gravity ray (GRAVITY_DISRUPTOR),
-- Obi-Wan's Force push (BOMB with forceBombTargetWithClick; Vader's is a full
-- circle: no aim).
local function aimed_power(fb)
  local d = type(getObjectDefinition) == 'function' and call(getObjectDefinition, fb.name)
  if type(d) ~= 'table' then
    local bt = blockTable
    d = type(bt) == 'table' and type(bt.blocks) == 'table' and bt.blocks[fb.definition]
  end
  if type(d) ~= 'table' then return false end
  local sp = d.specialty
  if sp == 'LAZER_SHOT' or sp == 'GRAVITY_DISRUPTOR' then return true end
  if sp == 'BOMB' and d.forceBomb and d.forceBombTargetWithClick then
    return not (num(d.forceArcWidth) and d.forceArcWidth >= 6.2)
  end
  return false
end

-- ------------------------------------------------------ the offline parts
-- Rovio's store and servers are gone. The game's store is the old Fusion
-- one: natives native_initPaymentProvider / native_isPaymentInitialized /
-- iapGetItemCount / iapGetItemAt / iapBuyItem, answered by
-- inAppPurchaseBuyCallback (iap.lua) -- offline its prices spin for ever and
-- a purchase does nothing. With [game] free_shop the store answers here, in
-- the game's environment (iap.lua and Shop.lua look the natives up there at
-- call time): initialised, every product the shop knows (ui.Shop.data, by
-- its Android id) priced FREE -- drawn in the game's basic font (the price
-- font, FONT_SW_PRICE, has digits, '$', E, R and U but no F: round 1 showed
-- $0.00), the one the shop's UNLOCKED label uses -- and a purchase answered
-- on the next update -- not
-- inside iapBuyItem: purchaseShopItem starts its 60 s pending timer after
-- the call -- with inAppPurchaseBuyCallback(id, SUCCESS), the store's own
-- answer: it grants what was bought (Mighty Falcons, power-ups, bundles, the
-- two paid episodes, no ads), saves, and closes the spinner. The Mighty
-- Falcon button with none left buys the smallest pack at once: 20 for free.
--   Always: the purchase restore, the cross-promotion check and the
-- Telepods code server (a fan-run host, maybe gone) answer at once
-- (nothing / an empty reply: the game says it could not check the code).
local OX = {pending = {}, urls = {}}
do
local function product_list()
  local S = type(ui) == 'table' and ui.Shop
  if type(S) ~= 'table' or type(S.data) ~= 'table' then return nil end
  local key = call(S.getIapPurchaseIdKey) or 'iapPurchaseIdAndroid'
  local out, seen_ = {}, {}
  for _, row in ipairs(S.data) do
    local id = type(row) == 'table' and row[key]
    if type(id) == 'string' and not seen_[id] then
      seen_[id] = true
      out[#out + 1] = {id = id, price = 'FREE'}
    end
  end
  return out
end

function OX.free_shop()
  local g = GAME
  if not g or rawget(g, '__absw_free') then return end
  local list = product_list()
  if not list then return end
  rawset(g, '__absw_free', true)
  rawset(g, 'native_initPaymentProvider', function() end)
  rawset(g, 'native_isPaymentInitialized', function() return true end)
  rawset(g, 'iapGetItemCount', function() return #list end)
  rawset(g, 'iapGetItemAt', function(i) return list[(num(i) or 0) + 1] end)
  rawset(g, 'iapBuyItem', function(id, cb) OX.pending[#OX.pending + 1] = {id = id, cb = cb, at = frame_no} end)
  note(sfmt('shop: offline store answered here -- %d products, FREE (g_iapEnabled %s)', #list,
            tostring(rawget(g, 'g_iapEnabled'))))
end

-- A price label reading FREE (the shop's items, the in-level power-up
-- offer, a purchase window: each sets its priceText and then clip()s it)
-- takes the basic font (getFontBasic) before it is measured: the price font
-- has no F.
function OX.free_label()
  local T = type(ui) == 'table' and rawget(ui, 'Text')
  local g = GAME
  if type(T) ~= 'table' or not g or rawget(T, '__absw_free') then return end
  local orig = rawget(T, 'clip')
  local basic = rawget(g, 'getFontBasic')
  if type(orig) ~= 'function' or type(basic) ~= 'function' then return end
  rawset(T, '__absw_free', true)
  rawset(T, 'clip', function(self, ...)
    if self.text == 'FREE' and self.name == 'priceText' and self.getFontFunction ~= basic and
       type(self.setFont) == 'function' then
      pcall(self.setFont, self, basic)
    end
    return orig(self, ...)
  end)
end

-- What was bought, shown (round 3: "it just updated the count"). The game
-- has no popup of its own for a purchase -- on Android the store's payment
-- sheet was the feedback -- so a Mighty Falcon or power-up pack bought shows
-- in the game's own reward popup (RewardPopup, the one the story's free
-- Falcons use): "Thank you!" (TEXT_LIKE_CONFIRMED_TITLE), the pack's shop
-- picture and its count, its check button to close it. RewardPopup pauses
-- the game while it shows and lets it go on when it closes: the pause it
-- found (a level's shop) is kept.
function OX.bought_popup(id)
  local U = ui
  local RP = type(U) == 'table' and rawget(U, 'RewardPopup')
  local Sh = type(U) == 'table' and U.Shop
  local em, ev = eventManager, events
  if type(RP) ~= 'table' or type(RP.new) ~= 'function' or type(Sh) ~= 'table' or type(em) ~= 'table' or
     type(ev) ~= 'table' or not ev.EID_PUSH_FRAME then
    return
  end
  local row = call(Sh.getDataById, id)
  if type(row) ~= 'table' or (row.purchaseType ~= 'ME' and row.purchaseType ~= 'POWERUP') then return end
  local qty = num(row.quantity)
  if not qty or qty <= 0 then return end
  local was_off = g_disableGameupdate == true
  local popup = RP:new({name = 'abswPurchasePopup', falcons = qty, inMenuSpace = false, returnValue = function() end})
  if type(popup) ~= 'table' then return end
  local bg = child(popup, 'bg')
  local title = bg and child(bg, 'title')
  local thanks = type(res) == 'table' and call(res.getString, 'TEXTS_BASIC', 'TEXT_LIKE_CONFIRMED_TITLE')
  if type(title) == 'table' and type(thanks) == 'string' and thanks ~= '' then title.text = thanks end
  local pic = bg and child(bg, 'contentImage')
  if type(pic) == 'table' and type(row.image) == 'string' and type(pic.setImage) == 'function' then
    pcall(pic.setImage, pic, row.image)
  end
  local footer = bg and child(bg, 'footer')
  if type(footer) == 'table' then footer.text = '' end
  -- (the shop's pictures carry their count: "x50", "x140 each" -- round 4)
  local count = bg and child(bg, 'falconMultiplier')
  if type(count) == 'table' then count.text = '' end
  -- (the layout centres the picture on its pivot, beside the count -- the
  -- Falcon icon's pivot is in its middle, the shop's pictures' at a corner:
  -- Ryujinx had a pack 185 x 198 hanging down to the right, over the check
  -- button; it goes under the title, in the middle of the popup)
  local lay = RP.layout
  if type(lay) == 'function' and type(pic) == 'table' then
    popup.layout = function(self, ...)
      local r = lay(self, ...)
      local gp = type(res) == 'table' and res.getSpritePivot
      local px, py
      if type(gp) == 'function' and type(pic.image) == 'string' then px, py = gp(pic.image) end
      if num(px) and num(py) and num(pic.w) and num(pic.h) and num(pic.x) and num(pic.y) then
        local cx = type(title) == 'table' and num(title.x) or pic.x
        pic.x, pic.y = cx + px - pic.w * 0.5, pic.y + py - pic.h * 0.5
      end
      return r
    end
  end
  -- (the shop open, GameScene draws it alone -- its drawTarget: a popup
  -- pushed over it took the touches but was never drawn, round 3's first
  -- try; everything is drawn while the popup shows, the shop on top of the
  -- level as before, the popup on top of the shop)
  local scene = root_page()
  local only = type(scene) == 'table' and scene.drawTarget or nil
  if only then scene.drawTarget = nil end
  local exit = RP.onExit
  popup.onExit = function(self, ...)
    if type(exit) == 'function' then exit(self, ...) end
    if was_off and type(disableGameUpdate) == 'function' then disableGameUpdate() end
    if only and scene.drawTarget == nil and type(scene.children) == 'table' then
      for _, c in ipairs(scene.children) do
        if c == only then scene.drawTarget = only end
      end
    end
  end
  -- (queued: pushed where the game pushes its own frames, not from inside
  -- whatever game function this script runs in)
  local push = type(em.queueEvent) == 'function' and em.queueEvent or em.notify
  push(em, {id = ev.EID_PUSH_FRAME, target = popup})
  note(sfmt('shop: the purchase shown (%s x%d)%s', lname(row.image), qty, only and ', over the shop' or ''))
end

-- each update: the purchases asked for in an earlier update, answered
function OX.answer()
  if #OX.pending > 0 then
    local keep = {}
    for _, p in ipairs(OX.pending) do
      if p.at < frame_no then
        local cb = p.cb
        local f = type(cb) == 'function' and cb or (GAME and GAME[type(cb) == 'string' and cb or 'inAppPurchaseBuyCallback'])
        local ok, err = pcall(f, p.id, num(BUY_CALLBACK_STATUS_SUCCESS) or 0, 0)
        note(sfmt('shop: %s given%s', (ssub(tostring(p.id), 1, 64):gsub('[^%w]', '.')),
                  ok and '' or (' -- error ' .. lname(err))))
        if ok then
          local shown, why = pcall(OX.bought_popup, p.id)
          if not shown then note('shop: no popup -- ' .. lname(why)) end
        end
      else
        keep[#keep + 1] = p
      end
    end
    OX.pending = keep
  end
  if #OX.urls > 0 then
    local keep = {}
    for _, u in ipairs(OX.urls) do
      if u.at < frame_no then
        local f = type(u.cb) == 'function' and u.cb or (GAME and type(u.cb) == 'string' and GAME[u.cb])
        pcall(f, u.url, '')
      else
        keep[#keep + 1] = u
      end
    end
    OX.urls = keep
  end
end

function OX.offline()
  local g = GAME
  if not g or rawget(g, '__absw_offline') then return end
  rawset(g, '__absw_offline', true)
  rawset(g, 'iapRestoreItems', function() end)
  rawset(g, 'native_iapRestorePurchases', function() end)
  rawset(g, 'checkInstalledAppsOnline', function() end)
  rawset(g, 'native_startURLThread', function(url, cb)
    OX.urls[#OX.urls + 1] = {url = url, cb = cb, at = frame_no}
    vnote('the code server: no network (' .. lname(url) .. ')')
  end)
end

-- The pause page (PausePage.draw) lays black over the level, its opacity
-- following the page as it slides in, to fully opaque. It is dimmed here
-- instead: the page's first drawRect (that cover) at PAUSE_DIM of it, so the
-- level shows through (Angry Birds Space's port).
local PAUSE_DIM = 0.6
function OX.dim_pause_page()
  local P = type(ui) == 'table' and rawget(ui, 'PausePage')
  if type(P) ~= 'table' or rawget(P, '__absw_dim') or type(rawget(P, 'draw')) ~= 'function' then return end
  local orig = rawget(P, 'draw')
  local env = getfenv(orig)
  if type(env) ~= 'table' then return end
  rawset(P, '__absw_dim', true)
  rawset(P, 'draw', function(self, ...)
    local had = rawget(env, 'drawRect')
    local dr = env.drawRect
    if type(dr) ~= 'function' then return orig(self, ...) end
    local first = true
    rawset(env, 'drawRect', function(r, g, b, a, ...)
      if first then
        first = false
        if type(a) == 'number' then a = a * PAUSE_DIM end
      end
      return dr(r, g, b, a, ...)
    end)
    local ok, e = pcall(orig, self, ...)
    rawset(env, 'drawRect', had)
    if not ok then error(e, 0) end
  end)
end

-- The power-ups bar (PowerupSlider) opens as it was last left
-- (SettingsWrapper:getIsPowerUpSliderOpen): folded when a level starts, so
-- it covers nothing; '-' opens it (the level's own menu, below).
function OX.fold_powerup_bar()
  local SW = SettingsWrapper
  if type(SW) ~= 'table' or rawget(SW, '__absw_fold') or type(SW.getIsPowerUpSliderOpen) ~= 'function' then return end
  rawset(SW, '__absw_fold', true)
  rawset(SW, 'getIsPowerUpSliderOpen', function() return false end)
end

-- The nag after a level is restarted a few times in a row (Yoda's "use a
-- power-up" popup, PowerupIAPPopup: gamescene.lua pushes it when
-- SettingsWrapper:getTimesLevelRestartedInARow(level) equals
-- getCurrentPupuFrequency()): a frequency no count reaches. (Round 2: the
-- player asked for no nagging screens; the shop's power-ups stay.)
-- The episodes' holographic Emperor (EpisodeSelectionFrame: the Star Wars
-- II advert, appearing every few seconds at a random place; a tap opens a
-- store link) comes only with g_ShowSWIIpromo (buildSettings.lua sets it
-- true): off, and one already showing hidden. (Round 3: the player found it
-- annoying even out of the focus's reach.)
local function no_pupu() return -1 end
function OX.no_nags()
  if GAME and rawget(GAME, 'g_ShowSWIIpromo') ~= false then
    gset('g_ShowSWIIpromo', false)
    note('nags: the Emperor (Star Wars II advert) is off')
  end
  local em = LSC.buttons.emperorButton
  if type(em) == 'table' and em.visible == true then em.visible = false end
  local SW = SettingsWrapper
  if type(SW) ~= 'table' or rawget(SW, 'getCurrentPupuFrequency') == no_pupu then return end
  if type(SW.getCurrentPupuFrequency) ~= 'function' then return end
  rawset(SW, 'getCurrentPupuFrequency', no_pupu)
  note('nags: the power-up popup after restarts is off')
end
end

-- ------------------------------------------------------ the focused button, as drawn
-- A menu button held down by a finger grows (ScallableButton: scaleX up to
-- maxScale, 1.1 x minScale) about its pivot: the port's ring around it
-- follows. id:scale:pu:pv, thousandths; pu, pv = the pivot in the button's
-- box (at rest).
local function focus_state(id)
  local f = id and id > 0 and frame_of[id] or nil
  if type(f) ~= 'table' then return '-' end
  local scale = 1
  local mn, sx = num(f.minScale), num(f.scaleX)
  if mn and sx and mn ~= 0 then
    local v = mabs(sx / mn)
    if v > 0.5 and v < 1.5 then scale = v end
  end
  local x0, y0, w, h = box(f)
  local pu, pv = 0.5, 0.5
  if x0 and w > 0 and h > 0 then
    pu = ((num(f.x) or 0) - x0) / w
    pv = ((num(f.y) or 0) - y0) / h
  end
  return sfmt('%d:%d:%d:%d', id, scale * 1000 + 0.5, pu * 1000 + 0.5, pv * 1000 + 0.5)
end

-- ---------------------------------------------- the main menu's sliders
-- The gear (optionsButton, TOGGLE_OPTIONS) slides out optionsSlider, the
-- links button (rightSliderButton, TOGGLE_RIGHT_OPTIONS) rightSlider; each a
-- MainMenuSlider with state OPEN / OPENING / CLOSING / CLOSED. B closes the
-- open one the way the game does: a touch on its button. With both out, the
-- one opened last.
do
local slider_opened = setmetatable({}, {__mode = 'k'})
open_slider = function()
  local root = root_page()
  if not root then return nil end
  local best, bt
  for _, k in ipairs({{'optionsSlider', 'optionsButton'}, {'rightSlider', 'rightSliderButton'}}) do
    local sl = LSC.sliders[k[1]]
    if type(sl) == 'table' then
      if sl.state == 'OPEN' or sl.state == 'OPENING' then
        if not slider_opened[sl] then slider_opened[sl] = frame_no end
        local b = LSC.buttons and LSC.buttons[k[2]]
        if type(b) == 'table' and (not bt or slider_opened[sl] > bt) then
          best, bt = {b, k[1]}, slider_opened[sl]
        end
      else
        slider_opened[sl] = nil
      end
    end
  end
  if best then return root, best[1], best[2] end
  return nil
end

-- the page is the main menu (Android's back there asks to quit)
is_main_menu = function()
  if menu_level() ~= 'main' then return false end
  return child(root_page(), 'mainMenu') ~= nil
end
end

-- ------------------------------------------------------- class names
-- (for the log: the class of a frame, by the game's globals)
local class_name
do
local class_names
class_name = function(f)
  if not class_names then
    class_names = setmetatable({}, {__mode = 'k'})
    local function scan(t, prefix, depth)
      for k, v in pairs(t) do
        if type(k) == 'string' and type(v) == 'table' and class_names[v] == nil then
          if type(rawget(v, 'new')) == 'function' or type(rawget(v, 'init')) == 'function' then
            class_names[v] = prefix .. k
          end
          if depth < 1 and k == 'ui' then scan(v, k .. '.', depth + 1) end
        end
      end
    end
    if GAME then pcall(scan, GAME, '', 0) end
    pcall(scan, real_G, '', 0)
  end
  local m = getmetatable(f)
  for _ = 1, 6 do
    if m == nil then return '?' end
    local n = class_names[m] or (type(rawget(m, '__index')) == 'table' and class_names[rawget(m, '__index')])
    if n then return n end
    m = getmetatable(m)
  end
  return '?'
end
end

-- ------------------------------------------------------------- the log
local say_screen, seek_game
local touch_until = -100
do
local said_sig
say_screen = function(sig)
  if sig == said_sig then return end
  said_sig = sig
  local root = root_page()
  local head = sfmt('screen %s: %s', sig, lname(root and class_name(root) or '-'))
  if CP.now then
    head = head .. sfmt(' camera page %s of %s', tostring(CP.now), tostring(type(originalCameras) == 'table' and #originalCameras))
  elseif pager then
    head = head .. sfmt(' pager page %s of %s', tostring(num(pager.current_anchor)),
                        tostring(type(pager.anchors) == 'table' and #pager.anchors or '-'))
  end
  head = head .. sfmt(' -- %d items:', #desc)
  local line = head
  for i = 1, #desc do
    if #line + #desc[i] > 500 then
      note(line)
      line = '  ...'
    end
    line = line .. ' ' .. desc[i]
  end
  note(line)
end

-- the game's environment, found (again every 5 s: a new state after a reload)
seek_game = function()
  if GAME and frame_no % 300 ~= 0 then return end
  local g, lvl = find_game()
  if g and g ~= GAME then
    GAME = g
    note(sfmt('game environment found (call level %d)', lvl))
  elseif not g and not GAME and (frame_no < 4 or frame_no % 600 == 0) then
    local seen_ = {}
    for l = 1, 16 do
      local ok, e = pcall(getfenv, l)
      if not ok and sfind(tostring(e), 'invalid level', 1, true) then break end
      seen_[#seen_ + 1] = sfmt('%d=%s', l, not ok and 'tail' or e == real_G and 'G' or ssub(tostring(e), 8))
    end
    note('no game environment yet; stack envs ' .. concat(seen_, ';'))
  end
end
end

-- ------------------------------------------------- the level's own menu
-- '-' opens the power-ups (the PowerupSlider: clone bird, detonator,
-- blaster droid, lightsaber sling) and lets the focus move between them and
-- the Mighty Falcon as in any menu; A uses one, as a finger's tap does. It
-- closes with '-' or B, and by itself once something happened: a bird taken
-- or another on the slingshot (a power-up's clone, the Falcon's bait), a
-- tutorial, the shop, the pause page, the slider folded by the game.
hud_menu = {on = false}
local hud_menu_close, hud_menu_open, hud_menu_watch
do
local function slider_of(root)
  local name = type(PowerupManager) == 'table' and PowerupManager.POWERUP_SLIDER_NAME or 'PowerupSlider'
  local s = child(root, name) or child(root, 'PowerupSlider')
  if type(s) == 'table' and type(s.toggle) == 'function' then return s end
  return nil
end

hud_menu_close = function(root, why)
  if not hud_menu.on then return end
  hud_menu.on = false
  local s = root and slider_of(root)
  if s and hud_menu.opened and (s.state == 'OPEN' or s.state == 'OPENING') and s.inputActive ~= false then
    call(s.toggle, s)
  end
  vnote('the level\'s menu closes (' .. why .. ')')
end

hud_menu_open = function(root)
  local s = slider_of(root)
  local me = child(root, 'MEButton')
  if not s and not (me and live(me)) then return end
  hud_menu.on = true
  hud_menu.opened = false
  hud_menu.bird = currentBirdName
  hud_menu.at = frame_no
  if s and s.visible ~= false and s.inputActive ~= false and (s.state == 'CLOSED' or s.state == 'CLOSING') then
    call(s.toggle, s)
    hud_menu.opened = true
  end
  vnote('the level\'s menu opens (power-ups, the Mighty Falcon)')
end

hud_menu_watch = function(root)
  if not hud_menu.on then return end
  if selectedBird ~= nil then return hud_menu_close(root, 'a bird taken') end
  if frame_no - hud_menu.at > 2 and currentBirdName ~= hud_menu.bird and currentBirdName ~= nil then
    return hud_menu_close(root, 'another bird on the slingshot')
  end
  if g_tutorialShowing or g_disableGameupdate == true then return hud_menu_close(root, 'a tutorial or the shop') end
  local s = slider_of(root)
  if s and hud_menu.opened and frame_no - hud_menu.at > 30 and (s.state == 'CLOSED' or s.state == 'CLOSING') then
    return hud_menu_close(root, 'the power-ups folded')
  end
end
end

-- ---------------------------------------------------------------- frame
-- A level: where the bird and the slingshot are, what can be done; the
-- camera, pause, restart and power-up requests. Returns the report's level
-- fields (S), or nil when no level is on.
local S = {}
-- the game's isLevelEnded: a 'LevelEnd' anywhere under the root -- getChild
-- walks the level's whole tree, twice an update here (round 1: a fifth of a
-- millisecond each); the level end is pushed onto the root in a LevelEndRoot
local function level_end_shown(root)
  local ch = type(root) == 'table' and root.children
  if type(ch) ~= 'table' then return false end
  for i = #ch, 1, -1 do
    local c = ch[i]
    if type(c) == 'table' then
      if c.name == 'LevelEnd' or child(c, 'LevelEnd') then return true end
    end
  end
  return false
end

local function level_frame(cmd, px, py, z)
  if not in_level() then
    hud_menu.on = false
    CAM.vx, CAM.vz, CAM.moving, CAM.parked = 0, 0, false, false
    return nil
  end
  local root = root_page()
  local H = child(root, 'gameHud')
  local pp = H and child(H, 'pausePage')
  if not H or not pp then return nil end
  local sw, sh = screen_w(), screen_h()
  S.mode, S.ready, S.bx, S.by, S.lx, S.ly, S.pull, S.aiming, S.special = MODE_MENU, 0, -1, -1, -1, -1, 0, 0, 0
  S.tx, S.ty, S.fl = -1, -1, 0
  -- the level's button on its episode's page (the focus comes back to it)
  S.lkey = type(levelName) == 'string' and level_keys[levelName] or 0
  local paused = pp.visible == true
  if paused then hud_menu_close(root, 'paused') else pcall(hud_menu_watch, root) end
  if cmd == CMD.POWERUPS and not paused then
    if hud_menu.on then hud_menu_close(root, '-') else pcall(hud_menu_open, root) end
  end
  PROF.mark('b1_hud')
  -- a frame pushed over the level that takes every touch (a tutorial, the
  -- shop, a prompt, a level's end), or the game held (g_disableGameupdate)
  local covered = false
  local ch = root.children
  if type(ch) == 'table' then
    for i = #ch, 1, -1 do
      local c = ch[i]
      if live(c) and SC.modal(c) then
        covered = true
        break
      end
    end
  end
  local ended = levelCompleted == true or levelFailed == true or (num(levelCompleteTimer) or 0) > 0 or
                  level_end_shown(root)
  PROF.mark('b2_cover')
  if paused then
    S.mode = MODE_PAUSED
    S.fl = FLAG.PAUSE_PAGE
  elseif hud_menu.on then
    S.mode = MODE_MENU
    S.fl = FLAG.HUD_MENU
  elseif covered or g_tutorialShowing or g_disableGameupdate == true or level_end_shown(root) then
    S.mode = MODE_MENU
  elseif ended then
    S.mode = MODE_ENDED
  else
    local world = type(objects) == 'table' and objects.world
    local bird = type(world) == 'table' and currentBirdName ~= nil and world[currentBirdName]
    local L = levelStartPosition
    if type(L) == 'table' and num(L.x) and num(L.y) then
      local x, y = p2s(L.x, L.y)
      -- the full shot: limitDragVector's cap, 2.5 x gameWorldScale / 0.25
      -- (10 physics units; the band stops at 5.4, the power goes on)
      local gws = num(gameWorldScale) or 1
      local cap = useAccelerometerControls and 5.4 * gws or 10 * gws
      local ex = p2s(L.x + cap, L.y)
      if x and ex then
        S.lx, S.ly = x / sw, y / sh
        S.pull = mabs(ex - x) / sw
      end
    end
    S.aiming = selectedBird ~= nil and 1 or 0
    if type(bird) == 'table' and num(bird.x) then
      local x, y = p2s(bird.x, bird.y)
      if x then S.bx, S.by = x / sw, y / sh end
    end
    local fb = flyingBird
    if type(fb) == 'table' and birdSpecialtyAvailable == true then
      S.special = 1
      -- a power aimed where it is touched: 2, and the flying bird's place
      -- for the port's hand to start from
      local ok, aimed = pcall(aimed_power, fb)
      if ok and aimed then S.special = 2 end
    end
    local fbx, fby
    if S.special == 2 and num(fb.x) then
      local x, y = p2s(fb.x, fb.y)
      if x then fbx, fby = x / sw, y / sh end
    end
    if type(bird) == 'table' and S.bx >= 0 and S.special == 0 and birdReady == true and not ignorePlayerInput then
      S.mode, S.ready = MODE_AIM, 1
    elseif type(fb) == 'table' then
      S.mode = MODE_FLIGHT
    else
      S.mode = MODE_WAIT
    end
    if S.mode ~= MODE_FLIGHT and S.aiming == 1 then S.mode = MODE_AIM end
    if S.mode == MODE_FLIGHT and fbx then S.bx, S.by = fbx, fby end
    if ignorePlayerInput and S.aiming == 0 then S.mode, S.ready = MODE_WAIT, 0 end
    PROF.mark('b3_state')
    -- the right stick and the zoom buttons
    CAM.x, CAM.y, CAM.z = px or 0, py or 0, z or 0
    pcall(stick_camera)
    pcall(shot_camera, cmd, S.aiming)
    if cmd == CMD.SLING or cmd == CMD.CASTLE then pcall(camera_command, cmd) end
    PROF.mark('b4_cam')
  end
  if S.mode ~= MODE_AIM and S.mode ~= MODE_FLIGHT and S.mode ~= MODE_WAIT then
    CAM.vx, CAM.vz, CAM.moving = 0, 0, false
  end
  if cmd == CMD.PAUSE then
    if paused then
      call(H.returnToGame, H)
    elseif S.mode ~= MODE_ENDED and not covered and not level_end_shown(root) then
      hud_menu_close(root, 'paused')
      call(togglePausePage)
    end
  elseif cmd == CMD.RESTART then
    -- what the pause page's and the level end's Restart do (no restart
    -- button on the HUD on Android)
    local em, ev = eventManager, events
    if type(em) == 'table' and type(ev) == 'table' and ev.EID_LEVEL_RESTART_CLICKED then
      hud_menu_close(root, 'restart')
      call(em.queueEvent, em, {id = ev.EID_LEVEL_RESTART_CLICKED})
      vnote('X: the level restarts')
    end
  end
  return S
end

-- The credits (CreditsFrame: a crawl; each update its lines move by dt, or
-- by kineticVelocity, a finger's fling that eases off by itself): the left
-- stick's up / down (or the D-pad's) push it -- slow at first, quicker the
-- longer it is held, harder pushed quicker; let go, the crawl's own easing
-- brings it back to its pace.
local menu_frame
do
local cred = {dir = 0, held = 0, v = 0}
local function credits_frame()
  if menu_level() ~= 'credits' then return nil end
  local root = root_page()
  local c = root and child(root, 'CreditsFrame')
  if type(c) == 'table' and c.kineticVelocity ~= nil or (type(c) == 'table' and type(c.text) == 'table') then return c end
  return nil
end
local function credits_scroll(cf, sy)
  local dt = frame_dt()
  local dir = sy > 0.15 and 1 or sy < -0.15 and -1 or 0
  if dir == 0 then
    cred.dir, cred.held, cred.v = 0, 0, 0
    return
  end
  if dir ~= cred.dir then cred.dir, cred.held, cred.v = dir, 0, 0 end
  cred.held = cred.held + dt
  local target = mmin(0.05 + cred.held * 0.15, 0.35) * mmin(1, mabs(sy) * 1.25)
  cred.v = cred.v + (target - cred.v) * (1 - mexp(-15 * dt))
  cf.kineticVelocity = dir * cred.v
end

local sig_since
menu_frame = function(flags, focus, reveal_id, py)
  SC.focus_f = focus and focus > 0 and frame_of[focus] or nil
  -- (a button pressed, a finger: things open and move for a moment)
  if bit(flags, IN.INPUT) or bit(flags, IN.TOUCH) then LSC.burst = frame_no + 20 end
  local nb, list, sig = buttons()
  if sig ~= sig_since then sig_since = sig end
  local fl = 0
  if reveal_id and reveal_id > 0 then pcall(reveal, reveal_id) end
  if verbose then pcall(say_screen, sig) end
  local paged = CP.now ~= nil
  if paged then
    fl = fl + FLAG.PAGED
    if GL.on then
      fl = fl + FLAG.GLIDING
    elseif turning(CP) then
      fl = fl + FLAG.TURNING
      if revealing and revealing.cp then fl = fl + FLAG.REVEALING end
    elseif revealing and revealing.cp then
      revealing = nil
    end
  else
    if revealing and (revealing.cp or revealing.p ~= pager or not turning(pager)) then
      revealing = nil -- arrived, or turned elsewhere since (a finger, L / R)
    end
    if pager then
      fl = fl + FLAG.PAGED
      if turning(pager) then
        fl = fl + FLAG.TURNING
        local r = revealing
        if r and r.p == pager and num(pager.target_anchor) == r.k then fl = fl + FLAG.REVEALING end
      end
    end
  end
  local cf = credits_frame()
  if cf then
    fl = fl + FLAG.CREDITS
    pcall(credits_scroll, cf, num(py) or 0)
  end
  if main_menu then
    fl = fl + FLAG.MAIN_MENU
    if side_btn then fl = fl + FLAG.SIDE_OPEN end
  end
  -- a screen to tap anywhere: a tutorial before its close button shows, a
  -- comic, the boot splash
  local root = root_page()
  if LSC.full == frame_no then fl = fl + FLAG.FULL_SCAN end
  if tap_anywhere or (root and (root.name == 'startSequencePage' or
                                is_a(root, type(ui) == 'table' and rawget(ui, 'StartSequencePage')))) then
    fl = fl + FLAG.TAP_ANYWHERE
  else
    local md = type(getLevelMetadata) == 'function' and call(getLevelMetadata, levelName)
    if type(md) == 'table' and md.type == 'comic' and nb == 0 then fl = fl + FLAG.TAP_ANYWHERE end
  end
  local fst = '-'
  if bit(flags, IN.FSTATE) then
    local ok, v = pcall(focus_state, focus)
    if ok and v then fst = v end
  end
  return nb, list, sig, fl, fst
end
end

local function take_reqs()
  local r = '-'
  if #reqs > 0 then
    r = concat(reqs, ','):gsub('[^%w_:,%.%-;=+]', '')
    if r == '' then r = '-' end
    reqs = {}
  end
  return r
end

local frame
function A.frame(...)
  frame_no = frame_no + 1
  GC.live = true
  local ok, r = pcall(frame, ...)
  GC.live = false
  if not ok then error(r, 0) end
  return r
end

frame = function(cmd, px, py, z, flags, focus, reveal_id)
  seek_game()
  flags = flags or 0
  cmd = num(cmd) or 0
  local arg = math.floor(cmd / 256)
  cmd = cmd % 256
  verbose = bit(flags, IN.LOG)
  PROF.start()
  if bit(flags, IN.TOUCH) then touch_until = frame_no + 30 end
  CAM.touch = bit(flags, IN.TOUCH)
  touch_now = CAM.touch
  GL.touch = CAM.touch
  if GAME then
    pcall(OX.offline)
    pcall(OX.answer)
    if bit(flags, IN.FREE_SHOP) then
      local ok, err = pcall(OX.free_shop)
      if not ok and frame_no % 600 == 1 then note('shop: ' .. lname(err)) end
      pcall(OX.free_label)
    end
    if frame_no % 30 == 3 then
      pcall(hook_aim)
      pcall(OX.dim_pause_page)
      pcall(OX.fold_powerup_bar)
      pcall(OX.no_nags)
    end
  end
  pcall(CP.update)
  pcall(GL.update)
  PROF.mark('a_hooks')
  local sw, sh = screen_w(), screen_h()
  local game = type(menuManager) == 'table' and 1 or 0
  local L = level_frame(cmd, px, py, z)
  local mode = L and L.mode or MODE_MENU
  local fl = L and L.fl or 0
  PROF.mark('b_level')

  local nb, list, sig, fst = 0, '', 'none', '-'
  if bit(flags, IN.ITEMS) and mode ~= MODE_AIM and mode ~= MODE_FLIGHT and mode ~= MODE_WAIT then
    local mfl
    nb, list, sig, mfl, fst = menu_frame(flags, focus, reveal_id, py)
    fl = fl + mfl
  end
  local tx, ty = L and L.tx or -1, L and L.ty or -1
  if cmd == CMD.CLOSE_SIDE then
    -- B on the main menu: the open slider's button, touched (where the scan
    -- placed it)
    local ok, root, b, which = pcall(open_slider)
    local e = ok and root and ids[b] and seen[ids[b]]
    if e then
      tx, ty = e.x / screen_w(), e.y / screen_h()
      vnote('B closes the ' .. which)
    end
  end

  if (cmd == CMD.PAGE_NEXT or cmd == CMD.PAGE_PREV) and menu_level() == 'episodes' and CP.page_now() then
    -- L / R on the episodes: the carousel
    cmd, arg = cmd == CMD.PAGE_NEXT and CMD.SPIN_RIGHT or CMD.SPIN_LEFT, 0
  end
  if cmd == CMD.SPIN_LEFT or cmd == CMD.SPIN_RIGHT then
    pcall(GL.spin, cmd == CMD.SPIN_RIGHT and 1 or -1, arg > 0 and arg / 1000 or nil)
  elseif cmd == CMD.PAGE_NEXT or cmd == CMD.PAGE_PREV then
    local right = cmd == CMD.PAGE_NEXT
    if CP.page_now() then
      CP.why = 'the controller (L/R, or a push past the last button)'
      CP.PAGE_SECS = 0.6
      pcall(CP.flip, right)
    else
      if not pager then buttons(true) end
      if pager then
        turn_why = 'the controller (L/R, or a push past the last button)'
        if right then pcall(pager.next, pager) else pcall(pager.previous, pager) end
      end
    end
  end

  -- (the same item list as the last report: '=', the port keeps its own copy
  -- -- neither side formats or reads 47 buttons again on a still screen)
  if nb > 0 and LSC.ver and LSC.sent_ver == LSC.ver and LSC.sent_n == nb then
    list = '='
  else
    LSC.sent_ver, LSC.sent_n = nb > 0 and LSC.ver or nil, nb
  end
  PROF.mark('g_tail')
  PROF.report()
  if L then
    return sfmt('%d %d %.1f %.1f %d %.4f %.4f %.4f %.4f %.4f %d %d %.4f %.4f %s %s %s %.3f %d %d %d %s',
                game, mode, sw, sh, L.ready, L.bx, L.by, L.lx, L.ly, L.pull, L.aiming, L.special, tx, ty, sig,
                take_reqs(), fst, num(time) or -1, L.lkey or 0, fl, nb, list)
  end
  return sfmt('%d %d %.1f %.1f 0 -1 -1 -1 -1 0 0 0 %.4f %.4f %s %s %s %.3f 0 %d %d %s', game, mode, sw, sh, tx, ty,
              sig, take_reqs(), fst, num(time) or -1, fl, nb, list)
end

-- ------------------------------------------------------------ the dump
-- The UI tree as the scan sees it, for debug.log (the test script's "lua").
local function dump_frame(f, ox, oy, depth, out, base)
  if depth > 12 or type(f) ~= 'table' or #out > 400 then return end
  local fx, fy = num(f.x) or 0, num(f.y) or 0
  if depth == 1 then fx, fy = 0, 0 end
  local x, y, w, h = box(f)
  local bs = x and sfmt('box %.0f,%.0f %.0fx%.0f', ox + x, oy + y, w, h) or 'no box'
  out[#out + 1] = sfmt('%s%s "%s" at %.0f,%.0f %s%s%s%s img=%s rv=%s%s', string.rep(' ', depth), class_name(f),
                       tostring(f.name), ox + fx, oy + fy, bs, live(f) and '' or ' HIDDEN',
                       handles(f, base) and ' TOUCH' or '', type(f.scroll) == 'table' and ' SCROLL' or '',
                       tostring(f.image), tostring(f.returnValue), f.disabled == true and ' DISABLED' or '')
  if not live(f) then return end
  local cx, cy = ox + fx, oy + fy
  if type(f.scroll) == 'table' then
    cx = cx - (num(f.scroll.x) or 0)
    cy = cy - (num(f.scroll.y) or 0)
  end
  local ch = f.children
  if type(ch) == 'table' then
    for i = #ch, 1, -1 do dump_frame(ch[i], cx, cy, depth + 1, out, base) end
  end
end

function A.dump()
  local out = {}
  local base = base_handler()
  out[1] = sfmt('screen %.0fx%.0f, frame %d, level %s folder %s, cursor %s,%s', screen_w(), screen_h(), frame_no,
                tostring(levelName), tostring(currentFolder), tostring(type(cursor) == 'table' and cursor.x),
                tostring(type(cursor) == 'table' and cursor.y))
  local root = root_page()
  if root then pcall(dump_frame, root, 0, 0, 1, out, base) end
  local nb, list, sig = buttons(true)
  out[#out + 1] = sfmt('scan: sig %s, %d items: %s', sig, nb, list)
  if CP.page_now() then
    out[#out + 1] = sfmt('camera pages: now %s, currentCamera %s of %s, slider %s target %s sweep %s settled %s',
                         tostring(CP.page_now()), tostring(currentCamera), tostring(#originalCameras),
                         tostring(cameraAnimationSlider), tostring(cameraAnimationSliderTarget),
                         tostring(sweepSpeed), tostring(CP.settled()))
  end
  if in_level() then
    local o, dm = objects, deviceModel
    local b = type(o) == 'table' and type(o.birdCameraData) == 'table' and o.birdCameraData[dm] or nil
    local c = type(o) == 'table' and type(o.castleCameraData) == 'table' and o.castleCameraData[dm] or nil
    out[#out + 1] = sfmt('level: %s bird %s ready %s selected %s flying %s special %s slider %s zoom %s ws %s '
                         .. 'camera %s,%s x%s .. %s,%s x%s minWorldScale %s', tostring(levelName),
                         tostring(currentBirdName), tostring(birdReady), tostring(selectedBird ~= nil),
                         tostring(flyingBird ~= nil), tostring(birdSpecialtyAvailable), tostring(cameraAnimationSlider),
                         tostring(currentZoomedScale), tostring(worldScale), tostring(b and b.px), tostring(b and b.py),
                         tostring(b and b.sx), tostring(c and c.px), tostring(c and c.py), tostring(c and c.sx),
                         tostring(minWorldScale))
  end
  return concat(out, '\n')
end
