# Rules only: no access to Windows, files or the clock.
Set-StrictMode -Version Latest

$powerOffTransitionSeconds = 30
$powerOnTransitionSeconds = 45
$returnedOutputSeconds = 10
$userChoiceSeconds = 10

function Get-AdapterName {
    # 'U32J59x -2 (3- HD Audio Driver for Display Audio)' -> 'HD Audio Driver for Display Audio'
    param([string] $OutputName)
    if ($OutputName -match '^[^(]*\((?:\d+- ?)?(?<adapter>.+)\)$') { return $Matches['adapter'] }
    return $null
}

function Get-ConnectionCode {
    # 'DISPLAY\SAM0F35\4&2c70a78c&0&UID45383_0' -> 'SAM0F35'
    param([string] $InstanceName)
    return $InstanceName.Split('\')[1]
}

function Get-ConnectionCount {
    param([string[]] $InstanceNames)
    $connectionCount = @{}
    foreach ($instanceName in $InstanceNames) {
        $connectionCode = Get-ConnectionCode -InstanceName $instanceName
        $connectionCount[$connectionCode] = 1 + [int]$connectionCount[$connectionCode]
    }
    return $connectionCount
}

function New-SignalLearner {
    return [pscustomobject]@{ PreviousCount = $null; DroppedCodes = @() }
}

function Update-SignalLearner {
    # The power signal is the connection that drops and later returns. Several returning
    # together (a dock being reconnected) say nothing about the monitor's own power.
    param([pscustomobject] $Learner, [hashtable] $CurrentCount)

    $previousCount = $Learner.PreviousCount
    $Learner.PreviousCount = $CurrentCount
    if ($null -eq $previousCount) { return $null }

    $returnedCodes = @()
    foreach ($connectionCode in @(@($previousCount.Keys) + @($CurrentCount.Keys) | Sort-Object -Unique)) {
        $before = [int]$previousCount[$connectionCode]
        $now = [int]$CurrentCount[$connectionCode]
        if ($now -lt $before) { $Learner.DroppedCodes = @($Learner.DroppedCodes) + $connectionCode }
        if ($now -gt $before -and $Learner.DroppedCodes -contains $connectionCode) { $returnedCodes += $connectionCode }
    }
    $Learner.DroppedCodes = @($Learner.DroppedCodes | Where-Object { $returnedCodes -notcontains $_ } | Sort-Object -Unique)

    if ($returnedCodes.Count -ne 1) { return $null }
    return [pscustomobject]@{ Code = $returnedCodes[0]; Count = $CurrentCount[$returnedCodes[0]] }
}

function Test-PowerSignal {
    param([pscustomobject] $PowerSignal, [hashtable] $CurrentCount)
    return [int]$CurrentCount[$PowerSignal.Code] -ge $PowerSignal.Count
}

function New-SelectionState {
    param([bool] $IsPowered, [datetime] $Now)
    return [pscustomobject]@{
        IsPowered          = $IsPowered
        LastPowerReading   = $IsPowered
        ChosenOutput       = $null
        ExpectedOutput     = $null
        LastOtherOutput    = $null
        SelectionChangedAt = $null
        TransitionEnd      = $Now
        OutputsWhileOff    = @()
        IsAwaitingOutput   = $false
    }
}

function Get-DesiredOutput {
    param(
        [pscustomobject] $State,
        [string] $SelectedOutput,
        [string[]] $MonitorOutputs,
        [string[]] $ReturnedOutputs,
        [string[]] $OtherOutputs,
        [bool] $IsMonitorChosen
    )
    if ($State.ChosenOutput -and -not $IsMonitorChosen -and $OtherOutputs -contains $State.ChosenOutput) { return $State.ChosenOutput }

    if ($State.IsPowered) {
        if (-not $IsMonitorChosen -or $ReturnedOutputs.Count -eq 0 -or $ReturnedOutputs -contains $SelectedOutput) { return $SelectedOutput }
        return $ReturnedOutputs[0]
    }

    if ($MonitorOutputs -notcontains $SelectedOutput -or $OtherOutputs.Count -eq 0) { return $SelectedOutput }
    if ($OtherOutputs -contains $State.LastOtherOutput) { return $State.LastOtherOutput }
    return $OtherOutputs[0]
}

function Update-SelectionState {
    # Returns the output to select, if any, and the messages for the log.
    param(
        [pscustomobject] $State,
        [bool] $IsPowered,
        [string[]] $ActiveOutputs,
        [string] $SelectedOutput,
        [hashtable] $OutputNames,
        [string] $MonitorName,
        [datetime] $Now
    )
    $messages = @()
    $outputToSelect = $null

    # Two equal readings are needed before the power state changes.
    $isConfirmed = $IsPowered -eq $State.LastPowerReading
    $State.LastPowerReading = $IsPowered
    if ($isConfirmed -and $IsPowered -ne $State.IsPowered) {
        $State.IsPowered = $IsPowered
        $State.IsAwaitingOutput = $IsPowered
        $transitionSeconds = if ($IsPowered) { $powerOnTransitionSeconds } else { $powerOffTransitionSeconds }
        $State.TransitionEnd = $Now.AddSeconds($transitionSeconds)
        $powerName = if ($IsPowered) { 'on' } else { 'off' }
        $chosenName = if ($State.ChosenOutput) { $OutputNames[$State.ChosenOutput] } else { 'none' }
        $messages += "Monitor $powerName. Remembered output: $chosenName."
    }

    $activeOutputs = @($ActiveOutputs | Where-Object { $_ })
    if (-not $State.IsPowered) { $State.OutputsWhileOff = $activeOutputs }

    if ($SelectedOutput) {
        $isMonitorOutput = { param($OutputId) $OutputNames[$OutputId] -like "*$MonitorName*" }
        $monitorOutputs = @($activeOutputs | Where-Object { & $isMonitorOutput $_ })
        $otherOutputs = @($activeOutputs | Where-Object { $monitorOutputs -notcontains $_ })
        # An output that already existed while the monitor was off belongs to its other cable.
        $returnedOutputs = @($monitorOutputs | Where-Object { $State.OutputsWhileOff -notcontains $_ })
        $isMonitorChosen = [bool]$State.ChosenOutput -and (& $isMonitorOutput $State.ChosenOutput)

        if ($otherOutputs -contains $SelectedOutput) { $State.LastOtherOutput = $SelectedOutput }
        if (-not $State.ExpectedOutput) { $State.ExpectedOutput = $SelectedOutput }

        if ($State.IsAwaitingOutput -and $returnedOutputs.Count -gt 0) {
            $State.IsAwaitingOutput = $false
            $shortenedEnd = $Now.AddSeconds($returnedOutputSeconds)
            if ($shortenedEnd -lt $State.TransitionEnd) { $State.TransitionEnd = $shortenedEnd }
        }

        if ($Now -lt $State.TransitionEnd) {
            $desiredOutput = Get-DesiredOutput -State $State -SelectedOutput $SelectedOutput -MonitorOutputs $monitorOutputs `
                -ReturnedOutputs $returnedOutputs -OtherOutputs $otherOutputs -IsMonitorChosen $isMonitorChosen
            if ($desiredOutput -ne $SelectedOutput) {
                $outputToSelect = $desiredOutput
                $messages += "Output changed from '$($OutputNames[$SelectedOutput])' to '$($OutputNames[$desiredOutput])'."
            }
            $State.ExpectedOutput = $desiredOutput
            $State.SelectionChangedAt = $null
        }
        elseif ($SelectedOutput -ne $State.ExpectedOutput) {
            # Only a lasting change is the user's: Windows switches outputs before it reports the monitor as off.
            if (-not $State.SelectionChangedAt) { $State.SelectionChangedAt = $Now }
            if (($Now - $State.SelectionChangedAt).TotalSeconds -ge $userChoiceSeconds) {
                $State.ExpectedOutput = $SelectedOutput
                $State.ChosenOutput = $SelectedOutput
                $State.SelectionChangedAt = $null
                $messages += "User choice: $($OutputNames[$SelectedOutput])."
            }
        }
        else {
            $State.SelectionChangedAt = $null
            if (-not $State.ChosenOutput -and $State.IsPowered) { $State.ChosenOutput = $SelectedOutput }
        }
    }

    return [pscustomobject]@{ OutputToSelect = $outputToSelect; Messages = $messages }
}

Export-ModuleMember -Function Get-AdapterName, Get-ConnectionCount, New-SignalLearner, Update-SignalLearner,
    Test-PowerSignal, New-SelectionState, Update-SelectionState
