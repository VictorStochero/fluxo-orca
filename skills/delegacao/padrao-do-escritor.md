# Padrão do escritor (vale para todo spec de escritor)

A auditoria só confere; quem acerta a arquitetura e os padrões é o escritor, antes de escrever. A meta é a auditoria reprovar no máximo uma vez: cada reprovação custa outra rodada. O coordenador copia este texto (ou aponta para ele) em todo spec de escritor, no começo.

## Antes do código
O dono já aprovou o plano (`Plano aprovado: <arquivo>` no spec): leia-o e não pergunte de novo o que ele decidiu; mudança de comportamento ou escopo vai por `ask`.

1. Ler a página do guia de arquitetura do projeto (`wiki/`, `docs/` ou `doc/` + `arquitetura`: índice e as páginas que o assunto toca) e listar as regras que valem para a tarefa. O guia vence o código vizinho.
2. Achar 1 ou 2 implementações vizinhas já aprovadas do mesmo tipo (Action, Policy, Job, comando, tela, teste) e copiar o padrão: onde mora a regra de negócio, nomes, pastas, injeção, exceções, textos, testes. Migration de dado: copiar também a irmã mais próxima (mesmas condições de junção, mesmo `down()`).
3. Gravar, fora do repositório (`~/.cache/handoff/<tarefa>/plano.md`), em até 8 linhas: arquivos novos ou tocados, a camada de cada um, a regra do guia que o justifica e o vizinho copiado.
4. Ler os critérios do auditor (a pasta `criterios/` do plugin `auditoria-pre-subida`, se instalado) e o checklist do guia do projeto, e guardar o que se aplica ao diff.
5. **Tabela de casos**: sai do plano aprovado, item a item, não só do resumo do spec (item do plano, da parte que o spec manda fazer, sem caso → `ask`). O que pode variar (entrada, estado, perfil, caminho, forma) com o resultado esperado; cada caso perigoso (conteúdo de fora, permissão, falha de leitura) leva várias formas, não um exemplo. Vira teste antes da implementação, visto falhar. Quem cria trava ou estado compartilhado lista também as falhas dele (dono morto ou suspenso, soltura que falha, sumiço entre listar e ler).
6. **Corrigir a família, não o exemplo**: causa, irmãos do defeito listados e testados, no uso comum e no que a branch toca.

## Antes do `worker_done`
- **Ponto de auditoria** (`Auditoria:` no spec): chegou nele, mande o `worker_done` do trecho e espere; a próxima tarefa só depois da auditoria.
- Conferir o diff inteiro, arquivo por arquivo: "arquivo → regra do guia atendida". Arquivo sem regra que o justifique, ou na camada errada: refazer agora.
- Arquivo novo ou reescrito entra no analisador estático do projeto, se ele mantém uma lista (ex.: `phpstan-refatoracao.neon`).
- Todo teste de correção falha sem a correção; teste não depende de autoincrement nem de ordem de execução.
- Corrigir TUDO o que a conferência achar numa rodada só.
- Os que mais reprovam: **correção** (ponytail P1); **navegador** (entrega E4: cada tela tocada com perfil real, antes × depois, ação exercitada, evidência no relatório); **enxugamento** (P6: código morto, helper que já existe, abstração sem segundo uso).
- No que decide (trava, permissão, cálculo, regra), os mesmos casos na versão anterior e na nova, com cada diferença explicada. **Nada em aberto**: furo visto se corrige ou vira `ask`. Estado que não foi conferido nunca aparece como certo.
- Revisar o próprio diff como o auditor, perguntando “ache o caso que quebra”: entrada vazia ou nula; caminho alternativo que contorna a regra nova (renomear, commit sem auditor, falha no meio); chamadores e cópias da mesma função (Grep).
- O `worker_done` leva três seções no corpo (`--body` literal ou `--body-file` já gravado), cada título em linha própria:
  - `Evidência`: por item, não só “conferido”: critério → caso testado ou `arquivo:linha` conferido, com o resultado dessa revisão.
  - `Tentei quebrar`: o que se tentou e o resultado.
  - `Limites`: o que não cobre, ou "nenhum".

  Com `Papel: escritor` no spec, o hook barra o envio sem `Evidência` ou `Tentei quebrar`.

## Hook barrou: obedecer
Hook existe para ser obedecido. Se um hook negar uma ação (por exemplo, guia de arquitetura não lido), PARE: cumpra o pré-requisito que ele pede (ler o guia, carregar a skill) ou use o `ask`. Nunca refaça a mesma edição por outro caminho (script, `sed`, heredoc, outra ferramenta) nem desative, edite ou contorne o hook. Contornar é falha grave e se relata no `worker_done` como tal. Para criar ou editar arquivo, usar as ferramentas de edição, não heredoc.

## Correção depois da auditoria
Antes do novo `worker_done`, conferir também o que a própria correção mexeu (chamadores, testes, enxugamento) e rodar só os testes tocados por ela.

Antes de despachar auditor, o coordenador lê o diff inteiro, roda os testes tocados e grava a conferência em `~/.cache/handoff/<tarefa>/`; na segunda reprovação para, acha a causa raiz e leva plano novo ao dono; o escopo fecha na primeira auditoria, e pedido novo vai em outra branch, no mesmo dia (a parcial num ponto marcado não conta como reprovação, e as tarefas que o plano deixou para depois seguem no escopo). O coordenador junta TODOS os achados (auditor principal, segurança e decisões do dono) e manda numa mensagem só; reaudita só depois da correção completa, e só o que mudou. Terminal de worker concluído que mostrar "No conversation found with session ID" não retoma a sessão: o coordenador abre um escritor novo com um spec de retomada (worktree, HEAD, arquivo de correções, as regras acima).
