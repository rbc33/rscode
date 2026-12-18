#!/usr/bin/env bash
# install-worker.sh — instala un LaunchAgent que ejecuta `update.sh --auto` cada día a las 03:37.
# Si el Mac está dormido a esa hora, launchd lo ejecuta al despertar.
# Ponlo junto a update.sh en la raíz del fork y ejecútalo una vez. Para quitarlo: ./install-worker.sh --remove
set -euo pipefail

LABEL=com.rbc33.rscode-update
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/rscode-update.log"
DIR="$(cd "$(dirname "$0")" && pwd)"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
if [[ "${1:-}" == "--remove" ]]; then
  rm -f "$PLIST"
  echo "worker eliminado"
  exit 0
fi

chmod +x "$DIR/update.sh"
mkdir -p "$(dirname "$PLIST")" "$(dirname "$LOG")"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <!-- zsh -lic carga tu .zprofile y .zshrc, así tiene el mismo PATH que tu terminal (cargo, bun, node, zig) -->
  <key>ProgramArguments</key>
  <array>
    <string>/bin/zsh</string><string>-lic</string>
    <string>"$DIR/update.sh" --auto</string>
  </array>
  <key>StartCalendarInterval</key>
  <dict><key>Hour</key><integer>3</integer><key>Minute</key><integer>37</integer></dict>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
  <key>LowPriorityIO</key><true/>
  <key>Nice</key><integer>10</integer>
</dict>
</plist>
EOF

launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "worker instalado: $PLIST"
echo "log: $LOG"
echo "probarlo ya: launchctl kickstart gui/$(id -u)/$LABEL"
