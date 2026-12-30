# irm https://raw.githubusercontent.com/gnunes76/monitor-audio-keeper/main/install.ps1 | iex
# Downloads the repository to a temporary folder and runs the chosen action as administrator.
param(
    [ValidateSet('Install', 'Uninstall', 'Restore')]
    [string] $Action = 'Install'
)

& {
    param([string] $ChosenAction)
    Set-StrictMode -Version Latest
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $repositoryArchive = 'https://github.com/gnunes76/monitor-audio-keeper/archive/refs/heads/main.zip'
    $downloadFolder = Join-Path ([IO.Path]::GetTempPath()) 'monitor-audio-keeper'
    $archiveFile = Join-Path $downloadFolder 'main.zip'

    if (Test-Path -Path $downloadFolder) { Remove-Item -Path $downloadFolder -Recurse -Force }
    New-Item -Path $downloadFolder -ItemType Directory | Out-Null

    Write-Host 'Downloading monitor-audio-keeper...'
    Invoke-WebRequest -Uri $repositoryArchive -OutFile $archiveFile -UseBasicParsing
    Expand-Archive -Path $archiveFile -DestinationPath $downloadFolder

    $keeperScript = Join-Path $downloadFolder 'monitor-audio-keeper-main\src\MonitorAudioKeeper.ps1'
    Write-Host 'Accept the administrator prompt. The result appears in the new window.'
    Start-Process -FilePath 'powershell.exe' -Verb RunAs `
        -ArgumentList "-NoProfile -NoExit -ExecutionPolicy Bypass -File `"$keeperScript`" -Action $ChosenAction"
} -ChosenAction $Action
