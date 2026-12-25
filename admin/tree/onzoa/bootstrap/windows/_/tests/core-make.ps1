function Test-DeepCoreMake {
    param($DeepRoot, $Release)

    $Cli = Join-Path $DeepRoot 'admin.exe'
    $HostPointer = Join-Path $DeepRoot "admin\host\current.$($Release.PlatformTargetId)"
    $Protected = @{}
    foreach ($Path in @($Cli, $HostPointer, $Release.ReleasePointerPath)) {
        $Protected[$Path] = Get-OnzoaFileSha256 -Path $Path
    }
    foreach ($Product in 'admin', 'dev', 'host', 'user') {
        $Target = "onzoa/core/$Product/_make"
        $Result = Invoke-OnzoaCapturedProcess -Executable $Cli -Arguments @($Target) `
            -WorkingDirectory $DeepRoot -TimeoutSeconds 1800
        Assert-DeepPathTest ($Result.ExitCode -eq 0 -and $Result.Error -cmatch '^\[RUN\] [a-f0-9]{32}$') `
            "$Target failed: $($Result.Error) $($Result.Output)"

        $LastLine = ($Result.Output -split '\r?\n')[-1]
        if ($Product -eq 'user') {
            $Name = 'user.exe'
            $File = $LastLine
            $Parent = Join-Path $DeepRoot 'data.repo\windows.build\user\candidates'
        } else {
            $Name = "onzoa-$Product.exe"
            $Fields = $LastLine -split ' ', 3
            Assert-DeepPathTest ($Fields.Count -eq 3 -and $Fields[0] -ceq "onzoa/core/$Product") `
                "unexpected tool identity: $LastLine"
            $File = $Fields[2]
            $Parent = Join-Path $DeepRoot "admin\tool\onzoa\core\$Product"
        }
        $File = Assert-OnzoaPathInsideRoot -Root $Parent -Path $File -Activity 'checking _make'
        $Expected = @($Release.Artifacts | Where-Object { $_.Name -ceq $Name })
        Assert-DeepPathTest ($Expected.Count -eq 1 -and
            (Get-OnzoaFileSha256 -Path $File) -ceq $Expected[0].Sha256) `
            "$Target did not reproduce the Bootstrap artifact"
        if ($Product -ne 'user') {
            Test-FirstCorePublication $DeepRoot $Release $Product $Expected[0]
        }
        foreach ($Path in $Protected.Keys) {
            Assert-DeepPathTest ((Get-OnzoaFileSha256 -Path $Path) -ceq $Protected[$Path]) `
                "$Target changed $Path"
        }
    }
}

# Use a second version only inside the deep checkout. No installed release is edited.
function Test-FirstCorePublication {
    param($DeepRoot, $Release, $Product, $Expected)

    $Core = Join-Path $DeepRoot 'admin\tree\onzoa\core'
    $Path = Join-Path $Core "$Product\_make\_\windows\contract.json"
    $Original = [IO.File]::ReadAllBytes($Path)
    $Contract = [IO.File]::ReadAllText($Path) | ConvertFrom-Json
    $Version = if ($Contract.version -ceq '0.0.1') { '0.0.2' } else { '0.0.1' }
    $Contract.version = $Version
    $Root = Join-Path $DeepRoot "admin\tool\onzoa\core\$Product\$($Release.PlatformTargetId)\$Version"
    Assert-DeepPathTest (-not (Test-Path -LiteralPath $Root)) "expected a new Tool Release at $Root"
    $Peer = Join-Path $Core 'dev\_make\_\windows\contract.json'
    if ($Product -eq 'admin') { $PeerBytes = [IO.File]::ReadAllBytes($Peer) }
    try {
        # An unrelated invalid contract must not prevent independent preparation.
        if ($Product -eq 'admin') { [IO.File]::WriteAllText($Peer, '{}') }
        [IO.File]::WriteAllText($Path, ($Contract | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
        $Result = Invoke-OnzoaCapturedProcess -Executable (Join-Path $DeepRoot 'admin.exe') `
            -Arguments @("onzoa/core/$Product/_make") -WorkingDirectory $DeepRoot -TimeoutSeconds 1800
        Assert-DeepPathTest ($Result.ExitCode -eq 0) "first $Product publication failed: $($Result.Error)"
        $Manifest = [IO.File]::ReadAllText((Join-Path $Root 'onzoa.tool.json')) | ConvertFrom-Json
        Assert-DeepPathTest ($Manifest.schema -ceq 'onzoa.tool/v3' -and
            $Manifest.tool -ceq "onzoa/core/$Product" -and $Manifest.version -ceq $Version -and
            $Manifest.platformTargetId -ceq $Release.PlatformTargetId -and
            $Manifest.inventory.fileCount -eq 1 -and
            $Manifest.executables.($Expected.Name) -ceq $Expected.Name -and
            $null -eq $Manifest.PSObject.Properties['criticalFiles'] -and
            $Manifest.inventory.totalLength -eq $Expected.Length -and
            (Get-OnzoaFileSha256 -Path (Join-Path $Root $Expected.Name)) -ceq $Expected.Sha256) `
            "invalid first $Product publication"
    } finally {
        [IO.File]::WriteAllBytes($Path, $Original)
        if ($Product -eq 'admin') { [IO.File]::WriteAllBytes($Peer, $PeerBytes) }
    }
}
