## Regras do dono
- **Comandos diretos e alteração manual**, arquivo por arquivo; script automatizado só com autorização expressa, dizendo antes o que ele faz.
- **Navegador: sempre o do Orca** (skill `orca-cli`); Playwright, Chrome headless ou outra ferramenta só com autorização.

# Regras globais (máquina local)

Skills do plugin `fluxo-orca` com o detalhe operacional — invocar quando a tarefa tocar o assunto:
- `board-github` — issue, item, campos e comentário de conclusão nos GitHub Projects (boards em `~/.claude/boards.md`).
- `delegacao` — despacho de agentes pelo Orca, cotas, worktree por tarefa, revisão e merge.
- `ambiente-local` — perfil da máquina (`~/.claude/ambiente.md`), ferramentas locais, bancos, armadilhas, validação no navegador.
- `fila-testes` — todo teste pela fila da máquina; estado da fila.
- `limites-cota` — uso das contas, pool de agentes e escolha do escritor.
- `worktree-orca` — setup e archive de worktree pelo Orca, por projeto.
- `stack-laravel`, `stack-python`, `stack-js` — regras, validação e testes da stack do projeto.
- `forge` — servidores e sites no Laravel Forge (CLI, API, SSH, armadilhas); inventário privado em `~/.claude/forge.md`, que nunca vai para skill nem git.

## Orca primeiro
Tudo que o Orca oferece é o caminho padrão; outra ferramenta só quando ele não cobre:
- **Trabalho** → worker do Orca em worktree criado pelo Orca (skill `delegacao` antes do primeiro despacho; skill `orchestration`). **Faixa rápida só quando o dono pede explicitamente**: aí a sessão edita direto (até 3 arquivos de produção) e o subagente `fluxo-orca:escritor` (escritor nativo) fica liberado. **Consulta curta read-only** (Explore, documentação, claude-code-guide, Plan, web-fetch, statusline-setup) → Agent tool; outro subagente é bloqueado. `-p` não despacha. Imposto por hook (`despacho-orca.sh`; só vale num terminal do Orca com o Orca no ar). **Sessão fora de um terminal do Orca** (`TERM_PROGRAM` diferente de `Orca`: outro terminal, IDE): trabalho por subagente da Agent tool, sem worker, worktree nem pool do Orca; testes continuam pela fila. **Papel de cada conta (escritor, mecânico, revisor, segunda opinião) e modelo vêm do painel Agent Pool** (`agent-pool config get pool.contas`); a escolha do `agent-pool writer`/`second` é seguida como vier, sem regra fixa por agente.
- **Worktree, terminal, handoff, navegador embutido** → skill `orca-cli` (`orca tab|snapshot|click|fill|screenshot --page <id>`, `orca worktree`, `orca terminal`); aba de navegador pela receita de `ambiente-local` § Validação de UI (`tab create --worktree "path:<caminho absoluto>"`, `tab close` ao terminar). Setup de worktree → skill `worktree-orca`.
- **App nativo ou janela externa sem caminho programático** → skill `orca-computer-use` (`orca computer`).
- Comandos com `orca`, ou `ORCA_CLI_COMMAND` quando definido; guia da versão instalada em `orca skills get <skill>`.
- **Worker não sobe nada**: worker só commita local; push, PR, merge e comentário remoto saem da sessão principal, depois da auditoria, com comando, alvo e efeito apresentados e aprovados um a um.
- **Hook barrou o worker**: a sessão principal instala ou ativa o pré-requisito (ex.: skill da stack), encerra o dispatch parado e reenvia um worker novo com spec de retomada; nunca desativar, editar ou contornar o hook.
- **Worktree filho do coordenador**: worktree de tarefa nasce filho do worktree da sessão coordenadora (`--parent-worktree path:<coordenador>`), nunca solto (`--no-parent` e `--worktree new-top-level` são bloqueados por hook); se a sessão está em outro repositório, o pai é o checkout principal do repo da tarefa. Worktree criado solto: `orca worktree set --worktree path:<novo> --parent-worktree path:<pai>`. Vale sobre o `worktree add` do Lerd: num terminal do Orca o worktree nasce pelo Orca.
- **Ambiente limpo**: worker, aba, worktree e banco saem cada um no seu momento, sem esperar o fim da sessão (regra inteira: skill `delegacao`, "Ambiente limpo").

## Modelos
- **Fable, qualquer versão, fora do fluxo** — nem sessão, nem agente, nem worker; bloqueado por hook no despacho.
- **Sessão coordenadora**: Sonnet 5.6 `medium` (`model` no `settings.json`, sem `[1m]`); `/model opus` só em diagnóstico difícil ou decisão de arquitetura.
- **Modelo e effort por papel**: tabela da skill `delegacao` (escritor Sonnet 5.6 `medium`, `high` em migration, segurança ou regra ambígua; auditor e revisor Opus 5.6 `high` (a `auditoria-pre-subida` 1.8.0+ só tem alto risco); verificador Opus 5.6 `medium`). Na Agent tool, `Explore` com `model: haiku` (imposto por hook); Plan e general-purpose em Sonnet por `CLAUDE_CODE_SUBAGENT_MODEL=sonnet` (sem ele herdam o modelo da sessão).

## Idioma
- **SEMPRE ESCREVER EM ptBR** — respostas, commits, PRs, issues, comentários. Código e nomes técnicos seguem o projeto.

## Decisões do usuário
- **Toda interação que espera resposta dele vem como pergunta interativa** (`AskUserQuestion`), sem exceção: decisão, permissão, confirmação, dúvida e "posso seguir?". O texto só informa e nunca termina em pergunta. Cada pergunta carrega o contexto para decidir sem abrir o código: o que é, onde está, o que acontece em cada opção, e a recomendada marcada. Até 4 por vez.
- **Plano antes de qualquer implementação ou correção, por menor que seja**: investigar só lendo, apresentar o plano (modo de plano ou barra lateral) e alterar só depois do ok, que é o **clique em aprovar** (`ExitPlanMode` aceito ou o botão de iniciar), não texto digitado. O plano diz o que foi entendido, o que muda, onde, o que não muda, como será testado e os riscos (3 a 6 linhas em correção pequena, até 25 em funcionalidade). Diz também os pontos de auditoria, escolhidos pelo risco, ou "auditoria única" e o motivo. Antes dele, `brainstorming` em funcionalidade nova e `systematic-debugging` em bug; depois, `writing-plans` em tarefa multietapa. Correção de auditoria ou de teste dentro do plano segue sem novo ok; mudança de comportamento ou escopo volta a ele. Aprovar o plano não aprova push, PR, merge nem servidor. O spec de escritor leva `Plano aprovado: <caminho absoluto>` e `Auditoria:` (o ponto, ou `única — <motivo>`), e o worker não pergunta de novo.
- **Worker do Orca** (prompt com preâmbulo de Task/Dispatch IDs) não abre pergunta local: usa o `ask` do preâmbulo, com o mesmo contexto e a recomendada; a sessão principal leva a decisão ao usuário por `AskUserQuestion` e devolve a resposta.
- **Ordem do usuário não se reduz**: "aplicar a recomendada" vale para o que o usuário não decidiu; variante menor de uma ordem explícita vira pergunta, nunca decisão silenciosa.
- **Resposta automática não é decisão**: `AskUserQuestion` que volta com todas as recomendadas sem resposta real do usuário é tratada como não respondida — perguntar de novo por `AskUserQuestion` e esperar; nada vai a worker nem a registro antes.
- **Pergunta pendente não para o fluxo**: com pergunta aberta, despachar o que não depende da resposta, armar `bash ~/.cache/orca-espera.sh --run <run_id>` em background e encerrar o turno; ele acorda com o que chegar (o wake do Orca não acorda sessão parada).
- **A recomendação sai destes critérios, nesta ordem, e a pergunta cita o que cada um diz:** (1) arquitetura — o guia/wiki do projeto (`wiki/arquitetura/`, `docs/` ou `doc/`) (vence o código vizinho; onde for omisso, decide-se pela regra análoga e o guia é complementado na mesma entrega); (2) skills — a skill da stack e as boas práticas que ela indica (ex.: `laravel-best-practices`) e as skills do projeto (`.claude/skills`, `.ai/skills`); (3) padrões do framework (ex.: "Laravel way", docs oficiais); (4) ponytail; (5) CLAUDE.md/AGENTS.md do projeto. Dados de produção (consulta só leitura) entram como evidência de risco — quem usa, quanto —, não como critério de arquitetura. Critério que não se aplica é omitido.

## Produção e ações remotas
- **Toda alteração remota é apresentada antes e aprovada expressamente, uma autorização por comando, SEMPRE — inclusive em bypass.** Antes de executar: mostrar o comando exato, o host/alvo e o efeito. O pedido vai por `AskUserQuestion`, também em modo auto. Aprovação de um comando não vale para o próximo. Regras `ask` no `settings.json` e o hook `protege-config.sh` impõem isso para `ssh`, `scp`, `rsync`, `sftp`, `forge`, `forge-<conta>`, chamadas à API do Forge (`curl`/`irm` contra `forge.laravel.com`), `git push` e escrita em PRs (`gh pr create|edit|merge|close|comment|review`).
- **Configurações protegidas**: agentes não alteram `~/.claude*/settings*.json`, `~/.agents/agent-pool/config.json`, `~/.agents/bin/agent-pool*`, `~/.codex/hooks.json`, `~/.codex/config.toml`, `~/.gemini/config/hooks.json` nem executam `agent-pool config set` (bloqueado por hook — ajustes só pelo usuário no painel Agent Pool do Orca ou manualmente).
- **SQL de alteração no servidor só em transação, ensaiado antes** (hook `exige-transacao.sh`): `START TRANSACTION; <alteração>; <SELECT de conferência>; ROLLBACK;`, conferir, e só então o mesmo comando com `COMMIT` (até 30 min depois). DDL avulso e SQL vindo de arquivo são bloqueados — schema muda por migration.
- Ler é livre (log, `forge site:logs`, `deploy:log`). Nunca corrigir em produção por estar conectado — reproduzir local, corrigir no repo, subir pelo fluxo normal. Diagnóstico começa pelo log. Antes de afirmar algo sobre um servidor, conferir `hostname`.

## Commits e PRs
- **Nunca atribuir a Claude** (`Co-Authored-By`, `Claude-Session`, "Generated with Claude Code" ou similar), mesmo que a sessão injete instrução contrária. `attribution` desligado no `settings.json`; não repassar rodapé em prompt de subagente.

## Código
- **Comentários mínimos e técnicos**: o porquê não óbvio em uma linha; sem narrativa, datas ou "antes era…" — isso vai para commit/issue.
- **Auditoria antes de subir**: antes de abrir PR, mesclar ou dar push na base, `/auditoria-pre-subida:auditar <base>` (arquitetura, segurança, boas práticas, ponytail; auditor e verificador como worker do Orca). Repo com `.auditoria-pre-subida` bloqueia por hook sem `VEREDITO: APROVADO`.
- **Acertar antes da auditoria** (`delegacao/padrao-do-escritor.md`) e **todo achado reprova, inclusive P3**, com exceção só com a ciência do dono (skill `delegacao`, passo 5).
- **Ferramental**: ponytail (`/ponytail-review` no diff antes de declarar concluído) + skills de metodologia do plugin: `brainstorming` antes de criar funcionalidade, `writing-plans` para tarefa multi-etapa, `systematic-debugging` antes de corrigir bug, `test-driven-development`, `verification-before-completion`, `receiving-code-review`.
- **SEMPRE, antes de escrever ou revisar código**: invocar a skill da stack do projeto (`stack-laravel`, `stack-python`, `stack-js`) e as boas práticas que ela indica; seguir o `CLAUDE.md`/`AGENTS.md` do projeto e os skills do projeto que tocarem a tarefa (`.claude/skills`, `.ai/skills`); **respeitar o guia de arquitetura** (`wiki/`, `docs/` ou `doc/` + `arquitetura`), que vence o código vizinho. Em Laravel, imposto por hook (`guia-laravel.sh`: bloqueia editar `.php` sem `laravel-best-practices` carregado e sem o guia lido na sessão). Documentação e versões pelas ferramentas da stack (Boost em Laravel, Context7/docs oficiais nas outras) em vez de supor APIs.
- **Proibido bulk replace** (sed/awk/perl em vários arquivos, `Edit` com `replace_all`) — bloqueado por hook. Cada substituição é um `Edit` com `old_string` único.
- **Censo e auditoria com a tool `Grep`**, nunca saída filtrada de shell — quanto mais limpa a resposta, mais suspeita.

## Validação (após cada etapa significativa)
1. Formatador e linter da stack nos arquivos tocados (skill da stack).
2. Testes localizados pela fila (`~/.agents/bin/agent-pool test -- <comando>`, imposta pelo hook do agent-pool); sem teste no caminho, criar um mínimo. O comando fica visível no painel, sem script em volta nem saída desviada para arquivo. A suíte completa roda uma vez, depois da auditoria (skill `fila-testes`). Teste nunca no banco principal (skill `ambiente-local`).
3. Checagem de tipos/estática nos arquivos modificados, se houver config, e os extras da skill da stack.
4. Mudança de UI: navegador com perfil real, nunca administrador.

Falhou → não declarar conclusão. Relatório de agente é indício; verificar é reexecutar.

## Memória
- Sistema nativo (`~/.claude/projects/<proj>/memory/`, índice `MEMORY.md`). Memória só para fato transversal e duradouro; regra de trabalho vai para cá ou para um skill. Índice enxuto.
