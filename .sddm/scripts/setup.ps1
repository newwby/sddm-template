#Requires -Version 7.3
<#
.SYNOPSIS
    One-time local setup for an SDDM-managed repo. Run by `sddm new` / `sddm adopt`.
    GitHub Actions can't reach the local server, so this runs on the SDDM PC.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$Repo,           # owner/name
    [Parameter(Mandatory)] [string]$FrameworkPath,  # local sddm-framework folder
    [string[]]$Stack = @()
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

$root    = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$fwTools = Join-Path $FrameworkPath 'tools'

function Copy-IfMissing($From, $To) {
    if (Test-Path $To) { Write-Warning "Kept existing $To"; return }
    New-Item -ItemType Directory -Force (Split-Path $To) | Out-Null
    Copy-Item $From $To
}

# 1. Tool files: core + always-denied into .sddm/tools, stacks into .sddm/stack
Copy-IfMissing (Join-Path $fwTools 'core.json')   (Join-Path $root '.sddm/tools/core.json')
Copy-IfMissing (Join-Path $fwTools 'denial.json') (Join-Path $root '.sddm/tools/denial.json')
foreach ($s in $Stack) {
    Copy-IfMissing (Join-Path $fwTools "stack/$s.json") (Join-Path $root ".sddm/stack/$s.json")
}

# 2. .claude/settings.json permissions = core + stacks allowed, denial denied
$read  = { param($p) Get-Content $p -Raw | ConvertFrom-Json }
$allow = @((& $read (Join-Path $root '.sddm/tools/core.json')).allow)
Get-ChildItem (Join-Path $root '.sddm/stack') -Filter '*.json' | ForEach-Object {
    $allow += (& $read $_.FullName).allow
}
$deny = @((& $read (Join-Path $root '.sddm/tools/denial.json')).deny)

$settingsPath = Join-Path $root '.claude/settings.json'
$settings = if (Test-Path $settingsPath) { & $read $settingsPath } else { [pscustomobject]@{} }
$settings | Add-Member -Force permissions ([pscustomobject]@{
    allow = @($allow | Select-Object -Unique)
    deny  = @($deny  | Select-Object -Unique)
})
New-Item -ItemType Directory -Force (Split-Path $settingsPath) | Out-Null
$settings | ConvertTo-Json -Depth 10 | Set-Content $settingsPath -Encoding utf8NoBOM

# 3. Register with the global poller
$reposFile = Join-Path $FrameworkPath 'repos.txt'
$known = if (Test-Path $reposFile) { @(Get-Content $reposFile) } else { @() }
if ($Repo -notin $known) { Add-Content $reposFile $Repo }

# 4. Labels (--force updates existing ones)
$labels = [ordered]@{
    'sddm:approved'     = @('0e8a16', 'Human marked issue as ready to develop')
    'sddm:in-progress'  = @('fbca04', 'In active development by SDDM')
    'sddm:done'         = @('5319e7', 'Merge successful')
    'sddm:failed'       = @('b60205', 'Failed: no PR or no merge (see comment)')
    'sddm:blocked-tool' = @('d93f0b', 'Run denied a tool (see comment for rule to add)')
    'sddm:write-tests'  = @('1d76db', 'Allows this issue/PR to modify tests/acceptance')
}
foreach ($name in $labels.Keys) {
    $color, $desc = $labels[$name]
    gh label create $name --repo $Repo --color $color --description $desc --force
}

# 5. Branch protection: not available on free private repos, so skip there
$info = gh repo view $Repo --json isPrivate,defaultBranchRef | ConvertFrom-Json
if ($info.isPrivate) {
    Write-Host 'Private repo: skipping branch protection (not available on free plan).'
}
else {
    # Blocks force-push and deletion of the default branch. Required CI checks are
    # added in milestone 3, once ci.yml exists.
    @{
        required_status_checks        = $null
        enforce_admins                = $true
        required_pull_request_reviews = $null
        restrictions                  = $null
        allow_force_pushes            = $false
        allow_deletions               = $false
    } | ConvertTo-Json | gh api -X PUT "repos/$Repo/branches/$($info.defaultBranchRef.name)/protection" --input - | Out-Null
    Write-Host "Protected branch $($info.defaultBranchRef.name)."
}

# 6. Commit and push SDDM files (only SDDM paths, so adopt never commits unrelated work)
$paths = @('.sddm', '.claude', '.github', 'CLAUDE.md', 'tests') |
    Where-Object { Test-Path (Join-Path $root $_) }
if (git -C $root status --porcelain -- $paths) {
    git -C $root add -- $paths
    $stackNote = if ($Stack) { $Stack -join ', ' } else { 'none' }
    git -C $root commit --quiet -m "Configure SDDM (stacks: $stackNote)"
    git -C $root push --quiet
}

Write-Host "SDDM setup complete for $Repo."
