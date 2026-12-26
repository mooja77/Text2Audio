# Build the Windows installer

Use an x64 MinGW GCC toolchain, NASM, Git Bash with GNU Make, CMake and Ninja.
Run the two build scripts in PowerShell with a scratch folder on a drive with
room for the compiler output. If GNU Make is outside Git Bash's PATH, use
`-MakeBin` with its directory. The audio script checks each upstream archive
against the pinned SHA-256 before building.

```powershell
.\windows\build-audio-tools.ps1 -WorkDir E:\build\audio -MakeBin E:\tools\make\usr\bin
.\windows\build.ps1 -WorkDir E:\build\setup -AudioToolsDir E:\build\audio -VCRedistDir $crt
```

Set `$crt` to Visual Studio's x64 directory under
`VC\Redist\MSVC\<version>\x64\Microsoft.VC143.CRT`. Setup takes the
unchanged Microsoft files from that directory and checks their signatures.

Keep `Audio-Sources` beside `Text2Audio-Setup.exe`. To rebuild without
downloading the audio source, place the two supplied archives in the
`source` subdirectory of the audio work folder before running the script.
The build configuration, licences, source archives, scripts and SHA-256
list are in `Audio-Sources`. The app uses Windows Media Foundation for
MP3 export and Windows imaging for PNG cover art.
