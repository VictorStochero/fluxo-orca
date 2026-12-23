#!/bin/sh
# Orca falso da matriz estado x hook x posição (copiado como "orca" pelas suítes); o id escolhe o caso.
# Estados de dispatch do Orca (CHECK de dispatch_contexts.status): pending dispatched completed failed circuit_broken.
for a; do case $a in ctx_*) d=$a ;; esac; done
h=term_eu
case ${d:-} in
    ctx_1) s=pending ;;
    ctx_2) s=dispatched ;;
    ctx_3) s=completed ;;
    ctx_4) s=failed ;;
    ctx_5) s=circuit_broken ;;
    ctx_7) exit 1 ;;            # Orca sem resposta
    *) h=term_outro s=dispatched ;;
esac
printf '{"ok":true,"result":{"dispatch":{"assigneeHandle":"%s","status":"%s"}}}\n' "$h" "$s"
