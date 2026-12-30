<#
.SYNOPSIS
    Brings a monitor's audio output back when Windows loses it after the monitor is turned off and on,
    and keeps the output the user had chosen.
.PARAMETER Action
    Install, Uninstall and Restore are for the user and need administrator rights.
    Watch (SYSTEM account) and Select (user session) are run by scheduled tasks.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('Install', 'Uninstall', 'Restore', 'Watch', 'Select')]
    [string] $Action
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'Domain.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'Windows.psm1') -Force

$sourceFiles = 'MonitorAudioKeeper.ps1', 'Domain.psm1', 'Windows.psm1', 'AudioOutputs.cs'
$watchTaskName = 'MonitorAudioKeeper - restore output'
$selectTaskName = 'MonitorAudioKeeper - keep selection'
$installFolder = Join-Path $env:ProgramFiles 'MonitorAudioKeeper'
$installedScript = Join-Path $installFolder 'MonitorAudioKeeper.ps1'
$settingsFile = Join-Path $installFolder 'settings.json'
$logFile = if ($Action -eq 'Select') { Join-Path $env:LOCALAPPDATA 'MonitorAudioKeeper.log' } else { Join-Path $installFolder 'MonitorAudioKeeper.log' }

$checkIntervalSeconds = 15
$naturalReturnSeconds = 8
$restoreLimitSeconds = 30
$maximumAttempts = 2
$selectionCheckSeconds = 1

function Write-Log {
    param([string] $Message)
    Add-Content -Path $logFile -Encoding UTF8 -Value "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message"
}

function Read-Settings {
    return Get-Content -Path $settingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
}

function Save-Settings {
    param([pscustomobject] $Settings)
    $Settings | ConvertTo-Json | Set-Content -Path $settingsFile -Encoding UTF8
}

function Find-MonitorSettings {
    $candidates = @(
        foreach ($monitorName in @(Get-ExternalMonitor | ForEach-Object { $_.Name } | Sort-Object -Unique)) {
            $adapterNames = @(Get-MonitorOutputName -MonitorName $monitorName -IncludeAbsent |
                ForEach-Object { Get-AdapterName -OutputName $_ } | Sort-Object -Unique |
                Where-Object { @(Get-DisplayAudioDevice -AdapterName $_).Count -gt 0 })
            if ($adapterNames.Count -gt 0) {
                [pscustomobject]@{ MonitorName = $monitorName; AdapterName = $adapterNames[0]; PowerSignal = $null }
            }
        }
    )

    if ($candidates.Count -eq 0) {
        throw 'No external monitor with an audio output was found. Turn the monitor on, play some sound through it and try again.'
    }
    if ($candidates.Count -eq 1) { return $candidates[0] }

    Write-Host 'More than one monitor has audio:'
    for ($candidateNumber = 1; $candidateNumber -le $candidates.Count; $candidateNumber++) {
        Write-Host "  $candidateNumber. $($candidates[$candidateNumber - 1].MonitorName)"
    }
    do {
        $answeredNumber = 0
        $isNumber = [int]::TryParse((Read-Host 'Number of the monitor to look after'), [ref] $answeredNumber)
    } until ($isNumber -and $answeredNumber -ge 1 -and $answeredNumber -le $candidates.Count)
    return $candidates[$answeredNumber - 1]
}

function Test-MonitorOutput {
    param([pscustomobject] $Settings)
    return @(Get-MonitorOutputName -MonitorName $Settings.MonitorName).Count -gt 0
}

function Wait-MonitorOutput {
    param([pscustomobject] $Settings, [int] $LimitSeconds)
    $deadline = (Get-Date).AddSeconds($LimitSeconds)
    while (-not (Test-MonitorOutput -Settings $Settings)) {
        if ((Get-Date) -ge $deadline) { return $false }
        Start-Sleep -Milliseconds 500
    }
    return $true
}

function Restore-MonitorOutput {
    param([pscustomobject] $Settings)
    Restart-Device -InstanceIds (Get-DisplayAudioDevice -AdapterName $Settings.AdapterName)
    return Wait-MonitorOutput -Settings $Settings -LimitSeconds $restoreLimitSeconds
}

function Watch-MonitorOutput {
    $settings = Read-Settings
    $signalLearner = New-SignalLearner
    $attemptCount = 0
    Register-DeviceChange
    Write-Log "Watching '$($settings.MonitorName)' on '$($settings.AdapterName)'."

    while ($true) {
        try {
            $connectionCount = Get-ConnectionCount -InstanceNames (Get-MonitorConnection -MonitorName $settings.MonitorName)
            $learnedSignal = Update-SignalLearner -Learner $signalLearner -CurrentCount $connectionCount
            if ($learnedSignal -and ($null -eq $settings.PowerSignal -or
                    $learnedSignal.Code -ne $settings.PowerSignal.Code -or $learnedSignal.Count -ne $settings.PowerSignal.Count)) {
                $settings.PowerSignal = $learnedSignal
                Save-Settings -Settings $settings
                Write-Log "Learned how this monitor reports power: $($learnedSignal.Code) x$($learnedSignal.Count)."
            }

            $isPowered = $settings.PowerSignal -and (Test-PowerSignal -PowerSignal $settings.PowerSignal -CurrentCount $connectionCount)
            if (-not $isPowered -or (Test-MonitorOutput -Settings $settings)) {
                $attemptCount = 0
            }
            elseif ($attemptCount -lt $maximumAttempts) {
                $hasReturnedAlone = Wait-MonitorOutput -Settings $settings -LimitSeconds $naturalReturnSeconds
                $connectionCount = Get-ConnectionCount -InstanceNames (Get-MonitorConnection -MonitorName $settings.MonitorName)
                if (-not $hasReturnedAlone -and (Test-PowerSignal -PowerSignal $settings.PowerSignal -CurrentCount $connectionCount)) {
                    $attemptCount++
                    $restoreResult = if (Restore-MonitorOutput -Settings $settings) { 'worked' } else { 'failed' }
                    Write-Log "Monitor on without audio output. Restore attempt ${attemptCount}: $restoreResult."
                }
            }
        }
        catch {
            Write-Log "Error: $($_.Exception.Message)"
        }
        Wait-DeviceChange -LimitSeconds $checkIntervalSeconds
    }
}

function Watch-Selection {
    Initialize-AudioApi
    $settings = Read-Settings
    $settingsTime = (Get-Item -Path $settingsFile).LastWriteTimeUtc
    $outputNames = @{}
    $selectionState = $null
    $lastError = $null
    Write-Log 'Following the selected output.'

    while ($true) {
        try {
            $currentSettingsTime = (Get-Item -Path $settingsFile).LastWriteTimeUtc
            if ($currentSettingsTime -ne $settingsTime) {
                $settings = Read-Settings
                $settingsTime = $currentSettingsTime
            }

            # Until the power signal is learned, the monitor is taken as on and nothing is changed.
            $isPowered = $true
            if ($settings.PowerSignal) {
                $connectionCount = Get-ConnectionCount -InstanceNames (Get-MonitorConnection -MonitorName $settings.MonitorName)
                $isPowered = Test-PowerSignal -PowerSignal $settings.PowerSignal -CurrentCount $connectionCount
            }
            if (-not $selectionState) { $selectionState = New-SelectionState -IsPowered $isPowered -Now (Get-Date) }

            $activeOutputs = @(Get-ActiveOutputId)
            $selectedOutput = Get-SelectedOutputId
            foreach ($outputId in @($activeOutputs) + $selectedOutput | Where-Object { $_ -and -not $outputNames.ContainsKey($_) }) {
                $outputNames[$outputId] = Get-OutputName -OutputId $outputId
            }

            $decision = Update-SelectionState -State $selectionState -IsPowered $isPowered -ActiveOutputs $activeOutputs `
                -SelectedOutput $selectedOutput -OutputNames $outputNames -MonitorName $settings.MonitorName -Now (Get-Date)
            if ($decision.OutputToSelect) { Select-Output -OutputId $decision.OutputToSelect }
            foreach ($message in $decision.Messages) { Write-Log $message }
            $lastError = $null
        }
        catch {
            # Brief errors are expected while the audio device restarts, so each one is logged once.
            if ($_.Exception.Message -ne $lastError) {
                $lastError = $_.Exception.Message
                Write-Log "Error: $lastError"
            }
        }
        Start-Sleep -Seconds $selectionCheckSeconds
    }
}

function Assert-Administrator {
    if (-not (Test-Administrator)) { throw 'Administrator rights are needed.' }
}

function Uninstall-Keeper {
    Unregister-BackgroundTask -Names $watchTaskName, $selectTaskName -ScriptPath $installedScript
    if (Test-Path -Path $installFolder) { Remove-Item -Path $installFolder -Recurse -Force }
}

function Install-Keeper {
    if ($PSScriptRoot -eq $installFolder) { throw 'Run the installer from the downloaded folder.' }
    $settings = Find-MonitorSettings
    Write-Host "Monitor: $($settings.MonitorName)"
    Write-Host "Audio device: $($settings.AdapterName)"
    $isIntel = @(Get-DisplayAudioDevice -AdapterName $settings.AdapterName) -match 'VEN_8086'
    if (-not $isIntel) { Write-Warning 'Only Intel display audio has been tested. This device may work, with no guarantee.' }

    Uninstall-Keeper
    New-Item -Path $installFolder -ItemType Directory -Force | Out-Null
    foreach ($sourceFile in $sourceFiles) { Copy-Item -Path (Join-Path $PSScriptRoot $sourceFile) -Destination $installFolder }
    Save-Settings -Settings $settings

    if (-not (Test-MonitorOutput -Settings $settings)) {
        Write-Host 'The audio output is missing now. Restoring it...'
        if (-not (Restore-MonitorOutput -Settings $settings)) { Write-Warning 'The audio output did not come back.' }
    }

    Register-BackgroundTask -Name $watchTaskName -ScriptPath $installedScript -ScriptAction 'Watch'
    Register-BackgroundTask -Name $selectTaskName -ScriptPath $installedScript -ScriptAction 'Select' -InUserSession
    Start-Sleep -Seconds 5
    Get-BackgroundTaskState -Names $watchTaskName, $selectTaskName | ForEach-Object { Write-Host $_ }
    Write-Host ''
    Write-Host 'Installed. Now turn the monitor off, wait 30 seconds and turn it on once, so that its power signal can be learned.'
}

function Restore-Now {
    $settings = if (Test-Path -Path $settingsFile) { Read-Settings } else { Find-MonitorSettings }
    if (Test-MonitorOutput -Settings $settings) { Write-Host 'The audio output is already there. Nothing was changed.' }
    elseif (Restore-MonitorOutput -Settings $settings) { Write-Host 'The audio output is back.' }
    else { Write-Warning 'The audio output did not come back.' }
}

switch ($Action) {
    'Install' { Assert-Administrator; Install-Keeper }
    'Uninstall' { Assert-Administrator; Uninstall-Keeper; Write-Host 'Uninstalled.' }
    'Restore' { Assert-Administrator; Restore-Now }
    'Watch' { Watch-MonitorOutput }
    'Select' { Watch-Selection }
}
