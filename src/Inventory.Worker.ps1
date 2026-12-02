[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$OutputPath)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Optimizer.Core.psm1') -Force

try {
    $inventory = Get-OptimizerInventory
    $json = $inventory | ConvertTo-Json -Depth 12
    [System.IO.File]::WriteAllText($OutputPath, $json, [System.Text.UTF8Encoding]::new($false))
}
catch {
    $failure = [pscustomobject]@{
        Error = $_.Exception.Message
        CheckedAt = (Get-Date).ToString('o')
    } | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($OutputPath, $failure, [System.Text.UTF8Encoding]::new($false))
    exit 1
}
