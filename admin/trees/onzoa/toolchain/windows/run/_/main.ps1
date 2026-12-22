[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet('cargo', 'rustc', 'rustdoc', 'cl', 'link', 'lib', 'rc')]
    [string]$Tool,
    [Parameter(Position = 1, ValueFromRemainingArguments = $true)]
    [AllowEmptyCollection()]
    [string[]]$ToolArguments = @()
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\..\_\command.ps1')
. (Join-Path $PSScriptRoot '..\..\_\environment.ps1')
. (Join-Path $BootstrapRoot 'builder\process.ps1')
$Toolchain = Get-OnzoaBootstrapToolchain -ReadOnly `
    -Context $Context `
    -Contract $Contract
$Plan = Get-OnzoaToolchainEnvironment `
    -Context $Context `
    -Contract $Contract `
    -Toolchain $Toolchain
$Executables = [ordered]@{
    cargo = [string]$Plan.CargoPath
    rustc = [string]$Plan.RustcPath
    rustdoc = [string]$Plan.RustdocPath
    cl = [string]$Plan.CompilerPath
    link = [string]$Plan.LinkerPath
    lib = [string]$Plan.LibrarianPath
    rc = [string]$Plan.ResourceCompilerPath
}
$Location = Get-Location
if ($null -eq $Location.Provider -or
    [string]$Location.Provider.Name -cne 'FileSystem') {
    throw 'Toolchain commands require a filesystem working directory.'
}
$ExitCode = Invoke-OnzoaInheritedProcess `
    -Executable ([string]$Executables[$Tool]) `
    -Arguments $ToolArguments `
    -WorkingDirectory ([IO.Path]::GetFullPath($Location.Path)) `
    -EnvironmentVariables $Plan.EnvironmentVariables `
    -UnsetEnvironmentVariables $Plan.UnsetEnvironmentVariables `
    -TimeoutSeconds 1800
exit $ExitCode
