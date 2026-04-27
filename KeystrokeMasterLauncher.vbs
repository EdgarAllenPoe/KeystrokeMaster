Option Explicit

Dim shell, scriptPath, cmd

Set shell = CreateObject("WScript.Shell")
scriptPath = "C:\Utilities\KeystrokeMaster\KeystrokeMaster.ps1"

cmd = "powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File " & Chr(34) & scriptPath & Chr(34)

shell.Run cmd, 0, False
