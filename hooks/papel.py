# Travas do spec (worker-start) e da entrega (worker_done), usadas por despacho-orca.sh e guarda-externos.sh.
# args: palavras de um comando já separado; bruto: o comando inteiro, para ler corpo de heredoc.
# As duas funções devolvem a mensagem de bloqueio ou None, e erro (Orca fora, JSON inesperado) libera.
import json, os, re, subprocess, unicodedata

PAPEIS = "escritor|revisor|auditor|verificador|segunda-opiniao|consulta|mecanico"
SECOES = ("Comportamento final", "Fora do escopo", "Casos")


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


def _texto(args, flag, cwd, bruto):
    # Texto de --spec/--body, ou do arquivo em --spec-file/--body-file. None = não dá para ler antes de o comando rodar.
    v = _valor(args, flag)
    if v is not None:
        if v.startswith("$") and v[1:2] not in ("(", "{") and "\\n" in v:  # $'...\n...'
            return v[1:].replace("\\n", "\n")
        if v.lstrip()[:1] in ("$", "`"):
            return bruto if "<<" in v else None
        return v
    arq = _valor(args, flag + "-file")
    if arq == "-":
        return bruto if "<<" in bruto else None
    if not arq:
        return None
    arq = os.path.expanduser(re.sub(r"^\$\{?HOME\}?(?=/|$)", "~", arq))
    try:
        with open(os.path.join(cwd, arq), encoding="utf-8", errors="replace") as f:
            return f.read(500000)
    except (OSError, ValueError):
        return None


def falta_no_spec(args, cwd, bruto):
    try:
        if not _verbo(args, "worker-start") or "--help" in args:
            return None
        spec = _texto(args, "--spec", cwd, bruto)
        task = _valor(args, "--task")
        if task and _valor(args, "--spec") is None and _valor(args, "--spec-file") is None:
            run = _valor(args, "--run")
            tasks = _orca("task-list", "--full", *(["--run", run] if run else []))["tasks"]
            spec = next((t.get("spec") for t in tasks if t.get("id") == task), None)
        if spec is None:
            return None
        papel = _papel(spec)
        if not papel:
            falta = 'a linha "Papel: ..."'
        elif papel != "escritor":
            return None
        else:
            falta = ", ".join(f'a seção "{s}"' for s in SECOES if not _tem(_norm(spec), s.lower()))
            if not falta:
                return None
    except Exception:
        return None
    return (f'Spec do worker-start sem {falta}. Todo spec leva a linha "Papel: {PAPEIS}" (um valor); '
            'com Papel escritor, leva também as seções "Comportamento final", "Fora do escopo" e "Casos" (título com ou sem #).')


def falta_na_entrega(args, cwd, bruto):
    try:
        if not _verbo(args, "send") or _valor(args, "--type") != "worker_done" or _valor(args, "--outcome") == "failed":
            return None
        did = _valor(args, "--dispatch-id") or ""
        if not re.fullmatch(r"ctx_\w+", did):
            return None
        spec = _orca("brief", "--dispatch", did)["preamble"].split("=== TASK ===", 1)[-1]
        if _papel(spec) != "escritor" or _tem(_norm(_texto(args, "--body", cwd, bruto) or ""), "evidencias?(?: por item)?"):
            return None
        # Teto de 2 bloqueios por dispatch: a trava não pode prender o worker em laço.
        marca = os.path.join(os.path.expanduser("~/.cache/fluxo-orca-evidencia"), did)
        os.makedirs(os.path.dirname(marca), exist_ok=True)
        with open(marca, "a+") as f:
            f.seek(0)
            if len(f.read()) >= 2:
                return None
            f.write("x")
    except Exception:
        return None
    return ('worker_done de Papel escritor sem a seção "Evidência" no corpo. Falta: o título "Evidência" em linha própria e, abaixo, '
            'caso → o que foi testado ou conferido. Passe o texto direto em --body ou num arquivo já gravado em --body-file '
            '<caminho absoluto>. Se não concluiu, use --outcome failed.')
