param(
    [Parameter(Mandatory)][string]$WorkDir,
    [ValidateRange(1,8)][int]$Jobs = 2,
    [string]$Bash = 'C:\Program Files\Git\bin\bash.exe',
    [string]$MakeBin
)

$ErrorActionPreference = 'Stop'
$work = [IO.Path]::GetFullPath($WorkDir)
$sources = Join-Path $work 'source'
$licenses = Join-Path $work 'licenses'
$output = Join-Path $work 'bin'
$env:TMP = Join-Path $work 'tmp'
$env:TEMP = $env:TMP
New-Item -ItemType Directory -Force $sources, $licenses, $output, $env:TMP | Out-Null
if ($MakeBin) {
    $env:PATH = "$([IO.Path]::GetFullPath($MakeBin));$env:PATH"
}

$archives = @(
    @{
        Name = 'ffmpeg-9.0.3.tar.xz'
        Url = 'https://ffmpeg.org/releases/ffmpeg-9.0.3.tar.xz'
        Sha256 = 'ca9648b3add91f598ae8fecdddc18d8e58adc210efff22fd14a3ed39664aa7da'
    },
    @{
        Name = 'libsndfile-1.2.2.tar.xz'
        Url = 'https://github.com/libsndfile/libsndfile/releases/download/1.2.2/libsndfile-1.2.2.tar.xz'
        Sha256 = '3799ca9924d3125038880367bf1468e53a1b7e3686a934f098b7e1d286cdb80e'
    }
)
$tar = Join-Path $env:SystemRoot 'System32\tar.exe'
foreach ($archive in $archives) {
    $file = Join-Path $sources $archive.Name
    if (-not (Test-Path -LiteralPath $file)) {
        curl.exe --fail --location --silent --show-error --retry 3 --output "$file.part" $archive.Url
        if ($LASTEXITCODE) { throw "Could not download $($archive.Name)" }
        if ((Get-FileHash -LiteralPath "$file.part").Hash -ne $archive.Sha256) {
            throw "Wrong checksum for $($archive.Name)"
        }
        Move-Item -LiteralPath "$file.part" -Destination $file
    }
    if ((Get-FileHash -LiteralPath $file).Hash -ne $archive.Sha256) {
        throw "Wrong checksum for $($archive.Name)"
    }
    & $tar -xf $file -C $work
    if ($LASTEXITCODE) { throw "Could not unpack $($archive.Name)" }
}

$ffmpeg = Join-Path $work 'ffmpeg-9.0.3'
$ffmpegBuild = Join-Path $work 'ffmpeg-build'
New-Item -ItemType Directory -Force $ffmpegBuild | Out-Null
$ffmpegProfile = Join-Path $PSScriptRoot 'ffmpeg-profile.sh'
Push-Location $ffmpegBuild
try {
    & $Bash $ffmpegProfile $ffmpeg $Jobs
    if ($LASTEXITCODE) { throw 'FFmpeg build failed' }
} finally {
    Pop-Location
}
foreach ($exe in 'ffmpeg.exe', 'ffprobe.exe') {
    Copy-Item -LiteralPath (Join-Path $ffmpegBuild $exe) -Destination $output
}
Copy-Item -LiteralPath (Join-Path $ffmpeg 'COPYING.LGPLv2.1') -Destination (Join-Path $licenses 'FFmpeg-LGPL-2.1.txt')

$sndfile = Join-Path $work 'libsndfile-1.2.2'
$sndfileBuild = Join-Path $work 'libsndfile-build'
$cmakeFlags = @(
    '-G', 'Ninja', '-DCMAKE_C_COMPILER=gcc', '-DCMAKE_CXX_COMPILER=g++',
    '-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_SHARED_LINKER_FLAGS=-static-libgcc',
    '-DCMAKE_POLICY_VERSION_MINIMUM=3.5',
    '-DBUILD_SHARED_LIBS=ON', '-DENABLE_EXTERNAL_LIBS=OFF', '-DENABLE_MPEG=OFF',
    '-DBUILD_PROGRAMS=OFF', '-DBUILD_EXAMPLES=OFF', '-DBUILD_TESTING=OFF', '-DINSTALL_MANPAGES=OFF'
)
cmake -S $sndfile -B $sndfileBuild @cmakeFlags
if ($LASTEXITCODE) { throw 'libsndfile configure failed' }
cmake --build $sndfileBuild --parallel $Jobs
if ($LASTEXITCODE) { throw 'libsndfile build failed' }
$dll = @(Get-ChildItem -LiteralPath $sndfileBuild -Filter '*sndfile*.dll' -File)
if ($dll.Count -ne 1) { throw 'Expected one shared libsndfile build' }
Copy-Item -LiteralPath $dll[0].FullName -Destination (Join-Path $output 'libsndfile_x64.dll')
Copy-Item -LiteralPath (Join-Path $sndfile 'COPYING') -Destination (Join-Path $licenses 'libsndfile-LGPL-2.1.txt')

$imports = foreach ($binary in Get-ChildItem -LiteralPath $output -File) {
    $metadata = objdump -p $binary.FullName
    if ($LASTEXITCODE) { throw "Could not read Windows imports: $($binary.Name)" }
    $libraries = $metadata | Select-String 'DLL Name:' | ForEach-Object { ($_.Line -split 'DLL Name: ')[-1] }
    $outsideLibraries = $libraries | Where-Object {
        $_ -notmatch '^(api-ms-win-.+|advapi32|bcrypt|kernel32|msvcrt|ole32|shell32|ucrtbase|user32|winmm)\.dll$'
    }
    if ($outsideLibraries) { throw "Unexpected runtime imports in $($binary.Name): $outsideLibraries" }
    $libraries | ForEach-Object { "$($binary.Name)  $_" }
}
$imports | Set-Content -LiteralPath (Join-Path $work 'PE-IMPORTS.txt') -Encoding ascii

$config = & (Join-Path $output 'ffmpeg.exe') -buildconf 2>&1
if ($LASTEXITCODE) { throw 'Could not record the FFmpeg binary configuration' }
$config | Set-Content -LiteralPath (Join-Path $work 'BUILD-CONFIG.txt') -Encoding utf8
$sourcePaths = $archives | ForEach-Object { Join-Path $sources $_.Name }
$releasePaths = @($sourcePaths) + @((Get-ChildItem -LiteralPath $licenses, $output -File).FullName)
$releasePaths | ForEach-Object {
    $hash = (Get-FileHash -LiteralPath $_).Hash.ToLowerInvariant()
    "$hash  $([IO.Path]::GetFileName($_))"
} | Set-Content -LiteralPath (Join-Path $work 'SHA256SUMS.txt') -Encoding ascii
