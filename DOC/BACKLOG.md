# Backlog / Tarefas futuras

Itens registrados após a primeira pré-release. As caixas indicam a conclusão da implementação e da validação no aparelho.

Items recorded after the first pre-release. Checkboxes track completion of implementation and device validation.

## `fix-scrape-eta`

- [x] **PT-BR:** Investigar o ETA (tempo estimado restante), que segundo observação do usuário não está sendo calculado durante o scraping. Reproduzir no RG35XX e verificar Classic/Consumer, etapas online/offline, lotes, múltiplos produtores e retomada. Identificar a causa antes de implementar. Mostrar estimativa útil quando houver amostras suficientes e indicar explicitamente quando ainda não for possível estimar; evitar divisão por zero, valores negativos e uso de progresso não confirmado. Validar interface e dashboard com testes e execução real.
- **EN:** Investigate the user's observation that the estimated time remaining (ETA) is not calculated during scraping. Reproduce on RG35XX and check Classic/Consumer, online/offline phases, batching, multiple producers and resume. Identify the cause before implementation. Show a meaningful estimate when sufficient samples exist, otherwise explicitly indicate that estimation is not yet possible; avoid division by zero, negative values and unverified progress. Validate UI and dashboard with tests and a device run.

**Status.** Em uma cópia isolada no RG35XX, a janela e o dashboard mostraram o mesmo valor de ETA, desde `Waiting for results` até a estimativa numérica. O cenário Consumer online terminou com 4 ROMs verificadas após uma retomada. O Classic offline terminou com 4 ROMs verificadas e sem fetch de rede. / On an isolated RG35XX copy, the window and dashboard showed matching ETA values from `Waiting for results` to a numeric estimate. Consumer online finished with 4 verified ROMs after resuming. Classic offline finished with 4 verified ROMs and no network fetches.

**Lotes / Batching.** O Consumer verificou 4 ROMs com 2 chamadas ao TheGamesDB, usando lotes de 2. A janela e o dashboard exibiram a mesma estimativa. / Consumer verified 4 ROMs in 2 TheGamesDB calls with a batch size of 2. The window and dashboard displayed the same estimate.

**Dois produtores / Two producers.** TheGamesDB e ScreenScraper rodaram simultaneamente em caches distintos, verificaram 4 ROMs e mantiveram o ETA da janela e do dashboard em sincronia. / TheGamesDB and ScreenScraper fetched concurrently in separate caches, verified 4 ROMs and kept the window and dashboard ETA in sync.

## Retentar ROMs com falha ao final da raspagem / Retry failed ROMs after scraping

- [x] **PT-BR.** Registrar no checkpoint as ROMs cuja tentativa de raspagem terminou em falha. Ao retomar o mesmo trabalho, pular essas ROMs na fila principal e continuar pelas ROMs pendentes, inclusive as que estavam em andamento quando houve a interrupção. Ao concluir a fila principal, se houver falhas registradas, perguntar “Tentar novamente os itens que falharam?”. Se o usuário aceitar, tentar somente as ROMs com falha.
- **EN.** Record ROMs whose scrape attempts ended in failure in the checkpoint. When resuming the same job, skip those ROMs in the main queue and continue with pending ROMs, including any that were in progress when interrupted. When the main queue finishes, prompt “Retry failed items?” if any failures were recorded. If the user accepts, retry only the failed ROMs.

**Observação / Observation.** Em uma retomada no RG35XX, o Scrappy refez a busca individual de 99 ROMs distintas do Atari 2600 e deixou essas ROMs como pendentes no checkpoint antes de avançar para outras plataformas. / During a resumed run on the RG35XX, Scrappy retried 99 distinct Atari 2600 ROMs individually and left them pending in the checkpoint before moving on to other platforms.

**Status.** Validado no RG35XX com um checkpoint isolado que continha duas ROMs verificadas, uma em geração e uma com falha. A fila principal retomou a ROM em geração nos dois modos. No Consumer, aceitar a oferta executou somente a ROM com falha e a verificou. No Classic, recusar encerrou o trabalho com três ROMs verificadas e uma falha. / Verified on RG35XX with an isolated checkpoint containing two verified ROMs, one in generation and one failed. Both modes resumed the ROM in generation. In Consumer, accepting the offer ran and verified only the failed ROM. In Classic, declining finished with three verified ROMs and one failure.

O teste também detectou que uma prévia solicitada no fim do processamento podia bloquear a nova tentativa. A prévia agora aguarda a liberação do motor. A repetição do cenário Consumer confirmou a conclusão da nova tentativa. / The test also found that a preview requested at the end of a run could block the retry. The preview now waits for the engine to leave bulk mode. Rerunning the Consumer scenario confirmed the retry completed.
