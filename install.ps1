# -*- coding: utf-8 -*-
"""创建桌面快捷方式（用 wscript 静默启动，不弹控制台）。"""
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) '像素去背.lnk'

$sh = New-Object -ComObject WScript.Shell
$s = $sh.CreateShortcut($lnk)
$s.TargetPath = "$env:SystemRoot\System32\wscript.exe"
$s.Arguments = '//nologo "' + (Join-Path $root 'launcher.vbs') + '"'
$s.WorkingDirectory = $root
$ico = Join-Path $root 'pixelmatte.ico'
if (Test-Path $ico) { $s.IconLocation = $ico }
$s.WindowStyle = 7
$s.Save()

Write-Host "已创建快捷方式：$lnk"
Write-Host '首次使用前请确认已安装依赖：pip install -r requirements.txt'
