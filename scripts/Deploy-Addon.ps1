<#
.SYNOPSIS
  Copies addons from this repo into the WoW AddOns folder. The deployed copy is a
  snapshot: switching git branches afterwards does not change what the game loads.
  Re-run after editing code, then /reload in-game.

.EXAMPLE
  .\scripts\Deploy-Addon.ps1                       # deploy every addon under addons/
  .\scripts\Deploy-Addon.ps1 -Name QuestMobMarker  # deploy one addon
  .\scripts\Deploy-Addon.ps1 -Name QuestMobMarker -Remove
  .\scripts\Deploy-Addon.ps1 -Status               # show what is deployed, from which branch/commit

.NOTES
  The deploy target comes from the WOW_ADDONS environment variable (the game's
  Interface\AddOns folder). -AddOnsPath overrides it for a single run. One-time setup:
    [Environment]::SetEnvironmentVariable('WOW_ADDONS', 'C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns', 'User')
  then open a new terminal (or restart VS Code) so it picks up the variable.

  Each deployed folder gets a ".deploy-info" file (branch, commit, version, time).
  Only folders carrying that file, or old junctions from the former Link-Addon.ps1, are
  replaced. Any other existing folder with the same name is moved to
  "AddOns.backup\<Name>-<timestamp>" next to the AddOns folder, never deleted.
  @project-version@ is replaced the same way Package-Addon.ps1 does it.
#>
[CmdletBinding(DefaultParameterSetName = 'Deploy')]
param(
    [string[]]$Name,
    [string]$AddOnsPath = $env:WOW_ADDONS,
    [Parameter(ParameterSetName = 'Remove')][switch]$Remove,
    [Parameter(ParameterSetName = 'Status')][switch]$Status
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'AddonBuild.ps1')

$root = Split-Path $PSScriptRoot -Parent
$repoAddons = Join-Path $root 'addons'
$markerName = '.deploy-info'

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

function Test-OwnedDeploy($path) {
    return (Test-Path -LiteralPath (Join-Path $path $markerName))
}

function Remove-Deployed($path) {
    if (Test-Junction $path) {
        # Removes the junction itself; [IO.Directory]::Delete does not follow it into the repo.
        [IO.Directory]::Delete($path)
    } else {
        Remove-Item -LiteralPath $path -Recurse -Force
    }
}

function Backup-Folder($n, $path) {
    $backupRoot = Join-Path (Split-Path $AddOnsPath -Parent) 'AddOns.backup'
    New-Item -ItemType Directory -Force $backupRoot | Out-Null
    $backup = Join-Path $backupRoot ("{0}-{1:yyyyMMdd-HHmmss}" -f $n, (Get-Date))
    Move-Item -LiteralPath $path -Destination $backup
    Write-Host "Backed up existing $n to $backup"
}

# git context, recorded in each deployed folder
$ErrorActionPreference = 'Continue'
$branch = git -C $root rev-parse --abbrev-ref HEAD 2>$null
$commit = git -C $root rev-parse --short HEAD 2>$null
$ErrorActionPreference = 'Stop'

foreach ($n in $Name) {
    $src = Join-Path $repoAddons $n
    $dst = Join-Path $AddOnsPath $n

    if ($Status) {
        if (Test-Junction $dst) { Write-Host ("{0,-20} junction (live from repo; re-deploy to snapshot)" -f $n) }
        elseif (Test-OwnedDeploy $dst) {
            $info = (Get-Content -LiteralPath (Join-Path $dst $markerName)) -join '  '
            Write-Host ("{0,-20} {1}" -f $n, $info)
        }
        elseif (Test-Path $dst) { Write-Host ("{0,-20} present, not deployed by this repo" -f $n) }
        else { Write-Host ("{0,-20} not deployed" -f $n) }
        continue
    }

    if ($Remove) {
        if ((Test-Junction $dst) -or (Test-OwnedDeploy $dst)) {
            Remove-Deployed $dst
            Write-Host "Removed $n"
        } elseif (Test-Path $dst) {
            Write-Warning "$n in AddOns was not deployed by this repo; left untouched."
        } else {
            Write-Host "$n is not deployed"
        }
        continue
    }

    if (-not (Test-Path (Join-Path $src "$n.toc"))) { Write-Warning "Skipping $n - no $n.toc in $src"; continue }

    $version = Get-AddonVersion -Root $root -Name $n

    # Build into a sibling temp folder first so a failed copy never leaves a half-deployed addon.
    $tmp = Join-Path $AddOnsPath ".$n.deploying"
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    try {
        Copy-AddonFiles -Source $src -Destination $tmp -Version $version
        @(
            "version=$version"
            "branch=$branch"
            "commit=$commit"
            ("deployed={0:yyyy-MM-dd HH:mm:ss}" -f (Get-Date))
        ) | Set-Content -LiteralPath (Join-Path $tmp $markerName) -Encoding ASCII

        if ((Test-Junction $dst) -or (Test-OwnedDeploy $dst)) {
            Remove-Deployed $dst
        } elseif (Test-Path $dst) {
            Backup-Folder $n $dst
        }
        Move-Item -LiteralPath $tmp -Destination $dst
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
    }
    Write-Host "Deployed $n $version ($branch @ $commit) -> $dst"
}
