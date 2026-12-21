local DS = require("lib.dashboard_state")
local json = require("lib.json")

local base = {scraping = true, phase = "generate", platform = "PSP", game = "Game \"1\"\n", source = "Local",
    fetch_progress = "3/10", eta = "00:01:00", elapsed = "00:00:30", gen_done = 4, gen_total = 10,
    pending_platforms = 1, theme = "dark", accent = "cbaa0f", failed = {"/r/a\tb"}, logs = {"line\r\n2", "\1ctl"}}

-- Campos v1 continuam presentes e com o mesmo significado.
local v1 = json.decode(DS.encode(base))
for _, key in ipairs({"scraping", "phase", "platform", "game", "source", "fetch_progress", "eta", "elapsed",
    "gen_done", "gen_total", "pending_platforms", "theme", "accent", "failed", "logs"}) do
    assert(v1[key] ~= nil, "campo v1 ausente: " .. key)
end
assert(v1.gen_done == 4 and v1.gen_total == 10 and v1.game == "Game \"1\"\n" and v1.failed[1] == "/r/a\tb")
assert(v1.logs[2] == "\1ctl", "caractere de controle escapado sem quebrar o JSON")
assert(v1.schema == 2 and v1.status == "running" and v1.mode == "classic" and v1.counts == nil)

-- Posição da plataforma: ausente vira 0/0 (desconhecida); presente sai como inteiro.
assert(v1.platform_index == 0 and v1.platform_count == 0, "posição ausente = 0/0")
local positioned = {}
for k, v in pairs(base) do positioned[k] = v end
positioned.platform_index, positioned.platform_count = 3, 16
local pos = json.decode(DS.encode(positioned))
assert(pos.platform_index == 3 and pos.platform_count == 16)

-- v2: contadores e recuperação.
local data = {}
for k, v in pairs(base) do data[k] = v end
data.status, data.mode = "stopping", "consumer"
data.counts = {total = 10, cache_ready = 6, downloaded = 4, cache_hits = 2, generated = 5, consolidated = 3,
    resumed = 1, completed = 4, failed = 1, skipped = 0, cancelled = 0, pending = 5, publishing = 2, fetch_batch = 3,
    producers_active = 2, producers = 2}
data.recovery = {action = "resume", resumed = 1}
local v2 = json.decode(DS.encode(data))
assert(v2.status == "stopping" and v2.mode == "consumer")
for _, key in ipairs(DS.COUNT_KEYS) do assert(v2.counts[key] == data.counts[key], "contador " .. key) end
assert(v2.recovery.action == "resume" and v2.recovery.resumed == 1)

-- Nenhum campo fora da lista é serializado (credenciais nunca vazam).
data.userCreds = "user:secret"
data.config = {screenscraper = {userCreds = "user:secret"}}
data.status = "bogus"
local encoded = DS.encode(data)
assert(not encoded:find("secret", 1, true) and not encoded:find("userCreds", 1, true), "vazamento de credencial")
assert(json.decode(encoded).status == "running", "status inválido vira o derivado")

-- Preparação: status próprio, sem contadores (o total ainda não é conhecido).
local prep = json.decode(DS.encode({scraping = true, status = "preparing", phase = "preparing",
    platform = "Preparing: Discovering ROMs (platform 1/3)", game = "Discovered: 120 entries (total not known yet)",
    failed = {}, logs = {}}))
assert(prep.status == "preparing" and prep.counts == nil and prep.finished == nil)
assert(prep.platform:find("Discovering", 1, true) and prep.game:find("not known", 1, true))

-- Execução parcial não é marcada como concluída.
local stopped = json.decode(DS.encode({scraping = false, status = "cancelled", failed = {}, logs = {}}))
assert(stopped.finished == nil and stopped.status == "cancelled")

print("test_dashboard_state: OK")
