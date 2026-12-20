# Evidência — simplify-scrape-checkpoint

## Ponto de partida (medido em improve-ui-responsiveness, RG35XX, 20/12/2026)

| Medida (journal JSON v1) | SFC real, 1.915 ROMs | Fixture 3k |
|---|---|---|
| `maint_recovery_check` (leitura antes do aviso) | 460 ms | 469 ms |
| `phase_checkpoint` (leitura na preparação) | 401 ms | 429 ms |
| Gravação forçada ao instalar o plano | ~0,8 s | 3,4 s |
| Gravação ao fechar o job | ~0,8 s | ~4,8 s |
| Pausa contínua depois da preparação | ~1,6 s | 8,6 s |

## Implementação

- `lib/scrape_checkpoint.lua`: armazenamento v2.
  - `<root>/current/job.txt` (resumo) e `p-<slug>.tsv` por plataforma, ordenado por nome, com `#end <n>`.
  - Gravação atômica: temporário, releitura, `fsync`, `rename`, `fsync`.
  - `previous/` por rename (só a última cópia) e `legacy/` para `scrape-job.0/.1`, que nunca são abertos.
- `lib/scrape_resume.lua`:
  - `decide` e `prompt` só a partir do resumo. Formato v1 e resumo ilegível viram `decision`. O aviso traz a posição e as ROMs concluídas.
  - `classify` usa `info(path)` (existência e tamanho) e nunca lê as saídas.
  - O `Job` mantém a API e grava por plataforma suja. A instalação do plano grava só `job.txt`, e `discard` não grava nada.
- Reconciliação: na retomada, o arquivo da plataforma é lido uma vez e vira um índice por nome.
  - Cada ROM atual reclama a sua linha. A ROM nova fica `pending`, e as linhas não reclamadas (ROM removida) somem na próxima gravação da plataforma.
  - É a mesma passada única do merge do design, implementada com índice. O resultado não depende da ordem das chamadas.
- `lib/scrape_prep.lua`:
  - Plataformas em ordem alfabética, sem diferenciar maiúsculas, nos dois modos; as ROMs já vinham ordenadas.
  - O checkpoint recebe pasta e nome relativo.
  - `finish_platform` libera o índice da plataforma, e `work_order` define M.
- `scenes/main.lua`:
  - Os checkpoints ficam em `data/checkpoints`, com `fs` do LÖVE.
  - A posição "N of M" acompanha a ROM com atividade mais recente: início de tarefa de geração, despacho do Consumer e evento terminal. Isso vale para Classic e Consumer.
  - A posição aparece no rótulo da plataforma, no aviso de retomada e no dashboard (`platform_index` e `platform_count`).

## Verificação local (20/12/2026)

- Lua (lupa/LuaJIT): as 19 suítes passam, incluindo:
  - `test_scrape_checkpoint`, `test_scrape_resume` e `test_scrape_recovery`, reescritas para o v2;
  - `test_scrape_prep`, com ordem alfabética e paridade Classic/Consumer: job interrompido no Classic retomado nos dois modos pula o mesmo conjunto;
  - `test_dashboard_state`.
- Sintaxe: `scenes/main.lua` e os módulos alterados passam.
- Python: `tests/test_scrape_dashboard.py` passa (8 testes, incluindo a posição).
- Microbenchmark (PC): arquivo de plataforma com 1.000 linhas leva 2,0 ms para gravar e ler; com 3.000 linhas, 6,8 ms (241 KB). A curva é linear (~2,2 µs por linha de 500 a 6.000 linhas). O teste exige que o custo por linha em 3.000 fique a até 1,5× do custo em 1.000.
- Preparação com 15.000 ROMs: continua dentro do orçamento de 8 ms por update.

## Verificação no RG35XX — Consumer, pasta real A2600 (20/12/2026)

Configuração: 602 entradas, só leitura, offline com o cache `atari2600`, catálogo isolado (`ckpt-a2600-consumer`).
Sequência executada pelo usuário: Re-plan, B, Resume, B, Resume até o fim.

| Etapa | Resultado |
|---|---|
| Primeiro start com `scrape-job.0/.1` (v1) | aviso "incompatible"; os arquivos foram movidos para `legacy/` sem leitura; Re-plan |
| B na 1ª execução | 30 consolidadas; aviso de retomada em seguida |
| Resume (2ª) | pulou exatamente 30 ("Resumed: 30"); B com 45 consolidadas no total |
| Resume (3ª) até o fim | pulou 45; gerou e consolidou 169; resumo `Completed: 214 of 602`, `Skipped: 388` (sem cache offline), `Failed: 0` |
| Arquivos | `job.txt` com 129 bytes (`finished=1`, `A2600 214/602`); `p-A2600.tsv` com 602 linhas ordenadas, 214 `consolidated`, e 214 caixas no catálogo |
| Fontes | `sources_unchanged=yes` |

| Medida | Journal v1 (improve-ui-responsiveness) | v2 |
|---|---|---|
| `maint_recovery_check` | 460 ms | 5 a 8 ms |
| `phase_checkpoint` | 401 ms | 6 a 15 ms |
| `start_to_first_render` | 466 ms | 14 a 16 ms |
| Pior `maint_checkpoint_flush` | ~800 ms (SFC) / 3,4 s (3k) | 20 ms nas execuções interrompidas; 176 ms na final (602 linhas, com fsync) |
| `maint_checkpoint_close` | 0,8 a 4,8 s | 0 a 10 ms |

**Observações**

- **Travamento fora do escopo, ainda presente.** A publicação da consolidação continua síncrona. Na execução final: `maint_flush_idle_platforms` com pior caso de 7.182 ms, `maint_flush_consolidation` com 4.136 ms, `max_gap` de 9.698 ms e 119 intervalos acima de 100 ms. No cancelamento, a última publicação levou ~1,2 s. Esse custo é a escrita e a verificação da arte (lote de 25 ROMs), não o checkpoint. Fica para uma change própria.
- **Estado da plataforma no resumo.** Fica `active` quando sobram ROMs puladas (sem cache), porque `done` conta só as consolidadas. É só informativo: a retomada não depende dele.

## Verificação no RG35XX — Classic, pasta real A2600, com corte de energia (20/12/2026)

Sequência: Start, B, Resume, corte de energia forçado, Start depois do boot, Resume até o fim.

| Etapa | Resultado |
|---|---|
| B na 1ª execução | `maint_checkpoint_flush` 18 ms; aviso de retomada em 9 ms |
| Corte de energia durante a 2ª | `job.txt` e `p-A2600.tsv` íntegros na volta (`#end`); aviso em 12 ms; Resume pulou 16 |
| 1ª retomada depois do boot | abortou com `ROM storage unavailable` (o app abriu antes de o cartão estar pronto); 3 linhas ficaram sem tamanho/mtime e foram refeitas como "needs changed" na tentativa seguinte |
| Retomada final | `Completed: 213 of 600`, `Failed: 0`, `Skipped: 387`; 197 geradas; `finished=1`; 213 `consolidated` = 213 caixas no catálogo |
| Custo do checkpoint | pior `maint_checkpoint_flush` 458 ms, `close` 4 ms |

Observação, fora do escopo: o corte também pegou o Skyscraper reescrevendo o cache `atari2600` (`quickid.xml` de 236 para 159 entradas). Por isso a contagem final é menor que a do Consumer, e as publicações síncronas continuam dando `max_gap` de ~9 s.
