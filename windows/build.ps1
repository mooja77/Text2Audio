param([Parameter(Mandatory)][string]$WorkDir)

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
$ffmpeg = Get-VerifiedFile 'ffmpeg-9.0.2-essentials_build.zip' `
    'https://github.com/GyanD/codexffmpeg/releases/download/9.0.2/ffmpeg-9.0.2-essentials_build.zip' `
    '60f467265b1e312373dbcd92200c2618a74850f98d3d078e94296bb3fa2047ba'

$payload = Join-Path $stage 'payload'
$pythonDir = Join-Path $payload 'python'
$audioDir = Join-Path $payload 'audio'
$appDir = Join-Path $payload 'app'
New-Item -ItemType Directory -Force $pythonDir, $audioDir, $appDir | Out-Null
Expand-Archive -LiteralPath $nsis -DestinationPath $stage
Expand-Archive -LiteralPath $python -DestinationPath $pythonDir
Expand-Archive -LiteralPath $ffmpeg -DestinationPath $stage
Copy-Item -LiteralPath $pip -Destination $pythonDir
Set-Content (Join-Path $pythonDir 'python313._pth') -Encoding ascii -Value @(
    'python313.zip', '.', '..\app', 'pip-26.0.1-py3-none-any.whl', 'Lib\site-packages', 'import site'
)

$ffmpegDir = Join-Path $stage 'ffmpeg-9.0.2-essentials_build'
foreach ($file in 'bin\ffmpeg.exe', 'bin\ffprobe.exe', 'LICENSE', 'README.txt') {
    Copy-Item -LiteralPath (Join-Path $ffmpegDir $file) -Destination $audioDir
}
Set-Content (Join-Path $audioDir 'SOURCE.txt') @(
    'FFmpeg build and source: https://github.com/GyanD/codexffmpeg/releases/tag/9.0.2'
    'FFmpeg source tag: https://git.ffmpeg.org/gitweb/ffmpeg.git/tag/n9.0.2'
)

foreach ($name in 'server.py', 'LICENSE', 'THIRD_PARTY_LICENSES.md', 'backend', 'pipeline', 'web', 'samples', 'scripts', 'docs') {
    Copy-Item -LiteralPath (Join-Path $repo $name) -Destination $appDir -Recurse
}
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'windows_app.py') -Destination $appDir

$exe = Join-Path $pythonDir 'python.exe'
& $exe -m pip --isolated --cache-dir $env:PIP_CACHE_DIR install --index-url https://pypi.org/simple `
    --require-hashes -r (Join-Path $PSScriptRoot 'build-requirements.lock')
if ($LASTEXITCODE) { throw 'Python build dependencies could not be installed' }
& $exe -m pip --isolated --cache-dir $env:PIP_CACHE_DIR install --index-url https://pypi.org/simple `
    --no-warn-script-location --no-compile --no-build-isolation --require-hashes `
    --report (Join-Path $work 'windows-dependencies.json') -r (Join-Path $PSScriptRoot 'requirements.lock')
if ($LASTEXITCODE) { throw 'Python dependency installation failed' }

$compiler = Join-Path $stage 'nsis-3.13\Bin\makensis.exe'
& $compiler '/V2' "/DPAYLOAD=$payload" "/DOUTPUT=$output" (Join-Path $PSScriptRoot 'setup.nsi')
if ($LASTEXITCODE -or -not (Test-Path -LiteralPath $output)) { throw 'Setup build failed' }
Get-Item -LiteralPath $output | Select-Object FullName, Length
Get-FileHash -LiteralPath $output
