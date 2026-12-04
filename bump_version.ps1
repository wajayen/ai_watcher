[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'
$p = Join-Path $PSScriptRoot 'pubspec.yaml'
$t = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8)
$m = [regex]::Match($t, '(?m)^version:[ \t]*(\d+)\.(\d+)\.(\d+)(?:\+\d+)?[ \t]*(?=\r?\n|\z)')
if (-not $m.Success) {
    Write-Output 'BUMP_FAIL no version match'
    exit 1
}
$major = $m.Groups[1].Value
$minor = $m.Groups[2].Value
$patch = [long]$m.Groups[3].Value
if ($patch -ge 9999) {
    Write-Output 'BUMP_FAIL patch version limit reached'
    exit 1
}
$patch++
$old = $m.Value
$new = "version: $major.$minor.$patch"
$t = $t.Substring(0, $m.Index) + $new + $t.Substring($m.Index + $m.Length)
$enc = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($p, $t, $enc)
Write-Output "BUMP_OK $old -> $new"
