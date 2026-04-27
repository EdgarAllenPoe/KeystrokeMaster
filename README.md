# KeystrokeMaster (Windows PowerShell 5.1)

This script runs in the background, listens globally for `:keyword` + `Enter`, and replaces the trigger text with mapped content from `mappings.json`.

## Features

- Global scope (works in browsers, editors, terminals, etc.)
- Keyword format restricted to letters/numbers (`^[A-Za-z0-9]+$`)
- Case-insensitive lookup
- Notification when no mapping exists
- Multi-line and special character replacements supported
- Clipboard-based insertion for reliability
- Event-driven design (low CPU)
- Auto-reloads mappings when `mappings.json` changes

## Files

- `KeystrokeMaster.ps1` - main script
- `mappings.json` - key/value replacement mappings

## JSON format

Use a flat object of key/value pairs:

```json
{
  "addr": "123 Main St\nSpringfield, MA 01101",
  "sig": "Best regards,\nAlex"
}
```

## Run

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\KeystrokeMaster.ps1
```

Optional:

- `-MappingFile "C:\path\to\mappings.json"`
- `-DisableMissNotification`

## How it works

1. Type `:keyword`.
2. Press `Enter`.
3. If mapping exists, script removes `:keyword` and pastes mapped text.
4. If no mapping exists, a small tray notification appears.

## Startup feedback

- On successful launch, the script prints `KeystrokeMaster started successfully.` in the console.
- A system tray icon is created while running, and a startup balloon notification confirms that KeystrokeMaster is active.


## Launching hidden with VBScript

Your launcher approach is correct for Windows PowerShell 5.1. You do **not** need to change the PowerShell command format.

Use `KeystrokeMasterLauncher.vbs` like this:

```vbscript
Option Explicit

Dim shell, scriptPath, cmd
Set shell = CreateObject("WScript.Shell")
scriptPath = "C:\Utilities\KeystrokeMaster\KeystrokeMaster.ps1"
cmd = "powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File " & Chr(34) & scriptPath & Chr(34)
shell.Run cmd, 0, False
```

Notes:
- Keep `-STA` for clipboard + WinForms compatibility.
- Keep `-WindowStyle Hidden` and `Run ..., 0, False` to launch in background.
- Only change `scriptPath` to match your install location.
