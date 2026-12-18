#!/usr/bin/env bash
# update.sh — mantiene tu fork de RSCode al día con upstream + el PR #388 (zoom de ventana),
# lo compila, lo empaqueta y lo instala en /Applications.
#
# Uso (desde la raíz del fork, o deja el script ahí y ejecútalo desde cualquier sitio):
#   ./update.sh          actualiza, compila e instala aunque no haya cambios
#   ./update.sh --auto   modo worker: solo compila si upstream/main o el PR han cambiado
#
# Pasos sacados de .github/actions/setup/action.yml y .github/workflows/macos.yml del repo.
set -euo pipefail

PR=388
BRANCH=mi-rscode
APP_DEST=/Applications/RSCode.app
AUTO=0
[[ "${1:-}" == "--auto" ]] && AUTO=1

cd "$(dirname "$0")"
ROOT=$PWD

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }
notify() { osascript -e "display notification \"$1\" with title \"RSCode update\"" >/dev/null 2>&1 || true; }
fail() { log "ERROR: $1"; notify "$1"; exit 1; }
trap 'fail "falló en la línea $LINENO (mira el log)"' ERR

# --- 1. Traer upstream/main y el PR --------------------------------------------------------
git remote get-url upstream >/dev/null 2>&1 || git remote add upstream https://github.com/rokartur/rscode.git
[[ -z "$(git status --porcelain --untracked-files=no)" ]] || fail "hay cambios sin commitear en el fork"
git config rerere.enabled true   # recuerda cómo resolviste conflictos y los repite solo
git config rerere.autoupdate true
git checkout -q "$BRANCH"

before=$(git rev-parse HEAD)
git fetch -q upstream main "+pull/$PR/head:zoom-pr"

# --- Aviso: ¿se ha aceptado (o cerrado) el PR? ---------------------------------------------
# Pregunta a la API pública de GitHub; si no responde, mira si los commits del PR ya están en main.
pr_state=$(curl -fsS -m 15 "https://api.github.com/repos/rokartur/rscode/pulls/$PR" 2>/dev/null |
  python3 -c 'import sys,json; d=json.load(sys.stdin); print("merged" if d.get("merged_at") else d.get("state",""))' 2>/dev/null || true)
if [[ -z "$pr_state" ]] && git merge-base --is-ancestor zoom-pr upstream/main; then
  pr_state=merged
fi
if [[ "$pr_state" != "open" && -n "$pr_state" && "$(cat .pr-state 2>/dev/null)" != "$pr_state" ]]; then
  echo "$pr_state" > .pr-state
  if [[ "$pr_state" == merged ]]; then
    msg="¡PR #$PR aceptado! El zoom ya está en RSCode oficial: puedes volver a la versión oficial"
  else
    msg="PR #$PR cerrado SIN aceptar: el zoom solo seguirá en tu fork"
  fi
  log "$msg"
  osascript -e "display alert \"RSCode\" message \"$msg\"" >/dev/null 2>&1 || notify "$msg"
fi

for ref in upstream/main zoom-pr; do
  if ! git merge -q --no-edit "$ref"; then
    if [[ -z "$(git diff --name-only --diff-filter=U)" ]]; then
      git commit -q --no-edit   # rerere ya resolvió los conflictos como la última vez
      log "conflictos de $ref resueltos automáticamente (rerere)"
    else
      git merge --abort
      fail "conflicto al hacer merge de $ref: resuélvelo a mano"
    fi
  fi
done
after=$(git rev-parse HEAD)

install_app() {
  if pgrep -f "$APP_DEST/Contents/MacOS/" >/dev/null; then
    touch .pending-install
    notify "Build lista. Cierra RSCode y se instalará en la próxima pasada (o ejecuta ./update.sh)"
    log "RSCode está abierto: instalación pendiente"
    return
  fi
  rm -rf "$APP_DEST"
  ditto native/target/RSCode.app "$APP_DEST"
  rm -f .pending-install
  log "instalado en $APP_DEST"
  notify "RSCode actualizado ($(git rev-parse --short HEAD))"
}

if [[ $AUTO == 1 && "$before" == "$after" && -d "$APP_DEST" ]]; then
  log "sin cambios en upstream/main ni en el PR #$PR"
  [[ -f .pending-install ]] && install_app
  exit 0
fi
log "HEAD $before -> $after"
git push -q origin "$BRANCH" || log "aviso: no se pudo hacer push a origin"

# --- 2. Árbol de VS Code de referencia (upstream/), solo si cambia la versión --------------
VSCODE_VERSION=$(grep -oE 'git clone --branch [0-9.]+ ' .github/actions/setup/action.yml | head -1 | awk '{print $4}')
[[ -n "$VSCODE_VERSION" ]] || fail "no encuentro la versión de VS Code en action.yml"
PNPM=$(grep -oE 'pnpm@[0-9.]+' .github/actions/setup/action.yml | head -1)

if [[ "$(cat upstream/.ref-version 2>/dev/null)" != "$VSCODE_VERSION" ]]; then
  log "preparando VS Code $VSCODE_VERSION en upstream/ (tarda bastante)"
  rm -rf upstream
  git clone -q --branch "$VSCODE_VERSION" --depth 1 https://github.com/microsoft/vscode upstream
  (
    cd upstream
    VSCODE_SKIP_NODE_VERSION_CHECK=1 npx -y "$PNPM" install
    npx -y "$PNPM" run compile
    node build/lib/electron.ts   # package-app lee el Info.plist de referencia de aquí
  )
  echo "$VSCODE_VERSION" > upstream/.ref-version
fi

# --- 3. Extension host, binario y app ------------------------------------------------------
port/tools/build/fetch-builtin-extensions
bun port/tools/build/build-exthost
(cd native && cargo gc build --release -p app --locked)
# package-app termina con `spctl -a`, que siempre rechaza (exit 3) una app con firma local sin Developer ID.
# Eso es lo esperado aquí: la firma ya se ha verificado antes con codesign, así que el 3 se acepta.
rc=0
REF="$ROOT/upstream" port/tools/macos/package-app || rc=$?
[[ $rc == 0 || $rc == 3 ]] || fail "package-app falló (exit $rc)"

# --- 4. Instalar --------------------------------------------------------------------------
install_app
