local commands = ix.command.list
local key = "MilitaryRanks"
if commands.militaryranks and not commands.militaryranks.mpsRanks then key = "MPSRanks" end
if not commands[key:lower()] or commands[key:lower()].mpsRanks then
    ix.command.Add(key, {
        mpsRanks = true,
        description = "Открыть справочник воинских званий своей фракции.",
        OnCheckAccess = function(_, client) return IsValid(client) and client:GetCharacter() ~= nil end,
        OnRun = function(_, client)
            if SERVER and ix.military and ix.military.openRanks then ix.military.openRanks(client) end
        end
    })
end
