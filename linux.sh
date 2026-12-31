#!/bin/bash
set -euo pipefail
fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ "$(uname -s)" == Linux && "$EUID" != 0 && -t 0 ]] || fail 'Ouvrez un terminal Linux avec votre utilisateur habituel, sans sudo.'
[[ ! -e "$HOME/.ai-deep-cli/aideep.py" ]] || fail 'Installation existante conservee. Utilisez ai-deep status.'
export PATH="$HOME/.local/bin:/usr/local/bin:$PATH"
. /etc/os-release
case "$ID:$VERSION_CODENAME" in
    ubuntu:jammy|ubuntu:noble|ubuntu:resolute|debian:bookworm|debian:trixie) ;;
    *) fail "Preparation automatique disponible pour Ubuntu 22.04/24.04/26.04 ou Debian 12/13." ;;
esac
case "$(dpkg --print-architecture)" in
    amd64) arch=x64; hash=a65a8c81e51dbc4d4f492c737b0a0c635444107748bfb470b04819932dde79eb ;;
    arm64) arch=arm64; hash=e406d329edfec0a7c14b97acfce69c58365a4c709c8b682f1b4f71c0988d8ea1 ;;
    *) fail 'Utilisez un systeme x64 ou ARM64.' ;;
esac
command -v sudo >/dev/null || fail "Ce compte doit disposer de sudo."
ask() { local reply; read -r -p "$1 [oui/N] " reply && [[ "$reply" == oui ]]; }
echo 'AI-Deep | 1 Tout installer   2 Choisir les applications   3 Commande seule'
read -r -p 'Choix > ' choice
selected=()
case "$choice" in
    1) selected=(knowledge claude apc monitor) ;;
    2) for r in knowledge claude apc monitor; do
           if ask "Installer $r ?"; then selected+=("$r"); fi
       done
       (( ${#selected[@]} > 0 )) || fail "Aucune application choisie." ;;
    3) selected=(cli) ;;
    *) exit 0 ;;
esac
has() { [[ " ${selected[*]} " == *" $1 "* ]]; }
echo "Preparation de Python, PowerShell et des outils manquants pour : ${selected[*]}"
ask 'Installer les prerequis manquants ?' || exit 0
updated=0
refresh() { if (( !updated )); then sudo apt-get update; updated=1; fi; }
packages() {
    local pkg missing=()
    for pkg in "$@"; do
        if [[ "$(dpkg-query -W -f='${db:Status-Status}' "$pkg" 2>/dev/null || true)" != installed ]]; then missing+=("$pkg"); fi
    done
    if (( ${#missing[@]} )); then
        refresh
        sudo apt-get install -y --no-remove --no-install-recommends "${missing[@]}"
    fi
}
packages python3 curl ca-certificates
python3 -I -c 'import sys;sys.exit(sys.version_info<(3,10))' || fail 'Python 3.10+ requis.'
if has knowledge; then packages python3-venv; fi
if has claude; then packages python3-venv git openssl zstd unzip; fi
if has apc; then packages acl; fi
tmp=$(mktemp -d)
trap 'rm -f -- "$tmp/docker.asc" "$tmp/docker.sources" "$tmp/pwsh.tgz"; rmdir "$tmp" 2>/dev/null || true' EXIT
ready() { command -v pwsh >/dev/null && pwsh -NoLogo -NoProfile -NonInteractive -Command 'if ($PSVersionTable.PSVersion -lt [version]"7.4") {exit 1}'; }
if ! ready; then
    packages libicu-dev libgssapi-krb5-2
    dest="$HOME/.local/share/ai-deep/powershell-7.7.1"
    if [[ ! -x "$dest/pwsh" ]]; then
        curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 -o "$tmp/pwsh.tgz" "https://github.com/PowerShell/PowerShell/releases/download/v7.7.1/powershell-7.7.1-linux-$arch.tar.gz"
        echo "$hash  $tmp/pwsh.tgz" | sha256sum -c - || fail 'Archive Microsoft non conforme.'
        mkdir -p "$HOME/.local/share/ai-deep" "$HOME/.local/bin"
        stage=$(mktemp -d "$HOME/.local/share/ai-deep/stage.XXXXXXXX")
        tar -xzf "$tmp/pwsh.tgz" --no-same-owner -C "$stage"
        chmod u+x "$stage/pwsh"
        mv -Tn "$stage" "$dest"
    fi
    mkdir -p "$HOME/.local/bin"
    if [[ ! -e "$HOME/.local/bin/pwsh" && ! -L "$HOME/.local/bin/pwsh" ]]; then
        ln -s "$dest/pwsh" "$HOME/.local/bin/pwsh"
    fi
    export PATH="$dest:$PATH"
    ready || fail "PowerShell n'a pas demarre."
fi
use_group=0
if has monitor || has apc; then
    if ! command -v docker >/dev/null; then
        refresh
        if ! LC_ALL=C apt-cache policy docker-ce | grep -E 'Candidate: [0-9]' >/dev/null; then
            keyfile=/etc/apt/keyrings/ai-deep-docker.asc
            list=/etc/apt/sources.list.d/ai-deep-docker.sources
            host="https://download.docker.com/linux/$ID"
            curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 "$host/gpg" -o "$tmp/docker.asc"
            echo "1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570  $tmp/docker.asc" | sha256sum -c - || fail 'Cle Docker inconnue.'
            printf 'Types: deb\nURIs: %s\nSuites: %s\nComponents: stable\nArchitectures: %s\nSigned-By: %s\n' "$host" "$VERSION_CODENAME" "$(dpkg --print-architecture)" "$keyfile" > "$tmp/docker.sources"
            if [[ -e "$list" ]] && ! cmp -s "$tmp/docker.sources" "$list"; then fail 'Source Docker existante conservee.'; fi
            sudo install -d -m 0755 /etc/apt/keyrings
            sudo install -m 0644 "$tmp/docker.asc" "$keyfile"
            sudo install -m 0644 "$tmp/docker.sources" "$list"
            updated=0
        fi
        packages docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
    elif ! docker compose version >/dev/null 2>&1 || ! docker buildx version >/dev/null 2>&1; then
        refresh
        if dpkg-query -W docker-ce-cli >/dev/null 2>&1; then
            packages docker-buildx-plugin docker-compose-plugin
        else
            packages docker-buildx
            if apt-cache show docker-compose-v2 >/dev/null 2>&1; then packages docker-compose-v2; else packages docker-compose; fi
        fi
    fi
    docker compose version
    docker buildx version
    help=$(docker compose build --help)
    [[ "$help" == *--builder* ]] || fail 'Compose avec --builder requis.'
    [[ -z "${DOCKER_HOST-}" && -z "${DOCKER_CONTEXT-}" ]] || fail 'Utilisez le moteur Docker local.'
    [[ "$(docker context inspect --format '{{.Endpoints.docker.Host}}')" == unix://* ]] || fail 'Le moteur Docker doit etre local.'
    if ! docker info >/dev/null 2>&1; then
        sudo systemctl start docker
        if ! docker info >/dev/null 2>&1; then
            if ! id -nG "$(id -un)" | tr ' ' '\n' | grep -qx docker; then
                ask "Le groupe docker donne des droits equivalents a root. Ajouter uniquement $(id -un) ?" || fail 'Acces Docker requis.'
                sudo usermod -aG docker "$(id -un)"
            fi
            sg docker -c 'docker info >/dev/null' || fail 'Reconnectez votre session puis relancez la commande.'
            use_group=1
        fi
    fi
fi
code=$(cat <<'AIDEEP_PY'
# AI-Deep installer. Only the authenticated, pinned private bootstrap can run.
import base64
import getpass
import hashlib
import json
import os
import shutil
import re
import sys
import warnings
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

EXPECTED = '77a712f4b47b51c75f5258e0b774b793a4877d56403d0110ef6502b1c0870bfa'
PACKAGE = 'jimmindev/ai-deep-monitor-v2-integral'


def fetch(url, auth):
    req = Request(url, headers={'User-Agent': 'AI-Deep-Installer'})
    req.add_unredirected_header('Authorization', auth)
    with urlopen(req, timeout=60) as response:
        if not response.url.startswith('https://') or response.status != 200:
            sys.exit('Connexion non valide.')
        return response.headers, response.read(65536)


def download(key):
    headers, info = fetch('https://api.github.com/user', 'Bearer ' + key)
    if headers.get('X-OAuth-Scopes', '').strip() != 'read:packages':
        sys.exit('Utilisez une cle classique limitee a read:packages.')
    login = json.loads(info)['login']
    auth = base64.b64encode((login + ':' + key).encode()).decode()
    url = 'https://ghcr.io/token?service=ghcr.io&scope=repository:' + PACKAGE + ':pull'
    _, reply = fetch(url, 'Basic ' + auth)
    url = 'https://ghcr.io/v2/' + PACKAGE + '/blobs/sha256:' + EXPECTED
    _, source = fetch(url, 'Bearer ' + json.loads(reply)['token'])
    if hashlib.sha256(source).hexdigest() != EXPECTED:
        sys.exit('Fichier non conforme. Installation interrompue.')
    return source


def main():
    if sys.platform != 'linux' or sys.version_info < (3, 10):
        sys.exit('Utilisez le lanceur Linux avec Python 3.10 ou plus recent.')
    if not os.geteuid():
        sys.exit('Lancez sans sudo.')
    if not shutil.which('pwsh'):
        sys.exit('PowerShell 7.4+ (pwsh) requis.')
    roles = sys.argv[1:]
    if roles == ['cli']:
        roles = []
    if not sys.stdin.isatty():
        sys.exit('Ouvrez un terminal interactif.')
    warnings.simplefilter('error', getpass.GetPassWarning)
    try:
        key = getpass.getpass('Cle de lecture GitHub (read:packages) > ').strip()
        if not re.fullmatch(r'[!-~]{1,512}', key):
            sys.exit('Cle absente ou incorrecte.')
        source = download(key)
    except HTTPError as exc:
        sys.exit('Acces refuse ou paquet indisponible. Verifiez la cle et ses droits. HTTP %s' % exc.code)
    except (OSError, URLError, ValueError, KeyError, getpass.GetPassWarning):
        sys.exit('Connexion impossible. Verifiez le terminal et le reseau.')
    exec(compile(source, '<ai-deep>', 'exec'), {'__name__': '__main__', 'client_key': key, 'requested_roles': roles})


if __name__ == '__main__':
    main()
AIDEEP_PY
)
if (( use_group )); then
    AIDEEP_CODE="$code" AIDEEP_ROLES="${selected[*]}" sg docker -c 'exec python3 -I -B -c "$AIDEEP_CODE" $AIDEEP_ROLES'
else
    python3 -I -B -c "$code" "${selected[@]}"
fi
