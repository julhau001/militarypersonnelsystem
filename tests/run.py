"""Run the real Lua plugin against SQLite or a disposable local MySQL database."""
import hashlib
import json
import os
from pathlib import Path
import secrets
import sqlite3
import zipfile

from lupa.luajit21 import LuaRuntime, lua_type

root = Path(__file__).resolve().parents[1]
lua = LuaRuntime(unpack_returned_tuples=True)
g = lua.globals()
g.adapter = "mysqloo" if os.getenv("MPS_TEST_MYSQL_PORT") else "sqlite"
remote = g.adapter == "mysqloo"
if remote:
    import pymysql
    conn = pymysql.connect(host="127.0.0.1", port=int(os.environ["MPS_TEST_MYSQL_PORT"]),
                           user=os.environ["MPS_TEST_USER"], password=os.environ["MPS_TEST_PASSWORD"],
                           charset="utf8mb4", autocommit=True)
    name = "mps_test_" + secrets.token_hex(8)
    conn.cursor().execute("CREATE DATABASE " + name)
    conn.select_db(name)
    print("MySQL", conn.get_server_info(), flush=True)
else:
    conn = sqlite3.connect(":memory:", isolation_level=None)
    print("SQLite", sqlite3.sqlite_version, flush=True)


def query(statement):
    cur = conn.cursor()
    try:
        cur.execute(statement)
        if not cur.description:
            return None
        keys = [col[0] for col in cur.description]
        return lua.table_from([lua.table_from(dict(zip(keys, row))) for row in cur.fetchall()])
    except Exception as exc:
        if not g.expectedFailure:
            print(statement, exc, flush=True)
        return False
    finally:
        cur.close()


def load(path):
    lua.execute((root / "military_personnel" / path).read_text(), name="@" + path)


def unpack(value):
    if lua_type(value) != "table":
        return value
    if len(value):
        return [unpack(value[i+1]) for i in range(len(value))]
    return {k: unpack(v) for k, v in value.items()}


g.encodeJSON = lambda obj: json.dumps(unpack(obj), ensure_ascii=False)
g.decodeJSON = lambda raw: lua.table_from(json.loads(raw), recursive=True)
g.include = load
g.executeSQL = query
g.sha = lambda value: hashlib.sha256(value.encode()).hexdigest()
g.length = len
try:
    lua.execute((root / "tests/harness.lua").read_text(), name="@harness.lua")
    g.testRanks = lambda: lua.execute((root / "tests/ranks.lua").read_text(), name="@ranks.lua")
    g.testRegiments = lambda: lua.execute((root / "tests/regiments.lua").read_text(), name="@regiments.lua")
    g.testPersonnel = lambda: lua.execute((root / "tests/personnel.lua").read_text(), name="@personnel.lua")
    g.testMenu = lambda: lua.execute((root / "tests/menu.lua").read_text(), name="@menu.lua")
    if os.getenv("MPS_TEST_CAMI"):
        g.CAMISource = Path(os.environ["MPS_TEST_CAMI"]).read_text()
    if os.getenv("MPS_TEST_STAGE4") or os.getenv("MPS_TEST_STAGE5"):
        stage = 5 if os.getenv("MPS_TEST_STAGE5") else 4
        g.oldMigrationCount = stage - 1
        with zipfile.ZipFile(os.environ[f"MPS_TEST_STAGE{stage}"]) as archive:
            g.include = lambda path: lua.execute(archive.read("military_personnel/" + path), name="@" + path)
            lua.execute("""
                ix.faction.indices[1].uniqueID = "usarmy"
                local old = boot()
                assert(old.state == "ready" and countRows("migrations") == oldMigrationCount)
                run(function(cb) old.personnel.Get(actor, char.id, cb) end)
                legacyEvents = countRows("events")
            """)
        g.include = load
        lua.execute("""
            local updated = boot()
            assert(updated.state == "ready" and countRows("migrations") == 4)
            local p = run(function(cb) updated.personnel.Get(actor, char.id, cb) end)
            assert(p.revision == 1 and p.rankID == "pvt" and countRows("notices") == 0)
            assert(boot().state == "ready" and countRows("events") == legacyEvents)
            print("PASS upgrade from stage " .. (oldMigrationCount+1) .. ", no retroactive notifications or repeated seed")
        """)
    elif os.getenv("MPS_TEST_STAGE3"):
        with zipfile.ZipFile(os.environ["MPS_TEST_STAGE3"]) as archive:
            g.include = lambda path: lua.execute(archive.read("military_personnel/" + path), name="@" + path)
            lua.execute("""
                ix.faction.indices[1].uniqueID = "usarmy"
                local old = boot()
                assert(old.state == "ready" and countRows("migrations") == 2)
                local p = run(function(cb) old.personnel.Get(actor, char.id, cb) end)
                assert(p.rankID == "pvt" and p.revision == 1)
                legacyEvents = countRows("events")
            """)
        g.include = load
        lua.execute("""
            local updated = boot()
            assert(updated.state == "ready" and countRows("migrations") == 4)
            local p = run(function(cb) updated.personnel.Get(actor, char.id, cb) end)
            assert(p.revision == 1 and p.rankID == "pvt" and not p.unitID)
            assert(countRows("events") == legacyEvents + 1 and countRows("units") == 4)
            assert(boot().state == "ready" and countRows("events") == legacyEvents + 1)
            print("PASS stage 3 upgrade, rank preservation, one-time seed and audit")
        """)
    elif os.getenv("MPS_TEST_STAGE2"):
        # Optional migration test with a trusted copy of the preceding release.
        with zipfile.ZipFile(os.environ["MPS_TEST_STAGE2"]) as archive:
            g.include = lambda path: lua.execute(archive.read("military_personnel/" + path), name="@" + path)
            lua.execute("""
                local old = boot()
                assert(old.state == "ready" and countRows("migrations") == 1)
                run(function(done) old.personnel.Get(actor, char.id, done) end)
                assert(countRows("events") == 1)
            """)
        g.include = load
        lua.execute("""
            local updated = boot()
            assert(updated.state == "ready" and countRows("migrations") == 4)
            local p = run(function(done) updated.personnel.Get(actor, char.id, done) end)
            assert(p.revision == 1 and p.characterID == char.id and not p.rankID)
            assert(countRows("events") == 1 and countRows("personnel") == 1)
            assert(boot().state == "ready" and countRows("migrations") == 4)
            print("PASS upgrade from stage 2, original profile, audit and repeat migration")
        """)
    else:
        lua.execute((root / "tests/core.lua").read_text(), name="@core.lua")
finally:
    if remote:
        conn.cursor().execute("DROP DATABASE " + name)
    conn.close()
