-- Map the example to your Helix faction uniqueID. An absent faction is skipped.
-- Imported once, then only through an explicit preview and confirmation.
ix.military.rankSeeds = {
    usarmy = {
        default = "pvt",
        ranks = {
            {id = "pvt", ru = "Рядовой", en = "Private", abbr = "PVT", level = 10,
                category = "Enlisted", color = "#ABC18A", icon = "icon16/award_star_bronze_1.png",
                description = "Начальное звание 47-й бригады Meridian.", permissions = "item.radio"},
            {id = "sgt", ru = "Сержант", en = "Sergeant", abbr = "SGT", level = 30,
                category = "NCO", color = "#B8CB9F", icon = "icon16/award_star_silver_1.png",
                permissions = "item.radio,equipment.field_kit"},
            {id = "ssg", ru = "Штаб-сержант", en = "Staff Sergeant", abbr = "SSG", level = 40,
                category = "NCO", color = "#CBDDB2", icon = "icon16/award_star_silver_2.png",
                permissions = "item.radio,room.briefing,vehicle.transport"},
            {id = "cpt", ru = "Капитан", en = "Captain", abbr = "CPT", level = 70,
                category = "Officer", color = "#E8C979", icon = "icon16/award_star_gold_1.png",
                permissions = "item.radio,room.briefing,vehicle.transport,personnel.roster,command.radio"}
        }
    }
}
