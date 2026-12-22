# Escalonamento com vários provedores

## Revisão do benchmark anterior

`add-parallel-scrape-producers` foi arquivada em 20/12/2026. No [benchmark no RG35XX](parallel_producers_trace.md), dois produtores TheGamesDB concluíram a amostra com a mesma saída em 65–70 s, contra 78–90 s com um produtor. A execução paralela consumiu cerca de 130 MB adicionais de RSS e causou pausas de vários segundos na interface. O resultado sustenta manter um produtor como padrão. O benchmark anterior recomenda investigar a pausa antes de ampliar o escalonamento. A hipótese de contenção no cartão SD ainda precisa de confirmação.

## Rotas e limites atuais

- Fora de Ports, Classic e Consumer usam o provedor global selecionado. Sem seleção, o resolver prefere ScreenScraper quando listado em `peas.json`, usa a primeira opção da plataforma em seguida e recorre a ScreenScraper como padrão global.
- Ports usa IGDB quando selecionado e TheGamesDB nos demais casos. A geração usa o cache existente. Um recurso em cache pode ter vindo de outra execução ou de outro provedor.
- O pool atual fica entre um e dois produtores. Dois exigem Consumer, overlap, workspace isolado e inclusão explícita do provedor em `pipelineProducerProviders`. O lote efetivo com dois produtores volta a um quando a opção de lotes paralelos ou a memória disponível é insuficiente.
- A autorização registrada para dois fetches simultâneos foi dada para TheGamesDB no benchmark anterior. Ela não confirma as cotas atuais nem cobre outros provedores. Para a primeira comparação entre provedores, o teto do teste é um filho e uma thread por provedor, com dois filhos no total, sujeito aos limites vigentes de cada conta e serviço. A autorização para a nova matriz ainda precisa ser confirmada antes de qualquer requisição.

## Escopo do teste isolado

- Comparar amostras pequenas equivalentes, com uma execução serial por provedor em cache frio e quente e, depois, uma execução simultânea com dois provedores autorizados e caches físicos distintos. Começar com lote de uma ROM. Usar ROMs de teste ou cópias, cache e catálogo temporários e registrar os caminhos em `MUOS_TEMP_INVENTORY.md`.
- Medir a sobreposição dos filhos, a atividade por provedor, o RSS, os intervalos sem atualização da interface, o tempo total e o resultado do catálogo. Comparar as imagens apenas dentro do mesmo perfil e provedor. Verificar hashes das fontes e das saídas fora da fixture.
- Simular falhas de autenticação, limite e transporte nos testes locais. Os ensaios online não devem provocar esses erros deliberadamente. Validar retomada e reutilização do cache em uma execução separada. Nenhuma nova execução no aparelho foi feita para esta change.

## Execução proposta no RG35XX

Feche o Scrappy pelo menu antes de executar. Use duas pastas já mapeadas para plataformas físicas distintas. O exemplo usa `NES` com TheGamesDB e `GBA` com ScreenScraper. Substitua somente por nomes de pastas existentes e provedores autorizados para elas. O usuário confirmou uma thread por motor e um fetch por provedor para o ensaio.

**Windows PowerShell, na raiz do repositório `scrappy`:**

```powershell
$package = Join-Path $env:TEMP 'scrappy-provider-scheduling.tar'
tar.exe -cf $package lib scenes scripts/scrape_dashboard.py tests/parallel_producers_bench.sh
if ($LASTEXITCODE -ne 0) { throw 'Não foi possível empacotar o teste' }
scp -O $package rg35xx:/tmp/scrappy-provider-scheduling.tar
ssh rg35xx
```

**Shell SSH do muOS, para criar a instalação isolada uma vez:**

```sh
src=/mnt/mmc/MUOS/application/Scrappy
fixture='/mnt/mmc/MUOS/application/Scrappy Provider Bench'
test -d "$src/.scrappy/bin" && test ! -e "$fixture" || exit 1
mkdir -p "$fixture/.scrappy" || exit 1
(cd "$src/.scrappy" && tar --exclude=./data --exclude=./logs -cf - .) |
  (cd "$fixture/.scrappy" && tar -xf -) || exit 1
sed 's/^APP_NAME="Scrappy"$/APP_NAME="Scrappy Provider Bench"/' "$src/mux_launch.sh" > "$fixture/mux_launch.sh"
chmod +x "$fixture/mux_launch.sh"
test ! -d "$src/glyph" || cp -r "$src/glyph" "$fixture/"
tar -xf /tmp/scrappy-provider-scheduling.tar -C "$fixture/.scrappy" || exit 1
mkdir -p "$fixture/.scrappy/logs"
```

**Shell SSH do muOS, antes de cada execução:**

```sh
export APP='/mnt/mmc/MUOS/application/Scrappy Provider Bench/.scrappy'
export OUT=/mnt/sdcard/scrappy-multi-provider-scheduling
bench="$APP/tests/parallel_producers_bench.sh"
sh "$bench" subset NES 4   # apenas uma vez
sh "$bench" subset GBA 4   # apenas uma vez
sh "$bench" prep serial 1 1 thegamesdb NES GBA screenscraper
sh "$bench" mon serial    # execute em outro terminal e interrompa após o resumo
```

Abra **Scrappy Provider Bench** no muOS, escolha o mesmo template para todas as execuções e inicie o scraping. Após o resumo, rode `sh "$bench" collect serial`, feche a cópia de teste e repita com `sh "$bench" prep paralelo 2 1 thegamesdb NES GBA screenscraper`, `mon paralelo` e `collect paralelo`. Para o ensaio quente, prepare `quente` com os mesmos argumentos de `paralelo`, copie `"$OUT/paralelo/cache/."` para `"$OUT/quente/cache/"` e rode `mon quente` e `collect quente`. Para o controle offline, use o cache copiado e a opção Offline Mode da cópia de teste. Para o teste de retomada, cancele uma execução separada durante a atividade de dois provedores e primeiro retome com as mesmas rotas. Repita o cancelamento e troque uma rota com a cópia fechada para conferir que a retomada antiga é rejeitada. Faça um smoke Classic com a configuração restaurada na cópia por `sh "$bench" restore`.

Compare `sh "$bench" report serial paralelo quente`. Compare a contagem de dispatch por provedor e carimbos de início/fim com `res.csv` e as métricas de latência do app. O número de processos observado inclui geração e não equivale ao número de requisições HTTP. Registre quando a interface parar de responder, mesmo se o log continuar. Envie somente os resumos e as linhas de diagnóstico sem URLs ou credenciais. Os backups `*.orig` e os arquivos de configuração ficam na cópia e podem conter credenciais.

## Verificação local

- As 28 suítes Lua passaram com LuaJIT, incluindo seis cenários de estresse com 15 mil ROMs simuladas cada. No cenário por provedor, 60.336 transições mantiveram o limite de um claim por provedor e atingiram dois claims simultâneos. As verificações incluíram locks de cache, manifests homogêneos e reservas da fila.
- Após os últimos ajustes de despacho e validação, passaram 99 verificações de sintaxe Lua e as seis suítes diretamente afetadas. Também passaram nove testes Python, a análise de sintaxe do script de benchmark e `openspec validate add-multi-provider-scheduling --strict`.
- A classificação separa um diagnóstico explícito de autenticação/limite de um 403 ambíguo. O primeiro suspende apenas o provedor pelo restante da execução. Não há prazo de retry presumido. O segundo segue a parada global. O diagnóstico de checkpoint representa uma tentativa do motor associada à rota e não confirma a quantidade de requisições HTTP.
- A validação local antecedeu as medições no RG35XX registradas abaixo.

## RG35XX, 21/12/2026

Ensaio iniciado pelo menu do muOS na cópia `ScrappyProviderBench20261221`, com quatro ROMs de `A2600` no TheGamesDB e quatro de `GBA` no ScreenScraper. A tentativa anterior iniciada diretamente via SSH sobrepôs o menu do muOS à aplicação. As medições abaixo são da execução posterior pelo menu. Logs e CSV estão em `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/menu/`.

| Perfil               | Tempo | Pausas acima de 100 ms | Maior pausa | Fetches                                                               | RAM disponível mínima |
| -------------------- | -----:| ----------------------:| -----------:| --------------------------------------------------------------------- | ---------------------:|
| Serial, cache frio   | 128 s | 2                      | 346 ms      | 4 TheGamesDB + 4 ScreenScraper, sem sobreposição                      | 717 MB                |
| Paralelo, cache frio | 158 s | 14                     | 20.537 ms   | 4 + 4, com 22 amostras simultâneas e pico de um processo por provedor | 617 MB                |
| Cache quente         | 63 s  | 7                      | 1.949 ms    | 0, com 8 ROMs reutilizadas do cache                                   | 707 MB                |

Todos os comandos de fetch e geração observados usaram `-t 1`. As três execuções processaram 8 ROMs, verificaram 6 no catálogo e produziram 21 arquivos com hashes idênticos. Adventure e Space Invaders ficaram sem box art nas três rodadas. As cópias das fontes, os XMLs do cache e os hashes dos INIs da instalação principal passaram nas verificações. Nenhum erro de autenticação foi registrado.

As quatro pausas mais longas (20,54 s, 20,10 s, 14,22 s e 9,32 s) ocorreram na janela em que os dois fetches estavam ativos no escalonador. Próximo do fim dessas pausas, o CPU agregado estava entre 29% e 45% e a espera de E/S amostrada era 0%. A espera de E/S perto do fim da pausa e as amostras de pressão não indicam saturação contínua do cartão. A amostragem agregada também não descarta lentidão em um núcleo ou bloqueio curto de uma operação específica. O cache quente reproduziu pausas menores sem rede. O maior intervalo dessa rodada coincidiu com a etapa final de publicação, que reportou 1.742 ms acumulados em `flush_idle_platforms`.

A configuração paralela reproduziu as pausas longas neste ensaio e foi 30 s mais lenta. Em dois exemplos, a interface voltou a atualizar no mesmo instante em que o log do fetch voltou a avançar. A amostragem da thread principal começou após as pausas longas e não revelou a chamada bloqueante. Os contadores são de processos e dispatches. O ensaio não mediu todas as requisições HTTP dentro de cada filho. Retomada com rota alterada, cancelamento e smoke Classic ainda não foram exercitados nesta matriz.

## Repetição instrumentada, 21/12/2026

O perfil foi instrumentado somente na cópia lançada pelo menu. As oito ROMs copiadas tinham os mesmos hashes do ensaio anterior. O lote terminou em 101 s, com quatro fetches por provedor, pico de um processo por provedor em 13 amostras simultâneas e `-t 1` em todos os comandos de fetch e geração observados. Os 21 arquivos de catálogo tiveram os mesmos hashes do paralelo anterior. Os mesmos dois jogos continuaram sem box art.

| Chamada medida na thread da interface                | Tempo bloqueado | Amostras da thread em `futex_wait_queue_me` durante a chamada |
| ---------------------------------------------------- | ---------------:| -------------------------------------------------------------:|
| `love.graphics.present()`                            | 20,912 s        | 118                                                           |
| `love.graphics.present()`                            | 19,851 s        | 111                                                           |
| `love.graphics.present()`                            | 16,694 s        | 93                                                            |
| Abertura de `io.popen()` dentro de `pump_pipeline()` | 7,418 s         | 44                                                            |

A chamada de apresentação de quadro explica as três pausas mais longas. A pausa inicial coincidiu com o primeiro despacho de ScreenScraper para GBA. Nesse caminho, `skyscraper.run()` consulta `isolation_for()`, que resolve o cache e chama `io.popen()` para `readlink -f`. O perfil mediu a abertura do `popen`, sem registrar argumentos de subprocessos. A pilha de kernel confirma a espera no `futex`, mas não identifica quem detém o bloqueio interno de `present()` nem prova que os dois caminhos esperam pelo mesmo bloqueio.

Capturas: `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-paralelo-1/paralelo/{run.log,slow-calls.tsv,ui-thread.tsv,ui-thread.stacks,res.csv}`. Nenhuma correção foi aplicada ao app principal durante a medição.

## Pilha nativa de `love.graphics.present()`

O coletor foi restrito ao processo da cópia isolada e capturou a pilha nativa depois de pelo menos 400 ms de espera em `futex` dentro de `present()`. As mesmas 8 ROMs tinham hashes idênticos aos da rodada anterior. O ensaio processou 8 fetches com `-t 1` e produziu novamente os mesmos 21 arquivos de catálogo, com 6 de 8 ROMs verificadas.

Três chamadas de `present()` com 25,556 s, 19,212 s e 19,445 s tinham a mesma pilha. `SDL_GL_SwapWindow`, interceptada pelo `libmustage.so` do muOS, chama `bright_overlay_update` → `read_percent` → `read_line_from_file`. A thread fica em `_IO_link_in` → `__lll_lock_wait_private` na glibc. O caminho é a abertura do arquivo consultado pelo overlay de brilho, antes da leitura. O [código do MustardOS](https://raw.githubusercontent.com/MustardOS/frontend/main/stage/common/common.c) e a [implementação de `_IO_link_in` na glibc](https://codebrowser.dev/glibc/glibc/libio/genops.c.html#_IO_link_in) documentam esses caminhos. Também houve capturas dentro de `libmali.so`, mas elas não explicam as três pausas longas medidas. Os nomes mais próximos de endereços sem símbolo foram tratados como aproximados.

No binário instalado, a instrução imediatamente anterior ao retorno capturado em `read_line_from_file+0x4c` chama a entrada de relocação de `fopen`; `fgets` é chamado posteriormente. Foram 8 capturas. O paralelo terminou em cerca de 109 s, com 16 amostras de sobreposição e pico observado de um processo por provedor. A checagem automática de pós-teste comparou o INI principal com o hash antigo da rodada anterior e interrompeu a impressão do relatório. O `config.ini` principal tinha mtime anterior ao início da rodada atual. O catálogo e as métricas foram verificados diretamente nos artefatos coletados.

A captura aponta para contenção no caminho de `stdio` acionado pelo overlay. Ela não mostra qual thread segura o lock nem separa, por si só, a contenção causada pelos workers de qualquer outra atividade do processo. As capturas estão em `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-present-1/paralelo/{native-stacks.jsonl,slow-calls.tsv,run.log,res.csv}`.

## Comparação com o overlay desativado, 22/12/2026

O mesmo launcher de teste manteve `libmustage.so` carregada e definiu `DISABLE_HW_OVERLAY=1` só no processo da cópia. Os hashes das oito ROMs eram iguais aos da rodada com overlay. Com cache frio, um fetch por provedor e `-t 1`, terminou em 111 s. Houve 15 amostras de sobreposição; o pico observado foi um processo por provedor. Todos os oito comandos de fetch e os dez de geração/preview usaram `-t 1`. Os 21 arquivos do catálogo tiveram hashes idênticos aos do paralelo anterior. Os INIs do app principal foram comparados com hashes feitos no início desta rodada e passaram.

Com overlay, três chamadas de `present()` levaram de 19,2 s a 25,6 s. Com overlay desativado, nenhuma chamada de `present()` atingiu o limiar de registro de 35 ms e nenhuma pilha amostrada incluiu o trecho de atualização do brilho. A UI ainda teve 6 lacunas acima de 100 ms, contra 9 com overlay. A maior caiu de 25,570 s para 23,328 s.

As pausas que restaram ocorreram em `main.update/wifi`, a checagem periódica de rede na thread da interface. Três chamadas duraram cerca de 16,0 s, 19,8 s e 23,3 s. Nas duas mais longas, quase toda a duração foi medida dentro de `io.open()`. Isso separa a origem dos bloqueios de `present()` do problema mais amplo de chamadas síncronas que param a interface durante o paralelo. As capturas e os logs estão em `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-present-no-overlay-1/paralelo/`.

## Checagem de Wi-Fi em um worker, 22/12/2026

Na cópia isolada, o estado de Wi-Fi passou a ser consultado por um worker do LÖVE. A interface consome a última resposta disponível sem esperar. O início do ensaio aguarda a primeira resposta. O overlay continuou desligado pelo mesmo parâmetro, os hashes das oito ROMs eram iguais e os limites continuaram em um fetch por provedor e um thread por motor. As capturas estão em `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-present-async-wifi-1/paralelo/`.

| Configuração sem overlay | Tempo | Maior pausa da UI | Lacunas acima de 100 ms |
| --- | ---: | ---: | ---: |
| Checagem na UI | 111 s | 23.328 ms | 6 |
| Checagem no worker | 104 s | 7.974 ms | 4 |

No worker, três checagens ainda duraram 18.915 ms, 13.418 ms e 1.988 ms. Nenhuma coleta da resposta na interface atingiu 35 ms. A maior pausa remanescente mediu 7.945 ms na abertura de `io.popen()` durante `pump_pipeline`. Os oito comandos de fetch e dez comandos de geração/preview usaram `-t 1`, com 10 amostras de sobreposição e um processo por provedor. Os 21 arquivos de saída mantiveram os mesmos hashes e as mesmas 6 ROMs foram verificadas no catálogo. A mudança e o monitor ficaram restritos à cópia de teste.

## Despacho usando as chaves de cache do planejamento, 22/12/2026

Somente na cópia isolada, `begin_bulk()` passou a receber as chaves físicas de cache já resolvidas durante o planejamento. O despacho reaproveita a decisão de isolamento para as plataformas conhecidas. O overlay permaneceu desativado e a verificação de Wi-Fi continuou no worker. As mesmas oito ROMs tinham hashes iguais aos da rodada anterior.

| Configuração, sem overlay e com Wi-Fi no worker | Tempo | Maior pausa da UI | Lacunas acima de 100 ms |
| --- | ---: | ---: | ---: |
| Resolução também no despacho | 104 s | 7.974 ms | 4 |
| Chaves reaproveitadas do plano | 102 s | 19.604 ms | 3 |

O log confirmou duas chaves preparadas, nenhuma chave ausente e `BENCH_DISPATCH_POPEN 0`. A chamada de `io.popen()` que antes consumia quase oito segundos no despacho foi eliminada. Houve 15 amostras simultâneas e o pico observado foi um processo por provedor. Os oito comandos de fetch e os dez de geração/preview usaram `-t 1`. Os 21 arquivos de saída conservaram os mesmos hashes, com as mesmas 6 ROMs verificadas no catálogo.

A nova pausa longa terminou às 08:39:06 e coincide com 112 amostras da thread da interface em `futex_wait_queue_me`. No mesmo intervalo, nenhuma chamada cronometrada durou perto de 19,6 s. O teste confirma a remoção do `popen()` do despacho e ainda não identifica a chamada responsável por essa espera. Os dados estão em `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-present-planned-cache-1/paralelo/`.

## Captura de esperas longas em toda a thread da interface, 22/12/2026

O coletor da cópia passou a capturar a pilha nativa após 400 ms no mesmo `futex`, com o mesmo endereço da espera e sem avanço do contador de quadros. O gatilho também observa os intervalos entre as chamadas cronometradas. Duas rodadas com as mesmas oito ROMs repetiram o paralelo com overlay desligado, Wi-Fi no worker e chaves de cache reaproveitadas.

| Rodada | Tempo total | Maior lacuna da UI | Lacunas acima de 100 ms | Capturas de esperas longas |
| --- | ---: | ---: | ---: | ---: |
| `profile-ui-futex-1` | 108 s | 359 ms | 2 | 0 |
| `profile-ui-futex-2` | 102 s | 349 ms | 2 | 0 |

As lacunas acima de 100 ms ocorreram sem fetch ativo. O pico observado foi um fetch por provedor, cada comando de fetch usou `-t 1`, e o despacho registrou zero chamadas a `io.popen()` nas duas rodadas. As duas terminaram com 6 de 8 ROMs verificadas. A pausa anterior de 19,6 s não voltou a ocorrer, então o coletor não capturou a pilha que a originou. Os artefatos das rodadas ficam em `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-ui-futex-{1,2}/`.

## Amostra ampliada para 24 ROMs, 22/12/2026

A cópia isolada manteve o overlay desligado, o Wi-Fi no worker, as chaves de cache do planejamento e 1 ROM por fetch. A amostra preservou as oito ROMs anteriores e acrescentou oito por provedor. O paralelo frio terminou em 593 s. Foram 24 fetches, 22 ROMs geradas, 20 verificadas no catálogo, 2 ignoradas, 2 com falha e nenhuma pendente. Os 24 comandos de fetch e 24 de geração/preview usaram `-t 1`. Houve 63 amostras com os dois provedores ativos e nenhum pico acima de um processo por provedor. O despacho registrou zero chamadas a `io.popen()`. O catálogo continha 63 arquivos, os XMLs abriram e os hashes dos INIs originais passaram na comparação do início e do fim.

O coletor registrou uma espera em glibc `_IO_link_in` durante o primeiro `love.update()`, antes de `BENCH_START`. Não voltou a capturar o `futex` longo durante a execução. Houve 23 lacunas acima de 100 ms, das quais somente uma aconteceu com fetch ativo (109 ms). As duas maiores, 3.279 ms e 6.320 ms, ocorreram sem fetch ativo. `main.update/update_state` ocupou 3.253 ms e 6.132 ms nessas janelas, respectivamente. As amostras de thread nessas duas janelas estavam em execução (`R`), não em `futex`. `flush_idle_platforms` somou 5.661 ms ao longo da rodada. Isso localiza o próximo ponto a investigar no tratamento dos resultados, sem atribuir todo o tempo a uma única chamada de publicação.

Os artefatos ficam em `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-ui-futex-large-1/`. A rodada ampliada tem apenas o perfil paralelo e não mede ganho de tempo frente ao serial com as mesmas 24 ROMs. Os ajustes de diagnóstico e responsividade permanecem na cópia isolada.

## Critério de release e contas de provedores

Para decidir se o paralelo vale a pena, a comparação é de tempo total e resultado equivalente, com as mesmas 24 ROMs, rotas, cache frio inicial e limite de uma thread por motor. A configuração de referência serial usa um fetch global; o ensaio paralelo usa até dois fetches globais, um por provedor. As pausas foram registradas para diagnóstico e não são o critério desta decisão.

Um teste isolado de `ProviderRoutes.plan` em LuaJIT confirmou que a configuração funciona com apenas ScreenScraper, e também com ScreenScraper e TheGamesDB sem IGDB disponível. O caso com uma rota selecionada sem credencial retornou um erro que identifica o provedor afetado. O terceiro provedor é opcional. A validação só solicita credenciais para as rotas de plataformas selecionadas quando o modo é online.

### Comparação serial e paralela com a mesma amostra de 24 ROMs

| Perfil frio | Tempo total | Janela de fetch | ROMs verificadas | Arquivos do catálogo |
| --- | ---: | ---: | ---: | ---: |
| Serial, um fetch global | 626,044 s | 436,13 s | 20/24 | 63 |
| Paralelo, um fetch por provedor | 593,396 s | 405,74 s | 20/24 | 63 |

Os manifestos das ROMs, os caminhos e hashes dos 63 arquivos publicados e as contagens finais coincidiram. Houve 12 fetches do TheGamesDB e 12 do ScreenScraper em cada rodada, todos com `-t 1`. O paralelo economizou 32,65 s, ou 5,21% do tempo total do serial. Pouco mais de 30 s dessa diferença ocorreu na janela de fetch. O ensaio tem uma rodada por perfil, o que limita a conclusão sobre variabilidade dos serviços. O resultado sustenta manter o serial como padrão e adiar a promoção do paralelo nesta release. A saída serial está em `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-ui-futex-large-serial-1/serial/`.

## Smoke de release, 22/12/2026

Validação local repetida antes do smoke: 28 suítes Lua, sintaxe de todos os arquivos Lua, 9 testes Python, sintaxe do script de benchmark e `openspec validate add-multi-provider-scheduling --strict` passaram.

`tests/release_smoke.py` e `tests/release_smoke_driver.lua` rodam na cópia `ScrappyReleaseSmoke20261222`. Os 69 arquivos de `lib/`, `scenes/` e `helpers/` da cópia têm hashes iguais aos do repositório (fim de linha normalizado para LF). O driver entra só pelo `main.lua` da cópia e aciona os caminhos reais do Start, A e B. São quatro ROMs, com um produtor e somente a conta ScreenScraper, em: instalação nova, atualização, Classic, Consumer, reuso offline, cancelamento, rota alterada, retomada e replanejamento. A última etapa testa o paralelo opcional com dois provedores e sem conta IGDB.

O smoke foi aberto pelo menu do muOS e terminou com 35 de 35 verificações aprovadas. Todas as etapas com scraping, exceto o cancelamento, verificaram 4 de 4 ROMs e publicaram 12 arquivos.

| Etapa | Produtores | Tempo | Fetches | Maior pausa da UI | Resultado |
| --- | ---: | ---: | --- | ---: | --- |
| Instalação nova | 1 | - | 0 | - | Classic, sem rotas ativas e sem avisos |
| Atualização, sem as chaves de produtores | 1 | - | 0 | - | Modo Consumer e demais opções preservados |
| Classic, cache frio | 1 | 106,0 s | 2 processos ScreenScraper | 3.173 ms | 4/4, catálogo igual ao Consumer |
| Consumer, cache frio | 1 | 163,4 s | 4 ScreenScraper, pico de 1 | 1.355 ms | 4/4 |
| Offline com o cache do Consumer | 1 | 33,8 s | 0 | 1.354 ms | 4/4, catálogo igual ao Consumer |
| Cancelamento com 1 de 4 pronta | 1 | 44,0 s | 2 | 472 ms | 1/4, sem processo restante |
| Rota alterada, resposta B | 1 | - | 0 | - | Retomada recusada, checkpoint intacto |
| Retomada com a mesma rota | 1 | 113,3 s | 3 | 763 ms | 4/4, catálogo igual ao Consumer |
| Rota alterada, replanejar offline | 1 | 33,9 s | 0 | - | 4/4, job anterior guardado em `previous/` |
| Paralelo opcional, sem conta IGDB | 2 | 118,4 s | 2 TheGamesDB + 2 ScreenScraper, pico de 1 por provedor | 30.525 ms | 4/4 |

A configuração e o checkpoint do app principal, o catálogo real e as ROMs copiadas não mudaram. No paralelo, os arquivos de A2600 diferem dos demais porque vieram do TheGamesDB, e os de GBA são iguais.

Limitações: foi uma rodada por etapa. O tempo do paralelo não é comparável ao do Consumer serial deste smoke, porque A2600 usou outro provedor; a comparação válida é a de 24 ROMs acima. A pausa de 30,5 s confirma que o paralelo ainda pode congelar a interface no código da release, já que os ajustes de responsividade ficaram fora do app principal. As contagens são de processos do motor, não de requisições HTTP. O Start, o A e o B foram acionados pelo driver, não pelos botões físicos.

Artefatos: `/mnt/sdcard/scrappy-release-smoke-20261222/run-161055/` (`results.json` e `logs/`).

Em 22/12/2026 os artefatos dos ensaios foram removidos do aparelho. Os caminhos citados neste registro são históricos. Veja [o inventário](MUOS_TEMP_INVENTORY.md).
