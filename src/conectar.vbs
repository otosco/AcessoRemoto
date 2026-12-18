' Abre o SunMoonDesk (Conectar) sem janela de terminal.
Set fso = CreateObject("Scripting.FileSystemObject")
pasta = fso.GetParentFolderName(WScript.ScriptFullName)
cmd = "powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & pasta & "\conectar.ps1"""
CreateObject("WScript.Shell").Run cmd, 0, False
