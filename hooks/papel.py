# Travas do spec (worker-start) e da entrega (worker_done), usadas por despacho-orca.sh e guarda-externos.sh.
# args: palavras de um comando do nível de cima, já separado; bruto: o comando inteiro, como foi escrito.
# Só barra com o texto integral e certo em mãos: o que não se lê com certeza passa, e erro (Orca fora, JSON inesperado) também.
# As duas funções devolvem a mensagem de bloqueio ou None.
import hashlib, json, os, re, shlex, subprocess, time, unicodedata

PAPEIS = "escritor|revisor|auditor|verificador|segunda-opiniao|consulta|mecanico"
SECOES = ("Comportamento final", "Fora do escopo", "Casos")
MUDA_DIR = re.compile(r"(?:^|[\s;&|({])(?:cd|pushd|popd|chdir|sl|set-location|push-location)(?=$|[\s;&|])", re.I)


def _norm(t):
    return "".join(c for c in unicodedata.normalize("NFKD", t) if not unicodedata.combining(c)).lower().replace("\r", "")


def _tem(texto, nome):
    # Título de seção: com #, ou o nome sozinho na linha (com "(...)", ":" ou travessão). Frase que só cita não conta.
    com_cerquilha = rf"#{{1,6}}[ \t]*(?:\d+[.)][ \t]*)?[*_]*(?:{nome})\b"
    sozinho = rf"(?:[-*][ \t]+|\d+[.)][ \t]+)?[*_]*(?:{nome})[*_]*[ \t]*(?:\([^)\n]*\))?[*_]*[ \t]*(?::|—|-|$)"
    return re.search(rf"^[ \t]*(?:{com_cerquilha}|{sozinho})", texto, re.M)


def _papel(spec):
    # A primeira linha "Papel:" decide.
    m = re.search(r"^[ \t>#*_-]*papel[*_]*[ \t]*:[*_` \t]*(.*)$", _norm(spec), re.M)
    v = m and re.match(rf"(?:{PAPEIS}|segunda opiniao)(?![\w|/-])", m.group(1))
    return v and v.group(0)


def _valor(args, nome):
    for k, a in enumerate(args):
        if a == nome and k + 1 < len(args):
            return args[k + 1]
        if a.startswith(nome + "="):
            return a.split("=", 1)[1]
    return None


def _verbo(args, verbo):
    return any(args[j] == "orchestration" and args[j + 1] == verbo for j in range(len(args) - 1))


def _orca(*args):
    r = subprocess.run([os.environ.get("ORCA_CLI_COMMAND") or "orca", "orchestration", *args, "--json"],
                       capture_output=True, text=True, timeout=3)
    return json.loads(r.stdout)["result"]


def _literal(flag, v, bruto):
    # Certo = depois da flag o comando traz o valor inteiro: entre aspas simples, ou sem nada que o shell expanda.
    formas = [f"'{v}'"]
    if not re.search(r"[$`\\]", v):
        formas.append(f'"{v}"')
        if not re.search(r"\s", v):
            formas.append(v)
    return any(re.search(re.escape(flag) + r"(?:=|\s+)" + re.escape(f) + r"(?=$|[\s;&|)<>])", bruto) for f in formas)


def _nao_grava(palavras):
    # cd, orca e a reserva/consulta do agent-pool (parte do despacho normal) não regravam o spec; redirecionar pode.
    if any(set(p) <= set("<>&|") and set(p) & set("<>") for p in palavras):
        return False
    ini = next((k for k, p in enumerate(palavras) if not re.match(r"\w+=", p)), len(palavras))
    if ini == len(palavras):
        return True
    cmd, args = palavras[ini].replace("\\", "/"), palavras[ini + 1:]
    if re.sub(r"\.(exe|cmd)$", "", cmd.split("/")[-1]) in ("cd", "orca", "orca-ide") or "ORCA_CLI_COMMAND" in cmd:
        return True
    return bool(re.fullmatch(r"(?:~|\$HOME|\$\{HOME\}|(?:[A-Za-z]:)?(?:/[^/]+)*)/\.agents/bin/agent-pool(?:\.cmd)?", cmd)
                and (args[:1] in (["writer"], ["status"]) or args[:1] == ["slot"] and args[1:2] in (["take"], ["swap"], ["release"], ["free"])))


def _disco_vale(arq, bruto):
    # Antes do comando que lê o arquivo só pode rodar o que não o regrava, ligado por && , ; ou quebra de linha.
    # Comentário também é incerto: apóstrofos em dois deles formam uma "string" que esconde o comando do meio.
    if re.search(r"\$\(|`|[<>]\(|(?:^|[\s;&|(])#", bruto):
        return False
    lex = shlex.shlex(bruto.replace("\\\n", " "), posix=True, punctuation_chars=";&|()<>\n")
    lex.whitespace, lex.whitespace_split, lex.commenters = " \t\r", True, ""
    try:
        palavras = list(lex)
    except ValueError:
        return False
    trecho = []
    for p in palavras + [";"]:
        if p == arq or p.endswith("=" + arq):
            return True
        if not (p and set(p) <= set(";&|()\n")):
            trecho.append(p)
            continue
        # Pipe, ||, & e parênteses ficam incertos.
        if p.replace("\n", "") not in ("&&", ";", "") or not _nao_grava(trecho):
            return False
        trecho = []
    return False


def _texto(args, flag, cwd, bruto):
    # Texto de --spec/--body, ou do arquivo em --spec-file/--body-file. None = não dá para ter certeza do que será enviado.
    v = _valor(args, flag)
    if v is not None:
        return v if _literal(flag, v, bruto) else None
    arq = _valor(args, flag + "-file")
    # Nome que aparece de novo no comando pode estar sendo gravado nele: o que está no disco não vale.
    if not arq or arq == "-" or bruto.count(os.path.basename(arq)) != 1 or not _disco_vale(arq, bruto):
        return None
    arq = os.path.expanduser(re.sub(r"^\$\{?HOME\}?(?=/|$)", "~", arq))
    if not os.path.isabs(arq) and MUDA_DIR.search(bruto):
        return None
    try:
        caminho = os.path.join(cwd, arq)
        # Só arquivo comum: /dev e /proc são do processo do hook (o stdin dele, não o do comando), e abrir FIFO o prende.
        if re.match(r"/(dev|proc)/", os.path.abspath(caminho)) or not os.path.isfile(caminho):
            return None
        # Só UTF-8 (com ou sem BOM) se lê com certeza: ANSI ou UTF-16 do PowerShell 5.1 passam. Cortado não é o texto inteiro.
        with open(caminho, encoding="utf-8-sig") as f:
            texto = f.read(500001)
        return None if "\0" in texto or len(texto) > 500000 else texto
    except (OSError, ValueError):
        return None


def _barra(chave, mensagem):
    # Teto de 2 bloqueios por despacho: na 3ª tentativa passa, e nenhum engano da trava fica sem saída.
    # Vence em 30 min, e não num despacho certo: outro com as mesmas flags no mesmo comando zeraria a conta a cada tentativa.
    marca = os.path.join(os.path.expanduser("~/.cache/fluxo-orca-travas"), chave)
    os.makedirs(os.path.dirname(marca), exist_ok=True)
    with open(marca, "a+") as f:
        if time.time() - os.path.getmtime(marca) > 1800:
            f.truncate(0)
        f.seek(0)
        if len(f.read()) >= 2:
            return None
        f.write("x")
    return mensagem + " Se o hook leu errado, repita o mesmo comando: a 3ª tentativa passa."


def _despacho(args, cwd):
    # O mesmo despacho entre tentativas: os argumentos sem o texto do --spec, que muda ao corrigir.
    resto = [a for k, a in enumerate(args) if not (a.startswith("--spec=") or a == "--spec" or (k and args[k - 1] == "--spec"))]
    return hashlib.sha1(json.dumps([cwd, resto]).encode()).hexdigest()


def falta_no_spec(args, cwd, bruto):
    try:
        # --retry-of repete a task que falhou, e o Orca não edita spec: cobrar aqui não teria saída.
        if not _verbo(args, "worker-start") or "--help" in args or _valor(args, "--retry-of") is not None:
            return None
        task = _valor(args, "--task")
        por_task = bool(task) and _valor(args, "--spec") is None and _valor(args, "--spec-file") is None
        if por_task:
            run = _valor(args, "--run")
            tasks = _orca("task-list", "--full", *(["--run", run] if run else []))["tasks"]
            spec = next((t.get("spec") for t in tasks if t.get("id") == task), None)
        else:
            spec = _texto(args, "--spec", cwd, bruto)
        if spec is None:
            return None
        papel = _papel(spec)
        falta = ""
        if not papel:
            falta = 'a linha "Papel: ..."'
        elif papel == "escritor":
            falta = ", ".join(f'a seção "{s}"' for s in SECOES if not _tem(_norm(spec), s.lower()))
        if not falta:
            return None
        msg = (f'Spec do worker-start sem {falta}. Todo spec leva a linha "Papel: {PAPEIS}" (um valor); '
               'com Papel escritor, leva também as seções "Comportamento final", "Fora do escopo" e "Casos" (título com ou sem #).')
        if por_task:
            msg += " O Orca não edita o spec de uma task: recrie com task-create (ou use --spec-file) e despache a nova."
        return _barra(_despacho(args, cwd), msg)
    except Exception:
        return None


def falta_na_entrega(args, cwd, bruto):
    try:
        if not _verbo(args, "send") or _valor(args, "--type") != "worker_done" or re.search(r"--outcome[= ]+[\"']?failed", bruto):
            return None
        did = _valor(args, "--dispatch-id") or ""
        if not re.fullmatch(r"ctx_\w+", did):
            return None
        corpo = _texto(args, "--body", cwd, bruto)
        # Sem corpo é certo só quando o comando não traz --body nenhum (aspas quebradas podem engolir a flag).
        if corpo is None and "--body" not in bruto:
            corpo = ""
        if corpo is None or _tem(_norm(corpo), "evidencias?(?: por item)?"):
            return None
        spec = _orca("brief", "--dispatch", did)["preamble"].split("=== TASK ===", 1)[-1]
        if _papel(spec) != "escritor":
            return None
        return _barra(did, 'worker_done de Papel escritor sem a seção "Evidência" no corpo. Falta: o título "Evidência" em linha própria '
                           'e, abaixo, caso -> o que foi testado ou conferido. Passe o texto em --body ou num arquivo já gravado em '
                           '--body-file <caminho absoluto>. Se não concluiu, use --outcome failed.')
    except Exception:
        return None
