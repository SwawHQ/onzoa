Set-StrictMode -Version 2.0

function Test-OnzoaRunAnnouncement {
    param([Parameter(Mandatory = $true)][string]$Value)

    return $Value -cmatch '^\[RUN\] [a-f0-9]{32}$'
}

function Test-OnzoaUserCreation {
    param(
        [Parameter(Mandatory = $true)][string]$TestRoot,
        [Parameter(Mandatory = $true)][string]$ToolAdminRoot,
        [Parameter(Mandatory = $true)][object]$AdminHost,
        [Parameter(Mandatory = $true)][string]$PlatformTargetId,
        [Parameter(Mandatory = $true)][string]$HostToolVersion
    )

    $DataHome = Join-Path $TestRoot 'data'
    $CreateAlice = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/admin/user/create', 'alice') `
        -WorkingDirectory $DataHome `
        -TimeoutSeconds 30
    $AliceHome = Join-Path $DataHome 'alice'
    $AliceCli = Join-Path $DataHome 'alice.exe'
    $AliceRecordPath = Join-Path $AliceHome 'user.json'
    $AliceRecord = Read-OnzoaJsonFile `
        -Path $AliceRecordPath `
        -Description 'Alice Onzoa User record'
    Assert-OnzoaObjectFields `
        -Value $AliceRecord `
        -Expected @('schema', 'userId', 'lifecycle', 'userCli') `
        -Description 'Alice Onzoa User record'
    Assert-OnzoaObjectFields `
        -Value $AliceRecord.userCli `
        -Expected @('length', 'sha256') `
        -Description 'Alice User CLI identity'
    $AlicePointerPath = Join-Path $AliceHome (
        'host\current.' + $PlatformTargetId
    )
    if ($CreateAlice.ExitCode -ne 0 -or
        -not [string]::IsNullOrEmpty($CreateAlice.Output) -or
        -not (Test-OnzoaRunAnnouncement -Value $CreateAlice.Error) -or
        [string]$AliceRecord.schema -cne 'onzoa.user/v1' -or
        [string]$AliceRecord.userId -cne 'alice' -or
        [string]$AliceRecord.lifecycle -cne 'active' -or
        -not [IO.File]::Exists($AliceCli) -or
        [long]$AliceRecord.userCli.length -ne
            (Get-Item -LiteralPath $AliceCli -Force).Length -or
        [string]$AliceRecord.userCli.sha256 -cne
            (Get-OnzoaFileSha256 -Path $AliceCli) -or
        (Get-OnzoaFileSha256 -Path $AliceCli) -cne
            (Get-OnzoaFileSha256 -Path $AdminHost.UserCliPath) -or
        [IO.File]::ReadAllText($AlicePointerPath).TrimEnd("`r", "`n") -cne
            $HostToolVersion -or
        -not [IO.File]::Exists((Join-Path $AliceHome `
            'trees\core\admin\user\create\skill.toml')) -or
        -not [IO.File]::Exists((Join-Path $ToolAdminRoot 'user.lock'))) {
        throw 'Admin User creation did not publish a complete active Alice.'
    }
    $AliceHello = Invoke-OnzoaCapturedProcess `
        -Executable $AliceCli `
        -Arguments @('core/helloworld', 'Alice') `
        -WorkingDirectory $DataHome `
        -TimeoutSeconds 30
    if ($AliceHello.ExitCode -ne 0 -or
        $AliceHello.Output -cne 'Hello, Alice!' -or
        -not (Test-OnzoaRunAnnouncement -Value $AliceHello.Error)) {
        throw 'Alice User CLI did not invoke her copied Core Skill Tree.'
    }

    [void][IO.Directory]::CreateDirectory(
        (Join-Path $ToolAdminRoot 'trees\core\later')
    )
    $AliceRecordHash = Get-OnzoaFileSha256 -Path $AliceRecordPath
    $RepeatAlice = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/admin/user/create', 'alice') `
        -WorkingDirectory $DataHome `
        -TimeoutSeconds 30
    if ($RepeatAlice.ExitCode -ne 0 -or
        -not [string]::IsNullOrEmpty($RepeatAlice.Output) -or
        -not (Test-OnzoaRunAnnouncement -Value $RepeatAlice.Error) -or
        (Get-OnzoaFileSha256 -Path $AliceRecordPath) -cne
            $AliceRecordHash -or
        [IO.Directory]::Exists((Join-Path $AliceHome 'trees\core\later'))) {
        throw 'Repeated Onzoa User creation was not an independent no-op.'
    }

    $CreateRecover = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/admin/user/create', 'recover') `
        -WorkingDirectory $DataHome `
        -TimeoutSeconds 30
    $RecoverHome = Join-Path $DataHome 'recover'
    $RecoverCli = Join-Path $DataHome 'recover.exe'
    $RecoverRecordPath = Join-Path $RecoverHome 'user.json'
    $RecoverRecord = Read-OnzoaJsonFile `
        -Path $RecoverRecordPath `
        -Description 'Recover Onzoa User record'
    $RecoverRecord.lifecycle = 'creating'
    [IO.File]::WriteAllText(
        $RecoverRecordPath,
        (($RecoverRecord | ConvertTo-Json -Depth 8) + "`n"),
        [Text.UTF8Encoding]::new($false)
    )
    $InactiveRecover = Invoke-OnzoaCapturedProcess `
        -Executable $RecoverCli `
        -Arguments @('core/helloworld') `
        -WorkingDirectory $DataHome `
        -TimeoutSeconds 30
    [IO.File]::Delete($RecoverCli)
    $ResumeRecover = Invoke-OnzoaCapturedProcess `
        -Executable $AdminHost.UserCliPath `
        -Arguments @('core/admin/user/create', 'recover') `
        -WorkingDirectory $DataHome `
        -TimeoutSeconds 30
    $RecoveredRecord = Read-OnzoaJsonFile `
        -Path $RecoverRecordPath `
        -Description 'recovered Onzoa User record'
    if ($CreateRecover.ExitCode -ne 0 -or $InactiveRecover.ExitCode -ne 1 -or
        -not [string]::IsNullOrEmpty($InactiveRecover.Output) -or
        $InactiveRecover.Error -cnotmatch '^\[ERROR\] Cannot connect' -or
        $ResumeRecover.ExitCode -ne 0 -or
        [string]$RecoveredRecord.lifecycle -cne 'active' -or
        -not [IO.File]::Exists($RecoverCli)) {
        throw 'Onzoa User lifecycle recovery or inactive Host gate failed.'
    }

    $CreateBob = Invoke-OnzoaCapturedProcess `
        -Executable $AliceCli `
        -Arguments @('core/admin/user/create', 'bob') `
        -WorkingDirectory $DataHome `
        -TimeoutSeconds 30
    $BobRecord = Read-OnzoaJsonFile `
        -Path (Join-Path $DataHome 'bob\user.json') `
        -Description 'Bob Onzoa User record'
    if ($CreateBob.ExitCode -ne 0 -or
        [string]$BobRecord.lifecycle -cne 'active') {
        throw 'Issue 53 must not introduce special Admin tool authorization.'
    }
}
