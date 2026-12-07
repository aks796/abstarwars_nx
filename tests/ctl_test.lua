-- ctl_test.lua -- host-side mock test for absw_ctl.lua (LuaJIT, Lua 5.1
-- semantics): a fake Angry Birds Star Wars environment (one GameScene root,
-- camera pages, a level) and the script's report checked against it.
--   luajit tests/ctl_test.lua source/absw_ctl.lua
local src = io.open(arg[1]):read('*a')
local chunk = assert(loadstring(src, '=absw_ctl'))
chunk()
local A = __absw
assert(A and A.frame)

local passed = 0
local function ok(cond, what)
  if not cond then error('FAIL: ' .. what, 2) end
  passed = passed + 1
end

-- ---------------- the fake game
local G = setmetatable({}, {__index = _G})
_G.gamelua = G
local calls = {}
local function class(base)
  local c = {}
  c.__index = c
  if base then setmetatable(c, {__index = base}) end
  c.new = function(self, t)
    t = t or {}
    if t.visible == nil then t.visible = true end
    if t.active == nil then t.active = true end
    t.children = t.children or {}
    return setmetatable(t, c)
  end
  c.init = function() end
  return c
end
local Frame = class()
function Frame.onPointerEvent() end
function Frame.getChild(self, n)
  for _, c in ipairs(self.children) do if c.name == n then return c end end
  for _, c in ipairs(self.children) do local r = c.getChild and c:getChild(n); if r then return r end end
end
local Image = class(Frame)
function Image.drawSelf() end
local ImageButton = class(Image)
function ImageButton.onPointerEvent() return nil end
function ImageButton.hitTest() end
local ScallableButton = class(Image)
function ScallableButton.onPointerEvent() return nil end
function ScallableButton.hitTest() end
local Slider = class(Frame) -- (a container: state + toggle)
function Slider.onPointerEvent() return nil end
function Slider.toggle(self)
  self.state = (self.state == 'CLOSED' or self.state == 'CLOSING') and 'OPEN' or 'CLOSED'
  calls[#calls + 1] = 'toggle ' .. self.name
end
local MainMenuSlider = class(Slider)
local MainMenu = class(Frame)
function MainMenu.onPointerEvent() return nil end
local GameScene = class(Frame)
function GameScene.onPointerEvent() return nil end
local GameHud = class(Frame)
function GameHud.onPointerEvent() return nil end
function GameHud.returnToGame(self) calls[#calls + 1] = 'returnToGame' end
local PausePage = class(Frame)
function PausePage.onPointerEvent() return -1 end
local drawn_alpha
function PausePage.draw(self) drawRect(0, 0, 0, 1, 0, 0, 1280, 720) end
local ConfirmPrompt = class(Frame)
function ConfirmPrompt.onPointerEvent() return 'BLOCK' end
local AnimatedTutorial = class(Frame)
function AnimatedTutorial.onPointerEvent() return -1 end
local Shop = class(Frame)
Shop.data = {{iapPurchaseIdAndroid = 'falcon.small'}, {iapPurchaseIdAndroid = 'jedi'}, {iapPurchaseIdAndroid = 'falcon.small'}}
function Shop.getIapPurchaseIdKey() return 'iapPurchaseIdAndroid' end

G.ui = {Frame = Frame, Image = Image, ImageButton = ImageButton, ScallableButton = ScallableButton,
        MainMenuSlider = MainMenuSlider, MainMenu = MainMenu, GameHud = GameHud, PausePage = PausePage,
        ConfirmPrompt = ConfirmPrompt, AnimatedTutorial = AnimatedTutorial, Shop = Shop}
G.res = {getSpriteBounds = function() return 80, 80 end, getSpritePivot = function() return 40, 40 end}
-- the pause page's cover (a real global, as the engine's natives are)
_G.drawRect = function(r, g, b, a) drawn_alpha = a end
G.screenWidth, G.screenHeight = 1280, 720
G.deviceModel = 'android'
G.physicsToWorld = 20
G.worldScale = 1
G.time = 0
G.SettingsWrapper = {getCurrentPupuFrequency = function() return 3 end}
G.events = {EID_EXIT_CONFIRMED = 'EID_EXIT_CONFIRMED', EID_LEVEL_RESTART_CLICKED = 'EID_LEVEL_RESTART_CLICKED'}
G.eventManager = {queueEvent = function(self, e) calls[#calls + 1] = 'queue ' .. tostring(e.id) end}
G.blockTable = {blocks = {LB = {scale = 1}, EB = {scale = 1}}}
-- the world (screen = physics * 20 * worldScale - the camera's left)
G.screen = {x = 640, y = 360}
G.physicsToScreenTransform = function(x, y) return x * 20 - (G.screen.x - 640), y * 20 - (G.screen.y - 360) end
local function btn(cls, name, x, y, extra)
  local b = cls:new({name = name, x = x, y = y, w = 80, h = 80, px = 40, py = 40, image = 'IMG_' .. name, scaleX = 1,
                     scaleY = 1, minScale = cls == ScallableButton and 1 or nil, maxScale = cls == ScallableButton and 1.1 or nil})
  for k, v in pairs(extra or {}) do b[k] = v end
  return b
end
local mmgr = {allowInput = true, rootCount = 1}
G.menuManager = mmgr
G.isInGameMode = function() return G.levelName ~= 'MainMenu' and G.levelName ~= 'LevelSelection' and
                                     not tostring(G.levelName):find('^EpisodeSelection') end

local function call_frame(cmd, px, py, z, flags, focus, reveal)
  G.time = G.time + 1 / 60
  -- (the game's update: its camera function, then -- here -- the script)
  if type(G.cameraFunction) == 'function' then G.cameraFunction(1 / 60) end
  local f = setfenv(function(...) return __absw.frame(...) end, G)
  return f(cmd or 0, px or 0, py or 0, z or 0, flags or (1 + 4 + 8), focus or 0, reveal or 0)
end
local last_items
local function parse(r)
  local t = {}
  for w in r:gmatch('%S+') do t[#t + 1] = w end
  local h = {mode = tonumber(t[2]), ready = tonumber(t[5]), bx = tonumber(t[6]), by = tonumber(t[7]),
             lx = tonumber(t[8]), ly = tonumber(t[9]), pull = tonumber(t[10]), aiming = tonumber(t[11]),
             special = tonumber(t[12]), tx = tonumber(t[13]), ty = tonumber(t[14]), sig = t[15], req = t[16],
             fst = t[17], lkey = tonumber(t[19]), flags = tonumber(t[20]), n = tonumber(t[21]), items = {}}
  -- '=': the same items as the last list (as absw_lua.c keeps them)
  if t[22] == '=' then
    assert(last_items and #last_items == h.n, 'an unchanged list after a different one')
    h.items = last_items
    return h
  end
  for i = 0, h.n - 1 do
    local b = 22 + i * 14
    h.items[#h.items + 1] = {x = tonumber(t[b]), y = tonumber(t[b + 1]), w = tonumber(t[b + 2]), h = tonumber(t[b + 3]),
      ax = tonumber(t[b + 4]), ay = tonumber(t[b + 5]), shape = tonumber(t[b + 6]), prio = tonumber(t[b + 7]),
      id = tonumber(t[b + 8]), vis = tonumber(t[b + 9]), dis = tonumber(t[b + 10]), key = tonumber(t[b + 11]),
      role = tonumber(t[b + 12]), spr = t[b + 13]}
  end
  if h.n > 0 then last_items = h.items end
  return h
end
local function by_spr(h, name)
  for _, it in ipairs(h.items) do if it.spr == 'IMG_' .. name .. ':0' then return it end end
end
local function bitset(v, b) return v % (b + b) >= b end

-- ---------------- 1. the main menu
local optionsSlider = MainMenuSlider:new({name = 'optionsSlider', state = 'CLOSED', x = 100, y = 600})
optionsSlider.children = {btn(ScallableButton, 'creditsButton', 0, 0, {returnValue = 'GOTO_CREDITS'}),
                          btn(ScallableButton, 'soundButton', 0, -90, {returnValue = 'TOGGLE_SOUND'})}
local panning = Frame:new({name = 'panningFrame', children = {
  btn(ScallableButton, 'playButton', 640, 400, {returnValue = 'GOTO_EPISODE_SELECTION', image = 'BUTTON_PLAY'}),
  optionsSlider,
  btn(ScallableButton, 'optionsButton', 100, 650, {returnValue = 'TOGGLE_OPTIONS'}),
  btn(ScallableButton, 'shopButton', 1180, 650, {returnValue = 'GOTO_SHOP'}),
  btn(ImageButton, 'ingameNative', 1000, 100, {returnValue = 'OPEN_AD_LINK'}),
}})
local mainMenu = MainMenu:new({name = 'mainMenu', children = {panning}})
local root = GameScene:new({name = 'GameScene', children = {mainMenu}})
mmgr.currentRoot = root
G.levelName = 'MainMenu'
local h = parse(call_frame())
ok(h.mode == 1, 'main menu: menu mode')
ok(bitset(h.flags, 4), 'main menu flag')
ok(h.n == 3, 'main menu: play, options, shop (the ad and the closed slider\'s buttons are not stops), got ' .. h.n)
local play = h.items[1]
for _, it in ipairs(h.items) do if it.prio > play.prio then play = it end end
ok(play.spr == 'BUTTON_PLAY:0' and play.prio == 8, 'Play is the first focus')
optionsSlider.state = 'OPEN'
h = parse(call_frame())
ok(h.n == 5, 'the open slider\'s buttons are stops, got ' .. h.n)
ok(bitset(h.flags, 8), 'a slider is open')
local ob = by_spr(h, 'optionsButton')
ok(ob and ob.role == 1, 'the open slider\'s button is B\'s')
h = parse(call_frame(8))
ok(math.abs(h.tx - 100 / 1280) < 0.01 and math.abs(h.ty - 650 / 720) < 0.01, 'B touches the open slider\'s button')
optionsSlider.state = 'CLOSED'

-- the exit prompt (Android back on the main menu): its confirm is never the first focus
local prompt = ConfirmPrompt:new({name = 'exitPrompt', children = {
  btn(ScallableButton, 'confirm', 500, 400, {returnValue = 'EID_EXIT_CONFIRMED', image = 'BTN_CHECK'}),
  btn(ScallableButton, 'close', 780, 400, {returnValue = 'CLOSE', image = 'BTN_X'})}})
root.children[#root.children + 1] = prompt
h = parse(call_frame())
ok(h.n == 2, 'a prompt covers the menu, got ' .. h.n)
ok(by_spr({items = h.items}, 'X') == nil, '(sprite names as given)')
local conf, cls
for _, it in ipairs(h.items) do if it.spr == 'BTN_CHECK:0' then conf = it else cls = it end end
ok(conf.prio == 0 and cls.role == 1, 'exit confirm last, close is B')
table.remove(root.children)

-- ---------------- 2. a level selection: pages of cameras
G.levelName, G.currentFolder = 'LevelSelection', 'tatooine_1'
G.originalCameras = {{px = 640, py = 360, sx = 1}, {px = 1920, py = 360, sx = 1}, {px = 3200, py = 360, sx = 1}}
G.currentCamera, G.cameraAnimationSlider, G.cameraAnimationSliderTarget, G.sweepSpeed = 0, 0, 0, 0
G.objects = {world = {}}
G.actions = {myLevels = {tatooine_1 = {}}}
local LevelButton = class(ScallableButton)
G.changeCameras = function(i)
  G.currentCamera = i
  calls[#calls + 1] = 'changeCameras ' .. i
end
G.doItAllCamera = function() end
root.children = {}
for i = 1, 8 do
  local page = i <= 4 and 0 or 1
  local wx = 640 + page * 1280 + ((i - 1) % 4 - 1.5) * 200
  local name = 'BLOCK_MENU_LEVEL_BUTTON_TATOOINE_' .. (90 + i)
  G.objects.world[name] = {x = wx / 20, y = 360 / 20}
  G.actions.myLevels.tatooine_1[i] = 'Level' .. (100 + i)
  root.children[#root.children + 1] = btn(LevelButton, name, wx - (G.screen.x - 640), 360, {
    returnValue = 'GOTO_LEVEL', inWorld = true, disabled = i > 6, originalImageLocked = 'BUTTON_LEVEL_LOCK',
    physicsObject = {name = name, startNumber = i, definition = 'LB'}})
end
root.children[#root.children + 1] = btn(ScallableButton, 'pauseButton', 60, 660, {returnValue = 'PAUSE_CLICKED', image = 'BTN_BACK'})
h = parse(call_frame())
ok(bitset(h.flags, 16), 'level selection: paged')
local vis1, vis2, pick, locked, backb = 0, 0, nil, 0, nil
for _, it in ipairs(h.items) do
  if it.spr:find('LEVEL_BUTTON') then
    if it.vis == 1 then vis1 = vis1 + 1 else vis2 = vis2 + 1 end
    if it.prio == 9 then pick = it end
    if it.dis == 1 then locked = locked + 1 end
  end
  if it.role == 1 then backb = it end
end
ok(vis1 == 4 and vis2 == 4, 'page 1 on the screen, page 2 off it: ' .. vis1 .. '/' .. vis2)
ok(locked == 2, 'two locked levels (disabled), still stops')
ok(pick and pick.spr:find('_96'), 'the newest open level (6) is the pick')
ok(backb and backb.spr == 'BTN_BACK:0', 'the back button is B\'s')
-- a push onto level 6 (page 2): the page turns
calls = {}
h = parse(call_frame(0, 0, 0, 0, nil, pick.id, pick.id))
-- (the turn is made in the game's camera function, from the next update)
ok(G.cameraFunction ~= G.doItAllCamera, 'the controller\'s turn goes through the camera function')
h = parse(call_frame(0, 0, 0, 0, nil, pick.id, pick.id))
ok(calls[1] == 'changeCameras 0' or G.cameraAnimationSliderTarget == 1, 'the page turns toward the focus')
for _ = 1, 50 do h = parse(call_frame(0, 0, 0, 0, nil, pick.id, pick.id)) end
ok(G.cameraAnimationSlider == 1 and G.sweepSpeed == 0, 'the turn ends on page 2')
ok(G.cameraFunction == G.doItAllCamera, 'the camera function the game\'s again after the turn')
local p6
for _, it in ipairs(h.items) do if it.id == pick.id then p6 = it end end
ok(p6.vis == 1, 'level 6 on the screen now')
-- L: the page before
h = parse(call_frame(6))
for _ = 1, 50 do h = parse(call_frame()) end
ok(G.cameraAnimationSlider == 0, 'L turns back to page 1')

-- between full scans the light pass moves the items with their frames
-- (world buttons follow the camera)
for _ = 1, 40 do call_frame() end -- (past the input burst)
local first = root.children[1]
local h0 = parse(call_frame())
local it0
for _, it in ipairs(h0.items) do if it.spr:find('LEVEL_BUTTON') and it.vis == 1 then it0 = it break end end
local f0
for _, c in ipairs(root.children) do if c.image == it0.spr:gsub(':0$', '') and math.abs((c.x - 40) / 1280 - it0.x) < 1e-3 then f0 = c end end
ok(f0 ~= nil, 'the frame behind an item')
f0.x = f0.x - 64
local h1 = parse(call_frame())
local it1
for _, it in ipairs(h1.items) do if it.id == it0.id then it1 = it end end
ok(math.abs((it0.x - it1.x) * 1280 - 64) < 0.5, 'a button moved by the camera is followed between scans')
f0.x = f0.x + 64
-- what a scan costs: a level selection of 47 buttons among 150 frames
do
  local extra = {}
  for i = 1, 150 do extra[i] = Frame:new({name = 'deco' .. i, x = i, y = i}) end
  local saved = root.children
  local all = {}
  for _, c in ipairs(extra) do all[#all + 1] = c end
  for i = 1, 5 do for _, c in ipairs(saved) do all[#all + 1] = c end end
  root.children = all
  -- (the interpreter, as the game's Lua 5.1 runs it: LuaJIT's compiler hides the cost)
  if jit then jit.off(); jit.flush() end
  local t0 = os.clock()
  for _ = 1, 300 do call_frame(0, 0, 0, 0, 1 + 4 + 8) end
  local light = (os.clock() - t0) / 300
  t0 = os.clock()
  for _ = 1, 300 do call_frame(0, 0, 0, 0, 1 + 4 + 8 + 32) end -- (a button pressed every update: full scans)
  local full = (os.clock() - t0) / 300
  if jit then jit.on() end
  print(string.format('  scan cost (host, interpreted): %.3f ms an update with light passes, %.3f ms with full scans', light * 1000, full * 1000))
  ok(light < full * 0.6, 'the light pass is cheaper than a full scan')
  root.children = saved
  for _ = 1, 40 do call_frame() end
end

-- ---------------- 3. the episode selection: a carousel
G.levelName = 'EpisodeSelection'
local EpisodeButton = class(ScallableButton)
root.children = {}
G.originalCameras = {{px = 640, py = 360, sx = 1}, {px = 1920, py = 360, sx = 1}, {px = 3200, py = 360, sx = 1},
                     {px = 4480, py = 360, sx = 1}}
for i = 1, 4 do
  local name = 'BLOCK_MENU_EPISODE_BUTTON_' .. i
  G.objects.world[name] = {x = (640 + (i - 1) * 1280) / 20, y = 18}
  root.children[#root.children + 1] = btn(EpisodeButton, name, 640 + (i - 1) * 1280 - (G.screen.x - 640), 360, {
    returnValue = 'GOTO_EPISODE', inWorld = true, episodeName = 'world_' .. i, hitAreaScale = 0.8,
    sprite = 'EP' .. i, physicsObject = {name = name, definition = 'EB'}, disabled = i == 2 or nil})
end
-- the Star Wars II advert: in the background, never a stop
root.children[#root.children + 1] = btn(ScallableButton, 'emperorButton', 200, 150, {returnValue = 'EMPEROR_CLICKED'})
-- camera.lua's changeCameras: the pair i + 1, i + 2, the slider carried over
G.changeCameras = function(i)
  i = math.max(0, math.min(#G.originalCameras - 2, i))
  if G.currentCamera == i then return false end
  if G.cameraAnimationSlider <= 0 then
    G.cameraAnimationSlider = G.cameraAnimationSlider + 1
  elseif G.cameraAnimationSlider >= 1 then
    G.cameraAnimationSlider = G.cameraAnimationSlider - 1
  end
  G.currentCamera = i
  return true
end
G.currentCamera, G.cameraAnimationSlider, G.cameraAnimationSliderTarget, G.sweepSpeed = 0, 0, 0, 0
mmgr.rootCount = 2
local function centre_of(hh)
  local c, n = nil, 0
  for _, it in ipairs(hh.items) do
    if bitset(it.shape, 4) then c, n = it, n + 1 end
  end
  return c, n
end
h = parse(call_frame())
local c, n = centre_of(h)
ok(n == 1 and c.spr == 'EP1:0', 'the carousel: the world in the middle is its only world')
ok(c.prio == 9 and c.vis == 1, 'the world in the middle is the first focus')
ok(by_spr(h, 'emperorButton') == nil, 'the holographic Emperor (the Star Wars II advert) is not a stop')
-- a push right: the view glides to the next world (a cubic out of rest)
local function pos() return G.currentCamera + 1 + G.cameraAnimationSlider end
call_frame(11 + 340 * 256)
local p1 = pos()
local gliding = false
for _ = 1, 8 do
  local hh = parse(call_frame())
  gliding = gliding or bitset(hh.flags, 512)
end
ok(gliding, 'the carousel says it is gliding (A waits)')
ok(pos() > 1.5 and pos() < 2, 'a push glides toward the next world')
-- held: the next push goes on from the speed it has, one world further
local before = pos()
call_frame(11 + 200 * 256)
local after = pos()
ok(after > before, 'a push while it moves keeps it moving (no stop at the world)')
local h2
for _ = 1, 40 do h2 = parse(call_frame()) end
ok(math.abs(pos() - 3) < 1e-6 and G.isSwipingCamera == false, 'held pushes: it comes to rest on the world after')
c = centre_of(h2)
ok(c and c.spr == 'EP3:0', 'the world in the middle follows the carousel')
-- a locked world is in the middle too (focusable, as on a console)
call_frame(10 + 340 * 256)
for _ = 1, 40 do h2 = parse(call_frame()) end
c = centre_of(h2)
ok(math.abs(pos() - 2) < 1e-6 and c and c.spr == 'EP2:0' and c.dis == 1, 'a locked world in the middle')
-- L / R (the pages' commands) turn the carousel too; the last world stays
for _ = 1, 3 do
  call_frame(5)
  for _ = 1, 40 do call_frame() end
end
ok(math.abs(pos() - 4) < 1e-6, 'R turns it, and the last world stays')
-- round 2's glitch: the script runs from a math call inside the game's camera
-- function, after it has taken the pair of cameras and before it reads the
-- slider -- a pair changed there drew the old pair at the new slider (going
-- forward, the view a world back for a frame)
do
  local cams = G.originalCameras
  local inner_cmd, view = 0, nil
  G.doItAllCamera = function()
    local i = G.currentCamera
    local a, b = cams[i + 1], cams[i + 2]
    local f = setfenv(function(...) return __absw.frame(...) end, G)
    f(inner_cmd, 0, 0, 0, 1 + 4 + 8, 0, 0)
    inner_cmd = 0
    view = a.px + (b.px - a.px) * G.cameraAnimationSlider
  end
  G.cameraFunction = G.doItAllCamera
  local function update(cmd)
    G.time = G.time + 1 / 60
    inner_cmd = cmd or 0
    G.cameraFunction(1 / 60)
  end
  G.currentCamera, G.cameraAnimationSlider, G.cameraAnimationSliderTarget = 0, 0, 0
  for _ = 1, 3 do update() end
  local last, back = view, false
  update(11 + 340 * 256)
  for k = 1, 60 do
    if k == 12 or k == 24 then update(11 + 240 * 256) else update() end
    if view < last - 1e-6 then back = true end
    last = view
  end
  ok(not back and math.abs(view - cams[4].px) < 1e-6, 'held right: the view never steps back (no frame of the old pair)')
  for k = 1, 60 do
    if k == 1 or k == 12 then update(10 + 240 * 256) else update() end
    if view > last + 1e-6 then back = true end
    last = view
  end
  ok(not back and math.abs(view - cams[2].px) < 1e-6, 'held left: the view never steps forward')
  G.doItAllCamera, G.cameraFunction = nil, nil
end
G.changeCameras = nil

-- ---------------- 4. a level
G.levelName, G.currentFolder = 'Level101', 'tatooine_1'
G.originalCameras = nil
G.screen = {x = 640, y = 360}
G.objects = {world = {RedBird_1 = {x = 10, y = 20, name = 'RedBird_1'}},
             birdCameraData = {android = {px = 400, py = 300, sx = 1}},
             castleCameraData = {android = {px = 2000, py = 300, sx = 0.8}}}
G.levelStartPosition = {x = 10, y = 20}
G.currentBirdName, G.birdReady = 'RedBird_1', true
G.gameWorldScale = 1
G.togglePausePage = function() calls[#calls + 1] = 'togglePausePage' end
local pausePage = PausePage:new({name = 'pausePage', visible = false, children = {
  btn(ScallableButton, 'buttonResume', 300, 300, {returnValue = 'BACK_TO_GAME'}),
  btn(ScallableButton, 'buttonRestart', 500, 300, {returnValue = 'RESTART_LEVEL'}),
  btn(ScallableButton, 'buttonBackToMenu', 700, 300, {returnValue = 'BACK_TO_LEVEL_SELECTION'})}})
local hud = GameHud:new({name = 'gameHud', children = {pausePage}})
local slider = Slider:new({name = 'PowerupSlider', state = 'CLOSED', children = {
  btn(ScallableButton, 'cloneBird', 100, 500, {returnValue = 'ACTIVATE_POWERUP'}),
  btn(ScallableButton, 'detonator', 100, 400, {returnValue = 'ACTIVATE_POWERUP'})}})
root.children = {btn(ScallableButton, 'pauseButton', 60, 60, {returnValue = 'PAUSE_CLICKED', image = 'BTN_PAUSE'}),
                 btn(ScallableButton, 'MEButton', 1200, 60, {returnValue = 'ME_CLICKED'}), slider, hud}
G.isLevelEnded = function() return false end
h = parse(call_frame())
ok(h.mode == 2 and h.ready == 1, 'a level: aiming')
ok(math.abs(h.bx - 200 / 1280) < 1e-3 and math.abs(h.lx - 200 / 1280) < 1e-3, 'the bird and the slingshot')
ok(math.abs(h.pull - 200 / 1280) < 1e-3, 'the full pull: 10 units, the power\'s cap')
-- the aim: the aiming aid follows the finger at once with the controller
G.updateDraggingCursorLagOnly = function() G.g_aimingAidCursor.cursorToUse = {x = 1, y = 1} end
G.g_aimingAidCursor = {}
for _ = 1, 31 do call_frame() end
ok(G.SettingsWrapper:getCurrentPupuFrequency() == -1, 'no "use a power-up" popup after restarts')
ok(G.g_ShowSWIIpromo == false, 'no holographic Emperor (the Star Wars II advert)')
G.selectedBird = G.objects.world.RedBird_1
G.cursorPhysics = {x = 5, y = 22}
G.updateDraggingCursorLagOnly()
ok(G.g_aimingAidCursor.cursorToUse.x == 5 and G.g_aimingAidCursor.cursorToUse.y == 22, 'no aiming lag for the controller')
G.selectedBird = nil
-- a flying Han Solo: an aimed power
G.getObjectDefinition = function(n) return n == 'LaserBird_1' and {specialty = 'LAZER_SHOT'} or {specialty = 'SWORD'} end
G.currentBirdName = nil
G.flyingBird = {name = 'LaserBird_1', x = 30, y = 10}
G.birdSpecialtyAvailable = true
h = parse(call_frame())
ok(h.mode == 3 and h.special == 2, 'Han Solo in the air: an aimed power')
ok(math.abs(h.bx - 600 / 1280) < 1e-3, 'the hand starts at the flying bird')
G.flyingBird = {name = 'RedBird_2', x = 30, y = 10}
h = parse(call_frame())
ok(h.special == 1, 'Luke: a tap')
G.flyingBird, G.birdSpecialtyAvailable, G.currentBirdName = nil, nil, 'RedBird_1'
-- + pauses
calls = {}
call_frame(3)
ok(calls[1] == 'togglePausePage', '+ pauses (togglePausePage)')
pausePage.visible = true
h = parse(call_frame())
ok(h.mode == 5 and bitset(h.flags, 1), 'paused')
ok(h.n == 3, 'only the pause page\'s buttons, got ' .. h.n)
local resume = by_spr(h, 'buttonResume')
local restart = by_spr(h, 'buttonRestart')
ok(resume.role == 1, 'B is Resume on the pause page')
ok(restart.prio == 10, 'Restart first on the pause page')
calls = {}
call_frame(3)
ok(calls[1] == 'returnToGame', '+ again: back to the game')
-- the pause page's cover dimmed
pausePage:draw()
ok(drawn_alpha and math.abs(drawn_alpha - 0.6) < 1e-6, 'the pause cover dimmed: ' .. tostring(drawn_alpha))
pausePage.visible = false
-- X: restart
calls = {}
call_frame(4)
ok(calls[1] == 'queue EID_LEVEL_RESTART_CLICKED', 'X restarts the level')
-- -: the level's own menu
calls = {}
h = parse(call_frame(7))
ok(calls[1] == 'toggle PowerupSlider', '- opens the power-ups')
h = parse(call_frame())
ok(bitset(h.flags, 128) and h.n == 3, 'the level\'s menu: two power-ups and the Mighty Falcon, got ' .. h.n)
local best = h.items[1]
for _, it in ipairs(h.items) do if it.prio > best.prio then best = it end end
ok(best.spr:find('cloneBird') or best.spr:find('detonator'), 'a power-up first')
calls = {}
h = parse(call_frame(7))
ok(calls[1] == 'toggle PowerupSlider', '- closes it again')
-- a tutorial over the level: tap anywhere
local tut = AnimatedTutorial:new({name = 'AnimatedTutorial'})
root.children[#root.children + 1] = tut
G.g_tutorialShowing = true
h = parse(call_frame())
ok(h.mode == 1 and bitset(h.flags, 256), 'a tutorial: A taps anywhere')
table.remove(root.children)
G.g_tutorialShowing = nil

-- ---------------- 5. the free shop, the code server
_G.native_isPaymentInitialized = function() return false end -- (the engine's native: a real global)
G.BUY_CALLBACK_STATUS_SUCCESS = 0
local bought = {}
G.inAppPurchaseBuyCallback = function(id, status) bought[#bought + 1] = id .. ':' .. status end
call_frame()
ok(G.native_isPaymentInitialized() == true, 'the store is ready')
ok(G.iapGetItemCount() == 2, 'every product once: ' .. tostring(G.iapGetItemCount()))
ok(G.iapGetItemAt(0).price == 'FREE', 'priced FREE')
-- a price label reading FREE takes the basic font (the price font has no F)
local Text = class(Frame)
function Text.setFont(self, f) self.getFontFunction = f; self.font = f() end
function Text.clip(self) self.clipped = self.font end
G.ui.Text = Text
G.getFontBasic = function() return 'FONT_SPACE_BASIC' end
G.getFontPrice = function() return 'FONT_SW_PRICE' end
for _ = 1, 3 do call_frame() end
local pt = Text:new({name = 'priceText'})
pt:setFont(G.getFontPrice)
pt.text = 'FREE'
pt:clip()
ok(pt.clipped == 'FONT_SPACE_BASIC', 'FREE in the basic font: ' .. tostring(pt.clipped))
local pt2 = Text:new({name = 'priceText'})
pt2:setFont(G.getFontPrice)
pt2.text = '$1.99'
pt2:clip()
ok(pt2.clipped == 'FONT_SW_PRICE', 'other prices keep the price font')
G.iapBuyItem('jedi', 'inAppPurchaseBuyCallback')
ok(#bought == 0, 'not answered inside iapBuyItem')
call_frame()
ok(bought[1] == 'jedi:0', 'answered on the next update: ' .. tostring(bought[1]))
-- a pack bought shows in the game's reward popup ("Thank you!", its picture
-- and count); the pause it found is kept when it closes
do
  local RewardPopup = class(Frame)
  local exited
  function RewardPopup.init(self)
    local bg = Frame:new({name = 'bg'})
    bg.children = {Text:new({name = 'title', text = 'Mighty Falcon unlocked!'}),
                   Image:new({name = 'contentImage', setImage = function(img, n) img.image = n end}),
                   Text:new({name = 'falconMultiplier', text = self.falcons .. 'X'}),
                   Text:new({name = 'footer', text = 'unlocked!'})}
    self.children = {bg}
  end
  local new0 = RewardPopup.new
  RewardPopup.new = function(c, t) local o = new0(c, t); o:init(); return o end
  function RewardPopup.onExit() exited = true; G.g_disableGameupdate = false end
  G.ui.RewardPopup = RewardPopup
  G.ui.Shop.getDataById = function(id)
    if id == 'falcon.small' then return {purchaseType = 'ME', quantity = 20, image = 'ICON_FALCON_PACK_SMALL'} end
    return {purchaseType = 'EPISODE'}
  end
  G.res.getString = function(f, k) return k == 'TEXT_LIKE_CONFIRMED_TITLE' and 'Thank you!' or k end
  G.events.EID_PUSH_FRAME = 'EID_PUSH_FRAME'
  local pushed
  G.eventManager.queueEvent = function(self, e) if e.id == 'EID_PUSH_FRAME' then pushed = e.target end end
  G.g_disableGameupdate = true -- (a level's shop)
  local shopf = Frame:new({name = 'shop'})
  root.children[#root.children + 1] = shopf
  root.drawTarget = shopf -- (GameScene draws the shop alone)
  G.disableGameUpdate = function() G.g_disableGameupdate = true end
  G.iapBuyItem('falcon.small', 'inAppPurchaseBuyCallback')
  call_frame()
  local bg = pushed and pushed.children[1]
  ok(bg and bg.children[1].text == 'Thank you!' and bg.children[2].image == 'ICON_FALCON_PACK_SMALL' and
     bg.children[3].text == '' and bg.children[4].text == '', 'a pack bought: the reward popup, "Thank you!" (the count is in the picture)')
  ok(root.drawTarget == nil, 'the popup over the shop is drawn (the scene draws all)')
  pushed.onExit(pushed)
  ok(exited and G.g_disableGameupdate == true, 'the popup closed: the level\'s shop stays paused')
  ok(root.drawTarget == shopf, 'the shop drawn alone again')
  table.remove(root.children)
  root.drawTarget = nil
  pushed = nil
  G.iapBuyItem('jedi', 'inAppPurchaseBuyCallback')
  call_frame()
  ok(pushed == nil, 'an episode bought: no pack popup (the game shows its own)')
  G.res.getString = nil
end
-- a popup whose button shows at the end of its slide (RewardPopup): the
-- scan sees it at once, not at the next 2 s scan (the ring reached the check
-- late on the Switch)
do
  for _ = 1, 150 do call_frame() end -- (past any scan burst)
  local check = btn(ScallableButton, 'confirm', 811, 535, {returnValue = 'CLOSE', visible = false})
  local popup = ConfirmPrompt:new({name = 'slidePopup', children = {Frame:new({name = 'bg', children = {check}})}})
  root.children[#root.children + 1] = popup
  for _ = 1, 40 do call_frame() end -- (the slide; the burst after the push is over)
  check.visible = true
  local seen_at
  for k = 1, 10 do
    local hh = parse(call_frame())
    if not seen_at and by_spr(hh, 'confirm') then seen_at = k end
  end
  ok(seen_at and seen_at <= 2, 'a popup\'s button shown late is seen at once: ' .. tostring(seen_at))
  table.remove(root.children)
end
local got
G.toyCallback = function(url, body) got = body end
G.native_startURLThread('http://x', 'toyCallback')
call_frame()
ok(got == '', 'the code server answers empty at once')

print(string.format('ctl_test: %d checks passed', passed))
