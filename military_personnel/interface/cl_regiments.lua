local channel = "ixMPS.Regiments"
local ui,theme=ix.militaryUI,ix.militaryTheme
local px=ui.Scale
local bg,surfaceColor,light,muted=theme.bg,theme.panel,theme.text,theme.muted
local green,hover,red=theme.accent,theme.hover,theme.warning
local current,clientID,show,lastTree
local modals = setmetatable({}, {__mode="k"})
local labels = {tree="Подразделения",history="История службы",profile="Личное дело", roster="Личный состав", positions="Должности", applications="Заявки",
    inspect="Управление военнослужащим", details="Подразделение"}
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

local function query(action,data)
    if not ui.Live() then return end
    local intent={action=action,data=data or {}}
    local queryName=action=="history" and "profile" or action
    return ui.Send(channel,{action=queryName,data=intent.data},function(packet)
        current=intent
        clientID=ui.Session().id
        show(action,packet.result)
    end,errors)
end

local function send(action,data)
    local before=current
    return ui.Send(channel,{action=action,data=data,write=true},function(packet)
        notification.AddLegacy(packet.result.pending and "Ожидает согласования" or "Изменения сохранены",NOTIFY_GENERIC,3)
        if action=="apply" then return query("applications") end
        if action=="transfer" or action=="personnel" then
            return ui.Go("overview")
        end
        query(before.action,before.data)
    end,errors)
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
    l:SetFont("MPS.Body")
    l:SetTextColor(secondary and muted or light)
    l:SetText(message or "")
    l:SetWrap(true)
    l:SetTall(px(height or 24))
    l:SetAutoStretchVertical(true)
    return l
end

local function button(parent, title, fn, danger, width)
    local b = parent:Add("DButton")
    b:Dock(width and LEFT or TOP)
    b:DockMargin(4,4,4,4)
    b:SetSize(px(width or 120),px(32))
    b:SetFont("MPS.Small")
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
    box:SetTall(px(44))
    box:SetBackgroundColor(surfaceColor)
    return box
end

local function confirm(action, data, title, reason, dialog)
    if not reason:find("%S") then return Derma_Message("Укажите причину или текст заявления.", "MPS", "Закрыть") end
    local owner = clientID
    data.reason = reason
    data.requestID = util.SHA256(SysTime() .. ":" .. math.random() .. ":" .. reason)
    ui.Confirm(title .. "\n" .. reason, "Проверка данных", "Подтвердить", function()
        if owner == clientID and send(action,data) and IsValid(dialog) then dialog:Close() end
    end, "Отмена")
end

local function prompt(action, data, title)
    local owner = clientID
    ui.Prompt("Кадровое решение", title .. "\nПричина", "", function(reason)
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
        local key, caption, value, kind = spec[1],spec[2],spec[3],spec[4]
        if kind=="choice" then
            line(scroll,caption)
            local picker=scroll:Add("DComboBox")
            picker:Dock(TOP)
            picker:DockMargin(8,0,8,4)
            picker:SetTall(px(32))
            picker:SetSortItems(false)
            local selection=value
            for _,option in ipairs(spec[5]) do picker:AddChoice(option[1],option[2],option[2]==value) end
            picker.OnSelect=function(_,_,_,v) selection=v end
            read[key]=function() return selection end
        elseif kind == "check" then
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
        if action=="personnel" then
            summary=title .. "\n" .. context .. "\n" .. (data.position or data.action or "")
            if data.position=="" then summary=summary .. "Снять должность" end
        elseif action=="unit" or action=="position" then
            summary=title .. "\n" .. data.name .. "   /   " .. data.id
        end
        if action == "transfer" then
            summary = summary .. "\n" .. context .. "\nНазначение: " .. data.destination ..
                "   •   " .. ({keep="сохранить",set="назначить",remove="снять"})[data.rankMode] .. " " .. (data.rank or "") .. "\nДолжность: " ..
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
    local requested=current.data.mode
    local function operation(mode,caption,fn)
        button(parent,caption,fn)
        if requested==mode then fn() end
    end
    if requested and not rights[requested] then ui.Status(ui.errors.DENIED,true) end
    if rights.transfer then
        local t = plan()
        t.rankRevision = data.rankRevision
        local fields = {{"destination","ID нового подразделения"},
            {"rankMode","Решение по званию","keep","choice",{
                {"Сохранить звание","keep"},{"Изменить звание","set"},{"Снять звание","remove"}}},
            {"rank","ID нового звания для set",nil,"optional"},
            {"position","ID должности, пусто — сохранить при совместимости, минус — снять",nil,"optional"}}
        if rights.override then fields[#fields+1] = {"override","Исключение из иерархии",false,"check"} end
        fields[#fields+1] = {"reason","Причина перевода"}
        operation("transfer","Перевести или зачислить",function() form("Перевод","transfer",t,fields,summary) end)
    end
    if not p.unit_id then
        line(parent,"Должность и командование доступны после зачисления в подразделение.",24,true)
        return
    end
    if rights.position then
        operation("position","Назначить или снять должность",function()
            form("Должность","personnel",plan("position"),{{"position","ID должности, пусто — снять"},{"reason","Причина"}},summary)
        end)
    end
    if rights.appoint then
        local caption = data.commander and "Снять с командования" or "Назначить командиром"
        operation("appoint",caption,function() prompt("personnel",plan(data.commander and "dismiss" or "appoint"),caption .. " • " .. summary) end)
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
    button(parent,"К дереву подразделений",function() query("tree",lastTree) end)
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
    if inbox and a.character_id==clientID then return end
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
    if current.action~="history" then
        local header = row(parent)
        header:SetTall(px(122))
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
        local access=ui.Session().data.access
        if d.management and (access.position or access.appoint or access.transfer or access.exclude or access.delegate) then button(actions,"Кадровые действия",function() inspect(d.character_id) end,false,175) end
        button(actions,"Открыть дело по ID",function()
            ui.Prompt("Личное дело","ID персонажа Helix","",function(id)
                if tonumber(id) then query("profile",{target=tonumber(id)}) end
            end)
        end,false,165)
    else
        local actions=row(parent)
        button(actions,"Моя история",function() query("history") end,false,140)
        if ui.Session().data.access.audit then
            button(actions,"Кадровый журнал",function() ui.Go("audit") end,false,164)
        end
        line(parent,d.name .. "   /   #" .. d.character_id)
    end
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
    local function step(delta) query(current.action,{target=d.character_id,page=data.page+delta}) end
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
        entry:SetWide(px(width))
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
        combo:SetWide(px(155))
        combo:SetSortItems(false)
        for i, label in ipairs(list) do combo:AddChoice(label,nil,selected==i) end
        return combo
    end
    local status = choice({"Любой статус","В сети","Офлайн"},opts.online==nil and 1 or (opts.online and 2 or 3))
    local sort = choice({"По имени","По старшинству"},opts.sort=="level" and 2 or 1)
    local tree = controls:Add("DCheckBoxLabel")
    tree:Dock(LEFT)
    tree:DockMargin(8,11,4,4)
    tree:SetWide(px(160))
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
    local function personRow(d)
        local bar=row(parent)
        local cells=d and {"#" .. d.character_id,(d.rank or "—") .. "  " .. d.name,d.unit,d.position or "—",
            d.class and d.class~="" and d.class or "—",d.online and "В сети" or "Офлайн"}
            or {"ID","ЗВАНИЕ И ИМЯ","ЧАСТЬ","ДОЛЖНОСТЬ","КЛАСС","СТАТУС"}
        local widths={.09,.27,.19,.18,.14,.13}
        local parts={}
        local b=bar:Add("DButton")
        b:Dock(FILL)
        b:SetText("")
        b.Paint=function(self,w,h)
            if d and self:IsHovered() then surface.SetDrawColor(green) surface.DrawRect(0,0,w,h) end
        end
        if d then
            b:SetTooltip(table.concat(cells,"   /   "))
            b.DoClick=function() query("profile",{target=d.character_id}) end
        end
        local icon=b:Add("DImage")
        icon:SetMouseInputEnabled(false)
        icon:SetVisible(d~=nil)
        if d then icon:SetMaterial(ix.militaryDisplay.Insignia(d.icon)) end
        for i,value in ipairs(cells) do
            local l=b:Add("DLabel")
            l:SetMouseInputEnabled(false)
            l:SetText(value)
            l:SetFont("MPS.Small")
            l:SetTextColor(not d and muted or i==6 and (d.online and theme.text or muted) or light)
            parts[i]=l
        end
        b.PerformLayout=function(_,w,h)
            icon:SetSize(px(22),px(22))
            icon:SetPos(4,(h-px(22))/2)
            local left=px(32)
            for i,l in ipairs(parts) do
                local width=math.floor((w-px(32))*widths[i])
                l:SetPos(left,0)
                l:SetSize(width-4,h)
                left=left+width
            end
        end
    end
    personRow()
    for _,d in ipairs(data.entries) do personRow(d) end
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

show=function(action, data)
    local key=({details="tree",units="tree",inspect="roster"})[action] or action
    local body=ui.Render(key,labels[action])
    local access=ui.Session().data.access
    if action=="tree" or action=="applications" or (action=="positions" and data.manage)
        or (action=="roster" and (access.transfer or access.position or access.appoint)) then
        local nav=row(body)
        if data.manage then
            button(nav,"Создать",function() editor(data,action=="positions") end,false,104)
        end
        if action=="tree" then
            lastTree=current.data
            local input=nav:Add("DTextEntry")
            input:Dock(LEFT)
            input:SetWide(px(200))
            input:DockMargin(4,5,4,5)
            input:SetPlaceholderText("Название, ID или код")
            input:SetText(current.data.search or "")
            input.OnEnter=function()
                local value=string.Trim(input:GetValue())
                query("tree",{search=value~="" and value or nil})
            end
            button(nav,"Найти",input.OnEnter,false,85)
            button(nav,"Свернуть всё",function() query("tree") end,false,112)
        end
        if action=="applications" then
            button(nav,"Мои заявки",function() query("applications") end,false,125)
            if access.review then
                button(nav,"На согласование",function()
                    ui.Prompt("Входящие заявки","ID подразделения",data.own.unit or "",function(id)
                        query("applications",{unit=string.Trim(id)})
                    end)
                end,false,157)
            end
            button(nav,"Подать заявку",function() query("tree") end,false,130)
        elseif access.transfer or access.position or access.appoint then
            button(nav,"Персонаж по ID",function()
                ui.Prompt("Управление","ID персонажа Helix","",function(id)
                    if tonumber(id) then inspect(tonumber(id)) end
                end)
            end,false,145)
        end
    end
    if action == "profile" or action=="history" then return profile(body,data) end
    if action == "roster" then return roster(body,data) end
    if action == "inspect" then return personnel(body,data) end
    if action == "details" then return details(body,data) end
    line(body,"Страница " .. data.page .. (data.pages and (" / " .. data.pages) or "") ..
        (data.unit and ("    •    " .. data.unit) or ""),24,true)
    if #data.entries == 0 then line(body,"Записей нет.") end
    for _, d in ipairs(data.entries) do
        if action == "applications" then application(body,d,data.unit ~= nil)
        elseif action=="tree" then
            local treeRow=row(body)
            local indent=px(math.min(6,d.depth)*19)
            treeRow:DockMargin(4+indent,4,4,0)
            local expanded=current.data.expanded or {}
            local open=false
            local nextIDs={}
            for _,id in ipairs(expanded) do
                if id==d.id then open=true else nextIDs[#nextIDs+1]=id end
            end
            if d.branch and not current.data.search then
                button(treeRow,open and "−" or "+",function()
                    if not open then nextIDs[#nextIDs+1]=d.id end
                    query("tree",{expanded=nextIDs,page=data.page})
                end,false,36)
            end
            badge(treeRow,d.icon,26)
            local name=treeRow:Add("DButton")
            name:Dock(FILL)
            name:SetContentAlignment(4)
            name:SetFont("MPS.Body")
            name:SetTextColor(d.active and light or muted)
            name:SetText(d.abbr .. "    " .. d.name .. "    /    " .. d.id ..
                (d.commander and ("    •    Командир #" .. d.commander) or "") ..
                (not d.active and "    •    Архив" or ""))
            name:SetTooltip(d.name .. "    /    " .. (d.parent or "Корневое подразделение"))
            name.Paint=function(self,w,h)
                if self:IsHovered() then surface.SetDrawColor(green) surface.DrawRect(0,0,w,h) end
            end
            name.DoClick=function() query("details",{unit=d.id}) end
            if data.manage then
                local bar=row(body)
                bar:DockMargin(4+indent,0,4,4)
                button(bar,"Изменить",function() editor(data,false,d) end,false,115)
                local function change(mode,title)
                    prompt("unit",{id=d.id,mode=mode,expectedRevision=data.catalogRevision},title .. " • " .. d.name)
                end
                if d.active then button(bar,"В архив",function() change("archive","Архивировать") end,false,110) end
                button(bar,"Удалить",function() change("delete","Удалить") end,true,103)
            end
        elseif action=="positions" then
            line(body,d.abbr .. "    " .. d.name .. "   [" .. d.id .. "]" .. (not d.active and "   • Архив" or ""))
            line(body,d.en .. "  /  " .. (d.unit or d.kind) .. "  /  Уровень от " .. d.minLevel ..
                "   " .. d.classes .. "   " .. d.description,36,true)
            if data.manage then
                local bar=row(body)
                button(bar,"Изменить",function() editor(data,true,d) end,false,120)
                local function change(mode,title)
                    prompt("position",{id=d.id,mode=mode,expectedRevision=data.catalogRevision},title .. " • " .. d.name)
                end
                if d.active then button(bar,"В архив",function() change("archive","Архивировать") end,false,110) end
                button(bar,"Удалить",function() change("delete","Удалить") end,true,103)
            end
        end
    end
    local foot = row(body)
    local function step(delta)
        local opts=table.Copy(current.data)
        opts.page=data.page+delta
        query(action,opts)
    end
    if data.page > 1 then button(foot,"Назад",function() step(-1) end,false,115) end
    if (data.pages and data.page < data.pages) or (not data.pages and #data.entries==10) then
        button(foot,"Далее",function() step(1) end,false,115)
    end
end

for _,action in ipairs({"tree","roster","applications","positions","profile","inspect","history"}) do
    ui.pages[action]=function(opts) query(action,opts) end
end

function ui.ClearRegiments()
    for window in pairs(modals) do if IsValid(window) then window:Remove() end end
    clientID,current,savedRoster,lastTree=nil,nil,nil,nil
end
