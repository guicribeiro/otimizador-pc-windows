[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

if ($PSVersionTable.PSEdition -ne 'Desktop' -or $PSVersionTable.PSVersion.Major -lt 5) {
    if (-not (Test-Path -LiteralPath $windowsPowerShell)) {
        throw 'O Windows PowerShell 5.1 não foi encontrado.'
    }
    Start-Process -FilePath $windowsPowerShell -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', ('"{0}"' -f $PSCommandPath)) -WorkingDirectory $PSScriptRoot
    exit
}

if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    Start-Process -FilePath $windowsPowerShell -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', ('"{0}"' -f $PSCommandPath)) -WorkingDirectory $PSScriptRoot
    exit
}

$application = Join-Path $PSScriptRoot 'src\MainWindow.ps1'
if (-not (Test-Path -LiteralPath $application)) {
    throw "Arquivo principal não encontrado: $application"
}

$mutex = [System.Threading.Mutex]::new($false, 'Local\OtimizadorPC')
$ownsMutex = $false
try {
    try { $ownsMutex = $mutex.WaitOne(0) }
    catch [System.Threading.AbandonedMutexException] { $ownsMutex = $true }

    if (-not $ownsMutex) {
        Add-Type -AssemblyName PresentationFramework
        [System.Windows.MessageBox]::Show('O Otimizador PC já está aberto para esta conta.', 'Otimizador PC', 'OK', 'Information') | Out-Null
        exit
    }

    . $application
}
finally {
    if ($ownsMutex) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
