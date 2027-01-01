local channel = "ixMPS.Regiments"
local bg, surfaceColor = Color(21,25,21), Color(42,49,40)
local light, muted = Color(229,232,226), Color(176,189,166)
local green, hover, red = Color(81,103,63), Color(112,132,90), Color(157,65,65)
local main, current, clientID
local modals = setmetatable({}, {__mode="k"})
local labels = {profile="Личное дело", roster="Личный состав", units="Подразделения", positions="Должности", applications="Заявки",
    inspect="Управление военнослужащим", members="Личный состав", details="Подразделение"}
local errors = {
    INVALID="Проверьте значения полей и причину.", DENIED="Недостаточно полномочий.",
    INVALID_DEFINITION="Проверьте идентификаторы, поля и список полномочий.",
    STALE="Данные изменились. Откройте свежую форму.", CLOSED="Решение уже принято или приём закрыт.",
    DUPLICATE="Заявка на это направление уже подана.", RATE_LIMIT="Достигнут лимит заявок. Попробуйте позже.",
    IN_USE="Есть действующие связи. Сначала разрешите их.", CYCLE="Обнаружен цикл подчинения.",
    DEPTH="Превышена допустимая глубина.", INVALID_PARENT="Проверьте родителя и дочерние части.",
    REQUIREMENTS="Не выполнены условия вступления.", INVALID_POSITION="Эта должность недоступна.",
    APPROVAL_REQUIRED="Необходимо согласование другой стороны и действующие полномочия подписавших.",
    TARGET_UNAVAILABLE="Профиль персонажа недоступен.",
    CLASS_REQUIRED="Подтвердите назначение после входа персонажа и проверки класса.",
    COMMAND_CONFLICT="Проверьте текущее командование.", INVALID_UNIT="Подразделение недоступно."
}
local statuses = {Pending="Ожидает", Approved="Одобрена", Rejected="Отклонена", Withdrawn="Отозвана", Expired="Истекла"}

local function send(action, data, write)
    local char = LocalPlayer():GetCharacter()
    if not char or char:GetID() ~= clientID then return end
    local raw = util.TableToJSON({action=action, data=data or {}, write=write})
    if #raw > 4091 then return Derma_Message("Слишком длинная форма.", "MPS", "Закрыть") end
    net.Start(channel)
    net.WriteUInt(clientID,32)
    net.WriteString(raw)
    net.SendToServer()
end

local function query(action, data)
    current = {action=action,data=data}
    send(action,data,false)
end

local function panel(title, w, h)
    local f = vgui.Create("DFrame")
    f:SetSize(math.min(w, ScrW()*.94), math.min(h, ScrH()*.91))
    f:Center()
    f:SetTitle("MPS    /    " .. title)
    f.Paint = function(_, width, height)
        surface.SetDrawColor(bg)
        surface.DrawRect(0,0,width,height)
        surface.SetDrawColor(green)
        surface.DrawRect(0,0,width,25)
    end
    f:MakePopup()
    modals[f] = true
    return f
end

local function line(parent, message, height, secondary)
    local l = parent:Add("DLabel")
    l:Dock(TOP)
    l:DockMargin(10,4,10,2)
    l:SetTextColor(secondary and muted or light)
    l:SetText(message or "")
    l:SetWrap(true)
    l:SetTall(height or 24)
    l:SetAutoStretchVertical(true)
    return l
end

local function button(parent, title, fn, danger, width)
    local b = parent:Add("DButton")
    b:Dock(width and LEFT or TOP)
    b:DockMargin(4,4,4,4)
    b:SetSize(width or 120,30)
    b:SetText(title)
    b:SetTextColor(light)
    b.Paint = function(self,w,h)
        surface.SetDrawColor(self:IsHovered() and hover or (danger and red or green))
        surface.DrawRect(0,0,w,h)
    end
    b.DoClick = fn
end

local function row(parent)
    local box = parent:Add("DPanel")
    box:Dock(TOP)
    box:DockMargin(4,3,4,3)
    box:SetTall(40)
    box:SetBackgroundColor(surfaceColor)
    return box
end

local function confirm(action, data, title, reason, dialog)
    if not reason:find("%S") then return Derma_Message("Укажите причину или текст заявления.", "MPS", "Закрыть") end
    local owner = clientID
    data.reason = reason
    data.requestID = util.SHA256(SysTime() .. ":" .. math.random() .. ":" .. reason)
    Derma_Query(title .. "\n" .. reason, "Проверка данных", "Подтвердить", function()
        if owner == clientID then send(action, data, true) end
        if IsValid(dialog) then dialog:Close() end
    end, "Отмена")
end

local function prompt(action, data, title)
    local owner = clientID
    Derma_StringRequest("Кадровое решение", title .. "\nПричина", "", function(reason)
        if owner == clientID then confirm(action, data, title, reason) end
    end)
end

local function form(title, action, plan, fields, context)
    local f = panel(title, 610, 780)
    local scroll = f:Add("DScrollPanel")
    scroll:Dock(FILL)
    if context then line(scroll,context,72) end
    local read = {}
    for _, spec in ipairs(fields) do
        local key, caption, value, kind = unpack(spec)
        if kind == "check" then
            local flag = scroll:Add("DCheckBoxLabel")
            flag:Dock(TOP)
            flag:DockMargin(10,8,8,8)
            flag:SetText(caption)
            flag:SetValue(value and 1 or 0)
            read[key] = function() return flag:GetChecked() == true end
        else
            line(scroll,caption)
            local field = scroll:Add("DTextEntry")
            field:Dock(TOP)
            field:DockMargin(8,0,8,4)
            field:SetTall(key == "reason" and 44 or 27)
            field:SetText(tostring(value or ""))
            read[key] = function()
                local s = string.Trim(field:GetValue())
                if kind == "number" then return tonumber(s) or -1 end
                if kind == "optional" and s == "" then return nil end
                return s
            end
        end
    end
    button(scroll,"Проверить и отправить",function()
        local data = table.Copy(plan)
        for k, fn in pairs(read) do data[k] = fn() end
        local summary = title
        if action == "transfer" then
            summary = summary .. "\n" .. context .. "\nНазначение: " .. data.destination ..
                "   •   " .. data.rankMode .. " " .. (data.rank or "") .. "\nДолжность: " ..
                (data.position == "-" and "снять" or data.position or "сохранить, если допустима")
            if data.position == "-" then data.position = "" end
        end
        confirm(action, data, summary, data.reason or "", f)
    end)
end

local function editor(info, pos, d)
    local editing = d ~= nil
    d = d or {}
    local fields = {}
    local function add(...) fields[#fields+1] = {...} end
    if not editing then add("id","Постоянный ID (a-z, 0-9, _ и -)") end
    add("name",pos and "Название на русском" or "Полное название",d.name)
    add("abbr","Аббревиатура",d.abbr)
    if pos then
        add("en","Название на английском",d.en)
        add("unit","ID части или пусто для шаблона",d.unit)
        add("kind","Тип для шаблона или пусто для конкретной части",d.kind)
    else
        add("short","Краткое название",d.short)
        add("kind","Тип подразделения",d.kind)
        add("parent","ID родителя или пусто для корня",d.parent)
        add("color","Цвет #RRGGBB",d.color or "#ABC18A")
        add("icon","Эмблема mps/…png",d.icon)
        add("accepting","Открыть приём заявок",d.accepting,"check")
        add("inherit","Распространить полномочия на потомков",d.inherit,"check")
    end
    add("minLevel","Минимальное старшинство",d.minLevel or 0,"number")
    add("classes","Классы Helix через запятую (без пробелов)",d.classes)
    add("actions","Права через запятую: roster,review,release,accept,position,exclude,delegate,rank,chat,history,offline",d.actions)
    add("description","Описание",d.description)
    add("active","Активно",d.active ~= false,"check")
    add("reason","Причина")
    form(editing and ("Редактирование " .. d.id) or "Создание", pos and "position" or "unit",
        {id=d.id, mode=editing and "edit" or "create",expectedRevision=info.catalogRevision},fields)
end

local function inspect(id)
    query("inspect",{target=id})
end

local function personnel(parent, data)
    local p, rights = data.profile, data.rights
    local summary = data.name .. "   #" .. p.character_id .. "   /   " .. (p.unit_id or "Без части") ..
        "   /   " .. (p.rank_id or "Без звания") .. "   /   " .. (p.position_id or "Без должности")
    line(parent,summary)
    local function plan(mode)
        return {target=p.character_id, expectedRevision=p.revision, catalogRevision=data.catalogRevision, mode=mode}
    end
    if rights.transfer then
        local t = plan()
        t.rankRevision = data.rankRevision
        local fields = {{"destination","ID нового подразделения"},
            {"rankMode","Звание: keep — сохранить, set — изменить, remove — снять","keep"},
            {"rank","ID нового звания для set",nil,"optional"},
            {"position","ID должности, пусто — сохранить при совместимости, минус — снять",nil,"optional"}}
        if rights.override then fields[#fields+1] = {"override","Исключение из иерархии",false,"check"} end
        fields[#fields+1] = {"reason","Причина перевода"}
        button(parent,"Перевести или зачислить",function() form("Перевод","transfer",t,fields,summary) end)
    end
    if not p.unit_id then return end
    if rights.position then
        button(parent,"Назначить или снять должность",function()
            form("Должность","personnel",plan("position"),{{"position","ID должности, пусто — снять"},{"reason","Причина"}},summary)
        end)
    end
    if rights.appoint then
        local caption = data.commander and "Снять с командования" or "Назначить командиром"
        button(parent,caption,function() prompt("personnel",plan(data.commander and "dismiss" or "appoint"),caption .. " • " .. summary) end)
    end
    if rights.delegate then
        for _, mode in ipairs({"delegate","revoke"}) do
            local caption = mode == "delegate" and "Делегировать" or "Отозвать полномочие"
            button(parent,caption,function()
                form(caption,"personnel",plan(mode),{{"action","Код полномочия"},{"reason","Причина"}},summary)
            end)
        end
    end
    if rights.exclude then
        button(parent,"Исключить из части",function() prompt("personnel",plan("exclude"),summary) end,true)
    end
end

local function details(parent, data)
    local d = data.entry
    if d.icon ~= "" then
        local icon = parent:Add("DImage")
        icon:Dock(TOP)
        icon:SetTall(64)
        icon:SetKeepAspect(true)
        icon:SetMaterial(ix.militaryDisplay.Insignia(d.icon))
    end
    line(parent,d.name .. "   /   " .. d.kind .. "   •   " .. d.id)
    line(parent,d.description)
    line(parent,"Минимальный уровень: " .. d.minLevel .. "   •   Классы: " .. (d.classes ~= "" and d.classes or "все"),24,true)
    if d.active and d.accepting and d.id ~= data.own.unit then
        button(parent,"Подать заявку",function()
            local o = data.own
            local context = o.name .. "   /   " .. (o.rank or "—") .. "   /   " .. o.class ..
                "\n" .. (o.unit or "Без части") .. " → " .. d.name .. "\n" .. os.date("%d.%m.%Y")
            form("Вступление в " .. d.short,"apply",{destination=d.id,expectedRevision=o.revision,
                catalogRevision=data.catalogRevision},{{"reason","Текст заявления"}},context)
        end)
    end
    button(parent,"Подчинённые части",function() query("units",{unit=d.id}) end)
    button(parent,"Доступные должности",function() query("positions",{unit=d.id}) end)
    if data.roster then
        button(parent,"Личный состав",function() query("roster",{unit=d.id}) end)
        button(parent,"Состав с подчинёнными",function() query("roster",{unit=d.id,descendants=true}) end)
    end
    if data.inbox then button(parent,"Заявки и согласования",function() query("applications",{unit=d.id}) end) end
end

local function application(parent, a, inbox)
    local snap, plan = a.snapshot, a.transfer_plan
    local status = statuses[a.status_code] or a.status_code
    local caption = "#" .. a.character_id .. "   " .. snap.name .. "   •   " .. (snap.rank or "—") ..
        " / " .. snap.class .. "   •   " .. (a.origin_id or "—") .. " → " .. a.destination_id
    line(parent,caption)
    line(parent,status .. "   •   " .. os.date("%d.%m.%Y %H:%M",tonumber(a.submitted_at)) ..
        "   •   " .. a.body .. (a.decision and ("   /   " .. a.decision) or ""),40,true)
    if a.status_code ~= "Pending" then return end
    local summary = (plan.rank or "Без звания") .. "   /   " .. (plan.position ~= "" and plan.position or "Без должности")
    line(parent,"План: " .. summary .. "   •   Согласовано: " .. (a.release_id and "отправитель " or "") ..
        (a.accept_id and "получатель" or ""),24,true)
    local bar = row(parent)
    local function decide(mode, title)
        button(bar,title,function()
            prompt("resolve",{application=a.application_id, mode=mode, expectedRevision=a.revision},title .. "\n" .. caption .. "\n" .. summary)
        end,mode ~= "approve",170)
    end
    if inbox then decide("approve","Согласовать") decide("reject","Отклонить")
    else decide("withdraw","Отозвать") end
end

local function date(value)
    return value and os.date("%d.%m.%Y  %H:%M",tonumber(value)) or "—"
end

local function badge(parent, path, size)
    local image = parent:Add("DImage")
    image:Dock(LEFT)
    image:SetWide(size)
    image:DockMargin(6,5,6,5)
    image:SetKeepAspect(true)
    image:SetMaterial(ix.militaryDisplay.Insignia(path))
end

local savedRoster
local events = {Rank="Звание", Promote="Повышение", Demote="Понижение", Remove="Снятие звания",
    Unit="Зачисление", Transfer="Перевод", Exclude="Исключение", Position="Должность", Relieve="Снятие должности",
    Appoint="Назначение командиром", Dismiss="Снятие командования", Approved="Одобрение заявки"}

local function profile(parent, data)
    local d = data.card
    local header = row(parent)
    header:SetTall(116)
    if d.model and util.IsValidModel(d.model) then
        local portrait = header:Add("DModelPanel")
        portrait:Dock(LEFT)
        portrait:SetWide(110)
        portrait:SetModel(d.model)
        portrait:SetCamPos(Vector(48,0,61))
        portrait:SetLookAt(Vector(0,0,62))
        portrait:SetFOV(33)
        portrait.LayoutEntity = function() end
    end
    badge(header, d.icon, 44)
    badge(header, d.emblem, 56)
    line(header,"#" .. d.character_id .. "    " .. d.name .. (d.online and "     • В сети" or "     • Офлайн"))
    line(header,(d.title or "Без звания") .. "     /     " .. (d.unit or "Без подразделения"))
    line(header,d.position or "Без должности",24,true)
    if d.revision then
        line(parent,"Класс Helix    " .. (d.class and d.class~="" and d.class or "Нет данных") ..
            (d.online and "" or ("      •      Последнее наблюдение    " .. date(d.observed))))
        line(parent,"В звании с    " .. date(d.rankSince) .. "        /        В подразделении с    " .. date(d.joinedAt),24,true)
    end
    local actions = row(parent)
    if savedRoster then button(actions,"Вернуться к составу",function() query("roster",savedRoster) end,false,175) end
    if d.management then button(actions,"Кадровые действия",function() inspect(d.character_id) end,false,175) end
    button(actions,"Открыть дело по ID",function()
        Derma_StringRequest("Личное дело","ID персонажа Helix","",function(id)
            if tonumber(id) then query("profile",{target=tonumber(id)}) end
        end)
    end,false,165)
    if not d.history then return end
    line(parent,"ИСТОРИЯ СЛУЖБЫ     /     Страница " .. data.page)
    if #d.history==0 then line(parent,"Кадровых изменений пока нет.",24,true) end
    for _, entry in ipairs(d.history) do
        local details = {}
        for _, change in ipairs(entry.changes) do
            local value = change.old and change.new and (change.old .. " → " .. change.new) or change.new or change.old
            details[#details+1] = (events[change.key] or change.key) .. (value and ("    " .. value) or "")
        end
        line(parent,date(entry.time) .. "      " .. table.concat(details,"     •     "))
        if entry.actor then line(parent,entry.actor .. "     /     " .. entry.reason,24,true) end
    end
    local foot = row(parent)
    local function step(delta) query("profile",{target=d.character_id,page=data.page+delta}) end
    if data.page>1 then button(foot,"Назад",function() step(-1) end,false,110) end
    if d.more then button(foot,"Далее",function() step(1) end,false,110) end
end

local function roster(parent, data)
    local opts = current.data or {}
    opts.unit = data.unit
    savedRoster = opts
    local filters, fields = row(parent), {}
    local function field(key, label, width)
        local entry = filters:Add("DTextEntry")
        entry:Dock(LEFT)
        entry:DockMargin(4,5,4,5)
        entry:SetWide(width)
        entry:SetPlaceholderText(label)
        entry:SetText(opts[key] or "")
        fields[key] = entry
    end
    field("search","Имя или ID",165)
    field("rank","ID звания",112)
    field("position","ID должности",124)
    field("class","Класс Helix",120)
    field("unit","ID части",105)
    local controls = row(parent)
    local function choice(list, selected)
        local combo = controls:Add("DComboBox")
        combo:Dock(LEFT)
        combo:DockMargin(4,5,4,5)
        combo:SetWide(155)
        combo:SetSortItems(false)
        for i, label in ipairs(list) do combo:AddChoice(label,nil,selected==i) end
        return combo
    end
    local status = choice({"Любой статус","В сети","Офлайн"},opts.online==nil and 1 or (opts.online and 2 or 3))
    local sort = choice({"По имени","По старшинству"},opts.sort=="level" and 2 or 1)
    local tree = controls:Add("DCheckBoxLabel")
    tree:Dock(LEFT)
    tree:DockMargin(8,11,4,4)
    tree:SetWide(160)
    tree:SetText("С подчинёнными")
    tree:SetChecked(opts.descendants==true)
    local function apply()
        local plan = {descendants=tree:GetChecked(),sort=sort:GetSelectedID()==2 and "level" or "name"}
        local selected = status:GetSelectedID()
        if selected and selected>1 then plan.online = selected==2 end
        for key, entry in pairs(fields) do
            local value = string.Trim(entry:GetValue())
            if value~="" then plan[key] = value end
        end
        query("roster",plan)
    end
    button(controls,"Найти",apply,false,90)
    for _, entry in pairs(fields) do entry.OnEnter = apply end
    line(parent,"Подразделение    " .. data.unit .. "      /      Страница " .. data.page,22,true)
    if #data.entries==0 then line(parent,"По этим условиям никого не найдено.") end
    for _, d in ipairs(data.entries) do
        local bar = row(parent)
        badge(bar,d.icon,30)
        local b = bar:Add("DButton")
        b:Dock(FILL)
        b:SetContentAlignment(4)
        b:SetTextColor(light)
        b.Paint = function(self,w,h)
            if self:IsHovered() then surface.SetDrawColor(green) surface.DrawRect(0,0,w,h) end
        end
        local label = (d.online and "В сети" or "Офлайн") .. "     #" .. d.character_id .. "     " ..
            (d.rank or "—") .. " " .. d.name .. "     /     " .. (d.position or "—") ..
            "     /     " .. (d.class or "—") .. "     /     " .. d.unit
        b:SetText(label)
        b:SetTooltip(label)
        b.DoClick = function() query("profile",{target=d.character_id}) end
    end
    local foot = row(parent)
    if opts.cursor then button(foot,"В начало",apply,false,120) end
    if data.cursor then
        button(foot,"Далее",function()
            local nextPage = table.Copy(opts)
            nextPage.cursor, nextPage.page = data.cursor,data.page+1
            query("roster",nextPage)
        end,false,120)
    end
end

local function show(action, data)
    if IsValid(main) then main:Remove() end
    main = panel(labels[action] .. "    /    " .. data.faction, math.max(930,ScrW()*.7),ScrH()*.82)
    local nav = row(main)
    button(nav,"Подразделения",function() query("units") end,false,152)
    button(nav,"Должности",function() query("positions") end,false,122)
    button(nav,"Мои заявки",function() query("applications") end,false,130)
    button(nav,"Персонаж по ID",function()
        Derma_StringRequest("Управление","ID персонажа Helix","",function(id) inspect(tonumber(id)) end)
    end,false,150)
    if data.manage and (action == "units" or action == "positions") then
        button(nav,"Создать",function() editor(data, action == "positions") end,false,110)
    end
    local body = main:Add("DScrollPanel")
    body:Dock(FILL)
    if action == "profile" then return profile(body,data) end
    if action == "roster" then return roster(body,data) end
    if action == "inspect" then return personnel(body,data) end
    if action == "details" then return details(body,data) end
    line(body,"Страница " .. data.page .. (data.pages and (" / " .. data.pages) or "") ..
        (data.unit and ("    •    " .. data.unit) or ""),24,true)
    if #data.entries == 0 then line(body,"Записей нет.") end
    for _, d in ipairs(data.entries) do
        if action == "applications" then application(body,d,data.unit ~= nil)
        elseif action == "members" then
            local title = "#" .. d.character_id .. "   " .. (d.name or "Офлайн") .. "   /   " ..
                (d.rank_id or "—") .. "   /   " .. d.unit_id .. "   /   " .. (d.position_id or "—")
            if d.name then button(body,title,function() inspect(tonumber(d.character_id)) end)
            else line(body,title) end
        else
            local pos = action == "positions"
            local title = d.abbr .. "    " .. d.name .. "   [" .. d.id .. "]" ..
                (not d.active and "   • Архив" or "") .. (d.commander and ("   • Командир #" .. d.commander) or "")
            line(body,title)
            if pos then
                line(body,d.en .. "  /  " .. (d.unit or d.kind) .. "  /  Уровень от " .. d.minLevel ..
                    "   " .. d.classes .. "   " .. d.description,36,true)
            else
                line(body,d.kind .. "   •   " .. (d.parent or "Корневое подразделение") ..
                    "   •   " .. (d.accepting and "Приём открыт" or "Приём закрыт"),24,true)
            end
            if data.manage or not pos then
                local bar = row(body)
                if not pos then button(bar,"Подробнее",function() query("details",{unit=d.id}) end,false,120) end
                if data.manage then
                    button(bar,"Изменить",function() editor(data,pos,d) end,false,120)
                    local function change(mode, caption)
                        button(bar,caption,function()
                            prompt(pos and "position" or "unit",{id=d.id,mode=mode,expectedRevision=data.catalogRevision},
                                caption .. " • " .. d.name)
                        end,mode=="delete",105)
                    end
                    if d.active then change("archive","В архив") end
                    change("delete","Удалить")
                end
            end
        end
    end
    local foot = row(body)
    local function step(delta)
        query(action,{unit=data.unit, page=data.page+delta, descendants=current.data and current.data.descendants})
    end
    if data.page > 1 then button(foot,"Назад",function() step(-1) end,false,115) end
    if (data.pages and data.page < data.pages) or (not data.pages and #data.entries==10) then
        button(foot,"Далее",function() step(1) end,false,115)
    end
end

net.Receive(channel,function()
    local char, id = LocalPlayer():GetCharacter(), net.ReadUInt(32)
    if not char or id ~= char:GetID() then return end
    clientID = id
    local packet = util.JSONToTable(net.ReadString(),false,true)
    if not packet then return end
    if packet.error then
        return Derma_Message(errors[packet.error] or ("Операция не выполнена (" .. packet.error .. ")."),"MPS","Закрыть")
    end
    if packet.write then
        notification.AddLegacy(packet.result.pending and "Ожидает согласования" or "Изменения сохранены",NOTIFY_GENERIC,3)
        query("units")
        return
    end
    if packet.opening then current, savedRoster = nil, nil end
    if not current or current.action ~= packet.action then current = {action=packet.action} end
    show(packet.action,packet.result)
end)

function PLUGIN:CharacterLoaded()
    for window in pairs(modals) do if IsValid(window) then window:Remove() end end
    clientID, current, savedRoster = nil, nil, nil
    if ix.militaryDisplay.CloseRanks then ix.militaryDisplay.CloseRanks() end
end
