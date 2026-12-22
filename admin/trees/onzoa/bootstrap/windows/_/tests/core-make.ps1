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
            $Parent = Join-Path $DeepRoot "admin\tools\onzoa\core\$Product"
        }
        $File = Assert-OnzoaPathInsideRoot -Root $Parent -Path $File -Activity 'checking _make'
        $Expected = @($Release.Artifacts | Where-Object { $_.Name -ceq $Name })
        Assert-DeepPathTest ($Expected.Count -eq 1 -and
            (Get-OnzoaFileSha256 -Path $File) -ceq $Expected[0].Sha256) `
            "$Target did not reproduce the Bootstrap artifact"
        foreach ($Path in $Protected.Keys) {
            Assert-DeepPathTest ((Get-OnzoaFileSha256 -Path $Path) -ceq $Protected[$Path]) `
                "$Target changed $Path"
        }
    }
}
