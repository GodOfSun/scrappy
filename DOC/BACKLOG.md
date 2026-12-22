# Backlog / Tarefas futuras

Itens registrados para avaliação após a primeira pré-release. Não são changes ativas nem bloqueiam a publicação atual.

Items recorded for review after the first pre-release. They are not active changes or current release blockers.

## `fix-scrape-eta`

- [ ] **PT-BR:** Investigar o ETA (tempo estimado restante), que segundo observação do usuário não está sendo calculado durante o scraping. Reproduzir no RG35XX e verificar Classic/Consumer, etapas online/offline, lotes, múltiplos produtores e retomada. Identificar a causa antes de implementar. Mostrar estimativa útil quando houver amostras suficientes e indicar explicitamente quando ainda não for possível estimar; evitar divisão por zero, valores negativos e uso de progresso não confirmado. Validar interface e dashboard com testes e execução real.
- **EN:** Investigate the user's observation that the estimated time remaining (ETA) is not calculated during scraping. Reproduce on RG35XX and check Classic/Consumer, online/offline phases, batching, multiple producers and resume. Identify the cause before implementation. Show a meaningful estimate when sufficient samples exist, otherwise explicitly indicate that estimation is not yet possible; avoid division by zero, negative values and unverified progress. Validate UI and dashboard with tests and a device run.

Status: observado / reported; causa não investigada / cause not investigated.
