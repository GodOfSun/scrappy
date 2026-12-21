# Scrappy — revisão técnica da evolução do scraping

**Autor da iniciativa:** Aladim, arquiteto de software e usuário do RG35XX (muOS), Curitiba, Brasil.  
**Data de referência:** 19 de dezembro de 2026.  
**Base de revisão:** branch `feat/scraping-ui-and-dashboard`, HEAD `74d5288`, versão interna 8.0.7.  
**Escopo:** sete changes OpenSpec implementadas e arquivadas. Não é uma especificação de uma nova versão oficial do Scrappy.

## 1. O problema original e o objetivo

Durante uma execução noturna de scraping, um erro de acesso a uma ROM PSP interrompeu o fluxo. O nome real, `God of War  Chains of Olympus.iso`, continha dois espaços consecutivos. O incidente mostrou que uma falha de um item podia comprometer um processamento grande e deixar pouco progresso útil no catálogo. Baixar recursos para o cache, gerar uma imagem temporária e publicar a arte no destino do muOS eram fases diferentes, mas não estavam claramente separadas para efeitos de recuperação e acompanhamento.

O objetivo foi tornar viável o processamento de uma biblioteca com mais de 15 mil ROMs: entregar resultados progressivamente, preservar o que já foi produzido, continuar diante de falhas isoladas, recuperar após interrupções e tornar o resultado verificável. A execução massiva é uma validação de campo adicional; não é apresentada aqui como já concluída.

O Scrappy continua sendo uma aplicação LÖVE/Lua que utiliza o Skyscraper para scraping e geração. Não houve substituição desse motor, do provedor, do formato de catálogo ou do layout geral da aplicação.

## 2. Visão arquitetural: antes e depois

**Antes (modelo conceitual):**

    Descobrir ROMs → obter recursos por plataforma → gerar imagens → copiar catálogo
             erro em uma ROM / interrupção → progresso final incerto

**Depois (modo Consumer):**

    Descoberta de ROMs com identidade literal
                    │
                    ▼
    Produtor: cache existente ou obtenção remota
                    │
              término verificado
                    ▼
    Fila limitada de ROMs cache-ready ← backpressure
                    │
         lote elegível por cache/plataforma
                    ▼
    Consumidor: geração Skyscraper → saída temporária isolada
                    │
              término verificado
                    ▼
    Consolidação: verificar e publicar no catálogo de destino
                    │
          resultado individual verificável
                    ▼
    Ledger + checkpoint persistente + contadores da UI/dashboard

A separação é de responsabilidades, não uma promessa de que as etapas rodarão simultaneamente. Um produtor e um consumidor podem se sobrepor **somente** quando habilitado e em caches comprovadamente distintos. Com o mesmo cache ou identidade ambígua, devem alternar/serializar. O modo Classic permanece padrão e reaproveita as salvaguardas aplicáveis; sua configuração de concorrência não foi reinterpretada como concorrência do Consumer.

### Invariantes de segurança

- O caminho de origem identifica a ROM; o título exibido não é uma chave confiável.
- Uma linha de stdout aparentemente bem-sucedida não encerra uma tarefa; o processo precisa terminar e seu resultado ser correlacionado.
- Cache-ready, gerado e consolidado não são sinônimos. Só consolidação verificada representa publicação dos artefatos obrigatórios.
- A fila não descarta itens quando cheia; o produtor sofre backpressure.
- O lock é mantido até confirmação do término do motor; término incerto conserva a exclusão.
- Arquivos de saída prontos não devem ser apagados para tentar uma cópia; temporários próprios não podem contar como arte final.
- O checkpoint é evidência auxiliar, nunca autorização cega para pular trabalho. A retomada confere origem, perfil e artefatos.
- Falhas de ROM são isoladas; falhas globais de infraestrutura exigem pausa/parada segura. Cancelamento parcial nunca equivale a execução completa.

## 3. O que foi implementado, change por change

| Change                             | Problema tratado                                                                                            | Implementação / arquivos centrais                                                                                                                        | Resultado pretendido                                                                                                   |
| ---------------------------------- | ----------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| `fix-rom-path-handling`            | Espaços consecutivos, caracteres especiais, títulos duplicados e colisões de include                        | `lib/rom_paths.lua`, `lib/skyscraper.lua`, workers de `lib/backend/`, `scenes/main.lua`                                                                  | Preservar caminho literal, quoting POSIX e identidade por origem; includes únicos; rejeição explícita sem renomear ROM |
| `add-fault-isolation`              | Uma ROM inválida afetava outras; eventos prematuros ou sem correlação podiam indicar falso sucesso          | `lib/scrape_outcome.lua`, `lib/scrape_ledger.lua`, workers fetch/generate, scene principal                                                               | Resultado terminal individual; eventos desconhecidos não removem tarefas alheias; continuar quando possível            |
| `add-producer-consumer-pipeline`   | Espera de todas as buscas antes de iniciar geração                                                          | `lib/scrape_pipeline.lua`, `helpers/artwork.lua`, `scenes/main.lua`                                                                                      | Fila limitada, lotes incrementais, resto final, cancelamento e fallback serial                                         |
| `add-platform-cache-locking`       | Fetch e geração podem modificar o mesmo cache XML; rótulos/aliases podem apontar ao mesmo diretório         | `lib/cache_lock.lua`, scheduler e integração Skyscraper                                                                                                  | Exclusão por cache resolvido e ciclo de vida do processo; paralelismo opcional em caches distintos                     |
| `add-incremental-consolidation`    | Imagem gerada não garante publicação; cópias interrompidas, metadados compartilhados e destinos em conflito | `lib/catalogue_publish.lua`, `lib/consolidation_batch.lua`, `lib/consolidation_work.lua`, `helpers/artwork.lua`                                          | Trabalhos isolados, lote por plataforma, verificação de saídas, publicação segura e repetível                          |
| `add-persistent-checkpoints`       | Perda de progresso lógico após saída, falha ou reinício                                                     | `lib/scrape_checkpoint.lua`, `lib/scrape_resume.lua`, ledger e lifecycle                                                                                 | Journal versionado, dois slots, recuperação baseada em evidências, reinício explícito e sem credenciais                |
| `update-scraping-ui-and-dashboard` | Controles e contadores não refletiam as novas fases e recuperação                                           | `lib/scrape_settings.lua`, `lib/scrape_progress.lua`, `lib/dashboard_state.lua`, `scenes/settings.lua`, `scenes/main.lua`, `scripts/scrape_dashboard.py` | Classic/Consumer, tamanho de lote, resumo, parada cooperativa, escolha de retomada e dashboard compatível              |

### 3.1 Identidade literal e limitação do Skyscraper

O incidente PSP levou a revisar a cadeia descoberta → comando → include → worker → evento → ledger. Havia risco de deduplicar por título sem extensão, reprocessar uma string de comando para recuperar o include, aparar as linhas, reusar nomes temporários sanitizados e correlacionar eventos por título. Isso é incorreto para jogos homônimos em diretórios distintos.

O módulo de caminhos preserva o nome informado pelo sistema de arquivos, usa quoting POSIX com aspas simples (inclusive aspas embutidas), trata nomes iniciados por hífen e cria includes exclusivos. Não renomeia ROMs. A sondagem separou a capacidade do shell de entregar o argumento exato da interpretação interna do Skyscraper: houve rejeição explícita do include com espaço duplo pelo motor. Assim, o contrato permite processar corretamente **ou** reportar a rejeição do caminho literal e seguir; não afirma que todo nome arbitrário passou a ser aceito pelo motor.

### 3.2 Falhas e contabilidade

O ledger correlaciona o resultado à tarefa original, com validação da conclusão do processo. Um resultado isolado é distinguido de falhas de infraestrutura, por exemplo limitação do provedor ou mídia inacessível. Retentativas devem ser limitadas. A lógica não confia em mensagens prematuras, duplicadas ou desconhecidas e não retira outra ROM da fila por aproximação de nome.

Os contadores por fase são cumulativos dentro de cada fase; não devem ser somados como categorias mutuamente exclusivas. O resumo terminal por ROM permite distinguir sucesso, falha, skipped e pendências/cancelamento.

### 3.3 Agendamento e exclusão mútua

O scheduler entrega ao consumidor trabalho que já esteja cache-ready e verificado; hits de cache podem entrar sem acesso remoto. A fila padrão é 50, lote padrão 25. O lote final menor é drenado; lote cheio não é requisito para terminar. O lock resolve a identidade real do cache e trata aliases e caminhos ambíguos conservadoramente. Mesmo geração offline pode escrever `quickid.xml`; portanto, assumir que geração é read-only seria um erro.

A sondagem em PSP e NEOGEO mostrou sobreposições entre caches diferentes e ausência de overlap no mesmo cache. Também detectou potencial compartilhamento do `~/.skyscraper/artwork.xml` global do motor, não protegido pelo lock por cache. Por isso o overlap segue desligado por padrão e não se deve executar o Skyscraper externamente junto com o Scrappy.

### 3.4 Consolidação incremental e publicação

Cada tarefa tem diretório de trabalho próprio e metadados reconciliados após o processo concluir. A seleção de saídas diferencia imagens obrigatórias conforme o template e mídias/metadados opcionais; ausências opcionais são reportadas, não transformadas automaticamente em falha. Colisões entre identidades para o mesmo destino são detectadas.

A publicação cria um temporário irmão no sistema de arquivos do destino, verifica os bytes/tamanho/formato aplicável, tenta substituição via rename e verifica o resultado. Há fallback com salvaguarda do arquivo anterior onde a substituição direta não funciona. Assim, não se deve contabilizar uma cópia incompleta como sucesso. A garantia de atomicidade depende do sistema de arquivos; não confundir essa operação com uma transação ACID para todas as artes de uma ROM ou com garantia absoluta frente a remoção física do cartão. A verificação PNG dos roteiros de dispositivo não equivale a decodificação exaustiva da imagem.

### 3.5 Checkpoint e recuperação

O journal v1 em armazenamento persistente do aplicativo usa duas gerações alternadas (slots) e escreve um temporário antes da troca. Se a última geração estiver ilegível, a anterior válida pode servir de fallback; dados inválidos são preservados quando possível para diagnóstico. Registra job, perfil/fingerprint de configurações e saídas, identidade da origem/cache, atributos de arquivo e estado por ROM. Não armazena credenciais do provedor. Há um proprietário ativo por journal no fluxo do aplicativo.

Após uma interrupção, fases em voo são tratadas como incompletas. Revalida-se a identidade de origem (incluindo tamanho e timestamp), perfil e evidências das saídas/cache. Uma ROM já consolidada e validada pode ser reutilizada; saída ausente ou entrada alterada requer reparo/replanejamento. Se a configuração não for compatível, a interface exige decisão segura. Um fresh run não apaga cache nem catálogo.

### 3.6 Configuração e interface

| Chave em `[main]`       | Padrão    | Comportamento                                                                               |
| ----------------------- | --------- | ------------------------------------------------------------------------------------------- |
| `scrapePipelineMode`    | `classic` | `consumer` opt-in experimental; `pipeline` reconhecido como alias                           |
| `pipelineQueueCapacity` | `50`      | Capacidade efetiva não inferior ao lote                                                     |
| `pipelineBatchTarget`   | `25`      | Inteiro válido entre 1 e 50; valor inválido volta ao padrão; UI oferece opções predefinidas |
| `pipelineOverlap`       | `0`       | 1 habilita overlap experimental entre caches distintos; não elimina riscos globais do motor |
| `pipelineProducers`     | `1`       | 1–2 produtores de fetch (opt-in). 2 exige `pipelineOverlap=1`, isolamento de workspace do motor e todo provedor em `pipelineProducerProviders`; senão fica em 1 e o log explica. Só caches distintos; ganho ainda não demonstrado (`tests/parallel_producers_trace.md`) |
| `resumeJobs`            | `1`       | Oferece retomada compatível; 0 inicia novo job                                              |
| `concurrentGeneration`  | `3`       | Controle legado somente Classic; Consumer usa um produtor/consumidor                        |

O dashboard mantém os campos antigos e adiciona schema 2 (status, modo, contadores, recuperação), com seleção explícita de campos para não expor credenciais. A tela indica stopping durante a parada cooperativa, só encerra com resultado parcial/terminal adequado, e apresenta falhas separadamente. O usuário pode escolher retomar, começar novo ou cancelar; mudanças incompatíveis impedem retomada direta.

## 4. Validações: evidências, não promessas

Os testes combinam Lua/LuaJIT determinístico, testes Python do dashboard, probes com Skyscraper 3.21.2 real e testes interativos no RG35XX/muOS. As sondagens usam caches/destinos privados quando aplicável, verificam dados de origem e não substituem toda a aceitação do aparelho. Testes de rate limit são determinísticos, não medições de um bloqueio real do provedor.

| Evidência                                                                    | Resultado registrado                                                                                                                                                                 | Limite                                                                              |
| ---------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ----------------------------------------------------------------------------------- |
| `tests/rom_path_trace.md`, `test_rom_paths.lua`, `test_rom_path_workers.lua` | Casos especiais e correlação exercitados; probe PSP confirmou que shell e engine têm comportamentos distintos                                                                        | Nome rejeitado pelo Skyscraper continua sendo reportado; nenhuma garantia universal |
| `tests/fault_isolation_trace.md`                                             | 3 ROMs (uma inexistente entre duas válidas), 2 sucessos, 1 falha, 0 pendências; dois PNGs; fonte/cache originais intactos                                                            | Probe offline, não UI interativa ou rate limit real                                 |
| `tests/pipeline_trace.md`                                                    | Classic/Pipeline: 2/2 sucessos e 2 PNGs cada, 0 pendências, retorno 0, origem intacta; cinco suítes no aparelho                                                                      | Probe offline; não mediu rede                                                       |
| `tests/platform_cache_locking_trace.md`                                      | 13/13 checks; três sobreposições PSP fetch/NEOGEO generate, nenhuma no mesmo cache; XML finais válidos, chaves/contagens iguais, origem intacta                                      | Há arquivo global do motor não protegido; não prova segurança de overlap geral      |
| `tests/incremental_consolidation_trace.md`                                   | Interrupção após primeiro lote: 3 consolidadas, 6 PNGs completos segundo o roteiro, 0 incompletos/temporários                                                                        | Interrupção do processo, não teste conclusivo de falta de energia física            |
| `tests/persistent_checkpoints_trace.md`                                      | 16 PSP: interrupção com 8 consolidadas, retomada verificou e reutilizou 8; outras 8 completaram; 32 PNGs íntegros pelo roteiro; sem pendências; sem padrões de credenciais nos slots | Revalidação de execução isolada; não sustenta generalização a 15 mil ROMs           |
| `tests/scraping_ui_trace.md`                                                 | 15 suítes Lua e 6 testes Python aprovados localmente; aceitação final 56 ROMs PS/PSP no aparelho, 55 completas e uma pulada em todos os modos                                        | Cache aquecido; medição de ganho com cache frio permanece pendente                  |

### Benchmark final em dispositivo (19/12/2026)

Condição: PS + PSP, 56 ROMs selecionadas, 55 processadas e a mesma uma pulada, cache já aquecido, um gerador em Classic, 165 arquivos / 24.448 KB em cada catálogo isolado.

| Métrica                       | Classic      | Consumer sem overlap | Consumer com overlap habilitado | Consumer retomado    |
| ----------------------------- | ------------:| --------------------:| -------------------------------:| --------------------:|
| Lote                          | 25           | 25                   | 25                              | 3                    |
| Tempo total                   | 222 s        | **107 s**            | 105 s                           | 126 s (inclui pausa) |
| Resultado                     | 55/56        | 55/56                | 55/56                           | 55/56                |
| Arquivos publicados           | 165          | 165                  | 165                             | 165                  |
| Cache hits / downloads        | 55/0         | 55/0                 | 55/0                            | 46/0                 |
| ROMs reutilizadas sem regerar | 0            | 0                    | 0                               | 9                    |
| CPU média/pico amostrados     | 41% / 80%    | 32% / 52%            | 31% / 53%                       | —                    |
| Pico memória do sistema       | 258 MB       | 282 MB               | 259 MB                          | —                    |
| Pico LÖVE / Skyscraper        | 156 / 131 MB | 152 / 127 MB         | 131 / 127 MB                    | —                    |
| Diferenças MD5 versus Classic | Base         | 0                    | 0                               | 0                    |

**Interpretação:** Consumer serial levou 115 s a menos (51,8% de redução, aproximadamente 2,07 vezes a vazão temporal) neste cenário de cache quente; CPU média observada caiu de 41% para 32%. O pico de memória do sistema subiu 24 MB nessa comparação, embora os picos por processo tenham caído ligeiramente; não afirmar redução geral de memória. A execução com overlap habilitado não teve dois Skyscrapers simultâneos (nenhum download), portanto os 105 s não quantificam ganho de paralelismo. A retomada preservou 9 ROMs verificadas, sem regenerá-las, e finalizou as restantes. Os quatro catálogos foram idênticos conforme MD5 por arquivo.

## 5. Como revisar e reproduzir

- Contratos atuais: `openspec/specs/*/spec.md`; histórico causal: `openspec/changes/archive/`.
- Testes: `tests/test_*.lua`, `tests/test_scrape_dashboard.py`, fixtures em `tests/fixtures/`, evidências `tests/*_trace.md`, inventário `tests/MUOS_TEMP_INVENTORY.md`.
- Roteiros auxiliares: `scripts/run_lua_tests.py`, `scripts/rom_path_probe.py`, `scripts/fault_isolation_probe.py`, `scripts/pipeline_probe.py`, `scripts/cache_lock_probe.py`, `scripts/parallel_cache_probe.py`, `tests/ui_bench.sh`. Os traces contêm pré-requisitos e comandos específicos; adapte os caminhos a outro dispositivo, não execute limpezas/instalações cegamente.
- Validação de specs, se houver OpenSpec instalado: `openspec validate --specs` — sete specs passaram, zero falhas.
- A aceitação de escala deve observar tempo, memória, contas de terminal, taxa de falhas e retentativas, disco livre, limites do provedor, integridade do catálogo e comportamento ao cancelar/retomar. Não é necessário sacrificar ROMs ou cache original.
- Para um run longo: Consumer, lote 25, retomada habilitada e overlap desabilitado inicialmente. Testar com backup e espaço disponível. Não prometer tempo total extrapolando o benchmark de cache quente para rede.

## 6. OpenSpec, IA e rastreabilidade

Foi empregado desenvolvimento orientado por especificação com IA (ChatGPT/Codex e Claude), sob direção e revisão do autor. Primeiro analisamos o problema e delimitamos requisitos, decisões arquiteturais, não objetivos, riscos e cenários verificáveis. Depois dividimos as sete mudanças por dependência, implementamos tarefas pequenas, rodamos testes automatizados e provas reais no aparelho, registramos resultados e só então sincronizamos e arquivamos cada change. O usuário operou o dispositivo e forneceu os resultados; a IA ajudou na análise, implementação, testes e revisão. Não é uma alegação de implementação exclusivamente manual.

A pasta `openspec/` é documentação de engenharia: **não é dependência de compilação, execução ou instalação** do Scrappy. O `.openspec.yaml` de cada change seleciona o schema spec-driven; `proposal.md` explica o porquê, `design.md` descreve decisões/riscos, `specs/` contém deltas de contrato (WHEN/THEN), `tasks.md` registra execução. A sincronização incorpora os deltas em `openspec/specs/`; o arquivamento retém a documentação completa. O mantenedor pode ler, manter, reorganizar ou remover os artefatos sem precisar adotar OpenSpec. O código não depende do CLI. Sete changes arquivadas e sete specs válidas não significam ausência de bugs.

### Mapa dos commits locais

| Commit                          | Escopo                                                                                                                    |
| ------------------------------- | ------------------------------------------------------------------------------------------------------------------------- |
| `6933838`                       | Hardening de renderização LÖVE, UTF-8, cores e nil paths (anterior às sete changes; revisar separadamente, se necessário) |
| `c916083`                       | Identidade e caminhos literais                                                                                            |
| `373ceac`                       | Isolamento de falhas e resultado terminal                                                                                 |
| `4c704be`                       | Producer/consumer                                                                                                         |
| `bb72fa7`                       | Locks por cache                                                                                                           |
| `728ae72`                       | Consolidação incremental                                                                                                  |
| `6c83f49`, `b72a41f`            | Checkpoint, sincronização e archive                                                                                       |
| `1693c6e`, `039a1ee`, `74d5288` | UI/dashboard, aceitação no aparelho e archive                                                                             |

O build local corrigiu adicionalmente uma chave de bloco ausente em `build.ps1` (cópia opcional de scripts). Essa correção estava **não comitada** no momento desta revisão; não confundir o conteúdo do pacote gerado com um commit adicional. Os builds locais `Scrappy_v8.0.7.muxapp` (52,05 MiB) e `Scrappy_v8.0.7_update.muxapp` (4,07 MiB) passaram CRC, comparação de arquivos e verificação de que não incluem configurações pessoais ou cache. A versão não foi aumentada nem lançada upstream.

## 7. Avaliação crítica e tópicos de revisão

1. A integração em `scenes/main.lua` envolve lifecycle; revisar especialmente caminhos de cancelamento, encerramento incerto e Classic para evitar regressões.
2. Validar se colisões de nomes de catálogo permanecem corretamente isoladas entre plataformas, cartões e layouts de catálogo distintos.
3. A verificação de PNG e o rename reduzem risco de arquivo incompleto, não substituem um teste de queda física de energia; revisar comportamento de filesystem e recuperação de temporários.
4. Medir escala e cache frio; avaliar custo de armazenamento, journal, memória, rate limit, latência e temperatura em bibliotecas muito grandes. Evitar extrapolar os resultados finitos para toda a população de ROMs.
5. Manter overlap experimental/desabilitado até lidar com o compartilhamento global do Skyscraper; Classic continua fallback e padrão.
6. Antes de enviar upstream: revisar diff contra a base correta, decidir sobre mudança de versão e inclusão do ajuste do build, conferir que traces não contenham configurações privadas, caminhos pessoais ou credenciais, e considerar traduzir comentários/relatórios em português.
7. A documentação é deliberadamente separada do código e não altera o aplicativo. O merge, release e execução de longa duração dependem da avaliação do mantenedor e de novas evidências.

## 8. Resultado

O ganho principal não é apenas velocidade: é evitar que uma exceção isolada comprometa o valor de horas de processamento. A entrega gradual, a identificação correta de resultados, os locks, a consolidação e a retomada formam um único fluxo verificável. A melhoria de desempenho medida é um benefício adicional, não a justificativa para abrir mão das salvaguardas. Agradecemos ao desenvolvedor original e à comunidade pelo Scrappy, que serviu de base para esta contribuição.
