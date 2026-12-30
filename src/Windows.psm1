# Everything that talks to Windows. No rules here.
Set-StrictMode -Version Latest

$deviceChangeSource = 'MonitorAudioKeeper.DeviceChange'
$internalPanelTechnologies = 6, 11, 13, 2147483648

function Initialize-AudioApi {
    Add-Type -TypeDefinition (Get-Content -Path (Join-Path $PSScriptRoot 'AudioOutputs.cs') -Raw)
}

function Get-ActiveOutputId { return [AudioOutputs]::GetActiveIds() }

function Get-SelectedOutputId {
    # Windows raises an error when the computer has no output at all.
    try { return [AudioOutputs]::GetSelectedId() }
    catch { return $null }
}

function Select-Output {
    param([string] $OutputId)
    [AudioOutputs]::Select($OutputId)
}

function Get-OutputName {
    param([string] $OutputId)
    return (Get-PnpDevice -InstanceId "SWD\MMDEVAPI\$OutputId" -ErrorAction Stop).FriendlyName
}

function Get-ExternalMonitor {
    $internalPanels = @(Get-CimInstance -Namespace 'root\wmi' -ClassName 'WmiMonitorConnectionParams' -ErrorAction SilentlyContinue |
        Where-Object { $internalPanelTechnologies -contains $_.VideoOutputTechnology } |
        ForEach-Object { $_.InstanceName })

    Get-CimInstance -Namespace 'root\wmi' -ClassName 'WmiMonitorID' -ErrorAction SilentlyContinue |
        Where-Object { $_.Active -and $_.UserFriendlyName -and $internalPanels -notcontains $_.InstanceName } |
        ForEach-Object {
            [pscustomobject]@{
                Name         = (-join [char[]]($_.UserFriendlyName -ne 0)).Trim()
                InstanceName = $_.InstanceName
            }
        }
}

function Get-MonitorConnection {
    param([string] $MonitorName)
    return @(Get-ExternalMonitor | Where-Object { $_.Name -eq $MonitorName } | ForEach-Object { $_.InstanceName })
}

function Get-MonitorOutputName {
    # -IncludeAbsent also returns outputs that Windows remembers but that are missing now.
    param([string] $MonitorName, [switch] $IncludeAbsent)
    return @(Get-PnpDevice -Class 'AudioEndpoint' -PresentOnly:(-not $IncludeAbsent) -ErrorAction SilentlyContinue |
        Where-Object { $_.FriendlyName -like "$MonitorName*" } |
        ForEach-Object { $_.FriendlyName })
}

function Get-DisplayAudioDevice {
    param([string] $AdapterName)
    return @(Get-PnpDevice -Class 'MEDIA' -PresentOnly -ErrorAction SilentlyContinue |
        Where-Object { $_.FriendlyName -eq $AdapterName } |
        ForEach-Object { $_.InstanceId })
}

function Restart-Device {
    param([string[]] $InstanceIds)
    foreach ($instanceId in $InstanceIds) {
        & pnputil.exe /restart-device $instanceId | Out-Null
    }
}

function Register-DeviceChange {
    Register-CimIndicationEvent -ClassName 'Win32_DeviceChangeEvent' -SourceIdentifier $deviceChangeSource
}

function Wait-DeviceChange {
    param([int] $LimitSeconds)
    Wait-Event -SourceIdentifier $deviceChangeSource -Timeout $LimitSeconds | Out-Null
    Start-Sleep -Seconds 1
    Remove-Event -SourceIdentifier $deviceChangeSource -ErrorAction SilentlyContinue
}

function Test-Administrator {
    $currentPrincipal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    return $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Register-BackgroundTask {
    param([string] $Name, [string] $ScriptPath, [string] $ScriptAction, [switch] $InUserSession)

    if ($InUserSession) {
        $usersGroupSid = 'S-1-5-32-545'
        $taskTrigger = New-ScheduledTaskTrigger -AtLogOn
        $taskPrincipal = New-ScheduledTaskPrincipal -GroupId $usersGroupSid -RunLevel Highest
    }
    else {
        $taskTrigger = New-ScheduledTaskTrigger -AtStartup
        $taskPrincipal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    }
    $taskDefinition = @{
        TaskName  = $Name
        Action    = New-ScheduledTaskAction -Execute 'conhost.exe' `
            -Argument "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`" -Action $ScriptAction"
        Trigger   = $taskTrigger
        Principal = $taskPrincipal
        Settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
            -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
    }
    Register-ScheduledTask @taskDefinition | Out-Null
    Start-ScheduledTask -TaskName $Name
}

function Get-BackgroundTask {
    # The Task Scheduler object is used because Get-ScheduledTask failed with "The parameter is incorrect" on a real computer.
    param([string[]] $Names)
    $taskService = New-Object -ComObject 'Schedule.Service'
    $taskService.Connect()
    return @($taskService.GetFolder('\').GetTasks(1) | Where-Object { $Names -contains $_.Name })
}

function Unregister-BackgroundTask {
    param([string[]] $Names, [string] $ScriptPath)
    $taskService = New-Object -ComObject 'Schedule.Service'
    $taskService.Connect()
    foreach ($backgroundTask in Get-BackgroundTask -Names $Names) {
        $backgroundTask.Stop(0)
        $taskService.GetFolder('\').DeleteTask($backgroundTask.Name, 0)
    }
    Get-CimInstance -ClassName 'Win32_Process' -Filter "Name = 'powershell.exe'" |
        Where-Object { $_.CommandLine -like "*$ScriptPath*" } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

function Get-BackgroundTaskState {
    param([string[]] $Names)
    $runningState = 4
    $backgroundTasks = Get-BackgroundTask -Names $Names
    foreach ($taskName in $Names) {
        $isRunning = @($backgroundTasks | Where-Object { $_.Name -eq $taskName -and $_.State -eq $runningState }).Count -gt 0
        "${taskName}: $(if ($isRunning) { 'Running' } else { 'NOT RUNNING' })"
    }
}

Export-ModuleMember -Function *-*
