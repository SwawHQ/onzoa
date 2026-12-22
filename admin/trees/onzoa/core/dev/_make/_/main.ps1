[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot '..\..\..\_\make.ps1') -BuildScript (Join-Path $PSScriptRoot 'windows\build.ps1')
