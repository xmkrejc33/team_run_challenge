#!/bin/bash
# Kouřový test v simulátoru. Nástroj flutter si občas nevšimne, že se aplikace
# už spustila, a čeká na ni donekonečna. Takový pokus se ukončí a zopakuje.
# Skutečné selhání testu nebo sestavení se neopakuje.
# Použití: ios_smoke_test.sh <UDID simulátoru>
set -u

udid="$1"
log=integration_test.log
attempts=3
# Po sestavení se aplikace spustí a test proběhne zhruba do minuty.
max_wait_after_build=240
# Hlavní sestavení proběhlo už předtím, tady se jen doplní testovací kód.
max_wait_for_build=480

for attempt in $(seq 1 "$attempts"); do
  echo "Pokus $attempt z $attempts"
  : > "$log"
  flutter test integration_test -d "$udid" > "$log" 2>&1 &
  pid=$!
  waited=0
  building=0
  hung=false
  while kill -0 "$pid" 2>/dev/null; do
    sleep 5
    if grep -q "Xcode build done" "$log"; then
      waited=$((waited + 5))
      if [ "$waited" -ge "$max_wait_after_build" ]; then
        hung=true
        break
      fi
    else
      building=$((building + 5))
      if [ "$building" -ge "$max_wait_for_build" ]; then
        hung=true
        break
      fi
    fi
  done

  if [ "$hung" = false ]; then
    wait "$pid"
    status=$?
    cat "$log"
    exit "$status"
  fi

  cat "$log"
  echo "::warning::Test se zasekl (pokus $attempt, sestavování $building s, po sestavení $waited s)."
  pkill -9 -f flutter_tools || true
  pkill -9 -f "log stream" || true
  pkill -9 xcodebuild || true
  wait "$pid" 2>/dev/null
  xcrun simctl terminate "$udid" cz.xmkrejc33.teamrunchallenge || true
done

echo "::error::Test se zasekl ve všech $attempts pokusech."
exit 1
