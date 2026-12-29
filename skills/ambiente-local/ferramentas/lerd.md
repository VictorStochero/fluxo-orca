# Lerd (Linux e macOS; Windows só via WSL2)

> Conferido no Linux (Lerd 2.0.2): só a configuração e o jemalloc de "Servidor de teste separado". O resto não testamos: conferir na versão instalada (`lerd --help`) e corrigir aqui o que divergir.

- Alternativa ao Herd com **Podman rootless**: Nginx, PHP-FPM e serviços em containers compartilhados, sem Docker Desktop.
- Instalar: `curl -fsSL https://lerd.sh/install.sh | bash`; Ubuntu/Debian `ppa:lerd/lerd`; Fedora `copr georged/lerd`; Homebrew `lerd-env/lerd/lerd` + `lerd install`.
- Sites: `lerd park <dir>` (descobre as pastas) ou `lerd link` na pasta → `https://<projeto>.test` com TLS. `lerd open`, `lerd start|stop|quit`, `lerd doctor --fix`.
- **Worktrees**: o Lerd detecta `git worktree add` sozinho e dá domínio próprio a cada um; o `wt-setup.sh` ainda roda `lerd link` (inofensivo se já estiver ligado). Conferir a URL real com `lerd open` e, se o padrão for outro, ajustar `APP_URL` no `WT_POS_SETUP`.
- PHP e Node por projeto (painel web). Comandos `php`/`composer` no host: conferir com `command -v php` — se não houver, rodar pelo que o Lerd expõe e registrar no perfil.
- Serviços: `lerd service preset <nome>` (MySQL, Postgres, Redis, Mailpit…); `mysql` e `psql` funcionam no host contra os motores do Lerd. Porta e credenciais: registrar no perfil da máquina.

## Servidor de teste separado
Um serviço próprio, além do MariaDB do preset: grave o YAML (troque `<senha>`), rode `lerd service add <arquivo>.yaml` e `lerd service start mariadb-teste`. O `.env.testing` do checkout principal aponta para `lerd-mariadb-teste:3306` (containers PHP) ou `127.0.0.1:3307` (host).
```yaml
name: mariadb-teste
image: docker.io/library/mariadb:11.4
ports: ["3307:3306"]
environment: {MARIADB_ROOT_PASSWORD: <senha>}
exec: sh -c "cp -f /usr/sbin/mariadbd /usr/local/sbin/mariadbd && exec docker-entrypoint.sh mariadbd --basedir=/usr --table-definition-cache=6000 --table-open-cache=2500 --innodb-buffer-pool-size=1G --innodb-flush-log-at-trx-commit=0 --innodb-doublewrite=0 --innodb-log-file-size=512M --max-allowed-packet=256M --skip-log-bin"
family: mariadb
init: true
stop_timeout: 60
```
**Memória**: jemalloc **nos dois** servidores, por drop-in (o Lerd regrava o `.container`): em `~/.config/containers/systemd/lerd-<serviço>.container.d/10-memoria.conf`, sob `[Container]`, uma linha `Environment="..."` para cada variável de jemalloc do `containers.md`. Só no de testes, também `Tmpfs=/var/lib/mysql:rw,size=16G,mode=0755` (reiniciar apaga os bancos). Depois, sem ninguém usando: `systemctl --user daemon-reload`, `restart` dos dois e conferir como lá.
