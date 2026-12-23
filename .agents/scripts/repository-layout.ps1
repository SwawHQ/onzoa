[CmdletBinding()]
param([string]$RepositoryRoot = (Join-Path $PSScriptRoot '..\..'))

$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path -LiteralPath $RepositoryRoot).Path
$Source = 'admin/tree/onzoa'

# A tracked file stays tracked even if a later .gitignore would hide it.
$IgnoredTracked = @(& git -C $Root ls-files --cached --ignored --exclude-per-directory=.gitignore)
if ($LASTEXITCODE -ne 0) { throw 'Cannot check tracked paths against .gitignore.' }
$IgnoredTracked = @($IgnoredTracked | Where-Object { Test-Path -LiteralPath (Join-Path $Root $_) })
if ($IgnoredTracked.Count) {
    throw "Tracked files excluded by repository rules: $($IgnoredTracked -join ', ')"
}

$Paths = @(& git -C $Root ls-files --cached --others --exclude-standard)
if ($LASTEXITCODE -ne 0) { throw 'Cannot enumerate repository files.' }
$Legacy = @($Paths | Where-Object {
    $_ -match '^(bootstrap/|core/|data/|admin/author/|admin/tree/onzoa/_/core/)' -and (Test-Path -LiteralPath (Join-Path $Root $_))
})
if ($Legacy.Count) { throw "Files under retired source roots: $($Legacy -join ', ')" }

# The old Admin roots are ignored by Git after the rename. Check the disk too.
foreach ($Name in 'trees', 'tools', 'runs') {
    if (Test-Path -LiteralPath (Join-Path $Root "admin/$Name")) {
        throw "Retired Admin directory still present: admin/$Name"
    }
}

$Required = @(
    'build.cmd'
    'admin/AGENTS.md'
    'admin/tool/AGENTS.md'
    'admin/tree/core/admin/user/create/skill.toml'
    'admin/tree/core/helloworld/skill.toml'
    "$Source/bootstrap/windows/skill.toml"
    "$Source/bootstrap/windows/_/main.ps1"
    "$Source/bootstrap/windows/_/root.ps1"
    "$Source/bootstrap/windows/_/builder/build/cargo.ps1"
    "$Source/core/_/Cargo.toml"
    "$Source/core/_/Cargo.lock"
    "$Source/core/_/protocol/Cargo.toml"
    "$Source/core/user/_/user.c"
    "$Source/core/admin/_make/skill.toml"
    "$Source/core/admin/_/Cargo.toml"
    "$Source/core/host/_make/skill.toml"
    "$Source/core/_/host/Cargo.toml"
    "$Source/core/host/_/lib.rs"
    "$Source/core/host/_/main.rs"
    "$Source/core/dev/_make/skill.toml"
    "$Source/core/dev/_/Cargo.toml"
    "$Source/core/user/_make/skill.toml"
)
foreach ($Path in $Required) {
    if ($Path -cnotin $Paths -or -not (Test-Path -LiteralPath (Join-Path $Root $Path) -PathType Leaf)) {
        throw "Required repository file missing: $Path"
    }
}

# Probe nonexistent paths too. Ordinary UserIds may match former source roots.
$Private = @(
    '.agents/skills/gidd/SKILL.md'
    'data.repo/windows.release/manifest.json'
    'data.repo/windows.test/fixture'
    'admin.exe'
    'user.exe'
    'user/user.json'
    'core/tree/core/helloworld/skill.toml'
    'bootstrap/host/current.x86_64-pc-windows-msvc'
    'data/user.json'
    'admin/user.lock'
    'admin/host/current.x86_64-pc-windows-msvc'
    'admin/tool/onzoa/core/host/x86_64-pc-windows-msvc/1.0.0/onzoa-host.exe'
    'admin/run/example/run.json'
    'admin/author/other/Cargo.toml'
    'admin/tree/other/skill.toml'
    "$Source/core/_/target/release/onzoa-host.exe"
    "$Source/core/host/_/target/debug/onzoa-host.exe"
)
$Visible = $Required + @(
    '.agents/scripts/repository-layout.ps1'
    '.github/workflows/validate.yml'
    'admin/tree/core/example/help.md'
    "$Source/core/host/_/example.rs"
    "$Source/bootstrap/windows/_/tests/example.ps1"
)
$Probes = $Private + $Visible
$Ignored = @(& git -C $Root check-ignore --no-index -- @Probes)
if ($LASTEXITCODE -ne 0) { throw 'Cannot verify Git ignore boundaries.' }
$Exposed = @($Private | Where-Object { $_ -cnotin $Ignored })
$Hidden = @($Visible | Where-Object { $_ -cin $Ignored })
if ($Exposed.Count -or $Hidden.Count) {
    throw "Unexpected Git visibility. Exposed: $Exposed. Hidden: $Hidden."
}
Write-Host "[PASS] Repository layout and Git ignore boundaries ($($Ignored.Count) ignored, $($Visible.Count) visible)."
