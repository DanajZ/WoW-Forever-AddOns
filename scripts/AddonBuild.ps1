<#
.SYNOPSIS
  Shared helpers for Deploy-Addon.ps1 and Package-Addon.ps1. Dot-source it; don't run it.
#>

# Files that stay in the repo and are never shipped.
$script:AddonIgnore = @('CHANGELOG.md', 'README.md')

function Get-AddonVersion {
    # Latest "<Name>/v*" tag (plus "-dirty"/commit suffix when not exactly on it),
    # or "dev-<shorthash>" if the addon has never been tagged.
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Name)

    # PS 5.1 turns native stderr into errors under 'Stop'; relax it for the git probes.
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $desc = git -C $Root describe --tags --match "$Name/v*" --dirty 2>$null
        if ($LASTEXITCODE -eq 0 -and $desc) {
            return ($desc -replace "^$([regex]::Escape($Name))/", '')
        }
        $hash = git -C $Root rev-parse --short HEAD 2>$null
        $dirty = git -C $Root status --porcelain -- "addons/$Name" 2>$null
        if ($dirty) { return "dev-$hash-dirty" }
        return "dev-$hash"
    } finally {
        $ErrorActionPreference = $prev
    }
}

function Copy-AddonFiles {
    # Copies addon source files from $Source into $Destination (created if missing),
    # skipping dotfiles and $AddonIgnore, and replacing @project-version@ in .toc/.lua/.xml.
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Destination,
        [Parameter(Mandatory)][string]$Version
    )
    $Source = (Resolve-Path -LiteralPath $Source).Path.TrimEnd('\')
    New-Item -ItemType Directory -Force $Destination | Out-Null
    $utf8NoBom = New-Object Text.UTF8Encoding $false

    Get-ChildItem -LiteralPath $Source -Recurse -File -Force | ForEach-Object {
        $rel = $_.FullName.Substring($Source.Length + 1)
        $relUnix = $rel -replace '\\', '/'
        if ($relUnix -split '/' | Where-Object { $_ -like '.*' }) { return }
        foreach ($pat in $script:AddonIgnore) { if ($relUnix -like $pat -or $relUnix -like "$pat/*") { return } }

        $out = Join-Path $Destination $rel
        New-Item -ItemType Directory -Force (Split-Path $out -Parent) | Out-Null
        if ($_.Extension -in '.toc', '.lua', '.xml') {
            $text = [IO.File]::ReadAllText($_.FullName)
            [IO.File]::WriteAllText($out, $text.Replace('@project-version@', $Version), $utf8NoBom)
        } else {
            Copy-Item -LiteralPath $_.FullName -Destination $out
        }
    }
}
