<#
.SYNOPSIS
  Builds an installable zip for one addon into dist/, for sharing or installing by hand.
  For your own machine, use Link-Addon.ps1 instead (live from the repo, no zip needed).

.EXAMPLE
  .\scripts\Package-Addon.ps1 -Name QuestMobMarker
  .\scripts\Package-Addon.ps1 -Name QuestMobMarker -Version v1.1.0

.NOTES
  - Zip layout is <Name>/<files>, which is what WoW expects when extracted into AddOns.
  - Replaces @project-version@ in .toc/.lua/.xml files.
  - Version defaults to the latest "<Name>/v*" git tag (plus "-dirty"/commit suffix when
    not exactly on it), or "dev-<shorthash>" if the addon has never been tagged.
  - Skips dotfiles and CHANGELOG.md / README.md.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Name,
    [string]$Version
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$src = Join-Path $root "addons\$Name"
if (-not (Test-Path (Join-Path $src "$Name.toc"))) { throw "No addon at $src" }

if (-not $Version) {
    # PS 5.1 turns native stderr into errors under 'Stop'; relax it for this git probe.
    $ErrorActionPreference = 'Continue'
    $desc = git -C $root describe --tags --match "$Name/v*" --dirty 2>$null
    $ErrorActionPreference = 'Stop'
    if ($LASTEXITCODE -eq 0 -and $desc) {
        $Version = $desc -replace "^$([regex]::Escape($Name))/", ''
    } else {
        $Version = 'dev-' + (git -C $root rev-parse --short HEAD)
    }
}

$ignore = @('CHANGELOG.md', 'README.md')

$dist = Join-Path $root 'dist'
$stage = Join-Path $dist ".stage\$Name"
if (Test-Path (Join-Path $dist '.stage')) { Remove-Item -Recurse -Force (Join-Path $dist '.stage') }
New-Item -ItemType Directory -Force $stage | Out-Null

Get-ChildItem $src -Recurse -File | ForEach-Object {
    $rel = $_.FullName.Substring($src.Length + 1)
    $relUnix = $rel -replace '\\', '/'
    if ($relUnix -split '/' | Where-Object { $_ -like '.*' }) { return }
    foreach ($pat in $ignore) { if ($relUnix -like $pat -or $relUnix -like "$pat/*") { return } }

    $out = Join-Path $stage $rel
    New-Item -ItemType Directory -Force (Split-Path $out -Parent) | Out-Null
    if ($_.Extension -in '.toc', '.lua', '.xml') {
        $text = [IO.File]::ReadAllText($_.FullName)
        [IO.File]::WriteAllText($out, $text.Replace('@project-version@', $Version), (New-Object Text.UTF8Encoding $false))
    } else {
        Copy-Item -LiteralPath $_.FullName -Destination $out
    }
}

$zip = Join-Path $dist "$Name-$Version.zip"
if (Test-Path $zip) { Remove-Item $zip }
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
# Write entries by hand: PS 5.1's CreateFromDirectory uses '\' separators, which break on non-Windows unzip.
$archive = [IO.Compression.ZipFile]::Open($zip, [IO.Compression.ZipArchiveMode]::Create)
try {
    $stageParent = Split-Path $stage -Parent
    Get-ChildItem $stage -Recurse -File | ForEach-Object {
        $entry = $_.FullName.Substring($stageParent.Length + 1) -replace '\\', '/'
        [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $_.FullName, $entry, [IO.Compression.CompressionLevel]::Optimal) | Out-Null
    }
} finally {
    $archive.Dispose()
}
Remove-Item -Recurse -Force (Join-Path $dist '.stage')

Write-Host "Built $zip"
