[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

$scriptFiles = @(Get-ChildItem -LiteralPath $projectRoot -Recurse -File | Where-Object { $_.Extension -in @('.ps1', '.psm1') })
$parseFailures = @()
foreach ($file in $scriptFiles) {
    $tokens = $null
    $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors) | Out-Null
    if ($errors.Count -gt 0) {
        $parseFailures += $errors | ForEach-Object { $file.Name + ': ' + $_.Message }
    }
}
Assert-True ($parseFailures.Count -eq 0) ($parseFailures -join [Environment]::NewLine)
Write-Output ('PASS: sintaxe PowerShell (' + $scriptFiles.Count + ' arquivos)')

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
$xamlPath = Join-Path $projectRoot 'src\MainWindow.xaml'
$xamlText = [System.IO.File]::ReadAllText($xamlPath, [System.Text.Encoding]::UTF8)
$reader = [System.Xml.XmlNodeReader]::new([xml]$xamlText)
$window = [Windows.Markup.XamlReader]::Load($reader)
Assert-True ($null -ne $window) 'A janela WPF não foi carregada.'
$mainSource = [System.IO.File]::ReadAllText((Join-Path $projectRoot 'src\MainWindow.ps1'), [System.Text.Encoding]::UTF8)
$uiNames = @([regex]::Matches($mainSource, "Get-Ui\s+'([^']+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
$missing = @($uiNames | Where-Object { $null -eq $window.FindName($_) })
Assert-True ($missing.Count -eq 0) ('Controles XAML ausentes: ' + ($missing -join ', '))
Write-Output ('PASS: XAML e controles da interface (' + $uiNames.Count + ' nomes)')
$functionNames = @([regex]::Matches($mainSource, '(?m)^function\s+([\w-]+)') | ForEach-Object { $_.Groups[1].Value })
$duplicateFunctions = @($functionNames | Group-Object | Where-Object Count -gt 1)
Assert-True ($duplicateFunctions.Count -eq 0) ('Funções duplicadas: ' + (($duplicateFunctions | ForEach-Object Name) -join ', '))
Assert-True (-not $mainSource.Contains('OtimizadorPCscan-results')) 'Caminho antigo de resultados do inventário ainda existe.'
foreach ($pattern in @('Invoke-Expression', 'Remove-AppxPackage', 'Set-Service', 'Stop-Process', 'bcdedit')) {
    Assert-True ($mainSource -notmatch $pattern) ('Comando fora do escopo encontrado: ' + $pattern)
}
Write-Output 'PASS: funções únicas, caminho de inventário e limites estáticos de segurança'

$originalLocalAppData = $env:LOCALAPPDATA
$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('OtimizadorPC.Tests.' + [guid]::NewGuid().ToString('N'))
try {
    $env:LOCALAPPDATA = $tempRoot
    Import-Module (Join-Path $projectRoot 'src\Optimizer.Core.psm1') -Force
    $journal = Initialize-OptimizerJournal
    Assert-True ($journal.SchemaVersion -eq 1 -and @($journal.Sessions).Count -eq 0) 'O diário inicial está incorreto.'
    $journal.Sessions = @([pscustomobject]@{ Id = 'test-session'; Status = 'Prepared' })
    Save-OptimizerJournal -Journal $journal
    $journal.Sessions[0].Status = 'Verified'
    Save-OptimizerJournal -Journal $journal
    $loaded = Initialize-OptimizerJournal
    Assert-True (@($loaded.Sessions).Count -eq 1 -and $loaded.Sessions[0].Status -eq 'Verified') 'O ciclo gravar/substituir/ler falhou.'
    Write-Output 'PASS: criação, substituição e leitura do diário'

    $historyPath = Join-Path $tempRoot 'OtimizadorPC\history.json'
    [System.IO.File]::WriteAllText($historyPath, '{invalid', [System.Text.UTF8Encoding]::new($false))
    $hashBefore = (Get-FileHash -LiteralPath $historyPath -Algorithm SHA256).Hash
    $threw = $false
    try { $null = Initialize-OptimizerJournal } catch { $threw = $true }
    Assert-True $threw 'O diário inválido foi aceito.'
    $hashAfter = (Get-FileHash -LiteralPath $historyPath -Algorithm SHA256).Hash
    Assert-True ($hashBefore -eq $hashAfter) 'O diário inválido foi alterado ou sobrescrito.'
    Write-Output 'PASS: diário inválido é preservado sem sobrescrita'
}
finally {
    Remove-Module Optimizer.Core -ErrorAction SilentlyContinue
    $env:LOCALAPPDATA = $originalLocalAppData
    if ($tempRoot -and (Test-Path -LiteralPath $tempRoot)) {
        $resolvedTemp = [System.IO.Path]::GetFullPath($tempRoot)
        $tempBase = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
        if ($resolvedTemp.StartsWith($tempBase, [System.StringComparison]::OrdinalIgnoreCase) -and $resolvedTemp -ne $tempBase) {
            [System.IO.Directory]::Delete($resolvedTemp, $true)
        }
    }
}
