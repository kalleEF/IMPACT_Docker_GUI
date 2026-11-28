<#
.SYNOPSIS
    Pester integration tests for IMPACT Docker GUI.
    Uses mocks for Docker CLI and SSH - no real containers or remote hosts required.
    (A mock is a stand-in for a command during a test: Pester's 'Mock' command
    replaces the command with a small piece of test code.)

    Run:  pwsh -File tests/Invoke-Tests.ps1 -Tag Integration
#>

BeforeAll {
    # Many tests build temp paths from $env:TEMP, which exists on Windows only. On Linux
    # it is empty, so Join-Path failed before the test could check anything. Use the
    # system temp folder there instead.
    if (-not $env:TEMP) { $env:TEMP = [System.IO.Path]::GetTempPath() }

    # Point the IMPACT log at a temp file for this whole test file (TS-1). Without this,
    # every Write-Log call in the tests was appended to the developer's REAL log file
    # (~/.impact_gui/logs/impact.log, the file users send to the maintainer), and once
    # that file was larger than 512 KB, Initialize-Logging rotated it and replaced the
    # real impact.log.1. The old values are saved here and put back in AfterAll below.
    # It is set before Import-Module, so even the very first log line goes to the temp
    # file (the module reads IMPACT_LOG_FILE when it writes its first log line). CI calls
    # Invoke-Pester directly, so this is done here in the test file and not only in the
    # runner (Invoke-Tests.ps1).
    $script:savedImpactLogFile = $env:IMPACT_LOG_FILE
    $script:savedImpactLogDisable = $env:IMPACT_LOG_DISABLE
    $script:testRunLogFile = Join-Path ([System.IO.Path]::GetTempPath()) "impact_integration_tests_$([guid]::NewGuid().ToString('N').Substring(0,8)).log"
    $env:IMPACT_LOG_FILE = $script:testRunLogFile
    # The same for the settings file of the PC (~/.impact_gui/settings.json, see
    # Get-ImpactSettingsPath): no test reads or writes the real one.
    $script:savedImpactSettingsFile = $env:IMPACT_SETTINGS_FILE
    $script:testRunSettingsFile = Join-Path ([System.IO.Path]::GetTempPath()) "impact_integration_tests_settings_$([guid]::NewGuid().ToString('N').Substring(0,8)).json"
    $env:IMPACT_SETTINGS_FILE = $script:testRunSettingsFile

    # Import the module under test
    $modulePath = Join-Path $PSScriptRoot '..' 'current_version' 'IMPACT_Docker_GUI.psm1'
    Import-Module $modulePath -Force -DisableNameChecking

    # Import test helpers
    . (Join-Path $PSScriptRoot 'Helpers' 'TestSessionState.ps1')
}

AfterAll {
    # Put the IMPACT log settings back as they were before this test file (TS-1), and
    # remove the temp log file (and its rotated copy, if a test made one).
    $env:IMPACT_LOG_FILE = $script:savedImpactLogFile
    $env:IMPACT_LOG_DISABLE = $script:savedImpactLogDisable
    $env:IMPACT_SETTINGS_FILE = $script:savedImpactSettingsFile
    Remove-Item -LiteralPath $script:testRunSettingsFile, "$($script:testRunSettingsFile).lock" -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $script:testRunLogFile -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath "$($script:testRunLogFile).1" -Force -ErrorAction SilentlyContinue
}

# ═══════════════════════════════════════════════════════════════════════════════
#  NonInteractive credential flow
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Show-CredentialDialog in NonInteractive mode' -Tag Integration {
    BeforeEach {
        Enable-NonInteractiveMode
    }
    AfterEach {
        Disable-NonInteractiveMode
    }

    It 'Reads credentials from pre-set state values' {
        Mock Invoke-RestMethod {
            return @{ login = 'ciuser'; id = 1 }
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'ciuser' -Password 'CIpass99!'
        # In NonInteractive mode, Show-CredentialDialog should read from pre-set state
        $result = Show-CredentialDialog -State $state
        $result | Should -Be 'next'
        $state.UserName | Should -Be 'ciuser'
        $state.Password | Should -Be 'CIpass99!'
    }

    It 'Fails if UserName is empty' {
        $state = New-TestSessionState -UserName '' -Password 'CIpass99!'
        $state.UserName = ''
        $result = Show-CredentialDialog -State $state
        $result | Should -Be 'cancel'
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  NonInteractive location selection
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Select-Location in NonInteractive mode' -Tag Integration {
    BeforeEach {
        Enable-NonInteractiveMode
    }
    AfterEach {
        Disable-NonInteractiveMode
    }

    It 'Reads LOCAL location from pre-set state' {
        $state = New-TestSessionState -Location 'LOCAL'
        $result = Select-Location -State $state
        $result | Should -Be 'next'
        $state.ContainerLocation | Should -Be 'LOCAL'
    }

    It 'Reads REMOTE location from pre-set state' {
        $state = New-TestSessionState -Location 'REMOTE@10.0.0.5'
        $result = Select-Location -State $state
        $result | Should -Be 'next'
        $state.ContainerLocation | Should -Be 'REMOTE@10.0.0.5'
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  NonInteractive prerequisites
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Test-StartupPrerequisites in NonInteractive mode' -Tag Integration {
    BeforeEach {
        Enable-NonInteractiveMode
    }
    AfterEach {
        Disable-NonInteractiveMode
    }

    It 'Returns true when docker and ssh are available' {
        $state = New-TestSessionState
        # This test will pass on any machine with Docker and SSH installed
        $dockerPresent = [bool](Get-Command docker -ErrorAction SilentlyContinue)
        $sshPresent = [bool](Get-Command ssh -ErrorAction SilentlyContinue)
        if (-not $dockerPresent -or -not $sshPresent) {
            Set-ItResult -Skipped -Because 'Docker CLI or SSH not installed on this machine'
        }
        $result = Test-StartupPrerequisites -State $state
        $result | Should -BeTrue
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  NonInteractive Ensure-GitKeySetup (with existing key)
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Ensure-GitKeySetup in NonInteractive mode' -Tag Integration {
    # (F72) The old test passed a fixture key in $state.Paths, but Ensure-GitKeySetup
    # always builds the key path from $HOME/.ssh and overwrote it. So the test really
    # GENERATED a key in the developer's real ~/.ssh, copied it to the clipboard and
    # started ssh-agent (possibly with a UAC prompt), and it never tested the
    # "key already exists" path it was named after. Now:
    #  - Join-Path is mocked for the "$HOME/.ssh" call inside the module, so the
    #    function looks at a temp folder;
    #  - guard mocks make any write below the real ~/.ssh fail loudly;
    #  - default mocks pass every other call of these commands on to the real command;
    #  - ssh-keygen, Set-Clipboard and Ensure-SshAgentRunning are mocked, and the
    #    tests check which of them ran.
    BeforeAll {
        $script:realSshDir = Join-Path $HOME '.ssh'
        # The same folder written with '/' only. The safety nets below turn every '\'
        # into '/' before they compare paths, so they also catch a path that mixes the
        # two, such as "$HOME/.ssh/config" on Windows (C:\Users\me/.ssh/config).
        $script:realSshDirSlash = $script:realSshDir -replace '\\', '/'
        # Pester can only mock commands that exist. On machines without OpenSSH (for
        # example a Linux CI container) define a stand-in that is removed in AfterAll.
        $script:keygenStubAdded = $false
        if (-not (Get-Command ssh-keygen -ErrorAction SilentlyContinue)) {
            function global:ssh-keygen { throw 'ssh-keygen stub called without a mock' }
            $script:keygenStubAdded = $true
        }
    }

    AfterAll {
        if ($script:keygenStubAdded) { Remove-Item Function:\ssh-keygen -ErrorAction SilentlyContinue }
    }

    BeforeEach {
        Enable-NonInteractiveMode

        $script:fakeSshDir = Join-Path ([System.IO.Path]::GetTempPath()) "impact_gitkey_$([guid]::NewGuid().ToString('N').Substring(0,8))"
        New-Item -ItemType Directory -Path $script:fakeSshDir -Force | Out-Null

        # Default mocks: every call of these commands that none of the mocks with a
        # -ParameterFilter below accepts goes on to the real command, with the same
        # parameters (see Invoke-RealCommand in Helpers/TestSessionState.ps1). Without
        # them Pester stops such a call with "No mock for command ... matched the call",
        # for example the Join-Path that builds the key path in the temp folder.
        Mock Join-Path   -ModuleName 'IMPACT_Docker_GUI' { Invoke-RealCommand -Name 'Join-Path'   -Parameters $PesterBoundParameters }
        Mock Add-Content -ModuleName 'IMPACT_Docker_GUI' { Invoke-RealCommand -Name 'Add-Content' -Parameters $PesterBoundParameters }
        Mock Set-Content -ModuleName 'IMPACT_Docker_GUI' { Invoke-RealCommand -Name 'Set-Content' -Parameters $PesterBoundParameters }
        Mock New-Item    -ModuleName 'IMPACT_Docker_GUI' { Invoke-RealCommand -Name 'New-Item'    -Parameters $PesterBoundParameters }
        Mock Copy-Item   -ModuleName 'IMPACT_Docker_GUI' { Invoke-RealCommand -Name 'Copy-Item'   -Parameters $PesterBoundParameters }
        Mock Remove-Item -ModuleName 'IMPACT_Docker_GUI' { Invoke-RealCommand -Name 'Remove-Item' -Parameters $PesterBoundParameters }

        # Redirect "$HOME/.ssh" inside the module to the temp folder.
        Mock Join-Path -ModuleName 'IMPACT_Docker_GUI' -ParameterFilter { $Path -eq $HOME -and $ChildPath -eq '.ssh' } { $script:fakeSshDir }
        # Safety net: never touch the real ~/.ssh, whatever the module does.
        # The filters look at "$Path$LiteralPath" (TS-2): the module writes the ssh config
        # with -LiteralPath, and a filter on $Path alone never saw those calls, so the
        # safety net did not fire for exactly the writes it is meant to catch. Only one of
        # the two parameters is ever given, so joining them gives the path that was used.
        # Copy-Item (the config backup) is checked on its -Destination, and Remove-Item
        # (a stray .pub file is deleted) is guarded too. Both paths are compared with '/'
        # only (see $script:realSshDirSlash in BeforeAll).
        Mock Add-Content -ModuleName 'IMPACT_Docker_GUI' -ParameterFilter { ("$Path$LiteralPath" -replace '\\', '/') -like "$($script:realSshDirSlash)*" } { throw "Test tried to write the real SSH folder: $Path$LiteralPath" }
        Mock Set-Content -ModuleName 'IMPACT_Docker_GUI' -ParameterFilter { ("$Path$LiteralPath" -replace '\\', '/') -like "$($script:realSshDirSlash)*" } { throw "Test tried to write the real SSH folder: $Path$LiteralPath" }
        Mock New-Item    -ModuleName 'IMPACT_Docker_GUI' -ParameterFilter { ("$Path" -replace '\\', '/') -like "$($script:realSshDirSlash)*" } { throw "Test tried to create something in the real SSH folder: $Path" }
        Mock Copy-Item   -ModuleName 'IMPACT_Docker_GUI' -ParameterFilter { ("$Destination" -replace '\\', '/') -like "$($script:realSshDirSlash)*" } { throw "Test tried to copy a file into the real SSH folder: $Destination" }
        Mock Remove-Item -ModuleName 'IMPACT_Docker_GUI' -ParameterFilter { ("$Path$LiteralPath" -replace '\\', '/') -like "$($script:realSshDirSlash)*" } { throw "Test tried to delete something in the real SSH folder: $Path$LiteralPath" }

        Mock Set-Clipboard -ModuleName 'IMPACT_Docker_GUI' { }
        Mock Ensure-SshAgentRunning -ModuleName 'IMPACT_Docker_GUI' { }
        # Stand-in for ssh-keygen:
        #  - '-t ... -f <path>' (generate): writes a dummy key pair at <path>
        #  - '-y -f <path>' (print the public key, also used to check that a key has
        #    no passphrase): prints the .pub content
        # It always reports success through $LASTEXITCODE, like the real program.
        # The body of a mock runs in this test file, outside the module, so the guard
        # mocks above do not see its Set-Content calls. It therefore checks the key path
        # itself and refuses to write below the real ~/.ssh.
        Mock ssh-keygen -ModuleName 'IMPACT_Docker_GUI' {
            $all = @($args)
            $fIndex = [array]::IndexOf($all, '-f')
            $keyFile = if ($fIndex -ge 0 -and $fIndex + 1 -lt $all.Count) { [string]$all[$fIndex + 1] } else { $null }
            if ($all -contains '-t' -and $keyFile) {
                if (($keyFile -replace '\\', '/') -like "$($script:realSshDirSlash)*") {
                    throw "Test tried to create a key in the real SSH folder: $keyFile"
                }
                Set-Content -LiteralPath $keyFile -Value 'dummy-private-key'
                Set-Content -LiteralPath "$keyFile.pub" -Value 'ssh-ed25519 AAAAgeneratedTestKey IMPACT_gitgen'
            } elseif ($all -contains '-y' -and $keyFile -and (Test-Path -LiteralPath "$keyFile.pub")) {
                Get-Content -LiteralPath "$keyFile.pub"
            }
            $global:LASTEXITCODE = 0
        }
    }

    AfterEach {
        Disable-NonInteractiveMode
        Remove-Item -Recurse -Force -LiteralPath $script:fakeSshDir -ErrorAction SilentlyContinue
    }

    # Both tests need Windows: Ensure-GitKeySetup contains WinForms/System.Drawing types
    # (for the key dialog), and PowerShell cannot even compile it where System.Drawing
    # is not supported (Linux). The GUI itself only runs on Windows.
    It 'Succeeds when SSH key pair already exists (reuses it, generates nothing)' -Skip:(-not $IsWindows) {
        # Plain text files are enough: this path only reads the public key.
        $fixturePub = 'ssh-ed25519 AAAAexistingFixtureKey IMPACT_gitsetup'
        Set-Content -LiteralPath (Join-Path $script:fakeSshDir 'id_ed25519_gitsetup') -Value 'dummy-private-key'
        Set-Content -LiteralPath (Join-Path $script:fakeSshDir 'id_ed25519_gitsetup.pub') -Value $fixturePub

        $state = New-TestSessionState -UserName 'gitsetup'
        $result = Ensure-GitKeySetup -State $state

        $result | Should -BeTrue
        # The fixture (not some other key) was used ...
        $state.Paths.SshPrivate | Should -Be (Join-Path $script:fakeSshDir 'id_ed25519_gitsetup')
        $state.Metadata.PublicKey | Should -Be $fixturePub
        # ... and nothing was generated or copied to the clipboard.
        Should -Invoke ssh-keygen -ModuleName 'IMPACT_Docker_GUI' -Times 0 -Exactly -ParameterFilter { $args -contains '-t' }
        Should -Invoke Set-Clipboard -ModuleName 'IMPACT_Docker_GUI' -Times 0 -Exactly
        Should -Invoke Ensure-SshAgentRunning -ModuleName 'IMPACT_Docker_GUI' -Times 1 -Exactly
    }

    It 'Generates a new key with an EMPTY passphrase when none exists (temp folder only)' -Skip:(-not $IsWindows) {
        $state = New-TestSessionState -UserName 'gitgen'
        $result = Ensure-GitKeySetup -State $state

        $result | Should -BeTrue
        $expectedKey = Join-Path $script:fakeSshDir 'id_ed25519_gitgen'
        $state.Paths.SshPrivate | Should -Be $expectedKey
        Test-Path -LiteralPath "$expectedKey.pub" | Should -BeTrue
        $state.Metadata.PublicKey | Should -Be 'ssh-ed25519 AAAAgeneratedTestKey IMPACT_gitgen'
        # ssh-keygen got '-N' followed by an empty string. Older PowerShell versions
        # dropped the empty argument, and '-q' then became the passphrase (F14).
        Should -Invoke ssh-keygen -ModuleName 'IMPACT_Docker_GUI' -Times 1 -Exactly -ParameterFilter {
            $all = @($args); $n = [array]::IndexOf($all, '-N')
            ($all -contains '-t') -and $n -ge 0 -and $n + 1 -lt $all.Count -and $all[$n + 1] -eq ''
        }
        Should -Invoke Set-Clipboard -ModuleName 'IMPACT_Docker_GUI' -Times 1 -Exactly
        Should -Invoke Ensure-SshAgentRunning -ModuleName 'IMPACT_Docker_GUI' -Times 1 -Exactly
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Test-DockerDaemonReady (mocked)
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Test-DockerDaemonReady' -Tag Integration {
    # (F109) The old test only checked that the result was a [bool], so it also passed if
    # the function always returned $false. docker is now mocked, so each answer is known.
    BeforeAll {
        $script:dockerStubAdded = $false
        if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
            function global:docker { throw 'docker stub called without a mock' }
            $script:dockerStubAdded = $true
        }
    }
    AfterAll {
        if ($script:dockerStubAdded) { Remove-Item Function:\docker -ErrorAction SilentlyContinue }
    }

    It 'Returns true when docker info succeeds' {
        Mock docker -ModuleName 'IMPACT_Docker_GUI' { $global:LASTEXITCODE = 0; 'Server Version: 27.0.0' }
        Test-DockerDaemonReady | Should -BeTrue
        Should -Invoke docker -ModuleName 'IMPACT_Docker_GUI' -Times 1 -Exactly -ParameterFilter { $args -contains 'info' }
    }

    It 'Returns false when docker info fails (daemon not running)' {
        Mock docker -ModuleName 'IMPACT_Docker_GUI' { $global:LASTEXITCODE = 1; 'Cannot connect to the Docker daemon' }
        Test-DockerDaemonReady | Should -BeFalse
    }

    It 'Returns false (does not throw) when docker cannot be started at all' {
        Mock docker -ModuleName 'IMPACT_Docker_GUI' { throw 'The term docker is not recognized' }
        Test-DockerDaemonReady | Should -BeFalse
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Get-ContainerRuntimeInfo (mocked docker inspect)
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Get-ContainerRuntimeInfo with mock' -Tag Integration {
    It 'Extracts password and port from docker inspect output' {
        $state = New-TestSessionState
        $state.ContainerName = 'impact-testuser'

        # Mock docker to return predetermined output
        Mock docker {
            $allArgs = $args
            $flatArgs = @()
            foreach ($a in $allArgs) {
                if ($a -is [array]) { $flatArgs += $a } else { $flatArgs += $a }
            }
            $joined = $flatArgs -join ' '
            if ($joined -match 'range .Config.Env') {
                return @('PASSWORD=TestSecret', 'DISABLE_AUTH=false', 'USERID=1000')
            }
            if ($joined -match 'NetworkSettings.Ports') {
                return '8787'
            }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'

        $info = Get-ContainerRuntimeInfo -State $state
        $info.Password | Should -Be 'TestSecret'
        $info.Port | Should -Be '8787'
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Ensure-SshAgentRunning
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Ensure-SshAgentRunning' -Tag Integration {
    # (F109) The old test only checked "does not throw" with a real Windows service and a
    # real ssh-add, so it passed whatever the function did (and could start a UAC
    # prompt). The service and ssh-add are now mocked and the tests check what happens.
    BeforeAll {
        # Get-Service/Start-Service exist only on Windows, ssh-add only with OpenSSH.
        # Pester can only mock existing commands, so add stand-ins where they are
        # missing; AfterAll removes them again.
        $script:agentStubs = @()
        foreach ($name in 'Get-Service', 'Start-Service', 'ssh-add') {
            if (-not (Get-Command $name -ErrorAction SilentlyContinue)) {
                Set-Item -Path "Function:\global:$name" -Value ([scriptblock]::Create("throw '$name stub called without a mock'"))
                $script:agentStubs += $name
            }
        }
        $script:agentKey = Join-Path ([System.IO.Path]::GetTempPath()) 'impact_agent_test/id_ed25519_agenttest'
    }
    AfterAll {
        foreach ($name in $script:agentStubs) { Remove-Item "Function:\$name" -ErrorAction SilentlyContinue }
    }

    BeforeEach {
        # Never start or change a real service, and never elevate.
        Mock Start-Service -ModuleName 'IMPACT_Docker_GUI' { }
        Mock Start-Process -ModuleName 'IMPACT_Docker_GUI' { throw 'Ensure-SshAgentRunning tried to start an elevated process' }
    }

    It 'Adds the key to a running agent that does not have it yet' {
        Mock Get-Service -ModuleName 'IMPACT_Docker_GUI' { [pscustomobject]@{ Name = 'ssh-agent'; Status = 'Running' } }
        Mock ssh-add -ModuleName 'IMPACT_Docker_GUI' {
            if (@($args) -contains '-l') { $global:LASTEXITCODE = 1; 'The agent has no identities.' } else { $global:LASTEXITCODE = 0 }
        }

        Ensure-SshAgentRunning -SshKeyPath $script:agentKey

        Should -Invoke ssh-add -ModuleName 'IMPACT_Docker_GUI' -Times 1 -Exactly -ParameterFilter { @($args) -contains $script:agentKey }
        Should -Invoke Start-Service -ModuleName 'IMPACT_Docker_GUI' -Times 0 -Exactly
    }

    It 'Does not add the key again when the agent already has it' {
        Mock Get-Service -ModuleName 'IMPACT_Docker_GUI' { [pscustomobject]@{ Name = 'ssh-agent'; Status = 'Running' } }
        $keyPath = $script:agentKey
        Mock ssh-add -ModuleName 'IMPACT_Docker_GUI' {
            if (@($args) -contains '-l') { $global:LASTEXITCODE = 0; "256 SHA256:abcdef $keyPath (ED25519)" } else { $global:LASTEXITCODE = 0 }
        }

        Ensure-SshAgentRunning -SshKeyPath $script:agentKey

        Should -Invoke ssh-add -ModuleName 'IMPACT_Docker_GUI' -Times 0 -Exactly -ParameterFilter { @($args) -contains $script:agentKey }
    }

    It 'Starts a stopped agent service before adding the key' {
        $script:agentStatus = 'Stopped'
        Mock Get-Service -ModuleName 'IMPACT_Docker_GUI' { [pscustomobject]@{ Name = 'ssh-agent'; Status = $script:agentStatus } }
        Mock Start-Service -ModuleName 'IMPACT_Docker_GUI' { $script:agentStatus = 'Running' }
        Mock ssh-add -ModuleName 'IMPACT_Docker_GUI' {
            if (@($args) -contains '-l') { $global:LASTEXITCODE = 1; 'The agent has no identities.' } else { $global:LASTEXITCODE = 0 }
        }

        Ensure-SshAgentRunning -SshKeyPath $script:agentKey

        Should -Invoke Start-Service -ModuleName 'IMPACT_Docker_GUI' -Times 1 -Exactly
        Should -Invoke ssh-add -ModuleName 'IMPACT_Docker_GUI' -Times 1 -Exactly -ParameterFilter { @($args) -contains $script:agentKey }
    }

    It 'Returns quietly without calling ssh-add when the ssh-agent service does not exist' {
        Mock Get-Service -ModuleName 'IMPACT_Docker_GUI' { $null }
        Mock ssh-add -ModuleName 'IMPACT_Docker_GUI' { $global:LASTEXITCODE = 0 }

        { Ensure-SshAgentRunning -SshKeyPath $script:agentKey } | Should -Not -Throw

        Should -Invoke ssh-add -ModuleName 'IMPACT_Docker_GUI' -Times 0 -Exactly
        Should -Invoke Start-Service -ModuleName 'IMPACT_Docker_GUI' -Times 0 -Exactly
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Remote container flow: YAML parsing → path resolution → docker run command
#  Uses faked remote workstation paths matching the SSHD container structure.
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Remote container flow with faked workstation paths' -Tag Integration {
    BeforeAll {
        # sim_design.yaml with absolute POSIX paths (as it exists on the real remote workstation)
        $script:testDir = Join-Path $env:TEMP "impact_remote_flow_$([guid]::NewGuid().ToString('N').Substring(0,8))"
        New-Item -ItemType Directory -Path $script:testDir -Force | Out-Null
        $script:yamlFile = Join-Path $script:testDir 'sim_design.yaml'
        Set-Content -Path $script:yamlFile -Value @"
output_dir: /srv/model-storage/Base/outputs
synthpop_dir: /srv/model-storage/Base/inputs/synthpop
"@
    }

    AfterAll {
        Remove-Item -Recurse -Force -Path $script:testDir -ErrorAction SilentlyContinue
    }

    It 'Resolves remote YAML paths correctly from sim_design.yaml' {
        # Mock SSH so Get-YamlPathValue reads from the local file instead of SSHing
        Mock ssh { return (Get-Content $script:yamlFile -Raw) } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'remuser' -Location 'REMOTE@192.0.2.24'
        $remoteRepoBase = '/home/shared-account/Repositories/IMPACTncd_Germany'

        $outputDir  = Get-YamlPathValue -State $state -YamlPath $script:yamlFile -Key 'output_dir'  -BaseDir $remoteRepoBase
        $synthDir   = Get-YamlPathValue -State $state -YamlPath $script:yamlFile -Key 'synthpop_dir' -BaseDir $remoteRepoBase

        # Absolute /mnt paths are returned as-is (not joined with BaseDir)
        $outputDir  | Should -Be '/srv/model-storage/Base/outputs'
        $synthDir   | Should -Be '/srv/model-storage/Base/inputs/synthpop'
    }

    It 'Test-AndCreateDirectory accepts remote absolute mount paths (mocked SSH)' {
        Mock ssh { return 'EXISTS' } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'remuser' -Location 'REMOTE@192.0.2.24'
        $remoteOutput = '/srv/model-storage/Base/outputs'
        $remoteSynth  = '/srv/model-storage/Base/inputs/synthpop'

        (Test-AndCreateDirectory -State $state -Path $remoteOutput -PathKey 'output_dir')   | Should -BeTrue
        (Test-AndCreateDirectory -State $state -Path $remoteSynth  -PathKey 'synthpop_dir') | Should -BeTrue
    }

    It 'Builds a complete docker run command for the remote workstation' {
        $state = New-TestSessionState -UserName 'remuser' -Password 'RemPass!' -Location 'REMOTE@192.0.2.24'
        $state.SelectedRepo  = 'IMPACTncd_Germany'
        $state.ContainerName = 'IMPACTncd_Germany_remuser'
        $state.RemoteUser    = 'shared-account'

        $remoteRepoBase = '/home/shared-account/Repositories/IMPACTncd_Germany'

        $args = Build-DockerRunCommand -State $state `
            -Port '8787' `
            -UseVolumes $false `
            -HighCompute $true `
            -ImageName 'impactncd_germany' `
            -ProjectRoot  $remoteRepoBase `
            -OutputDir    '/srv/model-storage/Base/outputs' `
            -SynthpopDir  '/srv/model-storage/Base/inputs/synthpop' `
            -SshKeyPath   "/home/shared-account/.ssh/id_ed25519_remuser"

        $joined = $args -join ' '

        # Essentials
        $joined | Should -Match '^run -d --rm'
        $joined | Should -Match '--name IMPACTncd_Germany_remuser'
        $joined | Should -Match 'PASSWORD=RemPass!'

        # Remote-only high-compute flags
        $joined | Should -Match '--cpus 32'
        $joined | Should -Match '-m 384g'

        # Bind mounts point at the actual /mnt storage paths
        $joined | Should -Match 'type=bind,source=/srv/model-storage/Base/outputs'
        $joined | Should -Match 'type=bind,source=/srv/model-storage/Base/inputs/synthpop'

        # SSH key inside container
        $joined | Should -Match 'source=/home/shared-account/\.ssh/id_ed25519_remuser'
        $joined | Should -Match 'target=/keys/id_ed25519_remuser'
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Local container flow: sim_design_local.yaml with Windows paths
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Local container flow with sim_design_local.yaml' -Tag Integration {
    BeforeAll {
        # Create a fake local repo tree with outputs and synthpop directories
        $script:localRepo = Join-Path $env:TEMP "impact_local_flow_$([guid]::NewGuid().ToString('N').Substring(0,8))"
        $script:outputDir    = Join-Path $script:localRepo 'outputs'
        $script:synthpopDir  = Join-Path $script:localRepo 'inputs' 'synthpop'
        New-Item -ItemType Directory -Path $script:outputDir   -Force | Out-Null
        New-Item -ItemType Directory -Path $script:synthpopDir -Force | Out-Null

        # sim_design_local.yaml with relative paths (Windows style)
        $script:yamlFile = Join-Path $script:localRepo 'inputs' 'sim_design_local.yaml'
        Set-Content -Path $script:yamlFile -Value @"
output_dir: ./outputs
synthpop_dir: ./inputs/synthpop
"@
    }

    AfterAll {
        Remove-Item -Recurse -Force -Path $script:localRepo -ErrorAction SilentlyContinue
    }

    It 'Resolves local YAML paths without producing POSIX-style results' {
        $state = New-TestSessionState -Location 'LOCAL'
        $baseDir = ($script:localRepo -replace '\\', '/')

        $outputDir = Get-YamlPathValue -State $state -YamlPath $script:yamlFile -Key 'output_dir'  -BaseDir $baseDir
        $synthDir  = Get-YamlPathValue -State $state -YamlPath $script:yamlFile -Key 'synthpop_dir' -BaseDir $baseDir

        # Paths resolve against the Windows-rooted BaseDir, not a POSIX root
        $outputDir | Should -Not -Match '^\/'
        $synthDir  | Should -Not -Match '^\/'
        $outputDir | Should -Match 'outputs'
        $synthDir  | Should -Match 'synthpop'
    }

    It 'Test-AndCreateDirectory accepts the resolved local paths' {
        $state = New-TestSessionState -Location 'LOCAL'
        $baseDir = ($script:localRepo -replace '\\', '/')

        $outputDir = Get-YamlPathValue -State $state -YamlPath $script:yamlFile -Key 'output_dir'  -BaseDir $baseDir
        $synthDir  = Get-YamlPathValue -State $state -YamlPath $script:yamlFile -Key 'synthpop_dir' -BaseDir $baseDir

        (Test-AndCreateDirectory -State $state -Path $outputDir -PathKey 'output_dir')   | Should -BeTrue
        (Test-AndCreateDirectory -State $state -Path $synthDir  -PathKey 'synthpop_dir') | Should -BeTrue
    }

    It 'Builds a complete docker run command for LOCAL mode' {
        $state = New-TestSessionState -UserName 'localuser' -Password 'LocPass!' -Location 'LOCAL'
        $state.SelectedRepo  = 'IMPACTncd_Germany'
        $state.ContainerName = 'IMPACTncd_Germany_localuser'

        $args = Build-DockerRunCommand -State $state `
            -Port '8787' `
            -UseVolumes $false `
            -ImageName 'impactncd_germany' `
            -ProjectRoot  $script:localRepo `
            -OutputDir    $script:outputDir `
            -SynthpopDir  $script:synthpopDir `
            -SshKeyPath   "C:\Users\localuser\.ssh\id_ed25519_localuser"

        $joined = $args -join ' '

        $joined | Should -Match '^run -d --rm'
        $joined | Should -Match '--name IMPACTncd_Germany_localuser'
        $joined | Should -Match 'PASSWORD=LocPass!'
        # Should NOT have high-compute flags
        $joined | Should -Not -Match '--cpus'
        $joined | Should -Not -Match '-m 384g'
        # Image is last
        $args[-1] | Should -Be 'impactncd_germany'
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Build-DockerRunCommand integration (end-to-end assembly)
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Build-DockerRunCommand end-to-end' -Tag Integration {
    It 'Produces a valid docker run command string for LOCAL with volumes' {
        $state = New-TestSessionState -UserName 'inttest' -Password 'IntPass!'
        $state.SelectedRepo = 'IMPACTncd_Germany'
        $state.ContainerName = 'impact-inttest'

        $args = Build-DockerRunCommand -State $state `
            -Port '9999' `
            -UseVolumes $true `
            -HighCompute $false `
            -ImageName 'impactncd_germany' `
            -ProjectRoot 'C:\repos\IMPACTncd_Germany' `
            -OutputDir 'C:\repos\IMPACTncd_Germany\outputs' `
            -SynthpopDir 'C:\repos\IMPACTncd_Germany\inputs\synthpop' `
            -SshKeyPath 'C:\Users\inttest\.ssh\id_ed25519_inttest'

        $joined = $args -join ' '

        # Verify essential structure
        $joined | Should -Match '^run -d --rm'
        $joined | Should -Match '--name impact-inttest'
        $joined | Should -Match 'PASSWORD=IntPass!'
        $joined | Should -Match '9999:8787'
        # Volume names now include the container name (repo + user), F48
        $joined | Should -Match 'impactncd_output_impact-inttest'
        $joined | Should -Match 'impactncd_synthpop_impact-inttest'
        $joined | Should -Match 'impactncd_germany$'  # image name is last
    }

    It 'Produces a valid docker run command for REMOTE with bind mounts and high compute' {
        $state = New-TestSessionState -UserName 'remuser' -Password 'RemPass!' -Location 'REMOTE@192.0.2.24'
        $state.SelectedRepo = 'IMPACTncd_Germany'
        $state.ContainerName = 'impact-remuser'

        $args = Build-DockerRunCommand -State $state `
            -Port '8787' `
            -UseVolumes $false `
            -HighCompute $true `
            -ImageName 'impactncd_germany' `
            -ProjectRoot '/home/shared-account/Repositories/IMPACTncd_Germany' `
            -OutputDir '/srv/model-storage/Base/outputs' `
            -SynthpopDir '/srv/model-storage/Base/inputs/synthpop' `
            -SshKeyPath '/home/shared-account/.ssh/id_ed25519_remuser'

        $joined = $args -join ' '

        $joined | Should -Match '--cpus 32'
        $joined | Should -Match '-m 384g'
        $joined | Should -Match 'type=bind,source=/srv/model-storage/Base/outputs'
        $joined | Should -Match 'type=bind,source=/srv/model-storage/Base/inputs/synthpop'
        $joined | Should -Not -Match 'impactncd_output_'  # no volume names in bind mode
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  GitHub SSH Key API helpers (mocked)
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'GitHub SSH Key API helpers' -Tag Integration {
    It 'Add-GitHubSshKey calls the correct API endpoint' {
        Mock Invoke-RestMethod {
            return @{ id = 12345; key = 'ssh-ed25519 AAAA...' }
        } -ModuleName 'IMPACT_Docker_GUI'

        $result = Add-GitHubSshKey -PublicKey 'ssh-ed25519 AAAAtest' -Title 'CI Test Key' -Token 'ghp_fake'
        # Function returns just the .id, not the full response
        $result | Should -Be 12345

        Should -Invoke Invoke-RestMethod -ModuleName 'IMPACT_Docker_GUI' -ParameterFilter {
            $Uri -eq 'https://api.github.com/user/keys' -and $Method -eq 'Post'
        }
    }

    It 'Remove-GitHubSshKey calls DELETE with correct key ID' {
        Mock Invoke-RestMethod {} -ModuleName 'IMPACT_Docker_GUI'

        Remove-GitHubSshKey -KeyId 12345 -Token 'ghp_fake'

        Should -Invoke Invoke-RestMethod -ModuleName 'IMPACT_Docker_GUI' -ParameterFilter {
            $Uri -eq 'https://api.github.com/user/keys/12345' -and $Method -eq 'Delete'
        }
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Show-GitCommitDialog in NonInteractive mode
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Show-GitCommitDialog in NonInteractive mode' -Tag Integration {
    BeforeEach {
        Enable-NonInteractiveMode
    }
    AfterEach {
        Disable-NonInteractiveMode
    }

    It 'Returns null (skips dialog) in NonInteractive mode' {
        $result = Show-GitCommitDialog -ChangesText 'M some-file.R'
        $result | Should -BeNullOrEmpty
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Ensure-Prerequisites in NonInteractive mode
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Ensure-Prerequisites in NonInteractive mode' -Tag Integration {
    BeforeEach {
        Enable-NonInteractiveMode
    }
    AfterEach {
        Disable-NonInteractiveMode
    }

    It 'Loads WinForms without showing dialogs' {
        $dockerPresent = [bool](Get-Command docker -ErrorAction SilentlyContinue)
        $sshPresent = [bool](Get-Command ssh -ErrorAction SilentlyContinue)
        if (-not $dockerPresent -or -not $sshPresent) {
            Set-ItResult -Skipped -Because 'Docker CLI or SSH not installed'
        }
        $state = New-TestSessionState
        $result = Ensure-Prerequisites -State $state
        $result | Should -BeTrue
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Write-Log (verify no crashes under various levels)
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Write-Log' -Tag Integration {
    # (F109) The old tests only checked "does not throw", which also passes when nothing
    # is logged at all. They now point the module's log file at a temp file and check what
    # arrives there and on the console.
    # Documented behaviour: every level, Debug included, is written to the log FILE;
    # Debug lines appear on the CONSOLE only when Debug Mode is switched on.
    BeforeAll {
        $script:wlFile = Join-Path ([System.IO.Path]::GetTempPath()) "impact_writelog_$([guid]::NewGuid().ToString('N').Substring(0,8)).log"
        # Remember the module's own log settings and restore them in AfterAll, so the
        # other tests keep logging as before.
        $script:wlSaved = InModuleScope 'IMPACT_Docker_GUI' { @{ LogFile = $script:LogFile; LogInit = $script:LogInit; Debug = $script:GlobalDebugFlag } }
        InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ File = $script:wlFile } {
            param($File)
            $script:LogFile = $File
            $script:LogInit = $true   # skip Initialize-Logging: it would pick the default log path
        }
    }
    AfterAll {
        InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ Saved = $script:wlSaved } {
            param($Saved)
            $script:LogFile = $Saved.LogFile
            $script:LogInit = $Saved.LogInit
            $script:GlobalDebugFlag = $Saved.Debug
        }
        Remove-Item -LiteralPath $script:wlFile -Force -ErrorAction SilentlyContinue
    }

    BeforeEach {
        Mock Write-Host -ModuleName 'IMPACT_Docker_GUI' { }
    }

    It 'Writes Info, Warn and Error lines with their level to the log file and the console' {
        $tag = [guid]::NewGuid().ToString('N')
        Write-Log "info-$tag" 'Info'
        Write-Log "warn-$tag" 'Warn'
        Write-Log "error-$tag" 'Error'

        $content = Get-Content -LiteralPath $script:wlFile -Raw
        $content | Should -Match "\[Info\] info-$tag"
        $content | Should -Match "\[Warn\] warn-$tag"
        $content | Should -Match "\[Error\] error-$tag"
        Should -Invoke Write-Host -ModuleName 'IMPACT_Docker_GUI' -Times 1 -Exactly -ParameterFilter { "$Object" -eq "[INFO]  info-$tag" }
        Should -Invoke Write-Host -ModuleName 'IMPACT_Docker_GUI' -Times 1 -Exactly -ParameterFilter { "$Object" -eq "[WARN]  warn-$tag" }
        Should -Invoke Write-Host -ModuleName 'IMPACT_Docker_GUI' -Times 1 -Exactly -ParameterFilter { "$Object" -eq "[ERROR] error-$tag" }
    }

    It 'Writes Debug lines to the file but not to the console when Debug Mode is off' {
        InModuleScope 'IMPACT_Docker_GUI' { $script:GlobalDebugFlag = $false }
        $tag = [guid]::NewGuid().ToString('N')
        Write-Log "debug-$tag" 'Debug'

        Get-Content -LiteralPath $script:wlFile -Raw | Should -Match "\[Debug\] debug-$tag"
        Should -Invoke Write-Host -ModuleName 'IMPACT_Docker_GUI' -Times 0 -Exactly -ParameterFilter { "$Object" -like "*debug-$tag*" }
    }

    It 'Shows Debug lines on the console when Debug Mode is on' {
        InModuleScope 'IMPACT_Docker_GUI' { $script:GlobalDebugFlag = $true }
        try {
            $tag = [guid]::NewGuid().ToString('N')
            Write-Log "debug-$tag" 'Debug'
            Should -Invoke Write-Host -ModuleName 'IMPACT_Docker_GUI' -Times 1 -Exactly -ParameterFilter { "$Object" -eq "[DEBUG] debug-$tag" }
        } finally {
            InModuleScope 'IMPACT_Docker_GUI' { $script:GlobalDebugFlag = $false }
        }
    }

    It 'Rejects an unknown level instead of logging it silently' {
        { Write-Log 'x' 'Verbose' } | Should -Throw
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Get-GitRepositoryState - local mode (mocked git)
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Get-GitRepositoryState (local, mocked)' -Tag Integration {
    It 'Returns HasChanges=$true when git status reports changes' {
        Mock git {
            $allArgs = $args
            $flatArgs = @()
            foreach ($a in $allArgs) {
                if ($a -is [array]) { $flatArgs += $a } else { $flatArgs += $a }
            }
            $joined = $flatArgs -join ' '
            if ($joined -match 'status --porcelain') {
                return @(' M src/app.R', '?? new_file.R')
            }
            if ($joined -match 'rev-parse --abbrev-ref') {
                return 'main'
            }
            if ($joined -match 'remote get-url') {
                return 'git@github.com:user/repo.git'
            }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'LOCAL'
        $result = Get-GitRepositoryState -State $state -RepoPath $env:TEMP -IsRemote $false

        $result | Should -Not -BeNullOrEmpty
        $result.HasChanges | Should -BeTrue
        $result.StatusText | Should -Match 'app\.R'
        $result.Branch | Should -Be 'main'
        $result.Remote | Should -Match 'github\.com'
    }

    It 'Returns HasChanges=$false when working tree is clean' {
        Mock git {
            $allArgs = $args
            $flatArgs = @()
            foreach ($a in $allArgs) {
                if ($a -is [array]) { $flatArgs += $a } else { $flatArgs += $a }
            }
            $joined = $flatArgs -join ' '
            if ($joined -match 'status --porcelain') {
                return @()
            }
            if ($joined -match 'rev-parse --abbrev-ref') {
                return 'develop'
            }
            if ($joined -match 'remote get-url') {
                return 'git@github.com:user/repo.git'
            }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'LOCAL'
        $result = Get-GitRepositoryState -State $state -RepoPath $env:TEMP -IsRemote $false

        $result | Should -Not -BeNullOrEmpty
        $result.HasChanges | Should -BeFalse
        $result.Branch | Should -Be 'develop'
    }

    It 'Returns null when RepoPath is empty' {
        $state = New-TestSessionState -Location 'LOCAL'
        $result = Get-GitRepositoryState -State $state -RepoPath '' -IsRemote $false
        $result | Should -BeNullOrEmpty
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Get-GitRepositoryState - remote mode (mocked SSH)
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Get-GitRepositoryState (remote, mocked SSH)' -Tag Integration {
    It 'Parses combined SSH output into status/branch/remote' {
        Mock ssh {
            # Simulated output: each section starts with a marker line printed by
            # the remote command (status lines, branch, remote URL, ahead count, ops)
            return @(
                '__IMPACT_STATUS__'
                ' M inputs/sim_design.yaml'
                '__IMPACT_BRANCH__'
                'main'
                '__IMPACT_REMOTE__'
                'git@github.com:IMPACT/repo.git'
                '__IMPACT_AHEAD__'
                '0'
                '__IMPACT_OP__'
            )
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'REMOTE@10.0.0.5'
        $result = Get-GitRepositoryState -State $state -RepoPath '/home/user/repo' -IsRemote $true

        $result | Should -Not -BeNullOrEmpty
        $result.HasChanges | Should -BeTrue
        $result.StatusText | Should -Match 'sim_design'
        $result.Branch | Should -Be 'main'
        $result.Remote | Should -Match 'github\.com'
    }

    It 'Returns HasChanges=$false for clean remote repo' {
        Mock ssh {
            # No porcelain lines after the status marker: clean repo
            return @(
                '__IMPACT_STATUS__'
                '__IMPACT_BRANCH__'
                'feature-branch'
                '__IMPACT_REMOTE__'
                'git@github.com:IMPACT/repo.git'
                '__IMPACT_AHEAD__'
                '0'
                '__IMPACT_OP__'
            )
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'REMOTE@10.0.0.5'
        $result = Get-GitRepositoryState -State $state -RepoPath '/home/user/repo' -IsRemote $true

        $result | Should -Not -BeNullOrEmpty
        $result.HasChanges | Should -BeFalse
        $result.Branch | Should -Be 'feature-branch'
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Invoke-GitChangeDetection (mocked - NonInteractive, no dialog)
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Invoke-GitChangeDetection in NonInteractive mode' -Tag Integration {
    BeforeEach {
        Enable-NonInteractiveMode
    }
    AfterEach {
        Disable-NonInteractiveMode
    }

    It 'Does nothing when there are no changes' {
        Mock git {
            $allArgs = $args
            $flatArgs = @()
            foreach ($a in $allArgs) {
                if ($a -is [array]) { $flatArgs += $a } else { $flatArgs += $a }
            }
            $joined = $flatArgs -join ' '
            if ($joined -match 'status --porcelain') { return @() }
            if ($joined -match 'rev-parse --abbrev-ref') { return 'main' }
            if ($joined -match 'remote get-url') { return 'git@github.com:u/r.git' }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'LOCAL'
        # Should complete without error and without committing
        { Invoke-GitChangeDetection -State $state -RepoPath $env:TEMP -IsRemote $false } | Should -Not -Throw
    }

    It 'Skips commit when dialog returns null (NonInteractive)' {
        Mock git {
            $allArgs = $args
            $flatArgs = @()
            foreach ($a in $allArgs) {
                if ($a -is [array]) { $flatArgs += $a } else { $flatArgs += $a }
            }
            $joined = $flatArgs -join ' '
            if ($joined -match 'status --porcelain') { return @(' M file.R') }
            if ($joined -match 'rev-parse --abbrev-ref') { return 'main' }
            if ($joined -match 'remote get-url') { return 'git@github.com:u/r.git' }
            # Read-only checks for unpushed commits and an unfinished merge/rebase
            if ($joined -match 'rev-list --count|rev-parse --git-dir') { return '' }
            # If we get here, commit/push is being attempted, so fail
            throw "git commit/push should not be called in NonInteractive mode without dialog"
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'LOCAL'
        # NonInteractive mode => Show-GitCommitDialog returns $null => no commit
        { Invoke-GitChangeDetection -State $state -RepoPath $env:TEMP -IsRemote $false } | Should -Not -Throw
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Remote container metadata (Write / Read / Remove) - mocked SSH
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Remote container metadata lifecycle (mocked SSH)' -Tag Integration {
    BeforeAll {
        # Capture what SSH commands the functions send
        $script:sshCommands = @()
    }

    It 'Write-RemoteContainerMetadata sends base64-encoded JSON via SSH' {
        $script:sshCommands = @()
        Mock ssh {
            $script:sshCommands += ($args -join ' ')
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'metauser' -Password 'MetaPass!' -Location 'REMOTE@10.0.0.1'
        $state.ContainerName = 'impact-metauser'
        $state.SelectedRepo  = 'IMPACTncd_Germany'

        Write-RemoteContainerMetadata -State $state -Port '8787' -UseVolumes $false

        $script:sshCommands.Count | Should -BeGreaterThan 0
        $lastCmd = $script:sshCommands[-1]
        # Should contain mkdir and base64 decode
        $lastCmd | Should -Match 'mkdir -p /tmp/impactncd'
        $lastCmd | Should -Match 'base64 -d'
        $lastCmd | Should -Match 'impact-metauser\.json'
        # The RStudio password must not be stored in the shared /tmp file (F40)
        $b64 = [regex]::Match($lastCmd, 'echo (\S+) \| base64 -d').Groups[1].Value
        $json = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b64))
        # The "password" key is present for older IMPACT versions (they read it under
        # StrictMode), but its value is always empty: no secret is stored (X-2).
        ($json | ConvertFrom-Json).password | Should -Be ''
        $json | Should -Not -Match 'MetaPass'
    }

    It 'Write-RemoteContainerMetadata is a no-op for LOCAL mode' {
        $script:sshCommands = @()
        Mock ssh {
            $script:sshCommands += ($args -join ' ')
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'LOCAL'
        Write-RemoteContainerMetadata -State $state -Port '8787' -UseVolumes $false

        $script:sshCommands.Count | Should -Be 0
    }

    It 'Read-RemoteContainerMetadata deserialises JSON from SSH output' {
        $jsonPayload = '{"container":"impact-metauser","repo":"IMPACTncd_Germany","user":"metauser","port":"8787"}'
        Mock ssh {
            return $jsonPayload
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'metauser' -Location 'REMOTE@10.0.0.1'
        $state.ContainerName = 'impact-metauser'
        $result = Read-RemoteContainerMetadata -State $state

        $result | Should -Not -BeNullOrEmpty
        $result.container | Should -Be 'impact-metauser'
        $result.repo      | Should -Be 'IMPACTncd_Germany'
        $result.user      | Should -Be 'metauser'
        $result.port      | Should -Be '8787'
    }

    It 'Read-RemoteContainerMetadata returns null for LOCAL mode' {
        $state = New-TestSessionState -Location 'LOCAL'
        $result = Read-RemoteContainerMetadata -State $state
        $result | Should -BeNullOrEmpty
    }

    It 'Read-RemoteContainerMetadata returns null when SSH returns nothing' {
        Mock ssh { return $null } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'REMOTE@10.0.0.1'
        $state.ContainerName = 'impact-nobody'
        $result = Read-RemoteContainerMetadata -State $state
        $result | Should -BeNullOrEmpty
    }

    It 'Remove-RemoteContainerMetadata sends rm -f command via SSH' {
        $script:sshCommands = @()
        Mock ssh {
            $script:sshCommands += ($args -join ' ')
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'metauser' -Location 'REMOTE@10.0.0.1'
        $state.ContainerName = 'impact-metauser'
        Remove-RemoteContainerMetadata -State $state

        $script:sshCommands.Count | Should -BeGreaterThan 0
        $script:sshCommands[-1] | Should -Match 'rm -f'
        $script:sshCommands[-1] | Should -Match 'impact-metauser\.json'
    }

    It 'Remove-RemoteContainerMetadata is a no-op for LOCAL mode' {
        $script:sshCommands = @()
        Mock ssh {
            $script:sshCommands += ($args -join ' ')
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'LOCAL'
        Remove-RemoteContainerMetadata -State $state

        $script:sshCommands.Count | Should -Be 0
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Test-RemoteSSHKeyFiles (mocked SSH)
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Test-RemoteSSHKeyFiles (mocked SSH)' -Tag Integration {
    BeforeAll {
        # Pester can only mock a command that exists. On a machine without the
        # OpenSSH client (for example a Linux CI box) we add an empty 'ssh'
        # function for the duration of this block, so the Mocks below work.
        $script:addedSshStub = $false
        if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
            function global:ssh { }
            $script:addedSshStub = $true
        }
    }
    AfterAll {
        if ($script:addedSshStub) { Remove-Item function:global:ssh -ErrorAction SilentlyContinue }
    }

    It 'Returns true for LOCAL mode (no remote check needed)' {
        $state = New-TestSessionState -Location 'LOCAL'
        $result = Test-RemoteSSHKeyFiles -State $state
        $result | Should -BeTrue
    }

    It 'Returns true when the private key exists on remote' {
        Mock ssh {
            return 'IMPACT_KEY_OK'
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'sshuser' -Location 'REMOTE@10.0.0.5'
        $result = Test-RemoteSSHKeyFiles -State $state
        $result | Should -BeTrue
        $state.Metadata['RemoteSshCheckStatus'] | Should -Be 'OK'
        $state.Metadata['RemoteSshCheckMessage'] | Should -BeNullOrEmpty
    }

    It 'Only checks the private key (known_hosts is no longer required)' {
        $script:sshCommands = @()
        Mock ssh {
            $script:sshCommands += ($args -join ' ')
            return 'IMPACT_KEY_OK'
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'sshuser' -Location 'REMOTE@10.0.0.5'
        Test-RemoteSSHKeyFiles -State $state | Should -BeTrue
        $script:sshCommands.Count | Should -Be 1
        $script:sshCommands[0] | Should -Match 'id_ed25519_sshuser'
        $script:sshCommands[0] | Should -Not -Match 'known_hosts'
    }

    It 'Returns false and reports KeyMissing when the key file is missing' {
        Mock ssh {
            return 'IMPACT_KEY_MISSING'
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'sshuser' -Location 'REMOTE@10.0.0.5'
        $result = Test-RemoteSSHKeyFiles -State $state
        $result | Should -BeFalse
        $state.Metadata['RemoteSshCheckStatus'] | Should -Be 'KeyMissing'
        $state.Metadata['RemoteSshCheckMessage'] | Should -Match 'start it again'
    }

    It 'Reports Unreachable (not "key missing") when the workstation cannot be reached' {
        Mock ssh {
            # What ssh prints on stderr when the VPN is off; with 2>&1 it arrives as an ErrorRecord.
            [System.Management.Automation.ErrorRecord]::new(
                [System.Exception]::new('ssh: connect to host 10.0.0.5 port 22: Connection timed out'),
                'NativeCommandError', [System.Management.Automation.ErrorCategory]::NotSpecified, $null)
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'sshuser' -Location 'REMOTE@10.0.0.5'
        $result = Test-RemoteSSHKeyFiles -State $state
        $result | Should -BeFalse
        $state.Metadata['RemoteSshCheckStatus'] | Should -Be 'Unreachable'
        $state.Metadata['RemoteSshCheckMessage'] | Should -Match 'VPN'
        $state.Metadata['RemoteSshCheckMessage'] | Should -Match '10\.0\.0\.5'
    }

    It 'Reports LoginFailed when the workstation refuses the key' {
        Mock ssh {
            'shared-account@10.0.0.5: Permission denied (publickey,password).'
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'sshuser' -Location 'REMOTE@10.0.0.5'
        Test-RemoteSSHKeyFiles -State $state | Should -BeFalse
        $state.Metadata['RemoteSshCheckStatus'] | Should -Be 'LoginFailed'
    }

    It 'Returns false when SSH connection itself fails' {
        Mock ssh {
            throw 'Connection refused'
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'sshuser' -Location 'REMOTE@10.0.0.5'
        $result = Test-RemoteSSHKeyFiles -State $state
        $result | Should -BeFalse
        $state.Metadata['RemoteSshCheckStatus'] | Should -Be 'Unreachable'
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Start-DockerDesktopIfNeeded (mocked)
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Start-DockerDesktopIfNeeded (mocked)' -Tag Integration {
    # Start-Service only exists on Windows and docker only where it is installed. Pester
    # can only mock existing commands, so add stand-ins where they are missing (they are
    # always mocked below and removed again in AfterAll).
    BeforeAll {
        $script:ddStubs = @()
        foreach ($name in 'Start-Service', 'docker') {
            if (-not (Get-Command $name -ErrorAction SilentlyContinue)) {
                Set-Item -Path "Function:\global:$name" -Value ([scriptblock]::Create("throw '$name stub called without a mock'"))
                $script:ddStubs += $name
            }
        }
    }
    AfterAll {
        foreach ($name in $script:ddStubs) { Remove-Item "Function:\$name" -ErrorAction SilentlyContinue }
    }

    It 'Returns true immediately when Docker daemon is already running' {
        Mock docker {
            # Simulate "docker info" succeeding
            $global:LASTEXITCODE = 0
            return 'Server: Docker Engine'
        } -ModuleName 'IMPACT_Docker_GUI'

        $result = Start-DockerDesktopIfNeeded -TimeoutSeconds 2
        $result | Should -BeTrue
    }

    It 'Returns false when Docker is unavailable and Docker Desktop not found' {
        Mock docker {
            $global:LASTEXITCODE = 1
            throw 'Cannot connect to the Docker daemon'
        } -ModuleName 'IMPACT_Docker_GUI'
        Mock Test-Path { return $false } -ModuleName 'IMPACT_Docker_GUI'
        Mock Start-Service {} -ModuleName 'IMPACT_Docker_GUI'
        Mock Start-Sleep {} -ModuleName 'IMPACT_Docker_GUI'

        $result = Start-DockerDesktopIfNeeded -TimeoutSeconds 1
        $result | Should -BeFalse
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  Show-CredentialDialog - NonInteractive with GitHub username validation
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Show-CredentialDialog NonInteractive with GitHub validation' -Tag Integration {
    BeforeEach {
        Enable-NonInteractiveMode
    }
    AfterEach {
        Disable-NonInteractiveMode
    }

    It 'Succeeds when GitHub username is valid' {
        Mock Invoke-RestMethod {
            return @{ login = 'testuser'; id = 42 }
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'testuser' -Password 'pass123'
        $result = Show-CredentialDialog -State $state
        $result | Should -Be 'next'
        $state.UserName | Should -Be 'testuser'
    }

    It 'Fails when GitHub username does not exist' {
        Mock Invoke-RestMethod {
            $resp = New-Object System.Net.Http.HttpResponseMessage
            $resp.StatusCode = [System.Net.HttpStatusCode]::NotFound
            $exception = [Microsoft.PowerShell.Commands.HttpResponseException]::new("404", $resp)
            throw ([System.Management.Automation.ErrorRecord]::new(
                $exception, 'WebCmdletWebResponseException',
                [System.Management.Automation.ErrorCategory]::InvalidOperation, $null))
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'bogus-nonexistent-xyz' -Password 'pass123'
        $result = Show-CredentialDialog -State $state
        $result | Should -Be 'cancel'
    }

    It 'Fails when UserName is not pre-set' {
        $state = New-TestSessionState -UserName '' -Password 'pass123'
        $result = Show-CredentialDialog -State $state
        $result | Should -Be 'cancel'
    }

    It 'Normalizes username to lowercase before validation' {
        Mock Invoke-RestMethod {
            return @{ login = 'mixedcase'; id = 99 }
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'MixedCase' -Password 'pass123'
        $result = Show-CredentialDialog -State $state
        $result | Should -Be 'next'
        $state.UserName | Should -Be 'mixedcase'

        Should -Invoke Invoke-RestMethod -ModuleName 'IMPACT_Docker_GUI' -Times 1 -ParameterFilter {
            $Uri -eq 'https://api.github.com/users/mixedcase'
        }
    }
}

# Artifact persistence is handled by Invoke-Tests.ps1 (only on failure/skip).

# =============================================================================
#  Batch B6a: credential dialog (NonInteractive) and remote docker login
# =============================================================================
Describe 'Show-CredentialDialog NonInteractive: GitHub unreachable or bad input' -Tag Integration {
    BeforeEach {
        Enable-NonInteractiveMode
    }
    AfterEach {
        Disable-NonInteractiveMode
    }

    # Show-CredentialDialog also contains the WinForms/System.Drawing dialog code, which
    # cannot be loaded on Linux/macOS (the other Show-CredentialDialog tests above fail
    # there for that reason), so these tests only run on Windows.
    It 'Continues (does not cancel) when GitHub cannot be reached' -Skip:(-not $IsWindows) {
        Mock Invoke-RestMethod {
            throw [System.Net.Http.HttpRequestException]::new('No such host is known.')
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'offlineuser' -Password 'OfflinePass99!'
        Show-CredentialDialog -State $state | Should -Be 'next'
        $state.UserName | Should -Be 'offlineuser'
    }

    It 'Cancels for an e-mail address without asking GitHub' -Skip:(-not $IsWindows) {
        Mock Invoke-RestMethod {
            return [pscustomobject]@{ login = 'x'; type = 'User' }
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'j.doe@institute.de' -Password 'Pass12345!'
        Show-CredentialDialog -State $state | Should -Be 'cancel'
        Should -Invoke Invoke-RestMethod -ModuleName 'IMPACT_Docker_GUI' -Times 0 -Exactly
    }

    It 'Cancels for an organisation name' -Skip:(-not $IsWindows) {
        Mock Invoke-RestMethod {
            return [pscustomobject]@{ login = 'impact-ncd'; type = 'Organization' }
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'impact-ncd' -Password 'Pass12345!'
        Show-CredentialDialog -State $state | Should -Be 'cancel'
    }
}

Describe 'Ensure-RemoteDockerLogin (mocked SSH)' -Tag Integration {
    BeforeAll {
        # Pester can only mock a command that exists. On machines without an ssh client
        # (e.g. a minimal Linux CI image) a do-nothing stand-in is created for these tests.
        $script:b6aCreatedSshStub = $false
        if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
            function global:ssh { }
            $script:b6aCreatedSshStub = $true
        }
    }
    AfterAll {
        if ($script:b6aCreatedSshStub) { Remove-Item function:global:ssh -ErrorAction SilentlyContinue }
    }

    It 'Reads multi-line .env output, logs in to the right registry and keeps the password off the command line' {
        $script:b6aSshCalls = [System.Collections.Generic.List[object]]::new()
        Mock ssh {
            $script:b6aSshCalls.Add(@($args))
            if ([string]$args[-1] -like 'cat *') {
                # Native command output arrives as one string per line.
                return @('# registry login', 'GHCR_USERNAME=ghuser', 'GHCR_TOKEN=ghp_SeCrEt123')
            }
            return 'Login Succeeded'
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'REMOTE@10.0.0.9'
        Ensure-RemoteDockerLogin -State $state -ProjectRoot '/srv/repo' | Should -BeTrue

        $script:b6aSshCalls.Count | Should -Be 2
        $loginArgs = @($script:b6aSshCalls[1])
        [string]$loginArgs[-1] | Should -Match "docker login 'ghcr\.io' -u 'ghuser' --password-stdin"
        ($loginArgs -join ' ') | Should -Not -Match 'ghp_SeCrEt123'
        $pwB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes('ghp_SeCrEt123'))
        ($loginArgs -join ' ') | Should -Not -Match ([regex]::Escape($pwB64))
        # '-n' would cut off standard input, through which the password is sent.
        $loginArgs | Should -Not -Contain '-n'
    }

    It 'Does not log in when the .env user name contains shell characters' {
        Mock ssh {
            if ([string]$args[-1] -like 'cat *') { return @("DOCKERHUB_USERNAME=bad'name", 'DOCKERHUB_TOKEN=tok') }
            return 'Login Succeeded'
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'REMOTE@10.0.0.9'
        Ensure-RemoteDockerLogin -State $state -ProjectRoot '/srv/repo' | Should -BeFalse
        # Only the 'cat .env' call happened, no login attempt.
        Should -Invoke ssh -ModuleName 'IMPACT_Docker_GUI' -Times 1 -Exactly
    }
}


# ═══════════════════════════════════════════════════════════════════════════════
#  Git commit flow on Stop: status parsing, merge guard, commit and push checks
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Get-GitRepositoryState: every status code, ahead count and unfinished merge' -Tag Integration {
    BeforeAll {
        # Pester can only mock a command that exists. Some CI machines have no
        # ssh client, so add a throw-away global stub that the mocks replace.
        $script:addedSshStub = $false
        if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
            function global:ssh { throw 'ssh stub called without a mock' }
            $script:addedSshStub = $true
        }
    }
    AfterAll {
        if ($script:addedSshStub) { Remove-Item -Path function:global:ssh -ErrorAction SilentlyContinue }
    }

    It 'Local: counts staged, deleted, renamed and conflicted files and reads ahead + merge state' {
        $gitDir = Join-Path $TestDrive 'dotgit'
        New-Item -ItemType Directory -Path $gitDir -Force | Out-Null
        Set-Content -Path (Join-Path $gitDir 'MERGE_HEAD') -Value 'abc'
        $script:fakeGitDir = $gitDir
        Mock git {
            $joined = ($args | ForEach-Object { "$_" }) -join ' '
            if ($joined -match 'status --porcelain') { return @('M  staged.R', ' D deleted.R', 'R  old.R -> new.R', 'UU conflict.R') }
            if ($joined -match 'rev-parse --abbrev-ref') { return 'main' }
            if ($joined -match 'remote get-url') { return 'git@github.com:u/r.git' }
            if ($joined -match 'rev-list --count') { return '3' }
            if ($joined -match 'rev-parse --git-dir') { return $script:fakeGitDir }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'LOCAL'
        $result = Get-GitRepositoryState -State $state -RepoPath $TestDrive -IsRemote $false

        $result.HasChanges | Should -BeTrue
        ($result.StatusText -split "`n").Count | Should -Be 4
        $result.Branch | Should -Be 'main'
        $result.Ahead | Should -Be 3
        $result.HasUpstream | Should -BeTrue
        @($result.Conflicts) | Should -Be @('conflict.R')
        $result.OperationInProgress | Should -Be 'merge'
    }

    It 'Local: reports no upstream when rev-list prints nothing' {
        Mock git {
            $joined = ($args | ForEach-Object { "$_" }) -join ' '
            if ($joined -match 'status --porcelain') { return @() }
            if ($joined -match 'rev-parse --abbrev-ref') { return 'new-branch' }
            return $null
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'LOCAL'
        $result = Get-GitRepositoryState -State $state -RepoPath $TestDrive -IsRemote $false
        $result.HasChanges | Should -BeFalse
        $result.HasUpstream | Should -BeFalse
        $result.Ahead | Should -Be 0
        $result.OperationInProgress | Should -Be ''
    }

    It 'Local: returns null (not "no changes") when git status fails' {
        Mock git {
            $joined = ($args | ForEach-Object { "$_" }) -join ' '
            if ($joined -match 'status --porcelain') { $global:LASTEXITCODE = 128; return $null }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'LOCAL'
        Get-GitRepositoryState -State $state -RepoPath $TestDrive -IsRemote $false | Should -BeNullOrEmpty
    }

    It 'Remote: reads sections by marker, so unusual status codes are never taken as the branch' {
        Mock ssh {
            return @(
                '__IMPACT_STATUS__'
                'M  staged.R'
                ' D deleted.R'
                'UU conflict.R'
                '__IMPACT_BRANCH__'
                'main'
                '__IMPACT_REMOTE__'
                'git@github.com:IMPACT/repo.git'
                '__IMPACT_AHEAD__'
                '__IMPACT_OP__'
                'rebase-merge'
            )
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'REMOTE@10.0.0.5'
        $result = Get-GitRepositoryState -State $state -RepoPath '/home/user/repo' -IsRemote $true
        $result.HasChanges | Should -BeTrue
        $result.StatusText | Should -Match 'staged\.R'
        $result.StatusText | Should -Match 'deleted\.R'
        $result.Branch | Should -Be 'main'
        $result.Remote | Should -Be 'git@github.com:IMPACT/repo.git'
        $result.HasUpstream | Should -BeFalse
        @($result.Conflicts) | Should -Be @('conflict.R')
        $result.OperationInProgress | Should -Be 'rebase'
    }

    It 'Remote: returns null when the command did not run (no markers)' {
        Mock ssh { return @() } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -Location 'REMOTE@10.0.0.5'
        Get-GitRepositoryState -State $state -RepoPath '/home/user/repo' -IsRemote $true | Should -BeNullOrEmpty
    }

    It 'Remote: quotes a repository path that contains an apostrophe' {
        $script:sentCommand = ''
        Mock ssh { $script:sentCommand = "$($args[-1])"; return @('__IMPACT_STATUS__') } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -Location 'REMOTE@10.0.0.5'
        $null = Get-GitRepositoryState -State $state -RepoPath "/home/u/Bob's repo" -IsRemote $true
        $script:sentCommand | Should -BeLike "cd '/home/u/Bob'\''s repo' || exit 1;*"
    }
}

Describe 'Invoke-GitChangeDetection commit and push flow (mocked)' -Tag Integration {
    BeforeAll {
        $script:addedSshStub = $false
        if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
            function global:ssh { throw 'ssh stub called without a mock' }
            $script:addedSshStub = $true
        }
        # A clean, typical state: one modified file on 'main' with an upstream.
        $script:changedState = [pscustomobject]@{
            HasChanges = $true; StatusText = ' M f.R'; Branch = 'main'; Remote = 'https://github.com/o/r.git'
            Ahead = 0; HasUpstream = $true; Conflicts = @(); OperationInProgress = ''
        }
    }
    AfterAll {
        if ($script:addedSshStub) { Remove-Item -Path function:global:ssh -ErrorAction SilentlyContinue }
    }
    BeforeEach {
        Enable-NonInteractiveMode
        $script:gitCalls = @()
        $script:sshCalls = @()
        $script:sshDuringPush = $null
        Mock Get-GitRepositoryState { return $script:changedState } -ModuleName 'IMPACT_Docker_GUI'
        Mock Show-GitCommitDialog { return @{ Message = 'Fix `x` for $HOME'; Push = $true } } -ModuleName 'IMPACT_Docker_GUI'
    }
    AfterEach {
        Disable-NonInteractiveMode
    }

    It 'Local: a failed commit is reported and nothing is pushed' {
        Mock git {
            $joined = ($args | ForEach-Object { "$_" }) -join ' '
            $script:gitCalls += $joined
            $global:LASTEXITCODE = 0
            if ($joined -match 'diff --cached') { $global:LASTEXITCODE = 1; return }
            if ($joined -match ' commit ') { $global:LASTEXITCODE = 128; return 'Author identity unknown' }
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'LOCAL'
        $result = Invoke-GitChangeDetection -State $state -RepoPath $TestDrive -IsRemote $false
        $result.Success | Should -BeFalse
        $result.Outcome | Should -Be 'CommitFailed'
        ($script:gitCalls | Where-Object { $_ -match '\bpush\b' }) | Should -BeNullOrEmpty
    }

    It 'Local: commits as the GitHub user and pushes with only the IMPACT key, without changing origin' {
        $before = $env:GIT_SSH_COMMAND
        Mock git {
            $joined = ($args | ForEach-Object { "$_" }) -join ' '
            $script:gitCalls += $joined
            $global:LASTEXITCODE = 0
            if ($joined -match 'diff --cached') { $global:LASTEXITCODE = 1; return }
            if ($joined -match '\bpush\b') { $script:sshDuringPush = $env:GIT_SSH_COMMAND; return 'To github.com:o/r.git' }
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'alice' -Location 'LOCAL'
        $result = Invoke-GitChangeDetection -State $state -RepoPath $TestDrive -IsRemote $false
        $result.Outcome | Should -Be 'Pushed'
        $result.Success | Should -BeTrue

        $commit = $script:gitCalls | Where-Object { $_ -match ' commit ' }
        $commit | Should -Match 'user\.name=alice'
        $commit | Should -Match 'user\.email=alice@users\.noreply\.github\.com'
        $push = $script:gitCalls | Where-Object { $_ -match '\bpush\b' }
        $push | Should -Match 'url\.git@github\.com:\.pushInsteadOf=https://github\.com/'
        $script:sshDuringPush | Should -Match 'IdentitiesOnly=yes'
        $script:sshDuringPush | Should -Match 'BatchMode=yes'
        $script:sshDuringPush | Should -Match 'id_ed25519_alice'
        ($script:gitCalls | Where-Object { $_ -match 'set-url' }) | Should -BeNullOrEmpty
        $env:GIT_SSH_COMMAND | Should -Be $before
    }

    It 'Local: a rejected push is reported as a failure, not as success' {
        Mock git {
            $joined = ($args | ForEach-Object { "$_" }) -join ' '
            $script:gitCalls += $joined
            $global:LASTEXITCODE = 0
            if ($joined -match 'diff --cached') { $global:LASTEXITCODE = 1; return }
            if ($joined -match '\bpush\b') { $global:LASTEXITCODE = 1; return ' ! [rejected]        main -> main (fetch first)' }
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'LOCAL'
        $result = Invoke-GitChangeDetection -State $state -RepoPath $TestDrive -IsRemote $false
        $result.Success | Should -BeFalse
        $result.Outcome | Should -Be 'PushFailed'
    }

    It 'Local: a branch without upstream is pushed with -u origin HEAD' {
        $script:changedState.HasUpstream = $false
        try {
            Mock git {
                $joined = ($args | ForEach-Object { "$_" }) -join ' '
                $script:gitCalls += $joined
                $global:LASTEXITCODE = 0
                if ($joined -match 'diff --cached') { $global:LASTEXITCODE = 1; return }
            } -ModuleName 'IMPACT_Docker_GUI'
            $state = New-TestSessionState -Location 'LOCAL'
            $result = Invoke-GitChangeDetection -State $state -RepoPath $TestDrive -IsRemote $false
            $result.Outcome | Should -Be 'Pushed'
            ($script:gitCalls | Where-Object { $_ -match '\bpush\b' }) | Should -Match 'push -u origin HEAD$'
        } finally {
            $script:changedState.HasUpstream = $true
        }
    }

    It 'Refuses to commit during an unfinished merge and never opens the dialog' {
        Mock Get-GitRepositoryState {
            return [pscustomobject]@{ HasChanges = $true; StatusText = 'UU a.R'; Branch = 'main'; Remote = ''; Ahead = 0; HasUpstream = $true; Conflicts = @('a.R'); OperationInProgress = 'merge' }
        } -ModuleName 'IMPACT_Docker_GUI'
        Mock git { $script:gitCalls += ($args -join ' ') } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'LOCAL'
        $result = Invoke-GitChangeDetection -State $state -RepoPath $TestDrive -IsRemote $false
        $result.Outcome | Should -Be 'Blocked'
        Should -Invoke Show-GitCommitDialog -ModuleName 'IMPACT_Docker_GUI' -Times 0 -Exactly
        $script:gitCalls | Should -BeNullOrEmpty
    }

    It 'Reports unpushed commits on a clean tree (NonInteractive: no push)' {
        Mock Get-GitRepositoryState {
            return [pscustomobject]@{ HasChanges = $false; StatusText = ''; Branch = 'main'; Remote = ''; Ahead = 2; HasUpstream = $true; Conflicts = @(); OperationInProgress = '' }
        } -ModuleName 'IMPACT_Docker_GUI'
        Mock git { $script:gitCalls += ($args -join ' ') } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'LOCAL'
        $result = Invoke-GitChangeDetection -State $state -RepoPath $TestDrive -IsRemote $false
        $result.Outcome | Should -Be 'Skipped'
        $result.Message | Should -Match '2 commit'
        Should -Invoke Show-GitCommitDialog -ModuleName 'IMPACT_Docker_GUI' -Times 0 -Exactly
        $script:gitCalls | Should -BeNullOrEmpty
    }

    It 'Remote: sends the message base64-encoded, sets the identity, and pushes once with only the IMPACT key' {
        Mock ssh {
            $script:sshCalls += "$($args[-1])"
            $global:LASTEXITCODE = 0
            return 'ok'
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'bob' -Location 'REMOTE@10.0.0.5'
        $result = Invoke-GitChangeDetection -State $state -RepoPath '/home/shared-account/repo' -IsRemote $true
        $result.Outcome | Should -Be 'Pushed'
        $script:sshCalls.Count | Should -Be 2

        $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes('Fix `x` for $HOME'))
        $script:sshCalls[0] | Should -Match ([regex]::Escape($b64))
        $script:sshCalls[0] | Should -Match 'commit -F -'
        $script:sshCalls[0] | Should -Match "-c user\.name='bob' -c user\.email='bob@users\.noreply\.github\.com'"
        $script:sshCalls[0] | Should -Not -Match ([regex]::Escape('$HOME'))

        $script:sshCalls[1] | Should -Match ([regex]::Escape("GIT_SSH_COMMAND='ssh -i ~/.ssh/id_ed25519_bob -o IdentitiesOnly=yes"))
        $script:sshCalls[1] | Should -Not -Match 'ssh-agent|id_ed25519_workstation|set-url'
    }

    It 'Remote: a failed push is reported once, with no fallback to other keys' {
        Mock ssh {
            $cmd = "$($args[-1])"
            $script:sshCalls += $cmd
            $global:LASTEXITCODE = 0
            if ($cmd -match 'pushInsteadOf') { $global:LASTEXITCODE = 128; return 'git@github.com: Permission denied (publickey).' }
            return 'ok'
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'bob' -Location 'REMOTE@10.0.0.5'
        $result = Invoke-GitChangeDetection -State $state -RepoPath '/home/shared-account/repo' -IsRemote $true
        $result.Outcome | Should -Be 'PushFailed'
        $result.Success | Should -BeFalse
        $script:sshCalls.Count | Should -Be 2
    }
}


# ═══════════════════════════════════════════════════════════════════════════════
#  Container lifecycle / Docker volumes (mocked docker): F01, F02, F04, F13, F17
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Get-UsedPorts host address handling (mocked docker)' -Tag Integration {
    It 'Finds ports bound to 127.0.0.1, 0.0.0.0 and [::]' {
        Mock docker {
            $global:LASTEXITCODE = 0
            return @('127.0.0.1:8790->8787/tcp', '0.0.0.0:8787->8787/tcp, [::]:8787->8787/tcp', '8787/tcp', '0.0.0.0:5432->5432/tcp')
        } -ModuleName 'IMPACT_Docker_GUI'

        $ports = @(Get-UsedPorts)
        $ports | Should -Contain '8790'
        $ports | Should -Contain '8787'
        $ports | Should -Not -Contain '5432'
        $ports.Count | Should -Be 2
    }
}

Describe 'Get-ContainerRuntimeInfo labels and mounts (mocked docker)' -Tag Integration {
    It 'Recovers volume mode, result folders and volume names from labels and mounts' {
        Mock docker {
            $joined = ($args | ForEach-Object { $_ }) -join ' '
            $global:LASTEXITCODE = 0
            if ($joined -match 'range .Config.Env') { return @('PASSWORD=Secret1', 'USERID=1000') }
            if ($joined -match 'NetworkSettings.Ports') { return '8790' }
            if ($joined -match 'json .Config.Labels') {
                return ('{"impact.use_volumes":"true","impact.output_dir":"/mnt/out","impact.synthpop_dir":"/mnt/syn","maintainer":"a","Maintainer":"b"}' + "`t" +
                        '[{"Type":"volume","Name":"impactncd_output_R_u","Destination":"/home/rstudio/R/outputs"},{"Type":"volume","Name":"impactncd_synthpop_R_u","Destination":"/home/rstudio/R/inputs/synthpop"},{"Type":"bind","Source":"/x","Destination":"/home/rstudio/R"}]')
            }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'REMOTE@10.0.0.1'
        $info = Get-ContainerRuntimeInfo -State $state
        $info.Password       | Should -Be 'Secret1'
        $info.Port           | Should -Be '8790'
        $info.UseVolumes     | Should -BeTrue
        $info.OutputDir      | Should -Be '/mnt/out'
        $info.SynthpopDir    | Should -Be '/mnt/syn'
        $info.VolumeOutput   | Should -Be 'impactncd_output_R_u'
        $info.VolumeSynthpop | Should -Be 'impactncd_synthpop_R_u'
    }

    It 'Detects volume mode from the mounts of a container started by an older version (no labels)' {
        Mock docker {
            $joined = ($args | ForEach-Object { $_ }) -join ' '
            $global:LASTEXITCODE = 0
            if ($joined -match 'json .Config.Labels') {
                return ('null' + "`t" + '[{"Type":"volume","Name":"impactncd_germany_output_u","Destination":"/home/rstudio/R/outputs"}]')
            }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'

        $info = Get-ContainerRuntimeInfo -State (New-TestSessionState)
        $info.UseVolumes   | Should -BeTrue
        $info.VolumeOutput | Should -Be 'impactncd_germany_output_u'
        $info.OutputDir    | Should -BeNullOrEmpty
    }

    It 'Reports a bind-mode container as UseVolumes = false' {
        Mock docker {
            $joined = ($args | ForEach-Object { $_ }) -join ' '
            $global:LASTEXITCODE = 0
            if ($joined -match 'json .Config.Labels') {
                return ('{"impact.use_volumes":"false","impact.output_dir":"C:\\o"}' + "`t" + '[{"Type":"bind","Source":"/c/o","Destination":"/home/rstudio/R/outputs"}]')
            }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'

        $info = Get-ContainerRuntimeInfo -State (New-TestSessionState)
        $info.UseVolumes | Should -BeFalse
        $info.OutputDir  | Should -Be 'C:\o'
    }

    It 'Leaves UseVolumes unknown ($null) when docker inspect fails' {
        Mock docker { $global:LASTEXITCODE = 1; return '' } -ModuleName 'IMPACT_Docker_GUI'
        $info = Get-ContainerRuntimeInfo -State (New-TestSessionState)
        $info.UseVolumes | Should -BeNullOrEmpty
    }
}

Describe 'Initialize-RsyncHelperImage (mocked docker)' -Tag Integration {
    It 'Returns true without building when the image already exists' {
        $script:b3Calls = @()
        Mock docker {
            $script:b3Calls += (($args | ForEach-Object { $_ }) -join ' ')
            $global:LASTEXITCODE = 0
        } -ModuleName 'IMPACT_Docker_GUI'
        Initialize-RsyncHelperImage -State (New-TestSessionState) | Should -BeTrue
        ($script:b3Calls -join "`n") | Should -Not -Match 'build'
    }

    It 'Returns false when the image is still missing after the build' {
        Mock docker {
            $joined = ($args | ForEach-Object { $_ }) -join ' '
            $global:LASTEXITCODE = 1
            if ($joined -match 'build') { return 'ERROR: failed to fetch alpine' }
        } -ModuleName 'IMPACT_Docker_GUI'
        Initialize-RsyncHelperImage -State (New-TestSessionState) | Should -BeFalse
    }

    It 'Builds without a local build context (Dockerfile on stdin)' {
        $script:b3Calls = @()
        $script:b3Built = $false
        Mock docker {
            $joined = ($args | ForEach-Object { $_ }) -join ' '
            $script:b3Calls += $joined
            if ($joined -match 'image inspect') { $global:LASTEXITCODE = $(if ($script:b3Built) { 0 } else { 1 }); return }
            if ($joined -match 'build') { $script:b3Built = $true }
            $global:LASTEXITCODE = 0
        } -ModuleName 'IMPACT_Docker_GUI'
        Initialize-RsyncHelperImage -State (New-TestSessionState) | Should -BeTrue
        ($script:b3Calls | Where-Object { $_ -match 'build' }) | Should -Match 'build -t rsync-alpine -$'
    }
}

Describe 'Sync-ImpactVolumeToHost (mocked docker)' -Tag Integration {
    BeforeEach {
        $script:b3Calls = @()
        $script:b3RsyncExit = 0
        $script:b3VolumeInspect = @{ Exit = 0; Out = '{"impact.target_dir":"/mnt/out"}' }
        Mock docker {
            $joined = ($args | ForEach-Object { $_ }) -join ' '
            $script:b3Calls += $joined
            if ($joined -match 'volume inspect') { $global:LASTEXITCODE = $script:b3VolumeInspect.Exit; return $script:b3VolumeInspect.Out }
            if ($joined -match 'rsync-alpine rsync') { $global:LASTEXITCODE = $script:b3RsyncExit; return 'rsync: write failed' }
            $global:LASTEXITCODE = 0
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'
    }

    It 'Refuses to copy when the target folder is unknown, and never runs rsync' {
        $r = Sync-ImpactVolumeToHost -State (New-TestSessionState) -VolumeName 'vol1' -HostDir ''
        $r.Success | Should -BeFalse
        $r.Message | Should -Match 'unknown'
        ($script:b3Calls -join "`n") | Should -Not -Match 'rsync'
    }

    It 'Reports failure when rsync fails (so the caller keeps the volume)' {
        $script:b3RsyncExit = 23
        $r = Sync-ImpactVolumeToHost -State (New-TestSessionState -Location 'REMOTE@10.0.0.1') -VolumeName 'vol1' -HostDir '/mnt/out'
        $r.Success | Should -BeFalse
        $r.Missing | Should -BeFalse
        $r.Message | Should -Match 'failed'
    }

    It 'Succeeds when rsync exits 0 and converts a LOCAL Windows path for docker' {
        $r = Sync-ImpactVolumeToHost -State (New-TestSessionState) -VolumeName 'vol1' -HostDir 'C:\Users\u\out'
        $r.Success | Should -BeTrue
        # The target folder is mounted with --mount (not -v), so Docker refuses a missing folder (B3-R4).
        ($script:b3Calls | Where-Object { $_ -match 'rsync-alpine rsync' }) | Should -Match 'type=bind,source=/c/Users/u/out,target=/backup'
    }

    It 'Treats a volume that does not exist as nothing to copy' {
        $script:b3VolumeInspect = @{ Exit = 1; Out = 'Error response from daemon: get vol1: no such volume' }
        $r = Sync-ImpactVolumeToHost -State (New-TestSessionState) -VolumeName 'vol1' -HostDir 'C:\o'
        $r.Success | Should -BeTrue
        $r.Missing | Should -BeTrue
        ($script:b3Calls -join "`n") | Should -Not -Match 'rsync-alpine rsync'
    }

    It 'Fails (does not claim success) when Docker cannot be reached' {
        $script:b3VolumeInspect = @{ Exit = 1; Out = 'Cannot connect to the Docker daemon' }
        $r = Sync-ImpactVolumeToHost -State (New-TestSessionState) -VolumeName 'vol1' -HostDir 'C:\o'
        $r.Success | Should -BeFalse
        $r.Missing | Should -BeFalse
    }
}

Describe 'Get-ImpactVolumeInfo (mocked docker)' -Tag Integration {
    It 'Returns the recorded target folder and the containers that still use the volume' {
        Mock docker {
            $joined = ($args | ForEach-Object { $_ }) -join ' '
            $global:LASTEXITCODE = 0
            if ($joined -match 'volume inspect') { return '{"impact.target_dir":"/mnt/out","impact.container":"R_u"}' }
            if ($joined -match 'ps -a --filter volume=vol1') { return @('helper_1', '') }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'
        $vi = Get-ImpactVolumeInfo -State (New-TestSessionState) -VolumeName 'vol1'
        $vi.Exists    | Should -BeTrue
        $vi.TargetDir | Should -Be '/mnt/out'
        @($vi.UsedBy) | Should -Be @('helper_1')
    }

    It 'Handles a volume without labels' {
        Mock docker { $global:LASTEXITCODE = 0; return 'null' } -ModuleName 'IMPACT_Docker_GUI'
        $vi = Get-ImpactVolumeInfo -State (New-TestSessionState) -VolumeName 'vol1'
        $vi.Exists    | Should -BeTrue
        $vi.TargetDir | Should -BeNullOrEmpty
    }
}


# ═══════════════════════════════════════════════════════════════════════════════
#  Git check on Stop (C1 follow-ups): git missing, detached HEAD, never-pushed
#  branch, readable file names, honest "Unavailable" result, push after Skip
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Get-GitRepositoryState: git missing, detached HEAD, never-pushed branch, readable names' -Tag Integration {
    BeforeAll {
        # Pester can only mock a command that exists. Some CI machines have no
        # ssh client, so add a throw-away global stub that the mocks replace.
        $script:c1AddedSshStub = $false
        if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
            function global:ssh { throw 'ssh stub called without a mock' }
            $script:c1AddedSshStub = $true
        }
    }
    AfterAll {
        # 'Function:\ssh' (not 'function:global:ssh', which silently removes nothing).
        if ($script:c1AddedSshStub) { Remove-Item -Path Function:\ssh -ErrorAction SilentlyContinue }
    }

    It 'Local: returns null with reason GitMissing when git is not installed' {
        # Only the lookup of git pretends that git is missing. Any other Get-Command call
        # goes to the default mock and gets the real answer, asked from inside the module
        # (see Invoke-RealCommand in Helpers/TestSessionState.ps1).
        Mock Get-Command { Invoke-RealCommand -Name 'Get-Command' -Parameters $PesterBoundParameters } -ModuleName 'IMPACT_Docker_GUI'
        Mock Get-Command { return $null } -ParameterFilter { $Name -eq 'git' } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -Location 'LOCAL'
        $why = $null
        $result = Get-GitRepositoryState -State $state -RepoPath $TestDrive -IsRemote $false -Reason ([ref]$why)
        $result | Should -BeNullOrEmpty
        $why | Should -Be 'GitMissing'
    }

    It 'Local: still works without the -Reason parameter' {
        Mock git { $global:LASTEXITCODE = 0; return '' } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -Location 'LOCAL'
        { Get-GitRepositoryState -State $state -RepoPath $TestDrive -IsRemote $false } | Should -Not -Throw
    }

    It 'Local: asks git for file names with umlauts as they are (core.quotePath=false)' {
        $script:c1GitCalls = @()
        Mock git {
            $joined = ($args | ForEach-Object { "$_" }) -join ' '
            $script:c1GitCalls += $joined
            $global:LASTEXITCODE = 0
            if ($joined -match 'status --porcelain') { return @('?? Ergebnisse.csv') }
            if ($joined -match 'rev-parse --abbrev-ref') { return 'main' }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -Location 'LOCAL'
        $null = Get-GitRepositoryState -State $state -RepoPath $TestDrive -IsRemote $false
        ($script:c1GitCalls | Where-Object { $_ -match 'status --porcelain' }) | Should -Match '^-c core\.quotePath=false status --porcelain=v1$'
    }

    It 'Local: reports a detached HEAD (rev-parse says HEAD and symbolic-ref names no branch)' {
        Mock git {
            $joined = ($args | ForEach-Object { "$_" }) -join ' '
            $global:LASTEXITCODE = 0
            if ($joined -match 'status --porcelain') { return @(' M a.R') }
            if ($joined -match 'rev-parse --abbrev-ref') { return 'HEAD' }
            if ($joined -match 'symbolic-ref') { $global:LASTEXITCODE = 1; return $null }
            if ($joined -match 'rev-list') { $global:LASTEXITCODE = 128; return $null }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -Location 'LOCAL'
        $result = Get-GitRepositoryState -State $state -RepoPath $TestDrive -IsRemote $false
        $result.Detached | Should -BeTrue
        $result.Branch | Should -Be 'HEAD'
        $result.Ahead | Should -Be 0
    }

    It 'Local: a new repository without commits is not taken for a detached HEAD' {
        Mock git {
            $joined = ($args | ForEach-Object { "$_" }) -join ' '
            $global:LASTEXITCODE = 0
            if ($joined -match 'status --porcelain') { return @('?? a.R') }
            if ($joined -match 'rev-parse --abbrev-ref') { $global:LASTEXITCODE = 128; return 'HEAD' }
            if ($joined -match 'symbolic-ref') { return 'main' }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -Location 'LOCAL'
        $result = Get-GitRepositoryState -State $state -RepoPath $TestDrive -IsRemote $false
        $result.Detached | Should -BeFalse
        $result.Branch | Should -Be 'main'
    }

    It 'Local: counts the commits of a branch that was never pushed (no upstream)' {
        Mock git {
            $joined = ($args | ForEach-Object { "$_" }) -join ' '
            $global:LASTEXITCODE = 0
            if ($joined -match 'status --porcelain') { return @() }
            if ($joined -match 'rev-parse --abbrev-ref') { return 'feature' }
            if ($joined -match 'remote get-url') { return 'git@github.com:o/r.git' }
            if ($joined -match '@\{u\}\.\.HEAD') { $global:LASTEXITCODE = 128; return $null }
            if ($joined -match 'rev-list --count HEAD --not --remotes') { return '2' }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -Location 'LOCAL'
        $result = Get-GitRepositoryState -State $state -RepoPath $TestDrive -IsRemote $false
        $result.HasUpstream | Should -BeFalse
        $result.Ahead | Should -Be 2
        $result.Detached | Should -BeFalse
    }

    It 'Remote: reads the SYMREF and LOCALAHEAD sections and asks for unquoted names' {
        $script:c1SentCommand = ''
        Mock ssh {
            $script:c1SentCommand = "$($args[-1])"
            $global:LASTEXITCODE = 0
            return @(
                '__IMPACT_STATUS__'
                '__IMPACT_BRANCH__'
                'feature'
                '__IMPACT_SYMREF__'
                'feature'
                '__IMPACT_REMOTE__'
                'git@github.com:IMPACT/repo.git'
                '__IMPACT_AHEAD__'
                '__IMPACT_LOCALAHEAD__'
                '4'
                '__IMPACT_OP__'
            )
        } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -Location 'REMOTE@10.0.0.5'
        $result = Get-GitRepositoryState -State $state -RepoPath '/home/user/repo' -IsRemote $true
        $result.HasChanges | Should -BeFalse
        $result.HasUpstream | Should -BeFalse
        $result.Ahead | Should -Be 4
        $result.Detached | Should -BeFalse
        $script:c1SentCommand | Should -Match ([regex]::Escape('git -c core.quotePath=false status --porcelain=v1'))
        $script:c1SentCommand | Should -Match ([regex]::Escape('git symbolic-ref -q --short HEAD'))
    }

    It 'Remote: reports a detached HEAD' {
        Mock ssh {
            $global:LASTEXITCODE = 0
            return @('__IMPACT_STATUS__', ' M a.R', '__IMPACT_BRANCH__', 'HEAD', '__IMPACT_SYMREF__', '__IMPACT_REMOTE__', 'git@github.com:IMPACT/repo.git', '__IMPACT_AHEAD__', '__IMPACT_LOCALAHEAD__', '7', '__IMPACT_OP__')
        } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -Location 'REMOTE@10.0.0.5'
        $result = Get-GitRepositoryState -State $state -RepoPath '/home/user/repo' -IsRemote $true
        $result.Detached | Should -BeTrue
        # Commits of a detached HEAD are never offered for pushing.
        $result.Ahead | Should -Be 0
    }

    It 'Remote: reason Unreachable when ssh cannot connect, ReadFailed when the folder or git fails' {
        $state = New-TestSessionState -Location 'REMOTE@10.0.0.5'
        Mock ssh { $global:LASTEXITCODE = 255; return @() } -ModuleName 'IMPACT_Docker_GUI'
        $why = $null
        Get-GitRepositoryState -State $state -RepoPath '/home/user/repo' -IsRemote $true -Reason ([ref]$why) | Should -BeNullOrEmpty
        $why | Should -Be 'Unreachable'

        Mock ssh { $global:LASTEXITCODE = 1; return @() } -ModuleName 'IMPACT_Docker_GUI'
        $why = $null
        Get-GitRepositoryState -State $state -RepoPath '/home/user/repo' -IsRemote $true -Reason ([ref]$why) | Should -BeNullOrEmpty
        $why | Should -Be 'ReadFailed'
    }
}

Describe 'Invoke-GitChangeDetection: unavailable status, detached HEAD, earlier commits after Skip' -Tag Integration {
    BeforeEach {
        Enable-NonInteractiveMode
        $script:c1GitCalls = @()
        Mock git { $script:c1GitCalls += ($args -join ' ') } -ModuleName 'IMPACT_Docker_GUI'
    }
    AfterEach {
        Disable-NonInteractiveMode
    }

    It 'Reports an unreadable git status as NOT successful, with the reason' {
        Mock Get-GitRepositoryState { if ($null -ne $Reason) { $Reason.Value = 'GitMissing' }; return $null } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -Location 'LOCAL'
        $result = Invoke-GitChangeDetection -State $state -RepoPath $TestDrive -IsRemote $false
        $result.Success | Should -BeFalse
        $result.Outcome | Should -Be 'Unavailable'
        $result.Message | Should -Match 'NOT checked or committed'
        $result.Message | Should -Match 'git is not installed'
    }

    It 'Refuses to commit on a detached HEAD and never opens the dialog' {
        Mock Get-GitRepositoryState {
            return [pscustomobject]@{ HasChanges = $true; StatusText = ' M a.R'; Branch = 'HEAD'; Remote = ''; Ahead = 0; HasUpstream = $false; Detached = $true; Conflicts = @(); OperationInProgress = '' }
        } -ModuleName 'IMPACT_Docker_GUI'
        Mock Show-GitCommitDialog { return @{ Message = 'x'; Push = $true } } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -Location 'LOCAL'
        $result = Invoke-GitChangeDetection -State $state -RepoPath $TestDrive -IsRemote $false
        $result.Outcome | Should -Be 'Blocked'
        $result.Success | Should -BeFalse
        Should -Invoke Show-GitCommitDialog -ModuleName 'IMPACT_Docker_GUI' -Times 0 -Exactly
        $script:c1GitCalls | Should -BeNullOrEmpty
    }

    It 'After Skip, still mentions earlier commits that are not on GitHub (NonInteractive: no push)' {
        Mock Get-GitRepositoryState {
            return [pscustomobject]@{ HasChanges = $true; StatusText = ' M a.R'; Branch = 'main'; Remote = ''; Ahead = 3; HasUpstream = $true; Detached = $false; Conflicts = @(); OperationInProgress = '' }
        } -ModuleName 'IMPACT_Docker_GUI'
        Mock Show-GitCommitDialog { return $null } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -Location 'LOCAL'
        $result = Invoke-GitChangeDetection -State $state -RepoPath $TestDrive -IsRemote $false
        $result.Outcome | Should -Be 'Skipped'
        $result.Message | Should -Match '3 earlier commit'
        $script:c1GitCalls | Should -BeNullOrEmpty
    }

    It 'Works with a status object that has no Detached property (older shape)' {
        Mock Get-GitRepositoryState {
            return [pscustomobject]@{ HasChanges = $false; StatusText = ''; Branch = 'main'; Remote = ''; Ahead = 0; HasUpstream = $true; Conflicts = @(); OperationInProgress = '' }
        } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -Location 'LOCAL'
        $result = Invoke-GitChangeDetection -State $state -RepoPath $TestDrive -IsRemote $false
        $result.Outcome | Should -Be 'NoChanges'
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  C2: copying volumes back, repository label, remote metadata clean-up
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Sync-ImpactVolumeToHost: newer files and missing folders (B3-R1, B3-R4, mocked docker)' -Tag Integration {
    BeforeEach {
        $script:c2Calls = @()
        $script:c2RsyncExit = 0
        $script:c2RsyncOut = ''
        Mock docker {
            $joined = ($args | ForEach-Object { $_ }) -join ' '
            $script:c2Calls += $joined
            if ($joined -match 'volume inspect') { $global:LASTEXITCODE = 0; return '{"impact.target_dir":"/mnt/out"}' }
            if ($joined -match 'rsync-alpine rsync') { $global:LASTEXITCODE = $script:c2RsyncExit; return $script:c2RsyncOut }
            $global:LASTEXITCODE = 0
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'
    }

    It 'Keeps newer files in the folder (rsync --update) with -KeepNewerOnHost' {
        $r = Sync-ImpactVolumeToHost -State (New-TestSessionState -Location 'REMOTE@10.0.0.1') -VolumeName 'vol1' -HostDir '/mnt/out' -KeepNewerOnHost
        $r.Success | Should -BeTrue
        ($script:c2Calls | Where-Object { $_ -match 'rsync-alpine rsync' }) | Should -Match ' --update '
    }

    It 'Does not pass --update without -KeepNewerOnHost (normal Stop)' {
        Sync-ImpactVolumeToHost -State (New-TestSessionState -Location 'REMOTE@10.0.0.1') -VolumeName 'vol1' -HostDir '/mnt/out' | Out-Null
        ($script:c2Calls | Where-Object { $_ -match 'rsync-alpine rsync' }) | Should -Not -Match '--update'
    }

    It 'Mounts the target folder with --mount, so Docker refuses (and does not create) a missing folder' {
        Sync-ImpactVolumeToHost -State (New-TestSessionState -Location 'REMOTE@10.0.0.1') -VolumeName 'vol1' -HostDir '/mnt/out' | Out-Null
        $rsyncCall = $script:c2Calls | Where-Object { $_ -match 'rsync-alpine rsync' }
        $rsyncCall | Should -Match '--mount type=bind,source=/mnt/out,target=/backup'
        $rsyncCall | Should -Not -Match '/mnt/out:/backup'
    }

    It 'Explains a missing target folder in plain words and reports failure' {
        $script:c2RsyncExit = 125
        $script:c2RsyncOut = 'docker: Error response from daemon: invalid mount config for type "bind": bind source path does not exist: /mnt/out.'
        $r = Sync-ImpactVolumeToHost -State (New-TestSessionState -Location 'REMOTE@10.0.0.1') -VolumeName 'vol1' -HostDir '/mnt/out'
        $r.Success | Should -BeFalse
        $r.Missing | Should -BeFalse
        $r.Message | Should -Match "folder '/mnt/out' does not exist"
    }
}

Describe 'Get-ContainerRuntimeInfo reads the repository folder label (F84, mocked docker)' -Tag Integration {
    It 'Returns RepoPath from the impact.repo_path label' {
        Mock docker {
            $joined = ($args | ForEach-Object { $_ }) -join ' '
            $global:LASTEXITCODE = 0
            if ($joined -match 'json .Config.Labels') {
                return ('{"impact.use_volumes":"false","impact.repo_path":"C:\\Users\\Max Mustermann\\IMPACTncd_Germany"}' + "`t" + '[]')
            }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'
        $info = Get-ContainerRuntimeInfo -State (New-TestSessionState)
        $info.RepoPath | Should -Be 'C:\Users\Max Mustermann\IMPACTncd_Germany'
    }

    It 'Leaves RepoPath empty for a container started by an older version (no label)' {
        Mock docker {
            $joined = ($args | ForEach-Object { $_ }) -join ' '
            $global:LASTEXITCODE = 0
            if ($joined -match 'json .Config.Labels') { return ('{"impact.use_volumes":"false"}' + "`t" + '[]') }
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'
        $info = Get-ContainerRuntimeInfo -State (New-TestSessionState)
        $info.ContainsKey('RepoPath') | Should -BeTrue
        $info.RepoPath | Should -BeNullOrEmpty
    }
}

Describe 'Remote metadata: quoting and clean-up of old password files (B3-R6, mocked SSH)' -Tag Integration {
    BeforeAll {
        # Temporary ssh stub so Pester can mock ssh on machines without an ssh client.
        $script:c2MetaSshStubAdded = $false
        if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
            function global:ssh { throw 'ssh stub: this call should have been mocked' }
            $script:c2MetaSshStubAdded = $true
        }
    }

    AfterAll {
        if ($script:c2MetaSshStubAdded) { Remove-Item -Path Function:\ssh -ErrorAction SilentlyContinue }
    }

    It 'Write-RemoteContainerMetadata quotes the file name and blanks the password in old files' {
        $script:c2MetaCmd = $null
        Mock ssh { $script:c2MetaCmd = $args[-1]; $global:LASTEXITCODE = 0 } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -UserName 'u' -Location 'REMOTE@10.0.0.1'
        $state.ContainerName = 'R_u'
        Write-RemoteContainerMetadata -State $state -Port '8787' -UseVolumes $false
        $script:c2MetaCmd | Should -Match ([regex]::Escape("base64 -d > '/tmp/impactncd/R_u.json' && "))
        $script:c2MetaCmd | Should -Match 'grep -lZE'
        # The old files are edited (password blanked), never deleted: see the last test.
        $script:c2MetaCmd | Should -Match 'xargs -0 -r sed -i -E '
        $script:c2MetaCmd | Should -Not -Match 'rm -f; true'
        $script:c2MetaCmd | Should -Match '; true; \}$'
    }

    It 'Remove-RemoteContainerMetadata removes the file and runs the same clean-up' {
        $script:c2MetaCmd = $null
        Mock ssh { $script:c2MetaCmd = $args[-1]; $global:LASTEXITCODE = 0 } -ModuleName 'IMPACT_Docker_GUI'
        $state = New-TestSessionState -UserName 'u' -Location 'REMOTE@10.0.0.1'
        $state.ContainerName = 'R_u'
        Remove-RemoteContainerMetadata -State $state
        $script:c2MetaCmd | Should -Match ([regex]::Escape("rm -f '/tmp/impactncd/R_u.json'; "))
        $script:c2MetaCmd | Should -Match 'grep -lZE'
    }

    # Skipped on Windows (X-3): even where Git's Unix tools put 'sh' on PATH, the test
    # pastes a Windows temp path (C:\Users\...\Temp\...) into the sh command, and sh
    # drops the backslashes, so the snippet finds no file and the test fails although
    # the product code is fine. The snippet itself only ever runs on the Linux workstation.
    It 'The clean-up blanks only non-empty passwords and keeps every file and all other entries (runs the real shell snippet)' -Skip:($IsWindows -or -not (Get-Command sh -ErrorAction SilentlyContinue) -or -not (Get-Command xargs -ErrorAction SilentlyContinue) -or -not (Get-Command sed -ErrorAction SilentlyContinue)) {
        # Why the files must survive: a colleague still on an OLDER version learns the port
        # and the volume mode of a running container only from this file (B3-R6 review).
        $cleanup = InModuleScope 'IMPACT_Docker_GUI' { Get-RemoteMetadataCleanupCommand }
        $dir = Join-Path ([System.IO.Path]::GetTempPath()) "impact_c2_meta_$([guid]::NewGuid().ToString('N').Substring(0,8))"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        try {
            # Written exactly like the older version did (ConvertTo-Json -Compress), with a
            # quote and a backslash in the password so the JSON escapes are exercised.
            $oldJson = [ordered]@{ container = 'a'; repo = 'r'; user = 'u'; password = 'se"cr\et'; port = '8790'; useVolumes = $true } | ConvertTo-Json -Compress
            Set-Content -LiteralPath (Join-Path $dir 'old.json') -Value $oldJson
            Set-Content -LiteralPath (Join-Path $dir 'old spaced.json') -Value '{"password": "secret", "port": "8791"}'
            Set-Content -LiteralPath (Join-Path $dir 'new.json') -Value '{"container":"b","port":"8787","useVolumes":false}'
            Set-Content -LiteralPath (Join-Path $dir 'blank.json') -Value '{"container":"c","password":"","port":"8787"}'
            Set-Content -LiteralPath (Join-Path $dir 'repo.json') -Value '{"container":"d","repo":"password"}'
            # Same snippet, pointed at the temporary folder instead of /tmp/impactncd.
            & sh -c ($cleanup.Replace('/tmp/impactncd/', "$dir/"))
            $LASTEXITCODE | Should -Be 0

            # Every file is still there.
            foreach ($name in 'old.json', 'old spaced.json', 'new.json', 'blank.json', 'repo.json') {
                Test-Path -LiteralPath (Join-Path $dir $name) | Should -BeTrue
            }
            # The old files no longer contain the secret, but still have the key (an older
            # version reads $meta.password under StrictMode) and their port and volume mode.
            $old = Get-Content -Raw -LiteralPath (Join-Path $dir 'old.json')
            $old | Should -Not -Match 'secr'
            $oldMeta = $old | ConvertFrom-Json
            $oldMeta.PSObject.Properties['password'] | Should -Not -BeNullOrEmpty
            $oldMeta.password | Should -Be ''
            $oldMeta.port | Should -Be '8790'
            $oldMeta.useVolumes | Should -BeTrue
            $oldMeta.container | Should -Be 'a'
            $spaced = (Get-Content -Raw -LiteralPath (Join-Path $dir 'old spaced.json')) | ConvertFrom-Json
            $spaced.password | Should -Be ''
            $spaced.port | Should -Be '8791'
            # Files without a password value are left exactly as they were.
            (Get-Content -Raw -LiteralPath (Join-Path $dir 'new.json')).Trim() | Should -Be '{"container":"b","port":"8787","useVolumes":false}'
            (Get-Content -Raw -LiteralPath (Join-Path $dir 'blank.json')).Trim() | Should -Be '{"container":"c","password":"","port":"8787"}'
            (Get-Content -Raw -LiteralPath (Join-Path $dir 'repo.json')).Trim() | Should -Be '{"container":"d","repo":"password"}'

            # Running it again changes nothing (a blanked file no longer matches).
            & sh -c ($cleanup.Replace('/tmp/impactncd/', "$dir/"))
            $LASTEXITCODE | Should -Be 0
            (Get-Content -Raw -LiteralPath (Join-Path $dir 'old.json')) | Should -Be $old
        } finally {
            Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

# ═══════════════════════════════════════════════════════════════════════════════
#  C3: Ensure-RemoteDockerLogin quotes the repository path for the remote shell
#  (B6a-R5: a folder name with a single quote broke the command or could run code)
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Ensure-RemoteDockerLogin quotes the .env path (B6a-R5, mocked SSH)' -Tag Integration {
    BeforeAll {
        # Pester can only mock a command that exists; on machines without an ssh client a
        # throw-away global stand-in is created and removed again in AfterAll.
        $script:c3LoginSshStubAdded = $false
        if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
            function global:ssh { throw 'ssh stub: this call should have been mocked' }
            $script:c3LoginSshStubAdded = $true
        }
    }
    AfterAll {
        if ($script:c3LoginSshStubAdded) { Remove-Item -Path Function:\ssh -ErrorAction SilentlyContinue }
    }

    It 'Sends a path with a single quote as one safely quoted word' {
        $script:c3LoginCalls = [System.Collections.Generic.List[object]]::new()
        Mock ssh {
            $script:c3LoginCalls.Add(@($args))
            return ''
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -Location 'REMOTE@10.0.0.9'
        Ensure-RemoteDockerLogin -State $state -ProjectRoot "/srv/it's repo" | Should -BeFalse

        $script:c3LoginCalls.Count | Should -Be 1
        [string]$script:c3LoginCalls[0][-1] | Should -BeExactly "cat '/srv/it'\''s repo/docker_setup/.env' 2>/dev/null || true"
    }
}


# ═══════════════════════════════════════════════════════════════════════════════
#  GitHub user names with an underscore (UG-1, TD-3, X-1)
#  Resolve-GitHubUsernameInput accepts '_' (company-managed GitHub accounts use it,
#  for example 'jdoe_acme'). The commit and push code used a stricter rule without
#  '_', so such a user lost the IMPACT identity on commit, and every push from the
#  workstation was refused. These tests check that all three places use one rule.
# ═══════════════════════════════════════════════════════════════════════════════
Describe 'Git commit and push for a GitHub user name with an underscore' -Tag Integration {
    BeforeAll {
        # Pester can only mock commands that exist. Without OpenSSH a throw-away global
        # 'ssh' function stands in; it is removed again in AfterAll.
        $script:usSshStubAdded = $false
        if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
            function global:ssh { throw 'ssh stub called without a mock' }
            $script:usSshStubAdded = $true
        }
    }
    AfterAll {
        if ($script:usSshStubAdded) { Remove-Item -Path Function:\ssh -ErrorAction SilentlyContinue }
    }
    BeforeEach {
        Enable-NonInteractiveMode
        $script:usSshCalls = @()
        $script:usGitCalls = @()
        # One changed file on 'main' with an upstream, and a commit message with Push ticked.
        Mock Get-GitRepositoryState {
            [pscustomobject]@{ HasChanges = $true; StatusText = ' M f.R'; Branch = 'main'; Remote = 'git@github.com:o/r.git'; Ahead = 0; HasUpstream = $true; Conflicts = @(); OperationInProgress = '' }
        } -ModuleName 'IMPACT_Docker_GUI'
        Mock Show-GitCommitDialog { @{ Message = 'Update model'; Push = $true } } -ModuleName 'IMPACT_Docker_GUI'
    }
    AfterEach {
        Disable-NonInteractiveMode
    }

    It 'The username check in the first dialog accepts the name (lowercased)' {
        $r = InModuleScope 'IMPACT_Docker_GUI' { Resolve-GitHubUsernameInput -InputText 'JDoe_Acme' }
        $r.UserName | Should -Be 'jdoe_acme'
        $r.Problem | Should -BeNullOrEmpty
    }

    It 'The error text for an invalid name mentions underscores too' {
        $r = InModuleScope 'IMPACT_Docker_GUI' { Resolve-GitHubUsernameInput -InputText 'j.doe' }
        $r.UserName | Should -BeNullOrEmpty
        $r.Problem | Should -Match 'hyphens and underscores'
    }

    It 'Remote: commits with the IMPACT identity and pushes with ~/.ssh/id_ed25519_jdoe_acme' {
        Mock ssh { $script:usSshCalls += "$($args[-1])"; $global:LASTEXITCODE = 0; 'ok' } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'jdoe_acme' -Location 'REMOTE@10.0.0.5'
        $result = Invoke-GitChangeDetection -State $state -RepoPath '/home/shared-account/repo' -IsRemote $true
        $result.Outcome | Should -Be 'Pushed'
        $result.Success | Should -BeTrue
        $script:usSshCalls.Count | Should -Be 2
        $script:usSshCalls[0] | Should -Match "-c user\.name='jdoe_acme' -c user\.email='jdoe_acme@users\.noreply\.github\.com'"
        $script:usSshCalls[1] | Should -Match ([regex]::Escape("GIT_SSH_COMMAND='ssh -i ~/.ssh/id_ed25519_jdoe_acme -o IdentitiesOnly=yes"))
    }

    It 'Local: commits with the IMPACT identity' {
        Mock git {
            $joined = ($args | ForEach-Object { "$_" }) -join ' '
            $script:usGitCalls += $joined
            $global:LASTEXITCODE = 0
            # 'git diff --cached --quiet' exits 1 when something is staged.
            if ($joined -match 'diff --cached') { $global:LASTEXITCODE = 1; return }
        } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'jdoe_acme' -Location 'LOCAL'
        $result = Invoke-GitChangeDetection -State $state -RepoPath $TestDrive -IsRemote $false
        $result.Outcome | Should -Be 'Pushed'
        $commit = $script:usGitCalls | Where-Object { $_ -match ' commit ' }
        $commit | Should -Match 'user\.name=jdoe_acme'
        $commit | Should -Match 'user\.email=jdoe_acme@users\.noreply\.github\.com'
    }

    It 'Remote: still refuses a name with shell characters before ssh runs' {
        Mock ssh { $global:LASTEXITCODE = 0; 'ok' } -ModuleName 'IMPACT_Docker_GUI'

        $state = New-TestSessionState -UserName 'x;rm' -Location 'REMOTE@10.0.0.5'
        $push = InModuleScope 'IMPACT_Docker_GUI' -Parameters @{ s = $state } {
            param($s)
            Invoke-GitPushWithImpactKey -State $s -RepoPath '/home/shared-account/repo' -IsRemote $true -HasUpstream $true -Branch 'main'
        }
        $push.Success | Should -BeFalse
        $push.Output | Should -Match 'not a valid GitHub user name'
        Should -Invoke ssh -ModuleName 'IMPACT_Docker_GUI' -Times 0 -Exactly
    }
}
