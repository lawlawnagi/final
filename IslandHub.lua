-- Clean up any existing instance if re-executed
if _G.IslandHubDestroy then
    pcall(_G.IslandHubDestroy)
end

local player = game.Players.LocalPlayer
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local VIM = game:GetService("VirtualInputManager")
local GuiService = game:GetService("GuiService")
local HttpService = game:GetService("HttpService")

local Alive = true
local Conns = {}
local hasTarget = false
local islandCycleIndex = 1
local lastIslandHop = 0
local lastAlertedBoss = ""
local lastAlertTime = 0

local State = {
    FarmEnabled = false,
    TargetNames = {"ALL"},
    BossPriorityEnabled = false,
    PriorityBosses = {},
    OffsetX = 0,
    OffsetY = 0,
    OffsetZ = 4,
    ToolName = "",
    BringMobs = true,
    AutoSkill = false,
    SkillKeys = "ZXCV",
    SkillDelay = 0.2,
    AutoReplay = false,
    FlyEnabled = false,
    FlySpeed = 50,
    WalkSpeedEnabled = false,
    WalkSpeed = 16,
    InfJump = false
}

local Rayfield = loadstring(game:HttpGet("https://sirius.menu" .. "/rayfield"))()

-- Fly & Movement Cleanup Helpers
local flyBV, flyBG
local function stopFly()
    State.FlyEnabled = false
    if flyBV then pcall(function() flyBV:Destroy() end) flyBV = nil end
    if flyBG then pcall(function() flyBG:Destroy() end) flyBG = nil end
    local char = player.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if hum then hum.PlatformStand = false end
end

_G.IslandHubDestroy = function()
    Alive = false
    State.FarmEnabled = false
    State.AutoSkill = false
    State.AutoReplay = false
    State.WalkSpeedEnabled = false
    State.InfJump = false
    stopFly()

    local char = player.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if hum then hum.WalkSpeed = 16 end

    for _, c in ipairs(Conns) do
        pcall(function() c:Disconnect() end)
    end
    table.clear(Conns)
    if Rayfield then
        pcall(function() Rayfield:Destroy() end)
    end
    _G.IslandHubDestroy = nil
end

-- ==========================================
-- SAVE / LOAD PROFILE SYSTEM (JSON FILE)
-- ==========================================
local PROFILE_FILE = "IslandHub_Profiles.json"
local SavedProfiles = {}

local function loadProfilesFromDisk()
    if isfile and readfile and isfile(PROFILE_FILE) then
        local ok, data = pcall(function()
            return HttpService:JSONDecode(readfile(PROFILE_FILE))
        end)
        if ok and type(data) == "table" then
            SavedProfiles = data
        end
    end
end

local function saveProfilesToDisk()
    if writefile then
        pcall(function()
            writefile(PROFILE_FILE, HttpService:JSONEncode(SavedProfiles))
        end)
    end
end

local function getProfileNames()
    local names = {}
    for k, _ in pairs(SavedProfiles) do
        table.insert(names, k)
    end
    table.sort(names)
    if #names == 0 then
        table.insert(names, "None Saved")
    end
    return names
end

loadProfilesFromDisk()

-- ==========================================
-- WORLD & TARGET SCANNERS
-- ==========================================
local function getTargetList()
    local list = {"ALL"}
    local seen = {["ALL"] = true}
    for _, folderName in ipairs({"Mobs", "Island"}) do
        local folder = workspace:FindFirstChild(folderName)
        if folder then
            for _, item in ipairs(folder:GetChildren()) do
                if not seen[item.Name] then
                    seen[item.Name] = true
                    table.insert(list, item.Name)
                end
                if folderName == "Mobs" then
                    for _, npc in ipairs(item:GetChildren()) do
                        if not seen[npc.Name] then
                            seen[npc.Name] = true
                            table.insert(list, npc.Name)
                        end
                    end
                end
            end
        end
    end
    return list
end

local function getBossList()
    local list = {}
    local seen = {}
    local mobsFolder = workspace:FindFirstChild("Mobs")
    if mobsFolder then
        for _, island in ipairs(mobsFolder:GetChildren()) do
            for _, npc in ipairs(island:GetChildren()) do
                if not seen[npc.Name] then
                    seen[npc.Name] = true
                    table.insert(list, npc.Name)
                end
            end
        end
    end
    table.sort(list)
    if #list == 0 then table.insert(list, "None Found") end
    return list
end

local function getToolList()
    local list = {"Auto (Slot 1)"}
    local seen = {["Auto (Slot 1)"] = true}
    local function scan(container)
        if not container then return end
        for _, item in ipairs(container:GetChildren()) do
            if item:IsA("Tool") and not seen[item.Name] then
                seen[item.Name] = true
                table.insert(list, item.Name)
            end
        end
    end
    scan(player.Character)
    scan(player:FindFirstChild("Backpack"))
    return list
end

local TeleportMap = {}
local function getTeleportList()
    table.clear(TeleportMap)
    local list = {}

    local islandFolder = workspace:FindFirstChild("Island")
    if islandFolder then
        for _, isl in ipairs(islandFolder:GetChildren()) do
            local label = "[Island] " .. isl.Name
            TeleportMap[label] = isl
            table.insert(list, label)
        end
    end

    local npcFolder = workspace:FindFirstChild("NPC")
    if npcFolder then
        for _, npc in ipairs(npcFolder:GetChildren()) do
            local label = "[NPC] " .. npc.Name
            TeleportMap[label] = npc
            table.insert(list, label)
        end
    end

    if #list == 0 then table.insert(list, "No Locations Found") end
    return list
end

local function getObjectCFrame(obj, yBoost)
    if not obj then return nil end
    yBoost = yBoost or 5
    local hrp = obj:FindFirstChild("HumanoidRootPart")
    if hrp then return hrp.CFrame + Vector3.new(0, yBoost, 0) end
    local part = obj:IsA("BasePart") and obj or obj:FindFirstChildWhichIsA("BasePart", true)
    if part then return part.CFrame + Vector3.new(0, yBoost, 0) end
    if obj:IsA("Model") then return obj:GetPivot() + Vector3.new(0, yBoost, 0) end
    return nil
end

local function getIslandCFrame(islandName)
    local islandFolder = workspace:FindFirstChild("Island")
    if islandFolder then
        local isl = islandFolder:FindFirstChild(islandName)
        if not isl then
            for _, v in ipairs(islandFolder:GetChildren()) do
                if string.find(string.lower(v.Name), string.lower(islandName), 1, true) then
                    isl = v
                    break
                end
            end
        end
        local cf = getObjectCFrame(isl, 15)
        if cf then return cf end
    end

    local mobsFolder = workspace:FindFirstChild("Mobs")
    local mIsl = mobsFolder and mobsFolder:FindFirstChild(islandName)
    return getObjectCFrame(mIsl, 15)
end

-- Anti-AFK
table.insert(Conns, player.Idled:Connect(function()
    if Alive and (State.FarmEnabled or State.AutoReplay) then
        VIM:SendKeyEvent(true, Enum.KeyCode.Space, false, game)
        task.wait(0.05)
        VIM:SendKeyEvent(false, Enum.KeyCode.Space, false, game)
    end
end))

-- Infinite Jump Listener
table.insert(Conns, UIS.JumpRequest:Connect(function()
    if Alive and State.InfJump then
        local char = player.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if hum then
            hum:ChangeState(Enum.HumanoidStateType.Jumping)
        end
    end
end))

-- ==========================================
-- FLY & MOVEMENT LOOP
-- ==========================================
table.insert(Conns, RunService.RenderStepped:Connect(function()
    if not Alive then return end
    local char = player.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    local hum = char and char:FindFirstChildOfClass("Humanoid")

    if hum and State.WalkSpeedEnabled then
        hum.WalkSpeed = State.WalkSpeed
    end

    if State.FlyEnabled and root and hum then
        if not flyBV or flyBV.Parent ~= root then
            if flyBV then pcall(function() flyBV:Destroy() end) end
            flyBV = Instance.new("BodyVelocity")
            flyBV.MaxForce = Vector3.new(9e9, 9e9, 9e9)
            flyBV.Velocity = Vector3.zero
            flyBV.Parent = root
        end
        if not flyBG or flyBG.Parent ~= root then
            if flyBG then pcall(function() flyBG:Destroy() end) end
            flyBG = Instance.new("BodyGyro")
            flyBG.MaxTorque = Vector3.new(9e9, 9e9, 9e9)
            flyBG.P = 9e4
            flyBG.CFrame = root.CFrame
            flyBG.Parent = root
        end

        hum.PlatformStand = true
        local cam = workspace.CurrentCamera
        local moveDir = Vector3.zero

        if not UIS:GetFocusedTextBox() then
            if UIS:IsKeyDown(Enum.KeyCode.W) then moveDir += cam.CFrame.LookVector end
            if UIS:IsKeyDown(Enum.KeyCode.S) then moveDir -= cam.CFrame.LookVector end
            if UIS:IsKeyDown(Enum.KeyCode.A) then moveDir -= cam.CFrame.RightVector end
            if UIS:IsKeyDown(Enum.KeyCode.D) then moveDir += cam.CFrame.RightVector end
            if UIS:IsKeyDown(Enum.KeyCode.Space) then moveDir += Vector3.new(0, 1, 0) end
            if UIS:IsKeyDown(Enum.KeyCode.LeftControl) or UIS:IsKeyDown(Enum.KeyCode.LeftShift) then
                moveDir -= Vector3.new(0, 1, 0)
            end
        end

        if moveDir.Magnitude > 0 then
            flyBV.Velocity = moveDir.Unit * State.FlySpeed
        else
            flyBV.Velocity = Vector3.zero
        end
        flyBG.CFrame = cam.CFrame
    else
        if flyBV or flyBG then
            stopFly()
        end
    end
end))

-- ==========================================
-- FARM, BOSS PRIORITY, & CLUMP LOOP
-- ==========================================
local function matchesAnyTarget(nameLower, targets, exactOnly)
    for _, rawTarget in ipairs(targets) do
        local tLower = string.lower(rawTarget)
        if tLower == "all" or tLower == "" then
            return true
        end
        if exactOnly then
            if nameLower == tLower then return true end
        else
            if string.find(nameLower, tLower, 1, true) then return true end
        end
    end
    return false
end

task.spawn(function()
    local function getGroup(mobsFolder, targets, exactOnly)
        for _, island in ipairs(mobsFolder:GetChildren()) do
            local iLower = string.lower(island.Name)
            local iMatch = matchesAnyTarget(iLower, targets, exactOnly)
            local group = {}

            for _, npc in ipairs(island:GetChildren()) do
                local nLower = string.lower(npc.Name)
                local nMatch = iMatch or matchesAnyTarget(nLower, targets, exactOnly)
                if nMatch then
                    local r = npc:FindFirstChild("HumanoidRootPart")
                    local h = npc:FindFirstChildOfClass("Humanoid")
                    if r and h and h.Health > 0 then
                        table.insert(group, {model = npc, root = r})
                    end
                end
            end

            if #group > 0 then
                return group
            end
        end
        return nil
    end

    while Alive do
        if State.FarmEnabled then
            local char = player.Character
            local myRoot = char and char:FindFirstChild("HumanoidRootPart")
            local myHum = char and char:FindFirstChildOfClass("Humanoid")
            local mobsFolder = workspace:FindFirstChild("Mobs")
            local found = false

            if myRoot and myHum and myHum.Health > 0 and mobsFolder then
                local group = nil
                local usingBossPriority = false

                -- 1. Check Priority Bosses first if enabled
                if State.BossPriorityEnabled and #State.PriorityBosses > 0 then
                    group = getGroup(mobsFolder, State.PriorityBosses, true)
                        or getGroup(mobsFolder, State.PriorityBosses, false)
                    if group and #group > 0 then
                        usingBossPriority = true
                        local bossName = group[1].model.Name
                        if bossName ~= lastAlertedBoss or (tick() - lastAlertTime > 15) then
                            lastAlertedBoss = bossName
                            lastAlertTime = tick()
                            Rayfield:Notify({
                                Title = "Priority Boss Detected!",
                                Content = "Engaging: " .. bossName,
                                Duration = 4
                            })
                        end
                    end
                end

                -- 2. Otherwise use normal selected targets
                local activeTargets = (#State.TargetNames > 0) and State.TargetNames or {"ALL"}
                if not group then
                    group = getGroup(mobsFolder, activeTargets, true) or getGroup(mobsFolder, activeTargets, false)
                end

                if group and #group > 0 then
                    local pRoot = group[1].root
                    local offset = CFrame.new(State.OffsetX, State.OffsetY, State.OffsetZ)
                    myRoot.CFrame = CFrame.lookAt((pRoot.CFrame * offset).Position, pRoot.Position)
                    found = true

                    if State.BringMobs and #group > 1 then
                        for i = 2, #group do
                            for _, part in ipairs(group[i].model:GetDescendants()) do
                                if part:IsA("BasePart") then part.CanCollide = false end
                            end
                            group[i].root.AssemblyLinearVelocity = Vector3.zero
                            group[i].root.CFrame = pRoot.CFrame
                        end
                    end
                elseif tick() - lastIslandHop >= 1.2 then
                    -- Hop between islands holding Priority Bosses (if enabled) or active targets
                    lastIslandHop = tick()
                    local hopTargets = (State.BossPriorityEnabled and #State.PriorityBosses > 0) and State.PriorityBosses or activeTargets
                    local candidates = {}

                    for _, island in ipairs(mobsFolder:GetChildren()) do
                        local iLower = string.lower(island.Name)
                        if matchesAnyTarget(iLower, hopTargets, false) then
                            table.insert(candidates, island.Name)
                        else
                            for _, npc in ipairs(island:GetChildren()) do
                                if matchesAnyTarget(string.lower(npc.Name), hopTargets, false) then
                                    table.insert(candidates, island.Name)
                                    break
                                end
                            end
                        end
                    end

                    if #candidates > 0 then
                        if islandCycleIndex > #candidates then islandCycleIndex = 1 end
                        local chosenIsland = candidates[islandCycleIndex]
                        islandCycleIndex += 1

                        local islCF = getIslandCFrame(chosenIsland)
                        if islCF then
                            myRoot.CFrame = islCF
                        end
                    end
                end
            end
            hasTarget = found
        else
            hasTarget = false
        end
        RunService.Heartbeat:Wait()
    end
end)

-- Tool Equip & Activate Loop
task.spawn(function()
    while Alive do
        if State.FarmEnabled and hasTarget then
            local char = player.Character
            local myHum = char and char:FindFirstChildOfClass("Humanoid")
            local backpack = player:FindFirstChild("Backpack")
            if char and myHum and myHum.Health > 0 then
                local tool = char:FindFirstChildOfClass("Tool")
                if State.ToolName ~= "" then
                    local dLower = string.lower(State.ToolName)
                    if not tool or not string.find(string.lower(tool.Name), dLower, 1, true) then
                        tool = nil
                        if backpack then
                            for _, item in ipairs(backpack:GetChildren()) do
                                if item:IsA("Tool") and string.find(string.lower(item.Name), dLower, 1, true) then
                                    myHum:EquipTool(item)
                                    tool = item
                                    break
                                end
                            end
                        end
                    end
                elseif not tool and backpack then
                    tool = backpack:FindFirstChildOfClass("Tool")
                    if tool then myHum:EquipTool(tool) end
                end
                if tool then tool:Activate() end
            end
        end
        task.wait(0.1)
    end
end)

-- AutoSkill Loop
task.spawn(function()
    while Alive do
        if State.AutoSkill and not UIS:GetFocusedTextBox() then
            local char = player.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            if char and hum and hum.Health > 0 then
                for letter in string.gmatch(State.SkillKeys, "[A-Z]") do
                    if not Alive or not State.AutoSkill then break end
                    local kc = Enum.KeyCode[letter]
                    if kc then
                        VIM:SendKeyEvent(true, kc, false, game)
                        task.wait(0.05)
                        VIM:SendKeyEvent(false, kc, false, game)
                        task.wait(State.SkillDelay)
                    end
                end
            end
        end
        task.wait(0.15)
    end
end)

-- AutoReplay Loop
task.spawn(function()
    while Alive do
        if State.AutoReplay and not UIS:GetFocusedTextBox() then
            local pgui = player:FindFirstChild("PlayerGui")
            if pgui then
                for _, obj in ipairs(pgui:GetDescendants()) do
                    if not Alive then break end
                    if (obj:IsA("TextButton") or obj:IsA("TextLabel")) and obj.Text == "Replay" and obj.Visible then
                        local btn = obj:IsA("GuiButton") and obj or obj:FindFirstAncestorWhichIsA("GuiButton") or obj
                        if btn:IsA("GuiButton") and firesignal then
                            pcall(firesignal, btn.MouseButton1Click)
                        end
                        if btn.AbsoluteSize.X > 0 then
                            local inset = GuiService:GetGuiInset()
                            local cx = btn.AbsolutePosition.X + (btn.AbsoluteSize.X / 2)
                            local cy = btn.AbsolutePosition.Y + (btn.AbsoluteSize.Y / 2) + inset.Y
                            VIM:SendMouseButtonEvent(cx, cy, 0, true, game, 1)
                            task.wait(0.05)
                            VIM:SendMouseButtonEvent(cx, cy, 0, false, game, 1)
                        end
                        task.wait(2.5)
                        break
                    end
                end
            end
        end
        task.wait(0.8)
    end
end)

-- ==========================================
-- RAYFIELD UI WINDOW & TABS
-- ==========================================
local Window = Rayfield:CreateWindow({
    Name = "IslandFarm Hub",
    LoadingTitle = "Loading IslandFarm...",
    LoadingSubtitle = "Final Edition",
    ToggleUIKeybind = "K",
    ConfigurationSaving = { Enabled = false },
    KeySystem = false
})

-- TAB 1: AUTO FARM
local FarmTab = Window:CreateTab("Auto Farm", 4483362458)

local TargetDropdown = FarmTab:CreateDropdown({
    Name = "Select Mobs / Islands (Multi-Select)",
    Options = getTargetList(),
    CurrentOption = {"ALL"},
    MultipleOptions = true,
    Callback = function(Options)
        if not Options or #Options == 0 then
            State.TargetNames = {"ALL"}
        else
            if #Options > 1 then
                local filtered = {}
                for _, opt in ipairs(Options) do
                    if opt ~= "ALL" then table.insert(filtered, opt) end
                end
                State.TargetNames = (#filtered > 0) and filtered or {"ALL"}
            else
                State.TargetNames = Options
            end
        end
    end,
})

local ToolDropdown = FarmTab:CreateDropdown({
    Name = "Select Weapon / Tool",
    Options = getToolList(),
    CurrentOption = {"Auto (Slot 1)"},
    MultipleOptions = false,
    Callback = function(Options)
        local chosen = Options[1] or "Auto (Slot 1)"
        State.ToolName = (chosen == "Auto (Slot 1)") and "" or chosen
    end,
})

FarmTab:CreateButton({
    Name = "Refresh Lists (Mobs, Bosses, Tools, TPs)",
    Callback = function()
        TargetDropdown:Refresh(getTargetList())
        ToolDropdown:Refresh(getToolList())
        Rayfield:Notify({Title = "Refreshed", Content = "All target and tool lists updated!", Duration = 2})
    end,
})

local FarmToggle = FarmTab:CreateToggle({
    Name = "Enable Auto Farm",
    CurrentValue = false,
    Callback = function(Val) State.FarmEnabled = Val end,
})

local BringToggle = FarmTab:CreateToggle({
    Name = "Bring / Clump Mobs",
    CurrentValue = true,
    Callback = function(Val) State.BringMobs = Val end,
})

-- TAB 2: BOSS PRIORITY & ALERTS
local BossTab = Window:CreateTab("Bosses", 4483362458)

local BossDropdown = BossTab:CreateDropdown({
    Name = "Select Priority Bosses (Multi-Select)",
    Options = getBossList(),
    CurrentOption = {},
    MultipleOptions = true,
    Callback = function(Options)
        local filtered = {}
        for _, opt in ipairs(Options or {}) do
            if opt ~= "None Found" then table.insert(filtered, opt) end
        end
        State.PriorityBosses = filtered
    end,
})

BossTab:CreateButton({
    Name = "Refresh Boss List",
    Callback = function()
        BossDropdown:Refresh(getBossList())
        Rayfield:Notify({Title = "Bosses Updated", Content = "Refreshed available bosses!", Duration = 2})
    end,
})

local BossPriorityToggle = BossTab:CreateToggle({
    Name = "Boss Priority & Spawn Alerts",
    CurrentValue = false,
    Callback = function(Val)
        State.BossPriorityEnabled = Val
        lastAlertedBoss = ""
    end,
})

-- TAB 3: POSITION OFFSET
local PosTab = Window:CreateTab("Position", 4483362458)

local SliderX = PosTab:CreateSlider({
    Name = "X Offset", Range = {-20, 20}, Increment = 1, CurrentValue = 0,
    Callback = function(Val) State.OffsetX = Val end,
})

local SliderY = PosTab:CreateSlider({
    Name = "Y Offset (Height)", Range = {-20, 20}, Increment = 1, CurrentValue = 0,
    Callback = function(Val) State.OffsetY = Val end,
})

local SliderZ = PosTab:CreateSlider({
    Name = "Z Offset (Distance Behind)", Range = {-20, 20}, Increment = 1, CurrentValue = 4,
    Callback = function(Val) State.OffsetZ = Val end,
})

-- TAB 4: TELEPORT & MOVEMENT (FLY 50 + KEYBIND)
local MoveTab = Window:CreateTab("Move & TP", 4483362458)

local selectedTP = nil
local TPDropdown = MoveTab:CreateDropdown({
    Name = "Select Island or NPC",
    Options = getTeleportList(),
    CurrentOption = {},
    MultipleOptions = false,
    Callback = function(Options)
        selectedTP = Options and Options[1]
    end,
})

MoveTab:CreateButton({
    Name = "Teleport to Selected Location",
    Callback = function()
        if selectedTP and TeleportMap[selectedTP] then
            local char = player.Character
            local root = char and char:FindFirstChild("HumanoidRootPart")
            local cf = getObjectCFrame(TeleportMap[selectedTP], 5)
            if root and cf then
                root.CFrame = cf
                Rayfield:Notify({Title = "Teleported", Content = "Warped to " .. selectedTP, Duration = 2})
            end
        else
            Rayfield:Notify({Title = "Select Location", Content = "Pick an Island or NPC first!", Duration = 2})
        end
    end,
})

MoveTab:CreateButton({
    Name = "Refresh Teleport List",
    Callback = function()
        TPDropdown:Refresh(getTeleportList())
    end,
})

local FlyToggle = MoveTab:CreateToggle({
    Name = "Fly (Speed 50 Default)",
    CurrentValue = false,
    Callback = function(Val)
        State.FlyEnabled = Val
        if not Val then stopFly() end
    end,
})

MoveTab:CreateKeybind({
    Name = "Fly Toggle Keybind",
    CurrentKeybind = "V",
    HoldToInteract = false,
    Callback = function()
        local nextState = not State.FlyEnabled
        State.FlyEnabled = nextState
        if not nextState then stopFly() end
        pcall(function() FlyToggle:Set(nextState) end)
    end,
})

MoveTab:CreateSlider({
    Name = "Fly Speed", Range = {10, 250}, Increment = 5, CurrentValue = 50,
    Callback = function(Val) State.FlySpeed = Val end,
})

MoveTab:CreateToggle({
    Name = "Custom WalkSpeed",
    CurrentValue = false,
    Callback = function(Val)
        State.WalkSpeedEnabled = Val
        if not Val then
            local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
            if hum then hum.WalkSpeed = 16 end
        end
    end,
})

MoveTab:CreateSlider({
    Name = "WalkSpeed Value", Range = {16, 150}, Increment = 2, CurrentValue = 16,
    Callback = function(Val) State.WalkSpeed = Val end,
})

MoveTab:CreateToggle({
    Name = "Infinite Jump",
    CurrentValue = false,
    Callback = function(Val) State.InfJump = Val end,
})

-- TAB 5: SKILLS & RAIDS
local ExtraTab = Window:CreateTab("Skills & Raids", 4483362458)

ExtraTab:CreateDropdown({
    Name = "Select Skill Keys to Spam",
    Options = {"Z", "X", "C", "V", "B", "F", "E", "Q", "R"},
    CurrentOption = {"Z", "X", "C", "V"},
    MultipleOptions = true,
    Callback = function(Options)
        if Options and #Options > 0 then
            State.SkillKeys = table.concat(Options, "")
        else
            State.SkillKeys = ""
        end
    end,
})

ExtraTab:CreateToggle({
    Name = "Auto Skill Spam",
    CurrentValue = false,
    Callback = function(Val) State.AutoSkill = Val end,
})

ExtraTab:CreateToggle({
    Name = "Auto Replay (Raids)",
    CurrentValue = false,
    Callback = function(Val) State.AutoReplay = Val end,
})

-- TAB 6: SAVED PROFILES
local ProfileTab = Window:CreateTab("Profiles", 4483362458)

local newProfileName = ""
local selectedProfile = nil

ProfileTab:CreateInput({
    Name = "New Profile Name",
    PlaceholderText = "e.g. Boss Rotation / Ore Mining",
    RemoveTextAfterFocusLost = false,
    Callback = function(Text)
        newProfileName = Text
    end,
})

local ProfileDropdown = ProfileTab:CreateDropdown({
    Name = "Saved Farming Profiles",
    Options = getProfileNames(),
    CurrentOption = {},
    MultipleOptions = false,
    Callback = function(Options)
        selectedProfile = Options and Options[1]
    end,
})

ProfileTab:CreateButton({
    Name = "Save Current Setup as Profile",
    Callback = function()
        local name = string.match(newProfileName or "", "^%s*(.-)%s*$")
        if name == "" then
            Rayfield:Notify({Title = "Enter a Name", Content = "Type a profile name before saving!", Duration = 2})
            return
        end

        SavedProfiles[name] = {
            TargetNames = State.TargetNames,
            PriorityBosses = State.PriorityBosses,
            BossPriorityEnabled = State.BossPriorityEnabled,
            ToolName = State.ToolName,
            OffsetX = State.OffsetX,
            OffsetY = State.OffsetY,
            OffsetZ = State.OffsetZ,
            BringMobs = State.BringMobs
        }
        saveProfilesToDisk()
        ProfileDropdown:Refresh(getProfileNames())
        Rayfield:Notify({Title = "Profile Saved", Content = "Saved '" .. name .. "'!", Duration = 2})
    end,
})

ProfileTab:CreateButton({
    Name = "Load Selected Profile",
    Callback = function()
        if not selectedProfile or not SavedProfiles[selectedProfile] then
            Rayfield:Notify({Title = "No Profile Selected", Content = "Pick a saved profile from the dropdown first!", Duration = 2})
            return
        end

        local p = SavedProfiles[selectedProfile]
        State.TargetNames = p.TargetNames or {"ALL"}
        State.PriorityBosses = p.PriorityBosses or {}
        State.BossPriorityEnabled = p.BossPriorityEnabled or false
        State.ToolName = p.ToolName or ""
        State.OffsetX = p.OffsetX or 0
        State.OffsetY = p.OffsetY or 0
        State.OffsetZ = p.OffsetZ or 4
        State.BringMobs = (p.BringMobs ~= nil) and p.BringMobs or true

        -- Sync UI controls to match loaded profile
        pcall(function() TargetDropdown:Set(State.TargetNames) end)
        pcall(function() BossDropdown:Set(State.PriorityBosses) end)
        pcall(function() BossPriorityToggle:Set(State.BossPriorityEnabled) end)
        pcall(function() ToolDropdown:Set({State.ToolName == "" and "Auto (Slot 1)" or State.ToolName}) end)
        pcall(function() SliderX:Set(State.OffsetX) end)
        pcall(function() SliderY:Set(State.OffsetY) end)
        pcall(function() SliderZ:Set(State.OffsetZ) end)
        pcall(function() BringToggle:Set(State.BringMobs) end)

        Rayfield:Notify({Title = "Profile Loaded", Content = "Loaded '" .. selectedProfile .. "'!", Duration = 2})
    end,
})

ProfileTab:CreateButton({
    Name = "Delete Selected Profile",
    Callback = function()
        if selectedProfile and SavedProfiles[selectedProfile] then
            SavedProfiles[selectedProfile] = nil
            saveProfilesToDisk()
            ProfileDropdown:Refresh(getProfileNames())
            Rayfield:Notify({Title = "Deleted", Content = "Removed '" .. selectedProfile .. "'", Duration = 2})
        end
    end,
})

-- TAB 7: SETTINGS
local SettingsTab = Window:CreateTab("Settings", 4483362458)

SettingsTab:CreateButton({
    Name = "Destroy UI & Stop All Scripts",
    Callback = function()
        if _G.IslandHubDestroy then _G.IslandHubDestroy() end
    end,
})
