local function register(name, action, description)
    local existing = ix.command.list[name:lower()]
    if existing and not existing.mpsRegiments then name = "MPS" .. name:sub(9) end
    existing = ix.command.list[name:lower()]
    if existing and not existing.mpsRegiments then return end
    ix.command.Add(name, {
        mpsRegiments = true, description = description,
        OnCheckAccess = function(_, client) return IsValid(client) and client:GetCharacter() ~= nil end,
        OnRun = function(_, client)
            if SERVER and ix.military and ix.military.openRegiments then ix.military.openRegiments(client, action) end
        end
    })
end
register("MilitaryRegiments", "units", "Подразделения и кадровые операции")
register("MilitaryApplications", "applications", "Мои заявки")
register("MilitaryPositions", "positions", "Справочник должностей")
register("MilitaryProfile", "profile", "Моё личное дело и история назначений")
register("MilitaryPersonnel", "roster", "Список личного состава")
register("MilitaryHistory", "profile", "Моя кадровая история")
