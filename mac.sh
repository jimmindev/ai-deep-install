#!/bin/bash
set -euo pipefail
umask 077
fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ "$(uname -s)/$(uname -m)" == Darwin/arm64 && "$EUID" != 0 ]] || fail "Mac Apple Silicon en mode natif requis. Lancez sans sudo."
[[ -t 0 ]] || fail "Utilisez Terminal."
[[ ! -e "$HOME/.ai-deep-cli/aideep.py" ]] || fail "Installation existante conservee. Utilisez ai-deep status."
export PATH="/opt/homebrew/opt/python@3.12/libexec/bin:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"
echo 'AI-Deep | Preparation du Mac'
echo 'Outils Apple, Homebrew et Python 3.12 seront proposes si necessaire.'
read -r -p 'Continuer ? [oui/N] ' consent
[[ "$consent" == oui ]] || exit 0
if ! /usr/bin/xcrun --find git >/dev/null 2>&1; then
    /usr/bin/xcode-select --install || true
    read -r -p "Terminez l'installation Apple puis appuyez sur Entree. " done_apple
    /usr/bin/xcrun --find git >/dev/null 2>&1 || fail 'Outils Apple indisponibles. Relancez apres installation.'
fi
if [[ ! -x /opt/homebrew/bin/brew ]]; then
    tmp=$(/usr/bin/mktemp -t ai-deep-brew)
    trap '/bin/rm -f -- "$tmp"' EXIT
    /usr/bin/curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 -o "$tmp" 'https://raw.githubusercontent.com/Homebrew/install/d76ed6a2cee071ed104b97d56dd728fb42db1aef/install.sh'
    expected='1a3e980f037257256f665a6dd3a67091d6f760e62459ea73c1bbd2e454c6530b'
    echo "$expected  $tmp" | /usr/bin/shasum -a 256 -c - || fail 'Installateur Homebrew non conforme.'
    /bin/bash "$tmp"
    /bin/rm -f -- "$tmp"
    trap - EXIT
fi
python=/opt/homebrew/opt/python@3.12/bin/python3.12
if [[ ! -x "$python" ]]; then /opt/homebrew/bin/brew install python@3.12; fi
"$python" -I -c 'import platform,sys;sys.exit(platform.machine()!="arm64")' || fail 'Python ARM64 requis.'
# The verified private installer handles PowerShell and application-specific tools.
"$python" -I -B -c "$(cat <<'AIDEEP_PY'
# AI-Deep installer. Only the authenticated, pinned private bootstrap can run.
import base64
import getpass
import hashlib
import json
import os
import platform
import re
import sys
import warnings
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

EXPECTED = '1512c7b3bcb80fe55140d6f83511194ebe64e78fef1846bb9d104d2c309041e1'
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
    if sys.platform != 'darwin' or sys.version_info < (3, 10):
        sys.exit('Utilisez le lanceur Mac avec Python 3.10 ou plus recent.')
    if platform.machine() != 'arm64' or not os.geteuid():
        sys.exit('Mac Apple Silicon requis, sans Rosetta ni sudo.')
    if not os.path.isfile('/opt/homebrew/bin/brew'):
        sys.exit('Installez Homebrew depuis https://brew.sh/fr/')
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
    exec(compile(source, '<ai-deep>', 'exec'), {'__name__': '__main__', 'client_key': key})


if __name__ == '__main__':
    main()
AIDEEP_PY
)"
