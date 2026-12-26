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
$vcRedist = Get-VerifiedFile 'VC_redist.x64-14.52.37029.0.exe' `
    'https://download.visualstudio.microsoft.com/download/pr/78d061c5-9ef3-42ab-98ed-3309d1095dc4/9C02C9ED120F671B900E6B9471D890E3B2414117A7E53F4AE2E855466FA2B7C9/VC_redist.x64.exe' `
    '9c02c9ed120f671b900e6b9471d890e3b2414117a7e53f4ae2e855466fa2b7c9'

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

# The offsets correspond to the attached cabinet in the exact, hash-checked Microsoft EXE above.
# Extract its x64 CRT cabinet without running the redistributable or changing Windows.
$vcDir = Join-Path $stage 'vc'
New-Item -ItemType Directory -Force $vcDir | Out-Null
$cab = Join-Path $vcDir 'payload.cab'
$bytes = [IO.File]::ReadAllBytes($vcRedist)
$payloadOffset = 629952
$payloadSize = 18223522
if ([Text.Encoding]::ASCII.GetString($bytes, $payloadOffset, 4) -ne 'MSCF' -or
    [BitConverter]::ToUInt32($bytes, $payloadOffset + 8) -ne $payloadSize) { throw 'Unexpected Visual C++ cabinet layout' }
$stream = [IO.File]::Create($cab)
try { $stream.Write($bytes, $payloadOffset, $payloadSize) }
finally { $stream.Dispose() }
$expand = Join-Path $env:SystemRoot 'System32\expand.exe'
& $expand '-F:a4' $cab $vcDir
if ($LASTEXITCODE) { throw 'Could not extract the x64 CRT cabinet' }
& $expand '-F:*.dll_amd64' (Join-Path $vcDir 'a4') $vcDir
if ($LASTEXITCODE) { throw 'Could not extract the app-local CRT libraries' }
$crtFiles = @('concrt140.dll', 'msvcp140.dll', 'msvcp140_1.dll', 'msvcp140_2.dll',
    'msvcp140_atomic_wait.dll', 'msvcp140_codecvt_ids.dll', 'vcruntime140.dll',
    'vcruntime140_1.dll', 'vcruntime140_threads.dll')
foreach ($crt in $crtFiles) {
    $target = Join-Path $pythonDir $crt
    Copy-Item -LiteralPath (Join-Path $vcDir "${crt}_amd64") -Destination $target -Force
    $signature = Get-AuthenticodeSignature -LiteralPath $target
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)') {
        throw "Unverified Microsoft CRT file: $crt"
    }
}

$ffmpegDir = Join-Path $stage 'ffmpeg-9.0.2-essentials_build'
foreach ($file in 'bin\ffmpeg.exe', 'bin\ffprobe.exe', 'LICENSE', 'README.txt') {
    Copy-Item -LiteralPath (Join-Path $ffmpegDir $file) -Destination $audioDir
}
$ffmpegConfig = & (Join-Path $audioDir 'ffmpeg.exe') -buildconf 2>&1
if ($LASTEXITCODE) { throw 'Could not record the FFmpeg binary configuration' }
$ffmpegConfig | Out-File -LiteralPath (Join-Path $audioDir 'BUILD-CONFIG.txt') -Encoding utf8
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'notices') -Destination $appDir -Recurse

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

$manifest = Join-Path $stage 'payload-files.nsh'
& (Join-Path $PSScriptRoot 'payload-manifest.ps1') -Payload $payload -Output $manifest
$compiler = Join-Path $stage 'nsis-3.13\Bin\makensis.exe'
& $compiler '/V2' "/DPAYLOAD=$payload" "/DMANIFEST=$manifest" "/DOUTPUT=$output" (Join-Path $PSScriptRoot 'setup.nsi')
if ($LASTEXITCODE -or -not (Test-Path -LiteralPath $output)) { throw 'Setup build failed' }
Get-Item -LiteralPath $output | Select-Object FullName, Length
Get-FileHash -LiteralPath $output
