# No dependencies: run it with "powershell -File tests\Run-Tests.ps1".
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$sourceFolder = Join-Path (Split-Path $PSScriptRoot) 'src'
Import-Module (Join-Path $sourceFolder 'Domain.psm1') -Force

$script:failureCount = 0
function Assert-Equal {
    param([string] $Name, $Expected, $Actual)
    if ("$Expected" -eq "$Actual") { Write-Host "ok    $Name"; return }
    $script:failureCount++
    Write-Host "FAIL  $Name - expected '$Expected', got '$Actual'"
}

$outputNames = @{ DP = 'Screen -2 (3- Display Audio)'; HDMI = 'Screen (3- Display Audio)'; LAPTOP = 'Speakers (Realtek(R) Audio)'; PHONES = 'Headset (USB)' }

# Replays a timeline against the selection rules, one reading per second.
# Each step sets what Windows reports from that second on: power, active outputs and selected output.
function Invoke-Timeline {
    param([string] $InitialSelection, [string[]] $InitialOutputs, [object[]] $Steps, [int] $LastSecond = 330, [bool] $InitialPower = $true)
    $startTime = [datetime]'2026-01-01'
    $isPowered = $InitialPower
    $activeOutputs = $InitialOutputs
    $selectedOutput = $InitialSelection
    $selectionState = New-SelectionState -IsPowered $isPowered -Now $startTime
    $selectionTrail = @($selectedOutput)
    for ($second = 1; $second -le $LastSecond; $second++) {
        foreach ($step in $Steps | Where-Object { $_.At -eq $second }) {
            if ($step.ContainsKey('Power')) { $isPowered = $step.Power }
            if ($step.ContainsKey('Outputs')) { $activeOutputs = $step.Outputs }
            if ($step.ContainsKey('Selected')) { $selectedOutput = $step.Selected }
        }
        if ($activeOutputs -notcontains $selectedOutput) { $selectedOutput = $activeOutputs | Select-Object -First 1 }
        $decision = Update-SelectionState -State $selectionState -IsPowered $isPowered -ActiveOutputs $activeOutputs `
            -SelectedOutput $selectedOutput -OutputNames $outputNames -MonitorName 'Screen' -Now $startTime.AddSeconds($second)
        if ($decision.OutputToSelect) { $selectedOutput = $decision.OutputToSelect }
        $trailEntry = if ($selectedOutput) { $selectedOutput } else { 'NONE' }
        if ($selectionTrail[-1] -ne $trailEntry) { $selectionTrail += $trailEntry }
    }
    return $selectionTrail -join '>'
}

# Measured on real hardware: one cable drops, Windows moves the sound to the other cable of the
# turned off monitor, and the first cable comes back without audio until the device is restarted.
$monitorOff = @{ At = 100; Outputs = @('LAPTOP', 'PHONES') }, @{ At = 103; Power = $false }
$otherCableAppears = @{ At = 106; Outputs = @('HDMI', 'LAPTOP', 'PHONES') }
$otherCableTakesSound = @{ At = 106; Outputs = @('HDMI', 'LAPTOP', 'PHONES'); Selected = 'HDMI' }
$monitorOn = @{ At = 225; Power = $true }, @{ At = 229; Outputs = @('LAPTOP', 'PHONES') }, @{ At = 245; Outputs = @('DP', 'LAPTOP', 'PHONES'); Selected = 'DP' }
$allOutputs = 'DP', 'LAPTOP', 'PHONES'

Assert-Equal 'sound on the monitor: laptop while off, monitor when back' 'DP>LAPTOP>DP' (
    Invoke-Timeline 'DP' $allOutputs ($monitorOff + $otherCableTakesSound + $monitorOn))
Assert-Equal 'sound on the laptop stays on the laptop' 'LAPTOP' (
    Invoke-Timeline 'LAPTOP' $allOutputs ($monitorOff + $otherCableAppears + $monitorOn))
Assert-Equal 'choice made while the monitor is off is kept' 'DP>LAPTOP>PHONES' (
    Invoke-Timeline 'DP' $allOutputs ($monitorOff + $otherCableTakesSound + @{ At = 150; Selected = 'PHONES' } + $monitorOn))
Assert-Equal 'choice made soon after the monitor returns is kept' 'LAPTOP>DP' (
    Invoke-Timeline 'LAPTOP' $allOutputs ($monitorOff + $otherCableAppears + $monitorOn + @{ At = 258; Selected = 'DP' }))
Assert-Equal 'monitor turned on after the computer does not get overridden' 'LAPTOP>DP' (
    Invoke-Timeline 'LAPTOP' @('LAPTOP', 'PHONES') $monitorOn -InitialPower $false)
Assert-Equal 'desktop whose only output is the monitor' 'DP>NONE>DP' (
    Invoke-Timeline 'DP' @('DP') (@{ At = 100; Outputs = @() }, @{ At = 103; Power = $false }, @{ At = 225; Power = $true }, @{ At = 245; Outputs = @('DP') }))

Assert-Equal 'adapter name, numbered' 'HD Audio Driver for Display Audio' (Get-AdapterName 'U32J59x -2 (3- HD Audio Driver for Display Audio)')
Assert-Equal 'adapter name, nested parentheses' 'Intel(R) Display Audio' (Get-AdapterName 'Screen (Intel(R) Display Audio)')
Assert-Equal 'adapter name, absent' '' (Get-AdapterName 'Screen')

function Get-LearnedSignal {
    param([object[]] $Readings)
    $signalLearner = New-SignalLearner
    $learnedSignal = $null
    foreach ($reading in $Readings) {
        $newSignal = Update-SignalLearner -Learner $signalLearner -CurrentCount (Get-ConnectionCount -InstanceNames $reading)
        if ($newSignal) { $learnedSignal = $newSignal }
    }
    if ($learnedSignal) { return "$($learnedSignal.Code)x$($learnedSignal.Count)" }
}
$firstCable = 'DISPLAY\AAA0001\4&0&UID1_0'
$secondCable = 'DISPLAY\AAA0002\4&0&UID2_0'
$sameCodeCable = 'DISPLAY\AAA0001\4&0&UID2_0'
Assert-Equal 'learns the cable that drops and returns' 'AAA0001x1' (Get-LearnedSignal @(@($firstCable, $secondCable), @($secondCable), @($firstCable, $secondCable)))
Assert-Equal 'learns with a single cable' 'AAA0001x1' (Get-LearnedSignal @(@($firstCable), @(), @($firstCable)))
Assert-Equal 'learns when both cables share a code' 'AAA0001x2' (Get-LearnedSignal @(@($firstCable, $sameCodeCable), @($sameCodeCable), @($firstCable, $sameCodeCable)))
Assert-Equal 'a cable that never returns teaches nothing' '' (Get-LearnedSignal @(@($firstCable, $secondCable), @($firstCable), @($firstCable)))
Assert-Equal 'a dock reconnected teaches nothing' '' (Get-LearnedSignal @(@($firstCable, $secondCable), @(), @($firstCable, $secondCable)))
Assert-Equal 'power signal present' 'True' (Test-PowerSignal ([pscustomobject]@{ Code = 'AAA0001'; Count = 1 }) (Get-ConnectionCount $firstCable))
Assert-Equal 'power signal absent' 'False' (Test-PowerSignal ([pscustomobject]@{ Code = 'AAA0001'; Count = 1 }) (Get-ConnectionCount $secondCable))

Add-Type -TypeDefinition (Get-Content -Path (Join-Path $sourceFolder 'AudioOutputs.cs') -Raw)
Assert-Equal 'audio API compiles' 'AudioOutputs' ([AudioOutputs].Name)

Write-Host "`n$script:failureCount failure(s)"
exit $script:failureCount
