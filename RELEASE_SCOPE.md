# Scrappy — escopo da release

## Decisão fechada

- A release usa **um produtor de fetch por padrão** (`pipelineProducers=1`). Configurações antigas e o modo Classic mantêm o comportamento atual.
- O paralelo fica **experimental e configurável** no Consumer. O perfil recomendado para teste é de até dois fetches no total, um por provedor e uma thread por instância do Skyscraper. Os caches físicos precisam ser distintos para haver sobreposição.
- Nenhum usuário precisa configurar os três provedores. Uma conta permite o fluxo serial. Duas contas já permitem testar o paralelo. Credenciais são exigidas apenas para os provedores usados pelas plataformas selecionadas no modo online. Sem troca automática de provedor.

## Perfil opcional para teste

Use os nomes de pastas reconhecidos pelo aparelho. O exemplo mantém um fetch por provedor e uma ROM por execução do motor. Preserve as demais opções do arquivo instalado.

```ini
[main]
scrapePipelineMode=consumer
pipelineProducers=2
pipelineOverlap=1
engineWorkspaces=1
pipelineFetchBatchSize=1

[pipelineProviderRoutes]
A2600=thegamesdb
GBA=screenscraper

[pipelineProviderCaps]
thegamesdb=1
screenscraper=1
```

Para voltar ao fluxo serial, defina `pipelineProducers=1`. As rotas explícitas podem continuar em uso. O exemplo pressupõe credenciais válidas e autorização para usar os serviços escolhidos. Ports mantém a regra já existente.

## Evidência da decisão

No RG35XX, com as mesmas 24 ROMs, as mesmas rotas e cache frio, o serial levou 626 s e o paralelo 593 s. O ganho total foi de 33 s (5,2%). Ambas as rodadas verificaram 20 ROMs e publicaram os mesmos 63 arquivos, com hashes idênticos. Foi uma rodada por modo. O critério para reconsiderar o padrão é ganho total consistente com catálogo equivalente. As pausas medidas não são um critério de liberação desta release.

Consulte [o registro dos testes](tests/multi_provider_scheduling_trace.md) para os dados e [a lista de tarefas do OpenSpec](openspec/changes/archive/2026-12-22-add-multi-provider-scheduling/tasks.md), concluída e arquivada em 22/12/2026.

## Instruções para o próximo agente

1. Leia este arquivo e confira o estado do repositório. Trate este escopo como a decisão do usuário. Retome apenas a tarefa solicitada no novo chat.
2. Para preparar a release, verifique o padrão de um produtor em instalação nova e em atualização. Faça o smoke de Classic e Consumer com uma única conta, incluindo reutilização de cache offline e cancelamento/retomada do checkpoint. Registre o resultado real e os itens pendentes do OpenSpec.
3. Para testar o paralelo, use uma cópia isolada e mantenha o limite de um fetch por provedor e `-t 1` por motor. Compare serial e paralelo com o mesmo conjunto de ROMs, rotas, template e estado inicial do cache. Registre tempo total, ROMs verificadas e hashes do catálogo. Verifique que dois provedores funcionam sem credencial para o terceiro.
4. A desativação do overlay, o Wi-Fi no worker, o reaproveitamento das chaves de cache no despacho e os coletores de pilha foram experimentos na cópia isolada. Qualquer incorporação ao app principal exige uma tarefa separada.
5. Abra [o inventário de arquivos temporários no RG35XX](tests/MUOS_TEMP_INVENTORY.md) apenas se precisar retomar testes ou fazer limpeza no aparelho. Mantenha credenciais fora de logs e relatórios.

**Para chamar em outro chat:** “Leia `RELEASE_SCOPE.md` no repositório Scrappy e siga esse escopo para a tarefa que vou pedir.”
