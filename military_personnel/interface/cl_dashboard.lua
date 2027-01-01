local ui,t = ix.militaryUI,ix.militaryTheme
local px=ui.Scale
local function band(parent,height)
    local box=ui.Panel(parent,TOP,t.panel,height or 46)
    box:DockMargin(px(4),px(4),px(4),px(4))
    box:DockPadding(px(6),0,px(6),0)
    return box
end

local function heading(parent,text)
    ui.Label(parent,text,"MPS.Small",t.muted,22)
end

local function statusCard(parent,label,value,detail)
    local box=band(parent,66)
    box:SetTooltip(value .. (detail and ("   /   " .. detail) or ""))
    local title=box:Add("DLabel")
    title:Dock(LEFT)
    title:SetWide(px(182))
    title:DockMargin(px(12),0,0,0)
    title:SetFont("MPS.Body")
    title:SetTextColor(t.muted)
    title:SetText(label)
    local valueLabel=box:Add("DLabel")
    valueLabel:Dock(FILL)
    valueLabel:SetFont("MPS.Value")
    valueLabel:SetTextColor(t.text)
    valueLabel:SetText(value)
    if detail then
        local right=box:Add("DLabel")
        right:SetZPos(-1)
        right:Dock(RIGHT)
        right:SetWide(px(162))
        right:SetFont("MPS.Small")
        right:SetTextColor(t.muted)
        right:SetText(detail)
    end
end

local function overview(d)
    ui.Permissions(d)
    local body=ui.Render("overview")
    local banner=band(body,100)
    local badge=banner:Add("DImage")
    badge:Dock(LEFT)
    badge:DockMargin(px(15),px(20),px(15),px(20))
    badge:SetWide(px(60))
    badge:SetKeepAspect(true)
    badge:SetMaterial(ix.militaryDisplay.Insignia(d.icon))
    ui.Label(banner,d.own.name,"MPS.Title",t.text,45)
    ui.Label(banner,"#" .. d.characterID .. "     /     " .. d.faction .. "     /     " ..
        (d.own.class~="" and d.own.class or "Класс не назначен"),"MPS.Body",t.muted)
    heading(body,"ТЕКУЩЕЕ НАЗНАЧЕНИЕ")
    local function since(timestamp) return timestamp and os.date("с %d.%m.%Y",timestamp) end
    statusCard(body,"Воинское звание",d.rankName or "Без звания",since(d.since))
    statusCard(body,"Подразделение",d.unitName or "Не зачислен",since(d.joined))
    statusCard(body,"Должность",d.positionName or "Не назначена")
    heading(body,"БЫСТРЫЙ ДОСТУП")
    local bar=band(body,42)
    ui.Button(bar,"Личное дело",function() ui.Go("profile") end,142)
    ui.Button(bar,"Подразделения",function() ui.Go("tree") end,154)
    ui.Button(bar,"В ожидании  ·  " .. d.pending,function() ui.Go("applications") end,170)
end
ui.pages.overview=function(opts)
    if opts.initial then return overview(ui.Session().data) end
    ui.Query("overview",{},overview)
end

local function target(mode,rank)
    ui.Prompt("Кадровое действие","ID персонажа Helix","",function(raw)
        local id=tonumber(raw)
        if not id or id<1 or id>4294967295 or id%1~=0 then return ui.Status("Некорректный ID.",true) end
        ui.Go(rank and "ranks" or "inspect",{target=id,mode=mode})
    end)
end

ui.pages.administration=function()
    ui.Query("overview",{},function(data)
        ui.Permissions(data)
        local a=data.access
        if not a.administration then overview(data) return ui.Status(ui.errors.DENIED,true) end
        local body=ui.Render("administration")
        heading(body,"КАДРОВЫЕ ОПЕРАЦИИ")
        local count=0
        local function item(allowed,caption,fn)
            if not allowed then return end
            count=count+1
            ui.Button(body,caption,fn)
        end
        item(a.rank,"Присвоить звание",function() target("assign",true) end)
        item(a.transfer,"Оформить перевод",function() target("transfer") end)
        item(a.position,"Изменить должность",function() target("position") end)
        item(a.appoint,"Изменить командование",function() target("appoint") end)
        item(a.review,"Заявки и согласования",function() ui.Go("applications") end)
        item(a.roster,"Управление личным составом",function() ui.Go("roster") end)
        if count==0 then ui.Label(body,"Нет доступных кадровых операций.") end
        if a.ranks or a.units or a.positions or a.audit or a.settings then
            heading(body,"СПРАВОЧНИКИ И КОНТРОЛЬ")
            item(a.ranks,"Управление званиями",function() ui.Go("ranks") end)
            item(a.units,"Структура подразделений",function() ui.Go("tree") end)
            item(a.positions,"Штатные должности",function() ui.Go("positions") end)
            item(a.audit,"Кадровый журнал",function() ui.Go("audit") end)
            item(a.settings,"Настройки сервера",function() ui.Go("settings") end)
        end
    end)
end

local settings={
    {"unitDepth","Уровни вложенности подразделений"},
    {"pageSize","Максимум строк состава на странице"},
    {"applicationLifetimeDays","Срок заявки в днях (0 отключает срок)"}
}

local function change(key,title,row)
    ui.Prompt(title,"Новое значение от " .. row.min .. " до " .. row.max,tostring(row.value),function(raw)
        local value=tonumber(raw)
        if not value or value%1~=0 or value<row.min or value>row.max then return ui.Status(ui.errors.INVALID,true) end
        if value==row.value then return ui.Status("Значение не изменилось.") end
        ui.Prompt(title,"Причина изменения","",function(reason)
            if not reason:find("%S") then return ui.Status("Укажите причину.",true) end
            ui.Confirm(title .. "\n" .. row.value .. " → " .. value .. "\n" .. reason,
                "Настройки сервера","Сохранить",function()
                    local plan={key=key,value=value,expectedRevision=row.revision,reason=reason,
                        requestID=util.SHA256(key .. SysTime() .. math.random())}
                    ui.Query("configure",plan,function() ui.Go("settings") end,true)
                end,"Отмена")
        end)
    end)
end

ui.pages.settings=function()
    local body=ui.Render("settings")
    heading(body,"ЛИЧНЫЕ НАСТРОЙКИ")
    for _,pair in ipairs({{"tooltip","Звание при наведении"},{"scoreboard","Звание в таблице игроков"}}) do
        local key,title=unpack(pair)
        local box=band(body)
        local flag=box:Add("DCheckBoxLabel")
        flag:Dock(LEFT)
        flag:DockMargin(px(12),px(14),0,0)
        flag:SetWide(px(440))
        flag:SetText(title)
        flag:SetFont("MPS.Body")
        flag:SetChecked(ix.militaryDisplay.config[key])
        flag.OnChange=function(_,value)
            ix.militaryDisplay.config[key]=value
            cookie.Set("mps." .. key,value and "1" or "0")
        end
    end
    if not ui.Session().data.access.settings then return end
    ui.Query("settings",{},function(result)
        heading(body,"НАСТРОЙКИ СЕРВЕРА")
        for _,pair in ipairs(settings) do
            local key,title=unpack(pair)
            local row=result[key]
            local box=band(body)
            local edit=ui.Button(box,"Изменить",function() change(key,title,row) end,115)
            edit:Dock(RIGHT)
            ui.Label(box,title .. "     ·     " .. row.value,"MPS.Body",t.text,36)
        end
    end)
end

local function dateFilter(raw)
    local day,month,year=raw:match("^(%d%d)%.(%d%d)%.(%d%d%d%d)$")
    if not year or tonumber(year)<1971 or tonumber(year)>2100 then return end
    local spec={year=tonumber(year),month=tonumber(month),day=tonumber(day),hour=0,min=0,sec=0}
    local stamp=os.time(spec)
    if not stamp or os.date("%d.%m.%Y",stamp)~=raw then return end
    spec.day=spec.day+1
    spec.isdst=nil
    return stamp,os.time(spec)
end

ui.pages.audit=function(opts)
    local filter=table.Copy(opts)
    filter.day=nil
    ui.Query("audit",filter,function(data)
        local body=ui.Render("history","Кадровый журнал")
        local bar=band(body)
        local fields={}
        for _,spec in ipairs({{"search","Имя или причина",181},{"kind","Тип события",152},
            {"characterID","ID",83},{"day","ДД.ММ.ГГГГ",118}}) do
            local f=bar:Add("DTextEntry")
            f:Dock(LEFT)
            f:DockMargin(px(3),px(7),px(3),px(7))
            f:SetWide(px(spec[3]))
            f:SetPlaceholderText(spec[2])
            f:SetText(tostring(opts[spec[1]] or ""))
            fields[spec[1]]=f
        end
        local function apply()
            local nextOpts={}
            for key,field in pairs(fields) do
                local value=string.Trim(field:GetValue())
                if value~="" then nextOpts[key]=value end
            end
            if nextOpts.day then
                nextOpts.from,nextOpts.to=dateFilter(nextOpts.day)
                if not nextOpts.from then return ui.Status("Проверьте дату.",true) end
            end
            if nextOpts.characterID then
                nextOpts.characterID=tonumber(nextOpts.characterID)
                if not nextOpts.characterID then return ui.Status("Проверьте ID.",true) end
            end
            ui.Go("audit",nextOpts)
        end
        for _,f in pairs(fields) do f.OnEnter=apply end
        ui.Button(bar,"Найти",apply,90)
        if #data.entries==0 then ui.Label(body,"Событий по этим условиям нет.") end
        for _,e in ipairs(data.entries) do
            local when=os.date("%d.%m.%Y  %H:%M",tonumber(e.occurred_at))
            local title=when .. "    /    " .. e.event_type .. "    /    " .. e.actor_name ..
                (e.target_name and (" → " .. e.target_name) or "")
            local b=ui.Button(body,title,function()
                local info=ui.Track(vgui.Create("DFrame"))
                info:SetSize(math.min(ScrW()*.8,px(720)),ScrH()*.68)
                info:Center()
                info:SetTitle("MPS    /    " .. e.event_type)
                info:MakePopup()
                local scroll=info:Add("DScrollPanel")
                scroll:Dock(FILL)
                for _,line in ipairs({title,"ID события   " .. e.event_id,"Инициатор   #" .. e.actor_id,
                    "Цель   " .. (e.target_id or "—"),"Объект   " .. e.subject,"Причина   " .. e.reason,
                    "До изменения   " .. (e.before_value or "—"),"После изменения   " .. (e.after_value or "—")}) do
                    ui.Label(scroll,line)
                end
            end)
            b:SetTooltip(title .. "\n" .. e.reason)
        end
        local foot=band(body)
        ui.Button(foot,"Сбросить фильтры",function() ui.Go("audit") end,163)
        if opts.beforeID then ui.Button(foot,"В начало",apply,115) end
        if data.more then
            ui.Button(foot,"Далее",function()
                local last=data.entries[#data.entries]
                local nextOpts=table.Copy(opts)
                nextOpts.beforeID,nextOpts.beforeTime=last.event_id,tonumber(last.occurred_at)
                ui.Go("audit",nextOpts)
            end,110)
        end
    end)
end
