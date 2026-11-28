#Requires -Version 7.0
<#
.SYNOPSIS
    Tests of the SSH tunnel of the GUI with a real ssh program and a real SSH server
    (specification 7.3 and 7.4).

.DESCRIPTION
    The tunnel functions of the module (Start-ImpactTunnel, Stop-ImpactTunnel,
    Restart-ImpactTunnel, Wait-ImpactTunnelReady, ...) are run against an SSH server on
    this computer, which stands in for the workstation. A small web server on the
    server side stands in for RStudio.

    What these tests need (set by the CI job, or by hand):
      IMPACT_TUNNEL_TEST_ACCOUNT      the account that logs in with the key
      IMPACT_TUNNEL_TEST_KEY          the private key file of that account (no passphrase)
      IMPACT_TUNNEL_TEST_SSH_PORT     the port of the SSH server on 127.0.0.1 (default 22)
    Without the first two, every test is skipped with this reason; with
      IMPACT_TUNNEL_TEST_REQUIRE=1 (set in CI) that is an error instead.

    The tests start their own stand-in for RStudio on 127.0.0.1 (a free port) and use
    their own tunnels.json and settings.json in a temporary folder (IMPACT_TUNNELS_FILE,
    IMPACT_SETTINGS_FILE), so they never
    touch the files of a real GUI.

    Windows CI: the job "tunnel-tests-windows" in .github/workflows/test.yml sets up
    the Windows OpenSSH server with tests/Probes/Probe-WindowsTunnel.ps1 -ServerOnly and
    then runs this file. Locally on Linux: start an sshd for your account on a spare
    port, set the three variables and run
        Invoke-Pester -Path tests/Tunnel.Tests.ps1 -Output Detailed
#>

BeforeAll {
    $script:savedImpactLogFile = $env:IMPACT_LOG_FILE
    $script:savedTunnelsFile = $env:IMPACT_TUNNELS_FILE
    $script:savedSettingsFile = $env:IMPACT_SETTINGS_FILE
    $script:work = Join-Path ([System.IO.Path]::GetTempPath()) ("impact tunnel tests " + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $script:work -Force | Out-Null
    $env:IMPACT_LOG_FILE = Join-Path $script:work 'impact.log'
    $env:IMPACT_TUNNELS_FILE = Join-Path $script:work 'tunnels.json'
    $env:IMPACT_SETTINGS_FILE = Join-Path $script:work 'settings.json'

    $modulePath = Join-Path $PSScriptRoot '..' 'current_version' 'IMPACT_Docker_GUI.psm1'
    Import-Module $modulePath -Force -DisableNameChecking

    $script:account = $env:IMPACT_TUNNEL_TEST_ACCOUNT
    $script:key = $env:IMPACT_TUNNEL_TEST_KEY
    $script:sshPort = if ($env:IMPACT_TUNNEL_TEST_SSH_PORT) { [int]$env:IMPACT_TUNNEL_TEST_SSH_PORT } else { 22 }
    $script:skip = -not ($script:account -and $script:key -and (Test-Path -LiteralPath $script:key))
    $script:skipReason = 'IMPACT_TUNNEL_TEST_ACCOUNT and IMPACT_TUNNEL_TEST_KEY are not set (see the head of this file)'
    # In CI the tests must run: IMPACT_TUNNEL_TEST_REQUIRE=1 turns a missing server into an error.
    if ($script:skip -and $env:IMPACT_TUNNEL_TEST_REQUIRE -eq '1') { throw "The tunnel tests cannot run: $($script:skipReason)." }

    # A free port on 127.0.0.1 (the system chooses it).
    function Get-FreePort {
        $l = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $l.Start(); $p = ([System.Net.IPEndPoint]$l.LocalEndpoint).Port; $l.Stop()
        return $p
    }

    # The stand-in for RStudio: a separate pwsh process that answers every request on
    # 127.0.0.1:<port> with "200 OK". A separate process, so it keeps answering while
    # the tests wait.
    $script:targetPort = Get-FreePort
    $server = @'
$l = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, PORT)
$l.Start()
while ($true) {
    $c = $l.AcceptTcpClient()
    try {
        $s = $c.GetStream(); $buf = New-Object byte[] 4096; [void]$s.Read($buf, 0, $buf.Length)
        $body = [System.Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Length: 2`r`nConnection: close`r`n`r`nok")
        $s.Write($body, 0, $body.Length); $s.Flush()
    } catch { } finally { $c.Close() }
}
'@.Replace('PORT', [string]$script:targetPort)
    $serverFile = Join-Path $script:work 'stand-in.ps1'
    Set-Content -LiteralPath $serverFile -Value $server
    $pwsh = (Get-Process -Id $PID).Path
    $script:standIn = Start-Process -FilePath $pwsh -ArgumentList @('-NoProfile', '-File', "`"$serverFile`"") -PassThru
    for ($i = 0; $i -lt 50; $i++) {
        try { $t = [System.Net.Sockets.TcpClient]::new('127.0.0.1', $script:targetPort); $t.Close(); break } catch { Start-Sleep -Milliseconds 200 }
    }
}

AfterAll {
    foreach ($r in @(InModuleScope 'IMPACT_Docker_GUI' { Get-ImpactTunnelRecords })) {
        InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ R = $r } { param($R) [void](Stop-ImpactTunnel -Record $R) }
    }
    if ($script:standIn) { Stop-Process -Id $script:standIn.Id -Force -ErrorAction SilentlyContinue }
    $env:IMPACT_LOG_FILE = $script:savedImpactLogFile
    $env:IMPACT_TUNNELS_FILE = $script:savedTunnelsFile
    $env:IMPACT_SETTINGS_FILE = $script:savedSettingsFile
    Remove-Item -LiteralPath $script:work -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'SSH tunnel with a real ssh program' -Tag Tunnel {
    It 'Starts a hidden tunnel that RStudio answers through, and records it as ours' -Skip:$script:skip {
        $p = InModuleScope 'IMPACT_Docker_GUI' { (Select-ImpactPcPort -PreferredPort 0).Port }
        $params = @{ K = $script:key; P = $p; W = $script:targetPort; A = $script:account; S = $script:sshPort }
        $started = InModuleScope 'IMPACT_Docker_GUI' -Parameters $params {
            param($K, $P, $W, $A, $S)
            Start-ImpactTunnel -KeyFile $K -PcPort $P -WorkstationPort $W -Account $A -Address '127.0.0.1' -SshPort $S -ContainerName 'stand-in'
        }
        $script:first = $started
        $ready = InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ P = $p; I = $started.Process.Id } { param($P, $I) Wait-ImpactTunnelReady -PcPort $P -ProcessId $I -MaxSeconds 30 }
        # The log is read only when something went wrong: on Windows a running ssh.exe
        # holds its log file open, and reading it then fails (probe of package 0).
        $log = ''
        if ($ready -ne 'Ready') {
            try { $log = Get-Content -Raw -LiteralPath $started.Record.LogFile -ErrorAction Stop } catch { $log = "(the log cannot be read: $($_.Exception.Message))" }
        }
        $ready | Should -BeExactly 'Ready' -Because "the tunnel log says: $log"
        $identity = InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ I = $started.Process.Id } { param($I) Get-ImpactProcessIdentity -ProcessId $I }
        InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ R = $started.Record; D = $identity } { param($R, $D) Test-ImpactTunnelIsOurs -Record $R -Identity $D } | Should -BeTrue
        @(InModuleScope 'IMPACT_Docker_GUI' { Get-ImpactTunnelRecords }).Count | Should -Be 1
        # The port on the PC is now in use, so a second tunnel would never get it.
        InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ P = $p } { param($P) Test-ImpactPcPortFree -Port $P -ExcludedRanges @() } | Should -BeFalse
        # Windows can tell who listens: exactly the tunnel process.
        $owners = InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ P = $p } { param($P) Get-ImpactPortListenerProcessIds -Port $P }
        if ($null -ne $owners) { @($owners) | Should -Be @($started.Process.Id) }
    }

    It 'Reconnect ends the old tunnel and starts a new one on the same PC port' -Skip:$script:skip {
        $old = $script:first.Record
        $new = InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ R = $old; K = $script:key; S = $script:sshPort } { param($R, $K, $S) Restart-ImpactTunnel -Record $R -KeyFile $K -SshPort $S }
        $new | Should -Not -BeNullOrEmpty
        $new.Record.PcPort | Should -Be $old.PcPort
        $new.Process.Id | Should -Not -Be $old.ProcessId
        Get-Process -Id $old.ProcessId -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ P = $new.Record.PcPort; I = $new.Process.Id } { param($P, $I) Wait-ImpactTunnelReady -PcPort $P -ProcessId $I -MaxSeconds 30 } | Should -BeExactly 'Ready'
        $script:second = $new
    }

    It 'Stop ends the tunnel, frees the PC port within three seconds and removes the record' -Skip:$script:skip {
        # The record as a reopened GUI sees it: read back from tunnels.json, where the start
        # time comes back as a [datetime]. It must still count as this tunnel.
        $r = @(InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ P = [int]$script:second.Record.PcPort } { param($P) Get-ImpactTunnelRecords | Where-Object { [int]$_['PcPort'] -eq $P } })[0]
        $r | Should -Not -BeNullOrEmpty
        InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ R = $r } { param($R) Stop-ImpactTunnel -Record $R } | Should -BeExactly 'Stopped'
        $free = $false
        for ($i = 0; $i -lt 30 -and -not $free; $i++) {
            $free = InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ P = $r.PcPort } { param($P) Test-ImpactPcPortFree -Port $P -ExcludedRanges @() }
            if (-not $free) { Start-Sleep -Milliseconds 100 }
        }
        $free | Should -BeTrue
        @(InModuleScope 'IMPACT_Docker_GUI' { Get-ImpactTunnelRecords }).Count | Should -Be 0
    }

    It 'Leaves another program alone whose process number is in an old record' -Skip:$script:skip {
        # Any long-running program stands in for "a process number that was reused".
        $pwsh = (Get-Process -Id $PID).Path
        $other = Start-Process -FilePath $pwsh -ArgumentList @('-NoProfile', '-Command', 'Start-Sleep -Seconds 60') -PassThru
        try {
            $record = @{ ComputerName = [Environment]::MachineName; ProcessId = $other.Id; StartTimeUtc = '2000-01-01T00:00:00.0000000Z'
                         SshPath = 'ssh'; PcPort = 18799; WorkstationPort = 1; Account = 'x'; Address = '127.0.0.1' }
            InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ R = $record } { param($R) Stop-ImpactTunnel -Record $R } | Should -BeExactly 'LeftAlone'
            Get-Process -Id $other.Id -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
        } finally {
            Stop-Process -Id $other.Id -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Starts the tunnel of a REMOTE session, remembers its PC port and ends it after Stop' -Skip:$script:skip {
        $state = New-SessionState
        $state.UserName = 'alice'; $state.ContainerLocation = 'REMOTE@127.0.0.1'; $state.RemoteHostIp = '127.0.0.1'
        $state.RemoteUser = $script:account; $state.SelectedRepo = 'StandIn'; $state.ContainerName = 'StandIn_alice'
        $state.Paths.SshPrivate = $script:key
        $state.Metadata['SiteSettings'] = @{ ACCESS_MODE = 'tunnel'; ADMIN_CONTACT = 'Alice Example'; DEPUTY_CONTACT = '' }
        $r = Start-ImpactSessionTunnel -State $state -WorkstationPort $script:targetPort -SshPort $script:sshPort -MaxSeconds 30
        $r.Ok | Should -BeTrue -Because $r.Message
        Get-ImpactSessionAddress -State $state -Port ([string]$script:targetPort) -ShortName 'standin' | Should -BeExactly "http://standin.remote.impact.localhost:$($r.PcPort)"
        Test-ImpactSessionTunnel -State $state | Should -BeTrue
        InModuleScope 'IMPACT_Docker_GUI' { Get-ImpactRememberedPcPort -Address '127.0.0.1' -Model 'StandIn' } | Should -Be $r.PcPort
        Stop-ImpactSessionTunnel -State $state
        $state.Metadata['TunnelPcPort'] | Should -BeNullOrEmpty
        @(InModuleScope 'IMPACT_Docker_GUI' { Get-ImpactTunnelRecords }).Count | Should -Be 0
    }

    It 'A key the server does not know ends the tunnel, and the log says so' -Skip:$script:skip {
        $otherKey = Join-Path $script:work 'unknown key'
        # An empty passphrase: PowerShell 7.3 and newer pass '' to the program as an empty argument.
        & ssh-keygen -q -t ed25519 -N '' -f $otherKey | Out-Null
        $p = InModuleScope 'IMPACT_Docker_GUI' { (Select-ImpactPcPort -PreferredPort 0).Port }
        $params = @{ K = $otherKey; P = $p; W = $script:targetPort; A = $script:account; S = $script:sshPort }
        $started = InModuleScope 'IMPACT_Docker_GUI' -Parameters $params { param($K, $P, $W, $A, $S) Start-ImpactTunnel -KeyFile $K -PcPort $P -WorkstationPort $W -Account $A -Address '127.0.0.1' -SshPort $S }
        InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ P = $p; I = $started.Process.Id } { param($P, $I) Wait-ImpactTunnelReady -PcPort $P -ProcessId $I -MaxSeconds 30 } | Should -BeExactly 'ProcessEnded'
        $log = Get-Content -Raw -LiteralPath $started.Record.LogFile
        InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ L = $log } { param($L) Get-ImpactTunnelFailureKind -LogText $L } | Should -BeExactly 'KeyNotEnrolled'
        InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ R = $started.Record } { param($R) Stop-ImpactTunnel -Record $R } | Should -BeExactly 'NotRunning'
    }
}
