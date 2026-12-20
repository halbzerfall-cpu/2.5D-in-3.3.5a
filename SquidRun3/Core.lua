--[[============================================================================
    SquidRun3 — дополнительное виртуальное пространство в WoW 3.3.5a (WotLK)
    ============================================================================
    ФАЙЛ: Core.lua — игровая логика, данные, физика, сохранение и команды.

    НАЗНАЧЕНИЕ АДДОНА
    -----------------
    Создание дополнительного виртуального пространства в игре WoW 3.3.5a.
    Аддон строит поверх обычного мира клиентский 2.5D-слой («очки»), внутри
    которого существует собственное виртуальное пространство с привязкой к
    реальным координатам мира WoW: плоскость с сеткой и травой, монеты, камни,
    гольф-поле, а также размеченные игроком стены, горы и деревья. Все объекты
    этого пространства живут в координатах WoW (позиция персонажа, карта зоны)
    и отображаются через перспективную проекцию внутри линзы очков.
    Это чисто клиентское виртуальное пространство: сервер о нём ничего не
    знает, другие игроки его не видят.

    ДВА ФАЙЛА
    ---------
      * Core.lua (этот файл) — состояние игры, физика, БД, карта, команды.
      * UI.lua — весь рендер: очки, линза, сетка, трава, маркеры, панели.

    СИСТЕМЫ КООРДИНАТ (важно для понимания всей математики)
    --------------------------------------------------------
      1) Координаты карты WoW: GetPlayerMapPosition() возвращает (x, y)
         в диапазоне 0..1, где x растёт на восток, y — на юг.
      2) Игровые ярды: для каждой зоны Astrolabe/WorldMapSize даёт размеры
         карты в ярдах (st.width, st.height). Перевод:
             восток (a, ярды) = (mapX - playerMapX) * width
             север  (b, ярды) = -(mapY - playerMapY) * height
         Все размеры объектов, радиусы, скорости и дистанции — в ярдах.
      3) Экранные пиксели (только в UI.lua): перспективная проекция
         точки (a = вправо, b = вперёд) с высотой h над землёй:
             sx = F * (a * cosH - b * sinH) / fwd
             sy = F * (h - eye) / fwd
         где fwd — глубина вдоль взгляда, F — фокусное расстояние,
         eye — высота глаз/камеры (ярды), h = 0 для земли.
         Точки на земле (h=0) уходят к горизонту (sy→0) при fwd→∞.

    ФИЗИКА
    ------
      * Камень (режим stones): плоское движение с трением, толкание игроком,
        доставка в круг цели.
      * Гольф: снаряд в вертикальной плоскости. Сила задаёт базовую дальность
        R0 = min + (max-min)*power, угол запуска θ и гравитация g:
            v = sqrt(R0 * g)
            R = v²·sin(2θ)/g          (дальность по земле)
            H = (v·sinθ)²/(2g)        (высота дуги)
            T = 2·v·sinθ/g            (время полёта)
            z(t) = v·sinθ·t - g·t²/2  (высота мяча в момент t)
        При θ=45° дальность равна R0; меньше 45° — низкий плоский полёт,
        больше 45° — высокий навес. Зачёт в лунку — если точка падения
        в пределах радиуса golfHoleR (минимум 20 ярд) по плоскости X/Y.

    ХРАНЕНИЕ (SquidRun3DB)
    ----------------------
      db.cfg          — все настройки (см. таблицу DEFAULTS ниже)
      db.zones[key]   — данные по зонам, key = "континент:зона"
          .coins, .collected, .total, .active — монеты
          .stone, .target, .stoneActive, .stoneDone — камни
          .ball, .hole, .golfActive, .golfDone, .golfFly, .strokes — гольф
          .hole.ax/ay/ox/oy — якорь и смещение лунки для ползунков X/Y
          .name — название зоны
          .obstacles — размеченные объекты:
              { kind="wall"|"mountain", x,y, x2,y2 } — отрезок стены/горы
              { kind="tree", x,y }                    — точка-дерево
              { kind="wall"|"mountain", x,y }         — старая точечная метка
          .obsDraft — незаконченная линия стены/горы:
              { kind, x, y, startX, startY, segs }
          .obsSeq — счётчик id меток

    КОМАНДЫ (слеш /sr3, /squidrun3, /sr35d) — см. SR:HandleCommand внизу.
============================================================================]]

local Astrolabe = DongleStub and DongleStub("Astrolabe-0.4")

-- Глобальное пространство имён аддона. UI.lua и Core.lua общаются через SR.
SquidRun3 = SquidRun3 or {}
local SR = SquidRun3
SR.Astrolabe = Astrolabe

-- Звуковые файлы (лежат в Media/). ping1..ping6 — нарастающий тон при
-- приближении к монете/мячу, buy.wav — успешное действие (подбор/гол/доставка).
local SOUND_PING_PREFIX = "Interface\\AddOns\\SquidRun3\\Media\\ping"
local SOUND_LEVELS = 6
local SOUND_BUY = "Interface\\AddOns\\SquidRun3\\Media\\buy.wav"

--[[ DEFAULTS — значения всех настроек по умолчанию.
     Группы:
       Проекция:   fov (гориз. угол обзора линзы), eye (высота глаз, ярды)
       Монеты:     pickup, showDist, soundRange, spawnMin/Max/Count/ZoneWide,
                   coinSize (ярды), coinHeight (высота центра над землёй)
       Карта:      mapClick (1 = клик по карте ставит объект текущего режима)
       Очки:       glassWf/Hf (размер линзы долями экрана), glassXf/Yf (смещение
                   центра долями экрана), greenBg (1 = плотный фон грунта,
                   0 = полупрозрачное стекло), glassTransparency (0..100 —
                   прозрачность фона), surface (тип грунта), sceneGrid/sceneGrass
                   (вкл/выкл сетки и травы), gridStyle (стиль разметки плоскости)
       Камни:      pushDist, stoneSize, stoneFriction, stoneGoalR, targetDist
       Гольф:      golfShotMin/Max, golfBallSize, golfHoleR (радиус зачёта ≥20),
                   holeRingSize (видимый диаметр кольца лунки), golfHitDist (5),
                   golfSwingTime, golfBallDist (дальность отображения мяча),
                   golfAngle (угол запуска 45°), golfGravity (30 ярд/с²)
       Руны:       groundRunes, runeSize, runeSquash, runeAlpha, runeLerp
       Метки:      obstacleTool (выбранный инструмент), obstacleDist (дальность),
                   treeSize (50..300%), treeTall (100..300% — вытягивание вверх)
       Частоты:    posRate (Гц опроса позиции, 30), updateRate (Гц рендера, 60)
--]]
local DEFAULTS = {
    fov = 90,
    eye = 1.8,
    pickup = 5,
    showDist = 8,
    soundRange = 12,
    wallDist = 0,
    spawnCount = 0,
    spawnZoneWide = 1,
    spawnMin = 10,
    spawnMax = 40,
    mapClick = 1,
    obstacleTool = "",
    obstacleDist = 200,
    coinSize = 0.9,
    coinHeight = 1.1,
    mode = "coins",
    pushDist = 2,
    stoneSize = 1.8,
    stoneFriction = 4.5,
    stoneGoalR = 2.5,
    targetDist = 25,
    golfShotMin = 1,
    golfShotMax = 100,
    golfBallSize = 0.8,
    golfHoleR = 20,
    holeRingSize = 20,
    golfHitDist = 5,
    golfSwingTime = 2.0,
    golfBallDist = 100,
    golfAngle = 45,
    golfGravity = 30,
    updateRate = 60,
    posRate = 30,
    groundRunes = 1,
    runeSize = 1.6,
    runeSquash = 0.45,
    runeAlpha = 0.85,
    runeLerp = 18,
    sceneGrid = 1,
    sceneGrass = 1,
    glassWf = 0.5,
    glassHf = 0.5,
    glassXf = 0,
    glassYf = 0,
    greenBg = 0,
    glassTransparency = 0,
    surface = "grass",
    treeSize = 100,
    treeTall = 100,
    gridStyle = "lines",
}

--[[ Миграции сохранённых настроек.
     cfgVersion позволяет менять старые значения по умолчанию, не затирая
     пользовательские настройки:
       2 — подняли частоты опроса/рендера
       3..4 — hitDist 2.5→3→5, дальность мяча 30→100
       5..6 — радиус зачёта лунки поднят до минимума 10, затем до 20 ярдов
     После миграций все отсутствующие ключи заполняются из DEFAULTS.       --]]
SquidRun3DB = SquidRun3DB or {}
local db = SquidRun3DB
db.cfg = db.cfg or {}
if (db.cfg.cfgVersion or 1) < 2 then
    if db.cfg.updateRate == nil or db.cfg.updateRate == 20 then db.cfg.updateRate = 60 end
    if db.cfg.posRate == nil or db.cfg.posRate == 10 then db.cfg.posRate = 30 end
    db.cfg.cfgVersion = 2
end
if (db.cfg.cfgVersion or 1) < 3 then
    if db.cfg.golfHitDist == 2.5 then db.cfg.golfHitDist = 3 end
    db.cfg.cfgVersion = 3
end
if (db.cfg.cfgVersion or 1) < 4 then
    if db.cfg.golfHitDist == nil or db.cfg.golfHitDist == 3 then db.cfg.golfHitDist = 5 end
    if db.cfg.golfBallDist == nil or db.cfg.golfBallDist == 30 then db.cfg.golfBallDist = 100 end
    db.cfg.cfgVersion = 4
end
if (db.cfg.cfgVersion or 1) < 5 then
    if db.cfg.golfHoleR == nil or db.cfg.golfHoleR < 10 then db.cfg.golfHoleR = 10 end
    db.cfg.cfgVersion = 5
end
if (db.cfg.cfgVersion or 1) < 6 then
    if db.cfg.golfHoleR == nil or db.cfg.golfHoleR < 20 then db.cfg.golfHoleR = 20 end
    db.cfg.cfgVersion = 6
end
for k, v in pairs(DEFAULTS) do
    if db.cfg[k] == nil then db.cfg[k] = v end
end
db.zones = db.zones or {}
if db.hud == nil then db.hud = false end
SR.db = db
SR.cfg = db.cfg

SR.state = {
    valid = false,
    smoothInit = false,
    c = nil, z = nil, key = nil,
    px = 0, py = 0,
    sx = 0, sy = 0,
    width = 0, height = 0,
    nextRetry = 0,
    beepTimer = 0,
    prevE = nil, prevS = nil, lastPosTime = nil,
    vpE = 0, vpS = 0,
}

-- Ключ зоны в БД: "континент:зона" (например "1:1").
local function zoneKey(c, z)
    return tostring(c) .. ":" .. tostring(z)
end

--[[ zoneData(c,z) — размеры карты зоны в игровых ярдах.
     WorldMapSize заполняет библиотека Astrolabe (Libs/Astrolabe).
     Возвращает { width=ярды_с_запада_на_восток, height=ярды_с_севера_на_юг }
     либо nil, если данных нет (например, инстанс).                       --]]
local function zoneData(c, z)
    if not WorldMapSize then return nil end
    local cont = WorldMapSize[c]
    if not cont then return nil end
    local zd = cont[z]
    if not zd or not zd.width or zd.width <= 0 or not zd.height or zd.height <= 0 then
        zd = cont
    end
    if not zd or not zd.width or zd.width <= 0 or not zd.height or zd.height <= 0 then
        return nil
    end
    return zd
end

local function zoneName()
    return GetRealZoneText() or GetZoneText() or "?"
end

--[[ GetRound(c,z,create) — получить (и при create=true создать) запись зоны.
     В одной записи хранятся все режимы зоны: монеты, камни, гольф, метки. --]]
function SR:GetRound(c, z, create)
    local key = zoneKey(c, z)
    local r = db.zones[key]
    if not r and create then
        r = { coins = {}, collected = {}, total = 0, active = false, name = zoneName() }
        db.zones[key] = r
    end
    return r, key
end

--[[ UpdatePosition(force) — опрос текущей позиции/поворота игрока.
     Вызывается тикером posRate раз в секунду (по умолчанию 30 Гц) или
     принудительно (force=true) из команд/кнопок.

     Что делает:
       1) Astrolabe:GetUnitPosition("player") → mapX, mapY, c, z.
       2) Через WorldMapSize переводит map-координаты в ярды:
             e = mapX * width  (восток), s = mapY * height (юг)
       3) Сглаживает позицию (sx/sy) экспоненциальной интерполяцией по
          времени (posTime/posDt/psx/psy), чтобы рендер на 60 Гц не дёргался
          от тиков 30 Гц и от микрозадержек обновления координат клиентом.
       4) Считает скорость игрока (vpE, vpS в ярд/с) для физики камня/звука.
       5) В зависимости от режима обновляет монеты/камни/гольф и вызывает
          CheckPickups/UpdateStone/UpdateGolfFlight.
     Если координаты недоступны (инстанс, транспорт, загрузка) — st.valid=false
     и UI перестаёт рисовать сцену; повтор через nextRetry.                  --]]
function SR:UpdatePosition(force)
    local st = self.state
    if not UnitExists or not UnitExists("player") then
        st.valid = false
        return
    end
    local now = GetTime()
    if not force and now < st.nextRetry then
        return
    end
    if not self.Astrolabe then
        st.valid = false
        return
    end
    local ok, c, z, x, y = pcall(self.Astrolabe.GetUnitPosition, self.Astrolabe, "player")
    if not ok or not c or not x or not y or x <= 0 or y <= 0 then
        st.valid = false
        st.smoothInit = false
        st.prevE, st.prevS, st.lastPosTime = nil, nil, nil
        st.nextRetry = now + 1.5
        return
    end
    local zd = zoneData(c, z)
    if not zd then
        st.valid = false
        st.smoothInit = false
        st.prevE, st.prevS, st.lastPosTime = nil, nil, nil
        st.nextRetry = now + 1.5
        return
    end
    local key = zoneKey(c, z)
    local changed = (st.key ~= key)
    st.c, st.z, st.key = c, z, key
    st.px, st.py = x, y
    st.width, st.height = zd.width, zd.height
    st.valid = true
    local prevSx, prevSy = st.sx, st.sy
    if not st.smoothInit then
        st.sx, st.sy = x, y
        prevSx, prevSy = x, y
        st.smoothInit = true
        changed = true
    else
        st.sx = st.sx + (x - st.sx) * 0.45
        st.sy = st.sy + (y - st.sy) * 0.45
    end
    if changed then
        st.prevE, st.prevS, st.lastPosTime = nil, nil, nil
    end

    -- player velocity in world yards (east, south)
    local E, S = x * st.width, y * st.height
    local dt = st.lastPosTime and (now - st.lastPosTime) or 0
    -- render position interpolation between position ticks (60 fps smoothness)
    st.psx, st.psy = prevSx, prevSy
    st.posTime = now
    st.posDt = (dt > 0.02 and dt <= 0.6) and dt or 0
    local vE, vS = 0, 0
    if st.prevE and dt > 0.02 and dt <= 0.6 then
        vE = (E - st.prevE) / dt
        vS = (S - st.prevS) / dt
        local sp = math.sqrt(vE * vE + vS * vS)
        if sp > 12 then
            vE, vS = vE * 12 / sp, vS * 12 / sp
        end
    end
    st.prevE, st.prevS, st.lastPosTime = E, S, now
    st.vpE, st.vpS = vE, vS

    self:CheckPickups()
    if dt > 0.02 and dt <= 0.6 then
        self:UpdateStone(dt, E, S, vE, vS)
        self:UpdateGolfFlight(dt)
    end
    if changed and self.NotifyChange then
        self:NotifyChange()
    end
end

--[[ CheckPickups() — сбор монет в режиме coins.
     Монета считается собранной, если она «взведена» (armed=true после старта
     раунда) и игрок вошёл в радиус pickup (ярды). Собранные складываются в
     r.collected (для списка в панели), проигрывается buy.wav, и при
     опустошении списка раунд завершается.                                     --]]
function SR:CheckPickups()
    if (self.cfg.mode or "coins") ~= "coins" then return end
    local st = self.state
    if not st.valid then return end
    local r = db.zones[st.key]
    if not r or not r.coins or #r.coins == 0 then return end
    local rad = self.cfg.pickup
    local w, h = st.width, st.height
    local px, py = st.px, st.py
    local any = false
    local active = r.active
    for i = #r.coins, 1, -1 do
        local coin = r.coins[i]
        local dE = (coin.x - px) * w
        local dS = (coin.y - py) * h
        local dist = math.sqrt(dE * dE + dS * dS)
        if coin.armed == false then
            -- placed coin: arms only after the player leaves the pickup radius
            if dist > rad then coin.armed = true end
        elseif active and dist <= rad then
            table.remove(r.coins, i)
            table.insert(r.collected, {
                x = coin.x, y = coin.y, id = coin.id,
                t = date("%H:%M:%S"),
            })
            any = true
            local n = #r.collected
            local total = r.total or 0
            print(("|cff00ff96SquidRun3|r Монета #%d собрана! (%d/%d) — %.1f ярд"):format(coin.id, n, total, dist))
            pcall(PlaySoundFile, SOUND_BUY)
            if total > 0 and #r.coins == 0 then
                r.active = false
                print(("|cff00ff96SquidRun3|r Раунд пройден! Все %d монет собраны."):format(total))
            end
        end
    end
    if any and self.NotifyChange then
        self:NotifyChange()
    end
end

--[[ UpdateStone(dt, playerEast, playerSouth, playerVEast, playerVSouth)
     Режим stones: камень — материальная точка на плоскости (ярды).
     - Если игрок подходит ближе pushDist и бежит в сторону камня, камень
       получает скорость (vpE, vpS) и «катится».
     - Каждый тик скорость уменьшается трением: v *= max(0, 1 - friction*dt),
       позиция интегрируется: pos += v * dt.
     - Если камень входит в круг цели радиуса stoneGoalR — победа
       (stoneDone=true, звук buy.wav), движение останавливается.
     Возвращает true, если состояние изменилось (нужен NotifyChange).          --]]
function SR:UpdateStone(dt, pE, pS, vpE, vpS)
    local st = self.state
    if not st.valid then return end
    if (self.cfg.mode or "coins") ~= "stones" then return end
    local r = db.zones[st.key]
    if not r or not r.stone or not r.stoneActive then return end
    local stone = r.stone
    local w, h = st.width, st.height
    local cfg = self.cfg
    if not dt or dt <= 0 then return end
    if dt > 0.3 then dt = 0.3 end

    local sE, sS = stone.x * w, stone.y * h
    local contact = math.max(cfg.pushDist or 2, 0.5)
    local dx, dS = sE - pE, sS - pS
    local dist = math.sqrt(dx * dx + dS * dS)
    local pushE, pushS = 0, 0
    local pushing = false
    if dist <= contact and dist > 0.0001 then
        local dirE, dirS = dx / dist, dS / dist
        local toward = vpE * dirE + vpS * dirS
        if toward > 0.05 then
            pushing = true
            pushE, pushS = vpE, vpS
        end
    end
    local vE, vS = stone.vE or 0, stone.vS or 0
    if pushing then
        vE, vS = pushE, pushS
    else
        local sp = math.sqrt(vE * vE + vS * vS)
        if sp > 0.001 then
            local fr = cfg.stoneFriction or 4.5
            local ns = sp - fr * dt
            if ns <= 0 then
                vE, vS = 0, 0
            else
                vE, vS = vE * (ns / sp), vS * (ns / sp)
            end
        end
    end
    stone.vE, stone.vS = vE, vS
    sE = sE + vE * dt
    sS = sS + vS * dt

    -- keep the stone inside the zone map
    local mx, my = sE / w, sS / h
    if mx < 0.01 then mx = 0.01; sE = mx * w; if vE < 0 then stone.vE = 0 end end
    if mx > 0.99 then mx = 0.99; sE = mx * w; if vE > 0 then stone.vE = 0 end end
    if my < 0.01 then my = 0.01; sS = my * h; if vS < 0 then stone.vS = 0 end end
    if my > 0.99 then my = 0.99; sS = my * h; if vS > 0 then stone.vS = 0 end end
    stone.x, stone.y = mx, my

    -- goal check
    local anyChange = false
    if r.target then
        local tE, tS = r.target.x * w, r.target.y * h
        local gd = math.sqrt((sE - tE) * (sE - tE) + (sS - tS) * (sS - tS))
        if gd <= (cfg.stoneGoalR or 2.5) then
            stone.vE, stone.vS = 0, 0
            r.stoneActive = false
            r.stoneDone = true
            anyChange = true
            print("|cff00ff96SquidRun3|r Камень доставлен к цели! Молодец.")
            pcall(PlaySoundFile, SOUND_BUY)
        end
    end
    if anyChange and self.NotifyChange then
        self:NotifyChange()
    end
end

--[[ CancelSwing() — сбросить шкалу силы (вызывается при reset/смене режима/установке).
     UpdateSwing(elapsed) ниже двигает шкалу: power(t) = 50% * (1 - cos(2πt/period)). --]]
function SR:CancelSwing()
    if self.swing then
        self.swing.active = false
        self.swing.power = 0
        self.swing.t = 0
    end
end

-- Обновление шкалы силы: t += elapsed, power пересчитывается по косинусу.
function SR:UpdateSwing(elapsed)
    local sw = self.swing
    if not sw or not sw.active then return end
    if (self.cfg.mode or "coins") ~= "golf" then
        sw.active = false
        return
    end
    local period = math.max(self.cfg.golfSwingTime or 2.0, 0.4)
    sw.t = (sw.t or 0) + elapsed
    local u = (sw.t % period) / period
    sw.power = 100 * 0.5 * (1 - math.cos(2 * math.pi * u))
end

--[[ GenGolfHole() — сгенерировать случайную лунку в текущей зоне.
     Пытается не ставить лунку ближе 10 ярд к мячу (до 12 попыток).
     Сохраняет якорь (ax,ay) и смещение ползунков (ox,oy) = 0.
     Сбрасывает полёт/удары/активность раунда.                                --]]
function SR:GenGolfHole()
    self:UpdatePosition(true)
    local st = self.state
    if not st.valid then
        return false, "нет координат игрока (нужен открытый мир, не инстанс)"
    end
    local r = self:GetRound(st.c, st.z, true)
    r.name = zoneName()
    local w, h = st.width, st.height
    local hx, hy
    for attempt = 1, 12 do
        hx = 0.03 + math.random() * 0.94
        hy = 0.03 + math.random() * 0.94
        if not r.ball then break end
        local dE = (hx - r.ball.x) * w
        local dS = (hy - r.ball.y) * h
        if dE * dE + dS * dS >= 10 * 10 then break end
    end
    r.hole = { x = hx, y = hy, ax = hx, ay = hy, ox = 0, oy = 0 }
    r.golfActive = false
    r.golfDone = false
    r.golfFly = nil
    r.strokes = 0
    self:CancelSwing()
    db.zones[st.key] = r
    if self.NotifyChange then self:NotifyChange() end
    return true, r, r.hole
end

--[[ PlaceGolfHole() — поставить лунку в текущей позиции игрока.
     Точка становится якорем для ползунков «Лунка X/Y» (±15 ярд, шаг 0.25). --]]
function SR:PlaceGolfHole()
    self:UpdatePosition(true)
    local st = self.state
    if not st.valid then
        return false, "нет координат игрока (нужен открытый мир, не инстанс)"
    end
    local r = self:GetRound(st.c, st.z, true)
    r.name = zoneName()
    r.hole = { x = st.px, y = st.py, ax = st.px, ay = st.py, ox = 0, oy = 0 }
    r.golfActive = false
    r.golfDone = false
    r.golfFly = nil
    r.strokes = 0
    self:CancelSwing()
    db.zones[st.key] = r
    if self.NotifyChange then self:NotifyChange() end
    return true, r, r.hole
end

--[[ PlaceGolfBall() — поставить мяч в текущей позиции игрока (z=0, на земле).
     После установки лунки и мяча раунд запускается через StartRound().      --]]
function SR:PlaceGolfBall()
    self:UpdatePosition(true)
    local st = self.state
    if not st.valid then
        return false, "нет координат игрока (нужен открытый мир, не инстанс)"
    end
    local r = self:GetRound(st.c, st.z, true)
    r.name = zoneName()
    r.ball = { x = st.px, y = st.py, z = 0 }
    r.golfActive = false
    r.golfDone = false
    r.golfFly = nil
    r.strokes = 0
    self:CancelSwing()
    db.zones[st.key] = r
    if self.NotifyChange then self:NotifyChange() end
    return true, r, r.ball
end

--[[ GetGolfHoleR() — эффективный радиус зачёта лунки (минимум 20 ярд).
     Используется и физикой (UpdateGolfFlight), и UI для подсветки/кольца.   --]]
function SR:GetGolfHoleR()
    local r = tonumber(self.cfg.golfHoleR) or 20
    if r < 20 then r = 20 end
    return r
end

--[[ GetHoleInfo() — данные лунки для ползунков X/Y (режим гольфа).
     Если у старой лунки нет якоря ax/ay — создаёт его из текущих координат,
     чтобы относительные смещения работали и для старых сохранений.         --]]
function SR:GetHoleInfo()
    if (self.cfg.mode or "coins") ~= "golf" then return nil end
    local st = self.state
    if not st.valid or not st.key then return nil end
    local r = db.zones[st.key]
    if not r or not r.hole then return nil end
    local hole = r.hole
    if not hole.ax or not hole.ay then
        hole.ax, hole.ay = hole.x, hole.y
        hole.ox, hole.oy = 0, 0
    end
    return r, hole, st
end

--[[ SetHoleOffset(axis, value) — подвинуть лунку ползунком.
     axis="x": +value ярд на восток; axis="y": +value ярд на север
     (в координатах карты y растёт на юг, поэтому вычитаем).
     Координаты лунки клампятся в 0.01..0.99 карты.                         --]]
function SR:SetHoleOffset(axis, value)
    local r, hole, st = self:GetHoleInfo()
    if not hole then return false end
    value = tonumber(value) or 0
    local w, h = st.width, st.height
    if not w or w <= 0 or not h or h <= 0 then return false end
    if axis == "x" then
        hole.ox = value
        local x = (hole.ax or hole.x) + value / w
        if x < 0.01 then x = 0.01 elseif x > 0.99 then x = 0.99 end
        hole.x = x
    else
        hole.oy = value
        local y = (hole.ay or hole.y) - value / h
        if y < 0.01 then y = 0.01 elseif y > 0.99 then y = 0.99 end
        hole.y = y
    end
    if self.NotifyChange then self:NotifyChange() end
    return true
end

--[[ SwingOrHit() — нажатие «Удар» (или /sr3 hit).
     Два состояния:
       1) swing.active == false: проверяем дистанцию до мяча (golfHitDist,
          по умолчанию 5 ярд) и запускаем шкалу силы.
       2) swing.active == true: фиксируем power (0..100) и запускаем полёт.

     Расчёт выстрела (снаряд):
       R0 = golfShotMin + (golfShotMax - golfShotMin) * power/100
       θ  = rad(clamp(golfAngle, 5..85))       — угол запуска
       g  = max(golfGravity, 1)                — «гравитация» ярд/с²
       v  = sqrt(R0 * g)                       — начальная скорость
       T  = 2*v*sinθ/g                         — время полёта до земли
       R  = v*cosθ*T = v²*sin(2θ)/g            — дальность по земле
       H  = (v*sinθ)²/(2g)                     — максимальная высота дуги
     Направление — по горизонтальному взгляду персонажа (GetPlayerFacing).
     В r.golfFly сохраняются все параметры для пошаговой анимации полёта
     в UpdateGolfFlight и для вывода сообщения игроку.                       --]]
function SR:SwingOrHit()
    local st = self.state
    if (self.cfg.mode or "coins") ~= "golf" then
        return false, "включи режим гольфа: /sr3 mode golf"
    end
    if not st.valid then
        return false, "нет координат игрока (нужен открытый мир, не инстанс)"
    end
    local r = db.zones[st.key]
    if not r or not r.golfActive then
        return false, "сначала «Начать» (нужны мяч и лунка)"
    end
    if not r.ball then
        return false, "нет мяча — поставь «Мяч здесь» или /sr3 golfball"
    end
    if r.golfFly then
        return false, "мяч ещё летит"
    end
    if not self.swing then
        self.swing = { active = false, t = 0, power = 0 }
    end
    local sw = self.swing
    if not sw.active then
        local hitDist = self.cfg.golfHitDist or 5
        local dE = (r.ball.x - st.px) * st.width
        local dS = (r.ball.y - st.py) * st.height
        local d = math.sqrt(dE * dE + dS * dS)
        if d > hitDist then
            return false, ("подойди к мячу (нужно ≤ %.1f ярд, сейчас %.1f ярд)"):format(hitDist, d)
        end
        sw.active = true
        sw.t = 0
        sw.power = 0
        if self.NotifyChange then self:NotifyChange() end
        return true, "шкала силы пошла — жми «Удар» ещё раз и подгадай момент!"
    end
    local power = sw.power or 0
    sw.active = false
    sw.power = 0
    local minD = self.cfg.golfShotMin or 1
    local maxD = self.cfg.golfShotMax or 100
    local baseRange = minD + (maxD - minD) * power / 100
    local angleDeg = tonumber(self.cfg.golfAngle) or 45
    if angleDeg < 5 then angleDeg = 5 elseif angleDeg > 85 then angleDeg = 85 end
    local angle = math.rad(angleDeg)
    local gravity = tonumber(self.cfg.golfGravity) or 30
    if gravity < 1 then gravity = 1 end
    local v = math.sqrt(baseRange * gravity)
    local sinA, cosA = math.sin(angle), math.cos(angle)
    local flightTime = 2 * v * sinA / gravity
    if flightTime < 0.05 then flightTime = 0.05 end
    local dist = v * cosA * flightTime
    local apex = (v * sinA) * (v * sinA) / (2 * gravity)
    local facing = GetPlayerFacing() or 0
    local heading = -facing
    local dE = math.sin(heading) * dist
    local dN = math.cos(heading) * dist
    local w, h = st.width, st.height
    local x0, y0 = r.ball.x, r.ball.y
    local x1 = x0 + dE / w
    local y1 = y0 - dN / h
    if x1 < 0.01 then x1 = 0.01 elseif x1 > 0.99 then x1 = 0.99 end
    if y1 < 0.01 then y1 = 0.01 elseif y1 > 0.99 then y1 = 0.99 end
    r.strokes = (r.strokes or 0) + 1
    r.golfFly = {
        x0 = x0, y0 = y0, x1 = x1, y1 = y1,
        t = 0, dur = flightTime, dist = dist,
        v = v, vh = v * cosA, vz = v * sinA,
        angle = angleDeg, gravity = gravity, apex = apex,
    }
    r.ball.z = 0
    if self.NotifyChange then self:NotifyChange() end
    return true, ("удар #%d: сила %d%%, угол %d° → %.1f ярд, дуга %.1f ярд, полёт %.2f с!"):format(
        r.strokes, math.floor(power + 0.5), angleDeg, dist, apex, flightTime)
end

--[[ UpdateGolfFlight(dt) — пошаговая физика полёта мяча.
     r.golfFly хранит x0,y0,x1,y1 (конечная точка на карте), dur=T (время
     полёта), vz (вертикальная скорость), gravity (g), apex, dist.
     На каждом тике:
       fly.t += dt
       f = min(1, fly.t / T)
       x,y линейно по земле между x0..x1 с долей f (горизонтальная скорость
           постоянна, потому что сопротивление воздуха не моделируется)
       z = max(0, vz*t - g*t²/2) — вертикальная парабола
     Когда f>=1:
       мяч приземляется (z=0), проверяется расстояние до лунки по X/Y;
       если <= GetGolfHoleR() — гол (golfDone=true, buy.wav), полёт сбрасывается.
     Примечание: API 3.3.5a не отдаёт высоту рельефа (Z), поэтому земля
     считается плоскостью z=0; высота нужна только для визуальной дуги.       --]]
function SR:UpdateGolfFlight(dt)
    local st = self.state
    if not st.valid then return end
    if (self.cfg.mode or "coins") ~= "golf" then return end
    local r = db.zones[st.key]
    if not r or not r.golfFly or not r.ball then return end
    local fly = r.golfFly
    if not dt or dt <= 0 then return end
    if dt > 0.3 then dt = 0.3 end
    fly.t = (fly.t or 0) + dt
    local T = math.max(fly.dur or 0.6, 0.05)
    local f = fly.t / T
    if f >= 1 then f = 1 end
    r.ball.x = fly.x0 + (fly.x1 - fly.x0) * f
    r.ball.y = fly.y0 + (fly.y1 - fly.y0) * f
    local vz = fly.vz or 0
    local gravity = fly.gravity or (self.cfg.golfGravity or 30)
    local z = vz * fly.t - 0.5 * gravity * fly.t * fly.t
    if z < 0 then z = 0 end
    r.ball.z = z
    if f >= 1 then
        r.ball.z = 0
        r.ball.x, r.ball.y = fly.x1, fly.y1
        local scored = false
        if r.hole then
            local hw, hh = st.width, st.height
            local dE = (r.ball.x - r.hole.x) * hw
            local dS = (r.ball.y - r.hole.y) * hh
            local gd = math.sqrt(dE * dE + dS * dS)
            if gd <= self:GetGolfHoleR() then scored = true end
        end
        r.golfFly = nil
        if scored then
            r.golfActive = false
            r.golfDone = true
            print(("|cff00ff96SquidRun3|r В лузе! Ударов: %d. Молодец!"):format(r.strokes or 0))
            pcall(PlaySoundFile, SOUND_BUY)
        end
        if self.NotifyChange then self:NotifyChange() end
    end
end

--[[ SetMode(m) — переключить режим игры: coins | stones | golf.
     Пустая строка — циклическое переключение (как кнопка «Режим»).
     При смене режима шкала силы сбрасывается, UI перерисовывается.           --]]
function SR:SetMode(m)
    m = string.lower(m or "")
    if m == "" then
        local cur = self.cfg.mode or "coins"
        if cur == "coins" then
            m = "stones"
        elseif cur == "stones" then
            m = "golf"
        else
            m = "coins"
        end
    end
    if m ~= "coins" and m ~= "stones" and m ~= "golf" then
        return false, "/sr3 mode coins|stones|golf"
    end
    self.cfg.mode = m
    self:CancelSwing()
    if self.NotifyChange then self:NotifyChange() end
    local label = (m == "stones" and "камни") or (m == "golf" and "гольф") or "монеты"
    return true, label
end

--[[ UpdateSound(elapsed) — «пищалка» приближения к ближайшей цели.
     Раз в beepTimer-интервал находит ближайшую монету/камень/мяч в пределах
     soundRange, выбирает один из 6 тонов ping1..ping6 по близости (ближе —
     выше тон) и проигрывает его. Нужен для ориентирования без постоянного
     взгляда на экран.                                                         --]]
function SR:UpdateSound(elapsed)
    local st = self.state
    if not st.valid then return end
    local timer = (st.beepTimer or 0) - elapsed
    if timer > 0 then
        st.beepTimer = timer
        return
    end
    st.beepTimer = 0
    local r = db.zones[st.key]
    if not r then return end
    local cfg = self.cfg
    local sRange = cfg.soundRange or 0
    local lowR = cfg.pickup or 0
    local mode = cfg.mode or "coins"
    local px, py, w, h = st.px, st.py, st.width, st.height
    local nearest = nil
    if mode == "stones" then
        if not r.stoneActive or not r.stone then return end
        lowR = cfg.pushDist or lowR
        if sRange <= lowR then return end
        local dE = (r.stone.x - px) * w
        local dS = (r.stone.y - py) * h
        nearest = math.sqrt(dE * dE + dS * dS)
    elseif mode == "golf" then
        if not r.golfActive or not r.ball or r.golfFly then return end
        lowR = cfg.golfHitDist or lowR
        if sRange <= lowR then return end
        local dE = (r.ball.x - px) * w
        local dS = (r.ball.y - py) * h
        nearest = math.sqrt(dE * dE + dS * dS)
    else
        if not r.active or not r.coins or #r.coins == 0 then return end
        if sRange <= lowR then return end
        for i = 1, #r.coins do
            local c = r.coins[i]
            if c.armed ~= false then
                local dE = (c.x - px) * w
                local dS = (c.y - py) * h
                local d = math.sqrt(dE * dE + dS * dS)
                if d <= sRange and (not nearest or d < nearest) then
                    nearest = d
                end
            end
        end
    end
    if not nearest or nearest > sRange then return end
    local span = math.max(sRange - lowR, 1)
    local k = (nearest - lowR) / span
    if k < 0 then k = 0 elseif k > 1 then k = 1 end
    local lvl = math.ceil((1 - k) * SOUND_LEVELS)
    if lvl < 1 then lvl = 1 elseif lvl > SOUND_LEVELS then lvl = SOUND_LEVELS end
    st.beepTimer = 0.2 + 1.0 * k
    pcall(PlaySoundFile, SOUND_PING_PREFIX .. lvl .. ".wav")
end

--[[ SpawnCoins(count) — сгенерировать монеты в текущей зоне.
     count>0 — ровно N монет; count=0/nil — spawnCount или случайно 15..30.
     spawnZoneWide=1: координаты случайны по всей карте зоны (0.05..0.95).
     spawnZoneWide=0: монеты вокруг игрока на расстоянии spawnMin..spawnMax
     ярд в случайном направлении (ярды переводятся в map-координаты
     делением на ширину/высоту зоны).
     Монеты создаются armed=false; StartRound взводит их (armed=true).       --]]
function SR:SpawnCoins(count)
    local fixed = tonumber(self.cfg.spawnCount) or 0
    count = tonumber(count)
    if not count or count <= 0 then
        if fixed > 0 then count = fixed else count = math.random(15, 30) end
    end
    count = math.floor(count)
    if count < 1 then count = 1 elseif count > 100 then count = 100 end
    self:UpdatePosition(true)
    local st = self.state
    if not st.valid then
        return false, "нет координат игрока (нужен открытый мир, не инстанс)"
    end
    local r = self:GetRound(st.c, st.z, true)
    r.name = zoneName()
    r.coins = {}
    r.collected = {}
    r.total = count
    r.active = false
    local zoneWide = (self.cfg.spawnZoneWide == nil) or (self.cfg.spawnZoneWide ~= 0)
    local twoPi = math.pi * 2
    local minR, maxR = self.cfg.spawnMin, self.cfg.spawnMax
    if maxR < minR then maxR = minR end
    local w, h = st.width, st.height
    local px, py = st.px, st.py
    for i = 1, count do
        local mx, my
        if zoneWide then
            mx = 0.02 + math.random() * 0.96
            my = 0.02 + math.random() * 0.96
        else
            local ang = math.random() * twoPi
            local rad = minR + math.random() * (maxR - minR)
            mx = px + math.sin(ang) * rad / w
            my = py - math.cos(ang) * rad / h
        end
        if mx < 0.01 then mx = 0.01 elseif mx > 0.99 then mx = 0.99 end
        if my < 0.01 then my = 0.01 elseif my > 0.99 then my = 0.99 end
        r.coins[i] = { x = mx, y = my, id = i, armed = true }
    end
    db.zones[st.key] = r
    if self.NotifyChange then self:NotifyChange() end
    return true, r
end

--[[ PlaceCoinAt(c,z,mx,my) — добавить монету по координатам карты (0..1).
     Вызывается кликом по мировой карте (UI) в режиме coins. Координаты
     клампятся в 0.01..0.99, чтобы монета не улетела за край карты.
     Монета добавляется armed=false (соберётся только после StartRound,
     когда StartRound взведёт все монеты).                                   --]]
function SR:PlaceCoinAt(c, z, mx, my)
    local zd = zoneData(c, z)
    if not zd then
        return false, "нет данных этой зоны на карте (приблизь карту до зоны)"
    end
    mx = tonumber(mx)
    my = tonumber(my)
    if not mx or not my then
        return false, "не удалось определить координаты на карте"
    end
    if mx < 0.01 then mx = 0.01 elseif mx > 0.99 then mx = 0.99 end
    if my < 0.01 then my = 0.01 elseif my > 0.99 then my = 0.99 end
    local r = self:GetRound(c, z, true)
    r.coins = r.coins or {}
    r.collected = r.collected or {}
    if r.total == nil then r.total = 0 end
    if c ~= self.state.c or z ~= self.state.z or not r.name or r.name == "?" then
        local zones = { GetMapZones(c) }
        r.name = (zones and zones[z]) or r.name or "?"
    end
    local id = (r.total or 0) + 1
    local coin = { x = mx, y = my, id = id, armed = false }
    r.coins[#r.coins + 1] = coin
    r.total = id
    db.zones[zoneKey(c, z)] = r
    if c == self.state.c and z == self.state.z and self.NotifyChange then
        self:NotifyChange()
    end
    return true, r, coin
end

local OBSTACLE_KINDS = { wall = "стена", mountain = "гора", tree = "дерево" }

--[[ PlaceGolfHoleAt(c,z,mx,my) — поставить лунку кликом по карте (гольф-режим).
     Якорь (ax,ay) = кликнутая точка, смещения ползунков (ox,oy) сбрасываются.
     Незавершённый полёт отменяется, мяч опускается на землю (z=0).           --]]
function SR:PlaceGolfHoleAt(c, z, mx, my)
    local zd = zoneData(c, z)
    if not zd then
        return false, "нет данных этой зоны на карте (приблизь карту до зоны)"
    end
    mx = tonumber(mx)
    my = tonumber(my)
    if not mx or not my then
        return false, "не удалось определить координаты на карте"
    end
    if mx < 0.01 then mx = 0.01 elseif mx > 0.99 then mx = 0.99 end
    if my < 0.01 then my = 0.01 elseif my > 0.99 then my = 0.99 end
    local r = self:GetRound(c, z, true)
    if c ~= self.state.c or z ~= self.state.z or not r.name or r.name == "?" then
        local zones = { GetMapZones(c) }
        r.name = (zones and zones[z]) or r.name or "?"
    end
    r.hole = { x = mx, y = my, ax = mx, ay = my, ox = 0, oy = 0 }
    r.golfFly = nil
    r.golfDone = false
    if r.ball then r.ball.z = 0 end
    if not r.ball then r.golfActive = false end
    if r.strokes == nil then r.strokes = 0 end
    db.zones[zoneKey(c, z)] = r
    if c == self.state.c and z == self.state.z and self.NotifyChange then
        self:NotifyChange()
    end
    return true, r, r.hole
end

--[[ PlaceStoneTargetAt(c,z,mx,my) — поставить цель для камня кликом по карте. --]]
function SR:PlaceStoneTargetAt(c, z, mx, my)
    local zd = zoneData(c, z)
    if not zd then
        return false, "нет данных этой зоны на карте (приблизь карту до зоны)"
    end
    mx = tonumber(mx)
    my = tonumber(my)
    if not mx or not my then
        return false, "не удалось определить координаты на карте"
    end
    if mx < 0.01 then mx = 0.01 elseif mx > 0.99 then mx = 0.99 end
    if my < 0.01 then my = 0.01 elseif my > 0.99 then my = 0.99 end
    local r = self:GetRound(c, z, true)
    if c ~= self.state.c or z ~= self.state.z or not r.name or r.name == "?" then
        local zones = { GetMapZones(c) }
        r.name = (zones and zones[z]) or r.name or "?"
    end
    r.target = { x = mx, y = my }
    db.zones[zoneKey(c, z)] = r
    if c == self.state.c and z == self.state.z and self.NotifyChange then
        self:NotifyChange()
    end
    return true, r, r.target
end

--[[ pointSegDistYards(px,py, x1,y1, x2,y2, w,h) — расстояние в ярдах от точки
     P(px,py) до отрезка A(x1,y1)-B(x2,y2) на карте (координаты 0..1).
     Нужно ластику: клик по карте удаляет ближайший отрезок стены/горы,
     если до него <= 15 ярд. Проекция точки на отрезок параметром t
     клампится в [0,1], затем считается евклидово расстояние в ярдах.        --]]
local function pointSegDistYards(px, py, x1, y1, x2, y2, w, h)
    local ax, ay = (x1 - px) * w, (y1 - py) * h
    local bx, by = (x2 - px) * w, (y2 - py) * h
    local dx, dy = bx - ax, by - ay
    local len2 = dx * dx + dy * dy
    local t = 0
    if len2 > 1e-9 then
        t = -(ax * dx + ay * dy) / len2
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
    end
    local qx, qy = ax + dx * t, ay + dy * t
    return math.sqrt(qx * qx + qy * qy)
end

--[[ ClearObstacleDrafts() / FinishObstacleDraft() — работа с незаконченной
     линией стены/горы (r.obsDraft).
       ClearObstacleDrafts — убрать черновики во всех зонах (при смене инструмента).
       FinishObstacleDraft — завершить построение в текущей зоне (ПКМ / /sr3 obs finish),
       уже созданные отрезки остаются в r.obstacles.                          --]]
function SR:ClearObstacleDrafts()
    local any = false
    for _, r in pairs(db.zones) do
        if type(r) == "table" and r.obsDraft then
            r.obsDraft = nil
            any = true
        end
    end
    return any
end

function SR:FinishObstacleDraft()
    self:UpdatePosition(true)
    local st = self.state
    local had = false
    if st.valid then
        local r = self:GetRound(st.c, st.z, false)
        if r and r.obsDraft then
            r.obsDraft = nil
            had = true
        end
    end
    if self:ClearObstacleDrafts() then had = true end
    if self.NotifyChange then self:NotifyChange() end
    return had
end

--[[ PlaceObstacleAt(c,z,mx,my,kind) — поставить метку на карте.
     kind:
       "tree"     — мгновенно ставит точку-дерево (размер берётся из
                    cfg.treeSize и cfg.treeTall в момент отрисовки).
       "wall"     — строит ЛОМАНУЮ (полилинию) из отрезков:
       "mountain"    1-й клик создаёт черновик r.obsDraft (начальная точка);
                     каждый следующий клик добавляет отрезок от последней
                     точки к новой и сдвигает конец цепочки;
                     клик в пределах 10 ярд от старта (когда уже есть >=2
                     отрезка) замыкает контур ровно в стартовую точку и
                     очищает черновик; иначе цепочка продолжается.
     Возвращает: ok, round, obstacle(или nil для старта), status:
       "point" (дерево), "start" (начало линии), "segment" (отрезок),
       "closed" (контур замкнут).
     ВНИМАНИЕ: UI.lua рисует wall-отрезки как настоящие перспективные
     плоскости (wall_face.tga), а mountain-отрезки — цепочкой биллбордов.    --]]
function SR:PlaceObstacleAt(c, z, mx, my, kind)
    kind = string.lower(kind or "")
    if not OBSTACLE_KINDS[kind] then
        return false, "неизвестный тип препятствия: " .. tostring(kind) .. " (wall|mountain|tree)"
    end
    local zd = zoneData(c, z)
    if not zd then
        return false, "нет данных этой зоны на карте (приблизь карту до зоны)"
    end
    mx = tonumber(mx)
    my = tonumber(my)
    if not mx or not my then
        return false, "не удалось определить координаты на карте"
    end
    if mx < 0.01 then mx = 0.01 elseif mx > 0.99 then mx = 0.99 end
    if my < 0.01 then my = 0.01 elseif my > 0.99 then my = 0.99 end
    local r = self:GetRound(c, z, true)
    if c ~= self.state.c or z ~= self.state.z or not r.name or r.name == "?" then
        local zones = { GetMapZones(c) }
        r.name = (zones and zones[z]) or r.name or "?"
    end
    local function notify()
        db.zones[zoneKey(c, z)] = r
        if c == self.state.c and z == self.state.z and self.NotifyChange then
            self:NotifyChange()
        end
    end
    local function yd(ax, ay, bx, by)
        local de = (ax - bx) * zd.width
        local ds = (ay - by) * zd.height
        return math.sqrt(de * de + ds * ds)
    end
    if kind == "tree" then
        r.obstacles = r.obstacles or {}
        local id = (r.obsSeq or 0) + 1
        r.obsSeq = id
        local obs = {
            kind = kind, x = mx, y = my, id = id,
            size = tonumber(self.cfg.treeSize) or 100,
            tall = tonumber(self.cfg.treeTall) or 100,
        }
        r.obstacles[#r.obstacles + 1] = obs
        notify()
        return true, r, obs, "point"
    end
    -- walls and mountains are drawn by segments: first click starts a chain,
    -- every next click grows a continuous segment, clicking near the start closes the loop
    local draft = r.obsDraft
    if not draft or draft.kind ~= kind then
        r.obsDraft = { kind = kind, x = mx, y = my, startX = mx, startY = my, segs = 0 }
        notify()
        return true, r, nil, "start"
    end
    if yd(draft.x, draft.y, mx, my) < 2 then
        return false, "точка слишком близко к предыдущей"
    end
    local nearStart = yd(draft.startX, draft.startY, mx, my) <= 10
    local closed = false
    local ex, ey = mx, my
    if nearStart then
        if (draft.segs or 0) >= 2 then
            ex, ey = draft.startX, draft.startY
            closed = true
        else
            return false, "для замыкания контура нужна ещё хотя бы одна точка"
        end
    end
    if yd(draft.x, draft.y, ex, ey) < 2 then
        return false, "точка слишком близко к предыдущей"
    end
    r.obstacles = r.obstacles or {}
    local id = (r.obsSeq or 0) + 1
    r.obsSeq = id
    local seg = { kind = kind, x = draft.x, y = draft.y, x2 = ex, y2 = ey, id = id }
    r.obstacles[#r.obstacles + 1] = seg
    draft.segs = (draft.segs or 0) + 1
    if closed then
        r.obsDraft = nil
    else
        draft.x, draft.y = ex, ey
        r.obsDraft = draft
    end
    notify()
    return true, r, seg, closed and "closed" or "segment"
end

--[[ EraseObstacleAt(c,z,mx,my,radiusYd) — ластик для меток.
     Ищет ближайшую метку в радиусе (по умолчанию 15 ярд) и удаляет её:
       * для отрезка стены/горы считается расстояние до отрезка;
       * для точки-дерева/старой метки — расстояние до точки.
     Удаляется ближайшая подходящая метка.                                    --]]
function SR:EraseObstacleAt(c, z, mx, my, radiusYd)
    local zd = zoneData(c, z)
    if not zd then
        return false, "нет данных этой зоны на карте (приблизь карту до зоны)"
    end
    mx = tonumber(mx)
    my = tonumber(my)
    if not mx or not my then
        return false, "не удалось определить координаты на карте"
    end
    local r = self:GetRound(c, z, false)
    if not r or not r.obstacles or #r.obstacles == 0 then
        return false, "в этой зоне нет размеченных препятствий"
    end
    local rad = tonumber(radiusYd) or 15
    local bestI, bestD = nil, nil
    for i = 1, #r.obstacles do
        local o = r.obstacles[i]
        local d
        if o.x2 and o.y2 then
            d = pointSegDistYards(mx, my, o.x, o.y, o.x2, o.y2, zd.width, zd.height)
        else
            local dE = (o.x - mx) * zd.width
            local dS = (o.y - my) * zd.height
            d = math.sqrt(dE * dE + dS * dS)
        end
        if d <= rad and (not bestD or d < bestD) then
            bestD = d
            bestI = i
        end
    end
    if not bestI then
        return false, ("рядом нет препятствий (радиус %.0f ярд)"):format(rad)
    end
    local removed = table.remove(r.obstacles, bestI)
    db.zones[zoneKey(c, z)] = r
    if c == self.state.c and z == self.state.z and self.NotifyChange then
        self:NotifyChange()
    end
    return true, removed, #r.obstacles
end

--[[ ClearObstacles() — удалить все метки и черновик в текущей зоне. --]]
function SR:ClearObstacles()
    self:UpdatePosition(true)
    local st = self.state
    if not st.valid then
        return false, "нет координат игрока (нужен открытый мир, не инстанс)"
    end
    local r = self:GetRound(st.c, st.z, false)
    local n = (r and r.obstacles) and #r.obstacles or 0
    local hadDraft = r and r.obsDraft ~= nil
    if n == 0 and not hadDraft then
        return false, "в этой зоне нет размеченных препятствий"
    end
    if r then
        r.obstacles = {}
        r.obsDraft = nil
    end
    if self.NotifyChange then self:NotifyChange() end
    return true, n
end

--[[ PlaceCoin() — поставить монету в позиции игрока (обёртка над PlaceCoinAt). --]]
function SR:PlaceCoin()
    self:UpdatePosition(true)
    local st = self.state
    if not st.valid then
        return false, "нет координат игрока (нужен открытый мир, не инстанс)"
    end
    local ok, r, coin = self:PlaceCoinAt(st.c, st.z, st.px, st.py)
    if ok then
        r.name = zoneName()
        if self.NotifyChange then self:NotifyChange() end
    end
    return ok, r, coin
end

--[[ PlaceStone() — поставить камень в позиции игрока (режим stones, покоится). --]]
function SR:PlaceStone()
    self:UpdatePosition(true)
    local st = self.state
    if not st.valid then
        return false, "нет координат игрока (нужен открытый мир, не инстанс)"
    end
    local r = self:GetRound(st.c, st.z, true)
    r.name = zoneName()
    r.stone = { x = st.px, y = st.py, vE = 0, vS = 0 }
    r.stoneActive = false
    r.stoneDone = false
    db.zones[st.key] = r
    if self.NotifyChange then self:NotifyChange() end
    return true, r, r.stone
end

--[[ PlaceStoneTarget() — поставить цель для камня в позиции игрока. --]]
function SR:PlaceStoneTarget()
    self:UpdatePosition(true)
    local st = self.state
    if not st.valid then
        return false, "нет координат игрока (нужен открытый мир, не инстанс)"
    end
    local r = self:GetRound(st.c, st.z, true)
    r.name = zoneName()
    r.target = { x = st.px, y = st.py }
    db.zones[st.key] = r
    if self.NotifyChange then self:NotifyChange() end
    return true, r, r.target
end

--[[ StartRound() — запустить раунд в текущем режиме.
       coins:  все монеты взводятся (armed=true), active=true.
       stones: проверяет наличие камня и цели и что камень ещё не у цели,
               включает stoneActive=true (толкание).
       golf:   проверяет мяч и лунку (и что мяч не в лунке), включает
               golfActive=true (можно бить).
     До StartRound настройка безопасна: подбор/толкание/удары не работают.   --]]
function SR:StartRound()
    self:UpdatePosition(true)
    local st = self.state
    if not st.valid then
        return false, "нет координат игрока (нужен открытый мир, не инстанс)"
    end
    local mode = self.cfg.mode or "coins"
    local r = self:GetRound(st.c, st.z, true)
    r.name = zoneName()
    if mode == "stones" then
        if not r.stone then
            return false, "нет камня — поставь «Камень здесь» или /sr3 stone"
        end
        if not r.target then
            return false, "нет цели — поставь «Цель здесь» или /sr3 stonetarget"
        end
        if r.stoneActive then
            return false, "камень уже катится"
        end
        local w, h = st.width, st.height
        local dE = (r.stone.x - r.target.x) * w
        local dS = (r.stone.y - r.target.y) * h
        local gd = math.sqrt(dE * dE + dS * dS)
        if gd <= (self.cfg.stoneGoalR or 2.5) then
            return false, "камень уже у цели — переставь цель или камень"
        end
        r.stoneActive = true
        r.stoneDone = false
        r.stone.vE, r.stone.vS = 0, 0
        st.beepTimer = 0
        if self.NotifyChange then self:NotifyChange() end
        return true, r, "камень готов — подойди и толкай его к цели!"
    end
    if mode == "golf" then
        if not r.ball then
            return false, "нет мяча — поставь «Мяч здесь» или /sr3 golfball"
        end
        if not r.hole then
            return false, "нет лунки — сгенерируй «Лунку» или /sr3 golfhole"
        end
        if r.golfActive then
            return false, "игра уже идёт"
        end
        r.golfActive = true
        r.golfDone = false
        r.golfFly = nil
        r.strokes = 0
        st.beepTimer = 0
        self:CancelSwing()
        if self.NotifyChange then self:NotifyChange() end
        return true, r, "гольф: подойди к мячу, жми «Удар» (1-е нажатие — сила, 2-е — удар)!"
    end
    r.coins = r.coins or {}
    r.collected = r.collected or {}
    if r.active then
        return false, "игра уже идёт"
    end
    if #r.coins == 0 then
        if #r.collected > 0 then
            return false, "раунд уже пройден — /sr3 reset или /sr3 spawn"
        end
        return false, "нет монет — поставь /sr3 place, отметь на карте или сгенерируй /sr3 spawn"
    end
    r.active = true
    st.beepTimer = 0
    self:CheckPickups()
    if self.NotifyChange then self:NotifyChange() end
    return true, r, ("игра началась! Монет в раунде: %d."):format(r.total or 0)
end

--[[ ResetRound() — очистить раунд текущего режима в текущей зоне.
     Монеты: пустой список; камни: камень+цель; гольф: мяч+лунка+полёт+удары.
     Размеченные препятствия (r.obstacles) НЕ трогаются — они привязаны к зоне. --]]
function SR:ResetRound()
    self:UpdatePosition(true)
    local st = self.state
    if not st.valid then return false, "нет координат игрока" end
    local r = self:GetRound(st.c, st.z, true)
    r.name = zoneName()
    if (self.cfg.mode or "coins") == "stones" then
        r.stone = nil
        r.target = nil
        r.stoneActive = false
        r.stoneDone = false
    elseif (self.cfg.mode or "coins") == "golf" then
        r.ball = nil
        r.hole = nil
        r.golfActive = false
        r.golfDone = false
        r.golfFly = nil
        r.strokes = 0
        self:CancelSwing()
    else
        r.coins = {}
        r.collected = {}
        r.total = 0
        r.active = false
    end
    db.zones[st.key] = r
    if self.NotifyChange then self:NotifyChange() end
    return true
end

--[[ SetHUD(on) — показать/скрыть весь аддон (очки + панели).
     При показе вызывает OnHUDShown (UI обновляет позицию и панель).        --]]
function SR:SetHUD(on)
    self.db.hud = on and true or false
    if self.HUD then
        if self.db.hud then
            self.HUD:Show()
            if self.OnHUDShown then self:OnHUDShown() end
        else
            self.HUD:Hide()
        end
    end
    if self.NotifyChange then self:NotifyChange() end
end

function SR:ToggleHUD()
    self:SetHUD(not self.db.hud)
end

local function statusLine()
    local st = SR.state
    if not st.valid then
        return "нет координат (инстанс/транспорт/загрузка)"
    end
    return ("зона %s (c%d z%d), map %.4f %.4f, facing %s, зона %.0f x %.0f ярд"):format(
        zoneName(), st.c, st.z, st.px, st.py, tostring(GetPlayerFacing()),
        st.width or 0, st.height or 0)
end

--[[ NUM_OPTS — таблица «команда → ключ cfg» для числовых настроек.
     Любая команда вида "/sr3 <cmd>" без аргумента печатает текущее значение,
     с числовым аргументом — записывает и вызывает NotifyChange (UI обновляет
     ползунки/кнопки). Специальные клампы применяются в HandleCommand ниже.    --]]
local NUM_OPTS = {
    fov = "fov", eye = "eye", pickup = "pickup",
    showdist = "showDist", soundrange = "soundRange", wall = "wallDist",
    coinsize = "coinSize", coinheight = "coinHeight",
    spawnmin = "spawnMin", spawnmax = "spawnMax",
    count = "spawnCount", rate = "updateRate", posrate = "posRate",
    spawnzone = "spawnZoneWide", mapmode = "mapClick",
    pushdist = "pushDist", stonesize = "stoneSize", stonefriction = "stoneFriction",
    stonegoal = "stoneGoalR", targetdist = "targetDist",
    golfmin = "golfShotMin", golfmax = "golfShotMax", golfballsize = "golfBallSize",
    golfradius = "golfHoleR", golfhit = "golfHitDist", golfswing = "golfSwingTime",
    golfballdist = "golfBallDist", golfangle = "golfAngle", golfgravity = "golfGravity",
    holering = "holeRingSize",
    runes = "groundRunes", runesize = "runeSize", runesquash = "runeSquash",
    runealpha = "runeAlpha", runelerp = "runeLerp",
    grid = "sceneGrid", grass = "sceneGrass",
    obsdist = "obstacleDist",
    greenbg = "greenBg", transparency = "glassTransparency", glassopacity = "glassTransparency",
    treesize = "treeSize", treetall = "treeTall",
}

local SURFACES = { grass = "Трава", dirt = "Земля", sand = "Песок", snow = "Снег", stone = "Камень" }
local GRID_STYLES = { lines = "Линии", synthwave = "Синтвейв", hex = "Гексы", diamond = "Ромбы" }

--[[ HandleCommand(msg) — разбор всех слеш-команд /sr3 (см. /sr3 help).
     Кратко:
       on/off/toggle     — показать/скрыть очки-аддон
       mode [coins|stones|golf] — режим
       coins: spawn [N], place, start, reset, pickup/showdist...
       stones: stone, stonetarget, start, reset...
       golf: golfhole, holehere, golfball, hit, start, reset...
       карта: mapmode, obs wall|mountain|tree|erase|finish|off|clear, obsdist,
              treesize, treetall
       очки: glassreset, glass, greenbg, transparency, surface, gridstyle,
              grid, grass, glassopacity...
       прочее: status, help, числовые опции из NUM_OPTS
     Все действия изменяют данные в Core; UI подхватывает изменения через
     NotifyChange/NotifyChange-хук и обновляет панели и рендер.               --]]
function SR:HandleCommand(msg)
    msg = msg or ""
    local cmd, rest = string.match(msg, "^%s*(%S*)%s*(.-)%s*$")
    cmd = string.lower(cmd or "")
    if cmd == "" or cmd == "toggle" then
        self:ToggleHUD()
        print("|cff00ff96SquidRun3|r HUD " .. (self.db.hud and "включён" or "выключен"))
    elseif cmd == "on" then
        self:SetHUD(true)
    elseif cmd == "off" then
        self:SetHUD(false)
    elseif cmd == "glassreset" then
        self.cfg.glassWf, self.cfg.glassHf = 0.5, 0.5
        self.cfg.glassXf, self.cfg.glassYf = 0, 0
        if self.NotifyChange then self:NotifyChange() end
        print("|cff00ff96SquidRun3|r очки возвращены в центр (размер 50% x 50%)")
    elseif cmd == "glass" then
        print(("|cff00ff96SquidRun3|r очки: %.2f x %.2f экрана, смещение %.2f, %.2f; зелёный фон: %s; прозрачность: %d%%; поверхность: %s"):format(
            tonumber(self.cfg.glassWf) or 0.5, tonumber(self.cfg.glassHf) or 0.5,
            tonumber(self.cfg.glassXf) or 0, tonumber(self.cfg.glassYf) or 0,
            ((tonumber(self.cfg.greenBg) or 0) ~= 0) and "вкл" or "выкл",
            math.floor(tonumber(self.cfg.glassTransparency) or 0),
            SURFACES[self.cfg.surface] or tostring(self.cfg.surface)))
    elseif cmd == "gridstyle" or cmd == "mesh" then
        local s = string.lower(rest or "")
        s = string.gsub(s, "%s+", "")
        if s == "" then
            print("|cff00ff96SquidRun3|r сетка плоскости: " .. (GRID_STYLES[self.cfg.gridStyle] or tostring(self.cfg.gridStyle or "?")))
        elseif GRID_STYLES[s] then
            self.cfg.gridStyle = s
            if self.NotifyChange then self:NotifyChange() end
            print("|cff00ff96SquidRun3|r сетка плоскости: " .. GRID_STYLES[s])
        else
            print("|cff00ff96SquidRun3|r /sr3 gridstyle lines|synthwave|hex|diamond")
        end
    elseif cmd == "surface" or cmd == "ground" then
        local s = string.lower(rest or "")
        s = string.gsub(s, "%s+", "")
        if s == "" then
            print("|cff00ff96SquidRun3|r поверхность земли: " .. (SURFACES[self.cfg.surface] or tostring(self.cfg.surface or "?")))
        elseif SURFACES[s] then
            self.cfg.surface = s
            if self.NotifyChange then self:NotifyChange() end
            print("|cff00ff96SquidRun3|r поверхность земли: " .. SURFACES[s])
        else
            print("|cff00ff96SquidRun3|r /sr3 surface grass|dirt|sand|snow|stone")
        end
    elseif cmd == "obs" or cmd == "obstacle" or cmd == "wall" or cmd == "mountain" or cmd == "tree" then
        local t
        if cmd == "obs" or cmd == "obstacle" then
            t = string.lower(rest or "")
            t = string.gsub(t, "%s+", "")
        else
            t = cmd
        end
        if t == "" then
            local cur = self.cfg.obstacleTool
            print("|cff00ff96SquidRun3|r инструмент меток: " .. ((cur and cur ~= "") and (OBSTACLE_KINDS[cur] or cur) or "выкл"))
        elseif t == "off" or t == "0" then
            self:ClearObstacleDrafts()
            self.cfg.obstacleTool = ""
            if self.NotifyChange then self:NotifyChange() end
            print("|cff00ff96SquidRun3|r инструмент меток выключен — клик по карте снова ставит объекты текущего режима")
        elseif t == "finish" or t == "stop" then
            local had = self:FinishObstacleDraft()
            if had then
                print("|cff00ff96SquidRun3|r построение линии завершено")
            else
                print("|cff00ff96SquidRun3|r незаконченной линии нет")
            end
        elseif t == "clear" then
            self:ClearObstacleDrafts()
            local ok, res = self:ClearObstacles()
            if self.NotifyChange then self:NotifyChange() end
            if ok then
                print(("|cff00ff96SquidRun3|r препятствия в зоне удалены (%d шт.)"):format(res))
            else
                print("|cff00ff96SquidRun3|r " .. tostring(res))
            end
        elseif t == "wall" or t == "mountain" or t == "tree" or t == "erase" then
            self:ClearObstacleDrafts()
            self.cfg.obstacleTool = t
            if self.NotifyChange then self:NotifyChange() end
            local label = (t == "erase") and "удаление препятствия" or (OBSTACLE_KINDS[t] or t)
            if t == "wall" or t == "mountain" then
                print("|cff00ff96SquidRun3|r инструмент меток: " .. label .. ". Клик 1 — начало линии, клик 2 — отрезок, дальше продолжай; клик у первой точки — замкнуть контур; ПКМ — завершить.")
            elseif t == "erase" then
                print("|cff00ff96SquidRun3|r инструмент меток: ластик — кликай по карте рядом с препятствием")
            else
                print("|cff00ff96SquidRun3|r инструмент меток: " .. label .. ". Кликай по карте, чтобы сажать; размер — ползунками «Размер деревьев» и «Деревья вверх».")
            end
        else
            print("|cff00ff96SquidRun3|r /sr3 obs wall|mountain|tree|erase|finish|off|clear")
        end
    elseif cmd == "mode" then
        local ok, res = self:SetMode(rest or "")
        if ok then
            print("|cff00ff96SquidRun3|r режим: " .. tostring(res))
        else
            print("|cff00ff96SquidRun3|r " .. tostring(res))
        end
    elseif cmd == "golfhole" or cmd == "hole" then
        local ok, res, hole = self:GenGolfHole()
        if ok then
            print(("|cff00ff96SquidRun3|r лунка сгенерирована на карте: %.3f, %.3f. Поставь мяч /sr3 golfball и жми «Начать». Точная подстройка — ползунками «Лунка X/Y»."):format(hole.x, hole.y))
        else
            print("|cff00ff96SquidRun3|r " .. tostring(res))
        end
    elseif cmd == "holehere" or cmd == "placehole" then
        local ok, res, hole = self:PlaceGolfHole()
        if ok then
            print(("|cff00ff96SquidRun3|r лунка установлена здесь: %.4f, %.4f. Подправь её ползунками «Лунка X/Y» (±15 ярд, шаг 0.25). Поставь мяч /sr3 golfball и жми «Начать»."):format(hole.x, hole.y))
        else
            print("|cff00ff96SquidRun3|r " .. tostring(res))
        end
    elseif cmd == "golfball" or cmd == "ball" then
        local ok, res = self:PlaceGolfBall()
        if ok then
            print(("|cff00ff96SquidRun3|r мяч поставлен в %.4f, %.4f. Жми «Начать» или /sr3 start."):format(res.ball.x, res.ball.y))
        else
            print("|cff00ff96SquidRun3|r " .. tostring(res))
        end
    elseif cmd == "hit" or cmd == "swing" then
        local ok, msgOut = self:SwingOrHit()
        print("|cff00ff96SquidRun3|r " .. tostring(ok and msgOut or msgOut))
    elseif cmd == "stone" or cmd == "stonehere" then
        local ok, res = self:PlaceStone()
        if ok then
            print(("|cff00ff96SquidRun3|r камень поставлен в %.4f, %.4f. Теперь поставь цель: /sr3 stonetarget, затем «Начать»."):format(res.stone.x, res.stone.y))
        else
            print("|cff00ff96SquidRun3|r " .. tostring(res))
        end
    elseif cmd == "stonetarget" or cmd == "target" then
        local ok, res = self:PlaceStoneTarget()
        if ok then
            print(("|cff00ff96SquidRun3|r цель отмечена в %.4f, %.4f. Нажми «Начать» или /sr3 start."):format(res.target.x, res.target.y))
        else
            print("|cff00ff96SquidRun3|r " .. tostring(res))
        end
    elseif cmd == "spawn" or cmd == "gen" then
        local ok, res = self:SpawnCoins(rest ~= "" and tonumber(rest) or nil)
        if ok then
            local zoneWide = (self.cfg.spawnZoneWide == nil) or (self.cfg.spawnZoneWide ~= 0)
            local where = zoneWide and "по всей карте зоны" or ("вокруг тебя, радиус " .. tostring(self.cfg.spawnMin) .. "–" .. tostring(self.cfg.spawnMax) .. " ярд")
            print(("|cff00ff96SquidRun3|r сгенерировано %d монет %s «%s». Нажми «Начать» или /sr3 start."):format(res.total, where, res.name or "?"))
        else
            print("|cff00ff96SquidRun3|r " .. tostring(res))
        end
    elseif cmd == "place" or cmd == "add" or cmd == "put" then
        local ok, res, coin = self:PlaceCoin()
        if ok then
            print(("|cff00ff96SquidRun3|r монета #%d поставлена в %.4f, %.4f (всего в раунде %d). Отойди и вернись, чтобы собрать; старт — «Начать» или /sr3 start."):format(coin.id, coin.x, coin.y, res.total or 0))
        else
            print("|cff00ff96SquidRun3|r " .. tostring(res))
        end
    elseif cmd == "start" or cmd == "begin" or cmd == "go" then
        local ok, res, msgOut = self:StartRound()
        if ok then
            print("|cff00ff96SquidRun3|r " .. tostring(msgOut))
        else
            print("|cff00ff96SquidRun3|r " .. tostring(res))
        end
    elseif cmd == "reset" then
        local ok, res = self:ResetRound()
        print("|cff00ff96SquidRun3|r " .. (ok and "раунд очищен" or tostring(res)))
    elseif cmd == "status" then
        print("|cff00ff96SquidRun3|r " .. statusLine())
        local r = self.state.valid and db.zones[self.state.key]
        if r then
            if (self.cfg.mode or "coins") == "stones" then
                print(("  камень: %s, цель: %s, катится: %s"):format(
                    r.stone and ("%.4f, %.4f"):format(r.stone.x, r.stone.y) or "нет",
                    r.target and ("%.4f, %.4f"):format(r.target.x, r.target.y) or "нет",
                    tostring(r.stoneActive == true)))
            elseif (self.cfg.mode or "coins") == "golf" then
                print(("  мяч: %s, лунка: %s, идёт: %s, ударов: %s"):format(
                    r.ball and ("%.4f, %.4f"):format(r.ball.x, r.ball.y) or "нет",
                    r.hole and ("%.4f, %.4f"):format(r.hole.x, r.hole.y) or "нет",
                    tostring(r.golfActive == true), tostring(r.strokes or 0)))
            else
                print(("  монеты: осталось %d, собрано %d из %d, активен: %s"):format(#r.coins, #r.collected, r.total or 0, tostring(r.active == true)))
            end
        end
    elseif cmd == "help" then
        print("|cff00ff96SquidRun3|r команды (версия в очках /sr3):")
        print("  /sr3 — вкл/выкл HUD")
        print("  /sr3 mode [coins|stones|golf] — переключить режим (монеты / камни / гольф)")
        print("  КАМНИ: /sr3 stone — поставить камень здесь, /sr3 stonetarget — поставить цель здесь")
        print("  ГОЛЬФ: /sr3 golfhole — случайная лунка на карте, /sr3 holehere — поставить лунку здесь")
        print("  ГОЛЬФ: /sr3 golfball — поставить мяч здесь, /sr3 hit — удар (1-е нажатие — шкала силы, 2-е — удар)")
        print("  ГОЛЬФ: после установки лунки двигай её ползунками «Лунка X/Y» в панели (шаг 0.25 ярда)")
        print("  ГОЛЬФ: /sr3 golfswing <сек> (2), /sr3 golfhit <ярды> (5), /sr3 golfmin <ярд> (1), /sr3 golfmax <ярд> (100)")
        print("  ГОЛЬФ: /sr3 golfangle <град> (45; 5–85 — выше/ниже траектория), /sr3 golfgravity <ярд/с²> (30), /sr3 golfballdist <ярды> (100)")
        print("  ГОЛЬФ: /sr3 golfradius <ярды> (20, минимум 20 — радиус зачёта), /sr3 holering <ярды> (20 — видимый диаметр кольца лунки)")
        print("  МОНЕТЫ: /sr3 spawn [N] — закинуть N монет по всей карте зоны (по умолч. 15–30)")
        print("  /sr3 spawnzone <0|1> — 1: по всей зоне (вкл), 0: вокруг игрока")
        print("  /sr3 place — поставить монету в текущей точке (запомнит координаты)")
        print("  /sr3 mapmode <0|1> — 1: клик по карте ставит объект текущего режима (монеты/лунки/цель), 0: только Ctrl+клик")
        print("  КАРТА-МЕТКИ: кнопки «Стена/Гора/Дерево/Ластик/Очистить/Выкл» в панели «Метки и очки» (или /sr3 obs ...)")
        print("  СТЕНЫ/ГОРЫ: клик 1 — начало линии, клик 2 — отрезок, далее продолжение; клик у первой точки — замкнуть; ПКМ или /sr3 obs finish — завершить")
        print("  ДЕРЕВЬЯ: /sr3 treesize <50..300%> (100) и /sr3 treetall <100..300%> (100) — размер и вытягивание вверх; клик по карте сажает дерево")
        print("  /sr3 obsdist <ярды> (200) — дальность отрисовки меток-препятствий в очках")
        print("  ОЧКИ: кнопка «Настроить очки» — тяни внутри очков для перемещения, «Размер» — растянуть; «Сброс очков» / /sr3 glassreset")
        print("  ОЧКИ: /sr3 glass — показать позицию/размер зоны очков")
        print("  /sr3 start — начать игру (сбор/толкание не идёт до старта), /sr3 reset — очистить раунд")
        print("  /sr3 status — координаты и статистика")
        print("  /sr3 rate <Гц> (60), /sr3 posrate <Гц> (30) — частота отрисовки и обновления координат")
        print("  /sr3 showdist <ярды> (8, ползунок до 500), /sr3 soundrange <ярды> (12), /sr3 pickup <ярды> (5)")
        print("  /sr3 pushdist <ярды> (2), /sr3 stonefriction <ярд/с²> (4.5), /sr3 stonegoal <ярды> (2.5)")
        print("  /sr3 targetdist <ярды> (25), /sr3 stonesize <ярды> (1.8), /sr3 wall <ярды> (0)")
        print("  /sr3 fov <град> (90), /sr3 eye <ярды> (1.8), /sr3 coinsize <ярды> (0.9), /sr3 coinheight <ярды> (1.1)")
        print("  /sr3 spawnmin <ярды>, /sr3 spawnmax <ярды>, /sr3 count <N> (0 = 15–30)")
        print("  2.5D РУНЫ НА ЗЕМЛЕ: /sr3 runes <0|1> (1), /sr3 runesize <ярды> (1.6), /sr3 runesquash <0..1> (0.45)")
        print("  /sr3 runealpha <0..1> (0.85), /sr3 runelerp <скор> (18; 0 = без сглаживания)")
        print("  ОЧКИ: кнопки «Зелёный фон» (вкл/выкл плотный фон грунта) и «Поверхность» (Трава/Земля/Песок/Снег/Камень)")
        print("  ОЧКИ: ползунок «Прозрачность фона» 0–100%; команды /sr3 greenbg <0|1>, /sr3 transparency <0..100>, /sr3 surface grass|dirt|sand|snow|stone")
        print("  ОЧКИ: кнопка «Сетка: ...» или /sr3 gridstyle lines|synthwave|hex|diamond — стиль разметки плоскости")
        print("  ОЧКИ: /sr3 grid <0|1> (1 — сетка пола в линзе), /sr3 grass <0|1> (1 — травка на плоскости)")
        print("  ОЧКИ: в бою стекло, сетка, травка и метки автоматически отключаются; после боя возвращаются")
        print("  ОЧКИ: «Стоп» в панели снимает очки; при следующем входе/перезагрузке очки появляются снова")
    elseif NUM_OPTS[cmd] then
        local val = tonumber(rest)
        if not val then
            print("|cff00ff96SquidRun3|r " .. cmd .. " = " .. tostring(self.cfg[NUM_OPTS[cmd]]))
        else
            if NUM_OPTS[cmd] == "golfHoleR" and val < 20 then val = 20 end
            if NUM_OPTS[cmd] == "holeRingSize" and val < 2 then val = 2 end
            if NUM_OPTS[cmd] == "greenBg" then val = (val ~= 0) and 1 or 0 end
            if NUM_OPTS[cmd] == "glassTransparency" then
                if val < 0 then val = 0 elseif val > 100 then val = 100 end
            end
            if NUM_OPTS[cmd] == "treeSize" then
                if val < 50 then val = 50 elseif val > 300 then val = 300 end
            end
            if NUM_OPTS[cmd] == "treeTall" then
                if val < 100 then val = 100 elseif val > 300 then val = 300 end
            end
            self.cfg[NUM_OPTS[cmd]] = val
            print(("|cff00ff96SquidRun3|r %s = %s"):format(NUM_OPTS[cmd], tostring(val)))
            if self.NotifyChange then self:NotifyChange() end
        end
    else
        print("|cff00ff96SquidRun3|r неизвестная команда, см. /sr3 help")
    end
end

SLASH_SQUIDRUN31 = "/sr3"
SLASH_SQUIDRUN32 = "/squidrun3"
SLASH_SQUIDRUN33 = "/sr35d"
SlashCmdList["SQUIDRUN3"] = function(msg)
    SR:HandleCommand(msg)
end

--[[ Главный тикер аддона (OnUpdate).
     Разделяет частоты, чтобы не грузить клиент:
       * каждый кадр: UpdateSound (пищалка) и UpdateSwing (шкала силы);
       * posRate Гц (30): UpdatePosition (опрос координат/физика) и
         UpdateMapPins (маркеры на мировой карте);
       * updateRate Гц (60): RenderFrame (весь 2.5D-рендер в UI.lua).
     Аккумуляторы accPos/accRender копят elapsed и срабатывают по порогу.     --]]
local ticker = CreateFrame("Frame")
local accPos, accRender = 0, 0
ticker:SetScript("OnUpdate", function(_, elapsed)
    local cfg = SR.cfg
    SR:UpdateSound(elapsed)
    SR:UpdateSwing(elapsed)
    accPos = accPos + elapsed
    local posDt = 1 / math.max(cfg.posRate or 30, 1)
    if accPos >= posDt then
        accPos = 0
        SR:UpdatePosition(false)
        if SR.UpdateMapPins then SR:UpdateMapPins() end
    end
    accRender = accRender + elapsed
    local renderDt = 1 / math.max(cfg.updateRate or 60, 1)
    if accRender >= renderDt then
        accRender = 0
        if SR.RenderFrame then SR:RenderFrame() end
    end
end)
