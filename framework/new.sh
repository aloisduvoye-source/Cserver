#!/bin/bash
# Crée un nouveau projet à partir de celui-ci : copie framework/, Makefile, Caddyfile et
# .gitignore, et part d'une application minimale (framework/template/).
#   make new DIR=~/nouveauProjet
set -eu

if [ $# -ne 1 ] || [ -z "$1" ]; then
    echo "usage : make new DIR=~/nouveauProjet" >&2
    exit 2
fi

# zsh ne développe pas ~ dans DIR=~/... : on le fait ici
DEST=$1
case "$DEST" in
    "~") DEST=$HOME ;;
    "~/"*) DEST=$HOME/${DEST#"~/"} ;;
esac

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TEMPLATE=$ROOT/framework/template
DEST=$(realpath -m -- "$DEST")

case "$DEST/" in
    "$ROOT/"*) echo "le nouveau projet ne peut pas être dans celui-ci ($ROOT)" >&2; exit 1 ;;
esac
if [ -e "$DEST" ] && [ -n "$(ls -A "$DEST" 2>/dev/null)" ]; then
    echo "$DEST existe déjà et n'est pas vide : rien n'est copié" >&2
    exit 1
fi
mkdir -p "$DEST"

command cp -R "$ROOT/framework" "$DEST/framework"
command cp "$ROOT/Makefile" "$ROOT/Caddyfile" "$ROOT/.gitignore" "$DEST/"
command cp -R "$TEMPLATE/app" "$DEST/app"
command cp -R "$TEMPLATE/tests" "$DEST/tests"
command cp "$TEMPLATE/README.md" "$DEST/README.md"
chmod +x "$DEST/tests/run.sh" "$DEST/framework/new.sh"

echo "projet créé : $DEST"
echo "  cd $DEST && make run     puis http://localhost:8080"
