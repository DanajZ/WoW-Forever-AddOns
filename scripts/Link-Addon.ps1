<#
.SYNOPSIS
  Links addons from this repo into the WoW AddOns folder using directory junctions,
  so edits in the repo are live in-game after /reload.

.EXAMPLE
  .\scripts\Link-Addon.ps1                      # link every addon under addons/
  .\scripts\Link-Addon.ps1 -Name QuestMobMarker # link one addon
  .\scripts\Link-Addon.ps1 -Name QuestMobMarker -Unlink

.NOTES
  The deploy target comes from the WOW_ADDONS environment variable (the game's
  Interface\AddOns folder). -AddOnsPath overrides it for a single run. One-time setup:
    [Environment]::SetEnvironmentVariable('WOW_ADDONS', 'C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns', 'User')
  then open a new terminal (or restart VS Code) so it picks up the variable.

  Junctions need no admin rights. If a real (non-junction) folder already exists in
  AddOns, it is moved to "AddOns.backup\<Name>-<timestamp>" next to the AddOns folder,
  never deleted.
#>
[CmdletBinding()]
param(
    [string[]]$Name,
    [string]$AddOnsPath = $env:WOW_ADDONS,
    [switch]$Unlink
)

$ErrorActionPreference = 'Stop'
$repoAddons = Join-Path (Split-Path $PSScriptRoot -Parent) 'addons'

if (-not $AddOnsPath) {
    throw "Deploy location not set. Set the WOW_ADDONS environment variable to your game's Interface\AddOns folder (see Get-Help $PSCommandPath), or pass -AddOnsPath."
}
if (-not (Test-Path $AddOnsPath)) { throw "AddOns folder not found: $AddOnsPath (from WOW_ADDONS / -AddOnsPath)" }
if ((Split-Path $AddOnsPath -Leaf) -ne 'AddOns') { Write-Warning "$AddOnsPath does not end in 'AddOns' - is WOW_ADDONS pointing at the right folder?" }
if (-not $Name) { $Name = Get-ChildItem $repoAddons -Directory | ForEach-Object Name }

function Test-Junction($path) {
    $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    return $item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
}

foreach ($n in $Name) {
    $src = Join-Path $repoAddons $n
    $dst = Join-Path $AddOnsPath $n

    if ($Unlink) {
        if (Test-Junction $dst) {
            # Removing the junction itself; [IO.Directory]::Delete does not follow it into the repo.
            [IO.Directory]::Delete($dst)
            Write-Host "Unlinked $n"
        } else {
            Write-Warning "$n is not a junction in AddOns; left untouched."
        }
        continue
    }

    if (-not (Test-Path (Join-Path $src "$n.toc"))) { Write-Warning "Skipping $n - no $n.toc in $src"; continue }

    if (Test-Junction $dst) {
        Write-Host "$n already linked"
        continue
    }
    if (Test-Path $dst) {
        $backupRoot = Join-Path (Split-Path $AddOnsPath -Parent) 'AddOns.backup'
        New-Item -ItemType Directory -Force $backupRoot | Out-Null
        $backup = Join-Path $backupRoot ("{0}-{1:yyyyMMdd-HHmmss}" -f $n, (Get-Date))
        Move-Item -LiteralPath $dst -Destination $backup
        Write-Host "Backed up existing $n to $backup"
    }
    New-Item -ItemType Junction -Path $dst -Target $src | Out-Null
    Write-Host "Linked $dst -> $src"
}
