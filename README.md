# monitor-audio-keeper

[Português](README.pt-BR.md)

Brings your monitor's audio output back when Windows loses it after the monitor is turned off and on, and keeps the output you had chosen.

## Is this your problem?

- You turn the monitor off and on, the picture is back, but the monitor is no longer in the list of sound outputs.
- With the monitor off, the sound goes to the laptop and then disappears. This happens when the monitor is connected by two cables: one of them still looks connected, and Windows sends the sound to the monitor that is off.

## Support

| Display audio | Status |
|---|---|
| Intel | Supported |
| AMD, NVIDIA | Not tested, no guarantee. The installer warns you and continues. |

Tested on one computer so far: HP EliteBook 840 G9, HP USB-C Dock G5 and Samsung U32J590 (DisplayPort and HDMI), Windows 11. Hibernation, restart and PIP/PBP have not been tested yet. Reports from other computers are welcome.

Needs Windows 10 version 2004 or later, and administrator rights.

## Install

With the monitor on, open PowerShell and run:

```powershell
irm https://raw.githubusercontent.com/gnunes76/monitor-audio-keeper/main/install.ps1 | iex
```

1. Accept the administrator prompt.
2. In the new window, check that both tasks say `Running`.
3. Turn the monitor off, wait 30 seconds and turn it on once.

The last step teaches the tool how your monitor reports that it was turned off, which cannot be known beforehand. Full protection starts after it.

To remove everything:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/gnunes76/monitor-audio-keeper/main/install.ps1))) -Action Uninstall
```

To bring the output back by hand, use the same command with `-Action Restore`.

### Without the command

The command downloads this repository and runs it as administrator. If you would rather read the code first, download the repository, extract it and double-click **`Install.cmd`**. **`Uninstall.cmd`** and **`Restore.cmd`** do the other two actions.

## What it does

| When | Result |
|---|---|
| Monitor turned off, sound was on it | Sound goes to the last other output and stays there |
| Monitor turned on, sound was on it | Sound returns to the monitor |
| Monitor turned on, you were using another output | Your output is kept |
| Monitor turned on without audio | After 8 seconds, the display audio device is restarted, at most twice |

It works with two scheduled tasks: one runs as SYSTEM and restores the output, the other runs in your session and looks after the selection. It does not remove devices or change drivers.

## Limitations

- It works around the fault; it does not fix its cause.
- Choosing the default output from code relies on `IPolicyConfig`, an interface Microsoft does not document. A Windows update may break that part.
- If your monitor never looks disconnected when it is off, the tool cannot notice it. Use `-Action Restore`.
- A change of picture mode (PIP/PBP) may look like the monitor being turned off.
- An output you choose within about 10 seconds after the monitor's audio returns may be undone.
- If the monitor is your only output, the player may pause while it is off.

## Logs

- `C:\Program Files\MonitorAudioKeeper\MonitorAudioKeeper.log`: restored outputs
- `%LOCALAPPDATA%\MonitorAudioKeeper.log`: selected outputs

They contain the names of your audio devices. Read them before sharing.

## Development

`src/Domain.psm1` holds the rules, with no access to Windows. `src/Windows.psm1` and `src/AudioOutputs.cs` talk to Windows. `src/MonitorAudioKeeper.ps1` puts them together.

```powershell
powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1
```

## Credits

Created by Gleydson Nunes, who found the problem, set the rules and tested it on real hardware. The code and the docs were written with [Claude](https://claude.ai), by Anthropic.

## License

[MIT](LICENSE), by Gleydson Nunes. Use, change and share it freely, keeping the copyright notice.
