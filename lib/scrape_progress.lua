-- Contadores de progresso por fase e resultado por ROM, derivados do estado
-- autoritativo da execução (ledger + consolidação), nunca do log do motor.
--
-- Fases (não são aditivas; uma ROM avança por várias):
--   cache_ready = downloaded (fetch de rede verificado) + cache_hits (sem download)
--   generated   = geração concluída (arte só na saída temporária)
--   consolidated= publicação verificada no catálogo
-- Resultado por ROM (cada ROM em exatamente uma categoria; soma = total):
--   completed (consolidada ou retomada já verificada), failed, skipped,
--   cancelled, pending (inclui gerada e ainda não consolidada).
local M = {}

-- entries: source_path -> entry do ledger (flags cache_hit/downloaded/generated/resumed)
-- results: source_path -> resultado de consolidation_batch (ou nil)
function M.counts(entries, results)
    results = results or {}
    local c = {total = 0, cache_ready = 0, downloaded = 0, cache_hits = 0, generated = 0,
        consolidated = 0, resumed = 0, completed = 0, failed = 0, skipped = 0, cancelled = 0, pending = 0}
    for source, entry in pairs(entries or {}) do
        c.total = c.total + 1
        local published = results[source]
        if entry.resumed then
            c.resumed = c.resumed + 1
        else
            if entry.downloaded then
                c.downloaded = c.downloaded + 1
            elseif entry.cache_hit and entry.outcome ~= "skipped" then
                c.cache_hits = c.cache_hits + 1
            end
            if entry.generated then c.generated = c.generated + 1 end
            if published and published.status == "consolidated" then c.consolidated = c.consolidated + 1 end
        end
        local rom
        if entry.resumed or (published and published.status == "consolidated") then
            rom = "completed"
        elseif entry.outcome == "failed" or (published and published.status ~= "consolidated") then
            rom = "failed"
        elseif entry.outcome == "skipped" or entry.outcome == "cancelled" then
            rom = entry.outcome
        else
            rom = "pending"
        end
        c[rom] = c[rom] + 1
    end
    c.cache_ready = c.downloaded + c.cache_hits
    return c
end

-- Fração concluída para a barra: ROMs com resultado terminal / total.
function M.fraction(c)
    if not c or c.total == 0 then return 0 end
    return (c.total - c.pending) / c.total
end

-- Throughput of terminal ROM results observed in the current run.
function M.eta(c, elapsed, initial_pending)
    if c.pending == 0 then return 0 end
    local settled = initial_pending - c.pending
    if settled <= 0 or elapsed <= 0 or elapsed >= math.huge or elapsed ~= elapsed then return nil end
    return elapsed * (c.pending / settled)
end

-- Linhas curtas para a janela de scraping (640x480; o label trunca o excesso).
function M.lines(c, status)
    local work = c.total - c.resumed
    local lines = {
        cache = string.format("Cache-ready: %d/%d (%d downloaded, %d cached)",
            c.cache_ready, work, c.downloaded, c.cache_hits),
        output = string.format("Generated: %d | Consolidated: %d", c.generated, c.consolidated),
    }
    -- Lote de fetch em andamento (ROMs num mesmo processo do motor).
    if (c.fetch_batch or 0) > 0 then
        lines.cache = lines.cache .. string.format(" | Fetch batch: %d", c.fetch_batch)
    end
    -- Pool de produtores (só com mais de um): fetches ativos/efetivos. A posição da plataforma
    -- não implica que as anteriores terminaram; a conclusão vem dos contadores por ROM.
    if (c.producers or 1) > 1 then
        lines.cache = lines.cache .. string.format(" | Fetches: %d/%d", c.producers_active or 0, c.producers)
    end
    -- Cópias aguardando o publicador (enfileiradas ou em andamento).
    if (c.publishing or 0) > 0 then
        lines.output = lines.output .. string.format(" | Publishing: %d", c.publishing)
    end
    local parts = {string.format("Done: %d/%d", c.completed, c.total),
        string.format("Failed: %d", c.failed), string.format("Skipped: %d", c.skipped)}
    if c.cancelled > 0 then parts[#parts + 1] = string.format("Cancelled: %d", c.cancelled) end
    if c.resumed > 0 then parts[#parts + 1] = string.format("Resumed: %d", c.resumed) end
    lines.outcome = table.concat(parts, " | ")
    if status == "stopping" then lines.outcome = "Stopping safely... " .. lines.outcome end
    return lines
end

-- Resumo final: fases e resultado por ROM separados; nada é contado duas vezes.
-- title_state: "finished" | "cancelled" | "stopped"
function M.summary(c, title_state)
    local head = "Partial run (not complete)"
    if title_state == "finished" then
        head = (c.failed == 0 and c.pending == 0 and c.cancelled == 0) and "Completed" or "Finished with issues"
    end
    local text = string.format("%s: %d of %d ROMs verified in catalogue", head, c.completed, c.total)
    text = text .. string.format("\nFailed: %d | Skipped: %d | Cancelled: %d | Pending: %d",
        c.failed, c.skipped, c.cancelled, c.pending)
    text = text .. string.format("\nCache-ready: %d (downloaded %d, cache hits %d) | Generated: %d | Consolidated: %d",
        c.cache_ready, c.downloaded, c.cache_hits, c.generated, c.consolidated)
    if c.resumed > 0 then
        text = text .. string.format("\nResumed (verified, not regenerated): %d", c.resumed)
    end
    return text
end

return M
