Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'Optimizer.Core.psm1') -Force
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

$script:Inventory = $null
$script:JournalWritable = $true
$script:JournalLoadError = ''
try {
    $script:Journal = Initialize-OptimizerJournal
}
catch {
    $script:JournalWritable = $false
    $script:JournalLoadError = $_.Exception.Message
    $script:Journal = [pscustomobject]@{ SchemaVersion = 1; Sessions = @() }
}
$script:ProfileDefinitions = @(
    [pscustomobject]@{
        Name = 'Desktop leve'
        Description = 'Reduz animações do usuário atual e ajuda a revisar os programas de inicialização e o espaço em disco.'
    },
    [pscustomobject]@{
        Name = 'Desempenho em jogos'
        Description = 'Oferece ajustes reversíveis para a sessão do Windows e orienta a revisão de captura, plano de energia e localização dos jogos.'
    },
    [pscustomobject]@{
        Name = 'Máximo para PC fraco'
        Description = 'Reúne ajustes disponíveis e diagnóstico de CPU, memória, vídeo e armazenamento. O perfil mantém cada alteração sujeita à sua prévia.'
    }
)
$script:SelectedActions = @{}
$script:PreviewPlan = $null
$script:InventoryProcess = $null
$script:InventoryResultPath = $null
$script:InventoryTimer = $null
$script:ImportedBefore = $null
$script:ImportedAfter = $null

$xamlPath = Join-Path $PSScriptRoot 'MainWindow.xaml'
$reader = [System.Xml.XmlNodeReader]::new([xml](Get-Content -LiteralPath $xamlPath -Raw -Encoding UTF8))
$script:Window = [Windows.Markup.XamlReader]::Load($reader)

function Get-Ui {
    param([Parameter(Mandatory = $true)][string]$Name)
    return $script:Window.FindName($Name)
}

function Set-GlobalStatus {
    param([Parameter(Mandatory = $true)][string]$Message)
    if (-not $script:JournalWritable) {
        $Message = 'Modo somente leitura: ' + $script:JournalLoadError
    }
    (Get-Ui 'GlobalStatus').Text = $Message
}

function Start-InventoryScan {
    if ($script:InventoryProcess -and -not $script:InventoryProcess.HasExited) { return }

    try {
        Set-GlobalStatus 'Lendo os componentes que o Windows consegue informar…'
        $dataPath = Join-Path $env:LOCALAPPDATA 'OtimizadorPC\scan-results'
        New-Item -ItemType Directory -Path $dataPath -Force | Out-Null
        $script:InventoryResultPath = Join-Path $dataPath ([guid]::NewGuid().ToString('N') + '.json')
        $worker = Join-Path $PSScriptRoot 'Inventory.Worker.ps1'
        $arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $worker + '" -OutputPath "' + $script:InventoryResultPath + '"'
        $system32 = Join-Path $env:SystemRoot 'System32'
        $windowsPowerShell = Join-Path (Join-Path $system32 'WindowsPowerShell') 'v1.0'
        $powerShellExe = Join-Path $windowsPowerShell 'powershell.exe'
        $script:InventoryProcess = Start-Process -FilePath $powerShellExe -ArgumentList $arguments -PassThru -WindowStyle Hidden -ErrorAction Stop
        $script:InventoryTimer = [System.Windows.Threading.DispatcherTimer]::new()
        $script:InventoryTimer.Interval = [TimeSpan]::FromMilliseconds(350)
        $script:InventoryTimer.Add_Tick({
            if ($null -eq $script:InventoryProcess -or -not $script:InventoryProcess.HasExited) { return }
            $script:InventoryTimer.Stop()
            try {
                if (-not (Test-Path -LiteralPath $script:InventoryResultPath)) {
                    throw 'O coletor encerrou sem retornar os dados.'
                }
                $result = Get-Content -LiteralPath $script:InventoryResultPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
                Remove-Item -LiteralPath $script:InventoryResultPath -Force -ErrorAction SilentlyContinue
                if ($result.Error) { throw $result.Error }
                $script:Inventory = $result
                Update-InventoryViews
                Set-GlobalStatus 'Diagnóstico concluído. Nenhuma alteração foi aplicada.'
            }
            catch {
                Set-GlobalStatus ('O diagnóstico terminou com uma falha recuperável: ' + $_.Exception.Message)
            }
        }.GetNewClosure())
        $script:InventoryTimer.Start()
    }
    catch {
        Set-GlobalStatus ('Não foi possível iniciar o diagnóstico: ' + $_.Exception.Message)
    }
}

function Get-Section {
    param([Parameter(Mandatory = $true)][string]$Name)
    if ($null -eq $script:Inventory) { return $null }
    return @($script:Inventory.Sections | Where-Object { $_.Name -eq $Name } | Select-Object -First 1)[0]
}

function Get-FirstSectionItem {
    param([Parameter(Mandatory = $true)][string]$Name)
    $section = Get-Section -Name $Name
    if ($null -eq $section -or @($section.Data).Count -eq 0) { return $null }
    return @($section.Data)[0]
}

function Add-OverviewSection {
    param($Section)

    $border = [System.Windows.Controls.Border]::new()
    $border.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#202634')
    $border.CornerRadius = [System.Windows.CornerRadius]::new(7)
    $border.Padding = [System.Windows.Thickness]::new(13)
    $border.Margin = [System.Windows.Thickness]::new(2, 3, 2, 3)
    $stack = [System.Windows.Controls.StackPanel]::new()
    $header = [System.Windows.Controls.TextBlock]::new()
    $header.Text = $Section.Name + ' · ' + $Section.Status
    $header.FontWeight = [System.Windows.FontWeights]::SemiBold
    $stack.Children.Add($header) | Out-Null
    $detail = [System.Windows.Controls.TextBlock]::new()
    $detail.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#B8C3D3')
    $detail.Margin = [System.Windows.Thickness]::new(0, 5, 0, 0)
    $detail.Text = if ($Section.Status -eq 'Detectado') { 'Dados coletados. Abra Meu PC para ver os detalhes.' } else { $Section.Message }
    $stack.Children.Add($detail) | Out-Null
    $border.Child = $stack
    (Get-Ui 'OverviewSections').Items.Add($border) | Out-Null
}

function Add-InventoryCard {
    param($Section)

    $border = [System.Windows.Controls.Border]::new()
    $border.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#202634')
    $border.CornerRadius = [System.Windows.CornerRadius]::new(7)
    $border.Padding = [System.Windows.Thickness]::new(14)
    $border.Margin = [System.Windows.Thickness]::new(2, 4, 2, 4)
    $stack = [System.Windows.Controls.StackPanel]::new()
    $header = [System.Windows.Controls.TextBlock]::new()
    $header.Text = $Section.Name + ' · ' + $Section.Status
    $header.FontSize = 16
    $header.FontWeight = [System.Windows.FontWeights]::SemiBold
    $stack.Children.Add($header) | Out-Null

    if ($Section.Status -ne 'Detectado') {
        $message = [System.Windows.Controls.TextBlock]::new()
        $message.Text = $Section.Message
        $message.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#B8C3D3')
        $message.Margin = [System.Windows.Thickness]::new(0, 7, 0, 0)
        $stack.Children.Add($message) | Out-Null
    }
    else {
        $entries = @($Section.Data)
        $displayLimit = 35
        $shown = @($entries | Select-Object -First $displayLimit)
        foreach ($entry in $shown) {
            $text = [System.Windows.Controls.TextBlock]::new()
            $text.Text = $entry | ConvertTo-Json -Depth 5 -Compress
            $text.FontFamily = 'Consolas'
            $text.FontSize = 11
            $text.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#C5CEDB')
            $text.Margin = [System.Windows.Thickness]::new(0, 6, 0, 0)
            $stack.Children.Add($text) | Out-Null
        }
        if ($entries.Count -gt $displayLimit) {
            $more = [System.Windows.Controls.TextBlock]::new()
            $more.Text = ('Mostrando {0} de {1} itens.' -f $displayLimit, $entries.Count)
            $more.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#9D8FFF')
            $more.Margin = [System.Windows.Thickness]::new(0, 8, 0, 0)
            $stack.Children.Add($more) | Out-Null
        }
    }

    $border.Child = $stack
    (Get-Ui 'InventoryPanel').Children.Add($border) | Out-Null
}

function Update-InventoryViews {
    if ($null -eq $script:Inventory) { return }

    $os = Get-FirstSectionItem -Name 'Windows'
    $cpu = Get-FirstSectionItem -Name 'Processador'
    $ram = Get-FirstSectionItem -Name 'Memória RAM'
    $gpu = Get-FirstSectionItem -Name 'Placas de vídeo'
    $computer = Get-FirstSectionItem -Name 'Computador e placa-mãe'

    $summary = if ($os) { '{0} · build {1} · {2}' -f $os.Caption, $os.Build, $os.Architecture } else { 'Versão do Windows indisponível.' }
    (Get-Ui 'OverviewSummary').Text = $summary
    (Get-Ui 'OverviewCpu').Text = if ($cpu) { $cpu.Name } else { 'Indisponível' }
    (Get-Ui 'OverviewMemory').Text = if ($ram) { Format-Bytes $ram.InstalledBytes } else { 'Indisponível' }
    (Get-Ui 'OverviewGpu').Text = if ($gpu) { $gpu.Name } else { 'Indisponível' }

    $sectionsControl = Get-Ui 'OverviewSections'
    $sectionsControl.Items.Clear()
    foreach ($section in $script:Inventory.Sections) {
        Add-OverviewSection -Section $section
    }

    $inventoryPanel = Get-Ui 'InventoryPanel'
    $inventoryPanel.Children.Clear()
    $intro = [System.Windows.Controls.TextBlock]::new()
    $intro.Text = 'Coletado em {0}. Campos indisponíveis dependem do que o driver e o Windows informam.' -f (Get-Date $script:Inventory.CollectedAt).ToString('dd/MM/yyyy HH:mm:ss')
    $intro.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#B8C3D3')
    $intro.Margin = [System.Windows.Thickness]::new(2, 0, 2, 10)
    $inventoryPanel.Children.Add($intro) | Out-Null
    foreach ($section in $script:Inventory.Sections) {
        Add-InventoryCard -Section $section
    }

    $diskSection = Get-Section -Name 'Armazenamento e volumes'
    $freeVolumes = @()
    if ($diskSection) {
        $freeVolumes = @($diskSection.Data | Where-Object { $_.PSObject.Properties['FreeBytes'] })
    }
    if ($computer -and $freeVolumes.Count -gt 0) {
        $volumeSummary = ($freeVolumes | ForEach-Object { '{0} {1} livres' -f $_.Drive, (Format-Bytes $_.FreeBytes) }) -join ' · '
        (Get-Ui 'OverviewSummary').Text = $summary + ' · ' + $volumeSummary
    }
}

function Get-ProfileRecommendation {
    param([Parameter(Mandatory = $true)][string]$ProfileName)
    $catalog = Get-OptimizerActionCatalog
    return @($catalog | Where-Object { $_.Profiles -contains $ProfileName })
}

function Update-ProfileActions {
    $profile = (Get-Ui 'ProfileCombo').SelectedItem
    if (-not $profile) { return }
    $definition = @($script:ProfileDefinitions | Where-Object { $_.Name -eq $profile } | Select-Object -First 1)[0]
    (Get-Ui 'ProfileDescription').Text = $definition.Description
    $actionPanel = Get-Ui 'ActionPanel'
    $actionPanel.Children.Clear()
    $script:SelectedActions = @{}

    foreach ($action in (Get-ProfileRecommendation -ProfileName $profile)) {
        $border = [System.Windows.Controls.Border]::new()
        $border.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#202634')
        $border.CornerRadius = [System.Windows.CornerRadius]::new(6)
        $border.Padding = [System.Windows.Thickness]::new(12)
        $border.Margin = [System.Windows.Thickness]::new(2, 4, 2, 4)
        $stack = [System.Windows.Controls.StackPanel]::new()
        $title = [System.Windows.Controls.CheckBox]::new()
        $title.Content = $action.Name + ' · ' + $action.Status
        $title.Tag = $action
        $title.IsEnabled = $action.Status -in @('Automático', 'Optativo')
        $title.IsChecked = $false
        $title.Add_Checked({
            param($sender, $eventArgs)
            $script:SelectedActions[$sender.Tag.Id] = $true
        })
        $title.Add_Unchecked({
            param($sender, $eventArgs)
            $script:SelectedActions.Remove($sender.Tag.Id) | Out-Null
        })
        $details = [System.Windows.Controls.TextBlock]::new()
        $details.Text = $action.Description + ' Alcance: ' + $action.Scope + '. ' + $action.Impact
        $details.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#B8C3D3')
        $details.Margin = [System.Windows.Thickness]::new(28, 0, 2, 2)
        $stack.Children.Add($title) | Out-Null
        $stack.Children.Add($details) | Out-Null

        if ($action.Kind -eq 'Guided') {
            $openButton = [System.Windows.Controls.Button]::new()
            $openButton.Content = if ($action.Id -eq 'startup.review') { 'Abrir Inicialização do Windows' } elseif ($action.Id -eq 'game.capture-review') { 'Abrir configurações de captura' } else { 'Ver volumes em Meu PC' }
            $openButton.Tag = $action.Id
            $openButton.HorizontalAlignment = 'Left'
            $openButton.Margin = [System.Windows.Thickness]::new(26, 3, 0, 2)
            $openButton.Add_Click({
                param($sender, $eventArgs)
                switch ($sender.Tag) {
                    'startup.review' { Start-Process 'ms-settings:startupapps' }
                    'game.capture-review' { Start-Process 'ms-settings:gaming-gamedvr' }
                    'storage.review' { (Get-Ui 'MainTab').SelectedIndex = 1 }
                }
            })
            $stack.Children.Add($openButton) | Out-Null
        }
        $border.Child = $stack
        $actionPanel.Children.Add($border) | Out-Null
    }

    Update-PowerPlanControl
}

function Update-PowerPlanControl {
    $combo = Get-Ui 'PowerPlanCombo'
    $label = Get-Ui 'PowerPlanLabel'
    $combo.Items.Clear()
    $combo.IsEnabled = $false
    $label.IsEnabled = $false
    try {
        $schemes = @(Get-AvailablePowerSchemes)
        foreach ($scheme in $schemes) {
            $combo.Items.Add([pscustomobject]@{
                Guid = $scheme.Guid
                Name = if ($scheme.Active) { $scheme.Name + ' (ativo)' } else { $scheme.Name }
            }) | Out-Null
        }
        $activeGuid = Get-ActivePowerSchemeGuid
        $activeItem = @($combo.Items | Where-Object { $_.Guid -eq $activeGuid } | Select-Object -First 1)
        if ($activeItem.Count -gt 0) { $combo.SelectedItem = $activeItem[0] }
        $combo.IsEnabled = $true
        $label.IsEnabled = $true
    }
    catch {
        $label.Text = 'Plano de energia não disponível'
    }
}

function Get-CurrentActionValue {
    param([Parameter(Mandatory = $true)][string]$ActionId)
    switch ($ActionId) {
        'desktop.client-animations' { return [bool](Get-ClientAreaAnimationState) }
        'game.power-plan' { return [string](Get-ActivePowerSchemeGuid) }
        default { throw ('A ação não é automática: ' + $ActionId) }
    }
}

function Set-CurrentActionValue {
    param(
        [Parameter(Mandatory = $true)][string]$ActionId,
        [Parameter(Mandatory = $true)]$Value
    )
    switch ($ActionId) {
        'desktop.client-animations' { Set-ClientAreaAnimationState -Enabled ([bool]$Value); return }
        'game.power-plan' { Set-ActivePowerSchemeGuid -Guid ([string]$Value); return }
        default { throw ('A ação não é automática: ' + $ActionId) }
    }
}

function Test-SameActionValue {
    param([string]$ActionId, $Left, $Right)
    if ($ActionId -eq 'desktop.client-animations') {
        return ([bool]$Left -eq [bool]$Right)
    }
    return ([string]$Left -eq [string]$Right)
}

function New-PreviewPlan {
    $profileName = (Get-Ui 'ProfileCombo').SelectedItem
    $items = @()
    $catalog = Get-OptimizerActionCatalog
    foreach ($actionId in @($script:SelectedActions.Keys)) {
        if (-not $script:SelectedActions[$actionId]) { continue }
        $action = @($catalog | Where-Object { $_.Id -eq $actionId } | Select-Object -First 1)[0]
        if ($null -eq $action -or $action.Status -notin @('Automático', 'Optativo')) { continue }
        $before = Get-CurrentActionValue -ActionId $actionId
        if ($actionId -eq 'desktop.client-animations') {
            $desired = [bool]$action.TargetValue
        }
        else {
            $selectedPlan = (Get-Ui 'PowerPlanCombo').SelectedItem
            if ($null -eq $selectedPlan) {
                throw 'Escolha um plano existente para preparar a prévia.'
            }
            $desired = [string]$selectedPlan.Guid
        }
        if (Test-SameActionValue -ActionId $actionId -Left $before -Right $desired) {
            continue
        }
        $items += [pscustomobject]@{
            Id = $action.Id
            Name = $action.Name
            Kind = $action.Kind
            Scope = $action.Scope
            Impact = $action.Impact
            Before = $before
            Desired = $desired
            Status = 'Prévia'
            Error = ''
        }
    }

    return [pscustomobject]@{
        Id = [guid]::NewGuid().ToString()
        Profile = [string]$profileName
        CreatedAt = (Get-Date).ToString('o')
        UserSid = Get-CurrentUserSid
        Items = @($items)
    }
}

function Format-ActionValue {
    param([string]$ActionId, $Value)
    if ($ActionId -eq 'desktop.client-animations') {
        return if ([bool]$Value) { 'Ligadas' } else { 'Desligadas' }
    }
    $scheme = @(Get-AvailablePowerSchemes | Where-Object { $_.Guid -eq [string]$Value } | Select-Object -First 1)
    if ($scheme.Count -gt 0) { return $scheme[0].Name + ' (' + $scheme[0].Guid + ')' }
    return [string]$Value
}

function Update-PreviewText {
    param($Plan)
    $control = Get-Ui 'PreviewSummary'
    if ($Plan.Items.Count -eq 0) {
        $control.Text = 'Nenhuma mudança automática é necessária. Os ajustes já estão no estado desejado ou as opções deste perfil são apenas diagnóstico e orientação.'
        return
    }

    $lines = @(
        'Perfil: ' + $Plan.Profile
        'Conta: ' + $Plan.UserSid
        'Mudanças selecionadas: ' + $Plan.Items.Count
        ''
    )
    foreach ($item in $Plan.Items) {
        $lines += ($item.Name + ' (' + $item.Scope + ')')
        $lines += ('  Antes: ' + (Format-ActionValue -ActionId $item.Id -Value $item.Before))
        $lines += ('  Depois: ' + (Format-ActionValue -ActionId $item.Id -Value $item.Desired))
        $lines += ('  Efeito: ' + $item.Impact)
    }
    $lines += ''
    $lines += 'O Windows precisa confirmar um ponto de restauração antes da aplicação.'
    $control.Text = $lines -join [Environment]::NewLine
}

function Save-Journal {
    if (-not $script:JournalWritable) {
        throw ('O histórico de recuperação está indisponível. Nenhuma alteração pode ser aplicada com segurança. ' + $script:JournalLoadError)
    }
    try {
        Save-OptimizerJournal -Journal $script:Journal
    }
    catch {
        $script:JournalWritable = $false
        $script:JournalLoadError = $_.Exception.Message
        foreach ($name in @('ApplyButton', 'UndoSessionButton')) {
            $button = $script:Window.FindName($name)
            if ($button) { $button.IsEnabled = $false }
        }
        $restoreStatus = $script:Window.FindName('RestoreStatusText')
        if ($restoreStatus) { $restoreStatus.Text = 'O histórico não pôde ser salvo. Novas alterações foram bloqueadas.' }
        throw
    }
}

function Get-RestorePointForPlan {
    param([Parameter(Mandatory = $true)]$Plan)

    $description = 'OTIMIZADOR-' + $Plan.Id.Replace('-', '').Substring(0, 12)
    Set-GlobalStatus 'Solicitando ao Windows um ponto de restauração verificável…'
    $workerPath = Join-Path $PSScriptRoot 'RestorePoint.Worker.ps1'
    $result = Get-RestoreWorkerResult -WorkerPath $workerPath -Description $description

    if ($result.Status -eq 'NewConfirmed' -and $result.Point -and $result.Point.Description -eq $description) {
        return [pscustomobject]@{
            Accepted = $true
            Result = $result
        }
    }

    if ($result.Status -eq 'ExistingPoint' -and $result.Point) {
        $message = 'O Windows não confirmou um ponto novo.' + [Environment]::NewLine +
            'Ponto disponível: ' + $result.Point.Description + [Environment]::NewLine +
            'Data: ' + $result.Point.CreationTime + [Environment]::NewLine +
            'Número: ' + $result.Point.SequenceNumber + [Environment]::NewLine + [Environment]::NewLine +
            'Usar este ponto para a recuperação do Windows?'
        $choice = [System.Windows.MessageBox]::Show($message, 'Confirmar ponto anterior', 'YesNo', 'Warning')
        return [pscustomobject]@{
            Accepted = ($choice -eq [System.Windows.MessageBoxResult]::Yes)
            Result = $result
        }
    }

    [System.Windows.MessageBox]::Show(
        ($result.Message + [Environment]::NewLine + [Environment]::NewLine + 'Nenhuma alteração será aplicada.'),
        'Ponto de restauração não confirmado',
        'OK',
        'Warning'
    ) | Out-Null
    return [pscustomobject]@{ Accepted = $false; Result = $result }
}

function Apply-OptimizerPlan {
    param([Parameter(Mandatory = $true)]$Plan)
    if (-not $script:JournalWritable) {
        throw ('O histórico não pode ser lido ou salvo. O aplicativo continuará em modo de diagnóstico e não aplicará mudanças. ' + $script:JournalLoadError)
    }
    if ($Plan.Items.Count -eq 0) {
        Set-GlobalStatus 'Não há alterações para aplicar.'
        return
    }
    if ($Plan.UserSid -ne (Get-CurrentUserSid)) {
        throw 'A conta atual mudou desde a prévia. Gere uma nova prévia.'
    }

    foreach ($item in $Plan.Items) {
        $actual = Get-CurrentActionValue -ActionId $item.Id
        if (-not (Test-SameActionValue -ActionId $item.Id -Left $actual -Right $item.Before)) {
            throw ('A configuração mudou desde a prévia: ' + $item.Name + '. Atualize a prévia antes de continuar.')
        }
    }

    $session = [pscustomobject]@{
        Id = $Plan.Id
        Profile = $Plan.Profile
        CreatedAt = $Plan.CreatedAt
        UserSid = $Plan.UserSid
        Status = 'Prepared'
        RestorePoint = $null
        RestorePointStatus = 'Pending'
        RestorePointMessage = ''
        Error = ''
        Actions = @($Plan.Items | ForEach-Object {
            [pscustomobject]@{
                Id = $_.Id
                Name = $_.Name
                Kind = $_.Kind
                Scope = $_.Scope
                Impact = $_.Impact
                Before = $_.Before
                Desired = $_.Desired
                Status = 'Prepared'
                Error = ''
                UpdatedAt = (Get-Date).ToString('o')
            }
        })
    }
    $script:Journal.Sessions = @($script:Journal.Sessions) + @($session)
    Save-Journal
    Update-HistoryView

    try {
        $restore = Get-RestorePointForPlan -Plan $Plan
    }
    catch {
        $session.Status = 'SetupFailed'
        $session.Error = $_.Exception.Message
        try { Save-Journal } catch { }
        Update-HistoryView
        throw
    }

    $session.RestorePoint = $restore.Result.Point
    $session.RestorePointStatus = $restore.Result.Status
    $session.RestorePointMessage = $restore.Result.Message
    if (-not $restore.Accepted) {
        $session.Status = 'CancelledBeforeApply'
        Save-Journal
        Update-HistoryView
        Set-GlobalStatus 'Aplicação cancelada. Nenhuma preferência foi alterada.'
        return
    }

    foreach ($action in $session.Actions) {
        $actual = Get-CurrentActionValue -ActionId $action.Id
        if (-not (Test-SameActionValue -ActionId $action.Id -Left $actual -Right $action.Before)) {
            $action.Status = 'Conflict'
            $action.Error = 'O estado mudou enquanto o Windows preparava o ponto de restauração.'
            $session.Status = 'ConflictBeforeApply'
            Save-Journal
            Update-HistoryView
            throw ('A configuração mudou durante a preparação: ' + $action.Name + '. Nenhuma mudança do perfil foi aplicada.')
        }
    }

    Save-Journal

    $session.Status = 'Applying'
    Save-Journal
    $failure = $null
    foreach ($action in $session.Actions) {
        try {
            $actual = Get-CurrentActionValue -ActionId $action.Id
            if (-not (Test-SameActionValue -ActionId $action.Id -Left $actual -Right $action.Before)) {
                $action.Status = 'Conflict'
                $action.Error = 'O valor mudou depois da confirmação.'
                $failure = 'A configuração mudou durante a aplicação.'
                Save-Journal
                break
            }

            $action.Status = 'IntentSaved'
            $action.UpdatedAt = (Get-Date).ToString('o')
            Save-Journal

            Set-CurrentActionValue -ActionId $action.Id -Value $action.Desired
            $observed = Get-CurrentActionValue -ActionId $action.Id
            if (-not (Test-SameActionValue -ActionId $action.Id -Left $observed -Right $action.Desired)) {
                throw 'A leitura posterior não confirmou o valor solicitado.'
            }
            $action.Status = 'Verified'
            $action.Error = ''
            $action.UpdatedAt = (Get-Date).ToString('o')
            Save-Journal
        }
        catch {
            $action.Error = $_.Exception.Message
            try {
                $observed = Get-CurrentActionValue -ActionId $action.Id
                if (Test-SameActionValue -ActionId $action.Id -Left $observed -Right $action.Desired) {
                    $action.Status = 'Verified'
                }
                elseif (Test-SameActionValue -ActionId $action.Id -Left $observed -Right $action.Before) {
                    $action.Status = 'NotApplied'
                }
                else {
                    $action.Status = 'Conflict'
                }
            }
            catch {
                $action.Status = 'RecoveryPending'
            }
            $action.UpdatedAt = (Get-Date).ToString('o')
            $failure = $_.Exception.Message
            Save-Journal
            break
        }
    }

    if ($failure) {
        $session.Status = 'RecoveryPending'
        Save-Journal
        $rollback = Undo-OptimizerSession -Session $session -SuppressDialog
        if ($rollback.Success) {
            $session.Status = 'FailedAndReverted'
        }
        else {
            $session.Status = 'RecoveryPending'
        }
        Save-Journal
        [System.Windows.MessageBox]::Show(
            ('A aplicação parou: ' + $failure + [Environment]::NewLine + 'Recuperação: ' + $rollback.Message),
            'Aplicação interrompida',
            'OK',
            'Warning'
        ) | Out-Null
    }
    else {
        $session.Status = 'Verified'
        Save-Journal
        [System.Windows.MessageBox]::Show('Os ajustes selecionados foram aplicados e conferidos.', 'Concluído', 'OK', 'Information') | Out-Null
    }

    Update-HistoryView
    Update-PreviewText -Plan ([pscustomobject]@{ Items = @(); Profile = $Plan.Profile })
    Set-GlobalStatus 'Aplicação finalizada. Confira os detalhes em Recuperação.'
}

function Undo-OptimizerSession {
    param(
        [Parameter(Mandatory = $true)]$Session,
        [switch]$SuppressDialog
    )

    if (-not $script:JournalWritable) {
        throw ('O histórico não pode ser lido ou salvo. O desfazer foi bloqueado para não perder o registro da recuperação. ' + $script:JournalLoadError)
    }

    $conflicts = @()
    $actions = @($Session.Actions)
    [array]::Reverse($actions)
    foreach ($action in $actions) {
        if ($action.Status -notin @('Verified', 'Applied', 'RecoveryPending', 'Reverting')) { continue }
        try {
            $current = Get-CurrentActionValue -ActionId $action.Id
        }
        catch {
            $action.Status = 'RecoveryPending'
            $action.Error = $_.Exception.Message
            $conflicts += $action.Name + ': não foi possível ler o estado atual.'
            Save-Journal
            continue
        }

        if (Test-SameActionValue -ActionId $action.Id -Left $current -Right $action.Before) {
            $action.Status = 'Reverted'
            $action.Error = ''
            $action.UpdatedAt = (Get-Date).ToString('o')
            Save-Journal
            continue
        }
        if (-not (Test-SameActionValue -ActionId $action.Id -Left $current -Right $action.Desired)) {
            $action.Status = 'Conflict'
            $action.Error = 'O valor atual difere do original e do valor aplicado nesta sessão.'
            $action.UpdatedAt = (Get-Date).ToString('o')
            $conflicts += $action.Name + ': o valor mudou depois da sessão.'
            Save-Journal
            continue
        }

        try {
            $action.Status = 'Reverting'
            $action.UpdatedAt = (Get-Date).ToString('o')
            Save-Journal
            Set-CurrentActionValue -ActionId $action.Id -Value $action.Before
            $observed = Get-CurrentActionValue -ActionId $action.Id
            if (-not (Test-SameActionValue -ActionId $action.Id -Left $observed -Right $action.Before)) {
                throw 'A leitura posterior não confirmou a reversão.'
            }
            $action.Status = 'Reverted'
            $action.Error = ''
            $action.UpdatedAt = (Get-Date).ToString('o')
            Save-Journal
        }
        catch {
            $action.Status = 'RecoveryPending'
            $action.Error = $_.Exception.Message
            $action.UpdatedAt = (Get-Date).ToString('o')
            $conflicts += $action.Name + ': ' + $_.Exception.Message
            Save-Journal
        }
    }

    $remaining = @($Session.Actions | Where-Object { $_.Status -in @('Verified', 'Applied', 'RecoveryPending', 'Reverting', 'Conflict') })
    if ($remaining.Count -eq 0) {
        $Session.Status = 'Reverted'
        $success = $true
        $message = 'Todos os valores atribuídos à sessão estão no estado original.'
    }
    else {
        $Session.Status = 'RecoveryPending'
        $success = $false
        $message = $conflicts -join [Environment]::NewLine
        if (-not $message) { $message = 'Há itens que precisam de revisão.' }
    }

    Save-Journal
    Update-HistoryView
    if (-not $SuppressDialog) {
        $icon = if ($success) { 'Information' } else { 'Warning' }
        [System.Windows.MessageBox]::Show($message, 'Resultado da recuperação', 'OK', $icon) | Out-Null
    }

    return [pscustomobject]@{ Success = $success; Message = $message }
}

function Update-HistoryView {
    $history = Get-Ui 'HistoryList'
    $selectedId = $null
    if ($history.SelectedItem -and $history.SelectedItem.Tag) {
        $selectedId = $history.SelectedItem.Tag.Id
    }
    $history.Items.Clear()
    foreach ($session in @($script:Journal.Sessions | Sort-Object -Property CreatedAt -Descending)) {
        $item = [System.Windows.Controls.ListBoxItem]::new()
        $created = try { (Get-Date $session.CreatedAt).ToString('dd/MM HH:mm') } catch { [string]$session.CreatedAt }
        $item.Content = $created + ' · ' + $session.Profile + ' · ' + $session.Status
        $item.Tag = $session
        $history.Items.Add($item) | Out-Null
        if ($selectedId -and $session.Id -eq $selectedId) {
            $history.SelectedItem = $item
        }
    }
    if (-not $history.SelectedItem -and $history.Items.Count -gt 0) {
        $history.SelectedIndex = 0
    }
    $selectedSession = if ($history.SelectedItem) { $history.SelectedItem.Tag } else { $null }
    $canUndo = $script:JournalWritable -and $selectedSession -and $selectedSession.Status -in @('Verified', 'RecoveryPending')
    (Get-Ui 'UndoSessionButton').IsEnabled = [bool]$canUndo
    Update-HistoryDetails
}

function Update-HistoryDetails {
    $item = (Get-Ui 'HistoryList').SelectedItem
    $details = Get-Ui 'HistoryDetails'
    if (-not $script:JournalWritable) {
        $details.Text = 'O histórico está indisponível e foi preservado sem sobrescrita.' + [Environment]::NewLine +
            'Aplicação e desfazer estão desativados. Corrija o acesso ou examine o arquivo em:' + [Environment]::NewLine +
            (Get-OptimizerJournalPath) + [Environment]::NewLine + [Environment]::NewLine + $script:JournalLoadError
        return
    }
    if (-not $item) {
        $details.Text = 'Ainda não há sessões salvas.'
        return
    }

    $session = $item.Tag
    $lines = @(
        'Perfil: ' + $session.Profile
        'Estado: ' + $session.Status
        'Usuário: ' + $session.UserSid
    )
    if ($session.RestorePoint) {
        $lines += 'Ponto: ' + $session.RestorePoint.Description
        $lines += 'Data do ponto: ' + $session.RestorePoint.CreationTime
        $lines += 'Número: ' + $session.RestorePoint.SequenceNumber
        $lines += 'Confirmação: ' + $session.RestorePointStatus
    }
    else {
        $lines += 'Ponto: não confirmado'
    }
    $lines += ''
    foreach ($action in $session.Actions) {
        $lines += $action.Name + ' · ' + $action.Status
        if ($action.Error) { $lines += '  Detalhe: ' + $action.Error }
    }
    $details.Text = $lines -join [Environment]::NewLine
}

function Reconcile-PendingSessions {
    if (-not $script:JournalWritable) { return }
    $changed = $false
    foreach ($session in $script:Journal.Sessions) {
        if ($session.Status -notin @('Prepared', 'Applying', 'RecoveryPending')) { continue }
        foreach ($action in $session.Actions) {
            if ($action.Status -notin @('Prepared', 'IntentSaved', 'Applying', 'RecoveryPending', 'Reverting')) { continue }
            try {
                $actual = Get-CurrentActionValue -ActionId $action.Id
                if (Test-SameActionValue -ActionId $action.Id -Left $actual -Right $action.Before) {
                    $action.Status = 'NotApplied'
                    $action.Error = ''
                }
                elseif (Test-SameActionValue -ActionId $action.Id -Left $actual -Right $action.Desired) {
                    $action.Status = 'RecoveryPending'
                    $action.Error = 'A mudança foi detectada, mas a sessão foi interrompida antes da confirmação.'
                    $session.Status = 'RecoveryPending'
                }
                else {
                    $action.Status = 'Conflict'
                    $action.Error = 'Estado atual diferente do estado original e do pretendido.'
                    $session.Status = 'RecoveryPending'
                }
            }
            catch {
                $action.Status = 'RecoveryPending'
                $action.Error = $_.Exception.Message
                $session.Status = 'RecoveryPending'
            }
            $changed = $true
        }
        $activeActions = @($session.Actions | Where-Object { $_.Status -in @('Verified', 'Applied', 'RecoveryPending', 'Reverting', 'Conflict') })
        $pendingActions = @($session.Actions | Where-Object { $_.Status -in @('Prepared', 'IntentSaved', 'Applying', 'RecoveryPending', 'Reverting') })
        if ($activeActions.Count -eq 0 -and $pendingActions.Count -eq 0) {
            $session.Status = 'NotApplied'
        }
        elseif ($activeActions.Count -gt 0 -or $pendingActions.Count -gt 0) {
            $session.Status = 'RecoveryPending'
        }
    }
    if ($changed) { Save-Journal }
}

function Import-FrameCapture {
    param([Parameter(Mandatory = $true)][string]$Path)
    $rows = @(Import-Csv -LiteralPath $Path -ErrorAction Stop)
    if ($rows.Count -lt 10) {
        throw 'A captura precisa conter ao menos 10 quadros para comparação.'
    }

    $columns = @($rows[0].PSObject.Properties.Name)
    $frameColumn = @($columns | Where-Object { $_ -match '(?i)^(MsBetweenPresents|MsBetweenDisplayChange|FrameTime|frametime|MsBetweenDisplayRefreshes)$' } | Select-Object -First 1)
    if ($frameColumn.Count -eq 0) {
        throw 'Não encontrei uma coluna de tempo entre quadros reconhecida no CSV.'
    }
    $columnName = $frameColumn[0]
    $frameTimes = @(
        foreach ($row in $rows) {
            $value = 0.0
            $raw = [string]$row.$columnName
            if ([double]::TryParse($raw, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$value) -and $value -gt 0 -and $value -lt 1000) {
                $value
            }
        }
    ) | Sort-Object
    if ($frameTimes.Count -lt 10) {
        throw 'A coluna de tempo de quadro não contém valores numéricos suficientes.'
    }

    $mean = ($frameTimes | Measure-Object -Average).Average
    $slowCount = [math]::Max(1, [math]::Ceiling($frameTimes.Count * 0.01))
    $slowFrames = @($frameTimes | Select-Object -Last $slowCount)
    $slowMean = ($slowFrames | Measure-Object -Average).Average
    $p95Index = [math]::Min($frameTimes.Count - 1, [math]::Ceiling($frameTimes.Count * 0.95) - 1)
    $p99Index = [math]::Min($frameTimes.Count - 1, [math]::Ceiling($frameTimes.Count * 0.99) - 1)

    return [pscustomobject]@{
        Path = $Path
        Column = $columnName
        Frames = $frameTimes.Count
        AverageFps = 1000 / $mean
        OnePercentLow = 1000 / $slowMean
        P95FrameTimeMs = $frameTimes[$p95Index]
        P99FrameTimeMs = $frameTimes[$p99Index]
    }
}

function Update-PerformanceView {
    $lines = @('Importe as duas capturas para comparar.')
    if ($script:ImportedBefore) {
        $lines += 'Antes: ' + (Split-Path -Leaf $script:ImportedBefore.Path)
        $lines += ('  {0:N1} FPS médio · {1:N1} FPS 1% low · P99 {2:N2} ms · {3} quadros' -f $script:ImportedBefore.AverageFps, $script:ImportedBefore.OnePercentLow, $script:ImportedBefore.P99FrameTimeMs, $script:ImportedBefore.Frames)
    }
    if ($script:ImportedAfter) {
        $lines += 'Depois: ' + (Split-Path -Leaf $script:ImportedAfter.Path)
        $lines += ('  {0:N1} FPS médio · {1:N1} FPS 1% low · P99 {2:N2} ms · {3} quadros' -f $script:ImportedAfter.AverageFps, $script:ImportedAfter.OnePercentLow, $script:ImportedAfter.P99FrameTimeMs, $script:ImportedAfter.Frames)
    }
    if ($script:ImportedBefore -and $script:ImportedAfter) {
        $fpsDelta = $script:ImportedAfter.AverageFps - $script:ImportedBefore.AverageFps
        $lowDelta = $script:ImportedAfter.OnePercentLow - $script:ImportedBefore.OnePercentLow
        $lines += ('Diferença: {0:+0.0;-0.0;0.0} FPS médio · {1:+0.0;-0.0;0.0} FPS 1% low.' -f $fpsDelta, $lowDelta)
        $lines += 'A comparação não mede a variação entre várias rodadas. Verifique se as capturas usaram a mesma cena e as mesmas configurações.'
    }
    (Get-Ui 'PerformanceSummary').Text = $lines -join [Environment]::NewLine
}

function Show-OpenDialog {
    $dialog = [Microsoft.Win32.OpenFileDialog]::new()
    $dialog.Filter = 'CSV de benchmark (*.csv)|*.csv|Todos os arquivos (*.*)|*.*'
    $dialog.Multiselect = $false
    if ($dialog.ShowDialog($script:Window)) { return $dialog.FileName }
    return $null
}

function Initialize-Window {
    $profileCombo = Get-Ui 'ProfileCombo'
    foreach ($profile in $script:ProfileDefinitions) {
        $profileCombo.Items.Add($profile.Name) | Out-Null
    }
    $profileCombo.SelectedIndex = 0
    Update-ProfileActions

    $session = Get-Ui 'MainTab'
    (Get-Ui 'RefreshInventoryButton').Add_Click({ Start-InventoryScan })
    $profileCombo.Add_SelectionChanged({ Update-ProfileActions })
    (Get-Ui 'PreviewButton').Add_Click({
        try {
            $script:PreviewPlan = New-PreviewPlan
            Update-PreviewText -Plan $script:PreviewPlan
            Set-GlobalStatus ('Prévia atualizada. ' + $script:PreviewPlan.Items.Count + ' alteração(ões) elegível(is).')
        }
        catch {
            $script:PreviewPlan = $null
            (Get-Ui 'PreviewSummary').Text = $_.Exception.Message
            Set-GlobalStatus 'Não foi possível montar a prévia.'
        }
    })
    (Get-Ui 'ApplyButton').Add_Click({
        try {
            if (-not $script:PreviewPlan) {
                throw 'Crie uma prévia antes de aplicar.'
            }
            if ($script:PreviewPlan.Items.Count -eq 0) {
                throw 'A prévia não contém mudanças.'
            }
            $answer = [System.Windows.MessageBox]::Show(
                'A prévia foi conferida? O Windows vai solicitar autorização para criar ou localizar um ponto de restauração antes de aplicar as mudanças.',
                'Confirmar aplicação',
                'YesNo',
                'Question'
            )
            if ($answer -eq [System.Windows.MessageBoxResult]::Yes) {
                Apply-OptimizerPlan -Plan $script:PreviewPlan
            }
        }
        catch {
            [System.Windows.MessageBox]::Show($_.Exception.Message, 'Não foi possível aplicar', 'OK', 'Warning') | Out-Null
            Set-GlobalStatus 'A aplicação foi interrompida antes de uma mudança confirmada.'
        }
    })

    (Get-Ui 'HistoryList').Add_SelectionChanged({
        Update-HistoryDetails
        $selected = (Get-Ui 'HistoryList').SelectedItem
        $selectedSession = if ($selected) { $selected.Tag } else { $null }
        $canUndo = $script:JournalWritable -and $selectedSession -and $selectedSession.Status -in @('Verified', 'RecoveryPending')
        (Get-Ui 'UndoSessionButton').IsEnabled = [bool]$canUndo
    })
    (Get-Ui 'UndoSessionButton').Add_Click({
        $selected = (Get-Ui 'HistoryList').SelectedItem
        if (-not $selected) { return }
        $sessionToUndo = $selected.Tag
        $answer = [System.Windows.MessageBox]::Show(
            ('Desfazer os ajustes ainda atribuíveis a esta sessão?' + [Environment]::NewLine + 'O estado atual será conferido antes de cada reversão.'),
            'Confirmar reversão',
            'YesNo',
            'Warning'
        )
        if ($answer -eq [System.Windows.MessageBoxResult]::Yes) {
            try {
                $result = Undo-OptimizerSession -Session $sessionToUndo
                Set-GlobalStatus $result.Message
            }
            catch {
                [System.Windows.MessageBox]::Show($_.Exception.Message, 'Não foi possível desfazer', 'OK', 'Warning') | Out-Null
                Set-GlobalStatus 'O desfazer foi interrompido. Consulte os detalhes em Recuperação.'
            }
        }
    })
    (Get-Ui 'OpenRestoreButton').Add_Click({
        $restoreExe = Join-Path (Join-Path $env:SystemRoot 'System32') 'rstrui.exe'
        if (Test-Path -LiteralPath $restoreExe) {
            Start-Process -FilePath $restoreExe
        }
        else {
            [System.Windows.MessageBox]::Show('A Restauração do Sistema não foi encontrada neste Windows.', 'Recurso indisponível', 'OK', 'Warning') | Out-Null
        }
    })
    (Get-Ui 'OpenProtectionButton').Add_Click({
        Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\SystemPropertiesProtection.exe')
    })

    (Get-Ui 'ImportBeforeButton').Add_Click({
        try {
            $path = Show-OpenDialog
            if ($path) {
                $script:ImportedBefore = Import-FrameCapture -Path $path
                Update-PerformanceView
            }
        }
        catch {
            [System.Windows.MessageBox]::Show($_.Exception.Message, 'Captura não reconhecida', 'OK', 'Warning') | Out-Null
        }
    })
    (Get-Ui 'ImportAfterButton').Add_Click({
        try {
            $path = Show-OpenDialog
            if ($path) {
                $script:ImportedAfter = Import-FrameCapture -Path $path
                Update-PerformanceView
            }
        }
        catch {
            [System.Windows.MessageBox]::Show($_.Exception.Message, 'Captura não reconhecida', 'OK', 'Warning') | Out-Null
        }
    })

    if (-not $script:JournalWritable) {
        (Get-Ui 'ApplyButton').IsEnabled = $false
        (Get-Ui 'UndoSessionButton').IsEnabled = $false
        (Get-Ui 'RestoreStatusText').Text = 'O histórico está indisponível. Diagnósticos permanecem liberados; aplicação e desfazer foram bloqueados.'
    }
    else {
        Reconcile-PendingSessions
    }
    Update-HistoryView
    Start-InventoryScan
}

function Format-Bytes {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return '—' }
    $number = 0.0
    if (-not [double]::TryParse([string]$Value, [ref]$number)) { return '—' }
    if ($number -lt 0) { return '—' }
    $units = @('B', 'KB', 'MB', 'GB', 'TB')
    $index = 0
    while ($number -ge 1024 -and $index -lt ($units.Length - 1)) {
        $number = $number / 1024
        $index++
    }
    return ('{0:N1} {1}' -f $number, $units[$index])
}

Initialize-Window
$null = $script:Window.ShowDialog()
