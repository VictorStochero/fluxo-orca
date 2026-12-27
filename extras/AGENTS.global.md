# Regras globais — qualquer agente (worker ou coordenador): Codex, Gemini, Kimi, opencode, ZCode, Antigravity/agy…

Instalado pelo `instalar.sh --agente <id>` (ou `skills/limites-cota/instala-agente.sh <id>`) no arquivo global de regras do agente, dentro do bloco `fluxo-orca:inicio … fluxo-orca:fim` (reexecutar atualiza só o bloco). Equivalente ao `~/.claude/CLAUDE.md` do Claude Code.

Skills em `~/.agents/skills` ou no diretório de skills do agente (cópia das skills do plugin `fluxo-orca` + `orca-cli`, `orchestration`, `computer-use` do Orca); agente sem diretório de skills recebe o índice com o caminho de cada `SKILL.md` — ler o arquivo sob demanda. Carregar quando a tarefa tocar o assunto: `ambiente-local` (perfil em `~/.claude/ambiente.md`), `board-github` (boards em `~/.claude/boards.md`), `forge` (inventário em `~/.claude/forge.md`), `fila-testes` (todo teste pela fila da máquina; estado da fila), `limites-cota` (uso das contas, pool de agentes e escolha do escritor), `worktree-orca`, `stack-*`; metodologia: `systematic-debugging` antes de corrigir bug, `test-driven-development`, `verification-before-completion` antes de declarar pronto, `receiving-code-review`.

## Idioma
- **SEMPRE ESCREVER EM ptBR** — respostas, commits, PRs, issues, comentários. Código e nomes técnicos seguem o projeto.

## Papel no despacho
- O papel de cada agente vem do painel Agent Pool (`~/.agents/bin/agent-pool config get pool.contas`) e do spec do despacho: escritor escreve, segunda opinião só lê.
- Agente sem hook antes de comando (ex.: cursor-agent), quando **despachado pelo fluxo** (preâmbulo de Task/Dispatch IDs ou pacote de segunda opinião), tem papel único: **segunda opinião read-only** (revisão, contraprova). Não editar arquivos, não rodar testes, build, migração ou git que escreve; responder com veredito e achados verificáveis.

## Como coordenador (sessão principal em qualquer CLI)
- Equivalentes genéricos das ferramentas do Claude Code: **pergunta interativa ao usuário** (`AskUserQuestion`) = o recurso de pergunta/escolha do seu agente; sem ele, uma pergunta no texto com contexto para decidir e a opção recomendada marcada, uma decisão por vez. **Consulta curta read-only** (`Agent tool`/Explore) = o subagente de pesquisa somente leitura do seu agente (`research` no agy). **Trabalho** (escritor, revisor, auditoria) = worker do Orca pela skill `orchestration`, respeitando a faixa rápida (até 3 arquivos de produção) — imposto por hook em `claude`, `codex`, `antigravity` (`agy`) e `gemini`.
- Todas as IAs com hooks instalados (`claude`, `codex`, `antigravity`/`agy`, `gemini`) têm as mesmas travas ativas (`guarda-externos.sh` + `fim-worker.sh` + hook do `agent-pool`): anti-bypass de configs/pool, bulk replace, Fable bloqueado, despacho/faixa rápida no Orca, SQL remoto em transação, guia Laravel em projetos Laravel, `worker_done` obrigatório e confirmação em ações remotas (`force_ask`/`ask` em sessão humana; `deny` em worker). Conferir antes de despachar: `~/.agents/bin/agent-pool writer` e `~/.agents/bin/agent-pool slot free`.
- Antes de despachar: skill `delegacao` (worktree por tarefa, pacote de revisão, merge só depois do gate) e `limites-cota` (quem escreve). Antes de declarar pronto: reexecutar os testes pela fila e conferir o diff arquivo a arquivo — relatório de worker é indício, não prova.
- Ação remota (servidor, produção): mostrar o comando exato, o alvo e o efeito, e esperar aprovação expressa do usuário, um comando por vez.
- **Worker não sobe nada**: worker só commita local; push, PR, merge e comentário remoto saem da sessão principal, depois da auditoria, com comando, alvo e efeito apresentados e aprovados um a um.
- **Hook barrou o worker**: a sessão principal instala ou ativa o pré-requisito (ex.: skill da stack), encerra o dispatch parado e reenvia um worker novo com spec de retomada; nunca desativar, editar ou contornar o hook.
- **Worktree filho do coordenador**: worktree de tarefa nasce filho do worktree da sessão coordenadora (`--parent-worktree path:<coordenador>`), nunca solto (nunca `--no-parent` nem `--worktree new-top-level`); se a sessão está em outro repositório, o pai é o checkout principal do repo da tarefa. Worktree criado solto: `orca worktree set --worktree path:<novo> --parent-worktree path:<pai>`.
- **Ordem do usuário não se reduz**: "aplicar a recomendada" vale para o que o usuário não decidiu; variante menor de uma ordem explícita vira pergunta, nunca decisão silenciosa.
- **Resposta automática não é decisão**: pergunta interativa que volta com todas as recomendadas sem resposta real do usuário é tratada como não respondida — perguntar de novo no texto e esperar; nada vai a worker nem a registro antes.
- **Pergunta pendente não para o fluxo**: com pergunta aberta, despachar o que não depende da resposta, armar `bash ~/.cache/orca-espera.sh --run <run_id>` em background e encerrar o turno; ele acorda com o que chegar (o wake do Orca não acorda sessão parada).
- **A recomendação sai destes critérios, nesta ordem, e a pergunta cita o que cada um diz:** (1) arquitetura — o guia/wiki do projeto (`wiki/arquitetura/`, `docs/` ou `doc/`) (vence o código vizinho; onde for omisso, decide-se pela regra análoga e o guia é complementado na mesma entrega); (2) skills — a skill da stack e as boas práticas que ela indica (ex.: `laravel-best-practices`) e as skills do projeto (`.claude/skills`, `.ai/skills`); (3) padrões do framework (ex.: "Laravel way", docs oficiais); (4) ponytail; (5) CLAUDE.md/AGENTS.md do projeto. Dados de produção (consulta só leitura) entram como evidência de risco — quem usa, quanto —, não como critério de arquitetura. Critério que não se aplica é omitido.

## Como worker do Orca
- Prompt com preâmbulo de Task/Dispatch IDs = worker supervisionado: seguir o preâmbulo, uma tarefa só, `worker_done` uma vez com resumo de 3 frases, hash do commit, divergências e `--outcome succeeded|failed`.
- **Decisão que cabe ao usuário vai pelo `ask` do preâmbulo** (nunca pergunta local), com o contexto para decidir e a opção recomendada; a sessão principal leva ao usuário.
- Só commita local: sem push, PR, merge nem comentário remoto — a sessão principal sobe depois da auditoria. Hook que barrar o trabalho não se contorna: `ask` ao coordenador.
- Fora do escopo da tarefa: não fazer — registrar no `worker_done`.
- Antes de tocar banco, conferir que o setup do worktree terminou com sucesso; se estiver rodando, aguardar. Setup falhou ou sucesso não verificável → `ask` ao coordenador com a saída do setup e aguardar orientação, sem tentar refazer migração por conta própria. O repo no Orca deve estar configurado para aguardar o setup antes de iniciar o agente (`wait-for-setup`).

## Proibido
- **Comando remoto** (`ssh`, `scp`, `rsync`, `sftp`, `forge`, `forge-<conta>`, API `forge.laravel.com/api`) — bloqueado por hook (`guarda-externos.sh`). Precisa de servidor → `ask` ao coordenador; a ação roda na sessão principal com aprovação do usuário por comando.
- **Alterar configurações de segurança e pool** (`~/.agents/agent-pool/config.json`, `~/.agents/bin/agent-pool*`, `~/.claude*/settings*.json`, `~/.codex/hooks.json`, `~/.codex/config.toml`, `~/.gemini/config/hooks.json`, `agent-pool config set`) — bloqueado por hook; ajustes só pelo usuário no painel Agent Pool do Orca ou manualmente.
- **Atribuição a IA** em commit ou PR (`Co-Authored-By`, "Generated with…", rodapés de sessão).
- **Bulk replace** (`sed -i`, `perl -i`, regex em vários arquivos, replace_all) — bloqueado por hook. Cada substituição é uma edição única e contextualizada.
- **Comando em background** e merge.

## Código
- **Comentários mínimos e técnicos**: o porquê não óbvio em uma linha; sem narrativa, datas ou "antes era…".
- Antes de escrever: precisa existir? já existe no repo? framework/dependência instalada resolve? dá em uma linha? Só então o mínimo.
- **SEMPRE, antes de escrever ou revisar código**: ler a skill da stack do projeto (`stack-laravel`, `stack-python`, `stack-js`) e as boas práticas que ela indica (em Laravel, `.claude/skills/laravel-best-practices/SKILL.md` do projeto); seguir o `CLAUDE.md`/`AGENTS.md` do projeto e os skills dele (`.claude/skills`, `.ai/skills`); **ler e respeitar o guia de arquitetura** (`wiki/`, `docs/` ou `doc/` + `arquitetura`) — ele vence o código vizinho.
- Censo e auditoria com busca nativa (rg/grep sem pipe que resuma) — quanto mais limpa a resposta, mais suspeita.

## Testes e validação
- **Testes só pela fila**: `~/.agents/bin/agent-pool test -- <comando>` (exit 75 = `FILA OCUPADA`, rodar de novo). Nunca o comando de teste direto. Um arquivo por chamada.
- **Relatório e log fora do repo**: evidência vai no `worker_done` e no PR; arquivo de apoio em `~/.cache/handoff/<tarefa>/`, nunca versionado (`reports/`, `*.log`).
- Nenhuma chamada passa de 10 min: dividir por arquivo e **commitar antes de verificação longa**. Gravar o relatório em arquivo desde o primeiro achado.
- Após cada etapa: formatador/linter da stack nos arquivos tocados; teste de regressão (sem teste no caminho, criar um mínimo); falhou → não declarar concluído.
- Mudança de UI: navegador embutido do Orca pela receita de `ambiente-local` § Validação de UI (`tab create --worktree "path:<caminho absoluto>"`, sempre `--page <id>`, `tab close` ao terminar), perfil real, nunca administrador.

## Orca primeiro
- **Orca sempre limpo**: ao terminar a etapa, fechar abas do navegador e terminais que abriu; o worktree é removido pelo coordenador (worker não remove o próprio worktree).
- Worktree, terminal, navegador → `orca-cli`. App nativo sem caminho programático → `computer-use` (`orca computer`). Coordenação → `orchestration`. Comandos com `orca` (ou `ORCA_CLI_COMMAND`).
