Set-StrictMode -Version 2

$script:OptimizerAppName = 'OtimizadorPC'
$script:OptimizerDataPath = Join-Path $env:LOCALAPPDATA $script:OptimizerAppName
$script:OptimizerJournalPath = Join-Path $script:OptimizerDataPath 'history.json'

function Get-OptimizerDataPath {
    if (-not (Test-Path -LiteralPath $script:OptimizerDataPath)) {
        New-Item -ItemType Directory -Path $script:OptimizerDataPath -Force | Out-Null
    }

    return $script:OptimizerDataPath
}

function Get-CurrentUserSid {
    return [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
}

function Get-InventorySection {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][scriptblock]$Query
    )

    try {
        $value = & $Query
        if ($null -eq $value -or @($value).Count -eq 0) {
            return [pscustomobject]@{
                Name = $Name
                Status = 'Indisponível'
                Data = @()
                Message = 'O Windows não forneceu dados para esta categoria.'
                CheckedAt = (Get-Date).ToString('o')
            }
        }

        return [pscustomobject]@{
            Name = $Name
            Status = 'Detectado'
            Data = @($value)
            Message = ''
            CheckedAt = (Get-Date).ToString('o')
        }
    }
    catch {
        return [pscustomobject]@{
            Name = $Name
            Status = 'Indisponível'
            Data = @()
            Message = $_.Exception.Message
            CheckedAt = (Get-Date).ToString('o')
        }
    }
}

function Get-GpuMemoryBytes {
    param([Parameter(Mandatory = $true)][string]$PnpDeviceId)

    if ([string]::IsNullOrWhiteSpace($PnpDeviceId)) {
        return $null
    }

    $registryPath = 'Registry::HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Enum\' + $PnpDeviceId + '\Device Parameters'
    try {
        $parameters = Get-ItemProperty -LiteralPath $registryPath -ErrorAction Stop
        foreach ($propertyName in @('HardwareInformation.qwMemorySize', 'HardwareInformation.MemorySize')) {
            $property = $parameters.PSObject.Properties[$propertyName]
            if ($null -ne $property -and $property.Value -is [ValueType]) {
                $bytes = [uint64]$property.Value
                if ($bytes -gt 0) {
                    return $bytes
                }
            }
        }
    }
    catch {
    }

    return $null
}

function Get-OptimizerInventory {
    $os = Get-InventorySection -Name 'Windows' -Query {
        $item = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        [pscustomobject]@{
            Caption = $item.Caption
            Version = $item.Version
            Build = $item.BuildNumber
            Architecture = $item.OSArchitecture
            InstallDate = $item.InstallDate
            BootDevice = $item.BootDevice
        }
    }

    $computer = Get-InventorySection -Name 'Computador e placa-mãe' -Query {
        $system = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
        $board = Get-CimInstance -ClassName Win32_BaseBoard -ErrorAction SilentlyContinue | Select-Object -First 1
        $bios = Get-CimInstance -ClassName Win32_BIOS -ErrorAction SilentlyContinue | Select-Object -First 1
        [pscustomobject]@{
            Manufacturer = $system.Manufacturer
            Model = $system.Model
            TotalPhysicalMemory = [uint64]$system.TotalPhysicalMemory
            BoardManufacturer = if ($board) { $board.Manufacturer } else { $null }
            BoardProduct = if ($board) { $board.Product } else { $null }
            BiosManufacturer = if ($bios) { $bios.Manufacturer } else { $null }
            BiosVersion = if ($bios) { @($bios.SMBIOSBIOSVersion) -join ', ' } else { $null }
            BiosDate = if ($bios) { $bios.ReleaseDate } else { $null }
            FirmwareType = try { (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name PEFirmwareType -ErrorAction Stop).PEFirmwareType } catch { $null }
        }
    }

    $processors = Get-InventorySection -Name 'Processador' -Query {
        Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop | ForEach-Object {
            [pscustomobject]@{
                Name = $_.Name
                Manufacturer = $_.Manufacturer
                Cores = $_.NumberOfCores
                LogicalProcessors = $_.NumberOfLogicalProcessors
                MaxClockMHz = $_.MaxClockSpeed
                CurrentClockMHz = $_.CurrentClockSpeed
                L2CacheBytes = $_.L2CacheSize
                L3CacheBytes = $_.L3CacheSize
                Socket = $_.SocketDesignation
            }
        }
    }

    $memory = Get-InventorySection -Name 'Memória RAM' -Query {
        $modules = @(Get-CimInstance -ClassName Win32_PhysicalMemory -ErrorAction Stop)
        $details = foreach ($module in $modules) {
            [pscustomobject]@{
                CapacityBytes = [uint64]$module.Capacity
                Manufacturer = $module.Manufacturer
                PartNumber = $module.PartNumber
                SpeedMHz = $module.Speed
                ConfiguredSpeedMHz = $module.ConfiguredClockSpeed
                DeviceLocator = $module.DeviceLocator
                BankLabel = $module.BankLabel
                MemoryType = $module.SMBIOSMemoryType
            }
        }
        [pscustomobject]@{
            InstalledBytes = ($modules | Measure-Object -Property Capacity -Sum).Sum
            UsableBytes = [uint64](Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop).TotalVisibleMemorySize * 1KB
            Modules = @($details)
        }
    }

    $graphics = Get-InventorySection -Name 'Placas de vídeo' -Query {
        Get-CimInstance -ClassName Win32_VideoController -ErrorAction Stop | ForEach-Object {
            $memoryBytes = Get-GpuMemoryBytes -PnpDeviceId $_.PNPDeviceID
            $memorySource = if ($memoryBytes) { 'Registro do driver' } else { $null }
            if (-not $memoryBytes -and $_.AdapterRAM -gt 0 -and [uint64]$_.AdapterRAM -lt 4GB) {
                $memoryBytes = [uint64]$_.AdapterRAM
                $memorySource = 'WMI, valor abaixo do limite de 4 GB'
            }
            [pscustomobject]@{
                Name = $_.Name
                Manufacturer = $_.AdapterCompatibility
                DriverVersion = $_.DriverVersion
                PnpDeviceId = $_.PNPDeviceID
                Status = $_.Status
                DedicatedMemoryBytes = $memoryBytes
                MemorySource = $memorySource
                CurrentWidth = $_.CurrentHorizontalResolution
                CurrentHeight = $_.CurrentVerticalResolution
                CurrentRefreshRateHz = $_.CurrentRefreshRate
            }
        }
    }

    $storage = Get-InventorySection -Name 'Armazenamento e volumes' -Query {
        $physicalDisks = @()
        if (Get-Command Get-PhysicalDisk -ErrorAction SilentlyContinue) {
            $physicalDisks = @(Get-PhysicalDisk -ErrorAction Stop | ForEach-Object {
                [pscustomobject]@{
                    FriendlyName = $_.FriendlyName
                    MediaType = [string]$_.MediaType
                    BusType = [string]$_.BusType
                    SizeBytes = [uint64]$_.Size
                    HealthStatus = [string]$_.HealthStatus
                    OperationalStatus = @($_.OperationalStatus) -join ', '
                    UniqueId = $_.UniqueId
                }
            })
        }

        $volumes = @(Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType = 3' -ErrorAction Stop | ForEach-Object {
            [pscustomobject]@{
                Drive = $_.DeviceID
                Label = $_.VolumeName
                FileSystem = $_.FileSystem
                SizeBytes = [uint64]$_.Size
                FreeBytes = [uint64]$_.FreeSpace
                PercentFree = if ($_.Size) { [math]::Round(100 * $_.FreeSpace / $_.Size, 1) } else { $null }
            }
        })

        $physicalDisks + $volumes
    }

    $monitors = Get-InventorySection -Name 'Monitores' -Query {
        $items = @()
        try {
            $items = @(Get-CimInstance -Namespace 'root\wmi' -ClassName WmiMonitorID -ErrorAction Stop | ForEach-Object {
                [pscustomobject]@{
                    Manufacturer = ([string]::new([char[]]($_.ManufacturerName | Where-Object { $_ -ne 0 })))
                    Name = ([string]::new([char[]]($_.UserFriendlyName | Where-Object { $_ -ne 0 })))
                    ProductCode = ([string]::new([char[]]($_.ProductCodeID | Where-Object { $_ -ne 0 })))
                    InstanceName = $_.InstanceName
                    Active = $_.Active
                }
            })
        }
        catch {
            $controllers = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue)
            $items = @($controllers | ForEach-Object {
                [pscustomobject]@{
                    Manufacturer = $null
                    Name = $_.VideoModeDescription
                    ProductCode = $null
                    InstanceName = $_.PNPDeviceID
                    Active = $true
                    Width = $_.CurrentHorizontalResolution
                    Height = $_.CurrentVerticalResolution
                    RefreshRateHz = $_.CurrentRefreshRate
                }
            })
        }
        $items
    }

    $devices = Get-InventorySection -Name 'Rede, áudio, Bluetooth e USB' -Query {
        Get-CimInstance -ClassName Win32_PnPEntity -ErrorAction Stop |
            Where-Object {
                $_.PNPClass -in @('Net', 'Bluetooth', 'MEDIA', 'AudioEndpoint', 'USB', 'HIDClass', 'Keyboard', 'Mouse') -or
                $_.Name -match '(?i)audio|bluetooth|wireless|wi-?fi|ethernet|controller|gamepad|headset'
            } |
            Select-Object -First 120 |
            ForEach-Object {
                [pscustomobject]@{
                    Name = $_.Name
                    Class = $_.PNPClass
                    Manufacturer = $_.Manufacturer
                    Status = $_.Status
                    PnpDeviceId = $_.PNPDeviceID
                    ProblemCode = $_.ConfigManagerErrorCode
                }
            }
    }

    $power = Get-InventorySection -Name 'Energia' -Query {
        $activeScheme = $null
        $powerOutput = & powercfg.exe /getactivescheme 2>&1
        if ($LASTEXITCODE -eq 0 -and ($powerOutput -join ' ') -match '([0-9a-fA-F-]{36})') {
            $activeScheme = $Matches[1]
        }

        [pscustomobject]@{
            ActiveSchemeGuid = $activeScheme
            ActiveSchemeOutput = ($powerOutput -join ' ')
            Battery = @(Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue | Select-Object Name, BatteryStatus, EstimatedChargeRemaining, Status)
        }
    }

    $startup = Get-InventorySection -Name 'Inicialização' -Query {
        Get-CimInstance -ClassName Win32_StartupCommand -ErrorAction Stop |
            Select-Object -First 100 |
            ForEach-Object {
                [pscustomobject]@{
                    Name = $_.Name
                    Command = $_.Command
                    Location = $_.Location
                    User = $_.User
                }
            }
    }

    [pscustomobject]@{
        CollectedAt = (Get-Date).ToString('o')
        UserSid = Get-CurrentUserSid
        Sections = @($os, $computer, $processors, $memory, $graphics, $storage, $monitors, $devices, $power, $startup)
    }
}

function Get-OptimizerActionCatalog {
    return @(
        [pscustomobject]@{
            Id = 'desktop.client-animations'
            Name = 'Reduzir animações do Windows'
            Description = 'Desliga as animações da área do cliente para o usuário atual.'
            Scope = 'Usuário atual'
            Impact = 'Janelas e controles podem perder transições animadas.'
            RequiresElevation = $false
            RequiresRestart = $false
            Kind = 'ClientAreaAnimation'
            TargetValue = $false
            Status = 'Automático'
            Profiles = @('Desktop leve', 'Desempenho em jogos', 'Máximo para PC fraco')
        },
        [pscustomobject]@{
            Id = 'game.power-plan'
            Name = 'Selecionar um plano de energia existente'
            Description = 'Permite escolher um plano já instalado e retorna ao plano anterior ao desfazer.'
            Scope = 'Computador'
            Impact = 'Pode mudar o consumo e a temperatura durante o jogo.'
            RequiresElevation = $false
            RequiresRestart = $false
            Kind = 'ExistingPowerPlan'
            TargetValue = $null
            Status = 'Optativo'
            Profiles = @('Desempenho em jogos', 'Máximo para PC fraco')
        },
        [pscustomobject]@{
            Id = 'startup.review'
            Name = 'Revisar programas de inicialização'
            Description = 'Mostra programas registrados para iniciar com o Windows.'
            Scope = 'Orientação'
            Impact = 'A desativação ocorre nas Configurações do Windows após revisão.'
            RequiresElevation = $false
            RequiresRestart = $false
            Kind = 'Guided'
            TargetValue = $null
            Status = 'Orientação'
            Profiles = @('Desktop leve', 'Máximo para PC fraco')
        },
        [pscustomobject]@{
            Id = 'game.capture-review'
            Name = 'Revisar captura e gravação em segundo plano'
            Description = 'Abre a página de configurações de captura do Windows.'
            Scope = 'Orientação'
            Impact = 'A alteração pode desativar gravações de clipes em segundo plano.'
            RequiresElevation = $false
            RequiresRestart = $false
            Kind = 'Guided'
            TargetValue = $null
            Status = 'Orientação'
            Profiles = @('Desempenho em jogos', 'Máximo para PC fraco')
        },
        [pscustomobject]@{
            Id = 'storage.review'
            Name = 'Conferir espaço livre e localização dos jogos'
            Description = 'Mostra volumes e ajuda a identificar quando um jogo está instalado em um HD.'
            Scope = 'Diagnóstico'
            Impact = 'Mover um jogo requer espaço e usa a função do launcher correspondente.'
            RequiresElevation = $false
            RequiresRestart = $false
            Kind = 'Guided'
            TargetValue = $null
            Status = 'Diagnóstico'
            Profiles = @('Desktop leve', 'Desempenho em jogos', 'Máximo para PC fraco')
        }
    )
}

function Get-ClientAreaAnimationState {
    if (-not ('PcOptimizerNative' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class PcOptimizerNative {
    [DllImport("user32.dll", EntryPoint = "SystemParametersInfoW", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool GetClientAreaAnimation(uint action, uint parameter, [MarshalAs(UnmanagedType.Bool)] out bool value, uint flags);

    [DllImport("user32.dll", EntryPoint = "SystemParametersInfoW", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool SetClientAreaAnimation(uint action, uint parameter, [MarshalAs(UnmanagedType.Bool)] ref bool value, uint flags);
}
'@ -ErrorAction Stop
    }

    $enabled = $false
    $success = [PcOptimizerNative]::GetClientAreaAnimation(0x1042, 0, [ref]$enabled, 0)
    if (-not $success) {
        throw 'O Windows não informou o estado das animações.'
    }

    return $enabled
}

function Set-ClientAreaAnimationState {
    param([Parameter(Mandatory = $true)][bool]$Enabled)

    if (-not ('PcOptimizerNative' -as [type])) {
        $null = Get-ClientAreaAnimationState
    }

    $value = $Enabled
    $success = [PcOptimizerNative]::SetClientAreaAnimation(0x1043, 0, [ref]$value, 0x2)
    if (-not $success) {
        throw 'O Windows recusou a alteração das animações.'
    }

    $observed = Get-ClientAreaAnimationState
    if ($observed -ne $Enabled) {
        throw 'A leitura posterior não corresponde ao estado solicitado.'
    }
}

function Get-ActivePowerSchemeGuid {
    $output = & powercfg.exe /getactivescheme 2>&1
    if ($LASTEXITCODE -ne 0 -or ($output -join ' ') -notmatch '([0-9a-fA-F-]{36})') {
        throw 'Não foi possível ler o plano de energia ativo.'
    }

    return $Matches[1]
}

function Get-AvailablePowerSchemes {
    $output = & powercfg.exe /list 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw 'Não foi possível listar os planos de energia.'
    }

    $schemes = foreach ($line in $output) {
        if ($line -match '([0-9a-fA-F-]{36})\s+(.+?)\s*$') {
            [pscustomobject]@{
                Guid = $Matches[1]
                Name = ($Matches[2] -replace '\s*\*\s*$', '').Trim()
                Active = $line -match '\*'
            }
        }
    }

    return @($schemes)
}

function Set-ActivePowerSchemeGuid {
    param([Parameter(Mandatory = $true)][string]$Guid)

    if ($Guid -notmatch '^[0-9a-fA-F-]{36}$') {
        throw 'Identificador de plano de energia inválido.'
    }

    $known = @(Get-AvailablePowerSchemes | Where-Object { $_.Guid -eq $Guid })
    if ($known.Count -eq 0) {
        throw 'O plano escolhido não existe mais neste computador.'
    }

    & powercfg.exe /setactive $Guid | Out-Null
    if ($LASTEXITCODE -ne 0 -or (Get-ActivePowerSchemeGuid) -ne $Guid) {
        throw 'Não foi possível confirmar o plano de energia solicitado.'
    }
}

function Initialize-OptimizerJournal {
    $null = Get-OptimizerDataPath
    if (-not (Test-Path -LiteralPath $script:OptimizerJournalPath)) {
        return [pscustomobject]@{
            SchemaVersion = 1
            Sessions = @()
        }
    }

    try {
        $journal = Get-Content -LiteralPath $script:OptimizerJournalPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
        if ($journal.SchemaVersion -ne 1 -or $null -eq $journal.Sessions) {
            throw 'Versão ou estrutura do histórico incompatível.'
        }
        return $journal
    }
    catch {
        throw ('O histórico de recuperação não pôde ser lido. O arquivo foi preservado em: ' + $script:OptimizerJournalPath + '. Detalhe: ' + $_.Exception.Message)
    }
}

function Save-OptimizerJournal {
    param([Parameter(Mandatory = $true)]$Journal)

    $null = Get-OptimizerDataPath
    $temporaryPath = $script:OptimizerJournalPath + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    $json = $Journal | ConvertTo-Json -Depth 12
    [System.IO.File]::WriteAllText($temporaryPath, $json, [System.Text.UTF8Encoding]::new($false))
    try {
        if (Test-Path -LiteralPath $script:OptimizerJournalPath) {
            $backupPath = $script:OptimizerJournalPath + '.' + [guid]::NewGuid().ToString('N') + '.bak'
            [System.IO.File]::Replace($temporaryPath, $script:OptimizerJournalPath, $backupPath)
            Remove-Item -LiteralPath $backupPath -Force -ErrorAction SilentlyContinue
        }
        else {
            [System.IO.File]::Move($temporaryPath, $script:OptimizerJournalPath)
        }
    }
    catch {
        if (Test-Path -LiteralPath $temporaryPath) {
            Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction SilentlyContinue
        }
        throw
    }
}

function Get-RestoreWorkerResult {
    param(
        [Parameter(Mandatory = $true)][string]$WorkerPath,
        [Parameter(Mandatory = $true)][string]$Description
    )

    $null = Get-OptimizerDataPath
    $resultDirectory = Join-Path $script:OptimizerDataPath 'restore-results'
    New-Item -ItemType Directory -Path $resultDirectory -Force | Out-Null
    $resultPath = Join-Path $resultDirectory ([guid]::NewGuid().ToString('N') + '.json')
    $escapedDescription = $Description -replace '[^A-Za-z0-9-]', ''

    $arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $WorkerPath + '" -Description "' + $escapedDescription + '" -OutputPath "' + $resultPath + '"'
    try {
        $process = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList $arguments -Verb RunAs -Wait -PassThru -ErrorAction Stop
    }
    catch {
        return [pscustomobject]@{
            Status = 'CancelledOrUnavailable'
            Message = 'A confirmação administrativa foi cancelada ou não pôde ser aberta.'
            Point = $null
        }
    }

    if (-not (Test-Path -LiteralPath $resultPath)) {
        return [pscustomobject]@{
            Status = 'WorkerFailed'
            Message = 'A rotina administrativa não retornou um resultado verificável.'
            Point = $null
        }
    }

    try {
        $result = Get-Content -LiteralPath $resultPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
        Remove-Item -LiteralPath $resultPath -Force -ErrorAction SilentlyContinue
        return $result
    }
    catch {
        return [pscustomobject]@{
            Status = 'WorkerFailed'
            Message = 'O resultado administrativo não pôde ser lido.'
            Point = $null
        }
    }
}

function Get-OptimizerJournalPath {
    return $script:OptimizerJournalPath
}

Export-ModuleMember -Function Get-OptimizerInventory, Get-OptimizerActionCatalog, Get-ClientAreaAnimationState, Set-ClientAreaAnimationState, Get-ActivePowerSchemeGuid, Get-AvailablePowerSchemes, Set-ActivePowerSchemeGuid, Initialize-OptimizerJournal, Save-OptimizerJournal, Get-RestoreWorkerResult, Get-OptimizerJournalPath, Get-CurrentUserSid
