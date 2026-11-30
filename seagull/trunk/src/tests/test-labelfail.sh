#!/bin/bash
# uso: test-labelfail.sh <dir-binarios-con-ASan> <dir-salida>
# Comando con label y error posterior en la carga del escenario (fromXml), con ASan/LSan/UBSan:
#   lf-bad  : accion invalida en el propio comando con label
#   lf-late : accion invalida en un comando posterior al que lleva el label
#   lf-ok   : control, label valido -> el escenario carga
# Los T_LabelData ya reservados no deben perderse cuando la carga falla. No necesita servidor.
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

# caso <nombre> <ok|neg> <none|start|stop>
caso() {
  local n="${1}" modo="${2}" donde="${3}" s rc
  s=$OUT/env/scenario/${n}.client.xml
  awk '
  /<traffic>/ { intr = 1 }
  intr && !s && sub(/<send channel="channel-1">/, "<send channel=\"channel-1\" label=\"a1\">") { s = 1 }
  { print }' "$BASE" > "$s"
  case "$donde" in
    start) sed -i 's|<start-timer></start-timer>|<start-timer></start-timer><inc-counter name="nope"></inc-counter>|' "$s" ;;
    stop)  sed -i 's|<stop-timer></stop-timer>|<stop-timer></stop-timer><inc-counter name="nope"></inc-counter>|' "$s" ;;
  esac
  if [ "$(grep -c 'label="a1"' "$s")" != 1 ]; then fallo "$n: no se pudo generar el escenario de prueba"; return; fi
  if [ "$donde" != none ] && ! grep -q -F 'name="nope"' "$s"; then fallo "$n: no se inserto la accion invalida"; return; fi
  ( cd "$OUT/env/run" && timeout -k 5 -s TERM 20 "$BIN/seagull" -conf ../config/conf.client.xml -scen ../scenario/${n}.client.xml -log ../logs/${n}.log -dico ../config/base_cx.xml -llevel ET < /dev/null > ../logs/${n}.out 2>&1 )
  rc=$?
  if [ "$rc" = 124 ] || [ "$rc" = 137 ]; then fallo "$n: el cliente no termino solo (rc=$rc)"; fi
  if grep -q -E 'ERROR: (Address|Leak)Sanitizer|runtime error' "$OUT/env/logs/${n}.out"; then
    fallo "$n: informe de ASan/LSan/UBSan (ver $OUT/env/logs/${n}.out)"
  fi
  if [ "$modo" = neg ]; then
    grep -q -F 'Counter [nope] not found' "$OUT/env/logs/${n}.log" || fallo "$n: falta el mensaje 'Counter [nope] not found'"
    grep -q -F 'Traffic scenario error' "$OUT/env/logs/${n}.log" || fallo "$n: el escenario invalido no fue rechazado"
  else
    if grep -q -F '|E|' "$OUT/env/logs/${n}.log"; then fallo "$n: errores de carga (ver $OUT/env/logs/${n}.log)"; fi
    grep -q -F 'PID [' "$OUT/env/logs/${n}.log" || fallo "$n: el escenario valido no llego a iniciar (falta 'PID [')"
  fi
}

caso lf-ok   ok  none
caso lf-bad  neg start
caso lf-late neg stop

if [ "$NERR" -eq 0 ]; then echo "RESULTADO: OK"; else echo "RESULTADO: FALLO ($NERR)"; exit 1; fi
