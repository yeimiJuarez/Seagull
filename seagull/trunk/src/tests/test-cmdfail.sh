#!/bin/bash
# uso: test-cmdfail.sh <dir-binarios-con-ASan> <dir-salida>
# Acciones invalidas dentro de <command> de <correlation> (analyze_correlation_command), con ASan/LSan/UBSan:
#   pre-action, post-action o ambas con una accion que falla tras otra ya creada -> escenario rechazado, sin fugas
#   (acciones pendientes en las listas locales y copias dejadas en los mapas pre/post de correlacion)
# Cualquier informe de ASan, LSan o UBSan es un fallo. No necesita servidor.
. "$(dirname "${0}")/lib.sh"
: "${LSAN_OPTIONS:=suppressions=$HERE/lsan.supp}"
export LSAN_OPTIONS
BIN=$(realpath "${1}" 2>/dev/null); OUT=$(realpath -m "${2}" 2>/dev/null)
if [ ! -x "$BIN/seagull" ] || [ -z "$OUT" ]; then
  echo "uso: $(basename "${0}") <dir-binarios-con-ASan> <dir-salida>"; exit 1
fi
if ! ldd "$BIN/seagull" | grep -q libasan; then
  echo "RESULTADO: FALLO (el binario no tiene ASan; la prueba no seria valida)"; exit 1
fi
prepare_env "$OUT"
export LD_LIBRARY_PATH="$BIN"
BASE=$OUT/env/scenario/sar-saa.client.xml
NERR=0

fallo() { echo "  FALLO: $1"; NERR=$((NERR + 1)); }

if [ ! -f "$BASE" ]; then echo "RESULTADO: FALLO (no existe $BASE)"; exit 1; fi

# caso <nombre> <ok|neg> <acciones-del-command>
caso() {
  local n="${1}" modo="${2}" acc="${3}" s rc
  s=$OUT/env/scenario/${n}.client.xml
  awk -v acc="$acc" '
  /<traffic>/ && !intr {
    print "<correlation>"
    print "  <channel name=\"channel-1\">"
    print "    <retrieve>"
    print "      <search-in-map name=\"Session-Id\"></search-in-map>"
    print "    </retrieve>"
    print "    <command name=\"a1\">"
    print acc
    print "    </command>"
    print "  </channel>"
    print "</correlation>"
    print ""
    intr = 1
  }
  intr && !s && sub(/<send channel="channel-1">/, "<send channel=\"channel-1\" label=\"a1\">") { s = 1 }
  { print }' "$BASE" > "$s"
  if [ "$(grep -c 'label="a1"' "$s")" != 1 ] || ! grep -q -F 'command name="a1"' "$s"; then
    fallo "$n: no se pudo generar el escenario de prueba"; return
  fi
  ( cd "$OUT/env/run" && timeout -k 5 -s TERM 20 "$BIN/seagull" -conf ../config/conf.client.xml -scen ../scenario/${n}.client.xml -log ../logs/${n}.log -dico ../config/base_cx.xml -llevel ET < /dev/null > ../logs/${n}.out 2>&1 )
  rc=$?
  if [ "$rc" = 124 ] || [ "$rc" = 137 ]; then fallo "$n: el cliente no termino solo (rc=$rc)"; fi
  if grep -q -E 'ERROR: (Address|Leak)Sanitizer|runtime error' "$OUT/env/logs/${n}.out"; then
    fallo "$n: informe de ASan/LSan/UBSan (ver $OUT/env/logs/${n}.out)"
  fi
  if [ "$modo" = neg ]; then
    grep -q -F 'No definition found for [NoExiste]' "$OUT/env/logs/${n}.log" || fallo "$n: falta el mensaje 'No definition found'"
    grep -q -F 'Error on [command] section' "$OUT/env/logs/${n}.log" || fallo "$n: la correlacion invalida no fue rechazada"
  else
    if grep -q -F '|E|' "$OUT/env/logs/${n}.log"; then fallo "$n: errores de carga (ver $OUT/env/logs/${n}.log)"; fi
    grep -q -F 'PID [' "$OUT/env/logs/${n}.log" || fallo "$n: el escenario valido no llego a iniciar (falta 'PID [')"
  fi
}

OKACC='<inc-counter name="session-counter"></inc-counter>'
BADACC='<set-value name="NoExiste" format="x"></set-value>'

caso cf-ok   ok  "<post-action>${OKACC}</post-action>"
caso cf-post neg "<post-action>${OKACC}${BADACC}</post-action>"
caso cf-pre  neg "<pre-action>${OKACC}${BADACC}</pre-action>"
caso cf-both neg "<pre-action>${OKACC}</pre-action><post-action>${OKACC}${BADACC}</post-action>"

if [ "$NERR" -eq 0 ]; then echo "RESULTADO: OK"; else echo "RESULTADO: FALLO ($NERR)"; exit 1; fi
