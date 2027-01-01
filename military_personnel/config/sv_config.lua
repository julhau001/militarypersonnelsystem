ix.military.config = {
    queueLimit = 64,
    databaseTimeout = 15,
    permissionTimeout = 4,
    -- Only these numeric settings can be edited through the core API.
    settings = {
        unitDepth = {default = 12, min = 1, max = 64},
        pageSize = {default = 50, min = 1, max = 50},
        applicationLifetimeDays = {default = 14, min = 0, max = 365}
    }
}

ix.military.config.regiments = {
    dualApproval = true,     -- permit two separate signers, otherwise require both scopes at once
    distinctSigners = false, -- require two different characters even for an administrator
    allowRankRemoval = true,
    cooldown = 30,
    pendingLimit = 5,
    delegationHours = 24,
    transferDays = 7,
    factions = {
        -- usarmy = {distinctSigners = true, allowRankRemoval = false}
    }
}

ix.military.config.chat = {
    unit = {enabled=true, descendants=false},
    command = {enabled=true, descendants=false},
    maxLength = 200, cooldown = 2
}
