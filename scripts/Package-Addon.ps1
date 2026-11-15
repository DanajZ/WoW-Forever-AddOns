<#
.SYNOPSIS
  Builds an installable zip for one addon into dist/, for sharing or installing by hand.
  For your own machine, use Deploy-Addon.ps1 instead (copies straight into AddOns).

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
. (Join-Path $PSScriptRoot 'AddonBuild.ps1')

$root = Split-Path $PSScriptRoot -Parent
$src = Join-Path $root "addons\$Name"
if (-not (Test-Path (Join-Path $src "$Name.toc"))) { throw "No addon at $src" }
if (-not $Version) { $Version = Get-AddonVersion -Root $root -Name $Name }

$dist = Join-Path $root 'dist'
$stageRoot = Join-Path $dist '.stage'
$stage = Join-Path $stageRoot $Name
if (Test-Path $stageRoot) { Remove-Item -Recurse -Force $stageRoot }
Copy-AddonFiles -Source $src -Destination $stage -Version $Version

$zip = Join-Path $dist "$Name-$Version.zip"
if (Test-Path $zip) { Remove-Item $zip }
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
# Write entries by hand: PS 5.1's CreateFromDirectory uses '\' separators, which break on non-Windows unzip.
$archive = [IO.Compression.ZipFile]::Open($zip, [IO.Compression.ZipArchiveMode]::Create)
try {
    Get-ChildItem $stage -Recurse -File | ForEach-Object {
        $entry = $_.FullName.Substring($stageRoot.Length + 1) -replace '\\', '/'
        [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $_.FullName, $entry, [IO.Compression.CompressionLevel]::Optimal) | Out-Null
    }
} finally {
    $archive.Dispose()
}
Remove-Item -Recurse -Force $stageRoot

Write-Host "Built $zip"
