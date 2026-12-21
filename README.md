<p align="center">
  <img src="banner/banner1.png" alt="Scrappy" width="60%">
</p>

# Scrappy — GodOfSun fork

[Português (Brasil)](#português-brasil) · [English](#english)

## Português (Brasil)

### Sobre este fork

Este é um fork independente de [saitamasahil/scrappy](https://github.com/saitamasahil/scrappy), que por sua vez dá continuidade ao [Scrappy original de Gabriel Freire (gabrielfvale)](https://github.com/gabrielfvale/scrappy). O Scrappy é um scraper de artes para muOS, escrito em Lua com LÖVE e integrado ao Skyscraper, que obtém e armazena recursos e gera artes a partir de layouts XML.

Sou Hélio Formaggio (GodOfSun), arquiteto de software e entusiasta de jogos retrô. A motivação deste fork surgiu de uma necessidade pessoal: processar uma coleção de mais de 15 mil ROMs em um RG35XX sem perder horas de trabalho quando uma ROM falha ou o processamento é interrompido. A prioridade é preservar o progresso, melhorar a confiabilidade e reduzir o tempo de processamento sem comprometer os dados existentes.

O desenvolvimento foi auxiliado por IA e organizado com OpenSpec para tornar requisitos, decisões, testes e resultados rastreáveis. A pasta `openspec/` documenta esse processo; ela não é necessária para executar o aplicativo.

### Principais mudanças

- Tratamento de nomes de ROMs problemáticos, isolamento de falhas e verificação individual de resultados.
- Modo Consumer opcional, com filas limitadas, exclusão mútua por cache e separação entre obtenção, geração e publicação de artes.
- Consolidação incremental, checkpoints persistentes por plataforma, cancelamento seguro e retomada.
- Indicadores de progresso, dashboard e melhorias de responsividade; publicação assíncrona e workspaces isolados do motor.
- Busca de ROMs em lotes, opcional por provedor, e até dois produtores opcionais para caches distintos.
- Testes automatizados e validação no RG35XX com muOS, incluindo uma simulação sem rede de 15.000 itens.

### Estado da versão

Primeira pré-release independente, com o modo Classic como padrão e Consumer opcional. O Consumer utiliza um produtor por padrão; processamento em lote e dois produtores exigem configuração explícita. O teste com dois motores reduziu o tempo médio de 84 s para 68 s em um cenário pequeno com TheGamesDB, mas causou pausas de até 11,6 s na interface. Portanto, dois produtores continuam experimentais. O ganho de lotes depende do provedor; somente TheGamesDB foi exercitado em lote online através do aplicativo. IGDB e ScreenScraper foram testados em sondas do motor, mas ainda precisam dessa validação no aplicativo.

Não há distribuição automática de trabalho entre provedores nem fallback automático nesta versão. Não foi realizada uma execução integral das mais de 15 mil ROMs. Outros dispositivos e versões de muOS não foram validados por este fork.

### Instalação

1. Faça backup de sua configuração, cache, checkpoints e catálogo de artes.
2. Baixe o pacote completo `.muxapp` em [Releases deste fork](https://github.com/GodOfSun/scrappy/releases), quando publicado (não baixe o ZIP do código-fonte).
3. Copie o pacote para `/mnt/mmc/MUOS/ARCHIVE` e instale-o pelo **Archive Manager** do muOS.
4. Abra **Scrappy** na seção de aplicativos. As duas versões usam o mesmo nome e diretório de instalação; não instale uma sobre a outra sem backup.
5. Consulte o [FAQ](FAQ.md), o [exemplo de configuração](config.ini.example) e a [documentação de artes do muOS](https://muos.dev/installation/artwork).

Atualizações deste fork são manuais; o atualizador OTA herdado foi desabilitado para não substituir o fork por uma versão upstream. Ao retornar a um binário anterior, checkpoints v3 dos dois produtores podem exigir replanejamento; faça backup antes de trocar de versão.

### Desenvolvimento e documentação

- [Revisão técnica em português](DOC/SCRAPPY_REVISAO_TECNICA_PT.md)
- [Evidências dos testes](tests/)
- [Especificações e mudanças](openspec/)

Para compilar o pacote completo, use `./build.ps1 --full` (Windows/PowerShell) ou `./build.sh --full` (Linux, Bash e zip). Faça o build a partir de uma cópia limpa, sem cache, logs, credenciais ou ROMs pessoais. O pacote é gerado em `build/`.

### Créditos e agradecimentos

Este trabalho não existiria sem Gabriel Freire, criador do Scrappy, e saitamasahil, responsável pelo fork que serviu de base para este projeto. Agradeço a ambos e a todos os colaboradores pelo trabalho e pela oportunidade de contribuir. Este fork não é uma release oficial dos projetos upstream. Consulte os créditos completos ao final deste documento.

Contribuições são bem-vindas em [GodOfSun/scrappy](https://github.com/GodOfSun/scrappy). O código do Scrappy mantém a [licença MIT](LICENSE.md); dependências e componentes de terceiros mantêm suas próprias licenças.

## English

### About this fork

This is an independent fork of [saitamasahil/scrappy](https://github.com/saitamasahil/scrappy), which continues the [original Scrappy by Gabriel Freire (gabrielfvale)](https://github.com/gabrielfvale/scrappy). Scrappy is an artwork scraper for muOS, written in Lua using LÖVE and backed by Skyscraper to fetch, cache and generate artwork from XML layouts.

I am Hélio Formaggio (GodOfSun), a software architect and retro gaming enthusiast. This fork started with a personal need: processing a collection of more than 15,000 ROMs on an RG35XX without losing hours of work when a ROM fails or processing is interrupted. The priority is to preserve progress, improve reliability and reduce processing time without compromising existing data.

Development was AI-assisted and organized through OpenSpec to make requirements, decisions, tests and evidence traceable. The `openspec/` directory documents that workflow; it is not required at runtime.

### Main changes

- Safer ROM filename handling, fault isolation and individual outcome verification.
- Optional Consumer mode with bounded queues, cache exclusion and separate artwork fetching, generation and publication.
- Incremental consolidation, persistent per-platform checkpoints, safe cancellation and resume.
- Progress indicators, dashboard and improved responsiveness; asynchronous publication and isolated engine workspaces.
- Opt-in per-provider ROM batching and up to two optional producers for distinct caches.
- Automated tests and RG35XX/muOS validation, including a 15,000-item offline scheduler simulation.

### Release status

First independent pre-release, with Classic mode as the default and Consumer as an option. Consumer defaults to one producer; batching and two producers require explicit configuration. Two engines reduced mean runtime from 84 s to 68 s in a small TheGamesDB workload, but caused UI stalls of up to 11.6 s. Two producers therefore remain experimental. Batching benefits vary by provider; only TheGamesDB has been exercised with online batches through the app. IGDB and ScreenScraper were tested through engine probes but still need that app-level validation.

Automatic cross-provider scheduling and fallback are not included. A full run of the 15,000-plus ROM collection has not been completed, and other handhelds or muOS versions have not been validated by this fork.

### Installation

1. Back up your configuration, cache, checkpoints and artwork catalogue.
2. Download the full `.muxapp` package from [this fork's Releases](https://github.com/GodOfSun/scrappy/releases), once published (not the source-code ZIP).
3. Copy it to `/mnt/mmc/MUOS/ARCHIVE`, then install it using muOS **Archive Manager**.
4. Open **Scrappy** in Applications. Both versions use the same application name and installation directory; do not install one over the other without a backup.
5. See the [FAQ](FAQ.md), [configuration example](config.ini.example) and [muOS artwork documentation](https://muos.dev/installation/artwork).

Updates are manual for this fork; the inherited OTA updater has been disabled to avoid replacing this fork with an upstream build. Older binaries may require replanning when encountering v3 checkpoints created with two producers; back up before switching versions.

### Development and documentation

- [Technical review in English](DOC/SCRAPPY_TECHNICAL_REVIEW_EN.md)
- [Test evidence](tests/)
- [Specifications and changes](openspec/)

To build the full package, run `./build.ps1 --full` (Windows/PowerShell) or `./build.sh --full` (Linux, Bash and zip). Build from a clean checkout without personal caches, logs, credentials or ROMs. The package is generated in `build/`.

### Credits and thanks

None of this work would exist without Gabriel Freire, the original creator, and saitamasahil, whose fork provided the foundation for this project. Thank you both, and all the contributors, for your work and the opportunity to contribute. This is not an official release from either upstream project. Full acknowledgements follow below.

Contributions are welcome at [GodOfSun/scrappy](https://github.com/GodOfSun/scrappy). Scrappy's code retains its [MIT license](LICENSE.md); third-party dependencies and components retain their respective licenses.

## Shared resources / Recursos compartilhados

### Visual tour / Visão geral (upstream screenshots)

<p align="center">
  <img src="showcase/showcase1.png" width="85%">
</p>
<p align="center">
  <img src="showcase/showcase2.png" width="85%">
</p>
<p align="center">
  <img src="showcase/showcase3.png" width="85%">
</p>
<p align="center">
  <img src="showcase/showcase4.png" width="85%">
</p>
<p align="center">
  <img src="showcase/showcase5.png" width="85%">
</p>
<p align="center">
  <img src="showcase/showcase6.png" width="85%">
</p>
<p align="center">
  <img src="showcase/showcase7.png" width="85%">
</p>
<p align="center">
  <img src="showcase/showcase8.png" width="85%">
</p>
<p align="center">
  <img src="showcase/showcase9.png" width="85%">
</p>
<p align="center">
  <img src="showcase/showcase10.png" width="85%">
</p>

### White grid boxes / Caixas brancas no Grid View

If white boxes tint artwork in themes such as OneTwo, add the following to `/MUOS/theme/override/muxplore.ini`. / Caso caixas brancas apareçam sobre as artes em temas como OneTwo, adicione ao arquivo indicado:

```ini
[grid]
CELL_DEFAULT_IMAGE_RECOLOUR_ALPHA = 0
CELL_FOCUS_IMAGE_RECOLOUR_ALPHA = 0
```

### Resources / Recursos e créditos de terceiros

- **muOS Artwork Documentation** - Official guide on muOS artwork catalogue paths and structure [muOS Docs](https://muos.dev/installation/artwork)
- **Skyscraper** - Artwork scraper framework by Gemba [Skyscraper on GitHub](https://github.com/Gemba/skyscraper)
- **ini_parser** - INI file parser by nobytesgiven [GitHub](https://github.com/nobytesgiven/ini_parser)
- **nativefs** - Native filesystem interface by EngineerSmith [GitHub](https://github.com/EngineerSmith/nativefs)
- **timer** - Lightweight timing library by vrld [GitHub](https://github.com/vrld/hump)
- **boxart-buddy** - A curated box art retrieval library & used mask PNG assets from `assets/image/mix/mask` [GitHub](https://github.com/boxart-buddy/boxart-buddy)
- **LÖVE** - framework for 2D games in Lua [Website](https://love2d.org/)
- **LÖVE aarch64 binaries** - LOVE2D binary files for aarch64 [Arch Linux Arm](https://archlinuxarm.org/packages/aarch64/love) and [Cebion](https://github.com/Cebion/love2d_aarch64)

### Special thanks / Agradecimentos especiais

- **chronoss09** - for testing infinite test builds of scrappy and providing custom console frames [GitHub](https://github.com/chronoss09)
- **10NES** - for testing and providing detailed feedback on the bug report
- **Snow (snowram)** - for the initial Qt5 build work that inspired the Qt6 upgrade [Kofi](https://ko-fi.com/snowram)
- **Portmaster and their devs** - for great documentation on porting games/software for Linux handhelds [Portmaster](https://portmaster.games/porting.html)
- **Scrappy's original developer [Gabriel Freire](https://github.com/gabrielfvale)** - for creating Scrappy and laying the foundation for this project. Support their work at [Kofi](https://ko-fi.com/gabrielfvale)
- **JochemKuipers** - for integrating IGDB support [GitHub](https://github.com/JochemKuipers)
- **SethG911** - for fixing scraping hangs and adding concurrency controls [GitHub](https://github.com/SethG911)
- **TheWalruzz** - for updating storage paths & adding Fluent theme compatible template [GitHub](https://github.com/TheWalruzz)
- **antiKk** - for invaluable technical guidance, detailed logs, and testing to enable **RG Vita Pro** support [GitHub](https://github.com/antiKk)
- **bulkh** - for the amazing UI sounds from the OneTwo theme [GitHub](https://github.com/bulkh/OneTwo)
- **MIMI** - for providing the XML artwork template for Trimui Brick [GitHub](https://github.com/indigo206888)
- Testers and many other contributors

### Support the upstream projects / Apoie os projetos upstream

- [saitamasahil on Ko-fi](https://ko-fi.com/saitamasahil)
- [Gabriel Freire on Ko-fi](https://ko-fi.com/gabrielfvale)
