param(
    [Parameter(Mandatory)][string]$WorkDir,
    [Parameter(Mandatory)][string]$AudioToolsDir,
    [Parameter(Mandatory)][string]$VCRedistDir
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$work = [IO.Path]::GetFullPath($WorkDir)
$assets = Join-Path $work 'assets'
$stage = Join-Path $work ([Guid]::NewGuid().ToString('N'))
$env:TMP = Join-Path $work 'tmp'
$env:TEMP = $env:TMP
$env:PIP_CACHE_DIR = Join-Path $work 'pip-cache'
$env:npm_config_cache = Join-Path $work 'npm-cache'
$env:PIP_CONFIG_FILE = 'NUL'
$env:PIP_DISABLE_PIP_VERSION_CHECK = '1'
$env:PYTHONDONTWRITEBYTECODE = '1'
$output = Join-Path $work 'Text2Audio-Setup.exe'
New-Item -ItemType Directory -Force $assets, $stage, $env:TMP | Out-Null

function Get-VerifiedFile($Name, $Url, $Sha256) {
    $file = Join-Path $assets $Name
    if (-not (Test-Path -LiteralPath $file)) {
        curl.exe --fail --location --silent --show-error --retry 3 --output "$file.part" $Url
        if ($LASTEXITCODE) { throw "Could not download $Name" }
        if ((Get-FileHash -LiteralPath "$file.part").Hash -ne $Sha256) { throw "Wrong checksum for $Name" }
        Move-Item -LiteralPath "$file.part" -Destination $file
    }
    if ((Get-FileHash -LiteralPath $file).Hash -ne $Sha256) { throw "Wrong checksum for $Name" }
    return $file
}

$nsis = Get-VerifiedFile 'nsis-3.13.zip' `
    'https://downloads.sourceforge.net/project/nsis/NSIS%203/3.13/nsis-3.13.zip' `
    'ba63dffc4410ee89193e1cb5a41989991bd77c61068da17e3156d136b7b0b3d8'
$python = Get-VerifiedFile 'python-3.13.17-embed-amd64.zip' `
    'https://www.python.org/ftp/python/3.13.17/python-3.13.17-embed-amd64.zip' `
    '9e35319bffedab8b36ad44d8f377cb4f1733bcec257a0b6d04d94f01486ddb38'
$pip = Get-VerifiedFile 'pip-26.0.1-py3-none-any.whl' `
    'https://files.pythonhosted.org/packages/de/f0/c81e05b613866b76d2d1066490adf1a3dbc4ee9d9c839961c3fc8a6997af/pip-26.0.1-py3-none-any.whl' `
    'bdb1b08f4274833d62c1aa29e20907365a2ceb950410df15fc9521bad440122b'
$payload = Join-Path $stage 'payload'
$pythonDir = Join-Path $payload 'python'
$audioDir = Join-Path $payload 'audio'
$appDir = Join-Path $payload 'app'
New-Item -ItemType Directory -Force $pythonDir, $audioDir, $appDir | Out-Null
Expand-Archive -LiteralPath $nsis -DestinationPath $stage
Expand-Archive -LiteralPath $python -DestinationPath $pythonDir
Copy-Item -LiteralPath $pip -Destination $pythonDir
Set-Content (Join-Path $pythonDir 'python313._pth') -Encoding ascii -Value @(
    'python313.zip', '.', '..\app', 'pip-26.0.1-py3-none-any.whl', 'Lib\site-packages', 'import site'
)

# Use the app-local x64 CRT files from Visual Studio's designated REDIST tree.
$crtDir = Get-Item -LiteralPath $VCRedistDir
if ($crtDir.FullName -notmatch '\\VC\\Redist\\MSVC\\[^\\]+\\x64\\Microsoft\.VC143\.CRT$') {
    throw 'Select the x64 Microsoft.VC143.CRT directory in the Visual Studio REDIST tree'
}
$crtFiles = @('concrt140.dll', 'msvcp140.dll', 'msvcp140_1.dll', 'msvcp140_2.dll',
    'msvcp140_atomic_wait.dll', 'msvcp140_codecvt_ids.dll', 'vcruntime140.dll',
    'vcruntime140_1.dll', 'vcruntime140_threads.dll')
foreach ($crt in $crtFiles) {
    $target = Join-Path $pythonDir $crt
    Copy-Item -LiteralPath (Join-Path $crtDir.FullName $crt) -Destination $target -Force
    if ((Get-FileHash -LiteralPath $target).Hash -ne (Get-FileHash -LiteralPath (Join-Path $crtDir.FullName $crt)).Hash) {
        throw "Copied CRT file does not match the REDIST directory: $crt"
    }
    $signature = Get-AuthenticodeSignature -LiteralPath $target
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)') {
        throw "Unverified Microsoft CRT file: $crt"
    }
}

$nativeAudio = (Get-Item -LiteralPath $AudioToolsDir).FullName
$checksums = @{}
Get-Content -LiteralPath (Join-Path $nativeAudio 'SHA256SUMS.txt') | ForEach-Object {
    if ($_ -notmatch '^([a-f0-9]{64})  ([^/\\]+)$') { throw 'Invalid audio build checksum entry' }
    $checksums.Add($Matches[2], $Matches[1])
}
function Copy-AudioBuildFile($Subdirectory, $Name, $Destination) {
    $source = Join-Path (Join-Path $nativeAudio $Subdirectory) $Name
    if ((Get-FileHash -LiteralPath $source).Hash -ne $checksums[$Name]) {
        throw "Audio build checksum mismatch: $Name"
    }
    Copy-Item -LiteralPath $source -Destination $Destination -Force
}

foreach ($file in 'ffmpeg.exe', 'ffprobe.exe') {
    Copy-AudioBuildFile 'bin' $file $audioDir
}
Copy-AudioBuildFile 'licenses' 'FFmpeg-LGPL-2.1.txt' (Join-Path $audioDir 'LICENSE')
Copy-AudioBuildFile 'licenses' 'libsndfile-LGPL-2.1.txt' $audioDir
Copy-Item -LiteralPath (Join-Path $nativeAudio 'BUILD-CONFIG.txt') -Destination $audioDir
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'notices') -Destination $appDir -Recurse

foreach ($name in 'server.py', 'LICENSE', 'THIRD_PARTY_LICENSES.md', 'backend', 'pipeline', 'web', 'samples', 'scripts', 'docs') {
    Copy-Item -LiteralPath (Join-Path $repo $name) -Destination $appDir -Recurse
}
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'windows_app.py') -Destination $appDir

$exe = Join-Path $pythonDir 'python.exe'
$appVersion = & $exe -B -c 'from pathlib import Path; import sys, tomllib; print(tomllib.loads(Path(sys.argv[1]).read_text(encoding=''utf-8''))[''project''][''version''])' (Join-Path $repo 'pyproject.toml')
if ($LASTEXITCODE -or $appVersion -notmatch '^\d+\.\d+\.\d+$') {
    throw 'Could not read the Text2Audio release version from pyproject.toml'
}
& $exe -m pip --isolated --cache-dir $env:PIP_CACHE_DIR install --index-url https://pypi.org/simple `
    --require-hashes -r (Join-Path $PSScriptRoot 'build-requirements.lock')
if ($LASTEXITCODE) { throw 'Python build dependencies could not be installed' }
& $exe -m pip --isolated --cache-dir $env:PIP_CACHE_DIR install --index-url https://pypi.org/simple `
    --no-warn-script-location --no-compile --no-build-isolation --require-hashes `
    --report (Join-Path $work 'windows-dependencies.json') -r (Join-Path $PSScriptRoot 'requirements.lock')
if ($LASTEXITCODE) { throw 'Python dependency installation failed' }

$soundFileDll = Join-Path $pythonDir 'Lib\site-packages\_soundfile_data\libsndfile_x64.dll'
if (-not (Test-Path -LiteralPath $soundFileDll -PathType Leaf)) {
    throw 'The Windows SoundFile wheel no longer uses the expected DLL path'
}
Copy-AudioBuildFile 'bin' 'libsndfile_x64.dll' $soundFileDll

$audioSources = Join-Path $work 'Audio-Sources'
New-Item -ItemType Directory -Force $audioSources | Out-Null
foreach ($file in 'ffmpeg-9.0.3.tar.xz', 'libsndfile-1.2.2.tar.xz') {
    Copy-AudioBuildFile 'source' $file $audioSources
}
foreach ($file in 'FFmpeg-LGPL-2.1.txt', 'libsndfile-LGPL-2.1.txt') {
    Copy-AudioBuildFile 'licenses' $file $audioSources
}
Copy-Item -LiteralPath (Join-Path $nativeAudio 'BUILD-CONFIG.txt'), (Join-Path $nativeAudio 'SHA256SUMS.txt'), (Join-Path $nativeAudio 'PE-IMPORTS.txt') -Destination $audioSources
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'build-audio-tools.ps1'), (Join-Path $PSScriptRoot 'ffmpeg-profile.sh') -Destination $audioSources

$cacheTag, $cacheMagic = & $exe -B -c 'import sys, importlib.util; print(sys.implementation.cache_tag); print(importlib.util.MAGIC_NUMBER.hex())'
if ($LASTEXITCODE) { throw 'Could not identify the bundled Python bytecode format' }
$manifest = Join-Path $stage 'payload-files.nsh'
& (Join-Path $PSScriptRoot 'payload-manifest.ps1') -Payload $payload -Output $manifest -CacheTag $cacheTag -CacheMagic $cacheMagic
$compiler = Join-Path $stage 'nsis-3.13\Bin\makensis.exe'
& $compiler '/V2' "/DPAYLOAD=$payload" "/DMANIFEST=$manifest" "/DOUTPUT=$output" "/DAPP_VERSION=$appVersion" (Join-Path $PSScriptRoot 'setup.nsi')
if ($LASTEXITCODE -or -not (Test-Path -LiteralPath $output)) { throw 'Setup build failed' }
Get-Item -LiteralPath $output | Select-Object FullName, Length
Get-FileHash -LiteralPath $output
