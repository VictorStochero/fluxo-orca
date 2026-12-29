# Containers: DDEV, Sail e compose (Docker ou Podman)

- **Comandos do projeto rodam dentro do container**; `git` sempre no host. Misturar (`php artisan` no host num projeto DDEV) usa o banco errado.
- Motor: Docker Desktop (Windows/macOS, WSL2 no Windows), Docker Engine (Linux), OrbStack (macOS) ou **Podman** (rootless; Podman Desktop no Windows/macOS).

## DDEV
- `ddev config --project-name=<pasta>`, `ddev start|stop`, `ddev delete --omit-snapshot --yes <projeto>` (sem `--yes` trava pedindo confirmação). URL `https://<projeto>.ddev.site` (curinga de subdomínio incluso).
- `ddev composer`, `ddev artisan`, `ddev npm`, `ddev exec <cmd>`, `ddev mysql`. Banco isolado por projeto (host `db`, usuário/senha `db`).
- **Podman e Docker rootless: experimentais desde o DDEV 1.25.0** (Linux e WSL2 principalmente); o DDEV detecta o motor pelo contexto do Docker. No macOS o Podman não abre 80/443 — DDEV usa portas alternativas.
- Fila e worktree: `~/.agents/bin/agent-pool test` detecta DDEV e roda `ddev artisan test`; `wt-setup.sh`/`wt-archive.sh` fazem `ddev config/start` e `ddev delete`.

## Sail
- `./vendor/bin/sail up -d|down -v`, `sail artisan`, `sail composer`, `sail npm`, `sail test`. Precisa de `composer install` no host (ou container descartável) para existir `vendor/bin/sail`.
- **Vários worktrees ao mesmo tempo**: `COMPOSE_PROJECT_NAME` e **todas** as portas publicadas únicas (`APP_PORT`, `VITE_PORT`, `FORWARD_DB_PORT`, `FORWARD_*_PORT`) — o `/worktree` do plugin `laravel-worktree` faz; o `wt-setup.sh` não.
- Podman: o Sail chama `docker compose`; com Podman, instalar o shim `podman-docker` (ou `alias docker=podman`) e o `podman compose`/`docker-compose`, e apontar `DOCKER_HOST` para o socket do Podman. Conferir na primeira vez.

## Compose próprio (Python, JS, Laravel sem Sail)
- Isolar por worktree com `-p <pasta>` (`docker compose -p <pasta> up -d`) e portas por variável no `.env`.
- Testes: `~/.agents/bin/agent-pool test -- docker compose exec -T <serviço> <comando de teste>` (`-T`: sem TTY, senão trava fora do terminal); `.orca/agent-pool.json` com `{"recurso": "<chave>"}` define a fila quando o banco não vem do ambiente.
- Setup: `WT_INSTALAR`, `WT_MIGRAR`, `WT_POS_SETUP` com `docker compose -p <pasta> …`; limpeza: `docker compose -p <pasta> down -v` (o `wt-archive.sh` não enxerga banco em container).

## Servidor de teste separado
Um serviço próprio no compose (ou `docker run`/`podman run`), só para a suíte: imagem `mariadb`, porta publicada só na própria máquina (`127.0.0.1:3307:3306`), `tmpfs` ou volume descartável no datadir e as opções de velocidade do bloco "Teste" de `herd.md` como argumentos do `command` (`--table-open-cache=2500 --innodb-flush-log-at-trx-commit=0 --skip-log-bin …`). O `.env.testing` aponta `DB_HOST`/`DB_PORT` para ele. No DDEV/Sail o banco já é por projeto; em suíte paralela grande, o mesmo vale: serviço dedicado com esses argumentos.

**Memória** (imagem `mariadb`): jemalloc **nos dois** servidores, por `environment` (ou `-e`): `LD_PRELOAD=libjemalloc.so.2` e `MALLOC_CONF=background_thread:true,dirty_decay_ms:1000,muzzy_decay_ms:0`. Conferir que `select @@version_malloc_library` começa com `jemalloc`. Dados em memória e gravação relaxada **só** no de teste.
