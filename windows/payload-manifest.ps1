param(
    [Parameter(Mandatory)][string]$Payload,
    [Parameter(Mandatory)][string]$Output,
    [Parameter(Mandatory)][ValidatePattern('^cpython-\d+$')][string]$CacheTag,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{8}$')][string]$CacheMagic
)
$ErrorActionPreference = 'Stop'
$separator = [IO.Path]::DirectorySeparatorChar
$root = [IO.Path]::GetFullPath($Payload).TrimEnd($separator)
$items = Get-ChildItem -LiteralPath $root -Recurse -Force | Where-Object { $_.Extension -ne '.pyc' }
$directories = $items | Where-Object PSIsContainer | Sort-Object { $_.FullName.Length }
$files = $items | Where-Object { -not $_.PSIsContainer } | Sort-Object FullName

function Format-Path($Item) {
    $relative = $Item.FullName.Substring($root.Length + 1).Replace($separator, [char]'\')
    if ($relative -match '["\r\n]') { throw "Invalid setup payload path: $relative" }
    return '$INSTDIR\' + $relative.Replace('$', '$$')
}

@(
    for ($index = 0; $index -lt 4; $index++) {
        '!define PYTHON_MAGIC_{0} 0x{1}' -f $index, $CacheMagic.Substring(2 * $index, 2)
    }
    '!macro CheckPayloadDirectories'
    $directories | ForEach-Object { '  !insertmacro CheckDirectory "{0}"' -f (Format-Path $_) }
    '!macroend'
    '!macro CheckPayloadFiles'
    $files | ForEach-Object { '  !insertmacro CheckFileAbsent "{0}"' -f (Format-Path $_) }
    '!macroend'
    '!macro RemoveBytecode'
    $files | Where-Object { $_.Extension -eq '.py' -and (Format-Path $_) -match '^\$INSTDIR\\(app|python)\\' } |
        Group-Object DirectoryName | ForEach-Object {
            $cache = (Format-Path $_.Group[0].Directory) + '\__pycache__'
            '  !insertmacro BeginBytecodeDirectory "{0}"' -f $cache
            foreach ($source in $_.Group) {
                $name = $source.BaseName.Replace('$', '$$')
                foreach ($optimization in '', '.opt-1', '.opt-2') {
                    '    !insertmacro RemoveBytecodeFile "{0}\{1}.{2}{3}.pyc"' -f $cache, $name, $CacheTag, $optimization
                }
            }
            '  !insertmacro EndBytecodeDirectory "{0}"' -f $cache
        }
    '!macroend'
    '!macro RemovePayload'
    $files | ForEach-Object { '  !insertmacro RemoveFile "{0}"' -f (Format-Path $_) }
    $directories | Sort-Object { $_.FullName.Length } -Descending | ForEach-Object { '  RMDir "{0}"' -f (Format-Path $_) }
    '!macroend'
) | Set-Content -LiteralPath $Output -Encoding utf8
