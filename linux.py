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

EXPECTED = '1408690dfadec97669dcc0a623475d452d67fd12365e27ac6850a500ba736739'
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
