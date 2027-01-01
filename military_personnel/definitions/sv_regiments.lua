-- Keys are Helix faction uniqueIDs. The tree and positions are seeded together once.
local command = "roster,review,release,accept,position,exclude,delegate,rank,chat"
ix.military.regimentSeeds = {
    usarmy = {
        units = {
            {id="hq", name="47th Meridian Brigade", short="Meridian", abbr="47MB",
                kind="Headquarters", inherit=true, actions=command},
            {id="alpha", name="Alpha Company", short="Alpha", abbr="A", kind="Company",
                parent="hq", accepting=true, inherit=true, actions=command},
            {id="a1", name="1st Platoon", short="1st Platoon", abbr="A1", kind="Platoon",
                parent="alpha", accepting=true, actions="roster,review,release,accept,chat"},
            {id="bravo", name="Bravo Company", short="Bravo", abbr="B", kind="Company",
                parent="hq", accepting=true, inherit=true, actions=command}
        },
        positions = {
            {id="xo", name="Заместитель командира", en="Executive Officer", abbr="XO", kind="Company",
                minLevel=30, actions="roster,review,release,accept,chat"},
            {id="rifleman", name="Стрелок", en="Rifleman", abbr="RFL", kind="Company"},
            {id="medic", name="Боевой медик", en="Combat Medic", abbr="MED", unit="alpha", classes="medic"}
        }
    }
}
