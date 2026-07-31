-- ============================================================================
-- 星核收集 (Star Core Collector)  —  创新版
-- 纯 NanoVG 渲染的休闲游戏，支持横竖屏切换 + 激励广告 + 内购商店
--   玩法：移动底部收集器接住下落星核（+分/连击），躲开炸弹（-1 命）
--   创新机制：
--     · 黄金星核  → 5 分
--     · 护盾道具  → 抵挡一次炸弹（收集器出现光环）
--     · 冰冻道具  → 4.5s 全场下落减速 40%（子弹时间）
--     · FEVER 狂热 → 连击达 12 触发 6s，分数翻倍 + 彩虹光效
--     · 横向摆动  → 部分星核走正弦曲线下落，不再是直上直下
--   商业化：
--     · 广告  → sdk:ShowRewardVideoAd（桌面端引擎自动走 FakeAd 模拟）
--     · 商店  → urhox-libs/Shop（IAP，需在 TapTap 客户端内购买）
--   状态：menu -> playing -> gameover
--   输入：鼠标移动 / 触摸拖动 / 键盘 ←→·A D / 手机重力感应 控制收集器；点击/空格 开始或重玩
-- ============================================================================

require "LuaScripts/Utilities/Sample"

-- 内购商店（IAP）；桌面端无配置时 getProducts 返回 nil，购买会优雅提示
local Shop = require("urhox-libs/Shop")

-- sdk 由 UrhoX 宿主在运行时注入，当前 EmmyLua 声明尚未覆盖该全局对象
---@diagnostic disable-next-line: undefined-global
local runtimeSdk = sdk

-- 触摸控制器（含加速度计/重力感应；桌面端 Enable/读取均为安全空操作）
local TouchController = require("urhox-libs.Input.TouchController")

local nvg = nil

-- ----------------------------------------------------------------------------
-- 配置
-- ----------------------------------------------------------------------------
-- 设计分辨率随方向切换：竖屏 450x800，横屏 800x450
local DW, DH = 450, 800
local BASE_P = { w = 450, h = 800 }
local BASE_L = { w = 800, h = 450 }

-- NanoVG 模式 A：系统逻辑分辨率映射到固定设计坐标
local physW, physH = 0, 0
local dpr = 1.0
local logicalW, logicalH = DW, DH
local renderScale = 1.0
local screenDesignW, screenDesignH = DW, DH
local designOffsetX, designOffsetY = 0, 0

local CONFIG = {
    title       = "星核收集",
    startLives  = 3,
    catcherW    = 96,
    catcherH    = 26,
    baseFall    = 170,
    baseSpawn   = 1.05,
    -- 生成权重（总和不一定要为 1，star 取剩余）
    pBomb       = 0.20,
    pGold       = 0.11,
    pShield     = 0.06,
    pFreeze     = 0.06,
    -- 特殊状态时长
    freezeDur   = 4.5,
    feverDur    = 6,
    feverCombo  = 12,          -- 连击达到即触发 FEVER
    freezeFactor= 0.40,        -- 冰冻时下落速度系数
    -- 控制：键盘 / 重力感应
    keyboardSpeed   = 540,     -- 键盘移动速度 (px/s)
    gravitySpeed    = 560,     -- 重力感应移动速度 (px/s，由倾斜比例驱动)
    gravityDeadZone = 0.12,    -- 重力死区（平放噪声过滤）
    gravitySensitivity = 1.6,  -- 重力灵敏度（结果 clamp 到 [-1,1]）
    gravityInvertX  = false,   -- 若设备左右相反（个别机型/iOS）则置 true
    tiltControl     = false,    -- 体感(重力)控制默认关闭：避免闲置时板子被轻微倾斜拉向一侧而“卡在左边”
}

-- ----------------------------------------------------------------------------
-- 运行时状态
-- ----------------------------------------------------------------------------
local state      = "menu"      -- menu / playing / gameover
local time       = 0
local score      = 0
local highScore  = 0
local lives      = CONFIG.startLives
local combo      = 0
local bestCombo  = 0
local shake      = 0
local flash      = 0

local shield      = false      -- 护盾是否激活
local freezeTimer = 0          -- 冰冻剩余时间 (s)
local feverTimer  = 0          -- FEVER 剩余时间 (s)

local catcher    = { x = DW / 2, targetX = DW / 2 }
local catcherY   = DH - 80     -- 收集器中心 Y（随方向计算）
local items      = {}          -- 下落物
local particles  = {}
local stars      = {}
local spawnTimer = 0

-- 商业化 / UI 状态
local coins      = 0           -- 星核币（看广告/内购获得）
local forcedOrient = nil       -- nil=自动, "portrait", "landscape"
local storeOpen  = false       -- 商店面板是否打开
local buttons    = {}          -- 当前帧可点击区域（设计坐标）
local toast      = { text = "", t = 0 }

-- ----------------------------------------------------------------------------
-- 工具函数
-- ----------------------------------------------------------------------------
local function clamp(v, lo, hi)
    if v < lo then return lo elseif v > hi then return hi else return v end
end

-- 难度随分数递增
local function fallSpeed()
    return CONFIG.baseFall + math.min(score * 6, 320)
end
local function spawnInterval()
    return math.max(0.42, CONFIG.baseSpawn - score * 0.012)
end

local function RecalcLayout()
    local graphics = GetGraphics()
    physW, physH = graphics:GetWidth(), graphics:GetHeight()
    dpr = graphics:GetDPR()
    logicalW, logicalH = physW / dpr, physH / dpr

    -- 方向：默认按屏幕宽高比自动判断，forcedOrient 可强制
    local landscape = logicalW > logicalH
    if forcedOrient == "portrait" then landscape = false
    elseif forcedOrient == "landscape" then landscape = true end

    if landscape then DW, DH = BASE_L.w, BASE_L.h
    else DW, DH = BASE_P.w, BASE_P.h end

    renderScale = math.min(logicalW / DW, logicalH / DH)
    screenDesignW, screenDesignH = logicalW / renderScale, logicalH / renderScale
    designOffsetX = (screenDesignW - DW) * 0.5
    designOffsetY = (screenDesignH - DH) * 0.5

    -- 收集器贴近底部（横屏留白略少）
    catcherY = DH - (landscape and 70 or 80)
end

-- 读取指针位置（优先触摸，其次鼠标），并换算到设计坐标
local function pointerPos()
    local px, py = nil, nil
    if input.numTouches > 0 then
        local touch = input:GetTouch(0)
        if touch then px, py = touch.position.x, touch.position.y end
    end
    if px == nil then
        px, py = input.mousePosition.x, input.mousePosition.y
    end
    return {
        x = px / dpr / renderScale - designOffsetX,
        y = py / dpr / renderScale - designOffsetY,
    }
end

-- 仅取 X（收集器只跟随水平方向）
local function pointerX()
    return pointerPos().x
end

-- 收集器控制：键盘 > 触摸拖动 > 桌面鼠标 > 体感(重力)
-- 关键修复：触摸拖动“持续生效并记住目标”，松手后停在手指最后位置，
--   不再把控制权交回体感，避免轻微倾斜把板子持续拉向一侧（表现为“卡在左边”）。
--   体感(重力)默认关闭（CONFIG.tiltControl=false），仅在玩家主动开启时作为无触摸时的辅助。

-- 控制校准状态（模块级）
local lastMouseX = nil          -- 桌面端上一帧鼠标 raw x；仅在鼠标移动时跟随
local gravityCalSamples = {}    -- 重力横向基线校准采样
local gravityBaseX = 0          -- 重力横向基线（以“开启体感时的握持角度”为中性）

local function updateCatcher(dt)
    local lo, hi = CONFIG.catcherW / 2, DW - CONFIG.catcherW / 2
    catcher.targetX = clamp(catcher.targetX, lo, hi)

    -- 1) 键盘方向（← → 或 A D），桌面端最高优先
    local kdir = 0
    if input:GetKeyDown(KEY_LEFT)  or input:GetKeyDown(KEY_A) then kdir = kdir - 1 end
    if input:GetKeyDown(KEY_RIGHT) or input:GetKeyDown(KEY_D) then kdir = kdir + 1 end
    if kdir ~= 0 then
        catcher.x = clamp(catcher.x + kdir * CONFIG.keyboardSpeed * dt, lo, hi)
        catcher.targetX = catcher.x
        return
    end

    -- 2) 触摸拖动：移动端主控制。跟随手指并记住目标，松手后停在原地（不回落）
    if input.numTouches > 0 then
        local target = clamp(pointerX(), lo, hi)
        catcher.targetX = target
        catcher.x = catcher.x + (target - catcher.x) * math.min(1, dt * 16)
        return
    end

    -- 3) 桌面鼠标：仅在“真正移动”时跟随，避免初始 mousePosition(0,0) 把板子拉到左边
    local mx = input.mousePosition.x
    if lastMouseX ~= nil and math.abs(mx - lastMouseX) > 0.5 then
        local target = clamp(pointerX(), lo, hi)
        catcher.targetX = target
        catcher.x = catcher.x + (target - catcher.x) * math.min(1, dt * 16)
    end
    lastMouseX = mx

    -- 4) 体感（重力）控制：默认关闭；开启后仅在“无触摸”时作为辅助，不与触摸争抢
    if CONFIG.tiltControl and TouchController.IsAccelerometerAvailable() then
        local ax = TouchController.ReadAccelerometer()   -- 横向倾斜 -1..+1
        if CONFIG.gravityInvertX then ax = -ax end
        if #gravityCalSamples < 30 then
            gravityCalSamples[#gravityCalSamples + 1] = ax
            if #gravityCalSamples == 30 then
                local s = 0
                for _, v in ipairs(gravityCalSamples) do s = s + v end
                gravityBaseX = s / 30
            end
        end
        local dev = ax - gravityBaseX
        if math.abs(dev) <= CONFIG.gravityDeadZone then dev = 0 end
        -- 绝对映射：以屏幕中线为中性，倾斜按比例只在中线附近移动，不累积、不漂移到边缘。
        -- 手机回正（dev≈0）即回到中线，解决“竖屏手持时收集器被持续拉向一侧卡住”的问题。
        local tilt = clamp(dev * CONFIG.gravitySensitivity, -1, 1)
        local rest = DW / 2                              -- 中线（收集器中心）
        local range = (DW - CONFIG.catcherW) / 2         -- 从中线到任一边界的偏移半幅
        catcher.targetX = clamp(rest + tilt * range, lo, hi)
        catcher.x = catcher.x + (catcher.targetX - catcher.x) * math.min(1, dt * 12)
    end
end

-- ----------------------------------------------------------------------------
-- 按钮系统（raw NanoVG 自绘，覆盖菜单/HUD/商店）
-- ----------------------------------------------------------------------------
local function pushButton(x, y, w, h, label, action, color)
    buttons[#buttons + 1] = { x = x - w / 2, y = y - h / 2, w = w, h = h, action = action }
    nvgBeginPath(nvg); nvgRoundedRect(nvg, x - w / 2, y - h / 2, w, h, 10)
    nvgFillColor(nvg, color or nvgRGBA(46, 120, 220, 255)); nvgFill(nvg)
    nvgFontFace(nvg, "sans")
    nvgFontSize(nvg, 18)
    nvgTextAlign(nvg, NVG_ALIGN_CENTER + NVG_ALIGN_MIDDLE)
    nvgFillColor(nvg, nvgRGBA(255, 255, 255, 255))
    nvgText(nvg, x, y, label, nil)
end

local function hitButton(px, py)
    for _, b in ipairs(buttons) do
        if px >= b.x and px <= b.x + b.w and py >= b.y and py <= b.y + b.h then
            return b.action
        end
    end
    return nil
end

local function showToast(text, dur)
    toast.text = text
    toast.t = dur or 2.2
end

-- ----------------------------------------------------------------------------
-- 商业化：广告 / 商店
-- ----------------------------------------------------------------------------
-- 看广告：成功发放星核币；未完整观看不发奖。桌面无广告 SDK 时直接发放（便于预览）
local function watchAd(reward, onDone)
    local grant = function()
        coins = coins + (reward or 50)
        showToast("看广告获得 " .. (reward or 50) .. " 星核币！", 2.2)
        if onDone then onDone() end
    end
    if runtimeSdk and runtimeSdk.ShowRewardVideoAd then
        runtimeSdk:ShowRewardVideoAd(function(res)
            if res and res.success then grant()
            else showToast("广告未完整观看，未获得奖励", 2.2) end
        end)
    else
        grant()   -- 预览环境回退
    end
end

-- 看广告复活：补满 1 命并继续当前对局
local function reviveByAd()
    watchAd(0, function()
        lives = 1
        items, particles = {}, {}
        spawnTimer = 0
        state = "playing"
    end)
end

local function openStore() storeOpen = true end
local function closeStore() storeOpen = false end

local function buyProduct(sku)
    Shop.purchase(sku, function(res)
        if res and res.ok then
            showToast("购买成功，发货中…", 2.5)
        else
            showToast((res and res.message) or "购买失败，请在 TapTap 客户端内购买", 2.6)
        end
    end)
end

-- 取商品列表；无 IAP 配置时给一份友好降级列表（仍可点击，平台会提示需在客户端购买）
local function getShopList()
    local products = Shop.getProducts()
    if products and #products > 0 then return products, false end
    return {
        { sku_id = "coin_pack_100", name = "星核币 x100", price = 6 },
        { sku_id = "coin_pack_600", name = "星核币 x600", price = 30 },
        { sku_id = "remove_ads",    name = "去广告特权",   price = 18 },
        { sku_id = "vip_month",     name = "VIP 月卡",     price = 30 },
    }, true
end

-- ----------------------------------------------------------------------------
-- 生命周期
-- ----------------------------------------------------------------------------
function Start()
    RecalcLayout()

    SampleStart()

    nvg = nvgCreate(1)
    if nvg == nil then
        print("ERROR: NanoVG context 创建失败")
        return
    end
    if nvgCreateFont(nvg, "sans", "Fonts/MiSans-Regular.ttf") == -1 then
        print("ERROR: 字体加载失败 Fonts/MiSans-Regular.ttf")
    end

    for i = 1, 60 do
        stars[i] = {
            x = math.random() * DW,
            y = math.random() * DH,
            r = 0.6 + math.random() * 1.8,
            s = 12 + math.random() * 40,
            a = 60 + math.random(140),
        }
    end

    catcher.x = DW / 2; catcher.targetX = catcher.x

    SampleInitMouseMode(MM_FREE)

    -- 重力感应：懒加载开启（移动端生效，桌面/Web 为空操作，安全幂等）
    TouchController.EnableAccelerometer()
    gravityCalSamples = {}; gravityBaseX = 0; lastMouseX = nil

    SubscribeToEvent(nvg, "NanoVGRender", "HandleRender")
    SubscribeToEvent("ScreenMode", "HandleScreenMode")
    SubscribeToEvent("Update", "HandleUpdate")
    SubscribeToEvent("MouseButtonDown", "HandleClick")
    SubscribeToEvent("TouchBegin", "HandleClick")
    SubscribeToEvent("KeyDown", "HandleKeyDown")

    print("=== 星核收集(创新版) 已启动 ===")
end

function Stop()
    if nvg ~= nil then
        nvgDelete(nvg)
        nvg = nil
    end
end

-- ----------------------------------------------------------------------------
-- 游戏流程
-- ----------------------------------------------------------------------------
local function resetGame()
    score, lives, combo = 0, CONFIG.startLives, 0
    items, particles = {}, {}
    spawnTimer = 0
    shake, flash = 0, 0
    shield, freezeTimer, feverTimer = false, 0, 0
    catcher.x = DW / 2; catcher.targetX = catcher.x
    storeOpen = false
    state = "playing"
    gravityCalSamples = {}; gravityBaseX = 0   -- 进入游戏时重新校准重力基线
end

local function gameOver()
    if state ~= "playing" then return end
    state = "gameover"
    if score > highScore then highScore = score end
    shake = 14
end

local function onTap()
    if state == "menu" or state == "gameover" then
        resetGame()
    end
end

-- 生成一个下落物
local function spawnItem()
    local rnd = math.random()
    local kind
    if     rnd < CONFIG.pBomb                                    then kind = "bomb"
    elseif rnd < CONFIG.pBomb + CONFIG.pGold                     then kind = "gold"
    elseif rnd < CONFIG.pBomb + CONFIG.pGold + CONFIG.pShield    then kind = "shield"
    elseif rnd < CONFIG.pBomb + CONFIG.pGold + CONFIG.pShield
                  + CONFIG.pFreeze                               then kind = "freeze"
    else                                                             kind = "star" end

    local r = (kind == "bomb")  and 16
            or (kind == "gold")  and 15
            or (kind == "shield") and 15
            or (kind == "freeze") and 14
            or (14 + math.random() * 6)

    local bx = r + math.random() * (DW - 2 * r)
    -- 非炸弹有 50% 概率带横向摆动
    local sway = (kind ~= "bomb" and math.random() < 0.5)
        and (22 + math.random() * 42) or 0

    items[#items + 1] = {
        kind   = kind,
        x      = bx,
        bx     = bx,
        y      = -r,
        r      = r,
        vy     = fallSpeed() * (0.9 + math.random() * 0.3),
        rot    = math.random() * math.pi * 2,
        spin   = (math.random() - 0.5) * 3,
        sway   = sway,
        swayPhase = math.random() * math.pi * 2,
        scored = false,
    }
end

-- 爆发粒子
local function burst(x, y, col, n)
    for _ = 1, n do
        local ang = math.random() * math.pi * 2
        local sp  = 60 + math.random() * 180
        particles[#particles + 1] = {
            x = x, y = y,
            vx = math.cos(ang) * sp,
            vy = math.sin(ang) * sp - 60,
            life = 0.5 + math.random() * 0.4,
            maxLife = 0.9,
            r = 2 + math.random() * 3,
            col = col,
        }
    end
end

-- ----------------------------------------------------------------------------
-- Update
-- ----------------------------------------------------------------------------
function HandleUpdate(eventType, eventData)
    local dt = eventData["TimeStep"]:GetFloat()
    time = time + dt
    if shake > 0 then shake = math.max(0, shake - dt * 30) end
    if flash > 0 then flash = math.max(0, flash - dt * 2) end
    if freezeTimer > 0 then freezeTimer = math.max(0, freezeTimer - dt) end
    if feverTimer  > 0 then feverTimer  = math.max(0, feverTimer  - dt) end
    if toast.t > 0 then toast.t = math.max(0, toast.t - dt) end

    -- 背景星空滚动
    for _, s in ipairs(stars) do
        s.y = s.y + s.s * dt
        if s.y > DH then s.y = 0; s.x = math.random() * DW end
    end

    -- 粒子
    for i = #particles, 1, -1 do
        local p = particles[i]
        p.life = p.life - dt
        p.x = p.x + p.vx * dt
        p.y = p.y + p.vy * dt
        p.vy = p.vy + 220 * dt
        if p.life <= 0 then table.remove(particles, i) end
    end

    if state ~= "playing" then return end

    -- 收集器控制：键盘 / 触摸 / 重力感应 / 鼠标（优先级见 updateCatcher）
    updateCatcher(dt)

    -- 生成
    spawnTimer = spawnTimer + dt
    if spawnTimer >= spawnInterval() then
        spawnTimer = 0
        spawnItem()
    end

    -- 冰冻时全场下落减速
    local fScale = (freezeTimer > 0) and CONFIG.freezeFactor or 1
    local cx, cy = catcher.x, catcherY
    local halfW = CONFIG.catcherW / 2

    for i = #items, 1, -1 do
        local it = items[i]
        it.y = it.y + it.vy * dt * fScale
        if it.sway > 0 then
            it.x = it.bx + math.sin(time * 2 + it.swayPhase) * it.sway
        end
        it.rot = it.rot + it.spin * dt

        local caught = (not it.scored)
            and (it.y + it.r >= cy - CONFIG.catcherH / 2)
            and (it.y - it.r <= cy + CONFIG.catcherH / 2)
            and (it.x >= cx - halfW - it.r * 0.4)
            and (it.x <= cx + halfW + it.r * 0.4)

        if caught then
            it.scored = true
            if it.kind == "bomb" then
                if shield then
                    shield = false
                    burst(it.x, it.y, {120, 255, 230}, 16)   -- 护盾抵挡
                else
                    lives = lives - 1
                    combo = 0
                    shake = 12
                    flash = 0.7
                    burst(it.x, it.y, {255, 120, 90}, 20)
                    if lives <= 0 then gameOver() end
                end
            else
                -- 接住增益物
                local mult = (feverTimer > 0) and 2 or 1
                combo = combo + 1
                if combo > bestCombo then bestCombo = combo end

                if it.kind == "gold" then
                    score = score + 5 * mult
                    burst(it.x, it.y, {255, 220, 120}, 18)
                elseif it.kind == "star" then
                    local gain = (1 + math.floor(combo / 5)) * mult
                    score = score + gain
                    burst(it.x, it.y, {120, 220, 255}, 12)
                elseif it.kind == "shield" then
                    shield = true
                    score = score + 1 * mult
                    burst(it.x, it.y, {120, 255, 230}, 14)
                elseif it.kind == "freeze" then
                    freezeTimer = CONFIG.freezeDur
                    score = score + 1 * mult
                    burst(it.x, it.y, {150, 230, 255}, 14)
                end

                -- 触发 FEVER 狂热
                if feverTimer <= 0 and combo >= CONFIG.feverCombo then
                    feverTimer = CONFIG.feverDur
                    shake = 6
                end
            end
            table.remove(items, i)
        elseif it.y - it.r > DH then
            if it.kind == "star" or it.kind == "gold" then
                combo = 0   -- 漏接星核清零连击
            end
            table.remove(items, i)
        end
    end
end

-- ----------------------------------------------------------------------------
-- 输入
-- ----------------------------------------------------------------------------
function HandleScreenMode(eventType, eventData)
    RecalcLayout()
end

function HandleClick(eventType, eventData)
    local p = pointerPos()
    local act = hitButton(p.x, p.y)
    if act then act(); return end
    if storeOpen then return end   -- 商店打开时点空白处不开始游戏
    onTap()
end

function HandleKeyDown(eventType, eventData)
    local key = eventData["Key"]:GetInt()
    if key == KEY_SPACE or key == KEY_RETURN then
        onTap()
    end
end

-- ----------------------------------------------------------------------------
-- 渲染
-- ----------------------------------------------------------------------------
function HandleRender(eventType, eventData)
    if nvg == nil then return end

    nvgBeginFrame(nvg, logicalW, logicalH, dpr)
    nvgScale(nvg, renderScale, renderScale)

    buttons = {}   -- 每帧重建可点击区域

    -- 横屏容器下用深色背景填充竖屏设计区两侧。
    nvgBeginPath(nvg)
    nvgRect(nvg, 0, 0, screenDesignW, screenDesignH)
    nvgFillColor(nvg, nvgRGBA(14, 16, 40, 255))
    nvgFill(nvg)

    nvgSave(nvg)
    nvgTranslate(nvg, designOffsetX, designOffsetY)

    local width, height = DW, DH

    nvgSave(nvg)
    if shake > 0 then
        nvgTranslate(nvg,
            (math.random() - 0.5) * shake,
            (math.random() - 0.5) * shake)
    end

    DrawBackground(width, height)
    DrawItems()
    DrawCatcher()
    DrawParticles()

    nvgRestore(nvg)

    -- 受击红闪
    if flash > 0 then
        nvgBeginPath(nvg)
        nvgRect(nvg, 0, 0, width, height)
        nvgFillColor(nvg, nvgRGBA(255, 40, 40, math.floor(flash * 90)))
        nvgFill(nvg)
    end

    DrawHUD(width, height)
    DrawOverlay(width, height)
    DrawToast(width, height)

    nvgRestore(nvg)
    nvgEndFrame(nvg)
end

function DrawBackground(width, height)
    -- 深空渐变（FEVER 时偏暖）
    local top, bot
    if feverTimer > 0 then
        top, bot = nvgRGBA(40, 16, 44, 255), nvgRGBA(54, 14, 40, 255)
    else
        top, bot = nvgRGBA(14, 16, 40, 255), nvgRGBA(30, 12, 52, 255)
    end
    local bg = nvgLinearGradient(nvg, 0, 0, 0, height, top, bot)
    nvgBeginPath(nvg)
    nvgRect(nvg, 0, 0, width, height)
    nvgFillPaint(nvg, bg)
    nvgFill(nvg)

    -- FEVER 彩虹光晕
    if feverTimer > 0 then
        local pulse = 0.5 + 0.5 * math.sin(time * 8)
        local g = nvgRadialGradient(nvg, width / 2, height / 2, 40, height * 0.7,
            nvgRGBA(255, 120, 200, math.floor(40 * pulse)),
            nvgRGBA(120, 180, 255, 0))
        nvgBeginPath(nvg)
        nvgRect(nvg, 0, 0, width, height)
        nvgFillPaint(nvg, g)
        nvgFill(nvg)
    end

    -- 冰冻冷色调
    if freezeTimer > 0 then
        nvgBeginPath(nvg)
        nvgRect(nvg, 0, 0, width, height)
        nvgFillColor(nvg, nvgRGBA(120, 200, 255, 28))
        nvgFill(nvg)
    end

    -- 星空
    for _, s in ipairs(stars) do
        local tw = 0.6 + 0.4 * math.sin(time * 3 + s.x)
        nvgBeginPath(nvg)
        nvgCircle(nvg, s.x, s.y, s.r)
        nvgFillColor(nvg, nvgRGBA(200, 220, 255, math.floor(s.a * tw)))
        nvgFill(nvg)
    end
end

function DrawItems()
    for _, it in ipairs(items) do
        if     it.kind == "star"   then DrawStar(it.x, it.y, it.r, it.rot)
        elseif it.kind == "gold"   then DrawGold(it.x, it.y, it.r, it.rot)
        elseif it.kind == "bomb"   then DrawBomb(it.x, it.y, it.r, it.rot)
        elseif it.kind == "shield" then DrawShield(it.x, it.y, it.r, it.rot)
        elseif it.kind == "freeze" then DrawFreeze(it.x, it.y, it.r, it.rot)
        end
    end
end

-- 普通发光星核
function DrawStar(x, y, r, rot)
    local glow = nvgRadialGradient(nvg, x, y, r * 0.4, r * 2.2,
        nvgRGBA(90, 200, 255, 150), nvgRGBA(90, 200, 255, 0))
    nvgBeginPath(nvg); nvgCircle(nvg, x, y, r * 2.2)
    nvgFillPaint(nvg, glow); nvgFill(nvg)

    nvgSave(nvg); nvgTranslate(nvg, x, y); nvgRotate(nvg, rot)
    nvgBeginPath(nvg)
    for i = 0, 9 do
        local ang = (i * math.pi) / 5 - math.pi / 2
        local rad = (i % 2 == 0) and r or r * 0.45
        local px, py = math.cos(ang) * rad, math.sin(ang) * rad
        if i == 0 then nvgMoveTo(nvg, px, py) else nvgLineTo(nvg, px, py) end
    end
    nvgClosePath(nvg)
    local core = nvgRadialGradient(nvg, 0, -r * 0.2, 1, r,
        nvgRGBA(230, 250, 255, 255), nvgRGBA(70, 170, 255, 255))
    nvgFillPaint(nvg, core); nvgFill(nvg)
    nvgStrokeColor(nvg, nvgRGBA(180, 235, 255, 220)); nvgStrokeWidth(nvg, 1.5); nvgStroke(nvg)
    nvgRestore(nvg)
end

-- 黄金星核（高分）
function DrawGold(x, y, r, rot)
    local glow = nvgRadialGradient(nvg, x, y, r * 0.4, r * 2.4,
        nvgRGBA(255, 215, 90, 170), nvgRGBA(255, 215, 90, 0))
    nvgBeginPath(nvg); nvgCircle(nvg, x, y, r * 2.4)
    nvgFillPaint(nvg, glow); nvgFill(nvg)

    nvgSave(nvg); nvgTranslate(nvg, x, y); nvgRotate(nvg, rot)
    nvgBeginPath(nvg)
    for i = 0, 9 do
        local ang = (i * math.pi) / 5 - math.pi / 2
        local rad = (i % 2 == 0) and r or r * 0.45
        local px, py = math.cos(ang) * rad, math.sin(ang) * rad
        if i == 0 then nvgMoveTo(nvg, px, py) else nvgLineTo(nvg, px, py) end
    end
    nvgClosePath(nvg)
    local core = nvgRadialGradient(nvg, 0, -r * 0.2, 1, r,
        nvgRGBA(255, 248, 210, 255), nvgRGBA(235, 175, 40, 255))
    nvgFillPaint(nvg, core); nvgFill(nvg)
    nvgStrokeColor(nvg, nvgRGBA(255, 240, 180, 255)); nvgStrokeWidth(nvg, 1.8); nvgStroke(nvg)
    nvgRestore(nvg)
end

-- 护盾道具（青色能量环）
function DrawShield(x, y, r, rot)
    local glow = nvgRadialGradient(nvg, x, y, r * 0.3, r * 2.2,
        nvgRGBA(120, 255, 230, 150), nvgRGBA(120, 255, 230, 0))
    nvgBeginPath(nvg); nvgCircle(nvg, x, y, r * 2.2)
    nvgFillPaint(nvg, glow); nvgFill(nvg)

    nvgSave(nvg); nvgTranslate(nvg, x, y); nvgRotate(nvg, rot)
    -- 圆环
    nvgBeginPath(nvg); nvgCircle(nvg, 0, 0, r * 0.92)
    nvgStrokeColor(nvg, nvgRGBA(150, 255, 235, 255)); nvgStrokeWidth(nvg, 3); nvgStroke(nvg)
    -- 十字
    nvgBeginPath(nvg)
    nvgMoveTo(nvg, -r * 0.4, 0); nvgLineTo(nvg, r * 0.4, 0)
    nvgMoveTo(nvg, 0, -r * 0.4); nvgLineTo(nvg, 0, r * 0.4)
    nvgStrokeColor(nvg, nvgRGBA(220, 255, 250, 255)); nvgStrokeWidth(nvg, 3); nvgStroke(nvg)
    nvgRestore(nvg)
end

-- 冰冻道具（六角冰晶）
function DrawFreeze(x, y, r, rot)
    local glow = nvgRadialGradient(nvg, x, y, r * 0.3, r * 2.2,
        nvgRGBA(150, 230, 255, 150), nvgRGBA(150, 230, 255, 0))
    nvgBeginPath(nvg); nvgCircle(nvg, x, y, r * 2.2)
    nvgFillPaint(nvg, glow); nvgFill(nvg)

    nvgSave(nvg); nvgTranslate(nvg, x, y); nvgRotate(nvg, rot)
    nvgStrokeColor(nvg, nvgRGBA(200, 245, 255, 255)); nvgStrokeWidth(nvg, 2.5)
    for i = 0, 5 do
        local ang = i * math.pi / 3
        local ex, ey = math.cos(ang) * r, math.sin(ang) * r
        nvgBeginPath(nvg); nvgMoveTo(nvg, 0, 0); nvgLineTo(nvg, ex, ey); nvgStroke(nvg)
        -- 小分叉
        local bx, by = math.cos(ang) * r * 0.6, math.sin(ang) * r * 0.6
        local px, py = math.cos(ang + math.pi / 2) * r * 0.22, math.sin(ang + math.pi / 2) * r * 0.22
        nvgBeginPath(nvg); nvgMoveTo(nvg, bx - px, by - py); nvgLineTo(nvg, bx + px, by + py); nvgStroke(nvg)
    end
    nvgRestore(nvg)
end

-- 炸弹
function DrawBomb(x, y, r, rot)
    local glow = nvgRadialGradient(nvg, x, y, r * 0.3, r * 2.0,
        nvgRGBA(255, 80, 60, 120), nvgRGBA(255, 80, 60, 0))
    nvgBeginPath(nvg); nvgCircle(nvg, x, y, r * 2.0)
    nvgFillPaint(nvg, glow); nvgFill(nvg)

    local body = nvgRadialGradient(nvg, x - r * 0.3, y - r * 0.3, 1, r * 1.4,
        nvgRGBA(90, 92, 100, 255), nvgRGBA(20, 20, 26, 255))
    nvgBeginPath(nvg); nvgCircle(nvg, x, y, r)
    nvgFillPaint(nvg, body); nvgFill(nvg)

    nvgBeginPath(nvg)
    nvgMoveTo(nvg, x + r * 0.5, y - r * 0.7)
    nvgLineTo(nvg, x + r * 0.9, y - r * 1.3)
    nvgStrokeColor(nvg, nvgRGBA(180, 150, 90, 255)); nvgStrokeWidth(nvg, 2.5); nvgStroke(nvg)
    local spark = 0.7 + 0.3 * math.sin(time * 20)
    nvgBeginPath(nvg); nvgCircle(nvg, x + r * 0.9, y - r * 1.35, 3 * spark)
    nvgFillColor(nvg, nvgRGBA(255, 210, 90, 255)); nvgFill(nvg)
end

-- 收集器
function DrawCatcher()
    local x, y = catcher.x, catcherY
    local w, h = CONFIG.catcherW, CONFIG.catcherH

    -- 护盾光环
    if shield then
        local ring = 0.6 + 0.4 * math.sin(time * 6)
        nvgBeginPath(nvg)
        nvgCircle(nvg, x, y, w * 0.62 + 4 * ring)
        nvgStrokeColor(nvg, nvgRGBA(120, 255, 230, 180))
        nvgStrokeWidth(nvg, 3); nvgStroke(nvg)
    end

    -- 光晕
    local glow = nvgLinearGradient(nvg, x, y - 20, x, y,
        nvgRGBA(90, 220, 255, 0), nvgRGBA(90, 220, 255, 90))
    nvgBeginPath(nvg); nvgRoundedRect(nvg, x - w / 2 - 6, y - 22, w + 12, 26, 12)
    nvgFillPaint(nvg, glow); nvgFill(nvg)

    -- 主体
    local grad = nvgLinearGradient(nvg, x, y - h / 2, x, y + h / 2,
        nvgRGBA(120, 235, 255, 255), nvgRGBA(40, 120, 220, 255))
    nvgBeginPath(nvg); nvgRoundedRect(nvg, x - w / 2, y - h / 2, w, h, h / 2)
    nvgFillPaint(nvg, grad); nvgFill(nvg)
    nvgStrokeColor(nvg, nvgRGBA(210, 250, 255, 230)); nvgStrokeWidth(nvg, 2); nvgStroke(nvg)
    -- 高光
    nvgBeginPath(nvg); nvgRoundedRect(nvg, x - w / 2 + 6, y - h / 2 + 3, w - 12, 5, 3)
    nvgFillColor(nvg, nvgRGBA(255, 255, 255, 120)); nvgFill(nvg)
end

function DrawParticles()
    for _, p in ipairs(particles) do
        local a = math.floor((p.life / p.maxLife) * 255)
        nvgBeginPath(nvg); nvgCircle(nvg, p.x, p.y, p.r)
        nvgFillColor(nvg, nvgRGBA(p.col[1], p.col[2], p.col[3], a)); nvgFill(nvg)
    end
end

-- 旋转方向按钮（HUD，对局中常驻）
local function drawRotateButton(width, height)
    local bx, by = width - 34, 34
    pushButton(bx, by, 44, 44, "↻", function()
        -- 循环：自动 -> 竖屏 -> 横屏 -> 自动
        if forcedOrient == nil then forcedOrient = "portrait"
        elseif forcedOrient == "portrait" then forcedOrient = "landscape"
        else forcedOrient = nil end
        RecalcLayout()
    end, nvgRGBA(40, 44, 70, 220))
end

-- 体感(重力)开关按钮：默认关闭，避免板子被轻微倾斜拉向一侧
local function drawTiltButton(width, height)
    local bx, by = width - 34, 84
    local label = CONFIG.tiltControl and "体感" or "触屏"
    pushButton(bx, by, 44, 44, label, function()
        CONFIG.tiltControl = not CONFIG.tiltControl
        if CONFIG.tiltControl then
            gravityCalSamples = {}; gravityBaseX = 0   -- 开启时按当前握持重新校准
            showToast("已开启体感：倾斜手机移动收集器", 2.0)
        else
            showToast("已切换为触屏拖动", 2.0)
        end
    end, CONFIG.tiltControl and nvgRGBA(46, 150, 90, 220) or nvgRGBA(40, 44, 70, 220))
end

-- HUD：分数 / 连击 / 生命 / 状态 / 币 / 旋转（仅对局中显示）
function DrawHUD(width, height)
    if state ~= "playing" then return end
    nvgFontFace(nvg, "sans")

    -- 分数
    nvgFontSize(nvg, 34)
    nvgTextAlign(nvg, NVG_ALIGN_LEFT + NVG_ALIGN_TOP)
    nvgFillColor(nvg, nvgRGBA(255, 255, 255, 255))
    nvgText(nvg, 20, 20, tostring(score), nil)

    nvgFontSize(nvg, 13)
    nvgFillColor(nvg, nvgRGBA(160, 180, 220, 220))
    nvgText(nvg, 20, 58, "最高 " .. highScore, nil)

    -- 星核币
    nvgFontSize(nvg, 14)
    nvgFillColor(nvg, nvgRGBA(255, 220, 120, 255))
    nvgText(nvg, 20, 76, "星核币 " .. coins, nil)

    -- 连击
    if combo >= 2 then
        nvgFontSize(nvg, 20)
        nvgTextAlign(nvg, NVG_ALIGN_CENTER + NVG_ALIGN_TOP)
        nvgFillColor(nvg, nvgRGBA(255, 220, 120, 255))
        nvgText(nvg, width / 2, 24, combo .. " 连击!", nil)
    end

    -- 状态指示（连击下方）
    nvgFontSize(nvg, 14)
    local by = 50
    if feverTimer > 0 then
        nvgTextAlign(nvg, NVG_ALIGN_CENTER + NVG_ALIGN_TOP)
        nvgFillColor(nvg, nvgRGBA(255, 130, 200, 255))
        nvgText(nvg, width / 2, by, "★ FEVER x2 " .. math.ceil(feverTimer) .. "s", nil)
        by = by + 20
    end
    if freezeTimer > 0 then
        nvgTextAlign(nvg, NVG_ALIGN_CENTER + NVG_ALIGN_TOP)
        nvgFillColor(nvg, nvgRGBA(150, 230, 255, 255))
        nvgText(nvg, width / 2, by, "❄ 冰冻 " .. math.ceil(freezeTimer) .. "s", nil)
        by = by + 20
    end
    if shield then
        nvgTextAlign(nvg, NVG_ALIGN_CENTER + NVG_ALIGN_TOP)
        nvgFillColor(nvg, nvgRGBA(120, 255, 230, 255))
        nvgText(nvg, width / 2, by, "◎ 护盾就绪", nil)
    end

    -- 生命（右上角，避让旋转按钮）
    for i = 1, CONFIG.startLives do
        local hx = width - 70 - (CONFIG.startLives - i) * 30
        local on = (i <= lives)
        nvgBeginPath(nvg); nvgCircle(nvg, hx, 34, 9)
        if on then nvgFillColor(nvg, nvgRGBA(120, 220, 255, 255))
        else nvgFillColor(nvg, nvgRGBA(70, 80, 110, 180)) end
        nvgFill(nvg)
    end

    drawRotateButton(width, height)
    drawTiltButton(width, height)
end

-- 商店面板
function DrawStore(width, height)
    nvgBeginPath(nvg); nvgRect(nvg, 0, 0, width, height)
    nvgFillColor(nvg, nvgRGBA(6, 8, 24, 220)); nvgFill(nvg)

    nvgFontFace(nvg, "sans")
    nvgTextAlign(nvg, NVG_ALIGN_CENTER + NVG_ALIGN_MIDDLE)

    nvgFontSize(nvg, 34)
    nvgFillColor(nvg, nvgRGBA(255, 255, 255, 255))
    nvgText(nvg, width / 2, 56, "星核商店", nil)

    local list, isFallback = getShopList()
    if isFallback then
        nvgFontSize(nvg, 13)
        nvgFillColor(nvg, nvgRGBA(180, 200, 240, 220))
        nvgText(nvg, width / 2, 88,
            "当前为预览：正式购买请在 TapTap 客户端内打开本游戏", nil)
    end

    local rowH = 64
    local startY = (isFallback and 116 or 92)
    local x0 = width * 0.5
    for i, p in ipairs(list) do
        local ry = startY + (i - 1) * rowH
        -- 行底
        nvgBeginPath(nvg)
        nvgRoundedRect(nvg, x0 - width * 0.42, ry, width * 0.84, rowH - 12, 12)
        nvgFillColor(nvg, nvgRGBA(40, 46, 78, 255)); nvgFill(nvg)

        nvgTextAlign(nvg, NVG_ALIGN_LEFT + NVG_ALIGN_MIDDLE)
        nvgFontSize(nvg, 17)
        nvgFillColor(nvg, nvgRGBA(255, 255, 255, 255))
        local price = (p.price and p.price > 0) and ("  ¥" .. p.price) or ""
        nvgText(nvg, x0 - width * 0.42 + 16, ry + (rowH - 12) / 2, p.name .. price, nil)

        -- 购买按钮
        pushButton(x0 + width * 0.42 - 52, ry + (rowH - 12) / 2, 80, 40,
            "购买", function() buyProduct(p.sku_id) end, nvgRGBA(46, 150, 90, 255))
    end

    -- 返回
    pushButton(width / 2, height - 50, 160, 46, "返回", closeStore, nvgRGBA(70, 80, 120, 255))
end

-- 菜单 / 结束覆盖层 / 商店
function DrawOverlay(width, height)
    if storeOpen then
        DrawStore(width, height)
        return
    end
    if state == "playing" then return end

    nvgBeginPath(nvg); nvgRect(nvg, 0, 0, width, height)
    nvgFillColor(nvg, nvgRGBA(6, 8, 24, 170)); nvgFill(nvg)

    nvgFontFace(nvg, "sans")
    nvgTextAlign(nvg, NVG_ALIGN_CENTER + NVG_ALIGN_MIDDLE)

    -- 旋转按钮（右上角，所有覆盖层常驻）
    pushButton(width - 34, 34, 44, 44, "↻", function()
        if forcedOrient == nil then forcedOrient = "portrait"
        elseif forcedOrient == "portrait" then forcedOrient = "landscape"
        else forcedOrient = nil end
        RecalcLayout()
    end, nvgRGBA(40, 44, 70, 220))

    drawTiltButton(width, height)

    if state == "menu" then
        DrawStar(width / 2, height / 2 - 170, 34, time)
        DrawGold(width / 2 - 70, height / 2 - 120, 16, time)
        DrawShield(width / 2, height / 2 - 120, 16, time)
        DrawFreeze(width / 2 + 70, height / 2 - 120, 16, time)

        nvgFontSize(nvg, 46)
        nvgFillColor(nvg, nvgRGBA(255, 255, 255, 255))
        nvgText(nvg, width / 2, height / 2 - 50, CONFIG.title, nil)

        nvgFontSize(nvg, 15)
        nvgFillColor(nvg, nvgRGBA(180, 200, 240, 230))
        nvgText(nvg, width / 2, height / 2 - 6,
            "接星核 +连击 · 黄金+5分 · 护盾挡炸弹", nil)
        nvgText(nvg, width / 2, height / 2 + 18,
            "冰冻减速 · 连击12触发 FEVER 翻倍", nil)

        nvgFontSize(nvg, 14)
        nvgFillColor(nvg, nvgRGBA(255, 220, 120, 255))
        nvgText(nvg, width / 2, height / 2 + 44, "星核币 " .. coins, nil)

        pushButton(width / 2, height / 2 + 92, 220, 46, "📺 看广告 +50", function() watchAd(50) end, nvgRGBA(46, 120, 220, 255))
        pushButton(width / 2, height / 2 + 148, 220, 46, "🛒 商店", openStore, nvgRGBA(46, 150, 90, 255))

        nvgFontSize(nvg, 13)
        nvgFillColor(nvg, nvgRGBA(150, 170, 210, 220))
        nvgText(nvg, width / 2, height / 2 + 178,
            "拖动 / ← → · A D 移动收集器（可开体感）", nil)

        local pulse = 0.6 + 0.4 * math.sin(time * 3)
        nvgFontSize(nvg, 18)
        nvgFillColor(nvg, nvgRGBA(120, 220, 255, math.floor(255 * pulse)))
        nvgText(nvg, width / 2, height / 2 + 210, "点击 / 空格 开始", nil)

    elseif state == "gameover" then
        nvgFontSize(nvg, 44)
        nvgFillColor(nvg, nvgRGBA(255, 120, 110, 255))
        nvgText(nvg, width / 2, height / 2 - 140, "游戏结束", nil)

        nvgFontSize(nvg, 30)
        nvgFillColor(nvg, nvgRGBA(255, 255, 255, 255))
        nvgText(nvg, width / 2, height / 2 - 70, "得分 " .. score, nil)

        nvgFontSize(nvg, 18)
        nvgFillColor(nvg, nvgRGBA(255, 220, 120, 255))
        nvgText(nvg, width / 2, height / 2 - 26, "最高 " .. highScore .. "   最佳连击 " .. bestCombo, nil)

        nvgFontSize(nvg, 14)
        nvgFillColor(nvg, nvgRGBA(255, 220, 120, 255))
        nvgText(nvg, width / 2, height / 2 + 8, "星核币 " .. coins, nil)

        pushButton(width / 2, height / 2 + 52, 220, 46, "📺 看广告复活", reviveByAd, nvgRGBA(46, 120, 220, 255))
        pushButton(width / 2, height / 2 + 108, 220, 46, "🛒 商店", openStore, nvgRGBA(46, 150, 90, 255))

        nvgFontSize(nvg, 13)
        nvgFillColor(nvg, nvgRGBA(150, 170, 210, 220))
        nvgText(nvg, width / 2, height / 2 + 140,
            "拖动 / ← → · A D 移动收集器（可开体感）", nil)

        local pulse = 0.6 + 0.4 * math.sin(time * 3)
        nvgFontSize(nvg, 18)
        nvgFillColor(nvg, nvgRGBA(120, 220, 255, math.floor(255 * pulse)))
        nvgText(nvg, width / 2, height / 2 + 170, "点击 / 空格 重玩", nil)
    end
end

-- 漂浮提示
function DrawToast(width, height)
    if toast.t <= 0 or toast.text == "" then return end
    local a = math.min(1, toast.t) * 255
    nvgFontFace(nvg, "sans")
    nvgFontSize(nvg, 18)
    nvgTextAlign(nvg, NVG_ALIGN_CENTER + NVG_ALIGN_MIDDLE)
    local tw = nvgTextBounds(nvg, 0, 0, toast.text, nil)
    local bw = math.max(160, tw + 40)
    nvgBeginPath(nvg)
    nvgRoundedRect(nvg, width / 2 - bw / 2, height - 96, bw, 40, 20)
    nvgFillColor(nvg, nvgRGBA(20, 24, 50, math.floor(a * 0.95)))
    nvgFill(nvg)
    nvgFillColor(nvg, nvgRGBA(255, 240, 200, math.floor(a)))
    nvgText(nvg, width / 2, height - 76, toast.text, nil)
end

-- 移动端屏幕摇杆补丁（本游戏不需要摇杆，隐藏之）
function GetScreenJoystickPatchString()
    return
        "<patch>" ..
        "    <add sel=\"/element/element[./attribute[@name='Name' and @value='Hat0']]\">" ..
        "        <attribute name=\"Is Visible\" value=\"false\" />" ..
        "    </add>" ..
        "</patch>"
end
