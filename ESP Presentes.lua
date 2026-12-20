--[[
    Grau SP - ESP de Presentes
    Creditos FACADA_ZX

    Botao ESP : abre / minimiza o painel (segure e arraste para mover)
    Switch    : liga / desliga o ESP dos presentes
    Nomes     : palavras que o ESP procura (separe com virgula)
]]

local Players          = game:GetService("Players")
local Workspace        = game:GetService("Workspace")
local UserInputService = game:GetService("UserInputService")
local TweenService     = game:GetService("TweenService")

local LocalPlayer = Players.LocalPlayer

------------------------------------------------------------
-- CONFIGURACAO
------------------------------------------------------------
local CONFIG = {
    Palavras      = "presente, present, gift", -- nomes que o ESP procura
    TamanhoMaximo = 40,                        -- ignora objetos grandes (mapa, containers)
    MaxHighlights = 30,                        -- o Roblox desenha no maximo 31 por vez
    Intervalo     = 0.25,                      -- segundos entre atualizacoes
    CorContorno   = Color3.fromRGB(255, 80, 90),
    CorPreench    = Color3.fromRGB(255, 205, 70),
    CorTexto      = Color3.fromRGB(255, 235, 150),
}

local COR_FUNDO = Color3.fromRGB(22, 22, 28)
local COR_BORDA = Color3.fromRGB(58, 58, 74)
local COR_OFF   = Color3.fromRGB(70, 70, 88)
local COR_ON    = Color3.fromRGB(60, 200, 120)
local COR_BOTAO = Color3.fromRGB(30, 30, 40)
local COR_MUTED = Color3.fromRGB(150, 150, 170)

------------------------------------------------------------
-- LIMPA EXECUCAO ANTERIOR
------------------------------------------------------------
local env = (getgenv and getgenv()) or _G
if env.GrauSP_ESP_Unload then
    pcall(env.GrauSP_ESP_Unload)
end

------------------------------------------------------------
-- UTIL
------------------------------------------------------------
local function getUiParent()
    if gethui then
        local ok, ui = pcall(gethui)
        if ok and typeof(ui) == "Instance" then
            return ui
        end
    end
    local ok, core = pcall(function()
        local c = game:GetService("CoreGui")
        local t = Instance.new("Folder")
        t.Parent = c
        t:Destroy()
        return c
    end)
    if ok and core then
        return core
    end
    return LocalPlayer:WaitForChild("PlayerGui")
end

local uiParent = getUiParent()

local function new(class, props, parent)
    local obj = Instance.new(class)
    for k, v in pairs(props) do
        obj[k] = v
    end
    obj.Parent = parent
    return obj
end

local uiConns = {}
local function bind(signal, fn)
    local c = signal:Connect(fn)
    table.insert(uiConns, c)
    return c
end

------------------------------------------------------------
-- ESTADO
------------------------------------------------------------
local keywords     = {}
local tracked      = {}   -- [alvo] = { Target, Part, Highlight, Billboard, Label }
local trackedCount = 0
local espEnabled   = false
local espToken     = 0
local espConns     = {}
local panelOpen    = true

local function parseKeywords(text)
    local list = {}
    for word in string.gmatch(text or "", "[^,;]+") do
        word = string.lower((string.gsub(word, "^%s*(.-)%s*$", "%1")))
        if word ~= "" then
            table.insert(list, word)
        end
    end
    keywords = list
end

local function matches(text)
    if #keywords == 0 or not text then
        return false
    end
    text = string.lower(text)
    for i = 1, #keywords do
        if string.find(text, keywords[i], 1, true) then
            return true
        end
    end
    return false
end

parseKeywords(CONFIG.Palavras)

------------------------------------------------------------
-- DETECCAO DOS PRESENTES
------------------------------------------------------------
-- objeto solto dentro de uma pasta cujo nome bate (ex: Workspace.Presentes.X)
local function inMatchingFolder(inst)
    local p = inst.Parent
    if not p or not p:IsA("Folder") then
        return false
    end
    while p and p ~= Workspace do
        if p:IsA("Folder") and matches(p.Name) then
            return true
        end
        p = p.Parent
    end
    return false
end

-- devolve o objeto que deve receber o ESP (ou nil)
local function resolveTarget(inst)
    if inst:IsA("ProximityPrompt") then
        if matches((inst.ObjectText or "") .. " " .. (inst.ActionText or "")) then
            local p = inst.Parent
            if p and p:IsA("Attachment") then
                p = p.Parent
            end
            if p and p:IsA("BasePart") then
                return p
            end
        end
        return nil
    end
    if inst:IsA("Model") or inst:IsA("BasePart") then
        if matches(inst.Name) or inMatchingFolder(inst) then
            return inst
        end
    end
    return nil
end

local function getSize(inst)
    if inst:IsA("BasePart") then
        local s = inst.Size
        return math.max(s.X, s.Y, s.Z)
    end
    if inst:IsA("Model") then
        local ok, s = pcall(function()
            return inst:GetExtentsSize()
        end)
        if ok and s then
            return math.max(s.X, s.Y, s.Z)
        end
    end
    return 0
end

local function getPart(inst)
    if inst:IsA("BasePart") then
        return inst
    end
    if inst:IsA("Model") then
        return inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart", true)
    end
    return nil
end

-- ignora jogadores / NPCs
local function isCharacterRelated(inst)
    local model = inst
    if not inst:IsA("Model") then
        model = inst:FindFirstAncestorOfClass("Model")
    end
    while model do
        if model:FindFirstChildOfClass("Humanoid") then
            return true
        end
        model = model:FindFirstAncestorOfClass("Model")
    end
    return false
end

------------------------------------------------------------
-- INTERFACE
------------------------------------------------------------
local gui = new("ScreenGui", {
    Name = "GrauSP_ESP",
    ResetOnSpawn = false,
    IgnoreGuiInset = true,
    DisplayOrder = 999,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, uiParent)

local espFolder = new("Folder", { Name = "GrauSP_ESP_Objetos" }, uiParent)

-- botao flutuante ESP
local fab = new("TextButton", {
    Name = "BotaoESP",
    Position = UDim2.new(0, 12, 0, 60),
    Size = UDim2.fromOffset(50, 50),
    BackgroundColor3 = COR_BOTAO,
    BorderSizePixel = 0,
    AutoButtonColor = false,
    Font = Enum.Font.GothamBold,
    Text = "ESP",
    TextColor3 = Color3.new(1, 1, 1),
    TextSize = 15,
}, gui)
new("UICorner", { CornerRadius = UDim.new(1, 0) }, fab)
new("UIStroke", {
    Color = COR_BORDA,
    Thickness = 1.5,
    ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
}, fab)

-- painel
local panel = new("Frame", {
    Name = "Painel",
    Position = UDim2.new(0, 72, 0, 60),
    Size = UDim2.fromOffset(236, 172),
    BackgroundColor3 = COR_FUNDO,
    BorderSizePixel = 0,
    Active = true,
}, gui)
new("UICorner", { CornerRadius = UDim.new(0, 12) }, panel)
new("UIStroke", { Color = COR_BORDA, Thickness = 1 }, panel)
local panelScale = new("UIScale", { Scale = 1 }, panel)

local header = new("Frame", {
    Name = "Topo",
    Size = UDim2.new(1, 0, 0, 50),
    BackgroundTransparency = 1,
    Active = true,
}, panel)

new("TextLabel", {
    Name = "Creditos",
    Position = UDim2.new(0, 12, 0, 6),
    Size = UDim2.new(1, -56, 0, 14),
    BackgroundTransparency = 1,
    Font = Enum.Font.Gotham,
    Text = "Creditos FACADA_ZX",
    TextColor3 = COR_MUTED,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
}, header)

new("TextLabel", {
    Name = "Titulo",
    Position = UDim2.new(0, 12, 0, 22),
    Size = UDim2.new(1, -56, 0, 22),
    BackgroundTransparency = 1,
    Font = Enum.Font.GothamBold,
    Text = "ESP Presentes",
    TextColor3 = Color3.fromRGB(240, 240, 248),
    TextSize = 16,
    TextXAlignment = Enum.TextXAlignment.Left,
}, header)

local minBtn = new("TextButton", {
    Name = "Minimizar",
    AnchorPoint = Vector2.new(1, 0),
    Position = UDim2.new(1, -10, 0, 12),
    Size = UDim2.fromOffset(28, 28),
    BackgroundColor3 = Color3.fromRGB(36, 36, 48),
    BorderSizePixel = 0,
    Font = Enum.Font.GothamBold,
    Text = "-",
    TextColor3 = Color3.fromRGB(220, 220, 235),
    TextSize = 18,
}, header)
new("UICorner", { CornerRadius = UDim.new(0, 8) }, minBtn)

new("Frame", {
    Position = UDim2.new(0, 12, 0, 50),
    Size = UDim2.new(1, -24, 0, 1),
    BackgroundColor3 = Color3.fromRGB(44, 44, 58),
    BorderSizePixel = 0,
}, panel)

-- linha do switch
new("TextLabel", {
    Position = UDim2.new(0, 12, 0, 62),
    Size = UDim2.new(1, -80, 0, 24),
    BackgroundTransparency = 1,
    Font = Enum.Font.GothamMedium,
    Text = "Ativar ESP",
    TextColor3 = Color3.fromRGB(230, 230, 240),
    TextSize = 14,
    TextXAlignment = Enum.TextXAlignment.Left,
}, panel)

local toggle = new("TextButton", {
    Name = "Switch",
    AnchorPoint = Vector2.new(1, 0),
    Position = UDim2.new(1, -12, 0, 62),
    Size = UDim2.fromOffset(46, 24),
    BackgroundColor3 = COR_OFF,
    BorderSizePixel = 0,
    AutoButtonColor = false,
    Text = "",
}, panel)
new("UICorner", { CornerRadius = UDim.new(1, 0) }, toggle)

local knob = new("Frame", {
    Position = UDim2.fromOffset(3, 3),
    Size = UDim2.fromOffset(18, 18),
    BackgroundColor3 = Color3.new(1, 1, 1),
    BorderSizePixel = 0,
}, toggle)
new("UICorner", { CornerRadius = UDim.new(1, 0) }, knob)

-- filtro de nomes
new("TextLabel", {
    Position = UDim2.new(0, 12, 0, 94),
    Size = UDim2.new(1, -24, 0, 14),
    BackgroundTransparency = 1,
    Font = Enum.Font.Gotham,
    Text = "Nomes a procurar (separe com ,)",
    TextColor3 = COR_MUTED,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
}, panel)

local filterBox = new("TextBox", {
    Name = "Filtro",
    Position = UDim2.new(0, 12, 0, 112),
    Size = UDim2.new(1, -24, 0, 26),
    BackgroundColor3 = Color3.fromRGB(32, 32, 42),
    BorderSizePixel = 0,
    Font = Enum.Font.Gotham,
    Text = CONFIG.Palavras,
    PlaceholderText = "presente, gift",
    PlaceholderColor3 = Color3.fromRGB(110, 110, 130),
    TextColor3 = Color3.fromRGB(235, 235, 245),
    TextSize = 13,
    TextXAlignment = Enum.TextXAlignment.Left,
    ClearTextOnFocus = false,
}, panel)
new("UICorner", { CornerRadius = UDim.new(0, 8) }, filterBox)
new("UIPadding", {
    PaddingLeft = UDim.new(0, 8),
    PaddingRight = UDim.new(0, 8),
}, filterBox)

local statusLabel = new("TextLabel", {
    Position = UDim2.new(0, 12, 0, 146),
    Size = UDim2.new(1, -24, 0, 16),
    BackgroundTransparency = 1,
    Font = Enum.Font.Gotham,
    Text = "Encontrados: 0",
    TextColor3 = COR_MUTED,
    TextSize = 12,
    TextXAlignment = Enum.TextXAlignment.Left,
}, panel)

------------------------------------------------------------
-- COMPORTAMENTO DA INTERFACE
------------------------------------------------------------
local function setPanel(open)
    panelOpen = open
    if open then
        panel.Visible = true
        panelScale.Scale = 0.9
        TweenService:Create(
            panelScale,
            TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
            { Scale = 1 }
        ):Play()
    else
        TweenService:Create(
            panelScale,
            TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
            { Scale = 0.9 }
        ):Play()
        task.delay(0.12, function()
            if not panelOpen then
                panel.Visible = false
            end
        end)
    end
end

local function refreshSwitch(on)
    local info = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
    TweenService:Create(knob, info, {
        Position = on and UDim2.fromOffset(25, 3) or UDim2.fromOffset(3, 3),
    }):Play()
    TweenService:Create(toggle, info, { BackgroundColor3 = on and COR_ON or COR_OFF }):Play()
    TweenService:Create(fab, info, { BackgroundColor3 = on and COR_ON or COR_BOTAO }):Play()
end

-- arrastar (mouse e toque). onTap roda se nao houve arrasto.
local function makeDraggable(handle, target, onTap)
    local dragging = false
    local moved = false
    local startPointer, startPos

    bind(handle.InputBegan, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            moved = false
            startPointer = input.Position
            startPos = target.Position
        end
    end)

    bind(UserInputService.InputChanged, function(input)
        if not dragging then
            return
        end
        if input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch then
            local delta = input.Position - startPointer
            if delta.Magnitude > 6 then
                moved = true
            end
            if moved then
                target.Position = UDim2.new(
                    startPos.X.Scale, startPos.X.Offset + delta.X,
                    startPos.Y.Scale, startPos.Y.Offset + delta.Y
                )
            end
        end
    end)

    bind(UserInputService.InputEnded, function(input)
        if not dragging then
            return
        end
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
            if not moved and onTap then
                onTap()
            end
        end
    end)
end

makeDraggable(fab, fab, function()
    setPanel(not panelOpen)
end)
makeDraggable(header, panel, nil)

------------------------------------------------------------
-- MOTOR DO ESP
------------------------------------------------------------
local function ensureVisuals(entry)
    local target = entry.Target

    if not (entry.Part and entry.Part:IsDescendantOf(Workspace)) then
        entry.Part = getPart(target)
    end
    local part = entry.Part
    if not part then
        return -- tenta de novo no proximo ciclo (streaming)
    end

    if not entry.Highlight then
        entry.Highlight = new("Highlight", {
            Name = "Realce",
            Adornee = target,
            FillColor = CONFIG.CorPreench,
            FillTransparency = 0.55,
            OutlineColor = CONFIG.CorContorno,
            OutlineTransparency = 0,
            DepthMode = Enum.HighlightDepthMode.AlwaysOnTop,
        }, espFolder)
    end

    if not entry.Billboard then
        local bb = new("BillboardGui", {
            Name = "Etiqueta",
            Adornee = part,
            AlwaysOnTop = true,
            Size = UDim2.fromOffset(150, 30),
            StudsOffset = Vector3.new(0, 2.5, 0),
            LightInfluence = 0,
            ResetOnSpawn = false,
        }, espFolder)
        entry.Label = new("TextLabel", {
            BackgroundTransparency = 1,
            Size = UDim2.fromScale(1, 1),
            Font = Enum.Font.GothamBold,
            Text = "Presente",
            TextColor3 = CONFIG.CorTexto,
            TextSize = 14,
            TextStrokeTransparency = 0.3,
        }, bb)
        entry.Billboard = bb
    elseif entry.Billboard.Adornee ~= part then
        entry.Billboard.Adornee = part
    end
end

local function removeTarget(target)
    local entry = tracked[target]
    if not entry then
        return
    end
    tracked[target] = nil
    trackedCount = trackedCount - 1
    if entry.Highlight then
        entry.Highlight:Destroy()
    end
    if entry.Billboard then
        entry.Billboard:Destroy()
    end
end

local function addTarget(target)
    if not espEnabled then
        return
    end
    if tracked[target] or not target:IsDescendantOf(Workspace) then
        return
    end
    if isCharacterRelated(target) then
        return
    end
    if getSize(target) > CONFIG.TamanhoMaximo then
        return
    end

    -- ja esta dentro de algo rastreado
    local p = target.Parent
    while p and p ~= Workspace do
        if tracked[p] then
            return
        end
        p = p.Parent
    end

    -- se for pai de algo rastreado, o pai passa a valer
    for other in pairs(tracked) do
        if target:IsAncestorOf(other) then
            removeTarget(other)
        end
    end

    local entry = { Target = target }
    tracked[target] = entry
    trackedCount = trackedCount + 1
    ensureVisuals(entry)
end

local function onAdded(inst)
    if not espEnabled then
        return
    end
    local target = resolveTarget(inst)
    if target then
        task.delay(0.3, addTarget, target)
    end
end

local function scanAll(token)
    local all = Workspace:GetDescendants()
    for i = 1, #all do
        if token ~= espToken then
            return
        end
        local target = resolveTarget(all[i])
        if target then
            addTarget(target)
        end
        if i % 2000 == 0 then
            task.wait()
        end
    end
end

local function getOrigin()
    local char = LocalPlayer.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if root and root:IsA("BasePart") then
        return root.Position
    end
    local cam = Workspace.CurrentCamera
    if cam then
        return cam.CFrame.Position
    end
    return nil
end

local function updateLoop(token)
    while espEnabled and token == espToken do
        local origin = getOrigin()
        local list = {}

        for target, entry in pairs(tracked) do
            if not target:IsDescendantOf(Workspace) then
                removeTarget(target)
            else
                ensureVisuals(entry)
                if entry.Part and entry.Label and origin then
                    local dist = (entry.Part.Position - origin).Magnitude
                    entry.Label.Text = "Presente [" .. math.floor(dist + 0.5) .. "m]"
                    table.insert(list, { entry = entry, dist = dist })
                end
            end
        end

        -- so os mais proximos ganham contorno (limite de highlights do Roblox)
        table.sort(list, function(a, b)
            return a.dist < b.dist
        end)
        for i = 1, #list do
            local hl = list[i].entry.Highlight
            if hl then
                hl.Enabled = i <= CONFIG.MaxHighlights
            end
        end

        statusLabel.Text = "Encontrados: " .. trackedCount
        task.wait(CONFIG.Intervalo)
    end
end

local function stopESP()
    espToken = espToken + 1
    for i = 1, #espConns do
        espConns[i]:Disconnect()
    end
    espConns = {}
    for target in pairs(tracked) do
        removeTarget(target)
    end
    espFolder:ClearAllChildren()
    trackedCount = 0
    statusLabel.Text = "Encontrados: 0"
end

local function startESP()
    espToken = espToken + 1
    local token = espToken

    espConns[#espConns + 1] = Workspace.DescendantAdded:Connect(onAdded)
    espConns[#espConns + 1] = Workspace.DescendantRemoving:Connect(function(inst)
        if tracked[inst] then
            removeTarget(inst)
        end
    end)

    task.spawn(scanAll, token)
    task.spawn(updateLoop, token)
end

local function setESP(on)
    if espEnabled == on then
        return
    end
    espEnabled = on
    refreshSwitch(on)
    if on then
        startESP()
    else
        stopESP()
    end
end

------------------------------------------------------------
-- EVENTOS
------------------------------------------------------------
bind(toggle.Activated, function()
    setESP(not espEnabled)
end)

bind(minBtn.Activated, function()
    setPanel(false)
end)

bind(filterBox.FocusLost, function()
    parseKeywords(filterBox.Text)
    if espEnabled then
        stopESP()
        startESP()
    end
end)

------------------------------------------------------------
-- DESCARREGAR (re-executar o script ja faz isso sozinho)
------------------------------------------------------------
env.GrauSP_ESP_Unload = function()
    espEnabled = false
    pcall(stopESP)
    f
