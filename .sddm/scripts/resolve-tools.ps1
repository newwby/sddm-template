#Requires -Version 7.3
<#
.SYNOPSIS
    Resolve the allowed / denied tool rules for a run from this repo's stacks.

.DESCRIPTION
    Stack convention:
      - Autoload stacks: folder name starts with '.' (e.g. '.core', '.myproject').
        Always loaded, in alphabetical (ordinal) order.
      - Task stacks: any other folder. Loaded only when the issue names them,
        in the order the issue lists them (issue body line `Stacks: python, npm`).

    Load order: task stacks (issue order), then autoload stacks (A-Z).
    A later stack wins a conflict, so autoload stacks always win over task stacks,
    and '.myproject' wins over '.core'.

    Conflict = the exact same rule string approved by one stack and denied by
    another. Within one stack, denied beats approved.

.OUTPUTS
    [pscustomobject] with order, allow and deny (string arrays).

.EXAMPLE
    ./resolve-tools.ps1 -TaskStack python,npm
#>
[CmdletBinding()]
param(
    [string[]]$TaskStack = @(),
    [string]$StacksPath = (Join-Path $PSScriptRoot '../stacks')
)

$ErrorActionPreference = 'Stop'

[string[]]$auto = @(Get-ChildItem $StacksPath -Directory -Force |
    Where-Object Name -Like '.*' | ForEach-Object Name)
[Array]::Sort($auto, [StringComparer]::Ordinal)

$task  = @($TaskStack | Where-Object { $_ -and $_ -notin $auto })
$order = $task + $auto

$allow = [Collections.Generic.List[string]]::new()
$deny  = [Collections.Generic.List[string]]::new()

function Read-Rules([string]$Path) {
    if (Test-Path $Path) { @(Get-Content $Path -Raw | ConvertFrom-Json) } else { @() }
}

foreach ($s in $order) {
    $dir = Join-Path $StacksPath $s
    if (-not (Test-Path $dir)) { throw "Stack '$s' not found in $StacksPath" }

    foreach ($r in Read-Rules (Join-Path $dir 'tools_approved.json')) {
        [void]$deny.Remove($r)
        if (-not $allow.Contains($r)) { $allow.Add($r) }
    }
    foreach ($r in Read-Rules (Join-Path $dir 'tools_denied.json')) {
        [void]$allow.Remove($r)
        if (-not $deny.Contains($r)) { $deny.Add($r) }
    }
}

[pscustomobject]@{
    order = $order
    allow = $allow.ToArray()
    deny  = $deny.ToArray()
}
