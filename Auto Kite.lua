--[[
    Ard Hub — GTD Survival Macro (v1.0.1) — script tes terpisah
    v1.0.1: tembok / pembatas arena dideteksi dengan raycast (sebelumnya hanya pohon kecil),
            deteksi karakter macet, jalan ke titik unit memakai pathfinding.
    v1.0.2: batas arena dari titik spawn dihapus (arena jauh lebih luas, tembok dideteksi raycast),
            unit langsung ditaruh dari jarak yang sama seperti saat rekam (tidak perlu jalan dulu),
            laporan jarak tiap 10 detik kalau karakter belum sampai ke titik unit.
    v1.1.0: Import macro (tempel JSON hasil Salin). Map tidak terbaca (script dijalankan di tengah match)
            -> pakai macro terakhir yang direkam / di-import / di-play.
    v1.1.1: status Kite ON/OFF diingat setelah execute ulang, peringatan kalau Play ON tapi Kite OFF,
            error di gerak / macro ditampilkan di log (sebelumnya diam saja).
    v1.1.2: Auto Upgrade mengikuti rekaman (ON/OFF), bukan dipaksa ON. ToggleAutoUpgrade adalah tombol
            bolak-balik: kalau saat rekam kamu mematikannya, saat play juga dimatikan.
    v1.2.0: Tombol Game Speed (1x / 1.5x / 2x) di baris GERAK, memakai remote ChangeTickSpeed (sama dengan
            Ard Hub). Kecepatan dipasang ulang otomatis tiap match baru. Skrip tetap TERPISAH dari Ard Hub.
    v1.3.0: Tombol "Pilih" di baris MACRO untuk memilih macro mana yang dipakai (atau "otomatis" = ikut map).
            Nama macro yang dipakai tampil di label. Play/Salin/Rekam mengikuti macro terpilih.
    v1.4.0: Auto Kite: anti-jitter (jalur mulus), hindari sudut (tidak terjebak di pojok), dan MEMORI KEMATIAN
            (titik tempat mati dipelajari per map, lalu dihindari). Tombol "Buat" untuk membuat file macro baru
            dari nama yang diketik di kotak. Memori kematian disimpan di ArdHub/GTDSurvival/_deaths.json.
    v1.4.1: perbaikan "Error gerak" (curMap dipanggil sebelum didefinisikan).
    v1.5.0: Kite: belum ada unit = gerak BEBAS (hanya hindari musuh); sudah ada unit = mengorbit KELOMPOK UTAMA
            unit (unit yang menyendiri/outlier diabaikan dari pusat). Radius orbit OTOMATIS mengikuti sebaran
            unit; tombol Radius jadi batas minimum.
    v1.5.1: perbaikan lag: anti-jitter + hindari sudut + memori kematian hanya dihitung untuk arah utama
            (bukan lookahead), jadi jauh lebih ringan. Bobot anti-jitter diturunkan supaya gerak lebih gesit.
    Mode SURVIVAL Garden Tower Defense. Gabungan:
    1. Auto Kite (dari GTD_AutoKite v1.1.0) + menghindari lava (volcano_erupt).
    2. Macro build order: rekam PlaceUnit / Auto Upgrade / Sell, lalu play ulang.
       Syarat tiap aksi diatur dengan 3 toggle: Wave, Waktu, Cash (semua yang ON harus terpenuhi).
       Semua OFF = aksi dijalankan berurutan secepat mungkin.
    3. PlaceUnit hanya bisa di dekat karakter, jadi karakter dibawa ke titik unit:
       - Jalan    : Auto Kite menarik karakter ke titik itu saat aman, lalu unit ditaruh.
       - Teleport : karakter dipindah langsung ke titik itu, HANYA jika tidak ada musuh di dekat titik.
    4. Auto Replay (RestartGame / ReplayHeld) + Auto Vote kesulitan + Auto Skip.

    Macro disimpan per map: workspace/ArdHub/GTDSurvival/<MapId>.json
    Jarak serang musuh tetap dipelajari di ArdHub/gtd_enemy_ranges.json (dipakai bersama Auto Kite).
]]
local VERSION = "1.5.1"
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local PathfindingService = game:GetService("PathfindingService")
local LocalPlayer = Players.LocalPlayer

local env = (getgenv and getgenv()) or _G
if env.__ArdAutoKite then pcall(env.__ArdAutoKite) end      -- jangan jalan bersamaan dengan Auto Kite lama
if env.__ArdSurvivalMacro then pcall(env.__ArdSurvivalMacro) end
local running = true
local conns = {}

local DIFFS = { "Easy", "Normal", "Hard", "Insane", "Impossible", "Apocalypse", "Hell" }
local RADII = { 10, 13, 16, 20, 24 }
local GAME_SPEEDS = { 1, 1.5, 2 }
local Opt = {
    kite = false, radius = 16, mode = "Bebas",
    useWave = true, useTime = false, useCash = true,
    placeMode = "Jalan",          -- "Jalan" | "Teleport"
    autoReplay = false, autoVote = false, diff = "Easy", autoSkip = true,
    gameSpeed = 1,                -- 1 | 1.5 | 2 (remote ChangeTickSpeed)
    selectedMacro = "",           -- "" = otomatis (ikut map); selain itu nama file macro tanpa .json
    lastMap = "",                 -- macro terakhir yang dipakai (cadangan kalau MapId belum terbaca)
}
local CFG_FILE = "ArdHub/gtd_survival_config.json"
local RANGE_FILE = "ArdHub/gtd_enemy_ranges.json"
local MACRO_DIR = "ArdHub/GTDSurvival"
local DEATH_FILE = "ArdHub/GTDSurvival/_deaths.json"
local DEFAULT_RANGE, MARGIN, LOW_HP, MAX_RANGE = 6, 4, 50, 10
local DEFAULT_PLACE_RANGE = 10   -- jarak karakter ke titik unit sebelum mencoba PlaceUnit
local TELEPORT_SAFE = 14         -- teleport hanya jika tidak ada musuh sedekat ini dari titik unit

local function ensureFolder(p)
    pcall(function() if makefolder and isfolder and not isfolder(p) then makefolder(p) end end)
end
local function readJson(path)
    local ok, d = pcall(function()
        if isfile and isfile(path) then return HttpService:JSONDecode(readfile(path)) end
    end)
    return ok and d or nil
end
local function writeJson(path, t)
    pcall(function()
        ensureFolder("ArdHub")
        if writefile then writefile(path, HttpService:JSONEncode(t)) end
    end)
end
do
    local d = readJson(CFG_FILE)
    if type(d) == "table" then
        for k, v in pairs(d) do if Opt[k] ~= nil and type(v) == type(Opt[k]) then Opt[k] = v end end
    end
end
local function saveCfg() writeJson(CFG_FILE, Opt) end

local logLines, uiDirty = {}, true
local status, macroStatus = "Mati", "-"
local function log(t)
    logLines[#logLines + 1] = os.date("%H:%M:%S") .. "  " .. t
    if #logLines > 7 then table.remove(logLines, 1) end
    uiDirty = true
end
local function flat(v) return Vector3.new(v.X, 0, v.Z) end
local function charParts()
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not (hum and hrp) or hum.Health <= 0 then return nil end
    return char, hum, hrp
end
local remoteCache = {}
local function findRemote(name, fn)
    local r = remoteCache[name]
    if r and r.Parent then return r end
    for _, d in ipairs(ReplicatedStorage:GetDescendants()) do
        if d.Name == name and (fn and d:IsA("RemoteFunction")
            or (not fn and (d:IsA("RemoteEvent") or d:IsA("UnreliableRemoteEvent") or d:IsA("RemoteFunction")))) then
            remoteCache[name] = d
            return d
        end
    end
    return nil
end
local function onIn(name, f)
    local r = findRemote(name)
    if r and (r:IsA("RemoteEvent") or r:IsA("UnreliableRemoteEvent")) then
        conns[#conns + 1] = r.OnClientEvent:Connect(function(...) pcall(f, ...) end)
        return true
    end
    return false
end
local function send(name, ...)
    local r = findRemote(name)
    if not r then return false, "remote " .. name .. " tidak ada" end
    if r:IsA("RemoteFunction") then
        local res = table.pack(pcall(r.InvokeServer, r, ...))
        return res[1], res[2], res[3]
    end
    return pcall(r.FireServer, r, ...)
end
local function applySpeed()
    -- remote sama dengan Ard Hub (ChangeTickSpeed). 1.5x tergantung apakah server menerimanya.
    send("ChangeTickSpeed", Opt.gameSpeed)
end

---------------------------------------------------------------------
-- keadaan match: context, wave, waktu, cash
---------------------------------------------------------------------
local M = {
    ctx = nil,          -- workspace.Contexts.<uuid> yang aktif
    mapId = nil,        -- mis. "map_dungeon_volcano"
    wave = 0,           -- RoundSpawned tertinggi di context ini
    t0 = nil,           -- os.clock() saat musuh pertama muncul (waktu 0 macro)
    cash = nil,
    ended = false,
}
local function elapsed() return M.t0 and (os.clock() - M.t0) or 0 end
local onNewCtx -- diisi di bagian macro
local function isCtx(x)
    local c = workspace:FindFirstChild("Contexts")
    return typeof(x) == "Instance" and c and x.Parent == c
end
local function setCtx(c)
    if not isCtx(c) or c == M.ctx then return end
    M.ctx, M.wave, M.t0, M.ended = c, 0, nil, false
    if onNewCtx then task.spawn(onNewCtx, c) end
end

local myUnits = {}   -- [ID] = true
local kindSpeed = {} -- [jenis musuh] = Speed
local unitCost = {}  -- [ID] = TotalSpent pertama (biaya taruh)
onIn("CreateEntity", function(c, kind, data)
    setCtx(c)
    if type(data) ~= "table" then return end
    if data.Owner == LocalPlayer and tonumber(data.ID) then myUnits[tonumber(data.ID)] = true end
    if tostring(kind):find("^enemy_") then
        if tonumber(data.Speed) then kindSpeed[tostring(kind)] = tonumber(data.Speed) end
        if not M.t0 then M.t0 = os.clock() end
        local w = tonumber(data.RoundSpawned)
        if w and w > M.wave then M.wave = w end
    end
end)
onIn("UpdatePlayerData", function(key, v)
    if key == "Cash" and tonumber(v) then M.cash = tonumber(v) end
end)
onIn("StatMetricBatch", function(c, list)
    if type(list) ~= "table" then return end
    for _, e in ipairs(list) do
        if type(e) == "table" and e[2] == "TotalSpent" and tonumber(e[1]) and tonumber(e[3]) and not unitCost[tonumber(e[1])] then
            unitCost[tonumber(e[1])] = tonumber(e[3])
        end
    end
end)
onIn("StartDifficultyVote", function(c, info)
    setCtx(c)
    if type(info) == "table" and type(info.MapId) == "string" then M.mapId = info.MapId end
end)

-- lava / bahaya di tanah: dianggap titik terlarang selama beberapa detik
local hazards = {} -- { p, r, untilT }
local function addHazard(pos, r)
    if typeof(pos) ~= "Vector3" then return end
    hazards[#hazards + 1] = { p = flat(pos), r = (tonumber(r) or 4) + 3, untilT = os.clock() + 4 }
end
for _, d in ipairs(ReplicatedStorage:GetDescendants()) do
    local n = d.Name:lower()
    if (d:IsA("RemoteEvent") or d:IsA("UnreliableRemoteEvent")) and (n:find("erupt") or n:find("meteor") or n:find("hazard")) then
        conns[#conns + 1] = d.OnClientEvent:Connect(function(_, pos, r) pcall(addHazard, pos, r) end)
    end
end
local function liveHazards()
    local now, out = os.clock(), {}
    for i = #hazards, 1, -1 do
        if hazards[i].untilT < now then table.remove(hazards, i) else out[#out + 1] = hazards[i] end
    end
    return out
end

---------------------------------------------------------------------
-- jarak serang (dipelajari, sama dengan Auto Kite)
---------------------------------------------------------------------
local ranges, samples = {}, {}
do
    local d = readJson(RANGE_FILE)
    if type(d) == "table" and type(d.samples) == "table" then samples = d.samples end
end
local function recompute(kind)
    local list = samples[kind]
    if type(list) ~= "table" or #list == 0 then ranges[kind] = nil return end
    local sorted = table.clone(list)
    table.sort(sorted)
    ranges[kind] = sorted[math.max(1, math.ceil(#sorted * 0.8))]
end
for k in pairs(samples) do recompute(k) end
local function saveRanges() writeJson(RANGE_FILE, { samples = samples }) end

---------------------------------------------------------------------
-- arena, musuh, tanaman
---------------------------------------------------------------------
local Ctx = { model = nil, at = 0, center = nil, arenaR = 120, spawners = {}, obstacles = {} }
local function loadArena(c)
    local am = c and c:FindFirstChild("Map") and c.Map:FindFirstChild("ActiveModule")
    local sp = am and am:FindFirstChild("Spawners")
    if not (sp and c:FindFirstChild("Entities")) then return false end
    local sum, n, list = Vector3.zero, 0, {}
    for _, s in ipairs(sp:GetChildren()) do
        local ok, p = pcall(function() return s:IsA("BasePart") and s.Position or s:GetPivot().Position end)
        if ok then sum, n = sum + flat(p), n + 1 list[#list + 1] = flat(p) end
    end
    if n == 0 then return false end
    Ctx.model, Ctx.center, Ctx.spawners = c, sum / n, list
    local far = 0
    for _, p in ipairs(list) do far = math.max(far, (p - Ctx.center).Magnitude) end
    -- batas lunak saja; tembok asli dideteksi dengan raycast
    Ctx.arenaR = math.max(far * 1.6, 60)
    Ctx.obstacles = {}
    local assets = am:FindFirstChild("Assets")
    for _, d in ipairs(assets and assets:GetDescendants() or {}) do
        if d:IsA("BasePart") and d.CanCollide and d.Position.Y - d.Size.Y / 2 < 6 and d.Size.Y > 2 then
            local r = math.max(d.Size.X, d.Size.Z) / 2
            if r < 25 then Ctx.obstacles[#Ctx.obstacles + 1] = { p = flat(d.Position), r = r + 2.5 } end
        end
    end
    log(string.format("Arena: %d spawn, %d rintangan, r=%.0f", #Ctx.spawners, #Ctx.obstacles, Ctx.arenaR))
    return true
end
local function refreshCtx()
    -- utamakan context dari remote (match yang benar-benar dimainkan)
    if M.ctx and M.ctx.Parent then
        if Ctx.model ~= M.ctx then loadArena(M.ctx) end
        if Ctx.model == M.ctx then return Ctx.model end
    end
    if Ctx.model and Ctx.model.Parent and os.clock() - Ctx.at < 10 then return Ctx.model end
    Ctx.at = os.clock()
    local _, _, hrp = charParts()
    local contexts = workspace:FindFirstChild("Contexts")
    local best, bestD = nil, nil
    for _, c in ipairs(contexts and contexts:GetChildren() or {}) do
        local sp = c:FindFirstChild("Map") and c.Map:FindFirstChild("ActiveModule") and c.Map.ActiveModule:FindFirstChild("Spawners")
        if sp then
            local okp, p = pcall(function() return sp:GetChildren()[1]:GetPivot().Position end)
            local d = (okp and hrp) and (flat(p) - flat(hrp.Position)).Magnitude or 0
            if not bestD or d < bestD then best, bestD = c, d end
        end
    end
    if best and best ~= Ctx.model then loadArena(best) end
    if best and not M.ctx then M.ctx = best end
    return Ctx.model
end
local function enemies()
    local out = {}
    local ent = Ctx.model and Ctx.model:FindFirstChild("Entities")
    for _, m in ipairs(ent and ent:GetChildren() or {}) do
        if tostring(m.Name):find("^enemy_") then
            local ok, p = pcall(function() return m:GetPivot().Position end)
            if ok then out[#out + 1] = { kind = m.Name, p = flat(p), id = m:GetAttribute("ID") } end
        end
    end
    return out
end
local orbitRadius = 16
local function plantCenter()
    local ent = Ctx.model and Ctx.model:FindFirstChild("Entities")
    local mine, allu = {}, {}
    for _, m in ipairs(ent and ent:GetChildren() or {}) do
        if tostring(m.Name):find("^unit_") then
            local ok, p = pcall(function() return m:GetPivot().Position end)
            if ok then
                allu[#allu + 1] = flat(p)
                if myUnits[tonumber(m:GetAttribute("ID")) or -1] then mine[#mine + 1] = flat(p) end
            end
        end
    end
    local pts = #mine > 0 and mine or allu
    if #pts == 0 then return nil end -- belum ada unit: gerak bebas (tanpa pusat orbit)
    -- kelompok utama: unit yang menyendiri (tidak punya tetangga <= 28 stud) dianggap outlier dan dibuang
    local kept = pts
    if #pts >= 3 then
        local tmp = {}
        for i, a in ipairs(pts) do
            local near = false
            for j, b in ipairs(pts) do
                if i ~= j and (a - b).Magnitude <= 28 then near = true break end
            end
            if near then tmp[#tmp + 1] = a end
        end
        if #tmp > 0 then kept = tmp end
    end
    local sum = Vector3.zero
    for _, a in ipairs(kept) do sum = sum + a end
    local c = sum / #kept
    local far = 0
    for _, a in ipairs(kept) do far = math.max(far, (a - c).Magnitude) end
    orbitRadius = math.clamp(math.max(Opt.radius, far + 4), 8, 32)
    return c
end
onIn("Entity_AttackPlayerOrBase", function(_, enemyId, target)
    if target ~= LocalPlayer then return end
    local _, _, hrp = charParts()
    if not hrp then return end
    for _, e in ipairs(enemies()) do
        if tonumber(e.id) == tonumber(enemyId) then
            local d = (e.p - flat(hrp.Position)).Magnitude
            if d <= MAX_RANGE then
                samples[e.kind] = samples[e.kind] or {}
                table.insert(samples[e.kind], math.floor(d * 10 + 0.5) / 10)
                if #samples[e.kind] > 20 then table.remove(samples[e.kind], 1) end
                recompute(e.kind)
                saveRanges()
            end
            log(string.format("Kena %s dari %.1f stud", tostring(e.kind):gsub("^enemy_", ""), d))
            return
        end
    end
end)

---------------------------------------------------------------------
-- gerak: kite + tujuan penempatan
---------------------------------------------------------------------
local Goal = nil -- { p = Vector3 (flat), wp = titik jalan berikutnya } diisi macro saat perlu ke titik unit
local orbitDir = 1
-- tembok, pagar, pohon, batu: semua part padat terdeteksi dengan raycast setinggi pinggang dan lutut
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
pcall(function() rayParams.RespectCanCollide = true end)
local rayY = 3
local function refreshRayFilter()
    local ex = {}
    for _, pl in ipairs(Players:GetPlayers()) do if pl.Character then ex[#ex + 1] = pl.Character end end
    local ent = Ctx.model and Ctx.model:FindFirstChild("Entities")
    if ent then ex[#ex + 1] = ent end
    rayParams.FilterDescendantsInstances = ex
end
local function wallHit(a, b)
    local d = b - a
    local len = d.Magnitude
    if len < 0.1 then return false end
    local dir = d.Unit * (len + 2) -- sisakan jarak 2 stud dari tembok
    for _, h in ipairs({ rayY, rayY - 0.8 }) do
        local r = workspace:Raycast(Vector3.new(a.X, h, a.Z), dir, rayParams)
        if r then
            local hit = r.Instance
            if not (hit and (not hit.CanCollide or hit.Transparency >= 1 and hit.Size.Y < 1)) then return true end
        end
    end
    return false
end
local blockedDirs = {} -- { v = arah, untilT } arah yang membuat karakter macet
local function segBlocked(a, b, obs)
    local ab = b - a
    local len2 = ab:Dot(ab)
    if len2 < 1e-6 then return false end
    for _, o in ipairs(obs) do
        local t = math.clamp((o.p - a):Dot(ab) / len2, 0, 1)
        if (a + ab * t - o.p).Magnitude < o.r then return true end
    end
    return wallHit(a, b)
end
-- state pembelajaran kite (anti-jitter, hindari sudut, memori kematian)
local lastHeading = nil
local lastAlivePos = nil
local deathCells = nil
local deaths = {}
local deathRefreshAt = 0
local DEATH_R = 14
local DIRS8, DIRS = {}, {}
for i = 0, 7 do local a = i / 8 * math.pi * 2 DIRS8[#DIRS8 + 1] = Vector3.new(math.cos(a), 0, math.sin(a)) end
for i = 0, 15 do local a = i / 16 * math.pi * 2 DIRS[#DIRS + 1] = Vector3.new(math.cos(a), 0, math.sin(a)) end
local function pointScore(p, center, list, margin, dir, hz, top)
    local s, minClear = 0, math.huge
    for _, e in ipairs(list) do
        local safe = (tonumber(ranges[e.kind]) or DEFAULT_RANGE) + margin
        local toP = p - e.p
        local dist0 = toP.Magnitude
        local ep = e.p
        if dist0 > 0.1 then ep = e.p + toP.Unit * math.min((kindSpeed[e.kind] or 6) * 0.5, dist0) end
        local d = (p - ep).Magnitude
        if d < safe then s = s - (safe - d) * 30 else s = s - 20 / d end
        minClear = math.min(minClear, d - safe)
    end
    if minClear < math.huge then s = s + math.clamp(minClear, -10, 12) * 3 end
    local safeNow = minClear > 6
    -- lava
    for _, h in ipairs(hz) do
        local d = (p - h.p).Magnitude
        if d < h.r then s = s - (h.r - d) * 40 end
    end
    if Goal then
        -- menuju titik unit (lewat titik jalan pathfinding): kuat saat aman, lemah saat musuh dekat
        local w = minClear > 3 and 2.5 or 0.3
        s = s - (p - (Goal.wp or Goal.p)).Magnitude * w
    elseif center then
        local rel = p - center
        local dist = rel.Magnitude
        local w = (Opt.mode == "Lingkaran") and 1.2 or (safeNow and 0.6 or 0.1)
        s = s - math.abs(dist - orbitRadius) * w
        if dist > 0.1 and dir and (Opt.mode == "Lingkaran" or safeNow) then
            local tangent = Vector3.new(-rel.Z, 0, rel.X).Unit * orbitDir
            s = s + dir:Dot(tangent) * (Opt.mode == "Lingkaran" and 2 or 1)
        end
    end
    for _, sp in ipairs(Ctx.spawners) do
        local d = (p - sp).Magnitude
        if d < 15 then s = s - (15 - d) * 8 end
    end
    -- term berat hanya untuk arah utama (bukan lookahead) supaya ringan di HP
    if top then
        -- anti-jitter: bonus kalau searah gerakan sebelumnya (jalur mulus, tapi bobot kecil biar tetap gesit)
        if lastHeading and dir then s = s + dir:Dot(lastHeading) * 1.5 end
        -- hindari sudut: titik yang dikelilingi rintangan / tepi arena dihindari
        local blk = 0
        for _, d8 in ipairs(DIRS8) do
            local q = p + d8 * 6
            local bad = false
            for _, o in ipairs(Ctx.obstacles) do if (q - o.p).Magnitude < o.r then bad = true break end end
            if not bad and Ctx.center and (q - Ctx.center).Magnitude > Ctx.arenaR then bad = true end
            if bad then blk = blk + 1 end
        end
        if blk >= 3 then s = s - (blk - 2) * 10 end
        -- memori kematian: hindari titik dekat lokasi mati sebelumnya di map ini
        if deathCells then
            for _, dc in ipairs(deathCells) do
                local dx, dz = p.X - dc.x, p.Z - dc.z
                local dd = math.sqrt(dx * dx + dz * dz)
                if dd < DEATH_R then s = s - (DEATH_R - dd) * 1.5 * math.min(dc.n, 5) end
            end
        end
    end
    return s
end
local function score(from, dir, center, list, margin, hz)
    local step = 7
    local p = from + dir * step
    if segBlocked(from, p, Ctx.obstacles) then return -1e6, p end
    local s = pointScore(p, center, list, margin, dir, hz, true)
    local now = os.clock()
    for _, b in ipairs(blockedDirs) do
        if b.untilT > now and dir:Dot(b.v) > 0.8 then s = s - 500 end
    end
    local best2 = -1e6
    for _, d2 in ipairs(DIRS8) do
        local p2 = p + d2 * step
        if not segBlocked(p, p2, Ctx.obstacles) then
            best2 = math.max(best2, pointScore(p2, center, list, margin, d2, hz, false))
        end
    end
    return s + 0.5 * best2, p
end
local macroActive -- fungsi, diisi di bagian macro
-- pathfinding ke titik unit (tembok tidak bisa ditembus garis lurus)
task.spawn(function()
    while running do
        task.wait(0.6)
        local g = Goal
        local _, _, hrp = charParts()
        if g and hrp then
            pcall(function()
                local now = os.clock()
                if not g.path or now - (g.pathAt or 0) > 2 then
                    g.pathAt = now
                    local path = PathfindingService:CreatePath({ AgentRadius = 2, AgentHeight = 5, AgentCanJump = false })
                    path:ComputeAsync(hrp.Position, Vector3.new(g.p.X, hrp.Position.Y, g.p.Z))
                    if path.Status == Enum.PathStatus.Success then
                        g.path = {}
                        for _, w in ipairs(path:GetWaypoints()) do g.path[#g.path + 1] = flat(w.Position) end
                    else
                        g.path = nil
                    end
                end
                -- titik jalan berikutnya: yang pertama lebih dari 4 stud dari karakter
                g.wp = nil
                if g.path then
                    local from = flat(hrp.Position)
                    local start = 1
                    for i, w in ipairs(g.path) do
                        if (w - from).Magnitude < 4 then start = i + 1 end
                    end
                    g.wp = g.path[start]
                end
            end)
        end
    end
end)
local stuck = { pos = nil, t = 0, dir = nil }
local function noteMove(hrp, target)
    -- karakter disuruh jalan tapi tidak berpindah: arah itu ditandai macet 2,5 detik
    local now, pos = os.clock(), flat(hrp.Position)
    local d = target - pos
    if d.Magnitude < 1 then stuck.pos, stuck.t = pos, now return end
    local dir = d.Unit
    if not stuck.pos or (pos - stuck.pos).Magnitude > 1.2 then
        stuck.pos, stuck.t = pos, now
    elseif now - stuck.t > 0.7 then
        blockedDirs[#blockedDirs + 1] = { v = dir, untilT = now + 2.5 }
        if #blockedDirs > 12 then table.remove(blockedDirs, 1) end
        stuck.pos, stuck.t = pos, now
        log("Karakter macet, cari arah lain")
    end
end
local function moveTo(hum, hrp, p)
    hum:MoveTo(Vector3.new(p.X, hrp.Position.Y, p.Z))
    noteMove(hrp, p)
end
local lastErr = {}
local function reportErr(where, ok, err)
    if ok then return end
    local msg = tostring(err):gsub("^.-:%d+: ", "")
    local key = where .. msg
    if lastErr[key] and os.clock() - lastErr[key] < 10 then return end
    lastErr[key] = os.clock()
    log("Error " .. where .. ": " .. msg)
    status = "Error: " .. msg
end
task.spawn(function()
    local lastFlip = 0
    while running do
        task.wait(0.15)
        local wantMove = Opt.kite or (Goal ~= nil)
        if wantMove then
            reportErr("gerak", pcall(function()
                local _, hum, hrp = charParts()
                if not hum then status = "Karakter belum ada" return end
                if not refreshCtx() then status = "Bukan match survival" return end
                lastAlivePos = hrp.Position
                local from = flat(hrp.Position)
                local list = enemies()
                rayY = hrp.Position.Y
                refreshRayFilter()
                if hrp.Anchored then
                    if #list == 0 then status = "Karakter dikunci game, menunggu wave" return end
                    hrp.Anchored = false
                    local look = hrp.CFrame.LookVector
                    local yaw = Vector3.new(look.X, 0, look.Z)
                    if yaw.Magnitude < 0.1 then yaw = Vector3.new(0, 0, -1) end
                    hrp.CFrame = CFrame.lookAt(hrp.Position + Vector3.new(0, 1, 0), hrp.Position + Vector3.new(0, 1, 0) + yaw.Unit)
                end
                local st = hum:GetState()
                if st == Enum.HumanoidStateType.FallingDown or st == Enum.HumanoidStateType.Ragdoll or st == Enum.HumanoidStateType.Physics then
                    hum:ChangeState(Enum.HumanoidStateType.GettingUp)
                    status = "Membangunkan karakter"
                    return
                end
                local hp = tonumber(LocalPlayer:GetAttribute("LifeHealth")) or hum.Health
                local margin = MARGIN + (hp <= LOW_HP and 4 or 0)
                local hz = liveHazards()
                local center = plantCenter()
                -- Auto Kite OFF tapi macro butuh ke titik unit: jalan lurus saja
                if not Opt.kite then
                    if Goal then moveTo(hum, hrp, Goal.wp or Goal.p) end
                    status = "Kite OFF · jalan ke titik unit"
                    return
                end
                if #list == 0 and #hz == 0 then
                    local goal
                    if Goal then goal = Goal.wp or Goal.p
                    elseif center then
                        local rel = from - center
                        goal = center + (rel.Magnitude > 0.1 and rel.Unit or Vector3.new(1, 0, 0)) * orbitRadius
                        if wallHit(from, goal) then goal = center end
                    end
                    if goal and (goal - from).Magnitude > 3 then moveTo(hum, hrp, goal) end
                    status = string.format("Menunggu musuh · HP %d", hp)
                    return
                end
                local bestS, bestP = -math.huge, nil
                for _, dir in ipairs(DIRS) do
                    local s, p = score(from, dir, center, list, margin, hz)
                    if s > bestS then bestS, bestP = s, p end
                end
                if bestS < -50 and os.clock() - lastFlip > 1.5 then
                    orbitDir = -orbitDir
                    lastFlip = os.clock()
                    for _, dir in ipairs(DIRS) do
                        local s, p = score(from, dir, center, list, margin, hz)
                        if s > bestS then bestS, bestP = s, p end
                    end
                end
                if bestP then
                    moveTo(hum, hrp, bestP)
                    local hd = bestP - from
                    if hd.Magnitude > 0.1 then lastHeading = hd.Unit end
                end
                local nearest = math.huge
                for _, e in ipairs(list) do nearest = math.min(nearest, (e.p - from).Magnitude) end
                status = string.format("Kite · %d musuh · terdekat %s · HP %d%s%s", #list,
                    nearest < math.huge and string.format("%.0f", nearest) or "-", hp,
                    #hz > 0 and " · lava!" or "", Goal and " · ke titik unit" or "")
            end))
        end
    end
end)

---------------------------------------------------------------------
-- macro: rekam
---------------------------------------------------------------------
local Rec = { on = false, actions = {}, map = nil }
local Play = { on = false, actions = nil, idx = 1, idMap = {}, map = nil }
local function macroPath(map) return MACRO_DIR .. "/" .. tostring(map or "survival") .. ".json" end
local function curMap()
    if M.mapId then return M.mapId end
    -- script dijalankan di tengah match: MapId (dari vote) belum terbaca
    local c = M.ctx or Ctx.model
    local okA, attr = pcall(function()
        return c and (c:GetAttribute("MapId") or (c:FindFirstChild("Map") and c.Map:GetAttribute("MapId")))
    end)
    if okA and type(attr) == "string" and attr ~= "" then M.mapId = attr return attr end
    if Opt.lastMap ~= "" then return Opt.lastMap end
    return "survival"
end
local function curMacro()
    if Opt.selectedMacro ~= "" then return Opt.selectedMacro end
    return curMap()
end
local function listSurvMacros()
    local out = {}
    local ok, files = pcall(function() return listfiles and listfiles(MACRO_DIR) end)
    if ok and type(files) == "table" then
        for _, pth in ipairs(files) do
            local n = tostring(pth):match("([^/\\]+)$")
            if n and n:match("%.json$") then out[#out + 1] = (n:gsub("%.json$", "")) end
        end
    end
    table.sort(out)
    return out
end
-- muat & simpan memori kematian; catat tiap karakter mati, lalu dipakai pointScore untuk menghindar
do
    local d = readJson(DEATH_FILE)
    if type(d) == "table" then deaths = d end
end
local function recordDeath()
    if not lastAlivePos then return end
    local map = curMap()
    deaths[map] = deaths[map] or {}
    local cx = math.floor(lastAlivePos.X / 8 + 0.5) * 8
    local cz = math.floor(lastAlivePos.Z / 8 + 0.5) * 8
    for _, dc in ipairs(deaths[map]) do
        if math.abs(dc.x - cx) <= 8 and math.abs(dc.z - cz) <= 8 then
            dc.n = dc.n + 1
            writeJson(DEATH_FILE, deaths)
            log(string.format("Belajar titik maut (%d,%d) x%d", cx, cz, dc.n))
            return
        end
    end
    table.insert(deaths[map], { x = cx, z = cz, n = 1 })
    if #deaths[map] > 60 then table.remove(deaths[map], 1) end
    writeJson(DEATH_FILE, deaths)
    log(string.format("Belajar titik maut (%d,%d)", cx, cz))
end
local function hookChar(char)
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if hum then conns[#conns + 1] = hum.Died:Connect(function() pcall(recordDeath) end) end
end
conns[#conns + 1] = LocalPlayer.CharacterAdded:Connect(function(c) task.wait(0.3) hookChar(c) end)
if LocalPlayer.Character then hookChar(LocalPlayer.Character) end
-- segarkan daftar titik maut untuk map yang sedang dimainkan (curMap sudah terdefinisi di sini)
task.spawn(function()
    while running do
        deathCells = deaths[curMap()]
        task.wait(2)
    end
end)
local function saveMacro(map, actions)
    ensureFolder("ArdHub")
    ensureFolder(MACRO_DIR)
    writeJson(macroPath(map), { version = VERSION, map = map, actions = actions })
    Opt.lastMap = map
    writeJson(CFG_FILE, Opt)
end
local function loadMacro(map)
    local d = readJson(macroPath(map))
    local acts = type(d) == "table" and type(d.actions) == "table" and d.actions or nil
    -- map belum terbaca / macro map ini belum ada: pakai macro terakhir
    if not acts and map ~= Opt.lastMap and Opt.lastMap ~= "" and not M.mapId then
        d = readJson(macroPath(Opt.lastMap))
        acts = type(d) == "table" and type(d.actions) == "table" and d.actions or nil
    end
    return acts
end
-- import: JSON hasil tombol Salin ({map, actions}) atau daftar aksi saja
local function importMacro(text)
    local ok, d = pcall(function() return HttpService:JSONDecode(text) end)
    if not ok or type(d) ~= "table" then return false, "JSON tidak valid" end
    local acts = d.actions or d
    if type(acts) ~= "table" or #acts == 0 then return false, "tidak ada aksi di dalamnya" end
    for i, a in ipairs(acts) do
        if type(a) ~= "table" or type(a.Type) ~= "string" then return false, "aksi #" .. i .. " rusak" end
        if a.Type == "Place" and (type(a.Pos) ~= "table" or #a.Pos < 3 or type(a.Unit) ~= "string") then
            return false, "aksi #" .. i .. " (Place) tanpa posisi / unit"
        end
    end
    local map = (type(d.map) == "string" and d.map ~= "") and d.map or curMap()
    saveMacro(map, acts)
    return true, map, #acts
end
local function v3t(v) return { math.floor(v.X * 1000 + 0.5) / 1000, math.floor(v.Y * 1000 + 0.5) / 1000, math.floor(v.Z * 1000 + 0.5) / 1000 } end

local function recordCall(self, args, results)
    if not Rec.on or typeof(self) ~= "Instance" then return end
    local name = self.Name
    local base = { Wave = M.wave, Time = math.floor(elapsed() * 10 + 0.5) / 10 }
    if name == "PlaceUnit" then
        local info = args[2]
        if results[1] ~= true or type(args[1]) ~= "string" or type(info) ~= "table" or typeof(info.Position) ~= "Vector3" then return end
        local _, _, hrp = charParts()
        base.Type, base.Unit = "Place", args[1]
        base.Pos = v3t(info.Position)
        base.Rot = tonumber(info.Rotation) or 180
        base.ID = tonumber(results[2])
        base.Cash = M.cash
        base.Dist = hrp and math.floor((flat(hrp.Position) - flat(info.Position)).Magnitude * 10 + 0.5) / 10 or nil
        Rec.actions[#Rec.actions + 1] = base
        -- biaya: dari StatMetricBatch TotalSpent (datang sesaat setelahnya)
        task.delay(2, function()
            if base.ID and unitCost[base.ID] then base.Cost = unitCost[base.ID] end
        end)
        log(string.format("Rekam #%d taruh %s (wave %d, %.0fs)", #Rec.actions, tostring(args[1]):gsub("^unit_", ""), base.Wave, base.Time))
    elseif name == "ToggleAutoUpgrade" and tonumber(args[1]) then
        base.Type, base.ID = "AutoUpgrade", tonumber(args[1])
        -- balasan server: true, <status auto upgrade sesudah ditekan>
        if results[1] == true and type(results[2]) == "boolean" then base.State = results[2] end
        Rec.actions[#Rec.actions + 1] = base
        log(string.format("Rekam #%d auto upgrade %s (wave %d)", #Rec.actions,
            base.State == nil and "ditekan" or (base.State and "ON" or "OFF"), base.Wave))
    elseif name == "SellUnit" and tonumber(args[1]) then
        base.Type, base.ID = "Sell", tonumber(args[1])
        Rec.actions[#Rec.actions + 1] = base
        log(string.format("Rekam #%d jual unit (wave %d)", #Rec.actions, base.Wave))
    end
end
local WATCH = { PlaceUnit = true, ToggleAutoUpgrade = true, SellUnit = true }
local hookOk = false
do
    local wrap = newcclosure or function(f) return f end
    local lastKey = {}
    local function handle(self, method, args, results)
        if not (running and Rec.on) then return end
        local key = tostring(self) .. method .. tostring(args[1])
        if lastKey[key] and os.clock() - lastKey[key] < 0.05 then return end
        lastKey[key] = os.clock()
        recordCall(self, args, results)
    end
    if hookmetamethod and getnamecallmethod then
        pcall(function()
            local oldNC
            oldNC = hookmetamethod(game, "__namecall", wrap(function(self, ...)
                if running and Rec.on and not (checkcaller and checkcaller()) and typeof(self) == "Instance"
                    and WATCH[self.Name] and getnamecallmethod() == "InvokeServer" then
                    local args = table.pack(...)
                    local results = table.pack(oldNC(self, ...))
                    task.spawn(handle, self, "InvokeServer", args, results)
                    return table.unpack(results, 1, results.n)
                end
                return oldNC(self, ...)
            end))
            hookOk = oldNC ~= nil
        end)
    end
    if hookfunction then
        pcall(function()
            local inst = Instance.new("RemoteFunction")
            local old
            old = hookfunction(inst.InvokeServer, wrap(function(self, ...)
                if running and Rec.on and not (checkcaller and checkcaller()) and typeof(self) == "Instance" and WATCH[self.Name] then
                    local args = table.pack(...)
                    local results = table.pack(old(self, ...))
                    task.spawn(handle, self, "InvokeServer", args, results)
                    return table.unpack(results, 1, results.n)
                end
                return old(self, ...)
            end))
            hookOk = hookOk or old ~= nil
        end)
    end
end
local function stopRecord(reason)
    if not Rec.on then return end
    Rec.on = false
    for _, a in ipairs(Rec.actions) do
        if a.Type == "Place" and not a.Cost and a.ID and unitCost[a.ID] then a.Cost = unitCost[a.ID] end
    end
    if #Rec.actions > 0 then
        Rec.map = Rec.map or curMap()
        saveMacro(Rec.map, Rec.actions)
        log(string.format("Macro disimpan: %s (%d aksi)%s", Rec.map, #Rec.actions, reason and (" · " .. reason) or ""))
    else
        log("Rekam berhenti, tidak ada aksi")
    end
end

---------------------------------------------------------------------
-- macro: play
---------------------------------------------------------------------
local function enemiesNear(p, r)
    for _, e in ipairs(enemies()) do
        if (e.p - p).Magnitude < r then return true end
    end
    return false
end
local function condText(a)
    local need = {}
    if Opt.useWave and (a.Wave or 0) > M.wave then need[#need + 1] = "wave " .. a.Wave end
    if Opt.useTime and (a.Time or 0) > elapsed() then need[#need + 1] = string.format("%.0fs", a.Time) end
    if Opt.useCash and a.Type == "Place" and a.Cost and M.cash and M.cash < a.Cost then
        need[#need + 1] = "cash " .. a.Cost
    end
    return need
end
local function failKind(msg)
    local m = tostring(msg or ""):lower()
    if m:find("cash") or m:find("money") or m:find("afford") then return "cash" end
    if m:find("limit") or m:find("max") then return "limit" end
    if m:find("right now") then return "notready" end
    return "position"
end
local attempt = 0
-- jalankan satu aksi Place; return true = selesai (ditaruh / dilewati)
local function doPlace(a)
    local pos = Vector3.new(a.Pos[1], a.Pos[2], a.Pos[3])
    local target = flat(pos)
    -- saat rekam unit berhasil ditaruh dari jarak a.Dist: coba dari jarak itu dulu, baru mendekat kalau ditolak
    local near = math.clamp((tonumber(a.Dist) or DEFAULT_PLACE_RANGE) + 1, 6, 50)
    local started, fails, offset = os.clock(), 0, Vector3.zero
    local walkLog = os.clock()
    local rf = findRemote("PlaceUnit", true)
    if not rf then log("Remote PlaceUnit tidak ditemukan") return true end
    while running and Play.on and not M.ended do
        local _, hum, hrp = charParts()
        if not hrp then Goal = nil task.wait(0.5) continue end
        local dist = (flat(hrp.Position) - target).Magnitude
        if dist > near then
            if Opt.placeMode == "Teleport" and not enemiesNear(target, TELEPORT_SAFE) then
                local land = pos + Vector3.new(math.random(-20, 20) / 10, 3, math.random(-20, 20) / 10)
                pcall(function()
                    hrp.CFrame = CFrame.lookAt(land, Vector3.new(pos.X, land.Y, pos.Z))
                    hrp.AssemblyLinearVelocity = Vector3.zero
                end)
                Goal = nil
                macroStatus = "Teleport ke titik " .. tostring(a.Unit)
                task.wait(0.35)
            else
                if not Goal or Goal.p ~= target then Goal = { p = target } end
                if os.clock() - walkLog > 10 then
                    walkLog = os.clock()
                    log(string.format("Menuju %s, masih %.0f stud (perlu ≤ %.0f)", tostring(a.Unit):gsub("^unit_", ""), dist, near))
                end
                macroStatus = string.format("Ke titik %s (%.0f stud)%s", tostring(a.Unit):gsub("^unit_", ""), dist,
                    Opt.placeMode == "Teleport" and " · musuh dekat titik, jalan" or "")
                task.wait(0.2)
            end
        else
            attempt = attempt + 1
            local p = pos + offset
            local info = {
                Valid = true, WasFastPlaced = false, Position = p, Attempt = attempt,
                Rotation = a.Rot or 180,
                CF = CFrame.new(p) * CFrame.Angles(0, math.rad(a.Rot or 180), 0),
            }
            local res = table.pack(pcall(rf.InvokeServer, rf, a.Unit, info))
            if res[1] and res[2] == true then
                Goal = nil
                if a.ID and tonumber(res[3]) then Play.idMap[a.ID] = tonumber(res[3]) end
                log(string.format("Taruh %s ✓", tostring(a.Unit):gsub("^unit_", "")))
                return true
            end
            local why = res[1] and tostring(res[3]) or ("error " .. tostring(res[2]))
            local kind = failKind(why)
            fails = fails + 1
            if kind == "cash" then
                macroStatus = "Menunggu cash untuk " .. tostring(a.Unit) .. (M.cash and (" (" .. M.cash .. ")") or "")
                Goal = nil -- tidak perlu berdiri di titik sambil menunggu cash
                task.wait(0.8)
            elseif kind == "limit" then
                log("Dilewati " .. tostring(a.Unit) .. ": " .. why)
                Goal = nil
                if a.ID then Play.idMap[a.ID] = false end
                return true
            else
                if fails == 1 or fails % 5 == 0 then log("Ditolak: " .. why) end
                -- mungkin terlalu jauh: dekati lagi; setelah beberapa kali coba geser titik
                near = math.max(4, math.min(near, dist) - 6)
                if fails > 6 then offset = Vector3.new(math.random(-30, 30) / 10, 0, math.random(-30, 30) / 10) end
                if os.clock() - started > 40 then
                    log("Dilewati " .. tostring(a.Unit) .. " (40 dtk gagal)")
                    Goal = nil
                    if a.ID then Play.idMap[a.ID] = false end
                    return true
                end
                task.wait(0.5)
            end
        end
    end
    Goal = nil
    return false
end
local function doUnitAction(a)
    local id = a.ID and Play.idMap[a.ID]
    if id == false then return true end
    id = id or a.ID
    if a.Type == "AutoUpgrade" then
        -- tekan sekali seperti saat rekam; kalau status rekaman diketahui dan hasilnya beda, tekan lagi
        local ok, r1, state = send("ToggleAutoUpgrade", id)
        if a.State ~= nil and ok and r1 == true and type(state) == "boolean" and state ~= a.State then
            task.wait(0.3)
            ok, r1, state = send("ToggleAutoUpgrade", id)
        end
        log(string.format("Auto upgrade unit %s: %s", tostring(id),
            type(state) == "boolean" and (state and "ON" or "OFF") or "ditekan"))
    elseif a.Type == "Sell" then
        send("SellUnit", id)
        log("Jual unit " .. tostring(id))
    end
    return true
end
local function startPlay()
    local map = curMacro()
    local acts = loadMacro(map)
    if not acts or #acts == 0 then
        log("Belum ada macro untuk " .. map)
        Play.on = false
        return false
    end
    if Opt.selectedMacro == "" and map ~= Opt.lastMap and not M.mapId then map = Opt.lastMap end
    Play.actions, Play.idx, Play.idMap, Play.map = acts, 1, {}, map
    if Opt.lastMap ~= map then Opt.lastMap = map saveCfg() end
    log(string.format("Play %s: %d aksi", map, #acts))
    return true
end
macroActive = function() return Play.on end
task.spawn(function()
    while running do
        task.wait(0.25)
        if Play.on and not M.ended then
            reportErr("macro", pcall(function()
                if not Play.actions or (Opt.selectedMacro == "" and M.mapId and Play.map ~= M.mapId) then
                    if not startPlay() then return end
                end
                local a = Play.actions[Play.idx]
                if not a then macroStatus = "Macro selesai (" .. #Play.actions .. " aksi)" return end
                local need = condText(a)
                if #need > 0 then
                    macroStatus = string.format("#%d %s · tunggu %s", Play.idx,
                        a.Type == "Place" and tostring(a.Unit):gsub("^unit_", "") or a.Type, table.concat(need, ", "))
                    return
                end
                local done
                if a.Type == "Place" then done = doPlace(a) else done = doUnitAction(a) end
                if done then Play.idx = Play.idx + 1 end
            end))
        elseif not Play.on then
            Goal = nil
        end
    end
end)

---------------------------------------------------------------------
-- akhir match, replay, vote, auto skip
---------------------------------------------------------------------
onIn("ShowGameEnd", function(c, info)
    M.ended = true
    Goal = nil
    local w = type(info) == "table" and info.WavesCleared
    log(string.format("Match selesai (wave %d%s)", M.wave, w and (", clear " .. tostring(w)) or ""))
    stopRecord("match selesai")
    if Opt.autoReplay then
        task.delay(3, function()
            if not (running and Opt.autoReplay) or M.ctx ~= c then return end
            local ok = send("RestartGame", c, false)
            task.wait(4)
            if M.ctx == c then send("ReplayHeld", c, true) end
            log("Replay dikirim" .. (ok and "" or " (RestartGame gagal, pakai ReplayHeld)"))
        end)
    end
end)
onNewCtx = function(c)
    Play.idx, Play.idMap = 1, {}
    Play.actions = nil
    table.clear(unitCost)
    if Opt.gameSpeed ~= 1 then task.delay(1, function() if running then applySpeed() end end) end
    log("Match baru terbaca")
end
onIn("StartDifficultyVote", function(c, info)
    if not Opt.autoVote then return end
    if type(info) == "table" and type(info.DifficultyVote) == "table" and info.DifficultyVote[LocalPlayer.Name] then return end
    task.delay(1, function()
        if not running then return end
        local id = "dif_" .. Opt.diff:lower()
        send("PlaceDifficultyVote", c, id)
        log("Vote " .. Opt.diff)
        if Opt.autoSkip then task.delay(2, function() send("SetAutoSkip", true) end) end
    end)
end)

---------------------------------------------------------------------
-- tampilan
---------------------------------------------------------------------
local T = {
    bg = Color3.fromRGB(15, 23, 42), alt = Color3.fromRGB(30, 41, 59), line = Color3.fromRGB(51, 65, 85),
    ink = Color3.fromRGB(248, 250, 252), muted = Color3.fromRGB(203, 213, 225), brand = Color3.fromRGB(167, 139, 250),
    red = Color3.fromRGB(248, 113, 113), green = Color3.fromRGB(74, 222, 128),
}
local function new(class, props)
    local inst = Instance.new(class)
    for k, v in pairs(props) do if k ~= "Parent" then inst[k] = v end end
    if props.Parent then inst.Parent = props.Parent end
    return inst
end
local function corner(p, r) new("UICorner", { CornerRadius = UDim.new(0, r), Parent = p }) end
pcall(function()
    for _, p in ipairs({ game:GetService("CoreGui"), LocalPlayer:FindFirstChild("PlayerGui"), gethui and gethui() }) do
        for _, n in ipairs({ "ArdAutoKite", "ArdSurvivalMacro" }) do
            local o = p and p:FindFirstChild(n)
            if o then o:Destroy() end
        end
    end
end)
local gui = new("ScreenGui", { Name = "ArdSurvivalMacro", ResetOnSpawn = false, DisplayOrder = 55, IgnoreGuiInset = true })
do
    local ok = pcall(function() gui.Parent = (gethui and gethui()) or game:GetService("CoreGui") end)
    if not ok or not gui.Parent then gui.Parent = LocalPlayer:WaitForChild("PlayerGui") end
end
local W, H = 312, 486
local win = new("Frame", {
    Size = UDim2.new(0, W, 0, H), Position = UDim2.new(1, -W - 16, 0, 70),
    BackgroundColor3 = T.bg, BorderSizePixel = 0, Active = true, ClipsDescendants = true, Parent = gui,
})
corner(win, 12)
new("UIStroke", { Color = T.line, Thickness = 1, Parent = win })
local top = new("Frame", { Size = UDim2.new(1, 0, 0, 32), BackgroundTransparency = 1, Active = true, Parent = win })
new("TextLabel", {
    Size = UDim2.new(1, -80, 1, 0), Position = UDim2.new(0, 12, 0, 0), BackgroundTransparency = 1,
    Text = "GTD Survival Macro v" .. VERSION, TextColor3 = T.ink, Font = Enum.Font.GothamBold, TextSize = 14,
    TextXAlignment = Enum.TextXAlignment.Left, Parent = top,
})
local function topBtn(text, x)
    local b = new("TextButton", {
        Size = UDim2.new(0, 24, 0, 24), Position = UDim2.new(1, x, 0, 4), BackgroundColor3 = T.alt, BorderSizePixel = 0,
        AutoButtonColor = false, Text = text, TextColor3 = T.muted, Font = Enum.Font.GothamBold, TextSize = 12, Parent = top,
    })
    corner(b, 6)
    return b
end
local closeBtn = topBtn("X", -30)
local minBtn = topBtn("–", -58)
local function section(text, y)
    new("TextLabel", {
        Size = UDim2.new(1, -24, 0, 14), Position = UDim2.new(0, 12, 0, y), BackgroundTransparency = 1, Text = text,
        TextColor3 = T.brand, Font = Enum.Font.GothamBold, TextSize = 11, TextXAlignment = Enum.TextXAlignment.Left, Parent = win,
    })
end
local function btn(x, y, w)
    local b = new("TextButton", {
        Size = UDim2.new(0, w, 0, 28), Position = UDim2.new(0, x, 0, y), BackgroundColor3 = T.alt, BorderSizePixel = 0,
        AutoButtonColor = false, Text = "", TextColor3 = T.ink, Font = Enum.Font.GothamBold, TextSize = 12, Parent = win,
    })
    corner(b, 7)
    return b
end
local BW3 = math.floor((W - 24 - 12) / 3)
local function col(i) return 12 + (i - 1) * (BW3 + 6) end
local BW4 = math.floor((W - 24 - 18) / 4)
local function col4(i) return 12 + (i - 1) * (BW4 + 6) end
-- Gerak
section("GERAK", 36)
local kiteB = btn(col4(1), 52, BW4)
local modeB = btn(col4(2), 52, BW4)
local radiusB = btn(col4(3), 52, BW4)
local speedB = btn(col4(4), 52, BW4)
-- Macro
section("MACRO", 86)
local recB = btn(col4(1), 102, BW4)
local playB = btn(col4(2), 102, BW4)
local copyB = btn(col4(3), 102, BW4)
local pilihB = btn(col4(4), 102, BW4)
section("SYARAT PENEMPATAN (semua yang ON harus terpenuhi)", 136)
local waveB = btn(col(1), 152, BW3)
local timeB = btn(col(2), 152, BW3)
local cashB = btn(col(3), 152, BW3)
local placeB = btn(12, 186, W - 24)
section("LOOP", 220)
local replayB = btn(col(1), 236, BW3)
local voteB = btn(col(2), 236, BW3)
local diffB = btn(col(3), 236, BW3)
local importBox = new("TextBox", {
    Size = UDim2.new(0, 172, 0, 28), Position = UDim2.new(0, 12, 0, 270), BackgroundColor3 = T.alt,
    BorderSizePixel = 0, ClearTextOnFocus = false, MultiLine = false, Text = "", PlaceholderText = "Tempel JSON (Import) / ketik nama (Buat)",
    PlaceholderColor3 = T.muted, TextColor3 = T.ink, Font = Enum.Font.Code, TextSize = 11, TextXAlignment = Enum.TextXAlignment.Left,
    ClipsDescendants = true, Parent = win,
})
corner(importBox, 7)
new("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6), Parent = importBox })
local importB = btn(190, 270, 52)
local buatB = btn(248, 270, 52)
local function label(y, h)
    return new("TextLabel", {
        Size = UDim2.new(1, -24, 0, h), Position = UDim2.new(0, 12, 0, y), BackgroundTransparency = 1, Text = "",
        TextColor3 = T.muted, Font = Enum.Font.Gotham, TextSize = 12, TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Parent = win,
    })
end
local matchL = label(304, 16)
local statusL = label(321, 16)
local macroL = label(338, 30)
local rangeL = label(368, 16)
local logBox = new("TextLabel", {
    Size = UDim2.new(1, -24, 0, H - 396), Position = UDim2.new(0, 12, 0, 388), BackgroundColor3 = T.alt, BorderSizePixel = 0,
    Text = "", TextColor3 = T.ink, Font = Enum.Font.Code, TextSize = 11, TextWrapped = true,
    TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Bottom, ClipsDescendants = true, Parent = win,
})
corner(logBox, 7)
new("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingBottom = UDim.new(0, 4), Parent = logBox })
do -- geser jendela
    local dragging, start, startPos
    conns[#conns + 1] = top.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging, start, startPos = true, input.Position, win.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then dragging = false end
            end)
        end
    end)
    conns[#conns + 1] = UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local d = input.Position - start
            win.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end)
end
local minimized = false
minBtn.MouseButton1Click:Connect(function()
    minimized = not minimized
    win.Size = UDim2.new(0, W, 0, minimized and 32 or H)
    minBtn.Text = minimized and "+" or "–"
end)
local function on(b, v, text)
    b.Text = text
    b.BackgroundColor3 = v and T.brand or T.alt
    b.TextColor3 = v and T.bg or T.ink
end
kiteB.MouseButton1Click:Connect(function()
    Opt.kite = not Opt.kite
    if not Opt.kite then
        local _, hum, hrp = charParts()
        if hum then hum:MoveTo(hrp.Position) end
        status = "Mati"
    end
    saveCfg()
    log("Auto Kite " .. (Opt.kite and "ON" or "OFF"))
end)
modeB.MouseButton1Click:Connect(function()
    Opt.mode = Opt.mode == "Bebas" and "Lingkaran" or "Bebas"
    saveCfg()
end)
radiusB.MouseButton1Click:Connect(function()
    local i = 1
    for k, v in ipairs(RADII) do if v == Opt.radius then i = k end end
    Opt.radius = RADII[i % #RADII + 1]
    saveCfg()
end)
speedB.MouseButton1Click:Connect(function()
    local i = table.find(GAME_SPEEDS, Opt.gameSpeed) or 1
    Opt.gameSpeed = GAME_SPEEDS[i % #GAME_SPEEDS + 1]
    applySpeed()
    saveCfg()
    log("Game Speed " .. tostring(Opt.gameSpeed) .. "x")
end)
recB.MouseButton1Click:Connect(function()
    if Rec.on then stopRecord("dihentikan") return end
    if not hookOk then log("Executor tidak mendukung hook: rekam tidak bisa") return end
    if Play.on then Play.on = false log("Play dihentikan untuk merekam") end
    refreshCtx()
    Rec.on, Rec.actions, Rec.map = true, {}, curMacro()
    log("Rekam ON (" .. Rec.map .. "). Taruh unit seperti biasa.")
end)
playB.MouseButton1Click:Connect(function()
    if Rec.on then log("Hentikan rekam dulu") return end
    Play.on = not Play.on
    if Play.on then
        refreshCtx()
        Play.actions = nil
        startPlay()
        if not Opt.kite then log("Peringatan: Kite masih OFF, karakter tidak akan menghindar") end
    else
        Goal = nil
        macroStatus = "-"
        log("Play OFF")
    end
end)
copyB.MouseButton1Click:Connect(function()
    local map = curMacro()
    local acts = loadMacro(map)
    if not acts then log("Belum ada macro untuk " .. map) return end
    local ok = setclipboard and pcall(setclipboard, HttpService:JSONEncode({ map = map, actions = acts }))
    log(ok and ("Macro " .. map .. " disalin") or "setclipboard tidak didukung")
end)
-- daftar pilih macro (dropdown)
local macroMenu = new("ScrollingFrame", {
    Size = UDim2.new(0, W - 24, 0, 150), Position = UDim2.new(0, 12, 0, 130), BackgroundColor3 = T.bg,
    BorderSizePixel = 0, Visible = false, ZIndex = 50, ScrollBarThickness = 4, ScrollBarImageColor3 = T.line,
    CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y, Parent = win,
})
corner(macroMenu, 8)
new("UIStroke", { Color = T.line, Thickness = 1, Parent = macroMenu })
new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder, Parent = macroMenu })
new("UIPadding", { PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4), PaddingLeft = UDim.new(0, 4),
    PaddingRight = UDim.new(0, 4), Parent = macroMenu })
local function selectMacro(name)
    Opt.selectedMacro = name
    saveCfg()
    if Play.on then Play.actions = nil end
    macroMenu.Visible = false
    log("Macro dipilih: " .. (name ~= "" and name or "otomatis (ikut map)"))
end
local function rebuildMacroMenu()
    for _, c in ipairs(macroMenu:GetChildren()) do if c:IsA("TextButton") then c:Destroy() end end
    local opts = { { "", "otomatis (ikut map)" } }
    for _, f in ipairs(listSurvMacros()) do opts[#opts + 1] = { f, f } end
    for _, o in ipairs(opts) do
        local sel = o[1] == Opt.selectedMacro
        local b = new("TextButton", {
            Size = UDim2.new(1, 0, 0, 26), BackgroundColor3 = sel and T.brand or T.alt, BorderSizePixel = 0,
            AutoButtonColor = true, Text = o[2], TextColor3 = sel and T.bg or T.ink, Font = Enum.Font.Gotham,
            TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 51, Parent = macroMenu,
        })
        corner(b, 6)
        new("UIPadding", { PaddingLeft = UDim.new(0, 8), Parent = b })
        b.MouseButton1Click:Connect(function() selectMacro(o[1]) end)
    end
end
pilihB.MouseButton1Click:Connect(function()
    if macroMenu.Visible then macroMenu.Visible = false return end
    rebuildMacroMenu()
    macroMenu.Visible = true
end)
importB.MouseButton1Click:Connect(function()
    local text = importBox.Text
    if text:gsub("%s", "") == "" then log("Tempel JSON macro dulu di kotak Import") return end
    local ok, mapOrErr, n = importMacro(text)
    if ok then
        importBox.Text = ""
        log(string.format("Import berhasil: %s (%d aksi)", mapOrErr, n))
        if Play.on then Play.actions = nil end -- play memuat ulang macro baru
    else
        log("Import gagal: " .. tostring(mapOrErr))
    end
end)
buatB.MouseButton1Click:Connect(function()
    local name = importBox.Text:gsub("%.json$", ""):gsub("[^%w%-_ ]", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then log("Ketik nama macro di kotak, lalu tekan Buat") return end
    ensureFolder("ArdHub") ensureFolder(MACRO_DIR)
    local exists = isfile and select(2, pcall(isfile, macroPath(name))) == true
    if exists then log("Macro '" .. name .. "' sudah ada") return end
    saveMacro(name, {})
    importBox.Text = ""
    Opt.selectedMacro = name
    saveCfg()
    if Play.on then Play.actions = nil end
    log("Macro dibuat & dipilih: " .. name .. ". Tekan Rekam untuk mengisi.")
end)
waveB.MouseButton1Click:Connect(function() Opt.useWave = not Opt.useWave saveCfg() end)
timeB.MouseButton1Click:Connect(function() Opt.useTime = not Opt.useTime saveCfg() end)
cashB.MouseButton1Click:Connect(function() Opt.useCash = not Opt.useCash saveCfg() end)
placeB.MouseButton1Click:Connect(function()
    Opt.placeMode = Opt.placeMode == "Jalan" and "Teleport" or "Jalan"
    saveCfg()
end)
replayB.MouseButton1Click:Connect(function() Opt.autoReplay = not Opt.autoReplay saveCfg() end)
voteB.MouseButton1Click:Connect(function() Opt.autoVote = not Opt.autoVote saveCfg() end)
diffB.MouseButton1Click:Connect(function()
    local i = table.find(DIFFS, Opt.diff) or 1
    Opt.diff = DIFFS[i % #DIFFS + 1]
    saveCfg()
end)
task.spawn(function()
    while running do
        pcall(function()
            on(kiteB, Opt.kite, "Kite " .. (Opt.kite and "ON" or "OFF"))
            on(modeB, false, Opt.mode)
            on(radiusB, false, "Radius " .. Opt.radius)
            on(speedB, Opt.gameSpeed ~= 1, "Speed " .. tostring(Opt.gameSpeed) .. "x")
            on(recB, Rec.on, Rec.on and ("● Rekam " .. #Rec.actions) or "Rekam")
            recB.BackgroundColor3 = Rec.on and T.red or T.alt
            on(playB, Play.on, Play.on and "■ Stop" or "▶ Play")
            on(copyB, false, "Salin")
            on(pilihB, Opt.selectedMacro ~= "", "Pilih")
            on(waveB, Opt.useWave, "Wave " .. (Opt.useWave and "ON" or "OFF"))
            on(timeB, Opt.useTime, "Waktu " .. (Opt.useTime and "ON" or "OFF"))
            on(cashB, Opt.useCash, "Cash " .. (Opt.useCash and "ON" or "OFF"))
            on(placeB, Opt.placeMode == "Teleport", "Ke titik unit: " .. (Opt.placeMode == "Jalan"
                and "Jalan (aman)" or "Teleport (jika titik bebas musuh)"))
            on(replayB, Opt.autoReplay, "Replay " .. (Opt.autoReplay and "ON" or "OFF"))
            on(voteB, Opt.autoVote, "Vote " .. (Opt.autoVote and "ON" or "OFF"))
            on(diffB, false, Opt.diff)
            on(importB, false, "Import")
            on(buatB, false, "Buat")
            matchL.Text = string.format("Map: %s · Wave %d · %ds · Cash %s", M.mapId and M.mapId:gsub("^map_", "") or "-",
                M.wave, math.floor(elapsed()), M.cash and tostring(M.cash) or "-")
            statusL.Text = "Gerak: " .. status
            if Play.on and Play.actions then
                macroL.Text = string.format("Macro %d/%d: %s", math.min(Play.idx, #Play.actions), #Play.actions, macroStatus)
            else
                local selName = Opt.selectedMacro ~= "" and Opt.selectedMacro or ("otomatis (" .. curMap() .. ")")
                macroL.Text = "Macro dipakai: " .. selName .. (Rec.on and " · merekam..." or "")
            end
            local r = {}
            for k, v in pairs(ranges) do r[#r + 1] = tostring(k):gsub("^enemy_", "") .. " " .. tostring(v) end
            table.sort(r)
            rangeL.Text = "Jarak serang: " .. (#r > 0 and table.concat(r, " · ") or ("belum ada (pakai " .. DEFAULT_RANGE .. ")"))
            if uiDirty then
                uiDirty = false
                logBox.Text = table.concat(logLines, "\n")
            end
        end)
        task.wait(0.3)
    end
end)

log("Siap v" .. VERSION .. (hookOk and "" or " · hook gagal, rekam tidak bisa"))
if Opt.gameSpeed ~= 1 then task.delay(2, function() if running then applySpeed() end end) end
local function stop()
    running = false
    Opt.kite, Play.on, Goal = false, false, nil
    if Rec.on then stopRecord("script ditutup") end
    for _, c in ipairs(conns) do pcall(c.Disconnect, c) end
    pcall(function() gui:Destroy() end)
end
env.__ArdSurvivalMacro = stop
closeBtn.MouseButton1Click:Connect(stop)
