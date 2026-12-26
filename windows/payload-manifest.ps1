param([Parameter(Mandatory)][string]$Payload, [Parameter(Mandatory)][string]$Output)
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath($Payload).TrimEnd('\')
$items = Get-ChildItem -LiteralPath $root -Recurse -Force | Where-Object { $_.Extension -ne '.pyc' }
$directories = $items | Where-Object PSIsContainer | Sort-Object { $_.FullName.Length }
$files = $items | Where-Object { -not $_.PSIsContainer } | Sort-Object FullName

function Format-Path($Item) {
    $relative = $Item.FullName.Substring($root.Length + 1)
    if ($relative -match '["\r\n]') { throw "Invalid setup payload path: $relative" }
    return '$INSTDIR\' + $relative.Replace('$', '$$')
}

@(
    '!macro CheckPayloadDirectories'
    $directories | ForEach-Object { '  !insertmacro CheckDirectory "{0}"' -f (Format-Path $_) }
    '!macroend'
    '!macro CheckPayloadFiles'
    $files | ForEach-Object { '  !insertmacro CheckFileAbsent "{0}"' -f (Format-Path $_) }
    '!macroend'
    '!macro RemovePayload'
    $files | ForEach-Object { '  !insertmacro RemoveFile "{0}"' -f (Format-Path $_) }
    $directories | Sort-Object { $_.FullName.Length } -Descending | ForEach-Object { '  RMDir "{0}"' -f (Format-Path $_) }
    '!macroend'
) | Set-Content -LiteralPath $Output -Encoding utf8
