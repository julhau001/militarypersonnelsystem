local channel = "ixMPS.Open"
if SERVER then util.AddNetworkString(channel) end

-- Commands convey only an opening intent. No command directly mutates a record.
local function register(name,action,description,requiresID)
    local function occupied(key)
        local existing = ix.command.list[key:lower()]
        return existing and not (existing.mpsMenu or existing.mpsRanks or existing.mpsRegiments)
    end
    if occupied(name) then name = name=="MPS" and "MilitaryMenu" or "MPS" .. name:sub(9) end
    if occupied(name) then return end
    ix.command.Add(name,{
        mpsMenu=true,description=description,
        arguments=requiresID and {ix.type.number} or nil,
        argumentNames=requiresID and {"ID"} or nil,
        OnCheckAccess=function(_,client) return IsValid(client) and client:GetCharacter()~=nil end,
        OnRun=function(_,client,id)
            if not SERVER or not ix.military then return end
            local ctx=ix.military.session(client)
            if not ctx or (requiresID and not ix.military.rs.number(id,1,4294967295)) then return end
            net.Start(channel)
            net.WriteUInt(ctx.id,32)
            net.WriteString(action)
            net.WriteUInt(requiresID and id or 0,32)
            net.Send(client)
        end
    })
end
register("MPS","overview","Открыть кадровое меню")
register("MilitaryProfile","profile","Моё личное дело")
register("MilitaryPersonnel","roster","Личный состав")
register("MilitaryRanks","ranks","Справочник званий")
register("MilitaryRegiments","tree","Дерево подразделений")
register("MilitaryPositions","positions","Справочник должностей")
register("MilitaryApplications","applications","Заявки и согласования")
register("MilitaryHistory","history","История кадровых изменений")
register("MilitaryPromote","promote","Повысить персонажа по ID",true)
register("MilitaryDemote","demote","Понизить персонажа по ID",true)
register("MilitarySetRank","assign","Назначить звание по ID",true)
register("MilitaryTransfer","transfer","Оформить перевод по ID",true)
register("MilitarySetPosition","position","Изменить должность по ID",true)
register("MilitarySetCommander","appoint","Назначить или снять командира по ID",true)
