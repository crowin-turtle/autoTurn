-- auto-turn (WoW Vanilla 1.12)
-- Automates turning in repeatable quests for multiple NPCs

local ADDON_NAME = "autoTurn"

-- Per-character saved vars
AutoTurnDB = AutoTurnDB or {}

local DEFAULTS = {
  enabled = true,
  pickFirstReward = true,
  minimap = {
    hide = false,
  },
  enabledQuests = {
    -- Witch Doctor Mau'ari E'ko quests
    ["Frostmaul E'ko"] = false,
    ["Wildkin E'ko"] = false,
    ["Ice Thistle E'ko"] = false,
    ["Chillwind E'ko"] = false,
    ["Shardtooth E'ko"] = false,
    ["Winterfall E'ko"] = true,
    ["Frostsaber E'ko"] = false,
    -- Bloodmage Drazial quests (only one should be selected at a time)
    ["The Decisive Striker"] = false,
    ["Spirit of the Boar"] = false,
    ["Rage of Ages"] = true,
  },
}

-- NPC Configuration
local NPC_CONFIGS = {
  ["Witch Doctor Mau'ari"] = {
    quests = {
      "Winterfall E'ko",
      "Chillwind E'ko",
      "Frostmaul E'ko",
      "Shardtooth E'ko",
      "Ice Thistle E'ko",
      "Frostsaber E'ko",
      "Wildkin E'ko",
    },
    acceptAvailableQuests = false, -- Don't accept, quests are already in log
    exclusiveSelection = false, -- Can have multiple quests enabled
  },
  ["Bloodmage Drazial"] = {
    quests = {
      "The Decisive Striker",
      "Spirit of the Boar",
      "Rage of Ages",
    },
    acceptAvailableQuests = true, -- Must accept quest first, then turn in
    exclusiveSelection = true, -- Only one quest can be selected at a time
  },
}

-- All known quest titles
local ALL_QUEST_TITLES = {
  "Winterfall E'ko",
  "Chillwind E'ko",
  "Frostmaul E'ko",
  "Shardtooth E'ko",
  "Ice Thistle E'ko",
  "Frostsaber E'ko",
  "Wildkin E'ko",
  "The Decisive Striker",
  "Spirit of the Boar",
  "Rage of Ages",
}

local function NormalizeName(s)
  if not s then return nil end
  return s
end

local function IsKnownQuestTitle(title)
  if not title then return false end
  for _, questTitle in ipairs(ALL_QUEST_TITLES) do
    if title == questTitle then return true end
  end
  return false
end

local function GetCurrentNPCName()
  local targetName = UnitName("target")
  if not targetName or targetName == "" then return nil end
  return NormalizeName(targetName)
end

local function GetNPCQuestList(npcName)
  if not npcName then return nil end
  local config = NPC_CONFIGS[npcName]
  if not config then return nil end
  return config.quests
end

local function ShouldAcceptAvailableQuests(npcName)
  if not npcName then return false end
  local config = NPC_CONFIGS[npcName]
  if not config then return false end
  return config.acceptAvailableQuests == true
end

local function IsExclusiveSelection(npcName)
  if not npcName then return false end
  local config = NPC_CONFIGS[npcName]
  if not config then return false end
  return config.exclusiveSelection == true
end

-- Track state
local lastTriedIndex = 0
local questDetailElapsed = 0
local isWaitingForQuestAccept = false
local questDetailCount = 0
local uncompletableActiveQuests = {}
local shouldReopenGossip = false
local reopenTimer = 0

local function Print(msg)
  local line = "|cff66ccffauto-turn|r: " .. msg
  if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
    DEFAULT_CHAT_FRAME:AddMessage(line)
  elseif ChatFrame1 and ChatFrame1.AddMessage then
    ChatFrame1:AddMessage(line)
  elseif UIErrorsFrame and UIErrorsFrame.AddMessage then
    UIErrorsFrame:AddMessage(line, 1.0, 1.0, 1.0, 1)
  end
end


local function TLen(t)
  if not t then return 0 end
  if table and table.getn then
    return table.getn(t)
  end
  local n = 0
  for k, _ in pairs(t) do
    if type(k) == "number" and k > n then
      n = k
    end
  end
  return n
end

local function ApplyDefaults()
  if not AutoTurnDB then AutoTurnDB = {} end
  for k, v in pairs(DEFAULTS) do
    if AutoTurnDB[k] == nil then 
      if type(v) == "table" then
        AutoTurnDB[k] = {}
        for kk, vv in pairs(v) do
          AutoTurnDB[k][kk] = vv
        end
      else
        AutoTurnDB[k] = v
      end
    end
  end
  -- Migrate old enabledEkos to enabledQuests
  if AutoTurnDB.enabledEkos and not AutoTurnDB.enabledQuests then
    AutoTurnDB.enabledQuests = AutoTurnDB.enabledEkos
    AutoTurnDB.enabledEkos = nil
  end
  if not AutoTurnDB.enabledQuests then
    AutoTurnDB.enabledQuests = {}
  end
  -- Initialize minimap settings
  if not AutoTurnDB.minimap then
    AutoTurnDB.minimap = {}
  end
  if AutoTurnDB.minimap.hide == nil then
    AutoTurnDB.minimap.hide = false
  end
  -- Migrate old minimapAngle if it exists (no longer needed with LibDBIcon)
  if AutoTurnDB.minimapAngle then
    AutoTurnDB.minimapAngle = nil
  end
  -- Add new quests that don't exist yet (without overwriting existing ones)
  for _, title in ipairs(ALL_QUEST_TITLES) do
    if AutoTurnDB.enabledQuests[title] == nil then
      if DEFAULTS.enabledQuests[title] ~= nil then
        AutoTurnDB.enabledQuests[title] = DEFAULTS.enabledQuests[title]
      else
        AutoTurnDB.enabledQuests[title] = false
      end
    end
  end
  -- Remove deprecated npcName field
  AutoTurnDB.npcName = nil
end

local function IsAllowedNPC()
  if not AutoTurnDB.enabled then return false end
  local targetName = GetCurrentNPCName()
  if not targetName then return false end
  -- Check if this NPC is in our config
  return NPC_CONFIGS[targetName] ~= nil
end

local function IsEnabledQuestForCurrentNPC(title)
  if not title then return false end
  if not AutoTurnDB.enabledQuests[title] then return false end
  
  local npcName = GetCurrentNPCName()
  if not npcName then return false end
  
  local questList = GetNPCQuestList(npcName)
  if not questList then return false end
  
  -- Check if this quest belongs to current NPC
  for _, questTitle in ipairs(questList) do
    if title == questTitle then
      return true
    end
  end
  
  return false
end

local function TrySelectAvailableQuestFromGossip()
  if not IsAllowedNPC() then return false end
  
  local npcName = GetCurrentNPCName()
  if not ShouldAcceptAvailableQuests(npcName) then return false end
  
  local flat = { GetGossipAvailableQuests() }
  local numElements = TLen(flat)
  
  if numElements == 0 then return false end
  
  -- Detect stride: check if flat[2] is a number (level)
  -- If yes, stride is 2 (title, level)
  -- If no, stride is 4 (old format with more data)
  local stride = 2
  if numElements >= 2 and type(flat[2]) == "number" then
    stride = 2
  elseif numElements >= 4 then
    stride = 4
  end
  
  local idx = 1
  local questIndex = 1
  while idx <= numElements do
    local title = flat[idx]
    
    if IsEnabledQuestForCurrentNPC(title) then
      SelectGossipAvailableQuest(questIndex)
      return true
    end
    
    idx = idx + stride
    questIndex = questIndex + 1
  end
  
  return false
end

local function TrySelectActiveQuestFromGossip()
  if not IsAllowedNPC() then return false end
  
  local flat = { GetGossipActiveQuests() }
  local numElements = TLen(flat)
  
  if numElements == 0 then return false end
  
  local stride = 2
  if numElements >= 4 and type(flat[2]) == "number" and type(flat[3]) == "number" and type(flat[4]) == "number" then
    stride = 4
  end
  
  local idx = 1
  local questIndex = 1
  while idx <= numElements do
    local title = flat[idx]
    
    if not uncompletableActiveQuests[title] and IsEnabledQuestForCurrentNPC(title) then
      SelectGossipActiveQuest(questIndex)
      return true
    end
    
    idx = idx + stride
    questIndex = questIndex + 1
  end
  
  return false
end

local function TryQuestGreeting()
  if not IsAllowedNPC() then return end
  
  local npcName = GetCurrentNPCName()
  
  -- First priority: turn in active quests if complete
  local numActive = GetNumActiveQuests()
  if numActive and numActive > 0 then
    for i = 1, numActive do
      local title, isComplete = GetActiveTitle(i)
      if not uncompletableActiveQuests[title] and IsEnabledQuestForCurrentNPC(title) and isComplete then
        SelectActiveQuest(i)
        return true
      end
    end
  end
  
  -- Second priority: accept available quests (only for NPCs that need it, like Bloodmage Drazial)
  if ShouldAcceptAvailableQuests(npcName) then
    local numAvailable = GetNumAvailableQuests()
    if numAvailable and numAvailable > 0 then
      for i = 1, numAvailable do
        local title = GetAvailableTitle(i)
        if IsEnabledQuestForCurrentNPC(title) then
          SelectAvailableQuest(i)
          return true
        end
      end
    end
  end
  
  return false
end

-- Forward declarations
local configFrame
local checkboxes = {}

local function ShowConfigFrame()
  if not configFrame then return end
  -- Update checkboxes
  for title, cb in pairs(checkboxes) do
    cb:SetChecked(AutoTurnDB.enabledQuests[title] and true or false)
  end
  configFrame:Show()
end

-- Create LibDataBroker object for minimap icon
local ldb = nil
local icon = nil

-- Function to initialize LDB and LibDBIcon
local function InitializeMinimapIcon()
  if ldb and icon then return true end -- Already initialized
  
  if not LibStub then return false end
  
  -- Try to get LibDataBroker
  if not ldb then
    local libDataBroker = LibStub("LibDataBroker-1.1", true)
    if libDataBroker then
      ldb = libDataBroker:NewDataObject("autoTurn", {
        type = "data source",
        text = "autoTurn",
        icon = "Interface\\Icons\\inv_stone_01",
        OnClick = function(self, button)
          if configFrame and configFrame:IsVisible() then
            configFrame:Hide()
          else
            ShowConfigFrame()
          end
        end,
        OnTooltipShow = function(tooltip)
          if not tooltip then return end
          tooltip:SetText("autoTurn", 1, 1, 1)
          tooltip:AddLine("Click: Open configuration", 0.8, 0.8, 0.8)
          tooltip:AddLine("Right-click: Hide/Show icon", 0.8, 0.8, 0.8)
        end,
      })
    end
  end
  
  -- Try to get LibDBIcon
  if not icon then
    icon = LibStub("LibDBIcon-1.0", true)
  end
  
  return (ldb ~= nil and icon ~= nil)
end

-- Try to initialize on load
InitializeMinimapIcon()

-- Create GUI
configFrame = CreateFrame("Frame", "AutoTurnConfigFrame", UIParent)
configFrame:SetWidth(350)
configFrame:SetHeight(500)
configFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
configFrame:SetBackdrop({
  bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
  edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
  tile = true, tileSize = 32, edgeSize = 32,
  insets = { left = 11, right = 12, top = 12, bottom = 11 }
})
configFrame:SetMovable(true)
configFrame:EnableMouse(true)
configFrame:RegisterForDrag("LeftButton")
configFrame:SetScript("OnDragStart", function() this:StartMoving() end)
configFrame:SetScript("OnDragStop", function() this:StopMovingOrSizing() end)
configFrame:Hide()

-- Title
local title = configFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOP", 0, -20)
title:SetText("autoTurn - Configuration")

-- Close button
local closeBtn = CreateFrame("Button", nil, configFrame, "UIPanelCloseButton")
closeBtn:SetPoint("TOPRIGHT", -5, -5)

-- Checkboxes
local yOffset = -60

-- Create sections for each NPC
for npcName, npcConfig in pairs(NPC_CONFIGS) do
  local header = configFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  header:SetPoint("TOPLEFT", 20, yOffset)
  header:SetText(npcName)
  header:SetTextColor(1.0, 0.8, 0.0)
  yOffset = yOffset - 25
  
  -- Add note for exclusive selection NPCs
  if npcConfig.exclusiveSelection then
    local note = configFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    note:SetPoint("TOPLEFT", 40, yOffset)
    note:SetText("(Select only one quest)")
    note:SetTextColor(1.0, 0.5, 0.0)
    yOffset = yOffset - 20
  end
  
  for i, questTitle in ipairs(npcConfig.quests) do
    local cb = CreateFrame("CheckButton", "AutoTurnCheck_" .. questTitle, configFrame, "UICheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 40, yOffset)
    cb:SetWidth(24)
    cb:SetHeight(24)
    
    local label = cb:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("LEFT", cb, "RIGHT", 5, 0)
    label:SetText(questTitle)
    
    cb.questTitle = questTitle
    cb.npcName = npcName
    cb:SetScript("OnClick", function()
      local isChecked = this:GetChecked() and true or false
      AutoTurnDB.enabledQuests[this.questTitle] = isChecked
      
      -- If this NPC has exclusive selection, uncheck other quests from same NPC
      if isChecked and IsExclusiveSelection(this.npcName) then
        local currentNpcConfig = NPC_CONFIGS[this.npcName]
        if currentNpcConfig then
          for _, otherQuestTitle in ipairs(currentNpcConfig.quests) do
            if otherQuestTitle ~= this.questTitle then
              AutoTurnDB.enabledQuests[otherQuestTitle] = false
              if checkboxes[otherQuestTitle] then
                checkboxes[otherQuestTitle]:SetChecked(false)
              end
            end
          end
        end
      end
    end)
    
    checkboxes[questTitle] = cb
    yOffset = yOffset - 30
  end
  
  yOffset = yOffset - 10
end



-- Event frame
local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("GOSSIP_SHOW")
f:RegisterEvent("QUEST_GREETING")
f:RegisterEvent("QUEST_DETAIL")
f:RegisterEvent("QUEST_PROGRESS")
f:RegisterEvent("QUEST_COMPLETE")

-- OnUpdate
local lastCheckTime = 0
local hasAcceptedQuest = false
f:SetScript("OnUpdate", function(self, elapsed)
  if not elapsed then
    elapsed = arg1 or 0.016
  end
  
  if isWaitingForQuestAccept then
    questDetailElapsed = questDetailElapsed + elapsed
    lastCheckTime = lastCheckTime + elapsed
    
    if questDetailElapsed < 0.1 then return end
    
    local acceptBtn = QuestFrameAcceptButton
    if acceptBtn then
      local isVisible = acceptBtn:IsVisible()
      local isEnabled = acceptBtn:IsEnabled()
      
      if isVisible and not isEnabled then
        if CloseQuest then CloseQuest() end
        isWaitingForQuestAccept = false
        questDetailElapsed = 0
        questDetailCount = 0
        lastCheckTime = 0
        hasAcceptedQuest = false
        return
      end
      
      if isVisible and isEnabled and not hasAcceptedQuest then
        AcceptQuest()
        hasAcceptedQuest = true
      end
    end
    
    if questDetailElapsed > 1.0 then
      if CloseQuest then CloseQuest() end
      isWaitingForQuestAccept = false
      questDetailElapsed = 0
      questDetailCount = 0
      lastCheckTime = 0
      hasAcceptedQuest = false
    end
  else
    hasAcceptedQuest = false
    lastCheckTime = 0
  end
end)

-- Event handler
f:SetScript("OnEvent", function(self, evt, a1)
  local e = evt or event
  local addonName = a1 or arg1

  if e == "ADDON_LOADED" and addonName == ADDON_NAME then
    ApplyDefaults()
    return
  end

  if e == "PLAYER_LOGIN" then
    ApplyDefaults()
    
    -- Try to initialize and register minimap icon with LibDBIcon if available
    -- Retry getting libraries in case they loaded after ADDON_LOADED
    if InitializeMinimapIcon() then
      icon:Register("autoTurn", ldb, AutoTurnDB.minimap)
    end
    
    Print("Loaded. Type |cffffffff/autoturn config|r to configure")
    return
  end

  if e == "GOSSIP_SHOW" then
    isWaitingForQuestAccept = false
    questDetailElapsed = 0
    questDetailCount = 0
    
    if not IsAllowedNPC() then 
      lastTriedIndex = 0
      uncompletableActiveQuests = {}
      return 
    end
    
    -- First priority: turn in active quests
    if TrySelectActiveQuestFromGossip() then 
      lastTriedIndex = 0
      return 
    end
    
    -- Second priority: accept available quests (for NPCs like Bloodmage Drazial)
    if TrySelectAvailableQuestFromGossip() then
      lastTriedIndex = 0
      return
    end
    
    lastTriedIndex = 0
    return
  end

  if e == "QUEST_GREETING" then
    TryQuestGreeting()
    return
  end

  if e == "QUEST_DETAIL" then
    if not IsAllowedNPC() then return end
    local title = GetTitleText()
    
    if IsEnabledQuestForCurrentNPC(title) then
      questDetailCount = questDetailCount + 1
      isWaitingForQuestAccept = true
      questDetailElapsed = 0
    end
    return
  end

  if e == "QUEST_PROGRESS" then
    if not IsAllowedNPC() then return end
    isWaitingForQuestAccept = false
    questDetailElapsed = 0
    questDetailCount = 0
    
    local title = GetTitleText()
    if IsEnabledQuestForCurrentNPC(title) then
      local isCompletable = IsQuestCompletable()
      
      if isCompletable then
        uncompletableActiveQuests[title] = nil
        CompleteQuest()
      else
        uncompletableActiveQuests[title] = true
        Print("Not enough items, back to farming...")
        if CloseQuest then CloseQuest() end
      end
    end
    return
  end

  if e == "QUEST_COMPLETE" then
    if not IsAllowedNPC() then return end
    isWaitingForQuestAccept = false
    questDetailElapsed = 0
    questDetailCount = 0
    
    local title = GetTitleText()
    if not IsEnabledQuestForCurrentNPC(title) then return end

    uncompletableActiveQuests[title] = nil

    local choices = GetNumQuestChoices()
    if not choices or choices == 0 then
      GetQuestReward(1)
      lastTriedIndex = 0
      shouldReopenGossip = true
      reopenTimer = 0
      return
    end

    if choices == 1 then
      GetQuestReward(1)
      lastTriedIndex = 0
      shouldReopenGossip = true
      reopenTimer = 0
      return
    end

    if AutoTurnDB.pickFirstReward then
      GetQuestReward(1)
      lastTriedIndex = 0
      shouldReopenGossip = true
      reopenTimer = 0
    end
    return
  end
end)

-- Slash commands
SLASH_AUTOTURN1 = "/autoturn"
SlashCmdList["AUTOTURN"] = function(msg)
  ApplyDefaults()
  if msg == nil then msg = "" end

  msg = string.gsub(msg, "^%s*(.-)%s*$", "%1")
  local cmd = string.lower(msg or "")

  if cmd == "" or cmd == "help" then
    Print("Commands:")
    Print("/autoturn config - Open configuration window")
    Print("/autoturn on|off - Enable/disable addon")
    return
  end

  if cmd == "config" or cmd == "show" then
    ShowConfigFrame()
    return
  end

  if cmd == "on" then
    AutoTurnDB.enabled = true
    Print("Addon enabled")
    return
  end
  
  if cmd == "off" then
    AutoTurnDB.enabled = false
    Print("Addon disabled")
    return
  end

  Print("Unknown command. Type /autoturn help")
end
