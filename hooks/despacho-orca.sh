#!/bin/bash
# PreToolUse (Agent|Bash|PowerShell|Edit|Write):
# - Fable bloqueado em qualquer lugar.
# - Num terminal do Orca com Orca no ar (sessão que não é worker): trabalho vai como worker do Orca, em worktree criado pelo Orca;
#   Agent tool só por lista fixa; escritor nativo e edição direta (Edit/Write ou Bash que grava em produção, até 3 arquivos)
#   só com "faixa rápida" pedida pelo dono; worker-start, orca-libera.sh --cria e terminal create com agente exigem a skill delegacao;
#   git worktree add, worktree solto (--no-parent, new-top-level) e -p bloqueados. Erro interno da análise bloqueia Bash/Edit (fail-closed), salvo worker.
in=$(cat)
FIM="Não reformule a chamada para escapar deste hook: faça o que a mensagem pede ou pergunte ao usuário."
bloqueia() { echo "$1 $FIM" >&2; exit 2; }
# Fable fora do uso (custo alto sem ganho visível): vale mesmo com o Orca fora do ar.
# Só o que a chamada pede: o modelo da própria sessão é escolha do usuário. Sem python3, olha o JSON inteiro.
ti=$(printf '%s' "$in" | python3 -I -X utf8 -c 'import json,sys;print(json.dumps(json.load(sys.stdin).get("tool_input", {})))' 2>/dev/null) || ti=$in
if printf '%s' "$ti" | grep -qiE '"model"[[:space:]]*:[[:space:]]*"[^"]*fable|--model[= ]+[^ ]*fable'; then
    bloqueia "Fable fora do uso (decisão do usuário): use opus, sonnet ou haiku."
fi
py=""
for p in python3 python; do
    command -v "$p" >/dev/null 2>&1 && "$p" -c '' 2>/dev/null && { py=$p; break; }
done
# TERM_PROGRAM e não ORCA_*: terminal aberto a partir do Orca herda as ORCA_*, mas troca o TERM_PROGRAM.
# Fora de um terminal do Orca ou com o Orca fora do ar não há worker a despachar: nada é bloqueado por aqui.
orca_ativo() {
    [ "${TERM_PROGRAM:-}" = "Orca" ] || return 1
    "${ORCA_CLI_COMMAND:-orca}" status --json >/dev/null 2>&1
}

# Python único: lê o transcript e responde WORKER, SEMTP (transcript ilegível) ou o veredito do modo (agent|bash|edit).
read -r -d '' PY <<'PYEOF'
import json, os, re, runpy, shlex, subprocess, sys, time, unicodedata
modo = sys.argv[1]
d = {}
def papel(funcao, chamadas, bruto):
    # Primeira falta que o papel.py achar entre os comandos orca; sem o arquivo, libera.
    try: confere = runpy.run_path(os.path.join(sys.argv[2], "papel.py"))[funcao]
    except Exception: return None
    return next((m for a, c in chamadas if (m := confere(a, c, bruto))), None)
DISPATCH_RE = re.compile(r"--dispatch-id\s+(ctx_[0-9a-f]+)")
FAIXA_RE = re.compile(r"faixa\s+r[aá]pida", re.I)
# Texto injetado pelo harness dentro de entradas "user": não é o dono falando.
TAGS_HARNESS = r"system-reminder|task-notification|command-name|command-message|command-args|local-command-stdout|local-command-stderr|local-command-caveat|bash-stdout|bash-stderr|user-prompt-submit-hook"
HARNESS_RE = re.compile(r"<(" + TAGS_HARNESS + r")\b[^>]*>.*?</\1>", re.S)
HARNESS_INICIO_RE = re.compile(r"^\s*<(" + TAGS_HARNESS + r")\b")
NEGACAO = {"não", "nao", "sem", "nunca", "jamais", "evite", "evitar", "nada",
           "nem", "nenhum", "nenhuma", "proibido", "proibida", "dispenso", "dispensa"}
FONTE = (".php", ".js", ".ts", ".tsx", ".jsx", ".vue", ".py", ".sh", ".ps1", ".rb", ".go", ".rs", ".java", ".kt", ".cs", ".css", ".scss", ".html",
         ".json", ".yml", ".yaml", ".xml", ".ini", ".toml", ".env", ".neon", ".conf")
PY_ESCRITA_RE = re.compile(r"""\bopen\(\s*[rbuf]*(['"])([^'"]+)\1\s*,\s*(?:mode\s*=\s*)?[rbuf]*(['"])[^'"]*[wax+][^'"]*\3|\bPath\(\s*[rbuf]*(['"])([^'"]+)\4\s*\)\s*\.\s*write_(?:text|bytes)""")
SKILL_RE = re.compile(r"\"skill\"\s*:\s*\"(fluxo-orca:)?delegacao\"")
SHELLS = {"bash", "sh", "zsh", "dash", "ksh", "pwsh", "powershell"}
PREFIXOS = {"env", "sudo", "command", "exec", "nohup", "time", "then", "do", "else", "elif", "if", "while", "until", "!", "{", "xargs"}
HEREDOC_RE = re.compile(r"(?<!<)<<-?\s*(['\"]?)([A-Za-z_][\w-]*)\1")
HEREDOC_SHELL_RE = re.compile(r"(?:^|[\s;&|(/])(?:bash|sh|zsh|dash)(?:\s+-\w+)*\s*<<")
REDIR = {">", ">>", ">|", "&>", "&>>", ">&"}
LIVRES = ("/tmp/", "/var/tmp/", "/dev/", "/proc/", os.path.expanduser("~/.cache/"))
def _textos_conteudo(content):
    textos = []
    if isinstance(content, str): textos.append(content)
    elif isinstance(content, list):
        for item in content:
            if isinstance(item, dict) and item.get("type") in ("text", "input_text") and isinstance(item.get("text"), str):
                textos.append(item["text"])
    return textos
def extrair_dispatch_ids_usuario(text):
    ids = []
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line: continue
        try: obj = json.loads(line)
        except Exception:
            ids.extend(DISPATCH_RE.findall(line))
            continue
        if not isinstance(obj, dict): continue
        if obj.get("source") == "MODEL" or obj.get("type") in ("GENERIC", "assistant"): continue
        textos = []
        if obj.get("type") == "USER_INPUT" or obj.get("source") == "USER_EXPLICIT":
            c = obj.get("content")
            if isinstance(c, str): textos.append(c)
        elif obj.get("type") == "user":
            msg = obj.get("message")
            c = msg.get("content") if isinstance(msg, dict) else obj.get("content")
            textos.extend(_textos_conteudo(c))
        elif obj.get("role") == "user":
            textos.extend(_textos_conteudo(obj.get("content")))
        else:
            payload = obj.get("payload")
            if isinstance(payload, dict):
                if payload.get("type") == "user_message" and isinstance(payload.get("message"), str):
                    textos.append(payload["message"])
                elif payload.get("role") == "user":
                    textos.extend(_textos_conteudo(payload.get("content")))
        for t in textos:
            ids.extend(DISPATCH_RE.findall(t))
    return ids
def dono_do_dispatch(did, handle, espera):
    # Status do dispatch se for deste terminal; False = não é; None = o Orca não respondeu.
    cmd_orca = os.environ.get("ORCA_CLI_COMMAND") or "orca"
    try:
        r = subprocess.run([cmd_orca, "orchestration", "worker-show", "--dispatch", did, "--json", "--full"], capture_output=True, text=True, timeout=espera)
        if r.returncode == 0:
            try: res = json.loads(r.stdout)
            except Exception: res = None
            if isinstance(res, dict):
                if res.get("ok") is True:
                    if not re.search(r"\"assigneeHandle\"\s*:\s*\"" + re.escape(handle) + r"\"", r.stdout): return False
                    try: return str(res["result"]["dispatch"]["status"])
                    except (KeyError, TypeError): return ""
                if res.get("ok") is False:
                    return False
        else:
            err_low = (r.stderr or "").lower()
            out_compact = re.sub(r"\s+", "", r.stdout or "")
            if "not found" in err_low or "\"ok\":false" in out_compact:
                return False
    except Exception:
        pass
    return None
def eh_worker_orca(text):
    ids = extrair_dispatch_ids_usuario(text)
    if not ids: return False
    handle = os.environ.get("ORCA_TERMINAL_HANDLE") or ""
    if not handle: return True
    # Posição no texto não diz qual é o vigente (citação e resumo de compactação vêm depois): quem decide é o Orca.
    recentes = list(dict.fromkeys(reversed(ids)))
    if dono_do_dispatch(recentes[0], handle, 3) is not False: return True
    # Anterior só se for deste terminal e em andamento (ex-worker que virou coordenador não conta); com prazo,
    # porque hook que estoura o timeout libera a chamada.
    prazo = time.monotonic() + 2
    for did in recentes[1:]:
        resta = prazo - time.monotonic()
        if resta <= 0: break
        if dono_do_dispatch(did, handle, resta) in ("pending", "dispatched"): return True
    return False
def _afirma_faixa(t):
    # Pedido é um trecho com "faixa rápida" e nenhuma negação. Só vírgula e ponto separam: "Não usar:\n- faixa rápida" é um trecho só.
    # Trecho seguinte curto (até 3 palavras) que começa por negação responde ao anterior: "faixa rápida, não agora".
    trechos = [(s, p) for s in re.split(r"[,.]",unicodedata.normalize("NFC", t)) if (p := re.findall(r"[^\W_]+", s.lower()))]
    for (trecho, pal), (_, prox) in zip(trechos, trechos[1:] + [("", [])]):
        if FAIXA_RE.search(trecho) and not NEGACAO & set(pal) and not (len(prox) <= 3 and NEGACAO & set(prox[:1])): return True
    return False
def _respostas_ask(entrada, item):
    tur = entrada.get("toolUseResult")
    if isinstance(tur, dict) and isinstance(tur.get("answers"), dict):
        r = [str(v) for v in tur["answers"].values()]
        anot = tur.get("annotations")
        if isinstance(anot, dict):
            r += [str(a.get("notes")) for a in anot.values() if isinstance(a, dict) and a.get("notes")]
        return r
    c = item.get("content")
    s = c if isinstance(c, str) else " ".join(_textos_conteudo(c))
    # Formato do resultado: "<pergunta>"="<resposta>"; a pergunta foi escrita pelo agente e não conta.
    return re.findall(r"\"=\s*\"([^\"]*)\"", s)
def faixa_pedida(text):
    # Só o dono: texto digitado ou resposta ao AskUserQuestion. Demais tool_result, isMeta, resumo de compactação,
    # blocos do harness (lembretes, task-notification, saída de comando local) e preâmbulo de worker não contam.
    entradas = []
    for raw in text.splitlines():
        try: o = json.loads(raw)
        except Exception: continue
        if isinstance(o, dict): entradas.append(o)
    ask = set()
    for o in entradas:
        msg = o.get("message")
        c = msg.get("content") if isinstance(msg, dict) else None
        if o.get("type") == "assistant" and isinstance(c, list):
            ask |= {i.get("id") for i in c if isinstance(i, dict) and i.get("type") == "tool_use" and i.get("name") == "AskUserQuestion"}
    for o in entradas:
        if o.get("type") != "user" or o.get("isMeta") or o.get("isCompactSummary"): continue
        msg = o.get("message")
        c = msg.get("content") if isinstance(msg, dict) else o.get("content")
        for t in _textos_conteudo(c):
            if "--dispatch-id" in t or "dispatched worker" in t: continue
            t = HARNESS_RE.sub("", t)
            if HARNESS_INICIO_RE.match(t): continue
            if _afirma_faixa(t): return True
        if isinstance(c, list):
            for i in c:
                if isinstance(i, dict) and i.get("type") == "tool_result" and i.get("tool_use_id") in ask:
                    if any(_afirma_faixa(r) for r in _respostas_ask(o, i)): return True
    return False
def eh_prod(p):
    p = p.replace("\\", "/").lstrip("./")
    low = p.lower()
    if any(low.startswith(x) for x in ("test/", "tests/", "docs/", "doc/", "wiki/")): return False
    if any(x in low for x in ("/test/", "/tests/")): return False
    if low.endswith((".md", ".txt")) or ".test." in low or ".spec." in low or p.endswith("Test.php"): return False
    return True
def raiz_git(caminho):
    dir_ = caminho
    while dir_ and not os.path.isdir(dir_) and dir_ != os.path.dirname(dir_): dir_ = os.path.dirname(dir_)
    if not dir_ or not os.path.isdir(dir_): return None
    r = subprocess.run(["git", "-C", dir_, "rev-parse", "--show-toplevel"], capture_output=True, text=True, timeout=3)
    return r.stdout.strip() if r.returncode == 0 else None
def prod_alterados(raiz):
    st = subprocess.run(["git", "-C", raiz, "status", "--porcelain", "-uall"], capture_output=True, text=True, timeout=3)
    if st.returncode != 0: return None
    prod = set()
    for line in st.stdout.splitlines():
        if len(line) < 4: continue
        part = line[3:].strip()
        if " -> " in part: part = part.split(" -> ", 1)[1].strip()
        part = part.strip("\"")
        if part and eh_prod(part): prod.add(part)
    return prod
def alvo_prod(caminho, cwd):
    # (raiz, rel) do arquivo de produção, (raiz, None) para escrita em arquivos não nomeados do repo (git apply, patch), ou None.
    caminho = re.sub(r"^\$\{?HOME\}?(?=/|$)", "~", caminho)
    caminho = os.path.expanduser(caminho)
    if not caminho or "$" in caminho or "`" in caminho: return None  # shortcut: variável não resolvida passa; resolver se virar contorno
    abs_ = os.path.realpath(os.path.abspath(caminho if os.path.isabs(caminho) else os.path.join(cwd, caminho)))
    if any((abs_ + "/").startswith(p) for p in LIVRES): return None
    raiz = raiz_git(abs_ if os.path.isdir(abs_) else os.path.dirname(abs_))
    if not raiz: return None
    try: rel = os.path.relpath(abs_, os.path.realpath(raiz)).replace("\\", "/")
    except ValueError: return None
    if rel.startswith(".."): return None
    if rel == ".": return (raiz, None)
    if not eh_prod(rel): return None
    # Bash só conta como produção o que o git versiona ou código-fonte; saída gerada (.diff, .log) fica livre.
    if rel.lower().endswith(FONTE): return (raiz, rel)
    ls = subprocess.run(["git", "-C", raiz, "ls-files", "-z", "--", rel], capture_output=True, text=True, timeout=3)
    return (raiz, rel) if ls.returncode == 0 and ls.stdout else None
def tokens(cmd):
    try:
        lx = shlex.shlex(cmd, posix=True, punctuation_chars=";&|()<>\n")
        lx.whitespace = " \t\r"; lx.whitespace_split = True
        return list(lx)
    except ValueError:
        return [t.strip("'\"") for t in re.findall(r"[;&|()<>\n]+|[^\s;&|()<>]+", cmd)]
def _marcas_heredoc(l, pilha):
    # << só abre heredoc fora de aspas; pilha guarda aspas, $( e crase abertos entre linhas.
    marcas, j = [], 0
    while j < len(l):
        c, topo = l[j], (pilha[-1] if pilha else "")
        if topo == "'":
            if c == "'": pilha.pop()
        elif c == "\\": j += 1
        elif c == "`":
            if topo == "`": pilha.pop()
            else: pilha.append("`")
        elif topo == '"':
            if c == '"': pilha.pop()
            elif l.startswith("$(", j): pilha.append(")"); j += 1
        elif c in "'\"": pilha.append(c)
        elif c == "(": pilha.append(")")
        elif c == ")":
            if pilha: pilha.pop()
        elif l.startswith("<<<", j): j += 2
        elif l.startswith("<<", j):
            m = HEREDOC_RE.match(l, j)
            if m: marcas.append(m); j = m.end(); continue
        j += 1
    return marcas
def sem_heredoc(cmd):
    # Corpo de heredoc é dado (mensagem de commit, arquivo), salvo quando alimenta um shell: aí é script e é analisado.
    # Corpo com delimitador sem aspas expande $( ) e crase: volta em "expande". Sem terminador, o resto é analisado.
    linhas = cmd.split("\n"); fora, scripts, expande, pilha, i = [], [], [], [], 0
    while i < len(linhas):
        l = linhas[i]; fora.append(l); i += 1
        for m in _marcas_heredoc(l, pilha):
            corpo, ini = [], i
            while i < len(linhas) and linhas[i].strip() != m.group(2):
                corpo.append(linhas[i]); i += 1
            if i >= len(linhas):
                i = ini; break
            i += 1
            if HEREDOC_SHELL_RE.search(l): scripts.append("\n".join(corpo))
            elif not m.group(1): expande.append("\n".join(corpo))
    return "\n".join(fora), scripts, expande
def substituicoes(cmd, aspas=True):
    # Comandos dentro de crase e $( ): o shell executa mesmo entre aspas duplas; aspas simples protegem (fora de heredoc).
    subs, q, j = [], "", 0
    while j < len(cmd):
        c = cmd[j]
        if q == "'":
            if c == "'": q = ""
        elif c == "\\": j += 1
        elif c == "'" and aspas and not q: q = "'"
        elif c == '"' and aspas: q = "" if q else '"'
        elif c == "`":
            k = cmd.find("`", j + 1)
            k = len(cmd) if k < 0 else k
            subs.append(cmd[j + 1:k]); j = k
        elif cmd.startswith("$(", j) and not cmd.startswith("$((", j):
            n, k = 1, j + 2
            while k < len(cmd) and n:
                n += {"(": 1, ")": -1}.get(cmd[k], 0); k += 1
            subs.append(cmd[j + 2:k - 1] if n == 0 else cmd[j + 2:]); j = k - 1
        j += 1
    return subs
def valor(args, nomes):
    for k, a in enumerate(args):
        low = a.lower()
        for n in nomes:
            if (a == n or low == n) and k + 1 < len(args): return args[k + 1]
            if low.startswith(n + "="): return a.split("=", 1)[1]
    return None
def analisa(cmd, cwd, achados, prof=0):
    # achados: "worktree", "despacho" e alvos de escrita (caminho, cwd).
    if prof > 4: return
    cmd, scripts, expande = sem_heredoc(cmd.replace("\\\n", " "))
    for s in scripts + substituicoes(cmd) + [x for e in expande for x in substituicoes(e, aspas=False)]:
        analisa(s, cwd, achados, prof + 1)
    seg = []
    for t in tokens(cmd) + [";"]:
        if t and set(t) <= set(";&|()\n"):
            cwd = segmento(seg, cwd, achados, prof); seg = []
        else:
            seg.append(t)
def segmento(seg, cwd, achados, prof):
    args = []; k = 0
    while k < len(seg):
        t = seg[k]
        if t in REDIR or (t.endswith(">") and set(t) <= set("&>|")):
            if k + 1 < len(seg) and not (t == ">&" and re.fullmatch(r"\d+|-", seg[k + 1])):
                achados["escrita"].append((seg[k + 1], cwd))
            k += 2; continue
        if t == "<" or t == "<<" or t == "<<<": k += 2; continue
        args.append(t); k += 1
    while args and (args[0] in PREFIXOS or re.match(r"^\w+=", args[0]) or (args[0].startswith("-") and len(args) > 1)):
        args.pop(0)
    if not args: return cwd
    nome = os.path.basename(args[0].replace("\\", "/")).lower()
    nome = nome[:-4] if nome.endswith(".exe") else nome
    resto = args[1:]
    pos = [a for a in resto if not a.startswith("-")]
    if nome == "cd":
        return os.path.join(cwd, os.path.expanduser(pos[0])) if pos else os.path.expanduser("~")
    if nome in ("echo", "printf", "write-host", "write-output", ":", "true"): return cwd
    # shortcut: comando em variável ($G worktree), find -delete, perl e git checkout/restore de arquivo passam; tratar se virar contorno.
    if nome == "eval":
        analisa(" ".join(resto), cwd, achados, prof + 1); return cwd
    if nome in SHELLS:
        for j, a in enumerate(resto):
            if re.fullmatch(r"-\w*c\w*|-command|-c", a.lower()) and j + 1 < len(resto):
                analisa(resto[j + 1], cwd, achados, prof + 1); break
        else:
            if pos and os.path.basename(pos[0]) == "orca-libera.sh" and "--cria" in resto: achados["despacho"] = True
        return cwd
    # Só o nível de cima: dentro de bash -c, eval ou $( ) o texto ainda pode mudar antes de chegar ao orca.
    if "orchestration" in args and not prof: achados["orca"].append((args, cwd))
    for j in range(len(args) - 1):
        if args[j] == "orchestration" and args[j + 1] == "worker-start":
            achados["despacho"] = True
            if valor(args, ["--worktree"]) == "new-top-level": achados["worktree"] = "SOLTO"
        if args[j] == "worktree" and args[j + 1] in ("create", "set") and "--no-parent" in args: achados["worktree"] = "SOLTO"
        if args[j] == "terminal" and args[j + 1] == "create":
            v = valor(args, ["--command"])
            # "claude /usage" só consulta a cota: mesma isenção do ramo do -p.
            if v and re.search(r"(?:^|[\s/;&|\"'])(claude|claude-team|codex|agy)(?:\.exe)?\b", v) \
                    and not re.fullmatch(r"\s*(claude|claude-team)(\.exe)?\s+/usage\s*", v): achados["despacho"] = True
    if nome == "orca-libera.sh" and "--cria" in resto: achados["despacho"] = True
    if nome == "git":
        j = 0
        while j < len(resto) and resto[j].startswith("-"):
            j += 2 if resto[j] in ("-c", "-C", "--git-dir", "--work-tree", "--namespace") else 1
        sub = resto[j:j + 2]
        dir_git = os.path.join(cwd, valor(resto[:j], ["-C"]) or ".")
        if sub == ["worktree", "add"]: achados["worktree"] = True
        if sub[:1] == ["apply"] and not set(resto[j:]) & {"--check", "--stat", "--numstat", "--summary"}:
            achados["escrita"].append((".", dir_git))
        return cwd
    if nome == "patch" and "--dry-run" not in resto:
        achados["escrita"].append((".", os.path.join(cwd, valor(resto, ["-d", "--directory"]) or ".")))
    elif nome in ("tee", "tee-object"):
        v = valor(resto, ["-filepath", "-literalpath"])
        achados["escrita"].extend((a, cwd) for a in ([v] if v else pos))
    elif nome in ("rm", "truncate", "unlink", "remove-item", "del", "ri"):
        # Apagar também altera produção; argumento que não é caminho (truncate -s 0) cai fora em alvo_prod.
        achados["escrita"].extend((a, cwd) for a in pos)
    elif re.fullmatch(r"python[\d.]*", nome):
        # shortcut: só python -c com caminho literal em open(..., 'w'|'a'|'x') ou Path(...).write_*; script e heredoc passam.
        v = valor(resto, ["-c"]) or ""
        achados["escrita"].extend((m.group(2) or m.group(5), cwd) for m in PY_ESCRITA_RE.finditer(v))
    elif nome in ("cp", "mv", "install", "ln", "rsync", "copy-item", "move-item", "cpi", "mi", "copy", "move"):
        v = valor(resto, ["-t", "--target-directory", "-destination"])
        if v or len(pos) >= 2: achados["escrita"].append((v or pos[-1], cwd))
    elif nome == "dd":
        achados["escrita"].extend((a[3:], cwd) for a in resto if a.startswith("of="))
    elif nome in ("set-content", "add-content", "out-file", "sc", "ac"):
        v = valor(resto, ["-path", "-filepath", "-literalpath"])
        if v or pos: achados["escrita"].append((v or pos[0], cwd))
    return cwd
def ler_transcript():
    tp = d.get("transcript_path") or d.get("transcriptPath") or ""
    if isinstance(tp, str) and tp and os.path.isfile(tp):
        try: return open(tp, encoding="utf-8", errors="ignore").read()
        except OSError: pass
    return None
def principal():
    global d
    d = json.load(sys.stdin)
    ti = d.get("tool_input") if isinstance(d.get("tool_input"), dict) else {}
    cwd = d.get("cwd") or os.getcwd()
    alvos = {}
    if modo == "papel":
        # Entrega é cobrada de quem a envia; o spec, só do coordenador (argv[3] é o veredito da passada "bash").
        cmd = ti.get("command") if isinstance(ti.get("command"), str) else ""
        achados = {"worktree": False, "despacho": False, "escrita": [], "orca": []}
        analisa(cmd, cwd, achados)
        m = papel("falta_na_entrega", achados["orca"], cmd)
        if not m and not sys.argv[3].startswith("WORKER"): m = papel("falta_no_spec", achados["orca"], cmd)
        if m: print(m)
        sys.exit(0)
    if modo == "bash":
        cmd = ti.get("command") if isinstance(ti.get("command"), str) else ""
        achados = {"worktree": False, "despacho": False, "escrita": [], "orca": []}
        analisa(cmd, cwd, achados)
        for caminho, base in achados["escrita"]:
            a = alvo_prod(caminho, base)
            if a: alvos.setdefault(a[0], set()).add(a[1])
        if not (achados["worktree"] or achados["despacho"] or alvos): sys.exit(0)
    elif modo == "edit":
        arq = ti.get("file_path") or ""
        if not isinstance(arq, str) or not arq: sys.exit(0)
        abs_arq = os.path.realpath(os.path.abspath(arq if os.path.isabs(arq) else os.path.join(cwd, arq)))
        raiz = raiz_git(os.path.dirname(abs_arq))
        if not raiz: sys.exit(0)
        try: rel = os.path.relpath(abs_arq, os.path.realpath(raiz)).replace("\\", "/")
        except ValueError: sys.exit(0)
        if rel.startswith("..") or not eh_prod(rel): sys.exit(0)
        alvos = {raiz: {rel}}
    text = ler_transcript()
    if text is not None and eh_worker_orca(text):
        print("WORKER"); sys.exit(0)
    if modo == "agent":
        print("SEMTP" if text is None else ("FAIXA" if faixa_pedida(text) else "SEMFAIXA")); sys.exit(0)
    if modo == "bash" and achados["worktree"]: print("SOLTO" if achados["worktree"] == "SOLTO" else "WORKTREE"); sys.exit(0)
    if modo == "bash" and achados["despacho"]:
        if text is None: print("SEMTP"); sys.exit(0)
        if not SKILL_RE.search(text): print("SEMSKILL"); sys.exit(0)
        if not alvos: sys.exit(0)
    pref = "" if modo == "edit" else "ESCRITA_"
    nomes = ", ".join(sorted(r or "(arquivos do patch)" for v in alvos.values() for r in v))
    if text is None: print(pref + "SEMTP\t" + nomes); sys.exit(0)
    if not faixa_pedida(text): print(pref + "SEMFAIXA\t" + nomes); sys.exit(0)
    for raiz, rels in alvos.items():
        prod = prod_alterados(raiz)
        if prod is None: continue
        novos = {r for r in rels if r and r not in prod}
        # git apply/patch não nomeia os arquivos: com 3 já alterados, qualquer patch passa do limite.
        if (novos and len(prod | novos) > 3) or (None in rels and len(prod) >= 3):
            print("EXCEDEU\t" + nomes); sys.exit(0)
try: principal()
except Exception as e:
    # Erro interno (timeout do git, NUL no caminho, JSON inesperado) não libera: o shell bloqueia ERRO no Orca, salvo worker.
    if modo == "papel": sys.exit(0)  # aqui a saída é a própria mensagem de bloqueio
    try:
        text = ler_transcript()
        if text is not None and eh_worker_orca(text): print("WORKER"); sys.exit(0)
    except Exception: pass
    print("ERRO\t" + re.sub(r"\s+", " ", f"{type(e).__name__}: {e}")[:120])
PYEOF
# -X utf8 (que o -I não ignora): sem ele, no Windows com Python <= 3.14 a página ANSI corrompe a entrada e derruba a saída.
estado() { printf '%s' "$in" | "$py" -I -X utf8 -c "$PY" "$1" "$(dirname "$0")" "${2:-}"; }
erro_interno() { bloqueia "Hook despacho-orca não conseguiu verificar a chamada (${1#*	}), então ela fica bloqueada na sessão coordenadora no Orca: trabalho vai para worker do Orca (skill delegacao); se a chamada é legítima, mostre este erro ao usuário."; }

motivo=""
checa_worker=""
tool=$(printf '%s' "$in" | grep -oE '"tool_name"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 | sed -E 's/.*"([^"]*)"$/\1/')
if [ "$tool" = "Agent" ]; then
    tipo=$(printf '%s' "$in" | grep -oE '"subagent_type"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 | sed -E 's/.*"([^"]*)"$/\1/')
    case "$tipo" in
        # O Explore nativo vem com model "inherit" (herda o modelo da sessão) e ignora CLAUDE_CODE_SUBAGENT_MODEL.
        Explore)
            printf '%s' "$in" | grep -qiE '"model"[[:space:]]*:[[:space:]]*"[^"]*haiku' && exit 0
            bloqueia "Explore só com Haiku: repita a chamada com model: \"haiku\" (sem ele, herda o modelo da sessão)." ;;
        Plan|claude-code-guide|web-fetch|statusline-setup) exit 0 ;;
        # Escritor nativo: só com faixa rápida pedida pelo dono (skill delegacao). Sem python3, mantém o comportamento antigo (livre).
        fluxo-orca:escritor)
            [ -n "$py" ] && orca_ativo || exit 0
            case "$(estado agent)" in
                WORKER|FAIXA) exit 0 ;;
                SEMTP) bloqueia "Escritor nativo (fluxo-orca:escritor) só com faixa rápida pedida pelo dono, e o transcript não está legível: faixa rápida não comprovada. Trabalho vai para worker do Orca (skill delegacao)." ;;
                *) bloqueia "Escritor nativo (fluxo-orca:escritor) só quando o dono pede \"faixa rápida\" explicitamente. Sem o pedido, o trabalho vai para worker do Orca, em worktree criado pelo Orca (skill delegacao): orca orchestration worker-start --spec-file ... --worktree new-child." ;;
            esac ;;
        auditoria-pre-subida:*) motivo="Auditor e verificador da auditoria-pre-subida vão como worker do Orca (skill delegacao, passo 5): orca-libera.sh --cria ... --command \"claude --agent $tipo --settings ~/.claude/agents/somente-leitura.json\" e worker-start --terminal <handle>." ;;
        *)
            # Lista fixa: qualquer outro subagent_type (inclusive vazio = general-purpose) é trabalho de worker. Sem python3, filtro antigo por palavras.
            if [ -n "$py" ] || printf '%s' "$in" | grep -qiE 'commit|implement|edit[ae]|refator|revis[aã]o|revise|review|git diff|merge|escritor|worktree da tarefa'; then
                checa_worker=1
                motivo="Trabalho vai como worker do Orca, em worktree criado pelo Orca: skill delegacao -> orca orchestration worker-start --spec-file ... --agent claude --model <id> --effort <nível> --worktree new-child. Agent tool só para Explore (model haiku), Plan, claude-code-guide, web-fetch e statusline-setup; o escritor nativo só com faixa rápida pedida pelo dono."
            fi ;;
    esac
elif [ "$tool" = "Edit" ] || [ "$tool" = "Write" ]; then
    # Edição direta da sessão coordenadora no Orca: só com faixa rápida pedida pelo dono, até 3 arquivos de produção.
    [ "${TERM_PROGRAM:-}" = "Orca" ] || exit 0
    # Edição feita pelo subagente escritor não conta na faixa rápida do coordenador.
    printf '%s' "$in" | grep -qE '"agent_type"[[:space:]]*:[[:space:]]*"(fluxo-orca:)?escritor"' && exit 0
    orca_ativo || exit 0
    if [ -n "$py" ]; then
        est=$(estado edit)
        case "$est" in
            SEMTP*) bloqueia "Edição de arquivo de produção na sessão coordenadora no Orca só com faixa rápida pedida pelo dono, e o transcript não está legível: faixa rápida não comprovada. Abra um worktree pelo Orca e despache um worker (skill delegacao)." ;;
            SEMFAIXA*) bloqueia "Edição de arquivo de produção na sessão coordenadora no Orca só quando o dono pede \"faixa rápida\" explicitamente (texto digitado ou resposta ao AskUserQuestion). Sem o pedido, abra um worktree pelo Orca e despache um worker (skill delegacao)." ;;
            EXCEDEU*) bloqueia "Fora da faixa rápida (>3 arquivos de produção) em sessão coordenadora no Orca: abra um worktree e despache um worker pelo Orca (skill delegacao)." ;;
            ERRO*) erro_interno "$est" ;;
        esac
    fi
    exit 0
else
    # Python antes do orca status: a maioria dos comandos não despacha nem grava em produção e sai sem consultar o Orca.
    if [ -n "$py" ] && [ "${TERM_PROGRAM:-}" = "Orca" ] && { [ "$tool" = "Bash" ] || [ "$tool" = "PowerShell" ]; }; then
        est=$(estado bash)
        arqs=${est#*	}
        case "$est" in
            WORKTREE*|SOLTO*|SEMTP*|SEMSKILL*|ESCRITA_*|EXCEDEU*|ERRO*) orca_ativo || exit 0 ;;
        esac
        case "$est" in
            ERRO*) erro_interno "$est" ;;
            WORKTREE*) bloqueia "Worktree nasce pelo Orca, não por git worktree add: orca worktree create --parent-worktree path:<coordenador> ou worker-start --worktree new-child (skill delegacao, passo 2)." ;;
            SOLTO*) bloqueia "Worktree solto (--no-parent, new-top-level) não: use --parent-worktree path:<coordenador> ou worker-start --worktree new-child; se a sessão está em outro repositório, o pai é o checkout principal do repo da tarefa (skill delegacao, passo 2)." ;;
            SEMTP*) bloqueia "Despacho (worker-start, orca-libera.sh --cria ou terminal create com agente) exige a skill fluxo-orca:delegacao invocada na sessão, e o transcript não está legível: invocação não comprovada. Invoque a skill delegacao." ;;
            SEMSKILL*) bloqueia "Antes de despachar (worker-start, orca-libera.sh --cria ou terminal create com agente), invoque a skill fluxo-orca:delegacao e siga o processo dela." ;;
            ESCRITA_SEMTP*) bloqueia "Comando grava em arquivo de produção ($arqs) na sessão coordenadora no Orca, o que exige faixa rápida pedida pelo dono, e o transcript não está legível: faixa rápida não comprovada. Abra um worktree pelo Orca e despache um worker (skill delegacao)." ;;
            ESCRITA_SEMFAIXA*) bloqueia "Comando grava em arquivo de produção ($arqs) na sessão coordenadora no Orca: só com faixa rápida pedida pelo dono (texto digitado ou resposta ao AskUserQuestion). Sem o pedido, abra um worktree pelo Orca e despache um worker (skill delegacao)." ;;
            EXCEDEU*) bloqueia "Fora da faixa rápida (>3 arquivos de produção, contando $arqs) em sessão coordenadora no Orca: abra um worktree e despache um worker pelo Orca (skill delegacao)." ;;
        esac
    fi
    if printf '%s' "$in" | grep -qE '(^|["'"'"';&|( ])(claude|claude-team|agy)(\.exe)?[[:space:]][^;&|]*(-p|--print|--prompt)([[:space:]]|")' \
        && ! printf '%s' "$in" | grep -q '/usage'; then
        motivo="Despacho por -p bloqueado: use worker do Orca (skill orchestration), com o papel que o painel Agent Pool der à conta."
    fi
fi
if [ -z "$motivo" ]; then
    # Spec e evidência por último e noutro processo: falha do papel.py não libera o que as guardas acima negam.
    if [ -n "${est+x}" ] && printf '%s' "$in" | grep -qE 'worker_done|worker-start'; then
        falta=$(estado papel "$est")
        [ -n "$falta" ] && orca_ativo && bloqueia "$falta"
    fi
    exit 0
fi
orca_ativo || exit 0
if [ -n "$checa_worker" ] && [ -n "$py" ]; then
    [ "$(estado agent)" = "WORKER" ] && exit 0
fi
bloqueia "$motivo"
