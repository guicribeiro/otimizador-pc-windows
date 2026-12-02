[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Description,
    [Parameter(Mandatory = $true)][string]$OutputPath
)

$ErrorActionPreference = 'Stop'

function Get-PointList {
    try {
        return @(Get-ComputerRestorePoint -ErrorAction Stop | Sort-Object -Property SequenceNumber -Descending)
    }
    catch {
        return @()
    }
}

$result = [pscustomobject]@{
    Status = 'Unavailable'
    Message = ''
    Point = $null
    Description = $Description
    CheckedAt = (Get-Date).ToString('o')
}

try {
    if (-not (Test-Path -LiteralPath (Split-Path -Parent $OutputPath))) {
        throw 'A pasta de retorno não existe.'
    }

    if (-not (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore')) {
        $result.Message = 'A Proteção do Sistema não está configurada para este Windows.'
    }
    else {
        $before = Get-PointList
        try {
            Checkpoint-Computer -Description $Description -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
        }
        catch {
            $result.Message = $_.Exception.Message
        }

        $after = Get-PointList
        $matching = @($after | Where-Object { $_.Description -eq $Description } | Sort-Object -Property SequenceNumber -Descending | Select-Object -First 1)
        if ($matching.Count -gt 0) {
            $point = $matching[0]
            $isNew = @($before | Where-Object { [string]$_.SequenceNumber -eq [string]$point.SequenceNumber }).Count -eq 0
            $result.Status = if ($isNew) { 'NewConfirmed' } else { 'ExistingPoint' }
            $result.Point = [pscustomobject]@{
                SequenceNumber = [string]$point.SequenceNumber
                Description = [string]$point.Description
                CreationTime = [string]$point.CreationTime
            }
            if (-not $isNew) {
                $result.Message = 'O Windows informou um ponto existente com esta descrição.'
            }
        }
        else {
            $latest = @($after | Select-Object -First 1)
            if ($latest.Count -gt 0) {
                $point = $latest[0]
                $result.Status = 'ExistingPoint'
                $result.Point = [pscustomobject]@{
                    SequenceNumber = [string]$point.SequenceNumber
                    Description = [string]$point.Description
                    CreationTime = [string]$point.CreationTime
                }
                if (-not $result.Message) {
                    $result.Message = 'O Windows não confirmou um ponto novo. O ponto mais recente está disponível para revisão.'
                }
            }
            elseif (-not $result.Message) {
                $result.Message = 'O Windows não confirmou um ponto de restauração utilizável.'
            }
        }
    }
}
catch {
    $result.Status = 'Unavailable'
    $result.Message = $_.Exception.Message
}

$json = $result | ConvertTo-Json -Depth 6
[System.IO.File]::WriteAllText($OutputPath, $json, [System.Text.UTF8Encoding]::new($false))
