# Travas do spec (worker-start) e da entrega (worker_done), usadas por despacho-orca.sh e guarda-externos.sh.
# args: palavras de um comando do nível de cima; cwd: onde a linha começa; bruto: a linha inteira, como foi escrita.
# Só barra com o texto integral e certo em mãos: o que não se lê com certeza passa, e erro (Orca fora, JSON inesperado) também.
# As duas funções devolvem a mensagem de bloqueio ou None.
import hashlib, json, os, re, subprocess, time, unicodedata

PAPEIS = "escritor|revisor|auditor|verificador|segunda-opiniao|consulta|mecanico"
SECOES = ("Comportamento final", "Fora do escopo", "Casos")
ENTREGA = (("Evidência", "evidencias?(?: por item)?", "caso -> o que foi testado ou conferido"),
           ("Tentei quebrar", "(?:o que )?tentei quebrar", "o que se tentou e o resultado"))
# Na linha "Auditoria:", só com estas palavras não há ponto nem motivo.
VAZIAS = set(("unica auditoria ponto pontos de nenhuma nenhum nada nao sem se aplica precisa ha tem e "
              "necessaria necessario desnecessaria desnecessario dispensada dispensado n/a "
              "no ao so uma fim final aplicavel requer da do branch pr").split())
# Lexemas do shell, na ordem em que valem; # só abre comentário no começo de uma palavra.
LEX = re.compile("|".join((
    r"(?P<cont>\\\r?\n)", r"(?P<sp>[ \t\r]+)", r"(?P<com>(?<![^ \t\r\n;&|()<>])(?<!\\[ \t])#[^\n]*)", r"(?P<op>[;&|()<>\n]+)",
    r"(?P<sq>'[^']*')", r'(?P<dq>"(?:\\.|[^"\\])*")', r"(?P<esc>\\.)", r"(?P<sub>\$\(|`)",
    r"(?P<ansi>\$'(?:\\.|[^'\\])*')",  # no $'…' o \' não fecha a string; o valor nunca é literal
    r"""(?P<txt>[^ \t\r\n;&|()<>'"\\`$]+|\$)""", r"(?P<ruim>.)")), re.S)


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


def _tem_plano(spec, cwd):
    # No spec cru, porque o caminho tem caixa e acento. Depois do caminho pode vir texto.
    for v in re.findall(r"^[ \t>#*_-]*plano[ \t]+aprovado[*_]*[ \t]*:[*_ \t]*(\S.*?)[ \t\r]*$", spec, re.I | re.M):
        for p in (v, v.split()[0]):
            p = p.rstrip(".,;").strip("`\"'*_")
            if os.name == "nt":
                p = re.sub(r"^/([a-zA-Z])/", r"\1:/", p)  # o Git Bash escreve c:/ como /c/
            if os.path.isfile(os.path.join(cwd, os.path.expanduser(p))):
                return True
    return False


def _tem_auditoria(spec):
    # Um ponto, ou "única" (ou a negação) com o motivo; o modelo copiado sem preencher não conta.
    for v in re.findall(r"^[ \t>#*_-]*auditoria[*_]*[ \t]*:[*_` \t]*(.*)$", _norm(spec), re.M):
        palavras = re.findall(r"n/a(?![^\W_])|[^\W_]+", v)
        if not re.search(r"<(?:ponto|motivo)>", v) and not VAZIAS.issuperset(palavras):
            return True
    return False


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


def _tokens(bruto):
    # (tokens, roda): palavra é (valor, literal) e operador é (sinal, None); roda = há crase, $( ) ou <( ) ativos.
    # Aspas que não fecham: None. O " \n" do fim fecha a última palavra e o último comando.
    toks, roda, pal = [], False, None
    for m in LEX.finditer(bruto + " \n"):
        g, t = m.lastgroup, m.group()
        if g == "ruim":
            return None
        if g in ("sp", "com", "op"):
            toks += ([pal] if pal else []) + ([(t, None)] if g == "op" else [])
            pal, roda = None, roda or g == "op" and ("<(" in t or ">(" in t)
        elif g != "cont":
            v = t[1:-1] if g in ("sq", "dq") else t[-1] if g == "esc" else t
            livre = g == "sq" or g == "txt" and t != "$" or g == "dq" and not re.search(r"[$`\\]", v)
            roda = roda or g == "sub" or g == "dq" and bool(re.search(r"\$\(|`", re.sub(r"\\.", "", v, flags=re.S)))
            v = re.sub(r'\\([\\"$`])|\\\n', r"\1", v) if g == "dq" else v
            pal = (pal[0] + v, pal[1] and livre) if pal else (v, livre)
    return toks, roda


def _caminho(flag, arq, cwd, toks):
    # O arquivo que o 1º orca com a flag vai ler. None se a linha pode regravá-lo antes ou ao mesmo tempo.
    nome, lido, mudou, trecho = os.path.basename(arq), None, False, []
    for sinal, livre in toks:
        if livre is not None or "<" in sinal or ">" in sinal:
            trecho.append((sinal, livre))
            continue
        palavras = [p for p, l in trecho if l is not None]
        # Atribuições da frente não contam; HOME= conta como comando, pois muda o ~.
        ini = next((k for k, p in enumerate(palavras) if not re.match(r"(?!HOME=)\w+=", p)), len(palavras))
        cmd, args = palavras[ini].replace("\\", "/") if ini < len(palavras) else "", palavras[ini + 1:]
        prog = "orca" if "ORCA_CLI_COMMAND" in cmd else re.sub(r"(-ide)?(\.exe|\.cmd)?$", "", cmd.split("/")[-1])
        if not lido and "orchestration" in palavras and _valor(palavras, flag) == arq:
            lido = os.path.expanduser(re.sub(r"^\$\{?HOME\}?(?=/|$)", "~", arq))
            # Incerto: relativo depois de cd, ou saída do próprio comando para o arquivo (ou para nome ainda por expandir).
            if mudou and not os.path.isabs(lido) or any(
                    l is None and ">" in op and (not alvo[1] or os.path.basename(alvo[0]) == nome)
                    for (op, l), alvo in zip(trecho, trecho[1:])):
                return None
            lido = os.path.join(cwd, lido)
        elif lido:
            if prog != "orca" and any(os.path.basename(p.split("=", 1)[-1]) == nome for p in palavras):
                return None
        else:
            # Antes, só o que não regrava o spec (cd, orca, reserva/consulta do agent-pool), sem redirecionar, com && ou ; .
            pool = (re.fullmatch(r"(?:~|\$HOME|\$\{HOME\}|(?:[A-Za-z]:)?(?:/[^/]+)*)/\.agents/bin/agent-pool(?:\.cmd)?", cmd)
                    and (args[:1] in (["writer"], ["status"])
                         or args[:1] == ["slot"] and args[1:2] in (["take"], ["swap"], ["release"], ["free"])))
            if (sinal.replace("\n", "") not in ("&&", ";", "") or any(l is None for _, l in trecho)
                    or not (not cmd or prog in ("cd", "orca") or pool)):
                return None
            mudou = mudou or prog == "cd"
        trecho = []
    return lido


def _texto(args, flag, cwd, lido):
    # Texto de --spec/--body, ou do arquivo em --spec-file/--body-file. None = não dá para ter certeza do que será enviado.
    if not lido:
        return None
    toks, roda = lido
    v = _valor(args, flag)
    if v is not None:
        # Certo = o comando traz o valor inteiro depois da flag, sem nada que o shell expanda.
        certo = (f"{flag}={v}", True) in toks or any(a[0] == flag and b == (v, True) for a, b in zip(toks, toks[1:]))
        return v if certo else None
    arq = _valor(args, flag + "-file")
    caminho = arq and arq != "-" and not roda and _caminho(flag + "-file", arq, cwd, toks)
    if not caminho:
        return None
    try:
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
            spec = _texto(args, "--spec", cwd, _tokens(bruto))
        if spec is None:
            return None
        papel = _papel(spec)
        falta = ""
        if not papel:
            falta = 'a linha "Papel: ..."'
        elif papel == "escritor":
            faltas = [f'a seção "{s}"' for s in SECOES if not _tem(_norm(spec), s.lower())]
            if not _tem_plano(spec, cwd):
                faltas.append('a linha "Plano aprovado: <arquivo>" com um arquivo que exista')
            if not _tem_auditoria(spec):
                faltas.append('a linha "Auditoria: <ponto>" ou "Auditoria: única — <motivo>"')
            falta = ", ".join(faltas)
        if not falta:
            return None
        msg = (f'Spec do worker-start sem {falta}. Todo spec leva a linha "Papel: {PAPEIS}" (um valor); '
               'com Papel escritor, leva também as seções "Comportamento final", "Fora do escopo" e "Casos" (título com ou sem #) '
               'e as linhas "Plano aprovado: <arquivo>" e "Auditoria: <ponto>" (ou "Auditoria: única — <motivo>").')
        if por_task:
            msg += " O Orca não edita o spec de uma task: recrie com task-create (ou use --spec-file) e despache a nova."
        return _barra(_despacho(args, cwd), msg)
    except Exception:
        return None


def falta_na_entrega(args, cwd, bruto):
    try:
        if not _verbo(args, "send") or _valor(args, "--type") != "worker_done" or _valor(args, "--outcome") == "failed":
            return None
        did = _valor(args, "--dispatch-id") or ""
        if not re.fullmatch(r"ctx_\w+", did):
            return None
        lido = _tokens(bruto)
        corpo = _texto(args, "--body", cwd, lido)
        # Sem corpo é certo só quando o comando não traz palavra --body nenhuma.
        if corpo is None and lido and not any(l is not None and p.startswith("--body") for p, l in lido[0]):
            corpo = ""
        if corpo is None:
            return None
        faltas = [(t, d) for t, nome, d in ENTREGA if not _tem(_norm(corpo), nome)]
        if not faltas:
            return None
        spec = _orca("brief", "--dispatch", did)["preamble"].split("=== TASK ===", 1)[-1]
        if _papel(spec) != "escritor":
            return None
        secoes = " e ".join(f'"{t}"' for t, _ in faltas)
        como = "; ".join(f'o título "{t}" em linha própria e, abaixo, {d}' for t, d in faltas)
        return _barra(did, f'worker_done de Papel escritor sem {secoes} no corpo. Falta: {como}. Passe o texto em --body ou num arquivo '
                           'já gravado em --body-file <caminho absoluto>. Se não concluiu, use --outcome failed.')
    except Exception:
        return None
