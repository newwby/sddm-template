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

$root      = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$fwStacks  = Join-Path $FrameworkPath 'stacks'
$repoStacks = Join-Path $root '.sddm/stacks'

# 1. Stacks: copy '.core' (every repo imports it) plus each chosen stack folder
foreach ($s in @('.core') + $Stack) {
    $dest = Join-Path $repoStacks $s
    if (Test-Path $dest) { Write-Warning "Kept existing .sddm/stacks/$s"; continue }
    New-Item -ItemType Directory -Force $repoStacks | Out-Null
    Copy-Item (Join-Path $fwStacks $s) $dest -Recurse
}

# 2. .claude/settings.json permissions = union of every stack's approved / denied tools
$allow = @(); $deny = @()
Get-ChildItem $repoStacks -Directory -Force | ForEach-Object {
    $a = Join-Path $_.FullName 'tools_approved.json'
    $d = Join-Path $_.FullName 'tools_denied.json'
    if (Test-Path $a) { $allow += @(Get-Content $a -Raw | ConvertFrom-Json) }
    if (Test-Path $d) { $deny  += @(Get-Content $d -Raw | ConvertFrom-Json) }
}

$settingsPath = Join-Path $root '.claude/settings.json'
$settings = if (Test-Path $settingsPath) { Get-Content $settingsPath -Raw | ConvertFrom-Json } else { [pscustomobject]@{} }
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
