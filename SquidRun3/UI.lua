--[[============================================================================
    SquidRun3 — UI.lua: рендер и интерфейс дополнительного виртуального
    пространства в WoW 3.3.5a (2.5D-очки).
    ============================================================================
    НАЗНАЧЕНИЕ
    ----------
    UI-часть создаёт визуальную оболочку виртуального пространства: линзу
    очков, фон-поверхность, сетку плоскости, траву, объекты игр (монеты,
    камни, гольф), размеченные стены/горы/деревья и панели управления.
    Всё рисуется в экранных координатах поверх мира WoW, но привязано к
    мировым координатам персонажа и карты зоны.

    ПОРЯДОК ОТРИСОВКИ (frame strata / frame level)
    ------------------------------------------------
      hud (HIGH, level 10)                     — корневой фрейм HUD (скрывается целиком)
        glassBgFrame (HIGH, level 1)           — фон линзы: текстура грунта/стекла
          glassBgTex (BACKGROUND)              — surface_*.tga, прозрачность = alpha
        scene (HIGH, level 2)                  — плоскость мира
          gridLines[] (ARTWORK, ADD)           — линии/гексы/ромбы сетки
          grassPool[] (OVERLAY)                — кустики травы
        runes[] (hud BACKGROUND, ADD)          — плоские кольца на земле
        obstaclePool[] (hud ARTWORK)           — стены (wall_face), горы, деревья
        coins[]/stoneTex/targetTex/ballTex (hud OVERLAY) — маркеры объектов
        flagPoint / flagDist (дети hud)        — флажок лунки и подпись дистанции
        glassRimFrame (HIGH, level 15)         — оправа очков поверх сцены
          glassRimTex (OVERLAY)                — goggle_rim.tga
        glassEditFrame (HIGH, level 25)        — рамка режима настройки очков
          glassMoveArea (level+1)              — прозрачная область для перетаскивания
          glassResizeBtn (level+2)             — кнопка-уголок «Размер»
        panel (HIGH, level 30)                 — основная панель управления
        swingBar (HIGH, level 30)              — шкала силы гольфа
        toolsPanel (HIGH, level 30)            — панель «Метки на карте и зона очков»

    КООРДИНАТЫ РЕНДЕРА
    -------------------
    Все игровые точки проецируются в локальные экранные пиксели относительно
    ЦЕНТРА ЛИНЗЫ: sx — вправо, sy — вверх (как в UI-координатах WoW).
    При установке точки на фрейм HUD к ним прибавляется смещение центра
    линзы: viewX + sx, viewY + sy. Поэтому перемещение/растягивание очков
    автоматически двигает и масштабирует всю сцену.

    ПЕРСПЕКТИВА
    -----------
    F = (glassW * 0.5) / tan(rad(fov) * 0.5) — фокусное расстояние в пикселях
    для ширины линзы glassW. Для точки в локальных ярдах:
        a — вправо от игрока, b — вперёд от игрока
        fwd   = a*fE + b*fN              (глубина вдоль взгляда)
        rgt   = a*rE + b*rN              (смещение вбок)
        sx    = F * rgt / fwd
        sy    = F * (height - eye) / fwd (height=0 для земли, height=z для мяча)
        size  = F * worldSize / fwd      (масштаб объекта)
    где fE/fN — направление взгляда (sin/cos heading), rE/rN — правый вектор.
    Точки с fwd <= wallMin отсекаются (задняя полусфера / невидимая стена).

    ОБЛАСТЬ ЛИНЗЫ
    -------------
    Линза рисуется текстурой 1024x512 с волнистой формой (суперэллипс 4-й
    степени). Безопасная область контента задаётся суперэллипсом:
        |sx/lensW|^4 + |sy/lensH|^4 <= 1
    где lensW = glassW * 0.44, lensH = glassH * 0.37.
    inLens(sx,sy) — проверка центра маркера; clipLens() — аналитическая
    обрезка отрезков сетки по этой форме (без прямоугольника).

    СТИЛИ СЕТКИ (cfg.gridStyle)
    ---------------------------
      lines     — две семьи ортогональных мировых линий (шаг 5 ярд),
                  цвет зависит от поверхности, ярче каждая 25-я;
      synthwave — те же линии, но неоновые: major розовый + cyan minor,
                  каждая линия рисуется дважды (широкое свечение + ядро);
      hex       — гексагональная сетка (pointy-top) в мировых координатах:
                  центры по осевым (q,r), 6 рёбер, общие рёбра дедуплицируются;
      diamond   — ромбическая сетка: два семейства параллельных линий,
                  повёрнутых на ±45° в плоскости земли.

    СТЕНЫ (wall) vs БИЛЛБОРДЫ
    -------------------------
    Горы и деревья — обычные биллборды, всегда повёрнутые к камере.
    Стены рисуются как НАСТОЯЩИЕ ПЕРСПЕКТИВНЫЕ ПЛОСКОСТИ: отрезок стены
    обрезается по ближней плоскости, делится на секции по 5 ярд, каждая
    секция проецируется четырьмя углами (низ/верх на концах), затем
    разбивается на вертикальные полосы (strips). Верхняя и нижняя кромки
    стенки идут по наклонным прямым (линейная интерполяция в экранных X),
    текстура wall_face.tga режется через SetTexCoord (u0..u1, v0..v1).
    Это устраняет «лесенку» и эффект панелей, повёрнутых лицом к игроку,
    когда на стену смотрят сбоку/вдоль.

    БОЙ
    ---
    При UnitAffectingCombat("player") фон/оправа/сетка/трава/метки скрываются
    (combatHidden=true), чтобы не мешать сражению; после боя возвращаются.

    КАРТА
    -----
    UpdateMapPins() — цветные точки на WorldMapDetailFrame для монет/камней/
    гольфа/меток; ensureMapClickHook() — клик по карте:
      * инструмент меток (wall/mountain/tree/erase) активен → ставит/удаляет
        метки (стены/горы — цепочкой отрезков, клик у старта замыкает контур,
        ПКМ завершает цепочку);
      * иначе в режиме coins — монета, golf — лунка, stones — цель.
============================================================================]]

local SR = SquidRun3

-- Общие текстуры интерфейса WoW.
local WHITE = "Interface\\Buttons\\WHITE8X8"
local COIN_TEX = "Interface\\MoneyFrame\\UI-GoldIcon"
local MAX_COINS = 64
local GRID_R, GRID_G, GRID_B = 0.15, 1.0, 0.55
local WALL_EPS = 0.05
local SHOW_FADE = 0.8
local STONE_R, STONE_G, STONE_B = 0.62, 0.65, 0.70
local TARGET_R, TARGET_G, TARGET_B = 0.25, 1.0, 0.55

--[[ Корневой HUD-фрейм. Все элементы аддона — его дети, поэтому скрытие hud
     (кнопка «Стоп аддон» / /sr3 off) мгновенно убирает и очки, и панели.   --]]
local hud = CreateFrame("Frame", "SquidRun3HUD", UIParent)
hud:SetAllPoints(UIParent)
hud:EnableMouse(false)
hud:SetFrameStrata("HIGH")
hud:SetFrameLevel(10)
hud:Hide()
SR.HUD = hud

-- Пул текстур монет (переиспользуются каждый кадр; лишние скрываются).
local coins = {}
for i = 1, MAX_COINS do
    local t = hud:CreateTexture(nil, "OVERLAY")
    t:SetTexture(COIN_TEX)
    t:SetTexCoord(0, 1, 0, 1)
    t:SetWidth(32)
    t:SetHeight(32)
    t:SetPoint("CENTER", hud, "CENTER", 0, 0)
    t:Hide()
    coins[i] = t
end

local stoneTex = hud:CreateTexture(nil, "OVERLAY")
stoneTex:SetTexture(COIN_TEX)
stoneTex:SetTexCoord(0, 1, 0, 1)
stoneTex:SetVertexColor(STONE_R, STONE_G, STONE_B, 1)
stoneTex:SetWidth(32)
stoneTex:SetHeight(32)
stoneTex:SetPoint("CENTER", hud, "CENTER", 0, 0)
stoneTex:Hide()

local targetTex = hud:CreateTexture(nil, "OVERLAY")
targetTex:SetTexture(COIN_TEX)
targetTex:SetTexCoord(0, 1, 0, 1)
targetTex:SetVertexColor(TARGET_R, TARGET_G, TARGET_B, 1)
targetTex:SetWidth(32)
targetTex:SetHeight(32)
targetTex:SetPoint("CENTER", hud, "CENTER", 0, 0)
targetTex:Hide()

local BALL_TEX = "Interface\\AddOns\\SquidRun3\\Media\\ball.tga"
local FLAG_TEX = "Interface\\AddOns\\SquidRun3\\Media\\flag.tga"
local HOLE_MASK = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local FLAG_U0, FLAG_U1 = 13 / 64, 59 / 64
local FLAG_V0, FLAG_V1 = 7 / 96, 30 / 96

local ballTex = hud:CreateTexture(nil, "OVERLAY")
ballTex:SetTexture(BALL_TEX)
ballTex:SetWidth(32)
ballTex:SetHeight(32)
ballTex:SetPoint("CENTER", hud, "CENTER", 0, 0)
ballTex:Hide()

--[[ CreateGolfFlagPoint(parent) — составной 2.5D-флажок лунки:
     эллиптическая зелёная площадка (turf), тёмная ямка (hole), вертикальный
     шест (pole) и красный флажок (flag). UpdatePerspective(size, pitchSin,
     isInRange) масштабирует все части под дистанцию/угол обзора и меняет
     цвет площадки на ярко-зелёный, если игрок в радиусе зачёта.            --]]
local function CreateGolfFlagPoint(parent)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetSize(1, 1)
    holder:EnableMouse(false)

    local turf = holder:CreateTexture(nil, "BACKGROUND")
    turf:SetTexture(HOLE_MASK)
    turf:SetVertexColor(0.2, 0.85, 0.2, 0.7)
    turf:SetPoint("CENTER", holder, "CENTER", 0, 0)
    turf:SetSize(32, 16)

    local hole = holder:CreateTexture(nil, "BORDER")
    hole:SetTexture(HOLE_MASK)
    hole:SetVertexColor(0.05, 0.05, 0.05, 0.95)
    hole:SetPoint("CENTER", holder, "CENTER", 0, 0)
    hole:SetSize(12, 6)

    local pole = holder:CreateTexture(nil, "ARTWORK")
    pole:SetTexture(WHITE)
    pole:SetVertexColor(0.95, 0.95, 0.95, 1)
    pole:SetPoint("BOTTOM", holder, "CENTER", 0, 0)
    pole:SetSize(2, 32)

    local flag = holder:CreateTexture(nil, "OVERLAY")
    flag:SetTexture(FLAG_TEX)
    flag:SetTexCoord(FLAG_U0, FLAG_U1, FLAG_V0, FLAG_V1)
    flag:SetVertexColor(1, 1, 1, 1)
    flag:SetPoint("TOPLEFT", pole, "TOPRIGHT", -1, 0)
    flag:SetSize(16, 8)

    function holder:UpdatePerspective(size, pitchSin, isInRange)
        if not pitchSin or pitchSin < 0.18 then pitchSin = 0.18 end
        local turfW = size * 1.5
        local turfH = math.max(2, turfW * pitchSin)
        turf:SetSize(turfW, turfH)
        local holeW = size * 0.55
        local holeH = math.max(1.5, holeW * pitchSin)
        hole:SetSize(holeW, holeH)
        local poleH = size * 1.15
        local poleW = math.max(2, size * 0.045)
        pole:SetSize(poleW, poleH)
        local flagW = size * 0.5
        flag:SetSize(flagW, flagW * 0.5)
        if isInRange then
            turf:SetVertexColor(0.1, 1.0, 0.2, 0.95)
        else
            turf:SetVertexColor(0.3, 0.8, 0.3, 0.6)
        end
        return turfW, poleH
    end

    return holder
end

local flagPoint = CreateGolfFlagPoint(hud)
flagPoint:Hide()

local flagDist = hud:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
flagDist:SetPoint("LEFT", hud, "CENTER", 0, 0)
flagDist:SetText("")
flagDist:Hide()

--[[ Пул 2.5D-рун: плоские светящиеся кольца на земле (слой BACKGROUND
     внутри hud, режим ADD). Каждая руна проецируется на плоскость земли
     (height=0) по формуле sy = -F*eye/fwd, сплющивается на runeSquash и
     плавно догоняет цель через Lerp (runeLerp), чтобы движение было мягким.
     Руна рисуется под монетами/камнем/целью/мячом/лункой и обрезается
     областью линзы.                                                          --]]
local MAX_RUNES = 128
local RUNE_TEX = "Spells\\AURARUNE256"
local runes = {}
for i = 1, MAX_RUNES do
    local t = hud:CreateTexture(nil, "BACKGROUND")
    t:SetTexture(RUNE_TEX)
    t:SetBlendMode("ADD")
    t:SetTexCoord(0, 1, 0, 1)
    t:SetWidth(32)
    t:SetHeight(14)
    t:SetPoint("CENTER", hud, "CENTER", 0, 0)
    t:Hide()
    runes[i] = t
end

-- Warcraft-style goggles: translucent glass lens, dynamic grid + grass, obstacles and rim overlay
local LENS_RX, LENS_RY, LENS_POW = 0.44, 0.37, 4
local SURFACE_ORDER = { "grass", "dirt", "sand", "snow", "stone" }
local SURFACE_LABELS = { grass = "Трава", dirt = "Земля", sand = "Песок", snow = "Снег", stone = "Камень" }
local SURFACE_TEX = {
    grass = "Interface\\AddOns\\SquidRun3\\Media\\surface_grass.tga",
    dirt = "Interface\\AddOns\\SquidRun3\\Media\\surface_dirt.tga",
    sand = "Interface\\AddOns\\SquidRun3\\Media\\surface_sand.tga",
    snow = "Interface\\AddOns\\SquidRun3\\Media\\surface_snow.tga",
    stone = "Interface\\AddOns\\SquidRun3\\Media\\surface_stone.tga",
}
local SURFACE_GRID = {
    grass = { 0.55, 1.00, 0.65 },
    dirt = { 0.95, 0.80, 0.55 },
    sand = { 1.00, 0.95, 0.70 },
    snow = { 0.80, 0.95, 1.00 },
    stone = { 0.85, 0.90, 1.00 },
}
local SURFACE_GRASS = {
    grass = { 0.58, 0.92, 0.48 },
    dirt = { 0.72, 0.68, 0.40 },
    sand = { 0.85, 0.78, 0.48 },
    snow = { 0.82, 0.90, 0.95 },
    stone = { 0.62, 0.72, 0.55 },
}
local GLASS_ALPHA_SCALE = 0.28
local GOGGLE_RIM_TEX = "Interface\\AddOns\\SquidRun3\\Media\\goggle_rim.tga"
local GRASS_TEX = "Interface\\AddOns\\SquidRun3\\Media\\grass.tga"
local WALL_TEX = "Interface\\AddOns\\SquidRun3\\Media\\wall.tga"
local WALL_FACE_TEX = "Interface\\AddOns\\SquidRun3\\Media\\wall_face.tga"
local MOUNTAIN_TEX = "Interface\\AddOns\\SquidRun3\\Media\\mountain.tga"
local TREE_TEX = "Interface\\AddOns\\SquidRun3\\Media\\tree.tga"
local GRID_STYLE_ORDER = { "lines", "synthwave", "hex", "diamond" }
local GRID_STYLE_LABELS = { lines = "Линии", synthwave = "Синтвейв", hex = "Гексы", diamond = "Ромбы" }
local GRID_STYLE_HEX_COLOR = { 0.40, 1.00, 0.85 }
local GRID_STYLE_DIAMOND_COLOR = { 1.00, 0.85, 0.50 }
local GRID_SYNTH_MAJOR = { 1.00, 0.24, 0.85 }
local GRID_SYNTH_MINOR = { 0.20, 0.90, 1.00 }
local WALL_SECTION_LEN = 5.0
local OBSTACLE_TEX = { wall = WALL_TEX, mountain = MOUNTAIN_TEX, tree = TREE_TEX }
local OBSTACLE_H = { wall = 2.4, mountain = 12, tree = 6.5 }
local OBSTACLE_ASPECT = { wall = 1.5, mountain = 1.9, tree = 1.0 }
local GRID_STEP = 5
local GRID_RADIUS = 55
local GRASS_CELL = 4.5
local GRASS_RADIUS = 24
local GLASS_MIN_WF, GLASS_MAX_WF = 0.25, 0.98
local GLASS_MIN_HF, GLASS_MAX_HF = 0.22, 0.98

--[[ getGlassLayout(uiW,uiH) — геометрия линзы из настроек (доли экрана):
       glassWf/Hf — ширина/высота линзы (0.25..0.98 / 0.22..0.98),
       glassXf/Yf — смещение центра линзы от центра экрана (-0.40..0.40).
     Возвращает viewX, viewY (пиксели), glassW, glassH (пиксели).
     Эти значения используются и для размеров фреймов очков, и для
     проекции/обрезки сцены в RenderFrame.                                   --]]
local function getGlassLayout(uiW, uiH)
    local cfg = SR.cfg
    local gwf = tonumber(cfg.glassWf) or 0.5
    local ghf = tonumber(cfg.glassHf) or 0.5
    local gxf = tonumber(cfg.glassXf) or 0
    local gyf = tonumber(cfg.glassYf) or 0
    if gwf < GLASS_MIN_WF then gwf = GLASS_MIN_WF elseif gwf > GLASS_MAX_WF then gwf = GLASS_MAX_WF end
    if ghf < GLASS_MIN_HF then ghf = GLASS_MIN_HF elseif ghf > GLASS_MAX_HF then ghf = GLASS_MAX_HF end
    if gxf < -0.40 then gxf = -0.40 elseif gxf > 0.40 then gxf = 0.40 end
    if gyf < -0.40 then gyf = -0.40 elseif gyf > 0.40 then gyf = 0.40 end
    return gxf * uiW, gyf * uiH, gwf * uiW, ghf * uiH
end

local glassBgFrame = CreateFrame("Frame", nil, hud)
glassBgFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
glassBgFrame:SetSize(960, 540)
glassBgFrame:SetFrameStrata("HIGH")
glassBgFrame:SetFrameLevel(1)
glassBgFrame:EnableMouse(false)
local glassBgTex = glassBgFrame:CreateTexture(nil, "BACKGROUND")
glassBgTex:SetAllPoints(glassBgFrame)
glassBgTex:SetTexture(SURFACE_TEX.grass)
SR.glassBgFrame = glassBgFrame
SR.glassBgTex = glassBgTex

local scene = CreateFrame("Frame", nil, hud)
scene:SetAllPoints(UIParent)
scene:SetFrameStrata("HIGH")
scene:SetFrameLevel(2)
scene:EnableMouse(false)

local glassRimFrame = CreateFrame("Frame", nil, hud)
glassRimFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
glassRimFrame:SetSize(960, 540)
glassRimFrame:SetFrameStrata("HIGH")
glassRimFrame:SetFrameLevel(hud:GetFrameLevel() + 5)
glassRimFrame:EnableMouse(false)
local glassRimTex = glassRimFrame:CreateTexture(nil, "OVERLAY")
glassRimTex:SetAllPoints(glassRimFrame)
glassRimTex:SetTexture(GOGGLE_RIM_TEX)
SR.glassRimFrame = glassRimFrame
SR.sceneFrame = scene

-- goggle zone edit overlay: drag inside to move, drag the corner button to resize
local glassEditMode = false
local glassEditFrame = CreateFrame("Frame", nil, hud)
glassEditFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
glassEditFrame:SetSize(960, 540)
glassEditFrame:SetFrameStrata("HIGH")
glassEditFrame:SetFrameLevel(hud:GetFrameLevel() + 15)
glassEditFrame:EnableMouse(false)
glassEditFrame:SetBackdrop({
    bgFile = WHITE,
    edgeFile = WHITE,
    tile = false,
    edgeSize = 2,
    insets = { left = 2, right = 2, top = 2, bottom = 2 },
})
glassEditFrame:SetBackdropColor(0, 0, 0, 0.10)
glassEditFrame:SetBackdropBorderColor(0.25, 1.0, 0.55, 0.9)
glassEditFrame:Hide()
local editHint = glassEditFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
editHint:SetPoint("TOP", glassEditFrame, "TOP", 0, -6)
editHint:SetText("Настройка очков: тяни внутри — двигать, «Размер» — растянуть")
editHint:SetTextColor(0.65, 1.0, 0.75)

local glassMoveArea = CreateFrame("Frame", nil, glassEditFrame)
glassMoveArea:SetAllPoints(glassEditFrame)
glassMoveArea:SetFrameLevel(glassEditFrame:GetFrameLevel() + 1)
glassMoveArea:EnableMouse(true)

local glassResizeBtn = CreateFrame("Button", nil, glassEditFrame, "UIPanelButtonTemplate")
glassResizeBtn:SetWidth(64)
glassResizeBtn:SetHeight(20)
glassResizeBtn:SetPoint("BOTTOMRIGHT", glassEditFrame, "BOTTOMRIGHT", 0, 0)
glassResizeBtn:SetFrameLevel(glassEditFrame:GetFrameLevel() + 2)
glassResizeBtn:SetText("Размер")

local editDrag = { active = false, mode = nil }
SR.editDrag = editDrag
SR.glassEditFrame = glassEditFrame
SR.glassMoveArea = glassMoveArea
SR.glassResizeBtn = glassResizeBtn

local lastGlassGx, lastGlassGy, lastGlassGw, lastGlassGh
--[[ layoutGoggles(uiW,uiH) — применить геометрию к фреймам очков:
     фон, оправа и рамка редактирования получают размеры glassW/glassH и
     позицию центра (viewX,viewY). Кэшируем последние значения, чтобы не
     дёргать SetPoint/SetSize каждый кадр без необходимости.                 --]]
local function layoutGoggles(uiW, uiH)
    if not uiW or not uiH or uiW <= 0 or uiH <= 0 then return end
    local gx, gy, gw, gh = getGlassLayout(uiW, uiH)
    if gx == lastGlassGx and gy == lastGlassGy and gw == lastGlassGw and gh == lastGlassGh then return end
    lastGlassGx, lastGlassGy, lastGlassGw, lastGlassGh = gx, gy, gw, gh
    glassBgFrame:SetSize(gw, gh)
    glassBgFrame:ClearAllPoints()
    glassBgFrame:SetPoint("CENTER", UIParent, "CENTER", gx, gy)
    glassRimFrame:SetSize(gw, gh)
    glassRimFrame:ClearAllPoints()
    glassRimFrame:SetPoint("CENTER", UIParent, "CENTER", gx, gy)
    glassEditFrame:SetSize(gw, gh)
    glassEditFrame:ClearAllPoints()
    glassEditFrame:SetPoint("CENTER", UIParent, "CENTER", gx, gy)
end
SR.layoutGoggles = layoutGoggles

--[[ setGlassEditMode(on) — включить/выключить режим настройки зоны очков.
     В режиме настройки показывается рамка glassEditFrame; перетаскивание
     внутри неё двигает очки, кнопка «Размер» в правом нижнем углу меняет
     ширину/высоту (верхний левый угол остаётся на месте).                    --]]
local function setGlassEditMode(on)
    glassEditMode = on and true or false
    editDrag.active = false
    if glassEditMode and not SR.combatHidden then
        glassEditFrame:Show()
    else
        glassEditFrame:Hide()
    end
end
SR.setGlassEditMode = setGlassEditMode
SR.isGlassEditMode = function() return glassEditMode end

local function cursorUI()
    local x, y = GetCursorPosition()
    local s = UIParent:GetEffectiveScale()
    if not s or s <= 0 then s = 1 end
    return x / s, y / s
end

--[[ Перетаскивание/растягивание очков (editDrag):
     startCX/startCY — позиция курсора в UI-единицах в момент нажатия;
     gxf/gyf/gwf/ghf — исходные доли настроек.
     updateGlassDrag() на каждом кадре считает дельту курсора:
       mode="move":   смещение центра = дельта курсора;
       mode="resize": новая ширина/высота = исходные + дельта; левый верхний
                      угол фиксирован, поэтому центр пересчитывается;
     затем layoutGoggles() применяет изменения к фреймам, а RenderFrame
     переносит/масштабирует всю сцену (viewX/viewY, lensW/lensH).           --]]
local function beginGlassDrag(mode)
    local uiW, uiH = UIParent:GetWidth(), UIParent:GetHeight()
    if not uiW or not uiH or uiW <= 0 or uiH <= 0 then return end
    local cx, cy = cursorUI()
    local cfg = SR.cfg
    editDrag.active = true
    editDrag.mode = mode
    editDrag.startCX, editDrag.startCY = cx, cy
    editDrag.gxf = tonumber(cfg.glassXf) or 0
    editDrag.gyf = tonumber(cfg.glassYf) or 0
    editDrag.gwf = tonumber(cfg.glassWf) or 0.5
    editDrag.ghf = tonumber(cfg.glassHf) or 0.5
    editDrag.uiW, editDrag.uiH = uiW, uiH
end

local function updateGlassDrag()
    if not editDrag.active then return end
    if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
        editDrag.active = false
        return
    end
    local cx, cy = cursorUI()
    local dx = cx - editDrag.startCX
    local dy = cy - editDrag.startCY
    local uiW, uiH = editDrag.uiW, editDrag.uiH
    local cfg = SR.cfg
    if editDrag.mode == "move" then
        local gx = editDrag.gxf * uiW + dx
        local gy = editDrag.gyf * uiH + dy
        if gx < -0.40 * uiW then gx = -0.40 * uiW elseif gx > 0.40 * uiW then gx = 0.40 * uiW end
        if gy < -0.40 * uiH then gy = -0.40 * uiH elseif gy > 0.40 * uiH then gy = 0.40 * uiH end
        cfg.glassXf = gx / uiW
        cfg.glassYf = gy / uiH
    else
        local startGX, startGY = editDrag.gxf * uiW, editDrag.gyf * uiH
        local startW, startH = editDrag.gwf * uiW, editDrag.ghf * uiH
        local left = startGX - startW * 0.5
        local top = startGY + startH * 0.5
        local newW = startW + dx
        local newH = startH + dy
        local minW, maxW = uiW * GLASS_MIN_WF, uiW * GLASS_MAX_WF
        local minH, maxH = uiH * GLASS_MIN_HF, uiH * GLASS_MAX_HF
        if newW < minW then newW = minW elseif newW > maxW then newW = maxW end
        if newH < minH then newH = minH elseif newH > maxH then newH = maxH end
        cfg.glassWf = newW / uiW
        cfg.glassHf = newH / uiH
        cfg.glassXf = (left + newW * 0.5) / uiW
        cfg.glassYf = (top - newH * 0.5) / uiH
    end
    layoutGoggles(uiW, uiH)
end

glassMoveArea:SetScript("OnMouseDown", function(_, button)
    if button == "LeftButton" then beginGlassDrag("move") end
end)
glassMoveArea:SetScript("OnMouseUp", function() editDrag.active = false end)
glassMoveArea:SetScript("OnUpdate", function() updateGlassDrag() end)
glassResizeBtn:SetScript("OnMouseDown", function(_, button)
    if button == "LeftButton" then beginGlassDrag("resize") end
end)
glassResizeBtn:SetScript("OnMouseUp", function() editDrag.active = false end)
glassResizeBtn:SetScript("OnClick", function() end)

local MAX_GRID = 280
local gridLines = {}
for i = 1, MAX_GRID do
    local t = scene:CreateTexture(nil, "ARTWORK")
    t:SetTexture(WHITE)
    t:SetBlendMode("ADD")
    t:SetWidth(10)
    t:SetHeight(1.5)
    t:SetPoint("CENTER", scene, "CENTER", 0, 0)
    t:Hide()
    gridLines[i] = t
end

local MAX_GRASS = 64
local grassPool = {}
for i = 1, MAX_GRASS do
    local t = scene:CreateTexture(nil, "OVERLAY")
    t:SetTexture(GRASS_TEX)
    t:SetWidth(24)
    t:SetHeight(24)
    t:SetPoint("CENTER", scene, "CENTER", 0, 0)
    t:Hide()
    grassPool[i] = t
end

local function hideScenePools(self)
    local n = self.gridShown or 0
    for i = 1, n do
        if gridLines[i]:IsShown() then gridLines[i]:Hide() end
    end
    self.gridShown = 0
    n = self.grassShown or 0
    for i = 1, n do
        if grassPool[i]:IsShown() then grassPool[i]:Hide() end
    end
    self.grassShown = 0
end

local MAX_OBS = 480
local obstaclePool = {}
for i = 1, MAX_OBS do
    local t = hud:CreateTexture(nil, "ARTWORK")
    t:SetTexture(WALL_TEX)
    t:SetWidth(32)
    t:SetHeight(32)
    t:SetPoint("CENTER", hud, "CENTER", 0, 0)
    t:Hide()
    obstaclePool[i] = t
end

local function hideObstaclePool(self)
    local n = self.obsShown or 0
    for i = 1, n do
        if obstaclePool[i]:IsShown() then obstaclePool[i]:Hide() end
    end
    self.obsShown = 0
end

-- golf power bar (attached under the panel so it never overlaps the panel)
local swingBar = CreateFrame("Frame", nil, hud)
swingBar:SetWidth(260)
swingBar:SetHeight(18)
swingBar:SetBackdrop({
    bgFile = WHITE,
    edgeFile = WHITE,
    tile = false,
    edgeSize = 1,
    insets = { left = 2, right = 2, top = 2, bottom = 2 },
})
swingBar:SetBackdropColor(0, 0, 0, 0.65)
swingBar:SetBackdropBorderColor(GRID_R, GRID_G, GRID_B, 0.8)
local swingFill = swingBar:CreateTexture(nil, "ARTWORK")
swingFill:SetTexture(WHITE)
swingFill:SetPoint("LEFT", swingBar, "LEFT", 3, 0)
swingFill:SetHeight(12)
swingFill:SetWidth(0)
swingFill:SetVertexColor(0.2, 1.0, 0.2, 0.95)
local swingLabel = swingBar:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
swingLabel:SetPoint("BOTTOM", swingBar, "TOP", 0, 2)
swingLabel:SetText("Сила удара")
swingBar:SetFrameLevel(hud:GetFrameLevel() + 20)
swingBar:Hide()

local panel = CreateFrame("Frame", nil, hud)
panel:SetFrameLevel(hud:GetFrameLevel() + 20)
panel:SetWidth(330)
panel:SetHeight(436)
panel:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 8, -8)
panel:SetBackdrop({
    bgFile = WHITE,
    edgeFile = WHITE,
    tile = false,
    edgeSize = 1,
    insets = { left = 1, right = 1, top = 1, bottom = 1 },
})
panel:SetBackdropColor(0, 0, 0, 0.55)
panel:SetBackdropBorderColor(GRID_R, GRID_G, GRID_B, 0.6)

-- draggable panel (position is remembered in SquidRun3DB)
panel:SetMovable(true)
panel:EnableMouse(true)
panel:RegisterForDrag("LeftButton")
panel:SetScript("OnDragStart", function(self)
    self:StartMoving()
end)
panel:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint(1)
    if type(point) == "string" and type(x) == "number" and type(y) == "number" then
        SR.db.cfg.panelPos = { point = point, relPoint = relPoint, x = x, y = y }
    end
end)
local savedPanelPos = SR.db.cfg.panelPos
if type(savedPanelPos) == "table" and type(savedPanelPos.point) == "string" then
    panel:ClearAllPoints()
    panel:SetPoint(savedPanelPos.point, UIParent, savedPanelPos.relPoint or "TOP", savedPanelPos.x or 0, savedPanelPos.y or 0)
end

swingBar:SetPoint("TOP", panel, "BOTTOM", 0, -24)

local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
title:SetPoint("TOPLEFT", panel, "TOPLEFT", 10, -8)
title:SetJustifyH("LEFT")
title:SetText("SquidRun3 — очки 2.5D")

local btnStop = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
btnStop:SetWidth(90)
btnStop:SetHeight(20)
btnStop:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -8, -6)
btnStop:SetText("Стоп аддон")
btnStop:SetScript("OnClick", function()
    if SR.setGlassEditMode then SR.setGlassEditMode(false) end
    SR:SetHUD(false)
    print("|cff00ff96SquidRun3|r аддон остановлен — очки сняты. /sr3 — включить снова.")
end)

local zoneFS = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
zoneFS:SetPoint("TOP", panel, "TOP", 0, -30)
zoneFS:SetText("Зона: —")

local status = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
status:SetPoint("TOP", zoneFS, "BOTTOM", 0, -6)
status:SetText("Монеты: 0 / 0   Очки: 0")

local btnMode = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
btnMode:SetWidth(230)
btnMode:SetHeight(22)
btnMode:SetPoint("TOP", status, "BOTTOM", 0, -6)
btnMode:SetText("Режим: монеты")
btnMode:SetScript("OnClick", function()
    local ok, res = SR:SetMode("")
    if ok then
        print("|cff00ff96SquidRun3|r режим: " .. tostring(res))
    end
end)

local btnStart = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
btnStart:SetWidth(230)
btnStart:SetHeight(22)
btnStart:SetPoint("TOP", btnMode, "BOTTOM", 0, -4)
btnStart:SetText("Начать")
btnStart:SetScript("OnClick", function()
    local ok, res, msgOut = SR:StartRound()
    if ok then
        print("|cff00ff96SquidRun3|r " .. tostring(msgOut))
    else
        print("|cff00ff96SquidRun3|r " .. tostring(res))
    end
end)

local btnPlace = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
btnPlace:SetWidth(230)
btnPlace:SetHeight(22)
btnPlace:SetPoint("TOP", btnStart, "BOTTOM", 0, -4)
btnPlace:SetText("Поставить монету здесь")
btnPlace:SetScript("OnClick", function()
    local ok, res, coin = SR:PlaceCoin()
    if ok then
        print(("|cff00ff96SquidRun3|r монета #%d поставлена в %.4f, %.4f (всего в раунде %d). Отойди и вернись, чтобы собрать; старт — «Начать» или /sr3 start."):format(coin.id, coin.x, coin.y, res.total or 0))
    else
        print("|cff00ff96SquidRun3|r " .. tostring(res))
    end
end)

local btnStone = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
btnStone:SetWidth(230)
btnStone:SetHeight(22)
btnStone:SetPoint("TOP", btnStart, "BOTTOM", 0, -4)
btnStone:SetText("Поставить камень здесь")
btnStone:SetScript("OnClick", function()
    local ok, res = SR:PlaceStone()
    if ok then
        print(("|cff00ff96SquidRun3|r камень поставлен в %.4f, %.4f. Теперь поставь цель: /sr3 stonetarget, затем «Начать»."):format(res.stone.x, res.stone.y))
    else
        print("|cff00ff96SquidRun3|r " .. tostring(res))
    end
end)

local btnGen = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
btnGen:SetWidth(230)
btnGen:SetHeight(22)
btnGen:SetPoint("TOP", btnPlace, "BOTTOM", 0, -4)
btnGen:SetText("Сгенерировать 15–30 монет")
btnGen:SetScript("OnClick", function()
    local ok, res = SR:SpawnCoins()
    if ok then
        local zoneWide = (SR.cfg.spawnZoneWide == nil) or (SR.cfg.spawnZoneWide ~= 0)
        local where = zoneWide and "по всей карте зоны" or ("вокруг тебя, радиус " .. tostring(SR.cfg.spawnMin) .. "–" .. tostring(SR.cfg.spawnMax) .. " ярд")
        print(("|cff00ff96SquidRun3|r сгенерировано %d монет %s «%s». Нажми «Начать» или /sr3 start."):format(res.total, where, res.name or "?"))
    else
        print("|cff00ff96SquidRun3|r " .. tostring(res))
    end
end)

local btnTarget = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
btnTarget:SetWidth(230)
btnTarget:SetHeight(22)
btnTarget:SetPoint("TOP", btnStone, "BOTTOM", 0, -4)
btnTarget:SetText("Поставить цель здесь")
btnTarget:SetScript("OnClick", function()
    local ok, res = SR:PlaceStoneTarget()
    if ok then
        print(("|cff00ff96SquidRun3|r цель отмечена в %.4f, %.4f. Нажми «Начать» или /sr3 start."):format(res.target.x, res.target.y))
    else
        print("|cff00ff96SquidRun3|r " .. tostring(res))
    end
end)

local btnGolfHole = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
btnGolfHole:SetWidth(112)
btnGolfHole:SetHeight(22)
btnGolfHole:SetPoint("TOPLEFT", btnStart, "BOTTOMLEFT", 0, -4)
btnGolfHole:SetText("Лунка: рандом")
btnGolfHole:SetScript("OnClick", function()
    local ok, res, hole = SR:GenGolfHole()
    if ok then
        print(("|cff00ff96SquidRun3|r лунка сгенерирована на карте: %.3f, %.3f."):format(hole.x, hole.y))
    else
        print("|cff00ff96SquidRun3|r " .. tostring(res))
    end
end)

local btnPlaceHole = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
btnPlaceHole:SetWidth(112)
btnPlaceHole:SetHeight(22)
btnPlaceHole:SetPoint("TOPRIGHT", btnStart, "BOTTOMRIGHT", 0, -4)
btnPlaceHole:SetText("Лунка здесь")
btnPlaceHole:SetScript("OnClick", function()
    local ok, res, hole = SR:PlaceGolfHole()
    if ok then
        print(("|cff00ff96SquidRun3|r лунка установлена здесь: %.4f, %.4f. Подправь её ползунками «Лунка X/Y» (±15 ярд, шаг 0.25)."):format(hole.x, hole.y))
    else
        print("|cff00ff96SquidRun3|r " .. tostring(res))
    end
end)

local btnGolfBall = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
btnGolfBall:SetWidth(230)
btnGolfBall:SetHeight(22)
btnGolfBall:SetPoint("TOP", btnStart, "BOTTOM", 0, -30)
btnGolfBall:SetText("Поставить мяч здесь")
btnGolfBall:SetScript("OnClick", function()
    local ok, res = SR:PlaceGolfBall()
    if ok then
        print(("|cff00ff96SquidRun3|r мяч поставлен в %.4f, %.4f. Жми «Начать» или /sr3 start."):format(res.ball.x, res.ball.y))
    else
        print("|cff00ff96SquidRun3|r " .. tostring(res))
    end
end)

local btnHit = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
btnHit:SetWidth(230)
btnHit:SetHeight(26)
btnHit:SetPoint("TOP", btnGolfBall, "BOTTOM", 0, -4)
btnHit:SetText("УДАР!")
btnHit:SetScript("OnClick", function()
    local ok, msgOut = SR:SwingOrHit()
    print("|cff00ff96SquidRun3|r " .. tostring(msgOut))
end)

local sliders = {}
local slidersSyncing = false

local function makeSlider(name, sliderTitle, key, minV, maxV, prevFrame, yOff, stepV, unit)
    stepV = tonumber(stepV) or 1
    unit = unit or "ярд"
    local s = CreateFrame("Slider", name, panel, "OptionsSliderTemplate")
    s:SetWidth(210)
    s:SetHeight(16)
    s:SetPoint("TOP", prevFrame, "BOTTOM", 0, yOff)
    s:SetOrientation("HORIZONTAL")
    s:SetMinMaxValues(minV, maxV)
    s:SetValueStep(stepV)
    local label = _G[name .. "Text"]
    if label then
        label:ClearAllPoints()
        label:SetPoint("BOTTOMLEFT", s, "TOPLEFT", 0, 2)
        label:SetWidth(280)
        label:SetJustifyH("CENTER")
    end
    local low = _G[name .. "Low"]
    if low then low:SetText(tostring(minV)) end
    local high = _G[name .. "High"]
    if high then high:SetText(tostring(maxV)) end
    local def = { frame = s, title = sliderTitle, key = key, minV = minV, maxV = maxV, stepV = stepV, unit = unit, label = label }
    sliders[#sliders + 1] = def
    s:SetScript("OnValueChanged", function(self, value)
        if slidersSyncing then return end
        local v = math.floor(value / stepV + 0.5) * stepV
        v = math.floor(v * 1000 + 0.5) / 1000
        if v < minV then v = minV elseif v > maxV then v = maxV end
        if math.abs(v - value) > 1e-6 then
            slidersSyncing = true
            self:SetValue(v)
            slidersSyncing = false
        end
        if SR.cfg[key] ~= v then
            SR.cfg[key] = v
            if SR.NotifyChange then SR:NotifyChange() end
        end
    end)
    s:SetValue(tonumber(SR.cfg[key]) or minV)
    return s
end

local sliderShow = makeSlider("SquidRun3SliderShow", "Видимость монет/камня", "showDist", 2, 500, btnGen, -50)
local sliderSound = makeSlider("SquidRun3SliderSound", "Слышимость звука", "soundRange", 2, 40, sliderShow, -24)
local sliderPickup = makeSlider("SquidRun3SliderPickup", "Радиус подбора", "pickup", 1, 15, sliderSound, -24)
local sliderPush = makeSlider("SquidRun3SliderPush", "Радиус толкания камня", "pushDist", 1, 6, sliderPickup, -24)

local holeSliders = {}
local function makeHoleSlider(name, axis, sliderTitle, minV, maxV, stepV, prevFrame, yOff)
    local s = CreateFrame("Slider", name, panel, "OptionsSliderTemplate")
    s:SetWidth(210)
    s:SetHeight(16)
    s:SetPoint("TOP", prevFrame, "BOTTOM", 0, yOff)
    s:SetOrientation("HORIZONTAL")
    s:SetMinMaxValues(minV, maxV)
    s:SetValueStep(stepV)
    local label = _G[name .. "Text"]
    if label then
        label:ClearAllPoints()
        label:SetPoint("BOTTOMLEFT", s, "TOPLEFT", 0, 2)
        label:SetWidth(300)
        label:SetJustifyH("CENTER")
    end
    local low = _G[name .. "Low"]
    if low then low:SetText(("%g"):format(minV)) end
    local high = _G[name .. "High"]
    if high then high:SetText(("%g"):format(maxV)) end
    local def = { frame = s, axis = axis, title = sliderTitle, minV = minV, maxV = maxV, stepV = stepV, label = label }
    holeSliders[#holeSliders + 1] = def
    s:SetValue(0)
    s:SetScript("OnValueChanged", function(self, value)
        if slidersSyncing then return end
        local v = math.floor(value / stepV + 0.5) * stepV
        v = math.floor(v * 1000 + 0.5) / 1000
        if v < minV then v = minV elseif v > maxV then v = maxV end
        if math.abs(v - value) > 1e-6 then
            slidersSyncing = true
            self:SetValue(v)
            slidersSyncing = false
        end
        if SR.SetHoleOffset then SR:SetHoleOffset(axis, v) end
    end)
    return s
end

local sliderHoleX = makeHoleSlider("SquidRun3SliderHoleX", "x", "Лунка X (+восток)", -15, 15, 0.25, sliderPush, -24)
local sliderHoleY = makeHoleSlider("SquidRun3SliderHoleY", "y", "Лунка Y (+север)", -15, 15, 0.25, sliderHoleX, -24)
local sliderGolfAngle = makeSlider("SquidRun3SliderGolfAngle", "Угол удара", "golfAngle", 10, 85, sliderHoleY, -24, 1, "°")
local sliderGolfDist = makeSlider("SquidRun3SliderGolfDist", "Видимость мяча/лунки", "golfBallDist", 10, 500, sliderGolfAngle, -24)

local list = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
list:SetPoint("TOP", sliderPush, "BOTTOM", 0, -14)
list:SetWidth(302)
list:SetHeight(64)
list:SetJustifyH("LEFT")
list:SetJustifyV("TOP")
list:SetText("")

local function syncHoleSliders()
    local hole
    if SR.GetHoleInfo then
        local _, h = SR:GetHoleInfo()
        hole = h
    end
    local golf = (SR.cfg.mode or "coins") == "golf"
    for i = 1, #holeSliders do
        local sl = holeSliders[i]
        if golf then sl.frame:Show() else sl.frame:Hide() end
        local v = 0
        if hole then
            if sl.axis == "x" then v = hole.ox or 0 else v = hole.oy or 0 end
        end
        local cur = sl.frame:GetValue()
        if type(cur) ~= "number" or math.abs(cur - v) > 1e-6 then
            sl.frame:SetValue(v)
        end
        if sl.label then
            if hole then
                sl.label:SetText(("%s: %+.2f ярд"):format(sl.title, v))
            else
                sl.label:SetText(sl.title .. ": —")
            end
        end
        if hole then
            sl.frame:Enable()
        else
            sl.frame:Disable()
        end
    end
end

local function syncSliders()
    slidersSyncing = true
    for i = 1, #sliders do
        local sl = sliders[i]
        local v = tonumber(SR.cfg[sl.key]) or sl.minV
        local cur = sl.frame:GetValue()
        if type(cur) ~= "number" or math.abs(cur - v) > 1e-6 then
            sl.frame:SetValue(v)
        end
        if sl.label then
            local unit = sl.unit or "ярд"
            if unit == "°" then
                sl.label:SetText(("%s: %s°"):format(sl.title, tostring(v)))
            else
                sl.label:SetText(("%s: %s %s"):format(sl.title, tostring(v), unit))
            end
        end
    end
    syncHoleSliders()
    slidersSyncing = false
end

local function distYards(st, ax, ay, bx, by)
    if not ax or not ay or not bx or not by or not st.width or not st.height then return nil end
    local dE = (ax - bx) * st.width
    local dS = (ay - by) * st.height
    return math.sqrt(dE * dE + dS * dS)
end

--[[============================================================================
    Панель «Метки на карте и зона очков» (toolsPanel) — обычные кнопки:
      Стена / Гора / Дерево — выбор инструмента разметки карты;
      Ластик / Очистить / Выкл — удаление и выход из инструмента;
      Настроить очки / Сброс очков — редактирование зоны линзы;
      Зелёный фон — переключение плотного фона грунта (вкл/выкл);
      Поверхность — циклический выбор грунта (Трава/Земля/Песок/Снег/Камень);
      Сетка — циклический выбор стиля разметки плоскости
              (Линии/Синтвейв/Гексы/Ромбы);
      Прозрачность фона (ползунок 0..100%): 0 = максимально плотный,
              100 = полностью прозрачный;
      Размер деревьев (50..300%) и Деревья вверх (100..300%): размер и
              вертикальное вытягивание всех деревьев в реальном времени.
    Активные инструменты/режимы подсвечиваются золотой звёздочкой.
    Позиция панели сохраняется в SquidRun3DB.cfg.toolsPos.
============================================================================]]
local toolsPanel = CreateFrame("Frame", nil, hud)
toolsPanel:SetWidth(300)
toolsPanel:SetHeight(316)
toolsPanel:SetFrameLevel(hud:GetFrameLevel() + 20)
toolsPanel:SetPoint("TOPLEFT", panel, "TOPRIGHT", 8, 0)
toolsPanel:SetBackdrop({
    bgFile = WHITE,
    edgeFile = WHITE,
    tile = false,
    edgeSize = 1,
    insets = { left = 1, right = 1, top = 1, bottom = 1 },
})
toolsPanel:SetBackdropColor(0, 0, 0, 0.55)
toolsPanel:SetBackdropBorderColor(GRID_R, GRID_G, GRID_B, 0.6)
toolsPanel:SetMovable(true)
toolsPanel:EnableMouse(true)
toolsPanel:RegisterForDrag("LeftButton")
toolsPanel:SetScript("OnDragStart", function(self) self:StartMoving() end)
toolsPanel:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint(1)
    if type(point) == "string" and type(x) == "number" and type(y) == "number" then
        SR.db.cfg.toolsPos = { point = point, relPoint = relPoint, x = x, y = y }
    end
end)
local savedToolsPos = SR.db.cfg.toolsPos
if type(savedToolsPos) == "table" and type(savedToolsPos.point) == "string" then
    toolsPanel:ClearAllPoints()
    toolsPanel:SetPoint(savedToolsPos.point, UIParent, savedToolsPos.relPoint or "TOPLEFT", savedToolsPos.x or 0, savedToolsPos.y or 0)
end
SR.toolsPanel = toolsPanel

local toolsTitle = toolsPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
toolsTitle:SetPoint("TOP", toolsPanel, "TOP", 0, -6)
toolsTitle:SetText("Метки на карте и зона очков")

local function makeToolsButton(text, x, y, w, onClick)
    local b = CreateFrame("Button", nil, toolsPanel, "UIPanelButtonTemplate")
    b:SetWidth(w)
    b:SetHeight(22)
    b:SetPoint("TOPLEFT", toolsPanel, "TOPLEFT", x, y)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
end

local TOOL_LABELS = { wall = "Стена", mountain = "Гора", tree = "Дерево", erase = "Ластик" }
local toolButtons = {}
local updateToolButtons
local function isToolActive()
    return (SR.cfg.obstacleTool or "") ~= ""
end

local function chooseTool(kind)
    if SR.ClearObstacleDrafts then SR:ClearObstacleDrafts() end
    SR.cfg.obstacleTool = kind or ""
    if updateToolButtons then updateToolButtons() end
    if SR.NotifyChange then SR:NotifyChange() end
    local cur = SR.cfg.obstacleTool
    if cur == "" then
        print("|cff00ff96SquidRun3|r инструмент меток выключен — клик по карте ставит объекты текущего режима")
    elseif cur == "erase" then
        print("|cff00ff96SquidRun3|r инструмент меток: ластик — кликай по карте рядом с препятствием")
    elseif cur == "tree" then
        print("|cff00ff96SquidRun3|r инструмент меток: дерево — кликай по карте, чтобы сажать; размер — ползунками ниже")
    else
        print("|cff00ff96SquidRun3|r инструмент меток: " .. (TOOL_LABELS[cur] or cur) .. ". Клик 1 — начало линии, клик 2 — отрезок, далее продолжай; клик у первой точки — замкнуть контур; ПКМ — завершить.")
    end
end

toolButtons.wall = makeToolsButton("Стена", 8, -24, 90, function() chooseTool("wall") end)
toolButtons.mountain = makeToolsButton("Гора", 105, -24, 90, function() chooseTool("mountain") end)
toolButtons.tree = makeToolsButton("Дерево", 202, -24, 90, function() chooseTool("tree") end)
toolButtons.erase = makeToolsButton("Ластик", 8, -50, 90, function() chooseTool("erase") end)
local btnClear = makeToolsButton("Очистить", 105, -50, 90, function()
    if SR.ClearObstacleDrafts then SR:ClearObstacleDrafts() end
    local ok, res = SR:ClearObstacles()
    if ok then
        print(("|cff00ff96SquidRun3|r препятствия в зоне удалены (%d шт.)"):format(res))
    else
        print("|cff00ff96SquidRun3|r " .. tostring(res))
    end
    if updateToolButtons then updateToolButtons() end
end)
local btnOff = makeToolsButton("Выкл", 202, -50, 90, function() chooseTool("") end)
local btnGlassEdit = makeToolsButton("Настроить очки", 8, -76, 138, function()
    local on = not glassEditMode
    setGlassEditMode(on)
    if updateToolButtons then updateToolButtons() end
    if on then
        print("|cff00ff96SquidRun3|r настройка очков: тяни внутри очков — двигать, кнопка «Размер» — растянуть; «Готово» — выйти")
    else
        print("|cff00ff96SquidRun3|r настройка очков завершена")
    end
end)
local btnGlassReset = makeToolsButton("Сброс очков", 154, -76, 138, function()
    local cfg = SR.cfg
    cfg.glassWf, cfg.glassHf = 0.5, 0.5
    cfg.glassXf, cfg.glassYf = 0, 0
    if SR.layoutGoggles then SR.layoutGoggles(UIParent:GetWidth(), UIParent:GetHeight()) end
    if SR.NotifyChange then SR:NotifyChange() end
    print("|cff00ff96SquidRun3|r очки возвращены в центр (размер 50% x 50%)")
end)

local btnGreenBg = makeToolsButton("Зелёный фон", 8, -102, 138, function()
    local cfg = SR.cfg
    cfg.greenBg = ((tonumber(cfg.greenBg) or 0) ~= 0) and 0 or 1
    if updateToolButtons then updateToolButtons() end
    if SR.NotifyChange then SR:NotifyChange() end
    print("|cff00ff96SquidRun3|r зелёный фон: " .. (((tonumber(cfg.greenBg) or 0) ~= 0) and "включён" or "выключен"))
end)

local btnSurface = makeToolsButton("Поверхность: Трава", 154, -102, 138, function()
    local cfg = SR.cfg
    local cur = cfg.surface or "grass"
    local idx = 1
    for i = 1, #SURFACE_ORDER do
        if SURFACE_ORDER[i] == cur then idx = i end
    end
    local nextS = SURFACE_ORDER[(idx % #SURFACE_ORDER) + 1]
    cfg.surface = nextS
    if updateToolButtons then updateToolButtons() end
    if SR.NotifyChange then SR:NotifyChange() end
    print("|cff00ff96SquidRun3|r поверхность земли: " .. (SURFACE_LABELS[nextS] or nextS))
end)

local btnGridStyle = makeToolsButton("Сетка: Линии", 8, -128, 284, function()
    local cfg = SR.cfg
    local cur = cfg.gridStyle or "lines"
    local idx = 1
    for i = 1, #GRID_STYLE_ORDER do
        if GRID_STYLE_ORDER[i] == cur then idx = i end
    end
    local nextS = GRID_STYLE_ORDER[(idx % #GRID_STYLE_ORDER) + 1]
    cfg.gridStyle = nextS
    if updateToolButtons then updateToolButtons() end
    if SR.NotifyChange then SR:NotifyChange() end
    print("|cff00ff96SquidRun3|r сетка плоскости: " .. (GRID_STYLE_LABELS[nextS] or nextS))
end)

local toolsSyncing = false
local bgSlider = CreateFrame("Slider", "SquidRun3SliderBgTransp", toolsPanel, "OptionsSliderTemplate")
bgSlider:SetWidth(210)
bgSlider:SetHeight(16)
bgSlider:SetPoint("TOP", toolsPanel, "TOP", 0, -166)
bgSlider:SetOrientation("HORIZONTAL")
bgSlider:SetMinMaxValues(0, 100)
bgSlider:SetValueStep(1)
local bgLabel = _G["SquidRun3SliderBgTranspText"]
if bgLabel then
    bgLabel:ClearAllPoints()
    bgLabel:SetPoint("BOTTOMLEFT", bgSlider, "TOPLEFT", 0, 2)
    bgLabel:SetWidth(280)
    bgLabel:SetJustifyH("CENTER")
end
local bgLow = _G["SquidRun3SliderBgTranspLow"]
if bgLow then bgLow:SetText("0") end
local bgHigh = _G["SquidRun3SliderBgTranspHigh"]
if bgHigh then bgHigh:SetText("100%") end
bgSlider:SetValue(tonumber(SR.cfg.glassTransparency) or 0)
bgSlider:SetScript("OnValueChanged", function(self, value)
    if toolsSyncing then return end
    local v = math.floor(value + 0.5)
    if v < 0 then v = 0 elseif v > 100 then v = 100 end
    if v ~= value then
        toolsSyncing = true
        self:SetValue(v)
        toolsSyncing = false
    end
    SR.cfg.glassTransparency = v
    if bgLabel then bgLabel:SetText(("Прозрачность фона: %d%%"):format(v)) end
end)
SR.bgTranspSlider = bgSlider

-- tree size and vertical stretch sliders (apply to all trees, live)
local treeSizeSlider = CreateFrame("Slider", "SquidRun3SliderTreeSize", toolsPanel, "OptionsSliderTemplate")
treeSizeSlider:SetWidth(210)
treeSizeSlider:SetHeight(16)
treeSizeSlider:SetPoint("TOP", toolsPanel, "TOP", 0, -216)
treeSizeSlider:SetOrientation("HORIZONTAL")
treeSizeSlider:SetMinMaxValues(50, 300)
treeSizeSlider:SetValueStep(5)
local treeSizeLabel = _G["SquidRun3SliderTreeSizeText"]
if treeSizeLabel then
    treeSizeLabel:ClearAllPoints()
    treeSizeLabel:SetPoint("BOTTOMLEFT", treeSizeSlider, "TOPLEFT", 0, 2)
    treeSizeLabel:SetWidth(280)
    treeSizeLabel:SetJustifyH("CENTER")
end
local treeSizeLow = _G["SquidRun3SliderTreeSizeLow"]
if treeSizeLow then treeSizeLow:SetText("50") end
local treeSizeHigh = _G["SquidRun3SliderTreeSizeHigh"]
if treeSizeHigh then treeSizeHigh:SetText("300") end
treeSizeSlider:SetValue(tonumber(SR.cfg.treeSize) or 100)
treeSizeSlider:SetScript("OnValueChanged", function(self, value)
    if toolsSyncing then return end
    local v = math.floor(value / 5 + 0.5) * 5
    if v < 50 then v = 50 elseif v > 300 then v = 300 end
    if v ~= value then
        toolsSyncing = true
        self:SetValue(v)
        toolsSyncing = false
    end
    SR.cfg.treeSize = v
    if treeSizeLabel then treeSizeLabel:SetText(("Размер деревьев: %d%%"):format(v)) end
end)
SR.treeSizeSlider = treeSizeSlider

local treeTallSlider = CreateFrame("Slider", "SquidRun3SliderTreeTall", toolsPanel, "OptionsSliderTemplate")
treeTallSlider:SetWidth(210)
treeTallSlider:SetHeight(16)
treeTallSlider:SetPoint("TOP", toolsPanel, "TOP", 0, -266)
treeTallSlider:SetOrientation("HORIZONTAL")
treeTallSlider:SetMinMaxValues(100, 300)
treeTallSlider:SetValueStep(5)
local treeTallLabel = _G["SquidRun3SliderTreeTallText"]
if treeTallLabel then
    treeTallLabel:ClearAllPoints()
    treeTallLabel:SetPoint("BOTTOMLEFT", treeTallSlider, "TOPLEFT", 0, 2)
    treeTallLabel:SetWidth(280)
    treeTallLabel:SetJustifyH("CENTER")
end
local treeTallLow = _G["SquidRun3SliderTreeTallLow"]
if treeTallLow then treeTallLow:SetText("100") end
local treeTallHigh = _G["SquidRun3SliderTreeTallHigh"]
if treeTallHigh then treeTallHigh:SetText("300") end
treeTallSlider:SetValue(tonumber(SR.cfg.treeTall) or 100)
treeTallSlider:SetScript("OnValueChanged", function(self, value)
    if toolsSyncing then return end
    local v = math.floor(value / 5 + 0.5) * 5
    if v < 100 then v = 100 elseif v > 300 then v = 300 end
    if v ~= value then
        toolsSyncing = true
        self:SetValue(v)
        toolsSyncing = false
    end
    SR.cfg.treeTall = v
    if treeTallLabel then treeTallLabel:SetText(("Деревья вверх: %d%%"):format(v)) end
end)
SR.treeTallSlider = treeTallSlider

updateToolButtons = function()
    local cur = SR.cfg.obstacleTool or ""
    for kind, b in pairs(toolButtons) do
        local label = TOOL_LABELS[kind] or kind
        if cur == kind then
            b:SetText("|cffffd100* " .. label .. "|r")
        else
            b:SetText(label)
        end
    end
    if cur == "" then
        btnOff:SetText("|cffffd100* Выкл|r")
    else
        btnOff:SetText("Выкл")
    end
    btnGlassEdit:SetText(glassEditMode and "|cffffd100Готово|r" or "Настроить очки")
    local green = (tonumber(SR.cfg.greenBg) or 0) ~= 0
    btnGreenBg:SetText(green and "|cffffd100* Зелёный фон|r" or "Зелёный фон")
    local surf = SR.cfg.surface or "grass"
    btnSurface:SetText("Поверхность: " .. (SURFACE_LABELS[surf] or surf))
    local gs = SR.cfg.gridStyle or "lines"
    btnGridStyle:SetText("Сетка: " .. (GRID_STYLE_LABELS[gs] or gs))
    toolsSyncing = true
    local tr = math.floor(tonumber(SR.cfg.glassTransparency) or 0)
    if bgSlider:GetValue() ~= tr then bgSlider:SetValue(tr) end
    if bgLabel then bgLabel:SetText(("Прозрачность фона: %d%%"):format(tr)) end
    local ts = math.floor(tonumber(SR.cfg.treeSize) or 100)
    if ts < 50 then ts = 50 elseif ts > 300 then ts = 300 end
    if treeSizeSlider:GetValue() ~= ts then treeSizeSlider:SetValue(ts) end
    if treeSizeLabel then treeSizeLabel:SetText(("Размер деревьев: %d%%"):format(ts)) end
    local tt = math.floor(tonumber(SR.cfg.treeTall) or 100)
    if tt < 100 then tt = 100 elseif tt > 300 then tt = 300 end
    if treeTallSlider:GetValue() ~= tt then treeTallSlider:SetValue(tt) end
    if treeTallLabel then treeTallLabel:SetText(("Деревья вверх: %d%%"):format(tt)) end
    toolsSyncing = false
end
updateToolButtons()

function SR:NotifyChange()
    local st = self.state
    local r = st.valid and self.db.zones[st.key] or nil
    local mode = self.cfg.mode or "coins"
    local stones = (mode == "stones")
    local golf = (mode == "golf")
    local n = r and #r.collected or 0
    local total = r and (r.total or 0) or 0

    btnMode:SetText(golf and "Режим: гольф" or (stones and "Режим: камни" or "Режим: монеты"))
    btnPlace:Hide()
    btnGen:Hide()
    btnStone:Hide()
    btnTarget:Hide()
    btnGolfHole:Hide()
    btnPlaceHole:Hide()
    btnGolfBall:Hide()
    btnHit:Hide()
    if stones then
        btnStone:Show()
        btnTarget:Show()
    elseif golf then
        btnGolfHole:Show()
        btnPlaceHole:Show()
        btnGolfBall:Show()
        btnHit:Show()
    else
        btnPlace:Show()
        btnGen:Show()
        local fixed = tonumber(self.cfg.spawnCount) or 0
        if fixed > 0 then
            btnGen:SetText(("Сгенерировать %d монет"):format(fixed))
        else
            btnGen:SetText("Сгенерировать 15–30 монет")
        end
    end

    if golf then
        sliderGolfAngle:Show()
        sliderGolfDist:Show()
        for i = 1, #holeSliders do holeSliders[i].frame:Show() end
        panel:SetHeight(584)
        list:ClearAllPoints()
        list:SetPoint("TOP", sliderGolfDist, "BOTTOM", 0, -14)
    else
        sliderGolfAngle:Hide()
        sliderGolfDist:Hide()
        for i = 1, #holeSliders do holeSliders[i].frame:Hide() end
        panel:SetHeight(436)
        list:ClearAllPoints()
        list:SetPoint("TOP", sliderPush, "BOTTOM", 0, -14)
    end

    local out = {}
    if stones then
        local gd, pd
        if r and r.stone and r.target and st.width then
            gd = distYards(st, r.stone.x, r.stone.y, r.target.x, r.target.y)
        end
        if r and r.stone and st.valid then
            pd = distYards(st, st.px, st.py, r.stone.x, r.stone.y)
        end
        status:SetText(("До цели: %s   До камня: %s"):format(
            gd and ("%.1f ярд"):format(gd) or "—",
            pd and ("%.1f ярд"):format(pd) or "—"))
        if st.valid then
            local zn = (r and r.name) or (GetRealZoneText() or GetZoneText()) or "?"
            local stateTxt
            if not r or not r.stone then
                stateTxt = "нет камня — поставь «Камень здесь»"
            elseif not r.target then
                stateTxt = "нет цели — поставь «Цель здесь»"
            elseif r.stoneActive then
                stateTxt = "камень катится — толкай его к цели"
            elseif r.stoneDone then
                stateTxt = "камень доставлен к цели!"
            else
                stateTxt = "настройка — нажми «Начать»"
            end
            zoneFS:SetText(("Зона: %s   (%s)"):format(zn, stateTxt))
        else
            zoneFS:SetText("Зона: ?   (нет координат — инстанс/транспорт)")
        end
        if not r or not r.stone then
            out[1] = "Поставь камень: «Камень здесь» или /sr3 stone"
        elseif not r.target then
            out[1] = "Поставь цель: «Цель здесь» или /sr3 stonetarget"
        elseif r.stoneDone then
            out[1] = "Камень доставлен к цели! /sr3 reset — новый заход"
        elseif r.stoneActive then
            out[1] = "Подойди к камню и толкай его к зелёной цели."
            out[2] = "Бег разгоняет камень — он катится по инерции 1–2 с."
        else
            out[1] = "Нажми «Начать», затем толкай камень к цели."
        end
    elseif golf then
        local hd, bd
        if r and r.ball and r.hole and st.width then
            hd = distYards(st, r.ball.x, r.ball.y, r.hole.x, r.hole.y)
        end
        if r and r.ball and st.valid then
            bd = distYards(st, st.px, st.py, r.ball.x, r.ball.y)
        end
        status:SetText(("До лунки: %s   До мяча: %s   Ударов: %d"):format(
            hd and ("%.1f ярд"):format(hd) or "—",
            bd and ("%.1f ярд"):format(bd) or "—",
            r and (r.strokes or 0) or 0))
        if st.valid then
            local zn = (r and r.name) or (GetRealZoneText() or GetZoneText()) or "?"
            local stateTxt
            if not r or not r.hole then
                stateTxt = "нет лунки — сгенерируй «Лунку»"
            elseif not r.ball then
                stateTxt = "нет мяча — поставь «Мяч здесь»"
            elseif r.golfActive then
                stateTxt = "гольф идёт — ударь по мячу"
            elseif r.golfDone then
                stateTxt = ("в лузе! ударов: %d"):format(r.strokes or 0)
            else
                stateTxt = "настройка — нажми «Начать»"
            end
            zoneFS:SetText(("Зона: %s   (%s)"):format(zn, stateTxt))
        else
            zoneFS:SetText("Зона: ?   (нет координат — инстанс/транспорт)")
        end
        if not r or not r.hole then
            out[1] = "Лунка: «Лунка: рандом» или «Лунка здесь» (/sr3 holehere)"
        elseif not r.ball then
            out[1] = "Поставь мяч: «Поставить мяч здесь» или /sr3 golfball"
        elseif r.golfDone then
            out[1] = ("В лузе! Ударов: %d. /sr3 reset — новый заход"):format(r.strokes or 0)
        elseif r.golfActive then
            if SR.swing and SR.swing.active then
                out[1] = "Жми «Удар» ещё раз и подгадай силу!"
            else
                out[1] = "Подойди к мячу и жми «Удар»: 1-е — шкала силы, 2-е — удар."
            end
            local ang = tonumber(SR.cfg.golfAngle) or 45
            if ang < 5 then ang = 5 elseif ang > 85 then ang = 85 end
            local maxR = (SR.cfg.golfShotMax or 100) * math.sin(math.rad(2 * ang))
            out[2] = ("Угол %d°: макс. дальность %.0f ярд. Ползунки «Лунка X/Y» двигают лунку."):format(ang, maxR)
        else
            out[1] = "Нажми «Начать», затем подойди к мячу и ударь его в лунку."
        end
    else
        status:SetText(("Монеты: %d / %d   Очки: %d"):format(n, total, n))
        if st.valid then
            local zn = (r and r.name) or (GetRealZoneText() or GetZoneText()) or "?"
            local stateTxt
            if not r or total == 0 then
                stateTxt = "нет раунда"
            elseif r.active then
                stateTxt = ("игра идёт, осталось %d"):format(#r.coins)
            elseif #r.coins == 0 and n > 0 then
                stateTxt = "раунд пройден"
            elseif #r.coins == 0 then
                stateTxt = "монет нет"
            else
                stateTxt = ("настройка — нажми «Начать», монет %d"):format(#r.coins)
            end
            zoneFS:SetText(("Зона: %s   (%s)"):format(zn, stateTxt))
        else
            zoneFS:SetText("Зона: ?   (нет координат — инстанс/транспорт)")
        end
        if n == 0 then
            if total > 0 then
                out[1] = "Пока пусто — иди к монетам!"
            else
                out[1] = "Поставь /sr3 place или /sr3 spawn, затем «Начать»"
            end
        else
            local first = math.max(1, n - 5)
            for i = first, n do
                local c = r.collected[i]
                out[#out + 1] = ("%d.  %.3f, %.3f   %s"):format(i, c.x, c.y, c.t or "")
            end
        end
    end
    list:SetText(table.concat(out, "\n"))
    syncSliders()
    updateToolButtons()
end

function SR:OnHUDShown()
    self:UpdatePosition(true)
    self:NotifyChange()
end

--[[============================================================================
    RenderFrame() — главный кадр 2.5D-рендера (вызывается updateRate Гц).
    Порядок работы:
      1) если HUD скрыт или координаты невалидны — всё спрятать и выйти;
      2) бой: UnitAffectingCombat("player") скрывает стекло/оправу/сцену/
         метки (combatHidden), после боя возвращает;
      3) геометрия линзы (getGlassLayout) и фон: выбирается surface_*.tga,
         alpha = density (плотный фон) или density*0.28 (режим стекла);
      4) интерполяция позиции игрока между тиками (psx/psy → sxR/syR) и
         расчёт перспективы: F, eye, fwd/rgt для взгляда;
      5) руны на земле (drawGroundRune) — проекция, Лерп, обрезка линзой;
      6) плоскость: сетка (lines/synthwave/hex/diamond) + трава;
      7) метки игрока: стены (перспективные полосы), горы, деревья;
      8) объекты режимов: монеты, камень/цель, мяч/флаг/шкала силы;
      9) скрытие лишних текстур пулов и сохранение счётчиков.
    Вся сцена ограничена формой линзы inLens/clipLens, а её центр смещается
    на viewX/viewY — поэтому очки можно двигать и растягивать без пересчёта
    формул проекции (меняется только F от ширины линзы).
============================================================================]]
function SR:RenderFrame()
    if not hud:IsShown() then
        hideScenePools(self)
        hideObstaclePool(self)
        if self.runeShown and self.runeShown > 0 then
            for i = 1, self.runeShown do
                if runes[i]:IsShown() then runes[i]:Hide() end
            end
            self.runeShown = 0
        end
        self.lastRenderTime = nil
        return
    end
    local inCombat = false
    if UnitAffectingCombat then
        local okc = UnitAffectingCombat("player")
        inCombat = okc and true or false
    end
    if inCombat then
        if not self.combatHidden then
            self.combatHidden = true
            editDrag.active = false
            glassBgFrame:Hide()
            glassRimFrame:Hide()
            scene:Hide()
            glassEditFrame:Hide()
            hideScenePools(self)
            hideObstaclePool(self)
        end
    elseif self.combatHidden then
        self.combatHidden = false
        glassBgFrame:Show()
        glassRimFrame:Show()
        scene:Show()
        if glassEditMode then glassEditFrame:Show() end
    end
    local sceneActive = not self.combatHidden
    local st = self.state
    local cfg = self.cfg
    local uiW, uiH = UIParent:GetWidth(), UIParent:GetHeight()
    local facing = GetPlayerFacing()
    if uiW and uiH and uiW > 0 and uiH > 0 then layoutGoggles(uiW, uiH) end
    if not st.valid or not facing or not uiW or not uiH or uiW <= 0 or uiH <= 0 then
        stoneTex:Hide()
        targetTex:Hide()
        ballTex:Hide()
        flagPoint:Hide()
        flagDist:Hide()
        swingBar:Hide()
        for i = 1, #coins do
            if coins[i]:IsShown() then coins[i]:Hide() end
        end
        hideScenePools(self)
        hideObstaclePool(self)
        if self.runeShown and self.runeShown > 0 then
            for i = 1, self.runeShown do
                if runes[i]:IsShown() then runes[i]:Hide() end
            end
            self.runeShown = 0
        end
        self.lastRenderTime = nil
        return
    end

    -- goggle lens geometry from user-resizable config; projection is fitted to the lens width
    local viewX, viewY, glassW, glassH = getGlassLayout(uiW, uiH)
    local surf = cfg.surface or "grass"
    if not SURFACE_TEX[surf] then surf = "grass" end
    if self.lastGlassSurface ~= surf then
        self.lastGlassSurface = surf
        glassBgTex:SetTexture(SURFACE_TEX[surf])
    end
    local transp = tonumber(cfg.glassTransparency) or 0
    if transp < 0 then transp = 0 elseif transp > 100 then transp = 100 end
    local density = 1 - transp / 100
    local bgAlpha
    if (tonumber(cfg.greenBg) or 0) ~= 0 then
        bgAlpha = density
    else
        bgAlpha = density * GLASS_ALPHA_SCALE
    end
    glassBgTex:SetAlpha(bgAlpha)
    local F = (glassW * 0.5) / math.tan(math.rad(cfg.fov) * 0.5)
    if F <= 0 then F = glassW * 0.5 end
    local eye = cfg.eye
    local heading = -facing
    local fE, fN = math.sin(heading), math.cos(heading)
    local rE, rN = fN, -fE

    -- one-way invisible wall at the player coordinates
    local wallMin = math.max(cfg.wallDist or 0, WALL_EPS)
    local showDist = math.max(cfg.showDist or 8, cfg.pickup + 0.1)
    -- all game rendering is restricted to the goggle lens area
    local lensW, lensH = glassW * LENS_RX, glassH * LENS_RY
    local halfW, halfH = lensW, lensH
    local function inLens(sx, sy)
        local nx, ny = sx / lensW, sy / lensH
        return math.abs(nx) ^ LENS_POW + math.abs(ny) ^ LENS_POW <= 1
    end
    local mode = cfg.mode or "coins"

    -- interpolate player position between position ticks for smooth 60 fps motion
    local sxR, syR = st.sx, st.sy
    if st.posTime and st.posDt and st.posDt > 0 and st.psx then
        local a = (GetTime() - st.posTime) / st.posDt
        if a < 0 then a = 0 elseif a > 1 then a = 1 end
        sxR = st.psx + (st.sx - st.psx) * a
        syR = st.psy + (st.sy - st.psy) * a
    end

    stoneTex:Hide()
    targetTex:Hide()
    ballTex:Hide()
    flagPoint:Hide()
    flagDist:Hide()

    --[[ 2.5D-руны на земле.
         drawGroundRune(wx,wy,maxRange,worldSize, cr,cg,cb, hot, key, alphaMul):
           * переводит map-координаты в локальные ярды (a — вправо, b — вперёд);
           * отсекает по дистанции maxRange и задней полусфере fwd>wallMin;
           * проецирует центр на землю: sx=F*rgt/fwd, sy=-F*eye/fwd;
           * размер = F*worldSize/fwd, сплющивание по вертикали runeSquash;
           * альфа = затухание у maxRange * runeAlpha * alphaMul;
           * обрезает по линзе inLens и по нижней кромке линзы (maxTh);
           * Лерп: ключ key (таблица объекта) позволяет отличить ту же руну от
             другой; при смене ключа значения мгновенно «прыгают» к цели.     --]]
    local dtFrame = 0
    local nowT = GetTime()
    if self.lastRenderTime then
        dtFrame = nowT - self.lastRenderTime
        if dtFrame < 0 then dtFrame = 0 elseif dtFrame > 0.1 then dtFrame = 0.1 end
    end
    self.lastRenderTime = nowT

    local runeCount = 0
    local prevRuneCount = self.runeShown or 0
    local runeLerp = tonumber(cfg.runeLerp) or 18
    local runeSizeCfg = tonumber(cfg.runeSize) or 1.6
    local runeSquash = tonumber(cfg.runeSquash) or 0.45
    if runeSquash < 0.05 then runeSquash = 0.05 elseif runeSquash > 1 then runeSquash = 1 end
    local runeAlphaCfg = tonumber(cfg.runeAlpha) or 0.85
    if runeAlphaCfg < 0 then runeAlphaCfg = 0 elseif runeAlphaCfg > 1 then runeAlphaCfg = 1 end

    local function drawGroundRune(wx, wy, maxRange, worldSize, cr, cg, cb, hot, key, alphaMul)
        if (cfg.groundRunes or 0) == 0 then return end
        if not wx or not wy then return end
        local px, py = sxR, syR
        local dE = (wx - px) * st.width
        local dN = -((wy - py) * st.height)
        local dist = math.sqrt(dE * dE + dN * dN)
        if dist > maxRange then return end
        local fwd = dE * fE + dN * fN
        if fwd <= wallMin then return end
        local rgt = dE * rE + dN * rN
        local sx = F * rgt / fwd
        local sy = F * (0 - eye) / fwd
        local size = F * (worldSize or runeSizeCfg) / fwd
        if size > lensW * 2.0 then size = lensW * 2.0 end
        if size < 6 then size = 6 end
        local tw = size
        local th = size * runeSquash
        local alpha = (maxRange - dist) / SHOW_FADE
        if alpha > 1 then alpha = 1 elseif alpha < 0 then alpha = 0 end
        alpha = alpha * runeAlphaCfg
        if alphaMul then alpha = alpha * alphaMul end
        if alpha <= 0.01 then return end
        if not inLens(sx, sy) then return end
        local maxTh = (lensH + sy) * 2
        if maxTh < 12 then return end
        local maxTw = maxTh / runeSquash
        if tw > maxTw then
            local k = maxTw / tw
            tw = tw * k
            th = th * k
        end
        if runeCount >= MAX_RUNES then return end
        runeCount = runeCount + 1
        local t = runes[runeCount]
        if runeLerp > 0 and key and t.runeKey == key and t.runeX then
            local k = dtFrame * runeLerp
            if k > 1 then k = 1 end
            t.runeX = t.runeX + (sx - t.runeX) * k
            t.runeY = t.runeY + (sy - t.runeY) * k
            t.runeW = t.runeW + (tw - t.runeW) * k
            t.runeH = t.runeH + (th - t.runeH) * k
        else
            t.runeX, t.runeY, t.runeW, t.runeH = sx, sy, tw, th
        end
        t.runeKey = key
        if hot then
            t:SetVertexColor(0.10, 1.00, 0.25, alpha)
        else
            t:SetVertexColor(cr or 1.0, cg or 0.78, cb or 0.15, alpha)
        end
        t:ClearAllPoints()
        t:SetPoint("CENTER", hud, "CENTER", viewX + t.runeX, viewY + t.runeY)
        t:SetWidth(t.runeW)
        t:SetHeight(t.runeH)
        t:Show()
    end

    --[[ Плоскость мира внутри очков: динамическая сетка + трава.
         Сетка привязана к мировым ярдам (E — восток, N — север):
           * lines/synthwave: вертикальные/горизонтальные линии с шагом GRID_STEP;
           * diamond: линии U=(E+N)/√2 и V=(E-N)/√2 (ромбы 45°);
           * hex: pointy-top гексагоны R=6 ярд, уникальные рёбра дедуплицируются.
         Каждый отрезок проецируется концами на землю, обрезается ближней
         плоскостью и суперэллипсом линзы clipLens(), затем рисуется тонкой
         текстурой WHITE8X8 с поворотом SetRotation(atan2(dy,dx)).
         Трава: детерминированный хэш по мировым ячейкам (GRASS_CELL) —
         в каждой ячейке с вероятностью ~32% растёт кустик; позиция
         фиксирована в мире, поэтому трава «стоит» на месте при движении.    --]]
    do
        local prevGrid = self.gridShown or 0
        local gridCount = 0
        if sceneActive and (cfg.sceneGrid or 1) ~= 0 and st.width and st.height and st.width > 0 and st.height > 0 then
            local E0, S0 = sxR * st.width, syR * st.height
            local N0 = -S0
            local nearFwd = 0.6
            local gc = SURFACE_GRID[surf] or SURFACE_GRID.grass
            local style = cfg.gridStyle or "lines"
            if not GRID_STYLE_LABELS[style] then style = "lines" end

            -- clip a screen-space segment to the rounded lens shape (superellipse)
            local function clipLens(x1, y1, x2, y2)
                -- quick reject: segment bounding box outside lens box
                local minx, maxx = (x1 < x2) and x1 or x2, (x1 < x2) and x2 or x1
                local miny, maxy = (y1 < y2) and y1 or y2, (y1 < y2) and y2 or y1
                if maxx < -lensW or minx > lensW or maxy < -lensH or miny > lensH then return nil end
                local dx, dy = x2 - x1, y2 - y1
                local function g(t)
                    local nx = (x1 + dx * t) / lensW
                    local ny = (y1 + dy * t) / lensH
                    local nx2, ny2 = nx * nx, ny * ny
                    return nx2 * nx2 + ny2 * ny2
                end
                local g0, g1 = g(0), g(1)
                if g0 <= 1 and g1 <= 1 then return x1, y1, x2, y2 end
                local lo, hi = 0, 1
                for _ = 1, 14 do
                    local m1 = lo + (hi - lo) / 3
                    local m2 = hi - (hi - lo) / 3
                    if g(m1) < g(m2) then hi = m2 else lo = m1 end
                end
                local tm = (lo + hi) * 0.5
                if g(tm) > 1 then return nil end
                local t0
                if g0 <= 1 then
                    t0 = 0
                else
                    local a, b = 0, tm
                    for _ = 1, 14 do
                        local m = (a + b) * 0.5
                        if g(m) <= 1 then b = m else a = m end
                    end
                    t0 = (a + b) * 0.5
                end
                local t1
                if g1 <= 1 then
                    t1 = 1
                else
                    local a, b = tm, 1
                    for _ = 1, 14 do
                        local m = (a + b) * 0.5
                        if g(m) <= 1 then a = m else b = m end
                    end
                    t1 = (a + b) * 0.5
                end
                if t1 - t0 < 0.002 then return nil end
                return x1 + dx * t0, y1 + dy * t0, x1 + dx * t1, y1 + dy * t1
            end

            local function emitGridTexture(cx1, cy1, cx2, cy2, thickness, col, alpha)
                local dx, dy = cx2 - cx1, cy2 - cy1
                local len = math.sqrt(dx * dx + dy * dy)
                if len < 2 then return end
                if gridCount >= MAX_GRID then return end
                gridCount = gridCount + 1
                local t = gridLines[gridCount]
                t:SetWidth(len)
                t:SetHeight(thickness)
                t:ClearAllPoints()
                t:SetPoint("CENTER", scene, "CENTER", viewX + (cx1 + cx2) * 0.5, viewY + (cy1 + cy2) * 0.5)
                t:SetRotation(math.atan2(dy, dx))
                t:SetVertexColor(col[1], col[2], col[3], alpha)
                t:Show()
            end

            local function addGridLine(a1, b1, a2, b2, major, col, thickness, alpha, glow)
                local f1 = a1 * fE + b1 * fN
                local f2 = a2 * fE + b2 * fN
                if f1 <= nearFwd and f2 <= nearFwd then return end
                if f1 <= nearFwd then
                    local t = (nearFwd - f1) / (f2 - f1)
                    a1 = a1 + (a2 - a1) * t
                    b1 = b1 + (b2 - b1) * t
                    f1 = nearFwd
                elseif f2 <= nearFwd then
                    local t = (nearFwd - f2) / (f1 - f2)
                    a2 = a2 + (a1 - a2) * t
                    b2 = b2 + (b1 - b2) * t
                    f2 = nearFwd
                end
                if f1 <= 0 or f2 <= 0 then return end
                local rgt1 = a1 * rE + b1 * rN
                local rgt2 = a2 * rE + b2 * rN
                local x1, y1 = F * rgt1 / f1, -F * eye / f1
                local x2, y2 = F * rgt2 / f2, -F * eye / f2
                local cx1, cy1, cx2, cy2 = clipLens(x1, y1, x2, y2)
                if not cx1 then return end
                if glow then
                    emitGridTexture(cx1, cy1, cx2, cy2, thickness + 3.5, col, alpha * 0.28)
                end
                emitGridTexture(cx1, cy1, cx2, cy2, thickness, col, alpha)
            end

            local function styledLine(major)
                if style == "synthwave" then
                    if major then
                        return GRID_SYNTH_MAJOR, 2.4, 0.55, true
                    end
                    return GRID_SYNTH_MINOR, 1.4, 0.36, true
                end
                return gc, major and 2.0 or 1.2, major and 0.30 or 0.16, false
            end

            if style == "hex" then
                -- pointy-top hexagonal tiling on the ground plane
                local R = 6.0
                local sqrt3 = 1.7320508
                local range = 27.0
                local rMin = math.floor((N0 - range) / (1.5 * R)) - 2
                local rMax = math.ceil((N0 + range) / (1.5 * R)) + 2
                local qSpan = (range + R) / (sqrt3 * R) + 2
                local seen = {}
                for rr = rMin, rMax do
                    local qCenter = E0 / (sqrt3 * R) - rr * 0.5
                    for qq = math.floor(qCenter - qSpan), math.ceil(qCenter + qSpan) do
                        local hx = sqrt3 * R * (qq + rr * 0.5)
                        local hy = 1.5 * R * rr
                        local de, dn = hx - E0, hy - N0
                        if de * de + dn * dn <= (range + R * 0.75) * (range + R * 0.75) then
                            local verts = {}
                            for i = 0, 5 do
                                local ang = math.rad(60 * i + 30)
                                verts[i + 1] = { hx + R * math.cos(ang), hy + R * math.sin(ang) }
                            end
                            for i = 1, 6 do
                                local v1, v2 = verts[i], verts[(i % 6) + 1]
                                local x1, y1, x2, y2 = v1[1], v1[2], v2[1], v2[2]
                                if x1 > x2 or (x1 == x2 and y1 > y2) then
                                    x1, y1, x2, y2 = x2, y2, x1, y1
                                end
                                local key = string.format("%.1f:%.1f:%.1f:%.1f", x1, y1, x2, y2)
                                if not seen[key] then
                                    seen[key] = true
                                    addGridLine(x1 - E0, y1 - N0, x2 - E0, y2 - N0, false, GRID_STYLE_HEX_COLOR, 1.35, 0.30, false)
                                end
                            end
                        end
                    end
                end
            elseif style == "diamond" then
                -- two diagonal line families rotated 45 degrees in world space
                local c = math.sqrt(0.5)
                local U0 = (E0 + N0) * c
                local V0 = (E0 - N0) * c
                local stepD = GRID_STEP * 1.25
                local ur = GRID_RADIUS
                for k = math.floor((U0 - ur) / stepD), math.ceil((U0 + ur) / stepD) do
                    local u = k * stepD
                    local va, vb = V0 - ur, V0 + ur
                    local e1, n1 = (u + va) * c, (u - va) * c
                    local e2, n2 = (u + vb) * c, (u - vb) * c
                    addGridLine(e1 - E0, n1 - N0, e2 - E0, n2 - N0, false, GRID_STYLE_DIAMOND_COLOR, 1.3, 0.28, false)
                end
                for k = math.floor((V0 - ur) / stepD), math.ceil((V0 + ur) / stepD) do
                    local v = k * stepD
                    local ua, ub = U0 - ur, U0 + ur
                    local e1, n1 = (ua + v) * c, (ua - v) * c
                    local e2, n2 = (ub + v) * c, (ub - v) * c
                    addGridLine(e1 - E0, n1 - N0, e2 - E0, n2 - N0, false, GRID_STYLE_DIAMOND_COLOR, 1.3, 0.28, false)
                end
            else
                -- classic lines / synthwave
                local kMinE = math.floor((E0 - GRID_RADIUS) / GRID_STEP)
                local kMaxE = math.ceil((E0 + GRID_RADIUS) / GRID_STEP)
                for k = kMinE, kMaxE do
                    local a = k * GRID_STEP - E0
                    local col, thick, alpha, glow = styledLine((k % 5) == 0)
                    addGridLine(a, -GRID_RADIUS, a, GRID_RADIUS, (k % 5) == 0, col, thick, alpha, glow)
                end
                local kMinN = math.floor((N0 - GRID_RADIUS) / GRID_STEP)
                local kMaxN = math.ceil((N0 + GRID_RADIUS) / GRID_STEP)
                for k = kMinN, kMaxN do
                    local b = k * GRID_STEP - N0
                    local col, thick, alpha, glow = styledLine((k % 5) == 0)
                    addGridLine(-GRID_RADIUS, b, GRID_RADIUS, b, (k % 5) == 0, col, thick, alpha, glow)
                end
            end
        end
        for i = gridCount + 1, prevGrid do
            if gridLines[i]:IsShown() then gridLines[i]:Hide() end
        end
        self.gridShown = gridCount

        local prevGrass = self.grassShown or 0
        local grassCount = 0
        if sceneActive and (cfg.sceneGrass or 1) ~= 0 and st.width and st.height and st.width > 0 and st.height > 0 then
            local E0, S0 = sxR * st.width, syR * st.height
            local N0 = -S0
            local gt = SURFACE_GRASS[surf] or SURFACE_GRASS.grass
            local function hash(ix, iy, salt)
                local v = math.sin(ix * 12.9898 + iy * 78.233 + salt * 37.719) * 43758.5453
                return v - math.floor(v)
            end
            local ix0 = math.floor((E0 - GRASS_RADIUS) / GRASS_CELL)
            local ix1 = math.floor((E0 + GRASS_RADIUS) / GRASS_CELL)
            local iy0 = math.floor((N0 - GRASS_RADIUS) / GRASS_CELL)
            local iy1 = math.floor((N0 + GRASS_RADIUS) / GRASS_CELL)
            for ix = ix0, ix1 do
                for iy = iy0, iy1 do
                    if hash(ix, iy, 1) < 0.32 then
                        local E = (ix + 0.12 + 0.76 * hash(ix, iy, 2)) * GRASS_CELL
                        local N = (iy + 0.12 + 0.76 * hash(ix, iy, 3)) * GRASS_CELL
                        local a, b = E - E0, N - N0
                        local dist2 = a * a + b * b
                        if dist2 > 2.0 and dist2 <= GRASS_RADIUS * GRASS_RADIUS then
                            local fwd = a * fE + b * fN
                            if fwd > 0.7 then
                                local rgt = a * rE + b * rN
                                local sx = F * rgt / fwd
                                local syGround = -F * eye / fwd
                                local dist = math.sqrt(dist2)
                                local hgt = 0.38 + 0.55 * hash(ix, iy, 4)
                                local size = F * hgt / fwd
                                if size < 3 then size = 3 end
                                if size > uiH * 0.35 then size = uiH * 0.35 end
                                local sy = syGround + size * 0.5
                                if inLens(sx, sy) then
                                    local fade = (GRASS_RADIUS - dist) / 5
                                    if fade > 1 then fade = 1 elseif fade < 0 then fade = 0 end
                                    if fade > 0.03 and grassCount < MAX_GRASS then
                                        grassCount = grassCount + 1
                                        local t = grassPool[grassCount]
                                        local shade = 0.72 + 0.38 * hash(ix, iy, 5)
                                        t:SetWidth(size * (0.72 + 0.38 * hash(ix, iy, 6)))
                                        t:SetHeight(size)
                                        t:ClearAllPoints()
                                        t:SetPoint("CENTER", scene, "CENTER", viewX + sx, viewY + sy)
                                        t:SetVertexColor(gt[1] * shade, gt[2] * shade, gt[3] * shade, fade * 0.9)
                                        t:Show()
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
        for i = grassCount + 1, prevGrass do
            if grassPool[i]:IsShown() then grassPool[i]:Hide() end
        end
        self.grassShown = grassCount
    end

    -- coins: upright billboards floating in the air; hidden unless the round is active
    local cused = 0
    local r = self.db.zones[st.key]

    --[[ Размеченные на карте препятствия в очках.
         Формат r.obstacles:
           * отрезок {kind="wall"|"mountain", x,y, x2,y2};
           * точка   {kind="tree"|"wall"|"mountain", x,y} (деревья и старые метки).
         Стена (addWallFace): проекция плоской вертикальной стенки:
           - отрезок обрезается по ближней плоскости fwd>=nearWall;
           - делится на секции WALL_SECTION_LEN=5 ярд (≈4:2 под текстуру 256x128);
           - для секции проецируются 4 угла: низ/верх на левом и правом конце
             (высота H=2.4 ярд: syTop=F*(H-eye)/fwd, syGround=-F*eye/fwd);
           - верх/низ — прямые линии в перспективе, поэтому по X они
             интерполируются линейно; секция режется на strips (до 18) по
             крутизне наклона, каждая полоса — прямоугольник с SetTexCoord
             (u0..u1 по длине, v0..v1 с обрезкой по вертикальным границам линзы).
             Это даёт сплошную наклонную стену без «лесенки» из биллбордов.
         Горы: цепочка перекрывающихся биллбордов mountain.tga с вариацией
         высоты (0.86..1.18) вдоль отрезка.
         Деревья: биллборд tree.tga; высота = 6.5 * (treeSize/100) *
         (treeTall/100), ширина = 6.5 * (treeSize/100) — «вверх» тянет только
         высоту. Все биллборды масштабируются по глубине и проверяются на
         полное попадание внутрь области линзы (чтобы не вылезать за оправу). --]]
    local prevObs = self.obsShown or 0
    local obsCount = 0
    if sceneActive and r and r.obstacles and #r.obstacles > 0 and st.width and st.height and st.width > 0 and st.height > 0 then
        local obsRange = math.max(tonumber(cfg.obstacleDist) or 200, showDist)
        local treeScale = (tonumber(cfg.treeSize) or 100) / 100
        local treeTall = (tonumber(cfg.treeTall) or 100) / 100
        local list = {}
        local function clamp01(v)
            if v < 0 then return 0 elseif v > 1 then return 1 end
            return v
        end
        local function addPoint(kind, wx, wy, worldH, worldW)
            if worldH <= 0 or worldW <= 0 then return end
            local dE = (wx - sxR) * st.width
            local dN = -((wy - syR) * st.height)
            local dist = math.sqrt(dE * dE + dN * dN)
            if dist <= obsRange then
                local fwd = dE * fE + dN * fN
                if fwd > wallMin then
                    list[#list + 1] = { kind = kind, dE = dE, dN = dN, dist = dist, fwd = fwd, worldH = worldH, worldW = worldW }
                end
            end
        end
        -- Wall segments are projected as true perspective wall faces (not camera-facing billboards):
        -- the segment is clipped to the near plane, split into world-sized sections, and each section
        -- is drawn as vertical textured strips following the slanted top/bottom screen edges.
        local function addWallFace(o)
            local w, h = st.width, st.height
            local H = OBSTACLE_H.wall or 2.4
            local a1 = (o.x - sxR) * w
            local b1 = -((o.y - syR) * h)
            local a2 = (o.x2 - sxR) * w
            local b2 = -((o.y2 - syR) * h)
            local nearWall = math.max(wallMin + 0.05, 0.6)
            local f1 = a1 * fE + b1 * fN
            local f2 = a2 * fE + b2 * fN
            if f1 <= nearWall and f2 <= nearWall then return end
            if f1 <= nearWall then
                local t = (nearWall - f1) / (f2 - f1)
                a1 = a1 + (a2 - a1) * t
                b1 = b1 + (b2 - b1) * t
                f1 = nearWall
            elseif f2 <= nearWall then
                local t = (nearWall - f2) / (f1 - f2)
                a2 = a2 + (a1 - a2) * t
                b2 = b2 + (b1 - b2) * t
                f2 = nearWall
            end
            if f1 <= 0 or f2 <= 0 then return end
            local segLen = math.sqrt((a2 - a1) * (a2 - a1) + (b2 - b1) * (b2 - b1))
            if segLen < 0.4 then return end
            local sections = math.max(1, math.ceil(segLen / WALL_SECTION_LEN))
            local padX, padY = lensW - 6, lensH - 6
            local function projectPiece(a, b)
                local fwd = a * fE + b * fN
                if fwd <= nearWall * 0.9 then return nil end
                local rgt = a * rE + b * rN
                return F * rgt / fwd, -F * eye / fwd, F * (H - eye) / fwd, fwd, rgt
            end
            for s = 0, sections - 1 do
                local t0, t1 = s / sections, (s + 1) / sections
                local aa1, bb1 = a1 + (a2 - a1) * t0, b1 + (b2 - b1) * t0
                local aa2, bb2 = a1 + (a2 - a1) * t1, b1 + (b2 - b1) * t1
                local x1, yg1, yt1, fw1, rg1 = projectPiece(aa1, bb1)
                local x2, yg2, yt2, fw2, rg2 = projectPiece(aa2, bb2)
                if x1 and x2 and x1 ~= x2 then
                    local xL, yTL, yBL, xR, yTR, yBR = x1, yt1, yg1, x2, yt2, yg2
                    if x1 > x2 then
                        xL, yTL, yBL, xR, yTR, yBR = x2, yt2, yg2, x1, yt1, yg1
                    end
                    local xmin, xmax = math.max(xL, -padX), math.min(xR, padX)
                    local wspan = xR - xL
                    if xmax - xmin >= 1 and wspan > 0.5 then
                        local slope = math.max(math.abs(yTL - yTR), math.abs(yBL - yBR))
                        local strips = math.max(1, math.min(18, math.ceil(slope / 2.5)))
                        for j = 0, strips - 1 do
                            local sx0 = xmin + (xmax - xmin) * (j / strips)
                            local sx1 = xmin + (xmax - xmin) * ((j + 1) / strips)
                            local sxm = (sx0 + sx1) * 0.5
                            local k = (sxm - xL) / wspan
                            local yTop = yTL + (yTR - yTL) * k
                            local yBot = yBL + (yBR - yBL) * k
                            local yTopC = math.min(yTop, padY)
                            local yBotC = math.max(yBot, -padY)
                            local fullH = yTop - yBot
                            if yTopC - yBotC >= 1.5 and fullH > 0.5 then
                                local ymid = (yTopC + yBotC) * 0.5
                                if inLens(sxm, ymid) then
                                    local v0 = clamp01((yTop - yTopC) / fullH)
                                    local v1 = clamp01((yTop - yBotC) / fullH)
                                    if v1 - v0 > 0.005 then
                                        local fwC = (fw1 + fw2) * 0.5
                                        local rgC = (rg1 + rg2) * 0.5
                                        local dist = math.sqrt(fwC * fwC + rgC * rgC)
                                        if dist <= obsRange then
                                            list[#list + 1] = {
                                                screen = true, texture = WALL_FACE_TEX,
                                                sx = sxm, sy = ymid,
                                                w = math.max(1, sx1 - sx0), h = yTopC - yBotC,
                                                u0 = clamp01((sx0 - xL) / wspan), u1 = clamp01((sx1 - xL) / wspan),
                                                v0 = v0, v1 = v1, dist = dist,
                                            }
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
        for i = 1, #r.obstacles do
            local o = r.obstacles[i]
            local kind = o.kind
            if OBSTACLE_TEX[kind] then
                if o.x2 and o.y2 and kind == "wall" then
                    addWallFace(o)
                elseif o.x2 and o.y2 and kind == "mountain" then
                    -- mountain ridge: overlapping mountain billboards sampled along the segment
                    local w, h = st.width, st.height
                    local fullDE = (o.x2 - o.x) * w
                    local fullDN = -((o.y2 - o.y) * h)
                    local lenYd = math.sqrt(fullDE * fullDE + fullDN * fullDN)
                    if lenYd >= 0.5 then
                        local baseH = OBSTACLE_H.mountain or 12
                        local baseW = baseH * (OBSTACLE_ASPECT.mountain or 1.9)
                        local spacing = baseH * 0.85
                        if spacing < 1 then spacing = 1 end
                        local n = math.ceil(lenYd / spacing) + 1
                        if n > 80 then n = 80 end
                        if n < 2 then n = 2 end
                        for j = 0, n - 1 do
                            local t = j / (n - 1)
                            local wx = o.x + (o.x2 - o.x) * t
                            local wy = o.y + (o.y2 - o.y) * t
                            local hsh = math.sin(((o.id or 0) * 13.1 + j * 7.7) * 12.9898) * 43758.5453
                            hsh = hsh - math.floor(hsh)
                            local factor = 0.86 + 0.32 * hsh
                            addPoint(kind, wx, wy, baseH * factor, baseW * factor)
                        end
                    end
                elseif kind == "tree" then
                    local baseH = OBSTACLE_H.tree or 6.5
                    local hh = baseH * treeScale * treeTall
                    local ww = baseH * treeScale * (OBSTACLE_ASPECT.tree or 1)
                    addPoint(kind, o.x, o.y, hh, ww)
                else
                    local hh = OBSTACLE_H[kind] or 2.4
                    local ww = hh * (OBSTACLE_ASPECT[kind] or 1)
                    addPoint(kind, o.x, o.y, hh, ww)
                end
            end
        end
        if #list > MAX_OBS then
            table.sort(list, function(a, b) return a.dist < b.dist end)
            for k = #list, MAX_OBS + 1, -1 do list[k] = nil end
        end
        if #list > 1 then
            table.sort(list, function(a, b) return a.dist > b.dist end)
        end
        for i = 1, #list do
            if obsCount >= MAX_OBS then break end
            local it = list[i]
            if it.screen then
                -- pre-projected wall strip (true perspective wall face)
                local alpha = (obsRange - it.dist) / SHOW_FADE
                if alpha > 1 then alpha = 1 elseif alpha < 0 then alpha = 0 end
                if alpha > 0.02 then
                    obsCount = obsCount + 1
                    local t = obstaclePool[obsCount]
                    t:SetTexture(it.texture)
                    t:SetTexCoord(it.u0, it.u1, it.v0, it.v1)
                    t:SetWidth(it.w)
                    t:SetHeight(it.h)
                    t:SetVertexColor(1, 1, 1, alpha)
                    t:ClearAllPoints()
                    t:SetPoint("CENTER", hud, "CENTER", viewX + it.sx, viewY + it.sy)
                    t:Show()
                end
            else
                local rgt = it.dE * rE + it.dN * rN
                local sx = F * rgt / it.fwd
                local groundY = -F * eye / it.fwd
                local hpx = F * it.worldH / it.fwd
                local wpx = F * it.worldW / it.fwd
                if hpx > lensH * 1.9 then
                    local k = (lensH * 1.9) / hpx
                    hpx, wpx = hpx * k, wpx * k
                end
                if wpx > lensW * 1.9 then
                    local k = (lensW * 1.9) / wpx
                    hpx, wpx = hpx * k, wpx * k
                end
                if hpx >= 4 and wpx >= 2 then
                    local sy = groundY + hpx * 0.5
                    local halfHpx, halfWpx = hpx * 0.5, wpx * 0.5
                    -- keep the whole sprite inside the lens content area (no clipping API in 3.3.5)
                    local fits = inLens(sx, sy)
                        and (sx - halfWpx) >= -lensW and (sx + halfWpx) <= lensW
                        and (sy - halfHpx) >= -lensH and (sy + halfHpx) <= lensH
                    if fits then
                        local alpha = (obsRange - it.dist) / SHOW_FADE
                        if alpha > 1 then alpha = 1 elseif alpha < 0 then alpha = 0 end
                        if alpha > 0.02 then
                            obsCount = obsCount + 1
                            local t = obstaclePool[obsCount]
                            t:SetTexture(OBSTACLE_TEX[it.kind])
                            t:SetTexCoord(0, 1, 0, 1)
                            t:SetWidth(wpx)
                            t:SetHeight(hpx)
                            t:SetVertexColor(1, 1, 1, alpha)
                            t:ClearAllPoints()
                            t:SetPoint("CENTER", hud, "CENTER", viewX + sx, viewY + sy)
                            t:Show()
                        end
                    end
                end
            end
        end
    end
    for i = obsCount + 1, prevObs do
        if obstaclePool[i]:IsShown() then obstaclePool[i]:Hide() end
    end
    self.obsShown = obsCount

    --[[ Монеты: биллборды UI-GoldIcon, слегка «дышат» (пульсация размера 6%).
         Видны только при активном раунде и в пределах showDist (до 500 ярд).
         Позиция sy=F*(coinHeight-eye)/fwd — монета парит над землёй на
         высоте coinHeight ярд. Под каждой монетой рисуется руна на земле.   --]]
    if mode == "coins" and r and r.active and r.coins and #r.coins > 0 then
        local now = GetTime()
        local px, py = sxR, syR
        local w, h = st.width, st.height
        local coinSize, coinHeight = cfg.coinSize, cfg.coinHeight
        for i = 1, #r.coins do
            local coin = r.coins[i]
            local dE = (coin.x - px) * w
            local dN = -((coin.y - py) * h)
            local dist = math.sqrt(dE * dE + dN * dN)
            drawGroundRune(coin.x, coin.y, showDist, runeSizeCfg, 1.0, 0.78, 0.15, dist <= (cfg.pickup or 0), coin)
            if dist <= showDist then
                local fwd = dE * fE + dN * fN
                if fwd > wallMin then
                    local rgt = dE * rE + dN * rN
                    local sx = F * rgt / fwd
                    local sy = F * (coinHeight - eye) / fwd
                    local size = F * coinSize / fwd
                    size = size * (1 + 0.06 * math.sin(now * 5 + (coin.id or i)))
                    if size > lensW * 1.6 then size = lensW * 1.6 end
                    if size < 3 then size = 3 end
                    local alpha = (showDist - dist) / SHOW_FADE
                    if alpha > 1 then alpha = 1 elseif alpha < 0 then alpha = 0 end
                    if inLens(sx, sy) then
                        if cused < #coins then
                            cused = cused + 1
                            local t = coins[cused]
                            t:SetPoint("CENTER", hud, "CENTER", viewX + sx, viewY + sy)
                            t:SetWidth(size)
                            t:SetHeight(size)
                            t:SetAlpha(alpha)
                            t:Show()
                        end
                    end
                end
            end
        end
    end
    for i = cused + 1, #coins do
        if coins[i]:IsShown() then coins[i]:Hide() end
    end

    --[[ drawMarker(tex, wx,wy, maxRange, worldSize, pulse, heightYd) —
         общий биллборд-рендер для камня и цели (режим stones):
         проецирует центр на высоте heightYd (по умолчанию coinHeight),
         масштабирует по глубине (пульсация pulse для цели), плавно гасит
         альфу у границы maxRange и показывает текстуру только если центр
         попадает в линзу inLens(sx,sy).                                    --]]
    local function drawMarker(tex, wx, wy, maxRange, worldSize, pulse, heightYd)
        local px, py = sxR, syR
        local dE = (wx - px) * st.width
        local dN = -((wy - py) * st.height)
        local dist = math.sqrt(dE * dE + dN * dN)
        if dist > maxRange then return false end
        local fwd = dE * fE + dN * fN
        if fwd <= wallMin then return false end
        local rgt = dE * rE + dN * rN
        local sx = F * rgt / fwd
        local sy = F * ((heightYd or cfg.coinHeight) - eye) / fwd
        local size = F * worldSize / fwd
        if pulse then
            size = size * (1 + 0.05 * math.sin(GetTime() * 5 + pulse))
        end
        if size > lensW * 1.6 then size = lensW * 1.6 end
        if size < 3 then size = 3 end
        local alpha = (maxRange - dist) / SHOW_FADE
        if alpha > 1 then alpha = 1 elseif alpha < 0 then alpha = 0 end
        if inLens(sx, sy) then
            tex:SetPoint("CENTER", hud, "CENTER", viewX + sx, viewY + sy)
            tex:SetWidth(size)
            tex:SetHeight(size)
            tex:SetAlpha(alpha)
            tex:Show()
            return true
        end
        return false
    end

    if mode == "stones" and r then
        if r.stone and r.stoneActive then
            drawMarker(stoneTex, r.stone.x, r.stone.y, showDist, cfg.stoneSize or 1.8, nil)
            local sdx = (r.stone.x - sxR) * st.width
            local sdy = -((r.stone.y - syR) * st.height)
            local sdist = math.sqrt(sdx * sdx + sdy * sdy)
            drawGroundRune(r.stone.x, r.stone.y, showDist,
                math.max(runeSizeCfg, (cfg.stoneSize or 1.8) * 1.3),
                STONE_R, STONE_G, STONE_B, sdist <= (cfg.pushDist or 0), r.stone)
        end
        if r.target and (r.stone or r.stoneActive) then
            local tRange = math.max(cfg.targetDist or 25, showDist)
            drawMarker(targetTex, r.target.x, r.target.y, tRange, (cfg.coinSize or 0.9) * 1.2, 1.7)
            drawGroundRune(r.target.x, r.target.y, tRange,
                math.max(runeSizeCfg, (cfg.stoneGoalR or 2.5) * 2),
                TARGET_R, TARGET_G, TARGET_B, false, r.target)
        end
    end

    --[[ Гольф на экране:
         * Мяч (ball.tga): всегда виден, если он перед игроком; в пределах
           golfBallDist рисуется обычным размером F*0.8/fwd, дальше — маленькой
           точкой (минимум 8px, альфа 0.75), прижимается к краям линзы, чтобы
           его было видно почти всегда; высота мяча учитывает z (дуга полёта):
           bz = 0.5 + r.ball.z, sy = F*(bz-eye)/fwd.
         * Лунка: кольцо на земле (видимый диаметр holeRingSize, яркость 0.6),
           флажок flagPoint (всегда прижимается внутрь линзы) и подпись дистанции.
           Подсветка травы флажка ярко-зелёная, когда игрок в радиусе зачёта.
         * Шкала силы swingBar (под панелью): показывает силу 0..100%,
           текущий угол и прогнозируемую дальность R = R0*sin(2θ).            --]]
    if mode == "golf" and r then
        if r.ball then
            local ballRange = math.max(tonumber(cfg.golfBallDist) or 100, showDist)
            local ballSizeYd = cfg.golfBallSize or 0.8
            local bdx = (r.ball.x - sxR) * st.width
            local bdy = -((r.ball.y - syR) * st.height)
            local bdist = math.sqrt(bdx * bdx + bdy * bdy)
            local bfwd = bdx * fE + bdy * fN
            if bfwd > wallMin then
                local brgt = bdx * rE + bdy * rN
                local bsx = F * brgt / bfwd
                local bz = 0.5 + (r.ball.z or 0)
                local bsy = F * (bz - eye) / bfwd
                local bsize = F * ballSizeYd / bfwd
                if bsize < 8 then bsize = 8 end
                if bsize > lensH * 1.6 then bsize = lensH * 1.6 end
                local limX = halfW - bsize * 0.5 - 4
                if limX < 0 then limX = 0 end
                if bsx > limX then bsx = limX elseif bsx < -limX then bsx = -limX end
                local limTop = halfH - bsize * 0.5 - 4
                local limBottom = -halfH + bsize * 0.5 + 4
                if limTop < limBottom then limTop = limBottom end
                if bsy > limTop then bsy = limTop elseif bsy < limBottom then bsy = limBottom end
                local balpha = 1
                if bdist > ballRange then balpha = 0.75 end
                if inLens(bsx, bsy) then
                    ballTex:SetPoint("CENTER", hud, "CENTER", viewX + bsx, viewY + bsy)
                    ballTex:SetWidth(bsize)
                    ballTex:SetHeight(bsize)
                    ballTex:SetAlpha(balpha)
                    ballTex:Show()
                end
            end
            drawGroundRune(r.ball.x, r.ball.y, ballRange, runeSizeCfg,
                1.0, 1.0, 1.0, bdist <= (cfg.golfHitDist or 5), r.ball)
        end
        if r.hole then
            local holeR = tonumber(cfg.golfHoleR) or 20
            if holeR < 20 then holeR = 20 end
            local holeRange = math.max(tonumber(cfg.golfBallDist) or 100, showDist)
            local holeRing = tonumber(cfg.holeRingSize) or 20
            if holeRing < 2 then holeRing = 2 end
            drawGroundRune(r.hole.x, r.hole.y, holeRange,
                math.max(runeSizeCfg, holeRing),
                0.35, 0.85, 1.0, false, r.hole, 0.6)
            local hx, hy = r.hole.x, r.hole.y
            local dE = (hx - sxR) * st.width
            local dN = -((hy - syR) * st.height)
            local dist = math.sqrt(dE * dE + dN * dN)
            local fwd = dE * fE + dN * fN
            if fwd > wallMin then
                local rgt = dE * rE + dN * rN
                local flagWorldH = 2.2
                local size = F * flagWorldH / fwd
                if size < 22 then size = 22 end
                if size > lensH * 1.4 then size = lensH * 1.4 end
                local sx = F * rgt / fwd
                local syGround = F * (0 - eye) / fwd
                local poleH = size * 1.15
                local turfW = size * 1.5
                local limX = halfW - math.max(turfW * 0.5, size * 0.25) - 6
                if limX < 0 then limX = 0 end
                if sx > limX then sx = limX elseif sx < -limX then sx = -limX end
                local limTop = halfH - poleH - 6
                local limBottom = -halfH + size * 0.75 + 6
                if limTop < limBottom then limTop = limBottom end
                if syGround > limTop then syGround = limTop elseif syGround < limBottom then syGround = limBottom end
                local hd = eye / math.max(dist, 0.001)
                local pitchSin = hd / (1 + hd * hd)
                local inRange = dist <= holeR
                if inLens(sx, syGround) then
                    flagPoint:SetPoint("CENTER", hud, "CENTER", viewX + sx, viewY + syGround)
                    flagPoint:UpdatePerspective(size, pitchSin, inRange)
                    flagPoint:SetAlpha(1)
                    flagPoint:Show()
                    flagDist:SetPoint("LEFT", hud, "CENTER", viewX + sx + turfW * 0.5 + 8, viewY + syGround + poleH * 0.5)
                    flagDist:SetText(("%d ярд"):format(math.floor(dist + 0.5)))
                    flagDist:Show()
                end
            end
        end
    end
    if mode == "golf" and r and r.golfActive then
        swingBar:Show()
        local sw = self.swing
        local power = (sw and sw.active and sw.power) or 0
        local p = power / 100
        local minD = cfg.golfShotMin or 1
        local maxD = cfg.golfShotMax or 100
        local angleDeg = tonumber(cfg.golfAngle) or 45
        if angleDeg < 5 then angleDeg = 5 elseif angleDeg > 85 then angleDeg = 85 end
        local baseRange = minD + (maxD - minD) * p
        local shotRange = baseRange * math.sin(math.rad(2 * angleDeg))
        swingFill:SetWidth(254 * p)
        swingFill:SetVertexColor(0.2 + 0.8 * p, 1.0 - 0.7 * p, 0.2, 0.95)
        if sw and sw.active then
            swingLabel:SetText(("Сила: %d%% · %d° → %.0f ярд  (жми «Удар»!)"):format(
                math.floor(power + 0.5), angleDeg, shotRange))
        else
            swingLabel:SetText(("Удар: ≤%d ярд до мяча · угол %d°"):format(cfg.golfHitDist or 5, angleDeg))
        end
    elseif swingBar:IsShown() then
        swingBar:Hide()
    end

    for i = runeCount + 1, prevRuneCount do
        if runes[i]:IsShown() then runes[i]:Hide() end
    end
    self.runeShown = runeCount
end

--[[============================================================================
    Мировая карта: маркеры зоны и инструмент клика.
      * ensureMapOverlay() создаёт прозрачный слой поверх WorldMapDetailFrame
        с пулом точек-пинов (MAX_COINS+448 текстур) для отображения монет,
        камней/целей/лунд/мяча, меток препятствий и черновика линии.
      * UpdateMapPins() каждый тик posRate заполняет пины по текущей зоне:
        координаты карты (0..1) умножаются на размер WorldMapDetailFrame;
        для отрезков стены/горы ставятся точки на концах и в середине;
        для черновика линии — жёлтая текущая точка и зелёная стартовая.
      * getMapClickCoords() переводит позицию курсора в map-координаты (0..1).
      * ensureMapClickHook() вешает OnMouseDown на WorldMapButton:
          - ПКМ при активной цепочке wall/mountain — завершить линию;
          - ЛКМ: если выбран инструмент меток — PlaceObstacleAt/EraseObstacleAt;
            иначе в режиме coins — PlaceCoinAt, golf — PlaceGolfHoleAt,
            stones — PlaceStoneTargetAt (при mapmode=1 или с зажатым Ctrl).
============================================================================]]
local mapOverlay = nil
local mapPins = {}
local mapClickHooked = false

local function ensureMapOverlay()
    if mapOverlay or not WorldMapDetailFrame then return end
    mapOverlay = CreateFrame("Frame", "SquidRun3MapOverlay", WorldMapDetailFrame)
    mapOverlay:SetAllPoints(WorldMapDetailFrame)
    mapOverlay:SetFrameLevel(WorldMapDetailFrame:GetFrameLevel() + 1)
    mapOverlay:EnableMouse(false)
    mapOverlay:Hide()
    for i = 1, MAX_COINS + 448 do
        local t = mapOverlay:CreateTexture(nil, "OVERLAY")
        t:SetTexture(COIN_TEX)
        t:SetWidth(14)
        t:SetHeight(14)
        t:SetVertexColor(1, 1, 1, 1)
        t:SetPoint("CENTER", mapOverlay, "TOPLEFT", 0, 0)
        t:Hide()
        mapPins[i] = t
    end
end

function SR:UpdateMapPins()
    if not WorldMapDetailFrame or not WorldMapFrame then return end
    ensureMapOverlay()
    if not mapOverlay then return end
    if not WorldMapFrame:IsShown() then
        if mapOverlay:IsShown() then mapOverlay:Hide() end
        return
    end
    local c, z = GetCurrentMapContinent(), GetCurrentMapZone()
    if not c or not z or z == 0 then
        if mapOverlay:IsShown() then mapOverlay:Hide() end
        return
    end
    local r = self.db.zones[tostring(c) .. ":" .. tostring(z)]
    local pins = {}
    local mode = self.cfg.mode or "coins"
    if r then
        if mode == "stones" then
            if r.stone and not r.stoneActive then
                pins[#pins + 1] = { x = r.stone.x, y = r.stone.y, cr = STONE_R, cg = STONE_G, cb = STONE_B }
            end
            if r.target then
                pins[#pins + 1] = { x = r.target.x, y = r.target.y, cr = TARGET_R, cg = TARGET_G, cb = TARGET_B }
            end
        elseif mode == "golf" then
            if r.hole then
                pins[#pins + 1] = { x = r.hole.x, y = r.hole.y, cr = 0.35, cg = 0.85, cb = 1.0 }
            end
            if r.ball then
                pins[#pins + 1] = { x = r.ball.x, y = r.ball.y, cr = 1, cg = 1, cb = 1 }
            end
        elseif not r.active and r.coins then
            for i = 1, #r.coins do
                local coin = r.coins[i]
                pins[#pins + 1] = { x = coin.x, y = coin.y, cr = 1, cg = 1, cb = 1 }
            end
        end
        if r.obstacles then
            for i = 1, #r.obstacles do
                local o = r.obstacles[i]
                local cr, cg, cb = 0.85, 0.82, 0.75
                if o.kind == "mountain" then
                    cr, cg, cb = 0.85, 0.62, 0.35
                elseif o.kind == "tree" then
                    cr, cg, cb = 0.25, 0.85, 0.35
                end
                pins[#pins + 1] = { x = o.x, y = o.y, cr = cr, cg = cg, cb = cb }
                if o.x2 and o.y2 then
                    pins[#pins + 1] = { x = o.x2, y = o.y2, cr = cr, cg = cg, cb = cb }
                    pins[#pins + 1] = { x = (o.x + o.x2) * 0.5, y = (o.y + o.y2) * 0.5, cr = cr, cg = cg, cb = cb }
                end
            end
        end
        if r.obsDraft then
            local d = r.obsDraft
            pins[#pins + 1] = { x = d.x, y = d.y, cr = 1.0, cg = 0.9, cb = 0.25 }
            if (d.segs or 0) > 0 then
                pins[#pins + 1] = { x = d.startX, y = d.startY, cr = 0.3, cg = 1.0, cb = 0.5 }
            end
        end
    end
    if #pins == 0 then
        if mapOverlay:IsShown() then mapOverlay:Hide() end
        return
    end
    mapOverlay:Show()
    local w, h = WorldMapDetailFrame:GetWidth(), WorldMapDetailFrame:GetHeight()
    if not w or not h or w <= 0 or h <= 0 then return end
    local used = 0
    for i = 1, #pins do
        if used >= #mapPins then break end
        used = used + 1
        local p = pins[i]
        local t = mapPins[used]
        t:SetPoint("CENTER", mapOverlay, "TOPLEFT", p.x * w, -p.y * h)
        t:SetVertexColor(p.cr, p.cg, p.cb, 1)
        t:Show()
    end
    for i = used + 1, #mapPins do
        if mapPins[i]:IsShown() then mapPins[i]:Hide() end
    end
end

local function getMapClickCoords()
    local detail = WorldMapDetailFrame
    if not detail then return nil end
    local curX, curY = GetCursorPosition()
    local scale = detail:GetEffectiveScale()
    if not curX or not curY or not scale or scale <= 0 then return nil end
    local width, height = detail:GetWidth(), detail:GetHeight()
    local centerX, centerY = detail:GetCenter()
    if not centerX or not centerY or not width or not height or width <= 0 or height <= 0 then return nil end
    local mx = (curX / scale - (centerX - width * 0.5)) / width
    local my = (centerY + height * 0.5 - curY / scale) / height
    if mx >= 0 and mx <= 1 and my >= 0 and my <= 1 then
        return mx, my
    end
    return nil
end

local function ensureMapClickHook()
    if mapClickHooked then return end
    local btn = _G["WorldMapButton"] or WorldMapDetailFrame
    if not btn or not btn.HookScript then return end
    btn:HookScript("OnMouseDown", function(_, button)
        local toolNow = SR.cfg.obstacleTool
        if button == "RightButton" then
            if (toolNow == "wall" or toolNow == "mountain") and SR.FinishObstacleDraft then
                local had = SR:FinishObstacleDraft()
                if had then
                    print("|cff00ff96SquidRun3|r построение линии завершено (ПКМ)")
                end
            end
            return
        end
        if button ~= "LeftButton" then return end
        local mx, my = getMapClickCoords()
        if not mx then return end
        local c, z = GetCurrentMapContinent(), GetCurrentMapZone()
        if not c or not z or z == 0 then
            print("|cff00ff96SquidRun3|r приблизь карту до зоны, чтобы поставить метку")
            return
        end
        local tool = SR.cfg.obstacleTool
        if tool and tool ~= "" then
            if tool == "erase" then
                local ok, res, left = SR:EraseObstacleAt(c, z, mx, my, 15)
                if ok then
                    print(("|cff00ff96SquidRun3|r препятствие удалено (осталось %d в зоне)"):format(left or 0))
                else
                    print("|cff00ff96SquidRun3|r " .. tostring(res))
                end
            else
                local ok, res, obs, status = SR:PlaceObstacleAt(c, z, mx, my, tool)
                if ok then
                    local names = { wall = "стена", mountain = "гора", tree = "дерево" }
                    if tool == "tree" then
                        print(("|cff00ff96SquidRun3|r дерево посажено на карте: %.3f, %.3f (размер %d%%, вверх %d%%, всего меток в зоне %d)"):format(
                            obs.x, obs.y,
                            math.floor(tonumber(SR.cfg.treeSize) or 100),
                            math.floor(tonumber(SR.cfg.treeTall) or 100),
                            #res.obstacles))
                    elseif status == "start" then
                        print(("|cff00ff96SquidRun3|r первая точка «%s»: %.3f, %.3f. Кликни следующую точку — вырастет отрезок; клик у первой точки — замкнуть контур; ПКМ — завершить."):format(
                            names[tool] or tool, mx, my))
                    elseif status == "closed" then
                        print(("|cff00ff96SquidRun3|r контур «%s» замкнут (сегментов в зоне %d)"):format(names[tool] or tool, #res.obstacles))
                    else
                        print(("|cff00ff96SquidRun3|r отрезок «%s»: %.3f, %.3f → %.3f, %.3f (сегментов в зоне %d). Кликай дальше или ПКМ — завершить."):format(
                            names[tool] or tool, obs.x, obs.y, obs.x2, obs.y2, #res.obstacles))
                    end
                else
                    print("|cff00ff96SquidRun3|r " .. tostring(res))
                end
            end
            return
        end
        local mapMode = (SR.cfg.mapClick == 1)
        if not mapMode and not (IsControlKeyDown and IsControlKeyDown()) then return end
        local mode = SR.cfg.mode or "coins"
        if mode == "coins" then
            local ok, res, coin = SR:PlaceCoinAt(c, z, mx, my)
            if ok then
                print(("|cff00ff96SquidRun3|r монета #%d отмечена на карте: %.3f, %.3f (всего в зоне %d). Старт — «Начать» или /sr3 start."):format(coin.id, coin.x, coin.y, res.total or 0))
            else
                print("|cff00ff96SquidRun3|r " .. tostring(res))
            end
        elseif mode == "golf" then
            local ok, res, hole = SR:PlaceGolfHoleAt(c, z, mx, my)
            if ok then
                print(("|cff00ff96SquidRun3|r лунка отмечена на карте: %.3f, %.3f. Поставь мяч /sr3 golfball и жми «Начать»."):format(hole.x, hole.y))
            else
                print("|cff00ff96SquidRun3|r " .. tostring(res))
            end
        elseif mode == "stones" then
            local ok, res = SR:PlaceStoneTargetAt(c, z, mx, my)
            if ok then
                print(("|cff00ff96SquidRun3|r цель отмечена на карте: %.3f, %.3f"):format(res.target.x, res.target.y))
            else
                print("|cff00ff96SquidRun3|r " .. tostring(res))
            end
        end
    end)
    mapClickHooked = true
end

--[[ События мира: при смене зоны/входе в мир сбрасываем сглаживание позиции и
     обновляем панель; на ADDON_LOADED/PLAYER_LOGIN подключаем хук карты и
     автоматически показываем очки (SetHUD(true)).                            --]]
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("ZONE_CHANGED_NEW_AREA")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(_, event, arg1)
    if event == "ZONE_CHANGED_NEW_AREA" then
        SR.state.smoothInit = false
        if SR.NotifyChange then SR:NotifyChange() end
    elseif event == "PLAYER_ENTERING_WORLD" then
        SR.state.smoothInit = false
        ensureMapClickHook()
        if SR.NotifyChange then SR:NotifyChange() end
    elseif event == "ADDON_LOADED" or event == "PLAYER_LOGIN" then
        ensureMapClickHook()
        if event == "PLAYER_LOGIN" then
            SR:SetHUD(true)
        end
    end
end)

ensureMapClickHook()

-- goggles appear automatically when the addon starts (login / reload)
SR:SetHUD(true)
