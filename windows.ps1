# Windows 11 / Windows PowerShell 5.1 or later
& {
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT' -or ![Environment]::Is64BitProcess) { throw 'Ouvrez Windows PowerShell 64 bits.' }
if (Test-Path -LiteralPath "$HOME\.ai-deep-cli\aideep.py") {throw 'Installation existante conservee. Utilisez ai-deep status.'}
$oldPath = $env:Path
$oldTls = [Net.ServicePointManager]::SecurityProtocol
$PSNativeCommandUseErrorActionPreference = $false
function Update-ClientPath {
    $env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User') + ';' + $oldPath
}
function Find-ClientTool([string]$name) {
    $exe = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($exe) {return $exe.Source}
}
function Request-ClientWinGet {
    if (Find-ClientTool winget.exe) {return}
    try {
        Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe -ErrorAction Stop
    } catch {Write-Host 'Initialisation du gestionnaire Microsoft WinGet...'}
    Update-ClientPath
    if (Find-ClientTool winget.exe) {return}
    if ((Read-Host 'Installer Microsoft.WinGet.Client depuis PowerShell Gallery ? [oui/N]') -ne 'oui') {throw 'WinGet requis.'}
    if ((Get-PSRepository PSGallery).SourceLocation -notmatch '^https://www\.powershellgallery\.com/api/v2/?$') {throw 'Source PSGallery non reconnue.'}
    Install-PackageProvider -Name NuGet -Scope CurrentUser -MinimumVersion 2.8.5.201 -Force | Out-Host
    Install-Module Microsoft.WinGet.Client -Scope CurrentUser -Repository PSGallery -Force
    Import-Module Microsoft.WinGet.Client
    Repair-WinGetPackageManager | Out-Host
    Update-ClientPath
    if (!(Find-ClientTool winget.exe)) {throw 'Rouvrez PowerShell et relancez la commande apres activation de WinGet.'}
}
function Install-ClientTool([string]$id) {
    Request-ClientWinGet
    Write-Host "Installation de $id via Microsoft WinGet"
    & winget.exe install --exact --id $id --source winget | Out-Host
    if ($LASTEXITCODE -ne 0) {throw "Installation de $id interrompue. Verifiez les messages, puis relancez cette commande."}
    Update-ClientPath
}
function Find-ClientPython {
    foreach ($tool in 'py.exe','python.exe') {
        $path = Find-ClientTool $tool
        if (!$path -or ($tool -eq 'python.exe' -and $path -like '*\Microsoft\WindowsApps\python.exe')) {continue}
        $value = & $path -I -c 'import sys;print(sys.executable) if sys.version_info >= (3,10) else sys.exit(1)' 2>$null
        if ($LASTEXITCODE -eq 0 -and $value -and (Test-Path -LiteralPath $value)) {return $value}
    }
    foreach ($path in "$env:LOCALAPPDATA\Programs\Python\Python312\python.exe","$env:ProgramFiles\Python312\python.exe") {
        if (Test-Path -LiteralPath $path) {return $path}
    }
}
function Test-ClientPwsh {
    if (!(Find-ClientTool pwsh.exe)) {return $false}
    & pwsh.exe -NoProfile -NonInteractive -Command 'if ($PSVersionTable.PSVersion -lt [version]::new(7,4)) {exit 1}'
    return ($LASTEXITCODE -eq 0)
}
function Test-ClientEngine {
    if (!(Find-ClientTool docker.exe)) {return $false}
    try {
        $type = & docker.exe info --format '{{.OSType}}' 2>$null
        return ($LASTEXITCODE -eq 0 -and $type -eq 'linux')
    } catch {return $false}
}
function Initialize-ClientDocker {
    if ($env:DOCKER_HOST -or $env:DOCKER_CONTEXT) {throw 'Utilisez le moteur Docker Desktop local.'}
    $desktop = "$env:ProgramFiles\Docker\Docker\Docker Desktop.exe"
    if (!(Test-ClientEngine)) {
        $wsl = "$env:SystemRoot\System32\wsl.exe"
        if (!(Test-Path -LiteralPath $wsl)) {throw 'Mettez Windows 11 a jour pour disposer de WSL.'}
        $version = ''
        try {$version = ((& $wsl --version 2>$null) -join ' ').Replace([string][char]0,'')} catch {}
        if ($version -notmatch '(\d+\.\d+\.\d+(\.\d+)?)') {
            if ((Read-Host 'Activer WSL pour Docker ? Un redemarrage peut etre necessaire [oui/N]') -ne 'oui') {throw 'WSL requis.'}
            $job = Start-Process -FilePath $wsl -ArgumentList '--install','--no-distribution' -WindowStyle Hidden -Verb RunAs -Wait -PassThru
            if ($job.ExitCode -notin 0,3010) {throw "Activation WSL interrompue ($($job.ExitCode))."}
            throw 'WSL active. Redemarrez Windows puis relancez la meme commande.'
        } elseif ([version]$Matches[1] -lt [version]'2.1.5') {
            & $wsl --update | Out-Host
            if ($LASTEXITCODE -ne 0) {throw 'Terminez la mise a jour WSL puis relancez la commande.'}
        }
        if (!(Test-Path -LiteralPath $desktop)) {
            $localDesktop = "$env:LOCALAPPDATA\Programs\DockerDesktop\Docker Desktop.exe"
            if (!(Test-Path -LiteralPath $localDesktop)) {Install-ClientTool Docker.DockerDesktop}
            if (Test-Path -LiteralPath $localDesktop) {$desktop=$localDesktop}
        }
        if (!(Test-Path -LiteralPath $desktop)) {throw 'Terminez Docker Desktop puis relancez la commande.'}
        Write-Host "Terminez l'assistant Docker Desktop. Attente du moteur Linux..."
        Start-Process -FilePath $desktop
        for ($count=0; $count -lt 100; $count++) {
            if (Test-ClientEngine) {break}
            Start-Sleep -Seconds 3
        }
        if (!(Test-ClientEngine)) {throw 'Attendez le demarrage de Docker Desktop en mode Linux puis relancez.'}
    }
    $socket = & docker.exe context inspect --format '{{.Endpoints.docker.Host}}'
    if ($LASTEXITCODE -ne 0 -or $socket -notlike 'npipe:*') {throw 'Moteur Docker local requis.'}
    & docker.exe compose version
    if ($LASTEXITCODE -ne 0) {throw 'Compose indisponible. Mettez Docker Desktop a jour.'}
    & docker.exe buildx version
    if ($LASTEXITCODE -ne 0 -or !((& docker.exe compose build --help) -match '--builder')) {throw 'Mettez Docker Desktop a jour pour Buildx et Compose.'}
}
try {
    [Net.ServicePointManager]::SecurityProtocol = $oldTls -bor [Net.SecurityProtocolType]::Tls12
    Write-Host 'AI-Deep | 1 Tout installer   2 Choisir les applications   3 Commande seule'
    $roles = @()
    switch (Read-Host 'Choix') {
        '1' {$roles=@('knowledge','claude','apc','monitor')}
        '2' {foreach ($role in 'knowledge','claude','apc','monitor') {
            if ((Read-Host "Installer $role ? [oui/N]") -eq 'oui') {$roles+=$role}
        }}
        '3' {$roles=@('cli')}
    }
    if (!$roles.Count) {return}
    if ((Read-Host "Installer les outils manquants pour $($roles -join ', ') ? [oui/N]") -ne 'oui') {return}
    $python=Find-ClientPython
    if (!$python) {Install-ClientTool Python.Python.3.12; $python=Find-ClientPython}
    if (!$python) {throw 'Rouvrez PowerShell puis relancez la commande pour utiliser Python 3.12.'}
    if (!(Test-ClientPwsh)) {Install-ClientTool Microsoft.PowerShell}
    if (!(Test-ClientPwsh)) {throw 'PowerShell 7.4+ requis. Rouvrez le terminal.'}
    if ('monitor' -in $roles -or 'apc' -in $roles) {Initialize-ClientDocker}
    if ('claude' -in $roles) {
        if (!(Find-ClientTool git.exe)) {Install-ClientTool Git.Git}
        if (!(Find-ClientTool ollama.exe)) {Install-ClientTool Ollama.Ollama}
        if (!(Find-ClientTool claude.exe)) {Install-ClientTool Anthropic.ClaudeCode}
    }
    $source=@'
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
    if sys.platform != 'win32' or sys.version_info < (3, 10):
        sys.exit('Utilisez le lanceur Windows avec Python 3.10 ou plus recent.')
    if not shutil.which('pwsh'):
        sys.exit('Installez PowerShell 7.4+ puis rouvrez le terminal.')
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
'@
    & $python -I -B -c $source @roles
    if ($LASTEXITCODE -ne 0) {throw 'Installation interrompue. Consultez le message precedent.'}
} finally {
    $env:Path=$oldPath
    [Net.ServicePointManager]::SecurityProtocol=$oldTls
}
}
