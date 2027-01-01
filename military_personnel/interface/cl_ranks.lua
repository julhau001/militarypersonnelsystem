local channel = "ixMPS.Ranks"
local config = {tooltip = true, scoreboard = true}
local materials = {}
local function insignia(path)
    path = path ~= "" and path or "icon16/shield.png"
    if not materials[path] then
        local image = Material(path, "smooth")
        materials[path] = image:IsError() and Material("icon16/shield.png") or image
    end
    return materials[path]
end

local function formatName(client, original)
    local char, viewer = client:GetCharacter(), LocalPlayer():GetCharacter()
    local rank = client:GetNetVar("mpsRank")
    if not char or not viewer or not rank or rank.character ~= char:GetID() then return original end
    if viewer ~= char and viewer.DoesRecognize and not viewer:DoesRecognize(char)
        and not hook.Run("IsPlayerRecognized", client) then return original end
    if original ~= char:GetName() or original:sub(1, #rank.abbr + 1) == rank.abbr .. " " then return original end
    return rank.abbr .. " " .. original
end

ix.militaryDisplay = {FormatName = formatName, Insignia = insignia, config = config}

function PLUGIN:PopulateCharacterInfo(client, character, tooltip)
    if not config.tooltip then return end
    local label = tooltip:GetRow("name")
    if IsValid(label) then
        label:SetText(formatName(client, label:GetText()))
        label:SizeToContents()
    end
end

-- Helix updates each scoreboard row periodically. Decorate only the created
-- instance, preserving its original update and the recognition decision.
function PLUGIN:ShouldShowPlayerOnScoreboard(client)
    if not config.scoreboard then return end
    timer.Simple(0, function()
        if not IsValid(client) then return end
        local row = client.ixScoreboardSlot
        if not IsValid(row) or row.mpsAttached or not IsValid(row.name) or not row.Update then return end
        local update = row.Update
        row.mpsAttached = true
        row.Update = function(self, ...)
            update(self, ...)
            if not IsValid(client) or not IsValid(self.name) then return end
            local base = self.name:GetText()
            local decorated = formatName(client, base)
            if decorated ~= base then
                self.name:SetText(decorated)
                self.name:SizeToContents()
            end
        end
        row:Update()
    end)
end

local palette = {
    bg = Color(21, 25, 21), panel = Color(42, 49, 40), muted = Color(170, 182, 164),
    text = Color(229, 232, 226), accent = Color(89, 107, 69), hover = Color(111, 130, 86),
    warning = Color(160, 68, 68)
}
local errors = {
    DENIED = "Недостаточно полномочий или превышен предел старшинства.",
    STALE = "Данные изменились. Обновите список и откройте форму заново.",
    INVALID_RANK = "Проверьте поля звания и путь к материалу.",
    INVALID = "Проверьте ID, значения полей и причину.",
    IN_USE = "Звание назначено или выбрано по умолчанию.",
    INVALID_DEFAULT = "Сначала смените звание по умолчанию. Оно должно быть активно и доступно всем классам.",
    ID_TAKEN = "Этот идентификатор уже занят или выведен из обращения.",
    INVALID_TRANSITION = "Проверьте направление изменения и активность звания.",
    NO_HISTORY = "Персонаж ранее не имел этого звания.",
    CLASS_REQUIRED = "Специальность не соответствует званию.",
    NO_PROFILE = "Профиль пока недоступен.", BUSY = "Запрос уже обрабатывается.",
    NOT_READY = "Кадровая система пока недоступна."
}
local windows = setmetatable({}, {__mode = "k"})
local window, page, chosen
local function request(payload)
    local char = LocalPlayer():GetCharacter()
    if not char then return end
    local raw = util.TableToJSON(payload)
    if #raw > 4091 then return Derma_Message("Слишком длинный запрос.", "MPS", "Закрыть") end
    net.Start(channel)
    net.WriteUInt(char:GetID(), 32)
    net.WriteString(raw)
    net.SendToServer()
end

local function frame(title, w, h)
    local f = vgui.Create("DFrame")
    windows[f] = true
    f:SetSize(math.min(ScrW() * .94, w), math.min(ScrH() * .91, h))
    f:Center()
    f:SetTitle("MPS   /   " .. title)
    f.Paint = function(_, width, height)
        surface.SetDrawColor(palette.bg)
        surface.DrawRect(0, 0, width, height)
        surface.SetDrawColor(palette.accent)
        surface.DrawRect(0, 0, width, 25)
    end
    f:MakePopup()
    return f
end

local function label(parent, title, height)
    local l = parent:Add("DLabel")
    l:Dock(TOP)
    l:DockMargin(8, 3, 8, 0)
    l:SetTall(height or 20)
    l:SetTextColor(palette.text)
    l:SetText(title)
    return l
end

local function button(parent, title, click, dock, width, danger)
    local b = parent:Add("DButton")
    b:Dock(dock or TOP)
    b:DockMargin(4, 4, 4, 4)
    b:SetSize(width or 110, 30)
    b:SetText(title)
    b:SetTextColor(palette.text)
    b.Paint = function(self, w, h)
        surface.SetDrawColor(self:IsHovered() and palette.hover or (danger and palette.warning or palette.accent))
        surface.DrawRect(0, 0, w, h)
    end
    b.DoClick = click
    return b
end

local function entry(parent, title, value)
    label(parent, title)
    local field = parent:Add("DTextEntry")
    field:Dock(TOP)
    field:DockMargin(8, 0, 8, 3)
    field:SetTall(26)
    field:SetText(tostring(value or ""))
    return field
end

local function submit(payload, rev, reason, title)
    if not reason:find("%S") then return Derma_Message("Укажите причину.", "MPS", "Закрыть") end
    local owner = LocalPlayer():GetCharacter()
    if not page or not owner or page.owner ~= owner:GetID() then return end
    local plan = payload.plan or {}
    plan.reason, plan.expectedRevision = reason, rev
    plan.requestID = util.SHA256(SysTime() .. ":" .. math.random() .. ":" .. reason)
    payload.plan = plan
    Derma_Query(title .. "\nПричина: " .. reason, "Подтвердите действие", "Подтвердить", function()
        if LocalPlayer():GetCharacter() == owner then request(payload) end
    end, "Отмена")
end

local function manage(action, id, title)
    local revision = page.revision
    Derma_StringRequest("Управление званиями", title .. "\nПричина", "", function(reason)
        submit({action = "manage", operation = action, input = id}, revision, reason, title)
    end)
end

local fields = {
    {"id", "Постоянный ID (a-z, 0-9, _ и -)"}, {"ru", "Название на русском"}, {"en", "Название на английском"},
    {"abbr", "Сокращение"}, {"category", "Категория"}, {"level", "Старшинство (0–65535)"},
    {"description", "Описание"}, {"color", "Цвет #RRGGBB"}, {"icon", "Материал mps/…png или icon16/…png"},
    {"permissions", "Допуски через запятую, например item.radio"}, {"classes", "Классы Helix через запятую (пусто — все)"}
}

local function editor(rank)
    local revision = page.revision
    local f = frame(rank and "Правка звания" or "Новое звание", 530, 870)
    local form = f:Add("DScrollPanel")
    form:Dock(FILL)
    local inputs = {}
    local data = rank or {color = "#ABC18A", level = 10}
    for _, spec in ipairs(fields) do inputs[spec[1]] = entry(form, spec[2], data[spec[1]]) end
    inputs.id:SetEditable(not rank)
    local reason = entry(form, "Причина изменения")
    button(form, rank and not rank.active and "Сохранить и активировать" or "Сохранить", function()
        local input = {}
        for k, field in pairs(inputs) do input[k] = field:GetValue() end
        input.level = tonumber(input.level)
        submit({action = "manage", operation = rank and "edit" or "create", input = input},
            revision, reason:GetValue(), "Сохранить звание " .. input.abbr .. "?")
        f:Close()
    end)
end

local function assignForm(info)
    local selected = chosen
    if not selected or selected.revision ~= info.catalogRevision then
        return Derma_Message(errors.STALE, "MPS", "Закрыть")
    end
    local f = frame("Изменение звания", 540, 440)
    local form = f:Add("DScrollPanel")
    form:Dock(FILL)
    label(form, "Военнослужащий    #" .. info.characterID .. "   " .. info.name, 32)
    label(form, "Инициатор    " .. info.initiator)
    label(form, "Текущее звание    " .. (info.rank and info.rank.ru or "нет"))
    label(form, "Новое звание    " .. (selected.rank and selected.rank.ru or "нет"), 32)
    local mode = form:Add("DComboBox")
    mode:Dock(TOP)
    mode:SetTall(30)
    local action = selected.rank and "assign" or "remove"
    if selected.rank then
        mode:AddChoice("Назначить", "assign", true)
        mode:AddChoice("Повысить", "promote")
        mode:AddChoice("Понизить", "demote")
        if info.canRestore then mode:AddChoice("Восстановить из истории", "restore") end
    else
        mode:AddChoice("Снять звание", "remove", true)
    end
    mode.OnSelect = function(_, _, _, value) action = value end
    local override = form:Add("DCheckBoxLabel")
    override:Dock(TOP)
    override:DockMargin(8, 10, 8, 8)
    override:SetText("Административное исключение из иерархии")
    override:SetVisible(info.canOverride)
    local reason = entry(form, "Причина кадрового изменения")
    button(form, "Проверить и подтвердить", function()
        if not reason:GetValue():find("%S") then return end
        submit({action = "assign", target = info.characterID, plan = {action = action,
            rankID = selected.rank and selected.rank.id, catalogRevision = info.catalogRevision,
            override = info.canOverride and override:GetChecked() or false}}, info.revision,
            reason:GetValue(), info.name .. " → " .. (selected.rank and selected.rank.ru or "без звания"))
        f:Close()
    end)
end

local function loadPage(number)
    request({action = "list", page = number})
end

local function inspect(rank)
    local revision = page.revision
    Derma_StringRequest("Кадровое действие", "ID активного персонажа Helix", "", function(value)
        chosen = {rank = rank, revision = revision}
        request({action = "inspect", target = tonumber(value)})
    end)
end

local function showCatalog(data)
    if IsValid(window) then window:Remove() end
    page = data
    page.owner = LocalPlayer():GetCharacter():GetID()
    window = frame("Воинские звания    /    " .. data.faction, math.max(960, ScrW() * .65), ScrH() * .83)
    local bar = window:Add("DPanel")
    bar:Dock(BOTTOM)
    bar:SetTall(40)
    bar:SetPaintBackground(false)
    button(bar, "Обновить", function() loadPage(1) end, LEFT)
    if data.assign then button(bar, "Снять звание", function() inspect(nil) end, LEFT, 125, true) end
    if data.manage then
        button(bar, "+ Звание", function() editor() end, LEFT)
        if data.preview and #data.preview.changes > 0 then
            button(bar, "Импорт Lua", function()
                manage("import", data.preview.token, "Импортировать изменения?\n" ..
                    table.concat(data.preview.changes, "\n"))
            end, LEFT)
        end
    end
    if page.page < page.pages then button(bar, "Далее", function() loadPage(data.page + 1) end, RIGHT, 85) end
    if page.page > 1 then button(bar, "Назад", function() loadPage(data.page - 1) end, RIGHT, 85) end
    local own = LocalPlayer():GetNetVar("mpsRank")
    if own and own.character == page.owner then
        label(window, "Ваше звание     " .. own.abbr .. "   /   " .. own.ru, 26)
    end
    label(window, "СТАРШИНСТВО     /     Страница " .. page.page .. " из " .. page.pages, 30)
    local scroll = window:Add("DScrollPanel")
    scroll:Dock(FILL)
    if #data.entries == 0 then label(scroll, "В этой фракции пока нет доступных званий.") end
    for _, rank in ipairs(data.entries) do
        local row = scroll:Add("DPanel")
        row:Dock(TOP)
        row:DockMargin(4, 2, 4, 4)
        row:SetTall(76)
        local icon = insignia(rank.icon)
        local color = Color(tonumber(rank.color:sub(2, 3), 16), tonumber(rank.color:sub(4, 5), 16),
            tonumber(rank.color:sub(6, 7), 16))
        row.Paint = function(_, w, h)
            surface.SetDrawColor(palette.panel)
            surface.DrawRect(0, 0, w, h)
            surface.SetMaterial(icon)
            surface.SetDrawColor(255, 255, 255)
            surface.DrawTexturedRect(14, 22, 32, 32)
        end
        local operations = row:Add("DPanel")
        operations:Dock(RIGHT)
        operations:SetWide(data.manage and 425 or 125)
        operations:SetPaintBackground(false)
        if data.assign and rank.active then
            button(operations, "Назначить", function() inspect(rank) end, RIGHT, 88)
        end
        if data.manage then
            button(operations, "Правка", function() editor(rank) end, RIGHT, 60)
            if rank.active then
                local default = data.default == rank.id
                button(operations, default and "Сбросить" or "Стартовое", function()
                    manage("default", default and "" or rank.id, default and "Сбросить стартовое звание?" or
                        "Выбрать стартовое звание " .. rank.abbr .. "?")
                end, RIGHT, 90)
                button(operations, "В архив", function()
                    manage("archive", rank.id, "Архивировать " .. rank.abbr .. "?")
                end, RIGHT, 66)
            end
            button(operations, "Удалить", function()
                manage("delete", rank.id, "Удалить " .. rank.abbr .. " навсегда?")
            end, RIGHT, 70, true)
        end
        local body = row:Add("DPanel")
        body:Dock(FILL)
        body:DockMargin(50, 0, 0, 0)
        body:SetPaintBackground(false)
        local title = label(body, rank.level .. "   " .. rank.abbr .. "   " .. rank.ru ..
            (data.default == rank.id and "   • Стартовое" or "") .. (not rank.active and "   • Архив" or ""))
        title:SetTextColor(color)
        label(body, rank.en .. "  /  " .. rank.category .. "  /  " .. rank.id)
        label(body, rank.description):SetTextColor(palette.muted)
        body:SetTooltip(rank.ru .. " — " .. rank.description)
    end
end

net.Receive(channel, function()
    local char = LocalPlayer():GetCharacter()
    if not char or net.ReadUInt(32) ~= char:GetID() then return end
    local reply = util.JSONToTable(net.ReadString(), false, true)
    if not reply then return end
    if reply.error then
        return Derma_Message(errors[reply.error] or ("Операция не выполнена (" .. reply.error .. ")."), "MPS", "Закрыть")
    end
    if reply.action == "list" then return showCatalog(reply.result) end
    if reply.action == "inspect" then return assignForm(reply.result) end
    notification.AddLegacy("Кадровое изменение сохранено", NOTIFY_GENERIC, 3)
    loadPage(page and page.page or 1)
end)

function ix.militaryDisplay.CloseRanks()
    for panel in pairs(windows) do
        if IsValid(panel) then panel:Remove() end
    end
    page, chosen = nil, nil
end
