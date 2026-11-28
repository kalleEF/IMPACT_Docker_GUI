<# IMPACT Docker GUI v2 - Module #>
# All core functions for IMPACT Docker GUI. Imported by the launcher script and by Pester tests.

Set-StrictMode -Version Latest

# ── Module-scope state ───────────────────────────────────────────────────────
$script:GlobalDebugFlag  = $false
$script:ThemePalette     = $null
$script:LogFile          = $null
$script:LogInit          = $false
$script:NonInteractive   = $false   # set via Enable-NonInteractiveMode

# ══════════════════════════════════════════════════════════════════════════════
#  Non-interactive mode toggle
# ══════════════════════════════════════════════════════════════════════════════
function Enable-NonInteractiveMode {
    <#
    .SYNOPSIS Enables headless / CI mode. All dialogs are suppressed;
              values must be pre-populated on the session state.
    #>
    $script:NonInteractive = $true
}

function Disable-NonInteractiveMode {
    $script:NonInteractive = $false
}

function Test-NonInteractiveMode {
    return $script:NonInteractive
}

# ══════════════════════════════════════════════════════════════════════════════
#  Logging
# ══════════════════════════════════════════════════════════════════════════════
function Initialize-Logging {
    if ($script:LogInit) { return }
    $script:LogInit = $true

    $disable = $env:IMPACT_LOG_DISABLE
    if ($disable -and $disable -match '^(1|true|yes)$') { return }

    $logPath = if ($env:IMPACT_LOG_FILE) { $env:IMPACT_LOG_FILE } else { Join-Path $HOME '.impact_gui/logs/impact.log' }
    try {
        $logDir = Split-Path -Parent $logPath
        if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
        if (Test-Path $logPath) {
            $info = Get-Item $logPath -ErrorAction SilentlyContinue
            if ($info -and $info.Length -gt 512KB) {
                Move-Item -Force -Path $logPath -Destination "$logPath.1" -ErrorAction SilentlyContinue
            }
        }
        $script:LogFile = $logPath
        $header = "[{0}] [INFO] log start (pid={1})" -f (Get-Date -Format 's'), $PID
        Add-Content -Path $logPath -Value $header -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch { }
}

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('Info','Warn','Error','Debug')][string]$Level = 'Info'
    )
    Initialize-Logging
    if ($Level -ne 'Debug' -or $script:GlobalDebugFlag) {
        switch ($Level) {
            'Info'  { Write-Host "[INFO]  $Message" -ForegroundColor Cyan }
            'Warn'  { Write-Host "[WARN]  $Message" -ForegroundColor Yellow }
            'Error' { Write-Host "[ERROR] $Message" -ForegroundColor Red }
            'Debug' { Write-Host "[DEBUG] $Message" -ForegroundColor DarkGray }
        }
    }

    if ($script:LogFile) {
        try {
            $stamp = Get-Date -Format 's'
            Add-Content -Path $script:LogFile -Value "[$stamp] [$Level] $Message" -Encoding UTF8 -ErrorAction SilentlyContinue
        } catch { }
    }
}

# ══════════════════════════════════════════════════════════════════════════════
#  Build / version info
# ══════════════════════════════════════════════════════════════════════════════
function Get-BuildInfo {
    # The footer shows these values so that a screenshot identifies which copy of the
    # tool a colleague is running. They must therefore describe THIS copy of the tool,
    # not the moment it was started or some other git repository around it.
    $version = '2.1.0'
    $built = $null
    $commit = $null
    $dirty = $false
    $moduleDir = $PSScriptRoot

    # Version: read it from the module manifest (.psd1) next to this file, so it only
    # has to be changed in one place. Falls back to the default above.
    try {
        $manifestPath = if ($moduleDir) { Join-Path $moduleDir 'IMPACT_Docker_GUI.psd1' } else { $null }
        if ($manifestPath -and (Test-Path -LiteralPath $manifestPath)) {
            $manifest = Import-PowerShellDataFile -LiteralPath $manifestPath -ErrorAction Stop
            if ($manifest.ContainsKey('ModuleVersion') -and $manifest.ModuleVersion) { $version = [string]$manifest.ModuleVersion }
        }
    } catch { }

    # Built: the last time the module file was changed (when this release was built or
    # copied). Previously this was Get-Date, i.e. simply the time the tool was launched.
    try {
        $moduleFile = if ($moduleDir) { Join-Path $moduleDir 'IMPACT_Docker_GUI.psm1' } else { $null }
        if ($moduleFile -and (Test-Path -LiteralPath $moduleFile)) {
            $built = (Get-Item -LiteralPath $moduleFile -ErrorAction Stop).LastWriteTime.ToString('s')
        }
    } catch { }
    if (-not $built) { $built = (Get-Date).ToString('s') }

    try {
        $git = Get-Command git -ErrorAction SilentlyContinue
        if ($git -and $moduleDir) {
            # Only report a commit if the module file is tracked by the git repository it
            # sits in. If the tool folder was copied into some unrelated repository, that
            # repository's commit says nothing about this tool. 'git -C' avoids changing
            # the current location (no Push-/Pop-Location to clean up on errors).
            & git -C $moduleDir ls-files --error-unmatch 'IMPACT_Docker_GUI.psm1' 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) {
                $commit = & git -C $moduleDir rev-parse --short HEAD 2>$null
                $status = & git -C $moduleDir status --porcelain -- . 2>$null
                if ($status) { $dirty = $true }
            }
        }
    } catch { $commit = $null }

    $commitTag = if ($commit) { $commit + $(if($dirty){'*'}) } else { 'unknown' }
    Write-Log "Build info resolved: commit=$commitTag dirty=$dirty" 'Debug'
    return [pscustomobject]@{ Version=$version; Built=$built; Commit=$commitTag }
}

# ══════════════════════════════════════════════════════════════════════════════
#  Session state factory
# ══════════════════════════════════════════════════════════════════════════════
function New-SessionState {
    param(
        [switch]$PS7Requested
    )
    $state = [PSCustomObject]@{
        UserName          = $null
        Password          = $null
        RemoteHost        = $null
        RemoteHostIp      = $null
        RemoteUser        = $null   # the workstation account; chosen in the location dialog
        RemoteRepoBase    = $null
        ContainerLocation = $null  # "LOCAL" or "REMOTE@<ip>"
        SelectedRepo      = $null
        ContainerName     = $null
        Paths             = @{
            LocalRepo   = $null
            RemoteRepo  = $null
            OutputDir   = $null
            SynthpopDir = $null
            SshPrivate  = $null
            SshPublic   = $null
        }
        Flags             = @{
            Debug            = $false
            UseDirectSsh     = $false
            UseVolumes       = $false
            Rebuild          = $false
            HighComputeDemand= $false
            PS7Requested     = $PS7Requested.IsPresent
        }
        Ports             = @{
            Requested = $null
            Assigned  = $null
            Used      = @()
        }
        Metadata          = @{}
    }

    Write-Log "Initialized session state (PID=$PID)." 'Info'
    Write-Log "State defaults -> RemoteUser=$($state.RemoteUser), PS7Requested=$($state.Flags.PS7Requested), Debug=$($state.Flags.Debug)" 'Debug'
    return $state
}

# ══════════════════════════════════════════════════════════════════════════════
#  PowerShell 7 guard
# ══════════════════════════════════════════════════════════════════════════════
function Test-PowerShellVersionSupported {
    <#
    .SYNOPSIS Pure helper for Ensure-PowerShell7: is this PowerShell edition/version new enough?
    .NOTES    PowerShell 7.3 is the minimum because older versions pass arguments to
              native programs in the "legacy" way: an empty argument such as the empty
              passphrase in 'ssh-keygen -N ""' is silently dropped, so ssh-keygen took
              the next argument ('-q') as the passphrase and created an encrypted key.
              Embedded double quotes (docker inspect templates) were also mangled.
    #>
    param(
        [string]$Edition,
        [version]$Version
    )
    if ($Edition -ne 'Core' -or -not $Version) { return $false }
    return ($Version -ge [version]'7.3')
}

function New-ImpactNotifiedException {
    <#
    .SYNOPSIS Builds the error that Ensure-PowerShell7 throws when it stops on purpose (B6a-R2).
    .NOTES    When -UserNotified is $true, the user has just seen a message box that explains
              the problem. The flag Data['ImpactUserNotified'] tells the launcher's fatal-error
              handler not to show a second, confusing "fatal error" box for the same problem.
              The message text is unchanged, so callers that look at the text still work.
    #>
    param([string]$Message, [bool]$UserNotified)
    $exception = [System.Exception]::new($Message)
    if ($UserNotified) { $exception.Data['ImpactUserNotified'] = $true }
    return $exception
}

function Ensure-PowerShell7 {
    param([bool]$PS7RequestedFlag = $false)

    # $PSVersionTable.PSVersion is a SemanticVersion in PowerShell 7 and cannot be
    # compared with [version] directly, so build a plain Major.Minor version first.
    $currentVersion = [version]('{0}.{1}' -f $PSVersionTable.PSVersion.Major, $PSVersionTable.PSVersion.Minor)
    $isCore = $PSVersionTable.PSEdition -eq 'Core'
    if (Test-PowerShellVersionSupported -Edition $PSVersionTable.PSEdition -Version $currentVersion) { return }

    if ($isCore) {
        # We ARE in PowerShell 7, but an old one (7.0 - 7.2). Do not try to restart:
        # the 'pwsh' found on PATH is almost certainly this same old version, which
        # would restart itself again and again. Ask the user to update instead.
        $tooOldMsg = "Your PowerShell version ($($PSVersionTable.PSVersion)) is too old. IMPACT needs PowerShell 7.3 or newer.`n`nTo update, open a terminal and run:`n`n    winget upgrade Microsoft.PowerShell`n`nor install the latest version from https://aka.ms/powershell-release`n`nThen start IMPACT again."
        $boxShown = $false
        if (-not $script:NonInteractive) {
            try { Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue } catch { }
            try { [System.Windows.Forms.MessageBox]::Show($tooOldMsg,'PowerShell update required','OK','Error') | Out-Null; $boxShown = $true } catch { }
        }
        Write-Log "PowerShell $($PSVersionTable.PSVersion) is too old; 7.3 or newer is required." 'Error'
        throw (New-ImpactNotifiedException -Message "PowerShell 7.3 or newer is required (found $($PSVersionTable.PSVersion))." -UserNotified $boxShown)
    }

    # Below here we run in Windows PowerShell 5.1 (Desktop edition).
    $pwsh = Get-Command pwsh -ErrorAction SilentlyContinue
    if ($pwsh -and -not $PS7RequestedFlag) {
        Write-Log 'PowerShell 7 is required. Restarting under pwsh...' 'Warn'

        # Find the launcher script. Inside a module, $PSCommandPath is the .psm1 itself
        # and the process path is powershell.exe, so neither can be used (the old code
        # ended up restarting powershell.exe instead of the GUI). The launcher always
        # imports this module from its own folder, so the script sits next to it.
        $scriptPath = $null
        if ($PSScriptRoot) { $scriptPath = Join-Path $PSScriptRoot 'IMPACT_Docker_GUI_v2.ps1' }
        if (-not $scriptPath -or -not (Test-Path -LiteralPath $scriptPath)) {
            $notFoundMsg = "IMPACT could not restart itself in PowerShell 7 because the file 'IMPACT_Docker_GUI_v2.ps1' was not found next to the module.`n`nPlease start IMPACT by double-clicking IMPACT.bat in the IMPACT folder."
            $boxShown = $false
            if (-not $script:NonInteractive) {
                try { Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue } catch { }
                try { [System.Windows.Forms.MessageBox]::Show($notFoundMsg,'IMPACT - please use IMPACT.bat','OK','Error') | Out-Null; $boxShown = $true } catch { }
            }
            Write-Log "Cannot relaunch under pwsh: launcher script not found at '$scriptPath'." 'Error'
            throw (New-ImpactNotifiedException -Message 'Unable to relaunch under pwsh (launcher script not found).' -UserNotified $boxShown)
        }
        try { $scriptPath = [System.IO.Path]::GetFullPath($scriptPath) } catch { Write-Log "Could not normalize script path: $scriptPath" 'Warn' }

        # Always relaunch with -File. The path is wrapped in double quotes by hand because
        # Windows PowerShell's Start-Process joins the arguments with plain spaces, and
        # user folders such as 'C:\Users\Max Mustermann' contain spaces.
        # -PS7Requested tells the new process that it was started by this relaunch.
        $pwshArgs = @('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$scriptPath`"",'-PS7Requested')
        Write-Log "Relaunching under pwsh with script: $scriptPath" 'Info'

        $proc = Start-Process -FilePath $pwsh.Source -ArgumentList $pwshArgs -WorkingDirectory $PWD.Path -NoNewWindow -Wait -PassThru
        # Pass the exit code of the PowerShell 7 process on, so IMPACT.bat can see failures.
        $exitCode = 0
        if ($proc) { $exitCode = $proc.ExitCode }
        exit $exitCode
    }

    $boxShown = $false
    if (-not $script:NonInteractive) {
        try { Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue } catch { }
        try { [System.Windows.Forms.MessageBox]::Show("PowerShell 7 (version 7.3 or newer) is required. Please install it from https://aka.ms/powershell-release (or run: winget install Microsoft.PowerShell) and try again.",'PowerShell 7 required','OK','Error') | Out-Null; $boxShown = $true } catch { }
    }
    Write-Log 'PowerShell 7 (pwsh) is required but not installed.' 'Error'
    throw (New-ImpactNotifiedException -Message 'PowerShell 7 (pwsh) is required.' -UserNotified $boxShown)
}

# ══════════════════════════════════════════════════════════════════════════════
#  SSH / Docker helpers
# ══════════════════════════════════════════════════════════════════════════════
function Get-RemoteHostString {
    param([pscustomobject]$State)
    Write-Log "Resolving remote host target (RemoteHost=$($State.RemoteHost), IP=$($State.RemoteHostIp))." 'Debug'
    if ($State.RemoteHost) { return $State.RemoteHost }
    return $State.RemoteHostIp
}

function New-RemoteHostString {
    <#
    .SYNOPSIS
        The SSH target "<account>@<address>" for the workstation.
    .DESCRIPTION
        The ONLY place that puts the account name and the workstation address together.
        Select-Location stores the result in $State.RemoteHost; ssh, docker (DOCKER_HOST)
        and git use it from there (see Get-RemoteHostString).
    .PARAMETER RemoteUser
        The account on the workstation.
    .PARAMETER Address
        The address of the workstation, for example 192.0.2.10.
    .EXAMPLE
        New-RemoteHostString -RemoteUser 'shared-account' -Address '192.0.2.10'
        # -> 'shared-account@192.0.2.10'
    #>
    param(
        # Empty values are allowed and give the same text as before this function existed
        # (for example '@192.0.2.10' without an account).
        [AllowNull()][AllowEmptyString()][string]$RemoteUser,
        [AllowNull()][AllowEmptyString()][string]$Address
    )
    return "$RemoteUser@$Address"
}

function Get-RemoteAccountPaths {
    <#
    .SYNOPSIS
        The folders and files of an account on the workstation.
    .DESCRIPTION
        The ONLY place that knows how the folders of a workstation account are laid out.
        Returns an object with:
          Home      the home folder: -HomeFolder, else /home/<account>
          RepoBase  the default folder of the model repositories (<home>/Repositories, the
                    default of REPO_BASE); the remote preparation uses REPO_BASE itself
          SshKey    the copy of the person's private GitHub key in the account,
                    <home>/.ssh/id_ed25519_<GitHub user name> ($null without -UserName)
        Every other function and the GUI script take these paths from here.
    .PARAMETER RemoteUser
        The account on the workstation.
    .PARAMETER UserName
        The GitHub user name of the person; only needed for SshKey.
    .EXAMPLE
        (Get-RemoteAccountPaths -RemoteUser 'shared-account').Home
        # -> '/home/shared-account'
    #>
    param(
        # Empty values are allowed and give the same text as before this function existed.
        [AllowNull()][AllowEmptyString()][string]$RemoteUser,
        [AllowNull()][AllowEmptyString()][string]$UserName,
        # The home folder as the workstation reported it (start-up check of the remote
        # preparation); without it, /home/<account>.
        [AllowNull()][AllowEmptyString()][string]$HomeFolder
    )
    $accountHome = if ($HomeFolder) { $HomeFolder } else { "/home/$RemoteUser" }
    return [pscustomobject]@{
        Home     = $accountHome
        # The default of REPO_BASE (%h/Repositories). The remote preparation replaces it
        # with REPO_BASE of the workstation's site settings.
        RepoBase = "$accountHome/Repositories"
        SshKey   = if ($PSBoundParameters.ContainsKey('UserName')) { "$accountHome/.ssh/id_ed25519_$UserName" } else { $null }
    }
}

function Get-ContainerUserNumbers {
    <#
    .SYNOPSIS
        The user and group number that the container's user rstudio gets (USERID and GROUPID).
    .DESCRIPTION
        The ONLY place that decides the user numbers of a container. Returns a hashtable
        with Uid and Gid (both text).
        LOCAL: 1000 and 1000. Docker Desktop runs the containers in its own Linux layer,
        where these numbers are fine.
        REMOTE: the number of the account and the number of the shared group, as the
        start-up check of the remote preparation read them ($State.Metadata RemoteUid and
        RemoteSharedGid). Without them (an older session state): 'id -u' and 'id -g' over
        SSH. Then the container's rstudio user owns files with the same numbers as the
        account, and the container does not change the owner of mounted files (especially
        .git). If the numbers cannot be read, 1000 and 1000 stay, with a warning in the log.
    .PARAMETER State
        The session state (ContainerLocation, Paths.SshPrivate and the remote target).
    #>
    param([pscustomobject]$State)
    $containerUid = '1000'
    $containerGid = '1000'
    # REMOTE, version 2.1: the start-up check of the remote preparation read the number of
    # the account and the number of the shared group (SHARED_GROUP). The container gets
    # them as IMPACT_UID and IMPACT_GID, so files it writes belong to the person and to
    # the shared group.
    if ($State.ContainerLocation -like 'REMOTE@*' -and $State.Metadata -and $State.Metadata['RemoteUid'] -and $State.Metadata['RemoteSharedGid']) {
        return @{ Uid = [string]$State.Metadata['RemoteUid']; Gid = [string]$State.Metadata['RemoteSharedGid'] }
    }
    if ($State.ContainerLocation -like 'REMOTE@*') {
        try {
            $remoteHost = Get-RemoteHostString -State $State
            $sshKey = $State.Paths.SshPrivate
            $idSshArgs = @('-n', '-i', $sshKey, '-o', 'IdentitiesOnly=yes', '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=accept-new', '-o', 'ConnectTimeout=15', $remoteHost)
            $uidOut = (& ssh @idSshArgs 'id -u' 2>$null)
            $gidOut = (& ssh @idSshArgs 'id -g' 2>$null)
            # $LASTEXITCODE is the exit code of the second ssh call ('id -g').
            if ($LASTEXITCODE -eq 0 -and $uidOut -match '^\d+$') {
                $containerUid = $uidOut.Trim()
                $containerGid = $gidOut.Trim()
                Write-Log "Remote host user uid=$containerUid gid=$containerGid" 'Info'
            }
        } catch {
            # Kept as before: if only the group number fails, the user number found
            # above stays and the group number stays 1000.
            Write-Log "Could not detect remote uid/gid, defaulting to 1000:1000: $($_.Exception.Message)" 'Warn'
        }
    }
    return @{ Uid = $containerUid; Gid = $containerGid }
}

function Set-DockerSSHEnvironment {
    param([pscustomobject]$State)
    if ($State.ContainerLocation -like 'REMOTE@*') {
        # Always rebuild DOCKER_SSH_OPTS and DOCKER_HOST from the CURRENT state. They used
        # to be set only once per session, so after going Back and choosing another
        # workstation (or user), docker kept talking to the OLD host with the old key
        # while the ssh calls already went to the new one.
        $keyPath = $State.Paths.SshPrivate
        if (-not $keyPath) { $keyPath = "$HOME/.ssh/id_ed25519_$($State.UserName)" }
        $env:DOCKER_SSH_OPTS = "-i `"$keyPath`" -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o BatchMode=yes -o ConnectTimeout=30"
        Write-Log "Prepared DOCKER_SSH_OPTS for remote Docker access." 'Debug'
        if ($State.Flags.UseDirectSsh) {
            $remoteHost = Get-RemoteHostString -State $State
            $wantedDockerHost = "ssh://$remoteHost"
            if ($env:DOCKER_HOST -ne $wantedDockerHost) {
                $env:DOCKER_HOST = $wantedDockerHost
                Write-Log "Using direct SSH Docker host at $remoteHost" 'Info'
            }
            Write-Log "Direct SSH Docker mode active; DOCKER_HOST=$env:DOCKER_HOST" 'Debug'
        } elseif ($env:DOCKER_HOST -and $env:DOCKER_HOST -match '^ssh://') {
            # A Docker context is used for this workstation now. Remove the ssh:// value
            # left over from an earlier direct-SSH fallback, otherwise docker commands
            # without an explicit --context would still go to that earlier host.
            $env:DOCKER_HOST = $null
            Write-Log 'Cleared leftover ssh:// DOCKER_HOST because a Docker context is in use.' 'Debug'
        }
    } else {
        Write-Log 'Using local Docker engine (no remote SSH context).' 'Info'
        Write-Log 'Clearing DOCKER_HOST/DOCKER_SSH_OPTS for local mode.' 'Debug'
        $env:DOCKER_SSH_OPTS = $null
        $env:DOCKER_HOST = $null
    }
}

function Get-DockerContextArgs {
    param([pscustomobject]$State)
    Write-Log "Selecting Docker context arguments for $($State.ContainerLocation)" 'Debug'
    $result = @()
    if ($State.ContainerLocation -like 'REMOTE@*') {
        if ($State.Flags.UseDirectSsh) {
            $result = @()
        } elseif ($State.Metadata.ContainsKey('RemoteDockerContext') -and $State.Metadata.RemoteDockerContext) {
            $result = @('--context',$State.Metadata.RemoteDockerContext)
        }
    } elseif ($State.ContainerLocation -eq 'LOCAL' -and $State.Metadata.ContainsKey('LocalDockerContext') -and $State.Metadata.LocalDockerContext) {
        $result = @('--context',$State.Metadata.LocalDockerContext)
    }
    Write-Log "Docker context args: $([string]::Join(' ', $result))" 'Debug'
    return $result
}

function Convert-PathToDockerFormat {
    param([string]$Path)
    Write-Log "Converting path to Docker format: $Path" 'Debug'
    if ($Path -match '^([A-Za-z]):\\?(.*)$') {
        $drive = $matches[1].ToLower()
        $rest = $matches[2] -replace '\\','/'
        $converted = "/$drive/$rest" -replace '/{2,}','/' -replace '/$',''
        Write-Log "Converted path: $converted" 'Debug'
        return $converted
    }
    $converted = $Path -replace '\\','/'
    Write-Log "Converted path: $converted" 'Debug'
    return $converted
}

# ══════════════════════════════════════════════════════════════════════════════
#  Remote SSH key / metadata helpers
# ══════════════════════════════════════════════════════════════════════════════
function Test-RemoteSSHKeyFiles {
    <#
    .SYNOPSIS Checks, just before a remote container starts, that the user's
              private SSH key is on the workstation (the container mounts it).
    .DESCRIPTION Returns $true when the key file exists there, otherwise $false.
                 Only the key is required. known_hosts is no longer checked:
                 IMPACT stopped copying this PC's known_hosts over the shared
                 workstation account's file, so it is not ours to require.
                 The function also records WHY the check failed, so the GUI can
                 say "check your VPN" instead of always "files missing":
                   $State.Metadata['RemoteSshCheckStatus']  = 'OK', 'KeyMissing',
                       'Unreachable', 'HostKeyChanged' or 'LoginFailed'
                   $State.Metadata['RemoteSshCheckMessage'] = text for the user
                       ($null when everything is fine)
    #>
    param([pscustomobject]$State)
    if ($State.ContainerLocation -notlike 'REMOTE@*') { return $true }
    $remoteHost = Get-RemoteHostString -State $State
    Write-Log "Checking remote SSH key on $remoteHost" 'Info'
    $localKeyPath = $State.Paths.SshPrivate
    $remoteKeyPath = (Get-RemoteAccountPaths -RemoteUser $State.RemoteUser -UserName $State.UserName -HomeFolder $State.Metadata['RemoteHome']).SshKey
    $remoteIp = if ($State.RemoteHostIp) { $State.RemoteHostIp } else { $remoteHost }

    # One ssh call whose remote command ALWAYS prints a marker once it runs on
    # the workstation. If neither marker comes back, ssh itself failed (network,
    # VPN, login), which is a different problem from "the key file is missing".
    $checkCmd = "if [ -f '$remoteKeyPath' ]; then echo IMPACT_KEY_OK; else echo IMPACT_KEY_MISSING; fi"
    $checkOut = $null
    try {
        # 2>&1 keeps ssh's own error text, so we can tell the user what went wrong.
        $checkOut = & ssh -n -i $localKeyPath -o StrictHostKeyChecking=accept-new -o IdentitiesOnly=yes -o ConnectTimeout=10 -o BatchMode=yes $remoteHost $checkCmd 2>&1
    } catch {
        $checkOut = $_.Exception.Message
    }
    $checkText = (@($checkOut) | ForEach-Object { "$_" }) -join ' | '
    Write-Log "Remote SSH check raw output: '$checkText'" 'Debug'

    if ($checkText -match 'IMPACT_KEY_OK') {
        $status = 'OK'
    } elseif ($checkText -match 'IMPACT_KEY_MISSING') {
        $status = 'KeyMissing'
    } else {
        $status = switch (Get-SshFailureKind -Output $checkOut) {
            'Unreachable'    { 'Unreachable' }
            'HostKeyChanged' { 'HostKeyChanged' }
            default          { 'LoginFailed' }
        }
    }

    # Plain-language text for the GUI. The GUI cannot re-run the key setup by
    # itself; the remote setup step runs when IMPACT starts, so "start IMPACT
    # again" is the way to repair a missing or no longer accepted key.
    $message = switch ($status) {
        'OK'             { $null }
        'KeyMissing'     { "Your SSH key was not found on the workstation ($remoteIp).`n`nClose IMPACT and start it again. The remote setup step copies your key to the workstation." }
        'Unreachable'    { "IMPACT cannot reach the workstation ($remoteIp).`n`nPlease check that you are connected to the institute network (or the VPN when working from home) and that the workstation is switched on, then press Start again." }
        'HostKeyChanged' { "The workstation ($remoteIp) identified itself with a different SSH host key than the one this PC remembers. This is expected after the workstation was reinstalled, but it can also mean that the connection is being intercepted.`n`nAsk the workstation admin whether it was reinstalled. If it was, run this command in PowerShell and then start IMPACT again:`n  ssh-keygen -R $remoteIp" }
        default          { "The workstation ($remoteIp) no longer accepts the SSH key of this PC.`n`nClose IMPACT and start it again: it then shows your public key, which the administrator of the workstation enrols for your account." }
    }

    Write-Log "Remote SSH key check result: $status" $(if ($status -eq 'OK') { 'Info' } else { 'Warn' })
    if ($State.PSObject.Properties['Metadata'] -and $State.Metadata -is [hashtable]) {
        $State.Metadata['RemoteSshCheckStatus']  = $status
        $State.Metadata['RemoteSshCheckMessage'] = $message
    }
    return ($status -eq 'OK')
}

<#
.SYNOPSIS Sorts the error text of a failed ssh (or Posh-SSH) call into a few
          plain categories, so the GUI can tell the user what to do next.
.DESCRIPTION Returns one of:
               'HostKeyChanged' the workstation's SSH host key differs from the
                                stored one (reinstalled machine, or interception)
               'Unreachable'    no network connection to the workstation
                                (VPN off, machine off, wrong IP, name not found)
               'AuthFailed'     the workstation answered but refused the login
                                (key not authorised yet, or wrong password)
               'Unknown'        anything else, including no output at all
             The patterns are OpenSSH's own messages (OpenSSH does not translate
             them, and "connect to host ... port ..." is its prefix for every
             network error) plus the .NET exception names Posh-SSH throws, so the
             result does not depend on the Windows display language.
.PARAMETER Output Whatever the call produced: strings, ErrorRecords from 2>&1,
                  or an exception message. $null is allowed.
#>
function Get-SshFailureKind {
    param([AllowNull()][object]$Output)
    $text = (@($Output) | ForEach-Object { "$_" }) -join "`n"
    # Checked first: when a host key changed, OpenSSH also prints other lines.
    if ($text -match 'REMOTE HOST IDENTIFICATION HAS CHANGED|Host key verification failed|Offending \S+ key') { return 'HostKeyChanged' }
    if ($text -match 'connect to host \S+ port \d+|Could not resolve hostname|timed out|No route to host|Network is unreachable|Connection refused|kex_exchange_identification|SocketException|SshOperationTimeoutException') { return 'Unreachable' }
    if ($text -match 'Permission denied|Too many authentication failures|SshAuthenticationException') { return 'AuthFailed' }
    return 'Unknown'
}

# -----------------------------------------------------------------------------
# Docker credentials and remote-login helpers
# -----------------------------------------------------------------------------
function Get-DockerCredentialsFromDotEnv {
    param(
        [string]$EnvPath,
        # [string[]] instead of [string]: output of a native command such as 'ssh cat'
        # arrives as one string per line. A [string] parameter would glue those lines
        # together with SPACES, so the key=value pairs could no longer be found.
        [string[]]$EnvContent
    )

    if (-not $EnvContent) {
        if ($EnvPath -and (Test-Path $EnvPath)) {
            try { $EnvContent = Get-Content -Path $EnvPath -Raw -ErrorAction Stop } catch { return $null }
        } else { return $null }
    }

    # Join the lines with real line breaks before splitting them again below.
    $envText = $EnvContent -join "`n"

    $map = @{}
    foreach ($line in ($envText -split "`n")) {
        $l = $line.Trim()
        if (-not $l -or $l.StartsWith('#')) { continue }
        if ($l -notmatch '=') { continue }
        $parts = $l -split '=',2
        $k = $parts[0].Trim()
        $v = $parts[1].Trim()
        if (($v.StartsWith("'") -and $v.EndsWith("'")) -or ($v.StartsWith('"') -and $v.EndsWith('"'))) { $v = $v.Substring(1,$v.Length-2) }
        $map[$k] = $v
    }

    # Common key pairs (priority order)
    $candidates = @(
        @{ user = 'DOCKERHUB_USERNAME'; pass = 'DOCKERHUB_TOKEN'; registry = 'docker.io' },
        @{ user = 'DOCKER_USERNAME';     pass = 'DOCKER_PASSWORD';  registry = 'docker.io' },
        @{ user = 'DOCKER_USER';         pass = 'DOCKER_PASS';      registry = 'docker.io' },
        @{ user = 'REGISTRY_USERNAME';   pass = 'REGISTRY_TOKEN';   registry = $(if ($map.ContainsKey('REGISTRY_HOST') -and $map['REGISTRY_HOST']) { $map['REGISTRY_HOST'] } else { 'docker.io' }) },
        @{ user = 'GHCR_USERNAME';       pass = 'GHCR_TOKEN';       registry = 'ghcr.io' }
    )

    foreach ($cand in $candidates) {
        $uKey = $cand.user; $pKey = $cand.pass
        if ($map.ContainsKey($uKey) -and $map.ContainsKey($pKey) -and $map[$uKey] -and $map[$pKey]) {
            return [pscustomobject]@{ Username = $map[$uKey]; Password = $map[$pKey]; Registry = $cand.registry; Source = 'dotenv' }
        }
    }

    return $null
}

function Ensure-RemoteDockerLogin {
    param(
        [pscustomobject]$State,
        [string]$ProjectRoot
    )

    if ($State.ContainerLocation -notlike 'REMOTE@*') { return $false }
    $remoteHost = Get-RemoteHostString -State $State
    $keyPath = $State.Paths.SshPrivate

    $envPathRemote = if ($ProjectRoot) { "$ProjectRoot/docker_setup/.env" } else { 'docker_setup/.env' }
    Write-Log "Attempting to read repo .env at $envPathRemote on $remoteHost" 'Debug'

    $envContent = $null
    # B6a-R5: the path comes from a folder name on the shared workstation. Plain '...'
    # quoting broke on a name with a single quote (the login then silently failed), and a
    # crafted folder name could even run commands on the shared account.
    # ConvertTo-PosixShellLiteral quotes it safely for the remote shell.
    $envPathQuoted = ConvertTo-PosixShellLiteral -Value $envPathRemote
    try {
        $envContent = & ssh -n -i $keyPath -o StrictHostKeyChecking=accept-new -o IdentitiesOnly=yes -o ConnectTimeout=15 -o BatchMode=yes $remoteHost "cat $envPathQuoted 2>/dev/null || true"
    } catch {
        Write-Log "Failed to read remote .env: $($_.Exception.Message)" 'Debug'
        return $false
    }
    if (-not $envContent) { Write-Log 'No .env content found on remote.' 'Debug'; return $false }

    # ssh returns one string per line; join them with line breaks so every
    # KEY=value line is parsed on its own (see Get-DockerCredentialsFromDotEnv).
    $creds = Get-DockerCredentialsFromDotEnv -EnvContent ($envContent -join "`n")
    if (-not $creds) { Write-Log 'No Docker credentials found in repo .env.' 'Info'; return $false }

    if (-not $creds.Username -or -not $creds.Password) { Write-Log 'Incomplete credentials in .env; cannot login.' 'Debug'; return $false }

    $user = $creds.Username; $pw = $creds.Password; $registry = $creds.Registry

    # The user name and registry come from a file in the repository and are placed
    # inside a command that the remote shell runs. Only allow plain characters so a
    # quote or '$(...)' in the file cannot change that command.
    if ($user -notmatch '^[A-Za-z0-9._@+-]+$' -or ($registry -and $registry -notmatch '^[A-Za-z0-9.:/-]+$')) {
        Write-Log 'Docker user name or registry in repo .env contains unsupported characters; skipping automatic login.' 'Warn'
        return $false
    }

    # Without a server name, 'docker login' always logs in to Docker Hub. For GHCR or a
    # custom registry the server must be given, otherwise that token is sent to Docker Hub.
    $registryArg = ''
    if ($registry -and $registry -notin @('docker.io','index.docker.io','registry-1.docker.io')) { $registryArg = " '$registry'" }
    Write-Log ("Attempting remote docker login using .env (user={0} registry={1})" -f $user, $registry) 'Info'

    try {
        # The password is sent through ssh's standard input (piped below) instead of being
        # part of the remote command line. Command lines are visible to every user of the
        # workstation (ps, /proc), and the old base64 encoding there was no protection.
        # Note: no '-n' here, because '-n' would cut off that standard input.
        $cmd = "docker login$registryArg -u '$user' --password-stdin 2>&1"
        $sshArgs = @('-o','StrictHostKeyChecking=accept-new','-o','ConnectTimeout=15','-o','BatchMode=yes','-o','IdentitiesOnly=yes','-i',"$keyPath",$remoteHost,$cmd)
        $out = $pw | & ssh @sshArgs 2>&1
        $outText = if ($out -is [System.Array]) { ($out -join "`n") } else { [string]$out }
        if ($outText -match 'Login Succeeded') { Write-Log 'Remote docker login succeeded (masked).' 'Info'; return $true }
        Write-Log ("Remote docker login output (masked): {0}" -f ($outText -replace [regex]::Escape($pw),'***')) 'Debug'
    } catch {
        Write-Log "Remote docker login attempt failed: $($_.Exception.Message)" 'Warn'
    }

    return $false
}

function Get-ContainerRuntimeInfo {
    param([pscustomobject]$State)
    # Besides the port, this also recovers how the container was started
    # (volume mode, result folders, volume names), so a session resumed after
    # reopening the GUI can still copy results back at Stop (F01/F04).
    # UseVolumes stays $null when it could not be found out (for example because
    # docker inspect failed), so callers can tell "unknown" apart from "no volumes".
    # RepoPath is the repository folder the container was started from (label
    # impact.repo_path, F84); it stays $null for containers started by older versions.
    $info = @{ Password = $null; Port = $null; UseVolumes = $null; OutputDir = $null; SynthpopDir = $null; VolumeOutput = $null; VolumeSynthpop = $null; RepoPath = $null }
    $cmdEnv = @('inspect','-f','{{range .Config.Env}}{{println .}}{{end}}',$State.ContainerName)
    $cmdPort= @('inspect','-f','{{range $p, $c := .NetworkSettings.Ports}}{{if eq $p "8787/tcp"}}{{range $c}}{{println .HostPort}}{{end}}{{end}}{{end}}',$State.ContainerName)
    # Labels and mounts in one call, separated by a TAB. A TAB can never appear inside
    # the JSON itself (JSON escapes it as \t), so splitting on it is safe.
    $cmdMeta= @('inspect','-f',('{{json .Config.Labels}}' + "`t" + '{{json .Mounts}}'),$State.ContainerName)
    $ctxArgs = Get-DockerContextArgs -State $State
    $cmdEnv = $ctxArgs + $cmdEnv
    $cmdPort= $ctxArgs + $cmdPort
    $cmdMeta= $ctxArgs + $cmdMeta
    Write-Log "Inspecting container $($State.ContainerName) for runtime info." 'Info'
    try {
        $envLines = & docker @cmdEnv 2>$null
        $portLine = & docker @cmdPort 2>$null
        # Log only the variable NAMES: the values include the RStudio password, and
        # Debug lines are always written to the log file on disk.
        $envNames = @($envLines -split "`n" | Where-Object { $_ -match '=' } | ForEach-Object { ($_ -split '=', 2)[0] })
        Write-Log "Inspect env variable names: $($envNames -join ',')" 'Debug'
        Write-Log "Inspect port output: $portLine" 'Debug'
        # The password is no longer read back (spec 7.8: never displayed), so Password
        # stays $null. In REMOTE the container holds no readable copy anyway.
        if ($portLine) {
            $info.Port = (($portLine -split "`n|`r") | Where-Object { $_ -match '\S' } | Select-Object -First 1).Trim()
        }

        $metaRaw = (@(& docker @cmdMeta 2>$null) -join '')
        if ($LASTEXITCODE -eq 0 -and $metaRaw -match "`t") {
            $metaParts = $metaRaw -split "`t", 2
            # -AsHashtable copes with image labels whose names differ only in case,
            # which would make the default ConvertFrom-Json throw.
            $labels = $metaParts[0] | ConvertFrom-Json -AsHashtable
            if (-not $labels) { $labels = @{} }
            $mounts = @($metaParts[1] | ConvertFrom-Json -AsHashtable)

            # 1) Look at the volumes that are really mounted. This also works for
            #    containers started by older versions of this tool, which had no labels.
            foreach ($mnt in $mounts) {
                if ($mnt -isnot [System.Collections.IDictionary]) { continue }
                if ($mnt['Type'] -ne 'volume' -or -not $mnt['Name']) { continue }
                $dest = [string]$mnt['Destination']
                if ($dest -like '*/outputs') { $info.VolumeOutput = [string]$mnt['Name'] }
                elseif ($dest -like '*/inputs/synthpop') { $info.VolumeSynthpop = [string]$mnt['Name'] }
            }

            # 2) Labels written by Get-ImpactContainerLabelArgs when the container was started.
            if ($labels['impact.use_volumes']) {
                $info.UseVolumes = ([string]$labels['impact.use_volumes'] -eq 'true')
            } else {
                $info.UseVolumes = [bool]($info.VolumeOutput -or $info.VolumeSynthpop)
            }
            if ($labels['impact.output_dir'])   { $info.OutputDir   = [string]$labels['impact.output_dir'] }
            if ($labels['impact.synthpop_dir']) { $info.SynthpopDir = [string]$labels['impact.synthpop_dir'] }
            if (-not $info.VolumeOutput -and $labels['impact.volume_output'])     { $info.VolumeOutput   = [string]$labels['impact.volume_output'] }
            if (-not $info.VolumeSynthpop -and $labels['impact.volume_synthpop']) { $info.VolumeSynthpop = [string]$labels['impact.volume_synthpop'] }
            if ($labels['impact.repo_path'])    { $info.RepoPath    = [string]$labels['impact.repo_path'] }
        }
        Write-Log "Recovered runtime info -> PasswordPresent=$([bool]$info.Password) Port=$($info.Port) UseVolumes=$($info.UseVolumes) OutputDir=$($info.OutputDir) SynthpopDir=$($info.SynthpopDir) Volumes=$($info.VolumeOutput),$($info.VolumeSynthpop) RepoPath=$($info.RepoPath)" 'Debug'
    } catch {
        Write-Log "Failed to inspect container runtime info: $($_.Exception.Message)" 'Debug'
    }
    return $info
}

# ══════════════════════════════════════════════════════════════════════════════
#  Port helpers
# ══════════════════════════════════════════════════════════════════════════════
# (Get-NextAvailablePort used to be defined twice in this file; the second copy
# silently replaced the first. Only this one copy is kept.)
function Get-NextAvailablePort {
    param(
        [string[]]$UsedPorts = @(),
        [int]$RangeStart = 8787,
        [int]$RangeEnd   = 8799
    )
    for ($p = $RangeStart; $p -le $RangeEnd; $p++) {
        if ($UsedPorts -notcontains [string]$p) {
            return [string]$p
        }
    }
    # Every port in the range is taken. Still return the first port (callers expect a
    # value for the Port box; the start-time conflict check then reports the clash),
    # but say clearly in the console/log WHY no free port was suggested.
    Write-Log "All ports $RangeStart-$RangeEnd are already in use. Stop another container first, then try again." 'Warn'
    return [string]$RangeStart
}

function Test-PortValue {
    <#
    .SYNOPSIS Validates a port string for the IMPACT port range.
    .OUTPUTS  Hashtable @{ Valid = [bool]; ErrorMessage = [string] }
    #>
    param(
        [string]$Port,
        [int]$RangeStart = 8787,
        [int]$RangeEnd   = 8799
    )
    if ([string]::IsNullOrWhiteSpace($Port)) {
        return @{ Valid = $false; ErrorMessage = 'Port cannot be empty.' }
    }
    # [0-9] instead of \d: in .NET, \d also matches non-ASCII digits such as full-width
    # digits (U+FF10 to U+FF19, typed with an IME or pasted), which then made the [int] conversion below
    # throw inside the Port box's TextChanged handler (B6a-R4).
    if ($Port -notmatch '^[0-9]+$') {
        return @{ Valid = $false; ErrorMessage = 'Port must be a number.' }
    }
    # More than 5 digits can never be a valid port. Checking this BEFORE the [int]
    # conversion matters: a very long number would overflow [int] and throw an
    # exception inside the Port box's TextChanged handler.
    if ($Port.Length -gt 5) {
        return @{ Valid = $false; ErrorMessage = "Port must be between $RangeStart and $RangeEnd." }
    }
    # A leading zero ('08787') would be read as 8787 here, but the "port already in
    # use" checks compare the TEXT, so '08787' would slip past them.
    if ($Port.Length -gt 1 -and $Port.StartsWith('0')) {
        return @{ Valid = $false; ErrorMessage = 'Port must not start with 0.' }
    }
    # TryParse never throws; if the text somehow is not a valid number it is simply
    # reported as out of range instead of crashing the caller.
    $portInt = 0
    if (-not [int]::TryParse($Port, [ref]$portInt)) {
        return @{ Valid = $false; ErrorMessage = "Port must be between $RangeStart and $RangeEnd." }
    }
    if ($portInt -lt $RangeStart -or $portInt -gt $RangeEnd) {
        return @{ Valid = $false; ErrorMessage = "Port must be between $RangeStart and $RangeEnd." }
    }
    return @{ Valid = $true; ErrorMessage = '' }
}

function Get-UsedPorts {
    <#
    .SYNOPSIS Scans docker ps for ports mapped to 8787/tcp.
              Lightweight alternative to full Get-ContainerStatus.
    .PARAMETER ContextArgs Docker context arguments (from Get-DockerContextArgs).
    .OUTPUTS   String array of port numbers currently in use.
    #>
    param(
        [string[]]$ContextArgs = @()
    )
    $portUsers = @()
    try {
        $psCmd = $ContextArgs + @('ps', '--format', '{{.Ports}}')
        $all = & docker @psCmd 2>$null
        if ($LASTEXITCODE -eq 0 -and $all) {
            foreach ($line in ($all -split "`n")) {
                # Accept any host address in front of the port: 0.0.0.0 and [::] (all
                # interfaces, used on the workstation) and 127.0.0.1 (LOCAL containers
                # are now published on this machine only, F13). Matches() also finds a
                # second mapping on the same line.
                foreach ($m in [regex]::Matches($line, ':(\d{4,5})->8787/tcp')) {
                    $port = $m.Groups[1].Value
                    if ($portUsers -notcontains $port) { $portUsers += $port }
                }
            }
        }
    } catch {
        Write-Log "Quick port scan failed: $($_.Exception.Message)" 'Warn'
    }
    return $portUsers
}

# ══════════════════════════════════════════════════════════════════════════════
#  Docker error helpers
# ══════════════════════════════════════════════════════════════════════════════
function Format-DockerError {
    <#
    .SYNOPSIS Translates raw Docker error output into user-friendly messages.
    .PARAMETER RawError The raw stderr/stdout from a failed docker run.
    .OUTPUTS   A user-friendly error string.
    #>
    param([string]$RawError)

    if ([string]::IsNullOrWhiteSpace($RawError)) {
        return 'Docker error: unknown failure (no output captured).'
    }

    $lower = $RawError.ToLower()

    # Port problems. The port number is taken from right after the bind address
    # ("0.0.0.0:8788", "127.0.0.1:8788" or "[::]:8788"). The old pattern took the first
    # 4-5 digit number ANYWHERE in the text, which was usually part of the container ID
    # or the endpoint hash printed before it, or digits in the user name.
    $portPattern = '(?:0\.0\.0\.0|127\.0\.0\.1|\[::\]):(\d{2,5})\b'
    # Docker Desktop on Windows reports a port that Windows has reserved (Hyper-V/WSL)
    # as "forbidden by its access permissions". Without this check it fell into the
    # 'permission' branch below and wrongly blamed Docker permissions.
    if ($lower -match 'forbidden by its access permissions') {
        if ($RawError -match $portPattern) {
            return "Port $($matches[1]) is blocked or reserved by Windows. Choose a different port."
        }
        return 'The selected port is blocked or reserved by Windows. Choose a different port.'
    }
    if ($lower -match 'port is already allocated' -or $lower -match 'address already in use' -or $lower -match 'only one usage of each socket address') {
        if ($RawError -match $portPattern) {
            return "Port $($matches[1]) is already in use. Choose a different port."
        }
        return 'The selected port is already in use. Choose a different port.'
    }

    if ($lower -match 'no such file or directory' -or $lower -match 'mount path' -or $lower -match 'invalid mount config') {
        return "A mount path does not exist or is invalid. Check your repository and YAML paths.`n`nDocker details: $RawError"
    }

    if ($lower -match 'no space left on device') {
        return 'Disk is full. Free up space and try again.'
    }

    if ($lower -match 'denied' -or $lower -match 'permission') {
        return "Permission denied. Check Docker permissions and ensure your user can run Docker.`n`nDocker details: $RawError"
    }

    if ($lower -match 'conflict.*name.*already in use') {
        return "A container with this name already exists. Stop it first or use a different name.`n`nDocker details: $RawError"
    }

    if ($lower -match 'image.*not found' -or $lower -match 'no such image') {
        return "The Docker image was not found. Ensure the image has been built.`n`nDocker details: $RawError"
    }

    return "Docker error: $RawError"
}

# ══════════════════════════════════════════════════════════════════════════════
#  YAML / path helpers
# ══════════════════════════════════════════════════════════════════════════════
function Get-YamlPathValue {
    param(
        [pscustomobject]$State,
        [string]$YamlPath,
        [string]$Key,
        [string]$BaseDir
    )

    Write-Log "Reading YAML key '$Key' from $YamlPath" 'Info'
    $content = $null
    if ($State.ContainerLocation -like 'REMOTE@*') {
        Set-DockerSSHEnvironment -State $State
        $remoteHost = Get-RemoteHostString -State $State
        $keyPath = $State.Paths.SshPrivate
        # When the file does not exist we print a marker word instead of its content. Without it a
        # missing file and a failed SSH connection would both just give empty output, and the log
        # could not say which of the two happened.
        $missingMarker = '__IMPACT_YAML_MISSING__'
        # ConvertTo-PosixShellLiteral quotes the path safely for the workstation's shell.
        # Plain '...' broke the command for a path that contains a quote (possible now that
        # YAML quoting is understood, for example '/mnt/it''s'), and the user then got a
        # misleading "could not reach the workstation" message (B4-R7).
        $yamlPathQ = ConvertTo-PosixShellLiteral -Value $YamlPath
        try {
            $content = & ssh -n -i $keyPath -o StrictHostKeyChecking=accept-new -o IdentitiesOnly=yes -o ConnectTimeout=30 -o BatchMode=yes $remoteHost "if [ -f $yamlPathQ ]; then cat $yamlPathQ; else echo $missingMarker; fi" 2>$null
        } catch { return $null }
        if ("$content" -match $missingMarker) {
            Write-Log "YAML file not found on the workstation: $YamlPath" 'Warn'
            return $null
        }
        if (-not $content) {
            Write-Log "Could not read YAML file over SSH (connection problem or empty file): $YamlPath" 'Warn'
            return $null
        }
    } else {
        # -LiteralPath: a folder name such as 'IMPACTncd_Germany [v2]' contains [ ], which
        # -Path would read as a wildcard pattern, so the existing file was "not found" (B2-R3).
        if (-not (Test-Path -LiteralPath $YamlPath)) { return $null }
        $content = Get-Content -LiteralPath $YamlPath -Raw
    }

    # Check for "no content" BEFORE reading .Length. Under StrictMode, reading .Length of $null
    # throws ("The property 'Length' cannot be found"), so an empty file used to crash the Start
    # button with a raw error instead of returning $null.
    if (-not $content) { Write-Log 'YAML content empty; aborting parse.' 'Debug'; return $null }
    Write-Log ("Fetched YAML content length: {0}" -f ($content.Length)) 'Debug'
    $line = ($content -split "`n") | Where-Object { $_ -match "^$Key\s*:" } | Select-Object -First 1
    if (-not $line) { Write-Log "YAML key '$Key' not found." 'Debug'; return $null }
    $value = ($line -split ":\s*",2)[1].Trim()
    # YAML allows a value to be written in quotes ("..." or '...'), and R reads it without them.
    # We must strip the quotes too: otherwise a quoted absolute path such as "/mnt/data/outputs"
    # is not recognised as absolute and gets glued onto the repository path. Anything after the
    # closing quote (for example a comment) is ignored.
    if ($value -match '^"((?:[^"\\]|\\.)*)"') {
        # Double quotes: backslash escapes are allowed, so \\ means \ and \" means "
        $value = $Matches[1] -replace '\\(["\\])', '$1'
    } elseif ($value -match "^'((?:[^']|'')*)'") {
        # Single quotes: the only escape is '' for a literal '
        $value = $Matches[1] -replace "''", "'"
    } else {
        # Unquoted value: as before, everything after '#' is a comment
        $value = $value.Split('#')[0].Trim()
        # In YAML an unquoted ~ or null means "no value"
        if ($value -eq '~' -or $value -eq 'null') { $value = '' }
    }
    # An empty value means the setting is not filled in. Without this check an empty value
    # would silently resolve to the repository folder itself.
    if (-not $value) { Write-Log "YAML key '$Key' has no value." 'Warn'; return $null }
    # '~/...' means "the user's home folder". Docker and our SSH folder checks do not expand '~'
    # (they would look for a folder literally named '~' inside the repository), so on the
    # workstation we replace it with the SSH user's home, /home/<RemoteUser>. The same home
    # folder layout is assumed elsewhere in this tool. Local mode is left unchanged on purpose:
    # Test-AndCreateDirectory rejects such Linux-style paths there with a clear message.
    if ($State.ContainerLocation -like 'REMOTE@*' -and $State.RemoteUser -and $value -match '^~/') {
        $value = (Get-RemoteAccountPaths -RemoteUser $State.RemoteUser -HomeFolder $State.Metadata['RemoteHome']).Home + $value.Substring(1)
    }
    Write-Log "Raw YAML value for '$Key': $value" 'Debug'

    if ([System.IO.Path]::IsPathRooted($value) -or $value.StartsWith('/')) {
        return ($value -replace '\\','/')
    }
    $joined = "$BaseDir/$($value -replace '\\','/')"
    $resolved = ($joined -replace '(?<!:)/{2,}','/')
    Write-Log "Resolved YAML key '$Key' to $resolved" 'Info'
    return $resolved
}

function Test-AndCreateDirectory {
    param(
        [pscustomobject]$State,
        [string]$Path,
        [string]$PathKey,
        # Optional: create the folder if it is missing. Without this switch nothing is ever
        # created. The GUI only passes it after the user said Yes in a dialog that shows the
        # path, so a mistyped path never silently gets a new empty folder.
        [switch]$Create,
        # Optional: when the function returns $false, this receives a short code saying why, so
        # the caller can show a precise message instead of one generic error:
        #   'EmptyPath'            no path was given (for example the YAML key is missing)
        #   'Missing'              the folder does not exist (or is a file, not a folder)
        #   'PosixPathInLocalMode' a Linux-style path (/... or ~...) was used for a local run
        #   'NetworkPathInLocalMode' a network folder (\\server\share or a mapped network
        #                          drive) was used for a local run; Docker Desktop cannot mount it
        #   'Unreachable'          the workstation could not be reached over SSH to check it
        #   'CreateFailed'         -Create was given but the folder could not be created
        # Usage: $why = $null; Test-AndCreateDirectory ... -Reason ([ref]$why)
        [ref]$Reason
    )
    # Stores the reason code, but only if the caller asked for it (an unused [ref] is $null).
    function Set-Reason([string]$Code) { if ($null -ne $Reason) { $Reason.Value = $Code } }

    if (-not $Path) { Set-Reason 'EmptyPath'; return $false }

    Write-Log "Ensuring directory for ${PathKey}: $Path" 'Info'

    if ($State.ContainerLocation -like 'REMOTE@*') {
        $remoteHost = Get-RemoteHostString -State $State
        $keyPath = $State.Paths.SshPrivate
        # Quote the path safely for the workstation's shell (a ' inside it broke the
        # command before, which then looked like "workstation unreachable", B4-R7).
        $pathQ = ConvertTo-PosixShellLiteral -Value $Path
        try {
            $check = & ssh -n -i $keyPath -o StrictHostKeyChecking=accept-new -o IdentitiesOnly=yes -o ConnectTimeout=15 -o BatchMode=yes $remoteHost "test -d $pathQ && echo EXISTS || echo MISSING" 2>$null
            if ("$check" -match 'EXISTS') {
                Write-Log "Remote path verified for ${PathKey}: $Path" 'Debug'
                return $true
            }
            if ("$check" -notmatch 'MISSING') {
                # Neither word came back, so the SSH command itself failed (network, VPN, key,
                # workstation switched off). That is not the same as "folder missing".
                Write-Log "Could not check remote path for ${PathKey} (SSH failed): $Path" 'Error'
                Set-Reason 'Unreachable'
                return $false
            }
            if (-not $Create) {
                Write-Log "Remote path missing (no auto-create): $Path" 'Error'
                Set-Reason 'Missing'
                return $false
            }
            # mkdir runs as the SSH user, so the new folder belongs to the same user whose
            # uid/gid the container later uses for its bind mounts.
            $made = & ssh -n -i $keyPath -o StrictHostKeyChecking=accept-new -o IdentitiesOnly=yes -o ConnectTimeout=15 -o BatchMode=yes $remoteHost "mkdir -p $pathQ && echo CREATED" 2>$null
            if ("$made" -match 'CREATED') {
                Write-Log "Created remote directory for ${PathKey}: $Path" 'Info'
                return $true
            }
            Write-Log "Could not create remote directory for ${PathKey}: $Path" 'Error'
            Set-Reason 'CreateFailed'
            return $false
        } catch {
            Write-Log "Failed to validate remote directory ${Path}: $($_.Exception.Message)" 'Debug'
            Set-Reason 'Unreachable'
            return $false
        }
    }

    # F36 / B4-R6: Docker Desktop cannot bind-mount network folders. A UNC path
    # (\\server\share\out, which Get-YamlPathValue has already turned into //server/share/out)
    # or a mapped network drive (for example H:\IMPACT\outputs) used to fail only at
    # 'docker run', after a possibly long image build, with a raw mount error. This check
    # comes BEFORE the Linux-path check below, because '//server/...' also starts with '/'
    # and the user would otherwise get the wrong advice ("use a Windows path").
    if ($State.ContainerLocation -eq 'LOCAL') {
        $isNetworkPath = $Path -match '^(?:\\\\|//)[^\\/]'
        if (-not $isNetworkPath -and $IsWindows -and $Path -match '^([A-Za-z]):') {
            # Asking Windows for the drive type never blocks the start: if it fails, we
            # simply treat the drive as local (Docker will then report any real problem).
            try { $isNetworkPath = ([System.IO.DriveInfo]::new($Matches[1]).DriveType -eq [System.IO.DriveType]::Network) } catch { $isNetworkPath = $false }
        }
        if ($isNetworkPath) {
            Write-Log "Network folder not supported in local mode for ${PathKey}: $Path" 'Error'
            Set-Reason 'NetworkPathInLocalMode'
            return $false
        }
    }

    if ($IsWindows -and $State.ContainerLocation -eq 'LOCAL' -and $Path -match '^(?:/|~)') {
        Write-Log "POSIX-style path not allowed in local mode for ${PathKey}: $Path" 'Error'
        Set-Reason 'PosixPathInLocalMode'
        return $false
    }

    if ($State.ContainerLocation -eq 'LOCAL') {
        if ($Create -and -not (Test-Path -LiteralPath $Path)) {
            # Only reached when the caller explicitly asked to create the folder (see -Create).
            # -Force also creates missing parent folders.
            try {
                New-Item -ItemType Directory -Path $Path -Force -ErrorAction Stop | Out-Null
                Write-Log "Created local directory for ${PathKey}: $Path" 'Info'
            } catch {
                Write-Log "Could not create local directory ${Path}: $($_.Exception.Message)" 'Error'
                Set-Reason 'CreateFailed'
                return $false
            }
        }
        try {
            $resolved = Resolve-Path -LiteralPath $Path -ErrorAction Stop
            $native = $resolved.Path
        } catch {
            Write-Log "Local path missing or not a directory (no auto-create): $Path" 'Error'
            Set-Reason 'Missing'
            return $false
        }
    } else {
        $native = $Path
    }

    # -LiteralPath: brackets in a folder name ('IMPACTncd_Germany [v2]') are not wildcards (B2-R3).
    if (-not (Test-Path -LiteralPath $native -PathType Container)) {
        Write-Log "Local path missing or not a directory (no auto-create): $native" 'Error'
        Set-Reason 'Missing'
        return $false
    }
    Write-Log "Local directory exists for ${PathKey}: $native" 'Debug'
    return $true
}

# ══════════════════════════════════════════════════════════════════════════════
#  Git helpers
# ══════════════════════════════════════════════════════════════════════════════
function ConvertTo-PosixShellLiteral {
    <#
    .SYNOPSIS Wraps a value in single quotes so a Linux shell (bash/sh) reads it
              as plain text.
    .DESCRIPTION
        Commands that we send over ssh are run by the workstation's shell, and
        GIT_SSH_COMMAND is run by git through 'sh'. Inside single quotes the
        shell does not expand anything ($VAR, `backticks`, $(...), \ are all
        literal). The only character that needs special care is the single
        quote itself: we write it as '\'' (close the quote, add an escaped
        quote, open the quote again). Example: O'Brien -> 'O'\''Brien'
    #>
    param([AllowEmptyString()][string]$Value)
    return "'" + ($Value -replace "'", "'\''") + "'"
}

function ConvertTo-GitOutputText {
    <#
    .SYNOPSIS Turns what a native command printed (captured with 2>&1) into one
              trimmed text block with LF line breaks.
    .DESCRIPTION
        With 2>&1, each stderr line arrives as an ErrorRecord. For an EMPTY
        stderr line, "$record" gives the text "System.Management.Automation.
        RemoteException", which ended up in the error messages we show. The
        record's Exception.Message holds the real line (empty in that case).
    #>
    param([object[]]$Output)
    $lines = foreach ($item in @($Output)) {
        if ($item -is [System.Management.Automation.ErrorRecord]) { $item.Exception.Message } else { "$item" }
    }
    return ((@($lines) -join "`n").Trim())
}

function Get-GitPushFailureHint {
    <#
    .SYNOPSIS Turns the text printed by a failed 'git push' into one plain
              sentence that tells a non-expert what went wrong and what to do.
    .DESCRIPTION
        Pure text logic (no git, no ssh) so it can be unit tested. The order of
        the checks matters: the most specific causes are tested first.
    #>
    param(
        [AllowEmptyString()][string]$Output,
        [string]$KeyName = 'your IMPACT SSH key'
    )
    $o = [string]$Output
    if ($o -match 'Permission denied \(publickey') {
        return "GitHub did not accept $KeyName. Check that this key is listed at https://github.com/settings/keys (the IMPACT tool normally adds it when you log in)."
    }
    if ($o -match 'Host key verification failed|REMOTE HOST IDENTIFICATION HAS CHANGED') {
        return 'The identity of github.com could not be confirmed (SSH host key problem). Please ask the maintainer for help.'
    }
    if ($o -match 'Could not resolve hostname|Connection timed out|Operation timed out|Network is unreachable|Connection refused|ssh: connect to host') {
        return 'GitHub could not be reached. Check the network or VPN connection and try again.'
    }
    if ($o -match 'Permission to \S+ denied|Repository not found|ERROR: Permission|returned error: 403') {
        return 'Your GitHub account does not have write access to this repository. Ask the repository owner to add you as a collaborator.'
    }
    if ($o -match 'remote rejected|protected branch|hook declined') {
        return 'GitHub refused the push for this branch (for example, the branch is protected). Push to another branch and open a pull request instead.'
    }
    if ($o -match 'non-fast-forward|fetch first|\[rejected\]|Updates were rejected') {
        return 'Someone else pushed to this branch first. Start the container again, click Pull in the RStudio Git pane to merge their work, then click Push.'
    }
    if ($o -match 'could not read Username|terminal prompts disabled|Authentication failed') {
        return 'GitHub asked for a user name and password (HTTPS remote), which this tool cannot type in. Push from RStudio instead.'
    }
    if ($o -match 'not on a branch|detached HEAD') {
        # Advise CREATING a branch, not switching to one: switching away from a detached
        # HEAD leaves its commits behind (only reachable through the reflog), so for a
        # non-expert they would be lost. A new branch keeps them.
        return "You are not on a branch (detached HEAD), so there is nothing to push. Put your work on a new branch first: in the RStudio Git pane click 'New Branch' (or run 'git switch -c <new-branch-name>' in the RStudio Terminal), then push."
    }
    return 'Git reported an error. The details are shown below.'
}

function Get-GitRepositoryState {
    # Returns an object describing the repository:
    #   HasChanges / StatusText / Branch / Remote  (as before)
    #   Ahead               number of commits on this branch that are not on its
    #                       upstream (GitHub) branch yet; 0 when unknown. For a
    #                       branch that was never pushed (no upstream) it counts the
    #                       commits that are on no GitHub branch at all.
    #   HasUpstream         $false when the branch was never pushed (no upstream)
    #   Detached            $true when no branch is checked out ("detached HEAD")
    #   Conflicts           files git still marks as conflicted (UU, AA, ...)
    #   OperationInProgress '' or 'merge' / 'rebase' / 'cherry-pick' / 'revert'
    # Returns $null when the status could not be read at all.
    param(
        [pscustomobject]$State,
        [string]$RepoPath,
        [bool]$IsRemote,
        # Optional: when the function returns $null, this receives a short code saying
        # why, so the caller can tell the user what really happened:
        #   'GitMissing'   git is not installed on this computer (LOCAL mode only)
        #   'Unreachable'  the workstation could not be reached over SSH
        #   'ReadFailed'   git ran but could not read the status (not a repository,
        #                  "dubious ownership", folder missing, ...)
        # Usage: $why = $null; Get-GitRepositoryState ... -Reason ([ref]$why)
        [ref]$Reason
    )
    # Stores the reason code, but only if the caller asked for it (an unused [ref] is $null).
    $setReason = { param([string]$Code) if ($null -ne $Reason) { $Reason.Value = $Code } }
    if (-not $RepoPath) { return $null }
    Write-Log "Checking git status for repo at $RepoPath (remote=$IsRemote)" 'Info'

    # LOCAL mode needs git on THIS computer. Colleagues who only use GitHub Desktop
    # often have no git.exe on PATH. Before, the missing command was caught further
    # down and logged only at Debug level, so the commit dialog silently never
    # appeared and nobody knew why. Now it is a visible warning with what to do.
    # (REMOTE mode runs git on the workstation, so this PC does not need it.)
    if (-not $IsRemote -and -not (Get-Command git -ErrorAction SilentlyContinue)) {
        Write-Log "git was not found on this computer (it is not on PATH), so the changes in $RepoPath cannot be checked or committed when the container stops. Commit them in the RStudio Git pane or with GitHub Desktop, or install Git for Windows." 'Warn'
        & $setReason 'GitMissing'
        return $null
    }

    # Defaults, so every variable exists below even if a branch does not set it (StrictMode).
    $statusLines = @()
    $branch = ''
    $symRef = ''
    $remote = ''
    $aheadText = ''
    $localAheadText = ''
    $opNames = @()
    try {
        if ($IsRemote) {
            $remoteHost = Get-RemoteHostString -State $State
            $keyPath = $State.Paths.SshPrivate
            # Each piece of output is preceded by its own marker line (__IMPACT_STATUS__ ...).
            # The old code guessed "first line that is not a known status code = branch,
            # next line = remote URL". That broke for status codes it did not list, for
            # example 'M ' (file staged in RStudio), ' D' (file deleted) or 'UU' (merge
            # conflict): those files were taken as the branch name and HasChanges could
            # wrongly be $false, so the commit dialog never appeared.
            # Other details:
            #  - The path is single-quoted with ConvertTo-PosixShellLiteral, so an
            #    apostrophe in a folder name cannot break the command.
            #  - 'cd ... || exit 1' stops if the folder is missing (no markers are printed,
            #    and we report that instead of pretending there are no changes).
            #  - __IMPACT_GITFAIL__ is printed when 'git status' itself fails (not a repo,
            #    "dubious ownership", ...).
            #  - AHEAD: how many local commits are not on GitHub yet. This prints nothing
            #    when the branch has no upstream (it was never pushed).
            #  - OP: lists the files git creates while a merge / rebase / cherry-pick /
            #    revert is unfinished, so we can refuse to commit in that state.
            #  - core.quotePath=false: git prints file names with umlauts as they are,
            #    instead of as octal codes (a u-umlaut became "\303\274"), so the
            #    commit dialog shows names the colleague can recognise.
            #  - SYMREF: the branch name from 'git symbolic-ref'. It prints nothing when
            #    no branch is checked out (detached HEAD), see $detached below.
            #  - LOCALAHEAD: only for a branch WITHOUT upstream (never pushed): how many
            #    of its commits are on no GitHub branch at all, so they can be offered
            #    for pushing too.
            $repoQ = ConvertTo-PosixShellLiteral -Value $RepoPath
            $cmd = "cd $repoQ || exit 1; " +
                   "echo __IMPACT_STATUS__; git -c core.quotePath=false status --porcelain=v1 || echo __IMPACT_GITFAIL__; " +
                   "echo __IMPACT_BRANCH__; git rev-parse --abbrev-ref HEAD 2>/dev/null; " +
                   "echo __IMPACT_SYMREF__; git symbolic-ref -q --short HEAD 2>/dev/null; " +
                   "echo __IMPACT_REMOTE__; git remote get-url origin 2>/dev/null; " +
                   "echo __IMPACT_AHEAD__; git rev-list --count '@{u}..HEAD' 2>/dev/null; " +
                   "echo __IMPACT_LOCALAHEAD__; git rev-parse -q --verify '@{u}' >/dev/null 2>&1 || git rev-list --count HEAD --not --remotes 2>/dev/null; " +
                   "echo __IMPACT_OP__; gd=`$(git rev-parse --git-dir 2>/dev/null) && for p in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply; do test -e `"`$gd/`$p`" && echo `$p; done; true"
            # Reset first: a mocked or failed call must not leave an old exit code behind.
            $global:LASTEXITCODE = 0
            $out = & ssh -n -i $keyPath -o StrictHostKeyChecking=accept-new -o IdentitiesOnly=yes -o ConnectTimeout=20 -o BatchMode=yes $remoteHost $cmd 2>$null
            $sshExit = $LASTEXITCODE
            $section = ''
            $gitFailed = $false
            $parts = @{ STATUS = @(); BRANCH = @(); SYMREF = @(); REMOTE = @(); AHEAD = @(); LOCALAHEAD = @(); OP = @() }
            foreach ($raw in @($out | ForEach-Object { "$_" -split "`n" })) {
                $line = $raw.TrimEnd("`r")
                if ($line -eq '__IMPACT_GITFAIL__') { $gitFailed = $true; continue }
                if ($line -match '^__IMPACT_(STATUS|BRANCH|SYMREF|REMOTE|AHEAD|LOCALAHEAD|OP)__$') { $section = $matches[1]; continue }
                if (-not $section -or -not $line.Trim()) { continue }
                $parts[$section] += $line
            }
            if (-not $section -or $gitFailed) {
                # No marker at all means ssh or 'cd' failed; GITFAIL means git status failed.
                # ssh itself exits with 255 when it cannot connect or log in; any other
                # code means the workstation answered but the folder or git failed.
                Write-Log "Could not read the git status of $RepoPath on the workstation (ssh exit=$sshExit). Skipping the commit check." 'Warn'
                & $setReason $(if (-not $section -and $sshExit -eq 255) { 'Unreachable' } else { 'ReadFailed' })
                return $null
            }
            # "$(...)" (not [string]) so an empty section gives '' instead of $null.
            $statusLines = @($parts.STATUS)
            $branch = "$(@($parts.BRANCH) | Select-Object -First 1)"
            $symRef = "$(@($parts.SYMREF) | Select-Object -First 1)"
            $remote = "$(@($parts.REMOTE) | Select-Object -First 1)"
            $aheadText = "$(@($parts.AHEAD) | Select-Object -First 1)"
            $localAheadText = "$(@($parts.LOCALAHEAD) | Select-Object -First 1)"
            $opNames = @($parts.OP)
        } else {
            # -LiteralPath: a folder name with [brackets] is not treated as a wildcard.
            # try/finally: we always return to the previous folder, even on an error.
            Push-Location -LiteralPath $RepoPath
            try {
                $global:LASTEXITCODE = 0
                # core.quotePath=false: show umlauts in file names as they are (see the
                # remote command above).
                $statusLines = @(git -c core.quotePath=false status --porcelain=v1 2>$null)
                if ($LASTEXITCODE -ne 0) {
                    # Not a repository, "dubious ownership", ...: say so instead of
                    # silently reporting "no changes".
                    Write-Log "Could not read the git status of $RepoPath (git exit=$LASTEXITCODE). Skipping the commit check." 'Warn'
                    & $setReason 'ReadFailed'
                    return $null
                }
                # "$(...)" (not [string]) so a command with no output gives '' instead of $null.
                $branch = "$(git rev-parse --abbrev-ref HEAD 2>$null)"
                # 'HEAD' is printed both when no branch is checked out (detached HEAD) and
                # in a brand-new repository without commits; only then do we ask
                # symbolic-ref, which tells the two apart (see $detached below).
                if ($branch.Trim() -eq 'HEAD') { $symRef = "$(git symbolic-ref -q --short HEAD 2>$null)" }
                $remote = "$(git remote get-url origin 2>$null)"
                # '@{u}' must be quoted: unquoted, PowerShell would read @{ as a hashtable.
                # Prints nothing (and fails) when the branch has no upstream.
                $aheadText = "$(git rev-list --count '@{u}..HEAD' 2>$null)"
                # A branch that was never pushed has no upstream, so the count above is
                # empty although its commits are not on GitHub. Count the commits that
                # are on no GitHub branch at all instead (only when there is a branch
                # and an origin to push to).
                if (-not $aheadText.Trim() -and $branch.Trim() -and $branch.Trim() -ne 'HEAD' -and $remote.Trim()) {
                    $localAheadText = "$(git rev-list --count HEAD --not --remotes 2>$null)"
                }
                # Look for the files git leaves behind while an operation is unfinished.
                $gitDir = "$(git rev-parse --git-dir 2>$null)"
                if ($gitDir) {
                    foreach ($p in 'MERGE_HEAD', 'CHERRY_PICK_HEAD', 'REVERT_HEAD', 'rebase-merge', 'rebase-apply') {
                        if (Test-Path -LiteralPath (Join-Path $gitDir $p)) { $opNames += $p }
                    }
                }
            } finally {
                Pop-Location
            }
        }

        # Every non-empty porcelain line is a change (same rule for local and remote).
        $statusLines = @($statusLines | ForEach-Object { "$_".TrimEnd("`r") } | Where-Object { $_.Trim() })
        # Porcelain codes for files that still have merge conflicts (see 'git help status').
        $conflicts = @($statusLines | Where-Object { $_ -match '^(DD|AU|UD|UA|DU|AA|UU) ' } | ForEach-Object { $_.Substring(3) })
        # Detached HEAD: rev-parse says 'HEAD' AND symbolic-ref names no branch. In a
        # brand-new repository (no commits yet) symbolic-ref does name the branch, so we
        # use that name instead of 'HEAD'.
        $branch = $branch.Trim()
        $symRef = $symRef.Trim()
        $detached = $false
        if ($branch -eq 'HEAD') {
            if ($symRef) { $branch = $symRef } else { $detached = $true }
        }
        $ahead = 0
        $hasUpstream = [int]::TryParse($aheadText.Trim(), [ref]$ahead)
        if (-not $hasUpstream -and -not $detached -and $branch -and $remote.Trim()) {
            # Never-pushed branch: use the count of commits that are on no GitHub branch.
            $localAhead = 0
            if ([int]::TryParse($localAheadText.Trim(), [ref]$localAhead)) { $ahead = $localAhead }
        }
        $operation = ''
        if ($opNames -contains 'rebase-merge' -or $opNames -contains 'rebase-apply') { $operation = 'rebase' }
        elseif ($opNames -contains 'MERGE_HEAD') { $operation = 'merge' }
        elseif ($opNames -contains 'CHERRY_PICK_HEAD') { $operation = 'cherry-pick' }
        elseif ($opNames -contains 'REVERT_HEAD') { $operation = 'revert' }

        Write-Log "Git status (remote=$IsRemote) lines: $([string]::Join(';', $statusLines)) branch=$branch detached=$detached remote=$remote ahead=$ahead upstream=$hasUpstream op=$operation" 'Debug'
        return [pscustomobject]@{
            HasChanges          = ($statusLines.Count -gt 0)
            StatusText          = ($statusLines -join "`n")
            Branch              = $branch
            Remote              = $remote.Trim()
            Ahead               = $ahead
            HasUpstream         = $hasUpstream
            Detached            = $detached
            Conflicts           = $conflicts
            OperationInProgress = $operation
        }
    } catch {
        # Warn (not Debug): Debug lines are easy to miss, and this means the colleague's
        # changes were NOT checked or committed.
        Write-Log "Git status retrieval failed: $($_.Exception.Message)" 'Warn'
        & $setReason 'ReadFailed'
        return $null
    }
}

function ConvertFrom-GitQuotedPath {
    <#
    .SYNOPSIS
        A path as 'git status --porcelain' prints it, back as plain text.
    .DESCRIPTION
        git puts a path in double quotes when it contains a space, a quote, a backslash or
        a control character, and writes such characters as C escapes (\" \\ \t \n and
        three octal digits for other bytes). The octal bytes are read as UTF-8. A path
        without quotes is returned as it is.
    #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    if ($Text.Length -lt 2 -or $Text[0] -ne '"' -or $Text[$Text.Length - 1] -ne '"') { return $Text }
    $inner = $Text.Substring(1, $Text.Length - 2)
    $bytes = New-Object System.Collections.Generic.List[byte]
    $simple = @{ 'a' = 7; 'b' = 8; 't' = 9; 'n' = 10; 'v' = 11; 'f' = 12; 'r' = 13; '"' = 34; '\' = 92 }
    $i = 0
    while ($i -lt $inner.Length) {
        $c = $inner[$i]
        if ($c -eq '\' -and $i + 1 -lt $inner.Length) {
            $next = [string]$inner[$i + 1]
            # Three octal digits: one byte (indexes i+1 to i+3 must exist).
            if ($i + 3 -le $inner.Length - 1 -and $inner.Substring($i + 1, 3) -match '^[0-7]{3}$') {
                $bytes.Add([Convert]::ToByte($inner.Substring($i + 1, 3), 8)); $i += 4; continue
            }
            if ($simple.ContainsKey($next)) { $bytes.Add([byte]$simple[$next]); $i += 2; continue }
        }
        foreach ($b in [System.Text.Encoding]::UTF8.GetBytes([string]$c)) { $bytes.Add($b) }
        $i++
    }
    return [System.Text.Encoding]::UTF8.GetString($bytes.ToArray())
}

function ConvertFrom-GitStatusLines {
    <#
    .SYNOPSIS
        Reads the lines of 'git status --porcelain=v1' into entries.
    .OUTPUTS
        @(@{ Index; Work; Path; OrigPath; Line; Staged; Untracked }). Index and Work are the
        two status letters; OrigPath is the old name of a renamed or copied file. Staged is
        $true when the index column holds a change (the file was added on purpose, for
        example by impact-update-setup); Untracked for '??'.
    #>
    param([string[]]$Lines = @())
    $entries = @()
    foreach ($line in $Lines) {
        $text = ([string]$line).TrimEnd("`r")
        if ($text.Length -lt 4 -or $text[2] -ne ' ') { continue }
        $index = [string]$text[0]; $work = [string]$text[1]
        $rest = $text.Substring(3)
        $orig = $null
        if ($index -match '[RC]') {
            # 'old -> new': each side may be quoted; a quoted side never contains ' -> '
            # outside its quotes in a way that matters here, because git escapes quotes.
            $m = [regex]::Match($rest, '^(".*?(?<!\\)"|.+?) -> (.+)$')
            if ($m.Success) { $orig = ConvertFrom-GitQuotedPath -Text $m.Groups[1].Value; $rest = $m.Groups[2].Value }
        }
        $entries += @{
            Index = $index; Work = $work; Path = (ConvertFrom-GitQuotedPath -Text $rest); OrigPath = $orig; Line = $text
            Staged = ($index -ne ' ' -and $index -ne '?'); Untracked = ($index -eq '?' -and $work -eq '?')
        }
    }
    return $entries
}

function Get-ImpactPickedCommitCommand {
    <#
    .SYNOPSIS
        The shell command (REMOTE, run on the workstation) that commits only the picked
        files of the Stop dialog.
    .DESCRIPTION
        The paths and the message travel in base64 (only A-Z a-z 0-9 + / =), so no
        character of a file name or message can break the quoting. The paths are a list
        separated by NUL bytes, read by git with --pathspec-from-file and
        --pathspec-file-nul; --literal-pathspecs makes git take each one as a plain name
        (no patterns). 'git add -A' stages the picked files (new, changed or deleted);
        'git commit --only' commits exactly them and leaves every other staged change
        staged. When the picked files hold no change, the marker
        __IMPACT_NOTHING_TO_COMMIT__ is printed instead.
        AddPaths are the names given to 'git add': the picked names that still exist in
        the index or on disk. A staged deletion and the old name of a staged rename exist in
        neither, and 'git add' would stop with "did not match any files"; 'commit --only'
        takes them from the last commit. Without AddPaths every picked name is added.
    #>
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$Message,
        [Parameter(Mandatory)][string[]]$Paths,
        [string]$IdentityPart = '',
        [AllowEmptyCollection()][string[]]$AddPaths = $null
    )
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    if ($null -eq $AddPaths) { $AddPaths = $Paths }
    $pathsB64 = [Convert]::ToBase64String($utf8.GetBytes(($Paths -join "`0") + "`0"))
    # An empty list stays an empty file (no lone NUL), so the add step is skipped for it.
    $addText = if (@($AddPaths).Count -gt 0) { (@($AddPaths) -join "`0") + "`0" } else { '' }
    $addB64 = [Convert]::ToBase64String($utf8.GetBytes($addText))
    $msgB64 = [Convert]::ToBase64String($utf8.GetBytes($Message))
    $repo = ConvertTo-PosixShellLiteral -Value $RepoPath
    return ("cd $repo && p=`$(mktemp) && a=`$(mktemp) && m=`$(mktemp) && trap 'rm -f `"`$p`" `"`$a`" `"`$m`"' EXIT && " +
        "printf '%s' '$pathsB64' | base64 -d > `"`$p`" && printf '%s' '$addB64' | base64 -d > `"`$a`" && printf '%s' '$msgB64' | base64 -d > `"`$m`" && " +
        "{ [ ! -s `"`$a`" ] || git --literal-pathspecs add -A --pathspec-from-file=`"`$a`" --pathspec-file-nul; } && " +
        "if xargs -0 git --literal-pathspecs diff --cached --quiet HEAD -- < `"`$p`" 2>/dev/null; then echo __IMPACT_NOTHING_TO_COMMIT__; " +
        "else git --literal-pathspecs ${IdentityPart}commit --only -F `"`$m`" --pathspec-from-file=`"`$p`" --pathspec-file-nul; fi")
}

function Show-GitCommitDialog {
    <#
    .SYNOPSIS
        The window "Git Changes Detected" at Stop: the files git lists, each with a tick
        box, a commit message and "Push to origin after commit".
    .DESCRIPTION
        Only the ticked files are committed. Files that are already staged (for example the
        docker_setup files of impact-update-setup) start ticked, all others unticked; new
        files that git does not track yet are marked, because they can hold a password or a
        token. Skip is the default button (Enter), and the push box starts unticked.
    .OUTPUTS
        $null for Skip, else @{ Message; Push; Paths = <the picked paths, old names of
        renamed files included> }.
    #>
    param([string]$ChangesText)
    if ($script:NonInteractive) {
        Write-Log 'NonInteractive: skipping git commit dialog.' 'Info'
        return $null
    }
    Write-Log 'Prompting user to commit/push git changes.' 'Info'
    $entries = @(ConvertFrom-GitStatusLines -Lines @(([string]$ChangesText) -split "`r?`n"))
    $form = New-Object System.Windows.Forms.Form -Property @{ Text='Git Changes Detected'; Size=New-Object System.Drawing.Size(640,580); FormBorderStyle='FixedDialog'; MaximizeBox=$false }
    Set-FormCenterOnCurrentScreen -Form $form
    Apply-ThemeToForm -Form $form

    $lbl = New-Object System.Windows.Forms.Label -Property @{ Text="Tick the files to commit. Files marked 'new' are not tracked by git yet: tick them only when they belong on GitHub (never a password, a token or personal data)."; Location=New-Object System.Drawing.Point(14,12); Size=New-Object System.Drawing.Size(600,40) }
    Style-Label -Label $lbl -Style ([System.Drawing.FontStyle]::Bold)
    $form.Controls.Add($lbl)

    # One line per file, with a tick box. The text is git's status line (two letters and
    # the name); 'new' marks a file that git does not track.
    $list = New-Object System.Windows.Forms.CheckedListBox -Property @{ Location=New-Object System.Drawing.Point(14,58); Size=New-Object System.Drawing.Size(600,280); CheckOnClick=$true; HorizontalScrollbar=$true }
    $list.Font = New-Object System.Drawing.Font('Consolas',9,[System.Drawing.FontStyle]::Regular)
    $list.BackColor = $script:ThemePalette.Panel
    $list.ForeColor = $script:ThemePalette.Text
    foreach ($entry in $entries) {
        $text = if ($entry.Untracked) { "$($entry.Line)   (new)" } else { $entry.Line }
        [void]$list.Items.Add($text, [bool]$entry.Staged)
    }
    $form.Controls.Add($list)

    $btnAll = New-Object System.Windows.Forms.Button -Property @{ Text='Tick all'; Location=New-Object System.Drawing.Point(14,344); Size=New-Object System.Drawing.Size(100,28) }
    $btnNone = New-Object System.Windows.Forms.Button -Property @{ Text='Untick all'; Location=New-Object System.Drawing.Point(124,344); Size=New-Object System.Drawing.Size(100,28) }
    Style-Button -Button $btnAll -Variant 'secondary'
    Style-Button -Button $btnNone -Variant 'secondary'
    $btnAll.Add_Click({ for ($k = 0; $k -lt $list.Items.Count; $k++) { $list.SetItemChecked($k, $true) } })
    $btnNone.Add_Click({ for ($k = 0; $k -lt $list.Items.Count; $k++) { $list.SetItemChecked($k, $false) } })
    $form.Controls.Add($btnAll); $form.Controls.Add($btnNone)

    $lblMsg = New-Object System.Windows.Forms.Label -Property @{ Text='Commit message:'; Location=New-Object System.Drawing.Point(14,384); Size=New-Object System.Drawing.Size(200,22) }
    Style-Label -Label $lblMsg
    $form.Controls.Add($lblMsg)

    $txtMsg = New-Object System.Windows.Forms.TextBox -Property @{ Location=New-Object System.Drawing.Point(14,409); Size=New-Object System.Drawing.Size(600,26) }
    Style-TextBox -TextBox $txtMsg
    $form.Controls.Add($txtMsg)

    $chkPush = New-Object System.Windows.Forms.CheckBox -Property @{ Text='Push to origin after commit'; Location=New-Object System.Drawing.Point(14,444); Size=New-Object System.Drawing.Size(280,24); Checked=$false }
    Style-CheckBox -CheckBox $chkPush
    $form.Controls.Add($chkPush)

    $btnOk = New-Object System.Windows.Forms.Button -Property @{ Text='Commit'; Location=New-Object System.Drawing.Point(360,490); Size=New-Object System.Drawing.Size(110,36) }
    $btnCancel = New-Object System.Windows.Forms.Button -Property @{ Text='Skip'; Location=New-Object System.Drawing.Point(504,490); Size=New-Object System.Drawing.Size(110,36); DialogResult=[System.Windows.Forms.DialogResult]::Cancel }
    Style-Button -Button $btnOk -Variant 'primary'
    Style-Button -Button $btnCancel -Variant 'secondary'
    $btnOk.Add_Click({
        if ($list.CheckedIndices.Count -eq 0) { [System.Windows.Forms.MessageBox]::Show('Tick at least one file, or press Skip.','No file ticked','OK','Warning') | Out-Null; return }
        if (-not $txtMsg.Text.Trim()) { [System.Windows.Forms.MessageBox]::Show('Enter a commit message.','Message required','OK','Warning') | Out-Null; return }
        $form.DialogResult=[System.Windows.Forms.DialogResult]::OK; $form.Close()
    })
    # Skip is the default button: Enter never commits by accident.
    $form.AcceptButton=$btnCancel; $form.CancelButton=$btnCancel; $form.Controls.Add($btnOk); $form.Controls.Add($btnCancel)
    $result = $form.ShowDialog()
    if ($result -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
    # Paths: every ticked name, old names of renamed files included (for 'commit --only').
    # AddPaths: the names 'git add' may get; a staged deletion ('D' in the first column) and
    # the old name of a staged rename exist neither in the index nor on disk.
    $paths = @()
    $addPaths = @()
    foreach ($k in $list.CheckedIndices) {
        $entry = $entries[[int]$k]
        $paths += $entry.Path
        if ($entry.OrigPath) { $paths += $entry.OrigPath }
        if ($entry.Index -ne 'D') { $addPaths += $entry.Path }
    }
    return @{ Message=$txtMsg.Text.Trim(); Push=$chkPush.Checked; Paths=$paths; AddPaths=$addPaths }
}

function Invoke-GitPushWithImpactKey {
    <#
    .SYNOPSIS Pushes the current branch to GitHub with ONLY the colleague's IMPACT
              SSH key. Returns [pscustomobject]@{ Success; Output }.
    .DESCRIPTION
        One attempt, one identity. The old remote code tried up to four ways
        (ssh-agent, the IMPACT key, the workstation's own keys, then whatever
        default key the shared account has). That could publish a colleague's
        commit with somebody else's GitHub key, left an ssh-agent process
        running on the workstation after every push, and showed only the error
        of the LAST attempt (often a misleading "Permission denied").
        SSH options used for the connection to GitHub:
          -i <key> + IdentitiesOnly=yes   use the IMPACT key and nothing else
          BatchMode=yes                   never wait for a password or a yes/no
                                          question in a console nobody sees
          StrictHostKeyChecking=accept-new  first contact with github.com is
                                          accepted; a CHANGED key is still refused
          ConnectTimeout=15               do not hang forever on a bad network
        The origin URL is NOT changed. If origin is https://github.com/..., the
        git option url.<ssh>.pushInsteadOf makes only this one push go over SSH,
        so tools that use the HTTPS remote (GitHub Desktop, Git Credential
        Manager) keep working.
    #>
    param(
        [pscustomobject]$State,
        [string]$RepoPath,
        [bool]$IsRemote,
        [bool]$HasUpstream,
        [string]$Branch
    )
    # A branch that was never pushed has no "upstream". Plain 'git push' fails then,
    # so we push it under the same name and remember the link (-u), as RStudio does.
    # Without a branch (detached HEAD) there is nothing sensible to push.
    if (-not $HasUpstream -and (-not $Branch -or $Branch -eq 'HEAD')) {
        return [pscustomobject]@{ Success = $false; Output = 'fatal: You are not on a branch (detached HEAD), so there is nothing to push.' }
    }
    # @(...) keeps it an array even with one element, so the splat below is reliable.
    $pushArgs = @(if ($HasUpstream) { 'push' } else { 'push', '-u', 'origin', 'HEAD' })
    $insteadOf = 'url.git@github.com:.pushInsteadOf=https://github.com/'
    $sshOpts = '-o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15'

    if ($IsRemote) {
        # The user name becomes part of a file name in a shell command below, so we
        # only accept letters, digits, hyphens and underscores. This is the same rule
        # as the username check in the first dialog (Resolve-GitHubUsernameInput).
        # Underscores must be allowed here too: company-managed GitHub accounts
        # (for example 'jdoe_acme') use them, and before this change such a user
        # could log in, but every push from the workstation was refused here.
        # An underscore is not a special character for the shell, so the key path
        # '~/.ssh/id_ed25519_<user>' stays safe.
        $user = [string]$State.UserName
        if ($user -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]*$') {
            return [pscustomobject]@{ Success = $false; Output = "fatal: '$user' is not a valid GitHub user name, so the IMPACT key cannot be found." }
        }
        # The key lives in the shared account's ~/.ssh on the workstation. The ssh
        # command is single-quoted for the workstation's shell; git later runs it
        # through 'sh', which expands the ~.
        $innerSsh = "ssh -i ~/.ssh/id_ed25519_$user $sshOpts"
        $cmd = "cd $(ConvertTo-PosixShellLiteral -Value $RepoPath) && GIT_SSH_COMMAND=$(ConvertTo-PosixShellLiteral -Value $innerSsh) GIT_TERMINAL_PROMPT=0 git -c $(ConvertTo-PosixShellLiteral -Value $insteadOf) $($pushArgs -join ' ')"
        $global:LASTEXITCODE = 0
        $out = & ssh -n -i $State.Paths.SshPrivate -o StrictHostKeyChecking=accept-new -o IdentitiesOnly=yes -o ConnectTimeout=15 -o BatchMode=yes (Get-RemoteHostString -State $State) $cmd 2>&1
        $code = $LASTEXITCODE
    } else {
        # Git for Windows runs GIT_SSH_COMMAND through its own 'sh', so the Windows
        # key path gets forward slashes and POSIX quoting (spaces or an apostrophe
        # in the user folder name would otherwise break it).
        $keyPosix = ([string]$State.Paths.SshPrivate) -replace '\\', '/'
        $oldSsh = $env:GIT_SSH_COMMAND
        $oldPrompt = $env:GIT_TERMINAL_PROMPT
        Push-Location -LiteralPath $RepoPath
        try {
            # Set only for this push and restored in 'finally', so nothing else in
            # this PowerShell session is affected. GIT_TERMINAL_PROMPT=0 stops git
            # from waiting for an HTTPS user name in the console window behind the
            # GUI, where nobody would notice the question (the GUI would freeze).
            $env:GIT_SSH_COMMAND = "ssh -i $(ConvertTo-PosixShellLiteral -Value $keyPosix) $sshOpts"
            $env:GIT_TERMINAL_PROMPT = '0'
            $global:LASTEXITCODE = 0
            $out = & git -c $insteadOf @pushArgs 2>&1
            $code = $LASTEXITCODE
        } finally {
            # Assigning $null removes the variable again if it was not set before.
            $env:GIT_SSH_COMMAND = $oldSsh
            $env:GIT_TERMINAL_PROMPT = $oldPrompt
            Pop-Location
        }
    }
    return [pscustomobject]@{ Success = ($code -eq 0); Output = (ConvertTo-GitOutputText -Output $out) }
}

function Invoke-GitChangeDetection {
    <#
    .SYNOPSIS Runs after a container stops: offers to commit (and push) changes,
              or to push commits that are not on GitHub yet.
    .OUTPUTS  [pscustomobject]@{ Success; Outcome; Message } so the caller can
              show an honest status line. Outcome is one of: NoChanges,
              Unavailable, Blocked, Skipped, Committed, Pushed, CommitFailed,
              PushFailed, Error.
    #>
    param(
        [pscustomobject]$State,
        [string]$RepoPath,
        [bool]$IsRemote
    )
    $newResult = { param([bool]$Ok, [string]$Outcome, [string]$Text) [pscustomobject]@{ Success = $Ok; Outcome = $Outcome; Message = $Text } }
    # Message boxes show only the last lines of git's output so they stay readable.
    $lastLines = { param([string]$Text) ((@($Text -split "`r?`n") | Select-Object -Last 15) -join "`r`n") }
    $where = if ($IsRemote) { 'in the repository on the workstation' } else { 'in the repository on this computer' }

    Write-Log "Detecting git changes at $RepoPath (remote=$IsRemote)" 'Info'
    $stateProblem = $null
    $gitState = Get-GitRepositoryState -State $State -RepoPath $RepoPath -IsRemote $IsRemote -Reason ([ref]$stateProblem)
    if (-not $gitState) {
        # Success is $false here: the colleague's changes were NOT checked, so the Stop
        # button must not report "All done" (it would suggest the work is on GitHub).
        # No message box, because this can repeat on every Stop (for example for
        # colleagues who always commit in RStudio and have no git on this PC); the
        # caller shows the message in the status line instead.
        $unavailableText = switch ($stateProblem) {
            'GitMissing'  { 'Your changes were NOT checked or committed: git is not installed on this computer. Commit them in the RStudio Git pane (or with GitHub Desktop), or install Git for Windows.' }
            'Unreachable' { 'Your changes were NOT checked or committed: the workstation could not be reached. They are still saved there; commit them in the RStudio Git pane next time.' }
            default       { 'Your changes were NOT checked or committed: git could not read the status of the repository (details are in the log). Commit them in the RStudio Git pane next time.' }
        }
        return (& $newResult $false 'Unavailable' $unavailableText)
    }

    # Refuse to commit while git is in the middle of a merge / rebase, or while files
    # still have conflicts. 'git add -A' would mark conflicted files as resolved and
    # the commit would publish files that still contain <<<<<<< markers.
    $conflicts = @($gitState.Conflicts)
    $operation = [string]$gitState.OperationInProgress
    if ($operation -or $conflicts.Count -gt 0) {
        $opName = if ($operation) { $operation } else { 'merge' }
        $why = "Nothing was committed or pushed, because git is in the middle of an unfinished $opName. Your files are unchanged."
        if ($conflicts.Count -gt 0) {
            $why += "`r`n`r`nThese files still have conflicts (sections between <<<<<<< and >>>>>>>):`r`n  " + ((@($conflicts) | Select-Object -First 15) -join "`r`n  ")
        }
        $how = switch ($opName) {
            'merge'  { "Start the container again, fix those sections in RStudio, then click Commit in the RStudio Git pane. To cancel the merge instead, run 'git merge --abort' in the RStudio Terminal." }
            'rebase' { "Start the container again and, in the RStudio Terminal, run 'git rebase --continue' after fixing conflicts, or 'git rebase --abort' to cancel." }
            default  { "Start the container again and, in the RStudio Terminal, run 'git $opName --continue' after fixing conflicts, or 'git $opName --abort' to cancel." }
        }
        $why += "`r`n`r`n$how"
        Write-Log $why 'Warn'
        if (-not $script:NonInteractive) { [System.Windows.Forms.MessageBox]::Show($why, "Git: unfinished $opName", 'OK', 'Warning') | Out-Null }
        return (& $newResult $false 'Blocked' "Not committed: unfinished git $opName.")
    }

    # Refuse to commit when no branch is checked out ("detached HEAD", for example after
    # checking out an older commit or a tag). A commit made there belongs to no branch:
    # the push would be refused anyway, and after switching to a branch the new commit
    # can only be found again through git's reflog, so for a non-expert it is lost.
    # PSObject.Properties: older callers and test doubles may not have this property,
    # and StrictMode throws when reading a missing one.
    $isDetached = [bool]($gitState.PSObject.Properties['Detached'] -and $gitState.Detached)
    if ($isDetached -and $gitState.HasChanges) {
        $why = "Nothing was committed or pushed, because no branch is checked out $where (git calls this a 'detached HEAD'). A commit made now would belong to no branch and would be easy to lose. Your files are unchanged.`r`n`r`nTo keep your changes: start the container again, click 'New Branch' in the RStudio Git pane and give the branch a name (your changes move with you), then commit and push there."
        Write-Log $why 'Warn'
        if (-not $script:NonInteractive) { [System.Windows.Forms.MessageBox]::Show($why, 'Git: not on a branch', 'OK', 'Warning') | Out-Null }
        return (& $newResult $false 'Blocked' 'Not committed: no branch is checked out (detached HEAD).')
    }

    $doCommit = $false
    $pickedPaths = @()   # the files ticked in the Stop dialog (empty: every file)
    $pickedAddPaths = @()   # of those, the names 'git add' may get (see Show-GitCommitDialog)
    $doPush = $false
    $msg = ''
    # Text for a successful push; changed below when only older commits are pushed.
    $pushedText = 'Changes are committed and pushed to GitHub.'
    if (-not $gitState.HasChanges) {
        if ($gitState.Ahead -le 0) { return (& $newResult $true 'NoChanges' 'No uncommitted changes.') }
        # Clean working tree, but commits made earlier (for example with Commit in
        # RStudio, without Push) are not on GitHub yet. Offer to push them.
        $n = $gitState.Ahead
        Write-Log "$n commit(s) on branch '$($gitState.Branch)' are not on GitHub yet." 'Warn'
        if ($script:NonInteractive) { return (& $newResult $true 'Skipped' "$n commit(s) are not on GitHub yet.") }
        $answer = [System.Windows.Forms.MessageBox]::Show("You have $n commit(s) saved $where that are not on GitHub yet.`r`n`r`nPush them to GitHub now?", 'Unpushed commits', 'YesNo', 'Question')
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) {
            Write-Log 'User chose not to push the unpushed commits.' 'Info'
            return (& $newResult $true 'Skipped' "$n commit(s) are still not on GitHub.")
        }
        $doPush = $true
        $pushedText = 'Your commits are pushed to GitHub.'
    } else {
        $dialogResult = Show-GitCommitDialog -ChangesText $gitState.StatusText
        if ($dialogResult) {
            $doCommit = $true
            $msg = [string]$dialogResult.Message
            $doPush = [bool]$dialogResult.Push
            # The files ticked in the dialog. Without a list (an older caller) every file
            # git lists is committed, as before.
            if ($dialogResult.ContainsKey('Paths') -and @($dialogResult.Paths).Count -gt 0) {
                $pickedPaths = @($dialogResult.Paths)
                $pickedAddPaths = if ($dialogResult.ContainsKey('AddPaths')) { @($dialogResult.AddPaths) } else { $pickedPaths }
            }
        } else {
            Write-Log 'User skipped git commit/push.' 'Info'
            # Skipping the new changes should not also hide commits that were made
            # earlier and are still not on GitHub: offer to push those on their own.
            # (Before, Skip returned straight away and they were never mentioned.)
            $n = $gitState.Ahead
            if ($n -le 0) { return (& $newResult $true 'Skipped' 'Changes were not committed.') }
            Write-Log "$n earlier commit(s) on branch '$($gitState.Branch)' are not on GitHub yet." 'Warn'
            if ($script:NonInteractive) { return (& $newResult $true 'Skipped' "Changes were not committed, and $n earlier commit(s) are not on GitHub yet.") }
            $answer = [System.Windows.Forms.MessageBox]::Show("Your new changes were not committed.`r`n`r`nBut you also have $n earlier commit(s) saved $where that are not on GitHub yet.`r`n`r`nPush those earlier commits to GitHub now? (The new, uncommitted changes stay on disk and are not uploaded.)", 'Unpushed commits', 'YesNo', 'Question')
            if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) {
                Write-Log 'User chose not to push the unpushed commits.' 'Info'
                return (& $newResult $true 'Skipped' "Changes were not committed, and $n earlier commit(s) are still not on GitHub.")
            }
            $doPush = $true
            $pushedText = 'Your earlier commits are pushed to GitHub; the new changes were not committed.'
        }
    }

    try {
        if ($doCommit) {
            # Commit as the colleague, with the same name and e-mail that the container
            # uses for commits made in RStudio. Without this, a remote commit used the
            # shared workstation account's identity (or failed with "Author identity
            # unknown"), and a local commit depended on Windows git being configured.
            # 'git -c' applies it to this one command and changes no config file.
            # We check the name before it goes into a command line: only letters,
            # digits, hyphens and underscores. This is the same rule as the username
            # check in the first dialog (Resolve-GitHubUsernameInput), which allows
            # underscores because company-managed GitHub accounts use them. With the
            # older rule (no underscores) such a user's commit silently lost the
            # IMPACT identity. An underscore is not a special character for the shell.
            $gitUser = [string]$State.UserName
            $useIdentity = $gitUser -match '^[A-Za-z0-9][A-Za-z0-9_-]*$'
            if (-not $useIdentity) { Write-Log "'$gitUser' is not a valid GitHub user name; committing with git's own identity settings." 'Warn' }
            $gitEmail = "$gitUser@users.noreply.github.com"
            $nothingToCommit = $false
            if ($IsRemote) {
                $idPart = if ($useIdentity) { "-c user.name=$(ConvertTo-PosixShellLiteral -Value $gitUser) -c user.email=$(ConvertTo-PosixShellLiteral -Value $gitEmail) " } else { '' }
                # The message is sent base64-encoded and decoded on the workstation
                # ('git commit -F -' reads it from the pipe). Base64 only contains
                # A-Z a-z 0-9 + / =, so backticks, $, quotes or a trailing \ in the
                # message can no longer run commands or break the quoting.
                # UTF-8 keeps umlauts intact.
                # 'git diff --cached --quiet' succeeds when nothing is staged; that is
                # how we spot "nothing to commit" without depending on git's (possibly
                # German) wording.
                $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($msg))
                $commitCmd = "cd $(ConvertTo-PosixShellLiteral -Value $RepoPath) && git add -A && if git diff --cached --quiet; then echo __IMPACT_NOTHING_TO_COMMIT__; else printf '%s' '$b64' | base64 -d | git ${idPart}commit -F -; fi"
                # Only the ticked files (Show-GitCommitDialog).
                if ($pickedPaths) { $commitCmd = Get-ImpactPickedCommitCommand -RepoPath $RepoPath -Message $msg -Paths $pickedPaths -AddPaths $pickedAddPaths -IdentityPart $idPart }
                $global:LASTEXITCODE = 0
                $commitOut = & ssh -n -i $State.Paths.SshPrivate -o StrictHostKeyChecking=accept-new -o IdentitiesOnly=yes -o ConnectTimeout=15 -o BatchMode=yes (Get-RemoteHostString -State $State) $commitCmd 2>&1
                $commitCode = $LASTEXITCODE
                $commitText = ConvertTo-GitOutputText -Output $commitOut
                $nothingToCommit = ($commitCode -eq 0 -and $commitText -match '__IMPACT_NOTHING_TO_COMMIT__')
            } else {
                $idArgs = @(if ($useIdentity) { '-c', "user.name=$gitUser", '-c', "user.email=$gitEmail" })
                Push-Location -LiteralPath $RepoPath
                try {
                    # Each step's exit code is checked; before, failures were ignored
                    # and the log said "completed" anyway.
                    $global:LASTEXITCODE = 0
                    # Only the ticked files when the dialog gave a list: each name is
                    # passed as one argument and taken literally (--literal-pathspecs);
                    # '--' is quoted so that PowerShell hands it on in every case and a
                    # name that starts with '-' is never read as an option;
                    # 'commit --only' leaves every other staged change staged.
                    $commitOut = @()
                    if ($pickedPaths) {
                        if ($pickedAddPaths) { $commitOut = @(git --literal-pathspecs add -A '--' @pickedAddPaths 2>&1) }
                    } else {
                        $commitOut = @(git add -A 2>&1)
                    }
                    $commitCode = $LASTEXITCODE
                    if ($commitCode -eq 0) {
                        $global:LASTEXITCODE = 0
                        if ($pickedPaths) { $null = git --literal-pathspecs diff --cached --quiet HEAD '--' @pickedPaths 2>&1 } else { $null = git diff --cached --quiet 2>&1 }
                        if ($LASTEXITCODE -eq 0) {
                            $nothingToCommit = $true
                        } else {
                            $global:LASTEXITCODE = 0
                            $commitOut = if ($pickedPaths) { @(git --literal-pathspecs @idArgs commit --only -m $msg '--' @pickedPaths 2>&1) } else { @(git @idArgs commit -m $msg 2>&1) }
                            $commitCode = $LASTEXITCODE
                        }
                    }
                } finally {
                    Pop-Location
                }
                $commitText = ConvertTo-GitOutputText -Output $commitOut
            }
            Write-Log "Git commit exit=$commitCode output=$commitText" 'Debug'
            if ($commitCode -ne 0) {
                $why = "The commit failed, so nothing was committed or pushed. Your files are unchanged.`r`n`r`nGit said:`r`n$(& $lastLines $commitText)"
                Write-Log "Git commit failed (exit $commitCode): $commitText" 'Error'
                if (-not $script:NonInteractive) { [System.Windows.Forms.MessageBox]::Show($why, 'Git commit failed', 'OK', 'Error') | Out-Null }
                return (& $newResult $false 'CommitFailed' 'Git commit failed; nothing was committed or pushed.')
            }
            if ($nothingToCommit) { Write-Log 'Nothing new to commit after staging.' 'Info' }
            else { Write-Log "Git commit created $where." 'Info' }
        }

        if (-not $doPush) {
            return (& $newResult $true 'Committed' "Changes committed $where, but not pushed to GitHub.")
        }

        if (-not $gitState.HasUpstream) { Write-Log "Branch '$($gitState.Branch)' is not on GitHub yet; pushing it as a new branch." 'Info' }
        Write-Log 'Pushing to GitHub with your IMPACT SSH key...' 'Info'
        $push = Invoke-GitPushWithImpactKey -State $State -RepoPath $RepoPath -IsRemote $IsRemote -HasUpstream ([bool]$gitState.HasUpstream) -Branch ([string]$gitState.Branch)
        Write-Log "Git push success=$($push.Success) output=$($push.Output)" 'Debug'
        if (-not $push.Success) {
            # Say clearly that the commit exists but did NOT reach GitHub, why, and
            # what to do; then show git's own words for the details.
            $hint = Get-GitPushFailureHint -Output $push.Output -KeyName "your IMPACT SSH key (id_ed25519_$($State.UserName))"
            $why = "Your commit is saved $where, but it was NOT uploaded to GitHub.`r`n`r`n$hint`r`n`r`nGit said:`r`n$(& $lastLines $push.Output)"
            Write-Log "Git push failed: $hint Git output: $($push.Output)" 'Error'
            if (-not $script:NonInteractive) { [System.Windows.Forms.MessageBox]::Show($why, 'Git push failed', 'OK', 'Error') | Out-Null }
            return (& $newResult $false 'PushFailed' 'Committed, but the push to GitHub failed.')
        }
        Write-Log 'Git push to GitHub completed.' 'Info'
        return (& $newResult $true 'Pushed' $pushedText)
    } catch {
        Write-Log "Git commit/push error: $($_.Exception.Message)" 'Error'
        if (-not $script:NonInteractive) {
            [System.Windows.Forms.MessageBox]::Show("Git commit/push stopped with an error:`r`n$($_.Exception.Message)", 'Git error', 'OK', 'Error') | Out-Null
        }
        return (& $newResult $false 'Error' "Git commit/push error: $($_.Exception.Message)")
    }
}

# ══════════════════════════════════════════════════════════════════════════════
#  UI / theming helpers
# ══════════════════════════════════════════════════════════════════════════════
function Set-FormCenterOnCurrentScreen {
    param([System.Windows.Forms.Form]$Form)
    try {
        if (-not ('Win32' -as [type])) {
            Add-Type -TypeDefinition @"
        using System;
        using System.Runtime.InteropServices;
        using System.Drawing;
        public struct POINT { public int X; public int Y; }
        public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
        public class Win32 {
            [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT lpPoint);
            [DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(POINT pt, uint dwFlags);
            [DllImport("user32.dll")] public static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);
        }
        [StructLayout(LayoutKind.Sequential)]
        public struct MONITORINFO { public uint cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }
"@
        }
        $cursorPos = New-Object POINT
        [Win32]::GetCursorPos([ref]$cursorPos) | Out-Null
        $monitor = [Win32]::MonitorFromPoint($cursorPos, 2)
        $monitorInfo = New-Object MONITORINFO
        $monitorInfo.cbSize = [System.Runtime.InteropServices.Marshal]::SizeOf($monitorInfo)
        [Win32]::GetMonitorInfo($monitor, [ref]$monitorInfo) | Out-Null
        $screenWidth = $monitorInfo.rcWork.Right - $monitorInfo.rcWork.Left
        $screenHeight = $monitorInfo.rcWork.Bottom - $monitorInfo.rcWork.Top
        $screenLeft = $monitorInfo.rcWork.Left
        $screenTop = $monitorInfo.rcWork.Top
        $centerX = $screenLeft + (($screenWidth - $Form.Width) / 2)
        $centerY = $screenTop + (($screenHeight - $Form.Height) / 2)
        $Form.StartPosition = 'Manual'
        $Form.Location = New-Object System.Drawing.Point([int]$centerX, [int]$centerY)
    } catch {
        Write-Log "Failed to center form on current screen: $($_.Exception.Message)" 'Debug'
        $Form.StartPosition = 'CenterScreen'
    }
}

function Get-ThemePalette {
    Initialize-ThemePalette
    return $script:ThemePalette
}

function Initialize-ThemePalette {
    if ($script:ThemePalette) { return }
    $script:ThemePalette = @{
        Back      = [System.Drawing.Color]::FromArgb(12,15,25)
        Panel     = [System.Drawing.Color]::FromArgb(23,28,44)
        Accent    = [System.Drawing.Color]::FromArgb(31,122,140)
        AccentAlt = [System.Drawing.Color]::FromArgb(240,180,60)
        Text      = [System.Drawing.Color]::FromArgb(229,233,240)
        Muted     = [System.Drawing.Color]::FromArgb(157,165,180)
        Danger    = [System.Drawing.Color]::FromArgb(200,70,70)
        Success   = [System.Drawing.Color]::FromArgb(76,161,115)
        Field     = [System.Drawing.Color]::FromArgb(28,34,52)
    }
}

function Apply-ThemeToForm {
    param([System.Windows.Forms.Form]$Form)
    Initialize-ThemePalette
    $Form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $Form.BackColor = $script:ThemePalette.Back
    $Form.ForeColor = $script:ThemePalette.Text
    $Form.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Regular)
}

function Style-Label {
    param([System.Windows.Forms.Label]$Label,[bool]$Muted=$false,[System.Drawing.FontStyle]$Style=[System.Drawing.FontStyle]::Regular)
    Initialize-ThemePalette
    $Label.ForeColor = if ($Muted) { $script:ThemePalette.Muted } else { $script:ThemePalette.Text }
    if ($Label.Font) {
        $Label.Font = New-Object System.Drawing.Font('Segoe UI', $Label.Font.Size, $Style)
    } else {
        $Label.Font = New-Object System.Drawing.Font('Segoe UI', 10, $Style)
    }
}

function Style-TextBox {
    param([System.Windows.Forms.TextBox]$TextBox)
    Initialize-ThemePalette
    $TextBox.BorderStyle = 'FixedSingle'
    $TextBox.BackColor = $script:ThemePalette.Field
    $TextBox.ForeColor = $script:ThemePalette.Text
    $TextBox.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Regular)
}

function Style-CheckBox {
    param([System.Windows.Forms.CheckBox]$CheckBox)
    Initialize-ThemePalette
    $CheckBox.ForeColor = $script:ThemePalette.Text
    if ($CheckBox.Font) {
        $CheckBox.Font = New-Object System.Drawing.Font('Segoe UI', $CheckBox.Font.Size, [System.Drawing.FontStyle]::Regular)
    }
}

function Style-Button {
    param([System.Windows.Forms.Button]$Button,[ValidateSet('primary','secondary','danger','ghost')]$Variant='primary')
    Initialize-ThemePalette
    $Button.FlatStyle = 'Flat'
    $Button.FlatAppearance.BorderSize = 0
    $Button.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 10, [System.Drawing.FontStyle]::Bold)
    switch ($Variant) {
        'primary'   { $Button.BackColor = $script:ThemePalette.Accent;    $Button.ForeColor = $script:ThemePalette.Text }
        'secondary' { $Button.BackColor = $script:ThemePalette.Panel;     $Button.ForeColor = $script:ThemePalette.Text }
        'danger'    { $Button.BackColor = $script:ThemePalette.Danger;    $Button.ForeColor = $script:ThemePalette.Text }
        'ghost'     { $Button.BackColor = $script:ThemePalette.Field;     $Button.ForeColor = $script:ThemePalette.Text }
    }
}

function Style-InfoBox {
    param([System.Windows.Forms.RichTextBox]$Box)
    Initialize-ThemePalette
    $Box.BorderStyle = 'None'
    $Box.BackColor = $script:ThemePalette.Back
    $Box.ForeColor = $script:ThemePalette.Text
    $Box.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Regular)
    $Box.ReadOnly = $true
}

# ══════════════════════════════════════════════════════════════════════════════
#  Startup Prerequisites
# ══════════════════════════════════════════════════════════════════════════════
function Test-StartupPrerequisites {
    param([pscustomobject]$State)

    $dockerCmd = Get-Command docker -ErrorAction SilentlyContinue
    if (-not $dockerCmd) {
        Write-Log 'Docker CLI not found. Install Docker Desktop (Windows) or ensure docker is on PATH.' 'Error'
        if (-not $script:NonInteractive) {
            # Double quotes are required here: inside single quotes PowerShell shows `n
            # literally instead of starting a new line.
            # Docker Desktop (admin rights + licence) is only needed to run containers on
            # this PC; for the remote workstation the docker command-line tool is enough.
            $dockerMsg = "The Docker command-line tool (docker) was not found on this computer.`n`n" +
                "- To run containers on THIS computer: install Docker Desktop.`n" +
                "- To work ONLY on the remote workstation: Docker Desktop is not needed. The Docker command-line tool (docker.exe) in a folder on your PATH is enough.`n`n" +
                "Then start IMPACT again."
            [System.Windows.Forms.MessageBox]::Show($dockerMsg,'Docker missing','OK','Error') | Out-Null
        }
        return $false
    }
    Write-Log "Docker CLI found at $($dockerCmd.Source)." 'Debug'

    $sshCmd = Get-Command ssh -ErrorAction SilentlyContinue
    if (-not $sshCmd) {
        # On many (managed) PCs the Windows OpenSSH client IS installed, only its folder
        # is missing from PATH. Using it directly needs no admin rights at all.
        $builtinSshDir = $null
        if ($env:WINDIR) { $builtinSshDir = Join-Path $env:WINDIR 'System32\OpenSSH' }
        if ($builtinSshDir -and (Test-Path -LiteralPath (Join-Path $builtinSshDir 'ssh.exe'))) {
            Write-Log "OpenSSH client found at $builtinSshDir but that folder is not on PATH; adding it for this session." 'Warn'
            $env:PATH = "$builtinSshDir;$env:PATH"
            $sshCmd = Get-Command ssh -ErrorAction SilentlyContinue
        }
    }
    if (-not $sshCmd) {
        Write-Log 'OpenSSH client not found on PATH. Offering to install it.' 'Warn'
        try {
            # Ask FIRST, then check and install inside the elevated process.
            # The old code first ran Get-WindowsCapability here, without admin rights. That
            # command needs admin rights, so it returned nothing and the install offer
            # never appeared.
            if (-not $script:NonInteractive) {
                $installChoice = [System.Windows.Forms.MessageBox]::Show(
                    "The OpenSSH Client is not installed on this machine.`n`nThe tool needs ssh, ssh-keygen, and ssh-agent to function.`n`nInstall it now? (requires Administrator rights - a Windows permission (UAC) prompt will appear)",
                    'Install OpenSSH Client?',
                    [System.Windows.Forms.MessageBoxButtons]::YesNo,
                    [System.Windows.Forms.MessageBoxIcon]::Question)
                if ($installChoice -eq [System.Windows.Forms.DialogResult]::Yes) {
                    Write-Log 'User agreed to install OpenSSH Client. Launching elevated install.' 'Info'
                    $elevatedCmd = "try { Get-WindowsCapability -Online -Name 'OpenSSH.Client*' -ErrorAction Stop | Where-Object { `$_.State -ne 'Installed' } | Add-WindowsCapability -Online -ErrorAction Stop | Out-Null; exit 0 } catch { Write-Error `$_; exit 1 }"
                    # -EncodedCommand avoids any quoting problems when the command is handed
                    # to the elevated process.
                    $encodedCmd = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($elevatedCmd))
                    # Windows PowerShell is used for this step because the Windows capability
                    # (DISM) commands are always built into it on Windows 10/11.
                    $installShell = if (Get-Command powershell.exe -ErrorAction SilentlyContinue) { 'powershell.exe' } else { 'pwsh' }
                    # Start-Process -Verb RunAs throws if the UAC prompt is cancelled or the
                    # user has no admin rights; that is handled in the catch below.
                    $proc = Start-Process $installShell -ArgumentList '-NoProfile','-NoLogo','-NonInteractive','-EncodedCommand',$encodedCmd -Verb RunAs -Wait -PassThru -ErrorAction Stop
                    if ($proc.ExitCode -eq 0) {
                        Write-Log 'OpenSSH Client installed successfully via elevated process.' 'Info'
                        $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
                        $userPath    = [Environment]::GetEnvironmentVariable('Path', 'User')
                        $env:PATH = "$machinePath;$userPath"
                        # B6a-R3: installing the capability does not add its folder to PATH,
                        # and on managed PCs the saved Machine PATH may not contain it. Check
                        # the built-in folder again, otherwise the user would get "SSH missing"
                        # right after a successful install.
                        if (-not (Get-Command ssh -ErrorAction SilentlyContinue) -and $builtinSshDir -and (Test-Path -LiteralPath (Join-Path $builtinSshDir 'ssh.exe'))) {
                            Write-Log "Adding the newly installed OpenSSH folder $builtinSshDir to PATH for this session." 'Info'
                            $env:PATH = "$builtinSshDir;$env:PATH"
                        }
                    } else {
                        Write-Log "Elevated OpenSSH install exited with code $($proc.ExitCode)" 'Warn'
                    }
                } else {
                    Write-Log 'User declined OpenSSH Client install.' 'Warn'
                }
            }
        } catch {
            Write-Log "OpenSSH install could not be run (permission prompt cancelled or no administrator rights?): $($_.Exception.Message)" 'Warn'
        }

        $sshCmd = Get-Command ssh -ErrorAction SilentlyContinue
        if (-not $sshCmd) {
            $manualMsg = "OpenSSH Client (ssh) is required but not installed."
            Write-Log 'OpenSSH client still not found after install attempt.' 'Error'
            if (-not $script:NonInteractive) {
                $fullMsg = $manualMsg + "`n`nInstalling it needs administrator rights. If you do not have them, please ask your IT department to install the Windows feature 'OpenSSH Client'.`n`nWith administrator rights, run this in an Administrator PowerShell:`n`n  Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0`n`nThen restart this tool."
                [System.Windows.Forms.MessageBox]::Show($fullMsg, 'SSH missing', 'OK', 'Error') | Out-Null
            }
            return $false
        }
    }

    Write-Log "Prereq check passed (Docker CLI at $($dockerCmd.Source), ssh present)." 'Info'
    return $true
}

function Ensure-Prerequisites {
    param([pscustomobject]$State)
    Write-Log 'Checking PowerShell version and elevation' 'Info'

    if (-not $script:NonInteractive) {
        Write-Log 'Loading UI dependencies (WinForms, Drawing).' 'Debug'
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        [System.Windows.Forms.Application]::EnableVisualStyles()
    }

    Write-Log "Detected PowerShell $($PSVersionTable.PSVersion) (Major=$($PSVersionTable.PSVersion.Major))" 'Debug'

    # docker, ssh and git print their text as UTF-8. PowerShell decodes the output of
    # such programs with [Console]::OutputEncoding, which on Windows defaults to the old
    # DOS code page (e.g. 850 on German PCs). Umlauts in passwords or repository names
    # read back from docker/ssh were therefore shown as pairs of garbage characters.
    # Switch this process to UTF-8 (without a byte-order mark).
    try {
        [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
    } catch {
        Write-Log "Could not switch console output encoding to UTF-8: $($_.Exception.Message)" 'Debug'
    }

    if (-not (Test-StartupPrerequisites -State $State)) { return $false }

    $isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole] 'Administrator')
    Write-Log "Administrative privileges: $isAdmin" 'Debug'
    if (-not $isAdmin) {
        Write-Log 'Administrator privileges not present; continuing without elevation.' 'Warn'
    }

    try {
        $raw = $Host.UI.RawUI
        $raw.BackgroundColor = 'Black'
        $raw.ForegroundColor = 'White'
        $raw.WindowTitle = 'IMPACT NCD Germany - Docker GUI'
        Clear-Host
        Write-Log 'Console cleared; prerequisites complete.' 'Debug'
    } catch {
        Write-Log 'Could not adjust console colors.' 'Debug'
    }

    # git on this PC is optional (only LOCAL mode uses it, to offer commit/push when a
    # container is stopped), so a missing git must not block the tool. But without this
    # note the commit dialog would simply never appear and nobody would know why.
    # The check runs after Clear-Host so the warning stays visible in the console.
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        Write-Log 'Git was not found on this computer (it is not on PATH). In LOCAL mode IMPACT therefore cannot offer to commit/push your changes when you stop the container. Commit from the Git tab in RStudio instead, or install Git for Windows (https://git-scm.com/download/win).' 'Warn'
    }

    return $true
}

# ══════════════════════════════════════════════════════════════════════════════
#  Credential Dialog
# ══════════════════════════════════════════════════════════════════════════════
function Resolve-GitHubUsernameInput {
    <#
    .SYNOPSIS Cleans up the text typed into the "GitHub username" box and checks its
              format locally, before GitHub is asked. Pure logic (no UI, no network),
              so it can be unit tested.
    .OUTPUTS  [pscustomobject] @{ UserName = <cleaned lowercase name or $null>;
                                  Problem  = <message for the user or $null> }
    #>
    param([string]$InputText)

    $name = if ($null -ne $InputText) { $InputText } else { '' }
    # Remove all spaces and use lowercase. GitHub names are not case sensitive, and the
    # tool uses the name in file names and container names.
    $name = ($name -replace '\s+', '').ToLowerInvariant()
    # Accept a pasted profile link such as 'https://github.com/jdoe?tab=repositories'
    # by keeping only the part right after 'github.com/'.
    if ($name -match '^(?:https?://)?(?:www\.)?github\.com/([^/?#]+)') { $name = $matches[1] }
    # Accept the '@jdoe' form that GitHub uses for mentions.
    $name = $name.TrimStart('@')

    if (-not $name) {
        return [pscustomobject]@{ UserName = $null; Problem = 'Please enter your GitHub username.' }
    }
    # Many people log in to github.com with their e-mail address, so they type it here.
    if ($name.Contains('@')) {
        return [pscustomobject]@{ UserName = $null; Problem = "'$name' looks like an e-mail address. Please enter your GitHub USERNAME instead.`n`nTo find it, log in to github.com and click your profile picture (top right): the name shown there is your username. It is also the last part of your profile address github.com/<username>." }
    }
    # GitHub usernames contain only letters, digits and hyphens (at most 39 characters).
    # Underscores are allowed too, because company-managed GitHub accounts use them.
    # This check also keeps characters such as ? # / $ or quotes out of the file paths,
    # container names and shell commands that are built from the username later on.
    if ($name -notmatch '^[a-z0-9][a-z0-9_-]{0,38}$') {
        # The message names underscores too, because the check above accepts them.
        return [pscustomobject]@{ UserName = $null; Problem = "'$name' is not a valid GitHub username. GitHub usernames contain only letters, digits, hyphens and underscores (at most 39 characters)." }
    }
    return [pscustomobject]@{ UserName = $name; Problem = $null }
}

function Get-RStudioPasswordProblem {
    <#
    .SYNOPSIS Checks the password chosen for RStudio Server. Returns $null when it is
              acceptable, otherwise a message for the user. Pure logic (unit tested).
    .NOTES    This password is the ONLY protection of the RStudio web page, which can be
              reached over the network and holds the user's GitHub SSH key. Before, any
              non-empty text (even '1') was accepted.
    #>
    param(
        [string]$Password,
        [string]$UserName
    )
    $minLength = 8
    if ([string]::IsNullOrWhiteSpace($Password)) {
        return 'Please choose a password for RStudio.'
    }
    # A line break or another control character would break the line that sets the
    # password inside the container (ConvertTo-ImpactChpasswdInput).
    if ($Password -match '[\x00-\x1f\x7f]') {
        return 'The RStudio password must not contain line breaks, tabs or other control characters.'
    }
    if ($Password.Length -lt $minLength) {
        return "The RStudio password must be at least $minLength characters long."
    }
    if ($UserName -and $Password -ieq $UserName) {
        return 'The RStudio password must not be the same as your username.'
    }
    # A few passwords that attackers always try first (-contains ignores upper/lower case).
    $tooCommon = @('password','passwort','12345678','123456789','1234567890','87654321','11111111','00000000','qwertyui','qwertzui','abcdefgh','iloveyou','rstudio1','rstudio123')
    if ($tooCommon -contains $Password) {
        return 'This password is too easy to guess. Please choose another one.'
    }
    return $null
}

# ══════════════════════════════════════════════════════════════════════════════
#  RStudio password (spec 7.8): suggestion, remembering on this PC, setting it in a
#  running container without a readable copy on the workstation
# ══════════════════════════════════════════════════════════════════════════════

# Words for the password suggestion: short, common English words that are easy to type
# and to remember. Four words drawn from these 620 give 620^4 (about 2^37) possible
# passwords. The tests check that every word has 3 to 7 lower-case letters and that no
# word appears twice.
$script:ImpactPasswordWords = @(
    'able', 'acid', 'acorn', 'actor', 'adapt', 'agent', 'alarm', 'album', 'alert', 'alley',
    'almond', 'alpine', 'amber', 'ample', 'anchor', 'angle', 'ankle', 'apple', 'apron', 'arch',
    'arena', 'armor', 'arrow', 'ash', 'aspen', 'atlas', 'attic', 'audio', 'autumn', 'avocado',
    'award', 'axis', 'bacon', 'badge', 'badger', 'bagel', 'baker', 'bamboo', 'banana', 'banjo',
    'barley', 'barn', 'basil', 'basin', 'basket', 'beach', 'beacon', 'bean', 'bear', 'beard',
    'beaver', 'bed', 'bee', 'beetle', 'bell', 'belt', 'bench', 'berry', 'bike', 'birch',
    'bird', 'biscuit', 'blade', 'blanket', 'blaze', 'blend', 'blimp', 'bloom', 'blossom',
    'blue', 'board', 'boat', 'bolt', 'bone', 'bonus', 'book', 'boot', 'border', 'bottle',
    'boulder', 'bowl', 'box', 'brain', 'branch', 'brass', 'bread', 'breeze', 'brick', 'bridge',
    'bronze', 'brook', 'broom', 'brush', 'bubble', 'bucket', 'bud', 'buffalo', 'bugle',
    'bundle', 'butter', 'button', 'cabin', 'cable', 'cactus', 'cake', 'camel', 'camera',
    'camp', 'canal', 'candle', 'candy', 'canoe', 'canvas', 'canyon', 'cape', 'captain', 'card',
    'cargo', 'carpet', 'carrot', 'cart', 'castle', 'cat', 'cedar', 'cellar', 'cello', 'chair',
    'chalk', 'cherry', 'chess', 'chest', 'chick', 'chimney', 'chip', 'chorus', 'cider',
    'cinema', 'circle', 'citrus', 'city', 'clam', 'clay', 'cliff', 'clock', 'cloud', 'clover',
    'coach', 'coast', 'cobalt', 'cobweb', 'cocoa', 'coconut', 'coffee', 'coin', 'comet',
    'comic', 'copper', 'coral', 'cotton', 'couch', 'cougar', 'crane', 'crater', 'crayon',
    'cream', 'creek', 'cricket', 'crown', 'crystal', 'cube', 'cup', 'curtain', 'cushion',
    'cycle', 'daisy', 'dance', 'delta', 'denim', 'desert', 'desk', 'dew', 'diamond', 'dingo',
    'dinner', 'disk', 'dock', 'dolphin', 'domino', 'donkey', 'door', 'dove', 'dragon',
    'drawer', 'dream', 'drum', 'duck', 'dune', 'dust', 'eagle', 'earth', 'easel', 'echo',
    'eel', 'elbow', 'elder', 'elk', 'elm', 'ember', 'emerald', 'engine', 'envoy', 'equal',
    'ermine', 'fabric', 'falcon', 'fancy', 'farm', 'feather', 'fern', 'ferry', 'fiddle',
    'field', 'fig', 'finch', 'fire', 'fish', 'flag', 'flame', 'flash', 'flint', 'flock',
    'flower', 'flute', 'foam', 'fog', 'forest', 'fork', 'fossil', 'fox', 'frame', 'frost',
    'fruit', 'fudge', 'galaxy', 'garden', 'garlic', 'gate', 'gazelle', 'gecko', 'gem',
    'ginger', 'giraffe', 'glacier', 'glass', 'globe', 'glove', 'goat', 'gold', 'golf',
    'gondola', 'goose', 'gorilla', 'grain', 'grape', 'grass', 'gravel', 'green', 'grove',
    'guitar', 'gull', 'hammer', 'harbor', 'harp', 'harvest', 'hat', 'hawk', 'hazel', 'heart',
    'hedge', 'helmet', 'hen', 'herb', 'heron', 'hill', 'hippo', 'honey', 'hoof', 'hook',
    'horizon', 'hornet', 'horse', 'hotel', 'house', 'ice', 'icicle', 'igloo', 'index', 'ink',
    'iris', 'iron', 'island', 'ivory', 'ivy', 'jacket', 'jade', 'jaguar', 'jam', 'jar',
    'jasmine', 'jazz', 'jelly', 'jersey', 'jet', 'jewel', 'jigsaw', 'jockey', 'juice',
    'jungle', 'juniper', 'kayak', 'kernel', 'kettle', 'key', 'kingdom', 'kite', 'kitten',
    'kiwi', 'knee', 'knot', 'koala', 'ladder', 'ladle', 'lagoon', 'lake', 'lamb', 'lamp',
    'lantern', 'laptop', 'lark', 'laser', 'lava', 'lawn', 'leaf', 'lemon', 'lens', 'leopard',
    'letter', 'lily', 'lime', 'linen', 'lion', 'lizard', 'llama', 'lobster', 'locket', 'lodge',
    'lotus', 'lunar', 'lunch', 'lynx', 'magnet', 'mango', 'maple', 'marble', 'market', 'marsh',
    'meadow', 'melon', 'mesa', 'meteor', 'mint', 'mirror', 'mitten', 'mole', 'monkey', 'moon',
    'moose', 'mosaic', 'moss', 'motor', 'mouse', 'muffin', 'mule', 'museum', 'music', 'nail',
    'napkin', 'nectar', 'needle', 'nest', 'net', 'nickel', 'noodle', 'north', 'nugget', 'nut',
    'nutmeg', 'oak', 'oasis', 'oat', 'ocean', 'octave', 'olive', 'omelet', 'onion', 'opal',
    'orange', 'orbit', 'orchard', 'orchid', 'otter', 'oven', 'owl', 'oyster', 'paddle',
    'pagoda', 'paint', 'palm', 'panda', 'paper', 'parade', 'parcel', 'parrot', 'pasta',
    'peach', 'peanut', 'pear', 'pebble', 'pecan', 'pelican', 'pencil', 'penguin', 'pepper',
    'piano', 'pickle', 'pigeon', 'pillow', 'pilot', 'pine', 'pirate', 'pizza', 'planet',
    'plum', 'pocket', 'poem', 'polar', 'pond', 'poppy', 'potato', 'prairie', 'prism',
    'pudding', 'pulse', 'pump', 'pumpkin', 'puppy', 'puzzle', 'pyramid', 'quail', 'quartz',
    'quiet', 'quill', 'quilt', 'quince', 'rabbit', 'raccoon', 'radar', 'radio', 'radish',
    'raft', 'rain', 'rainbow', 'raisin', 'ranch', 'raptor', 'raven', 'reed', 'reef', 'ribbon',
    'rice', 'ridge', 'river', 'road', 'robin', 'rocket', 'rose', 'ruby', 'rug', 'ruler',
    'saddle', 'saffron', 'sail', 'salad', 'salmon', 'salt', 'sand', 'satin', 'saucer', 'scarf',
    'school', 'scooter', 'seal', 'season', 'seed', 'sequoia', 'shadow', 'shelf', 'shell',
    'ship', 'shore', 'silk', 'silver', 'skate', 'sketch', 'sky', 'sled', 'slope', 'snail',
    'snow', 'socket', 'sofa', 'solar', 'sonnet', 'soup', 'spark', 'sparrow', 'spice', 'spider',
    'spinach', 'spoon', 'spring', 'spruce', 'square', 'squid', 'stable', 'stamp', 'star',
    'statue', 'steam', 'stone', 'storm', 'stove', 'straw', 'stream', 'street', 'sugar',
    'summer', 'sun', 'swan', 'sweater', 'swing', 'table', 'tablet', 'taco', 'tango', 'tea',
    'teapot', 'temple', 'tent', 'thistle', 'thunder', 'tiger', 'tile', 'timber', 'toast',
    'tomato', 'topaz', 'torch', 'tower', 'tractor', 'trail', 'train', 'tree', 'trumpet',
    'tugboat', 'tulip', 'tuna', 'tundra', 'tunnel', 'turkey', 'turtle', 'tuxedo', 'twig',
    'unicorn', 'urban', 'valley', 'vanilla', 'vase', 'velvet', 'violet', 'violin', 'volcano',
    'voyage', 'waffle', 'wagon', 'walnut', 'walrus', 'wand', 'water', 'wave', 'wheat', 'wheel',
    'whistle', 'willow', 'window', 'winter', 'wizard', 'wolf', 'wombat', 'wood', 'wool',
    'yacht', 'yak', 'yarn', 'yellow', 'yogurt', 'zebra', 'zenith', 'zinc', 'zipper'
)

function Get-ImpactRandomIndex {
    <#
    .SYNOPSIS
        A random whole number from 0 to Count-1, drawn with a cryptographic generator.
    .DESCRIPTION
        Four random bytes give a number from 0 to 2^32-1. Taking it "modulo Count" alone
        would make the first numbers slightly more frequent whenever 2^32 is not a
        multiple of Count. Numbers at or above the largest multiple of Count are therefore
        drawn again ("rejection sampling"), so every result is equally likely.
    .PARAMETER Generator
        A System.Security.Cryptography.RandomNumberGenerator.
    .PARAMETER Count
        How many results are possible (at least 1).
    #>
    param(
        [Parameter(Mandatory)]$Generator,
        [Parameter(Mandatory)][int]$Count
    )
    $bytes = New-Object byte[] 4
    # The largest multiple of Count that is not above 2^32.
    $limit = [uint64]([math]::Floor(4294967296 / $Count)) * [uint64]$Count
    do {
        $Generator.GetBytes($bytes)
        $value = [uint64][BitConverter]::ToUInt32($bytes, 0)
    } while ($value -ge $limit)
    return [int]($value % [uint64]$Count)
}

function New-ImpactPasswordSuggestion {
    <#
    .SYNOPSIS
        A memorable password of random words joined by hyphens, for example
        'maple-river-candle-orbit' (spec 7.1: "a memorable form, for example four random
        words").
    .PARAMETER WordCount
        How many words (default 4).
    .PARAMETER Words
        The list to draw from (default: the built-in list above).
    #>
    param(
        [int]$WordCount = 4,
        [string[]]$Words = $script:ImpactPasswordWords
    )
    $generator = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $chosen = for ($i = 0; $i -lt $WordCount; $i++) {
            $Words[(Get-ImpactRandomIndex -Generator $generator -Count $Words.Count)]
        }
    } finally {
        $generator.Dispose()
    }
    return (@($chosen) -join '-')
}

function Get-ImpactRememberedPasswordPath {
    <#
    .SYNOPSIS
        The file with the remembered RStudio password: ~/.impact_gui/rstudio-password.json
        (IMPACT_PASSWORD_FILE replaces the path, for the tests).
    .NOTES
        A file of its own, so that settings.json and tunnels.json never hold a password
        (spec 7.5).
    #>
    if ($env:IMPACT_PASSWORD_FILE) { return $env:IMPACT_PASSWORD_FILE }
    return (Join-Path (Join-Path $HOME '.impact_gui') 'rstudio-password.json')
}

# Tests on other systems than Windows replace the Windows data protection with a script
# block pair @{ Protect = { param($Text) ... }; Unprotect = { param($Protected) ... } }.
$script:ImpactPasswordProtector = $null

function Test-ImpactPasswordRememberingAvailable {
    <#
    .SYNOPSIS
        Can the password be remembered on this PC? $true on Windows (or with the test
        replacement), $false elsewhere; the GUI then hides the tick box.
    #>
    if ($script:ImpactPasswordProtector) { return $true }
    return ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT)
}

function Protect-ImpactText {
    <#
    .SYNOPSIS
        Encrypts a text for the signed-in Windows user (Windows data protection, "DPAPI").
    .DESCRIPTION
        ConvertFrom-SecureString without a key uses the data protection of Windows: the
        result can only be decrypted by the same Windows user on the same PC. The result is
        a text of hexadecimal digits.
    #>
    param([Parameter(Mandatory)][string]$Text)
    if ($script:ImpactPasswordProtector) { return [string](& $script:ImpactPasswordProtector.Protect $Text) }
    $secure = ConvertTo-SecureString -String $Text -AsPlainText -Force
    return (ConvertFrom-SecureString -SecureString $secure)
}

function Unprotect-ImpactText {
    <#
    .SYNOPSIS
        The reverse of Protect-ImpactText. Throws when the text was protected by another
        Windows user or on another PC.
    #>
    param([Parameter(Mandatory)][string]$Protected)
    if ($script:ImpactPasswordProtector) { return [string](& $script:ImpactPasswordProtector.Unprotect $Protected) }
    $secure = ConvertTo-SecureString -String $Protected
    # NetworkCredential turns the SecureString back into a plain string.
    return ([System.Net.NetworkCredential]::new('', $secure).Password)
}

function Save-ImpactRememberedPassword {
    <#
    .SYNOPSIS
        Remembers the RStudio password of one GitHub user on this PC, encrypted for the
        signed-in Windows user (spec 7.8).
    .DESCRIPTION
        The file holds the user name and the encrypted password; one user at a time (the
        person who works at this Windows account). Returns $true when the file was written.
        Never throws: remembering is a convenience and must not stop a session.
    #>
    param(
        [Parameter(Mandatory)][string]$UserName,
        [Parameter(Mandatory)][string]$Password
    )
    if (-not (Test-ImpactPasswordRememberingAvailable)) { return $false }
    $passwordFile = Get-ImpactRememberedPasswordPath
    try {
        # Encrypt first, outside the lock (the scope rules let the script block see it).
        $protectedText = Protect-ImpactText -Text $Password
        $owner = $UserName.ToLowerInvariant()
        return [bool](Invoke-WithImpactFileLock -Path $passwordFile -Action {
            Write-ImpactJsonFile -Path $passwordFile -Data @{ UserName = $owner; Protected = $protectedText }
            return $true
        })
    } catch {
        Write-Log "The password could not be remembered on this PC: $($_.Exception.Message)" 'Warn'
        return $false
    }
}

function Get-ImpactRememberedPassword {
    <#
    .SYNOPSIS
        The remembered RStudio password of this GitHub user, or $null.
    .DESCRIPTION
        $null when nothing is remembered, when it belongs to another user name, or when it
        cannot be decrypted (for example a file copied from another PC or Windows user).
    #>
    param([Parameter(Mandatory)][string]$UserName)
    if (-not (Test-ImpactPasswordRememberingAvailable)) { return $null }
    $passwordFile = Get-ImpactRememberedPasswordPath
    try {
        $data = Invoke-WithImpactFileLock -Path $passwordFile -Action { Read-ImpactJsonFile -Path $passwordFile }
    } catch {
        Write-Log "The remembered password could not be read: $($_.Exception.Message)" 'Warn'
        return $null
    }
    if (-not ($data -is [hashtable]) -or $data['NewerFormat'] -or -not $data['Protected']) { return $null }
    if ([string]$data['UserName'] -ne $UserName.ToLowerInvariant()) { return $null }
    try {
        return (Unprotect-ImpactText -Protected ([string]$data['Protected']))
    } catch {
        Write-Log 'The remembered password could not be decrypted (another PC or Windows user); it is not used.' 'Warn'
        return $null
    }
}

function Remove-ImpactRememberedPassword {
    <#
    .SYNOPSIS
        Forgets the remembered password (deletes the file). Never throws.
    #>
    $passwordFile = Get-ImpactRememberedPasswordPath
    try {
        [void](Invoke-WithImpactFileLock -Path $passwordFile -Action {
            if (Test-Path -LiteralPath $passwordFile) { Remove-Item -LiteralPath $passwordFile -Force -ErrorAction Stop }
        })
    } catch {
        Write-Log "The remembered password could not be removed: $($_.Exception.Message)" 'Warn'
    }
}

function ConvertTo-ImpactChpasswdInput {
    <#
    .SYNOPSIS
        The bytes that the password command 'chpasswd' reads: 'rstudio:<password>' and a
        line end, in UTF-8.
    .DESCRIPTION
        chpasswd reads one line 'user:password' per account and stores only a one-way code
        of the password. The line ends with LF only: a CR (as Windows adds when PowerShell
        pipes text to a program) would become part of the password. A password with a
        line break or another control character is refused, because it would split the
        line; the dialogs never accept one (Get-RStudioPasswordProblem).
    #>
    param(
        [Parameter(Mandatory)][string]$Password,
        [string]$Account = 'rstudio'
    )
    if ($Password -match '[\x00-\x1f\x7f]') { throw 'The password contains a control character.' }
    return [System.Text.UTF8Encoding]::new($false).GetBytes("${Account}:$Password`n")
}

function Invoke-ImpactNativeWithInput {
    <#
    .SYNOPSIS
        Runs a program, writes the given bytes to its standard input and returns its exit
        code and output.
    .DESCRIPTION
        Used to hand a password to a program without putting it on a command line (which
        every user of a computer can read) and without PowerShell's text conversion of
        pipes (its encoding and its line ends). The output of the program is read while it
        runs, so a program with a lot of output cannot block. After TimeoutSeconds the
        program is ended and the exit code is -1.
    .OUTPUTS
        @{ ExitCode = <int>; Output = <stdout and stderr as one text> }
    #>
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [byte[]]$InputBytes = @(),
        [int]$TimeoutSeconds = 60
    )
    $command = Get-Command -Name $FilePath -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $command.Source
    # ArgumentList passes every argument as it is (no quoting rules to get wrong).
    foreach ($argument in $ArgumentList) { $startInfo.ArgumentList.Add($argument) }
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.CreateNoWindow = $true
    $process = [System.Diagnostics.Process]::Start($startInfo)
    try {
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        try {
            $process.StandardInput.BaseStream.Write($InputBytes, 0, $InputBytes.Length)
            $process.StandardInput.BaseStream.Flush()
        } catch [System.IO.IOException] {
            # The program ended before it read its input; its exit code tells why.
        }
        $process.StandardInput.Close()
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            try { $process.Kill() } catch { }
            return @{ ExitCode = -1; Output = "The program did not end within $TimeoutSeconds seconds." }
        }
        $process.WaitForExit()
        $text = (@($stdoutTask.Result, $stderrTask.Result) | Where-Object { $_ }) -join "`n"
        return @{ ExitCode = $process.ExitCode; Output = $text.Trim() }
    } finally {
        $process.Dispose()
    }
}

function Set-ImpactContainerPassword {
    <#
    .SYNOPSIS
        Sets the RStudio password inside the running container (spec 7.8).
    .DESCRIPTION
        Runs 'docker exec -i --user root <container> chpasswd' and writes the line
        'rstudio:<password>' to its standard input. In REMOTE the Docker command goes
        through the encrypted SSH connection of the Docker context, so the password reaches
        the container without appearing in a command line, in the container's settings or
        in its log; chpasswd keeps only a one-way code. RStudio checks the login against
        that code, so the new password works at once.
        Used after the start in REMOTE and by "Set new password" in both modes.
    .OUTPUTS
        @{ Ok = $true|$false; Message = <text for the person, on failure> }
    #>
    param(
        [Parameter(Mandatory)][pscustomobject]$State,
        [Parameter(Mandatory)][string]$Password
    )
    try {
        $inputBytes = ConvertTo-ImpactChpasswdInput -Password $Password
    } catch {
        return @{ Ok = $false; Message = 'The password contains a line break or another control character. Please choose another one.' }
    }
    $arguments = @(Get-DockerContextArgs -State $State) + @('exec', '-i', '--user', 'root', $State.ContainerName, 'chpasswd')
    try {
        $result = Invoke-ImpactNativeWithInput -FilePath 'docker' -ArgumentList $arguments -InputBytes $inputBytes -TimeoutSeconds 60
    } catch {
        return @{ Ok = $false; Message = "Docker could not be run: $($_.Exception.Message)" }
    }
    if ($result.ExitCode -eq 0) {
        Write-Log "RStudio password set inside container $($State.ContainerName)." 'Info'
        return @{ Ok = $true; Message = '' }
    }
    # chpasswd does not repeat the password, but the output is masked all the same.
    $outputText = ([string]$result.Output).Replace($Password, '***')
    Write-Log "Setting the RStudio password failed (exit $($result.ExitCode)): $outputText" 'Error'
    return @{ Ok = $false; Message = "The RStudio password could not be set inside the container:`n`n$outputText" }
}

function Wait-ImpactContainerReady {
    <#
    .SYNOPSIS
        Waits until the start-up of the container has finished: the ready marker
        /run/impact-ready of docker_setup version 2 (spec 7.2 step 7 and 8.2).
    .DESCRIPTION
        Asks the container every PollSeconds, at most MaxSeconds (default 60). The
        password is set only after the marker exists, because the image's own start-up
        sets a password of its own and would replace one that was set earlier.
        An image without the script zz-impact-ready was built from an older docker_setup;
        the wait then ends at once.
    .OUTPUTS
        @{ Ok; Kind = 'Ready'|'OldImage'|'Stopped'|'Timeout'; LogTail = <last log lines> }
        LogTail is filled when Ok is $false. A line in which the image announces its own
        start-up password is masked.
    #>
    param(
        [Parameter(Mandatory)][pscustomobject]$State,
        [int]$MaxSeconds = 60,
        [int]$PollSeconds = 2
    )
    $probe = 'if [ -f /run/impact-ready ]; then echo IMPACT_READY; elif [ -e /etc/cont-init.d/zz-impact-ready ]; then echo IMPACT_WAIT; else echo IMPACT_OLD; fi'
    $ctx = @(Get-DockerContextArgs -State $State)
    $deadline = [DateTime]::UtcNow.AddSeconds($MaxSeconds)
    $kind = 'Timeout'
    while ($true) {
        $answer = (@(& docker @ctx exec $State.ContainerName sh -c $probe 2>&1) -join "`n")
        $exitCode = $LASTEXITCODE
        if ($answer -match 'IMPACT_READY') { return @{ Ok = $true; Kind = 'Ready'; LogTail = '' } }
        if ($answer -match 'IMPACT_OLD') { $kind = 'OldImage'; break }
        if ($exitCode -ne 0 -and $answer -match 'is not running|No such container') { $kind = 'Stopped'; break }
        if ([DateTime]::UtcNow -ge $deadline) { $kind = 'Timeout'; break }
        if ($PollSeconds -gt 0) { Start-Sleep -Seconds $PollSeconds }
    }
    $logLines = @(& docker @ctx logs --tail 15 $State.ContainerName 2>&1 | ForEach-Object {
        if ("$_" -match '(?i)password is set to') { '(line with the start-up password hidden)' } else { "$_" }
    })
    Write-Log "Container $($State.ContainerName) not ready ($kind). Last log lines: $($logLines -join ' | ')" 'Error'
    return @{ Ok = $false; Kind = $kind; LogTail = ($logLines -join "`n") }
}

function Get-ImpactNotReadyMessage {
    <#
    .SYNOPSIS
        The message for a container whose start-up did not finish (Wait-ImpactContainerReady).
    #>
    param(
        [Parameter(Mandatory)][hashtable]$Result,
        [int]$MaxSeconds = 60
    )
    $intro = switch ($Result.Kind) {
        'OldImage' { "The image of this model was built from an older docker_setup that does not tell IMPACT when its start-up has finished. Update docker_setup in the repository (the button 'Update docker_setup' in the repository list), tick 'Rebuild image' and start again." }
        'Stopped'  { 'The container stopped during its start-up.' }
        default    { "The start-up of the container did not finish within $MaxSeconds seconds." }
    }
    $text = "$intro`n`nThe container was stopped."
    if ($Result.LogTail) { $text += "`n`nLast lines of the container log:`n$($Result.LogTail)" }
    return $text
}

function Show-ImpactNewPasswordDialog {
    <#
    .SYNOPSIS
        Asks for a new RStudio password, twice and masked, with a "Suggest" button.
        Returns the password, or $null when the person cancels (always $null in
        NonInteractive mode).
    #>
    param(
        [string]$UserName,
        [string]$Intro = "The new password works from now on, also for this session. A good form is four random words: press 'Suggest'."
    )
    if ($script:NonInteractive) {
        Write-Log 'NonInteractive: no new password asked.' 'Info'
        return $null
    }
    $form = New-Object System.Windows.Forms.Form -Property @{
        Text = 'Set new RStudio password'
        Size = New-Object System.Drawing.Size(470,260)
        StartPosition = 'CenterScreen'
        FormBorderStyle = 'FixedDialog'
        MaximizeBox = $false
        MinimizeBox = $false
    }
    Set-FormCenterOnCurrentScreen -Form $form
    Apply-ThemeToForm -Form $form
    $intro = New-Object System.Windows.Forms.Label -Property @{
        Text = $Intro
        Location = New-Object System.Drawing.Point(14,12); Size = New-Object System.Drawing.Size(430,40)
    }
    Style-Label -Label $intro
    $form.Controls.Add($intro)
    $labelNew = New-Object System.Windows.Forms.Label -Property @{ Text = 'New password'; Location = New-Object System.Drawing.Point(14,64); Size = New-Object System.Drawing.Size(120,22) }
    $labelRepeat = New-Object System.Windows.Forms.Label -Property @{ Text = 'Repeat'; Location = New-Object System.Drawing.Point(14,100); Size = New-Object System.Drawing.Size(120,22) }
    Style-Label -Label $labelNew -Style ([System.Drawing.FontStyle]::Bold)
    Style-Label -Label $labelRepeat -Style ([System.Drawing.FontStyle]::Bold)
    $textNew = New-Object System.Windows.Forms.TextBox -Property @{ Location = New-Object System.Drawing.Point(140,62); Size = New-Object System.Drawing.Size(200,26); UseSystemPasswordChar = $true }
    $textRepeat = New-Object System.Windows.Forms.TextBox -Property @{ Location = New-Object System.Drawing.Point(140,98); Size = New-Object System.Drawing.Size(200,26); UseSystemPasswordChar = $true }
    Style-TextBox -TextBox $textNew
    Style-TextBox -TextBox $textRepeat
    $buttonSuggest = New-Object System.Windows.Forms.Button -Property @{ Text = 'Suggest'; Location = New-Object System.Drawing.Point(350,60); Size = New-Object System.Drawing.Size(90,30) }
    Style-Button -Button $buttonSuggest -Variant 'secondary'
    $buttonSuggest.Add_Click({
        $suggestion = New-ImpactPasswordSuggestion
        $textNew.Text = $suggestion
        $textRepeat.Text = $suggestion
        [System.Windows.Forms.MessageBox]::Show("Suggested password:`n`n$suggestion`n`nWrite it down or remember it now; IMPACT does not show it again.", 'Suggested password', 'OK', 'Information') | Out-Null
    })
    $buttonOK = New-Object System.Windows.Forms.Button -Property @{ Text = 'Set password'; Location = New-Object System.Drawing.Point(140,150); Size = New-Object System.Drawing.Size(120,34) }
    $buttonCancel = New-Object System.Windows.Forms.Button -Property @{ Text = 'Cancel'; Location = New-Object System.Drawing.Point(270,150); Size = New-Object System.Drawing.Size(100,34); DialogResult = [System.Windows.Forms.DialogResult]::Cancel }
    Style-Button -Button $buttonOK -Variant 'primary'
    Style-Button -Button $buttonCancel -Variant 'secondary'
    foreach ($control in @($labelNew, $labelRepeat, $textNew, $textRepeat, $buttonSuggest, $buttonOK, $buttonCancel)) { $form.Controls.Add($control) }
    $form.AcceptButton = $buttonOK
    $form.CancelButton = $buttonCancel
    # A hashtable, because the click handler runs in its own scope.
    $accepted = @{ Password = $null }
    $buttonOK.Add_Click({
        if ($textNew.Text -cne $textRepeat.Text) {
            [System.Windows.Forms.MessageBox]::Show('The two passwords differ.', 'Set new RStudio password', 'OK', 'Warning') | Out-Null
            return
        }
        $problem = Get-RStudioPasswordProblem -Password $textNew.Text -UserName $UserName
        if ($problem) {
            [System.Windows.Forms.MessageBox]::Show($problem, 'Choose another RStudio password', 'OK', 'Warning') | Out-Null
            return
        }
        $accepted.Password = $textNew.Text
        $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $form.Close()
    })
    [void]$form.ShowDialog()
    return $accepted.Password
}

function Show-CredentialDialog {
    param([pscustomobject]$State)

    # NonInteractive: expect UserName and Password to be pre-set on State
    if ($script:NonInteractive) {
        Write-Log 'NonInteractive: using pre-set credentials from State.' 'Info'
        if (-not $State.UserName -or -not $State.Password) {
            Write-Log 'NonInteractive: UserName/Password not pre-set on state.' 'Error'
            return 'cancel'
        }
        # Same clean-up and format check as in the interactive dialog below.
        $nameCheck = Resolve-GitHubUsernameInput -InputText $State.UserName
        if ($nameCheck.Problem) {
            Write-Log "NonInteractive: '$($State.UserName)' is not a valid GitHub username: $($nameCheck.Problem)" 'Error'
            return 'cancel'
        }
        $State.UserName = $nameCheck.UserName
        # Headless/CI runs only get a warning for a weak password, so automated tests with
        # fixed test passwords keep working. Real users always go through the dialog.
        $pwProblem = Get-RStudioPasswordProblem -Password $State.Password -UserName $State.UserName
        if ($pwProblem) { Write-Log "NonInteractive: weak RStudio password: $pwProblem" 'Warn' }
        $ghCheck = Test-GitHubUsername -UserName $State.UserName -Detailed
        if ($ghCheck.Status -eq 'Exists') { return 'next' }
        if ($ghCheck.Status -eq 'Unknown') {
            # GitHub could not be asked (offline, proxy, rate limit). That says nothing
            # about the username itself, so do not block the run; just record it.
            Write-Log "NonInteractive: could not verify GitHub username '$($State.UserName)'; continuing. $($ghCheck.Message)" 'Warn'
            return 'next'
        }
        Write-Log "NonInteractive: '$($State.UserName)' is not a valid GitHub username. $($ghCheck.Message)" 'Error'
        return 'cancel'
    }

    Write-Log 'Collecting credentials - opening dialog.' 'Info'

    # When the user comes back here with "Back" from the location step, the state already
    # holds credentials that were checked before. They are shown again (pre-filled), and
    # Cancel then keeps them instead of closing the whole application.
    $hadPreviousCredentials = [bool]($State.UserName -and $State.Password)

    $form = New-Object System.Windows.Forms.Form -Property @{
        Text = 'Remote Access - IMPACT NCD Germany'
        Size = New-Object System.Drawing.Size(540,420)
        StartPosition = 'CenterScreen'
        FormBorderStyle = 'FixedDialog'
        MaximizeBox = $false
    }
    Set-FormCenterOnCurrentScreen -Form $form
    Apply-ThemeToForm -Form $form

    $rtbInstruction = New-Object System.Windows.Forms.RichTextBox -Property @{
        Location = New-Object System.Drawing.Point(14,12)
        Size = New-Object System.Drawing.Size(500,200)
        Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Regular)
        ReadOnly = $true
        BorderStyle = 'None'
        BackColor = $form.BackColor
        ScrollBars = 'None'
    }
    # Apply the theme to the box FIRST. Style-InfoBox sets one font and colour for ALL
    # text in the box; when it ran after the text had been added (as before), it wiped
    # out the bold and coloured parts. The colours now come from the dark theme palette,
    # because the old Black and DarkRed text was hard to read on the dark background.
    # The box is also taller than before so that the last line is no longer cut off.
    Style-InfoBox -Box $rtbInstruction
    $palette = Get-ThemePalette
    $fontHeading = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
    $fontBold    = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $fontRegular = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Regular)
    $fontSmall   = New-Object System.Drawing.Font('Segoe UI', 8, [System.Drawing.FontStyle]::Regular)

    # The wording makes clear that the password is a NEW one for RStudio and NOT the
    # GitHub password: people typed their GitHub password here before.
    $rtbInstruction.SelectionFont = $fontHeading
    $rtbInstruction.SelectionColor = $palette.Text
    $rtbInstruction.AppendText("Enter your GitHub username and choose a NEW password for RStudio.`n`n")
    $rtbInstruction.SelectionFont = $fontBold
    $rtbInstruction.SelectionColor = $palette.AccentAlt
    $rtbInstruction.AppendText('GitHub username: ')
    $rtbInstruction.SelectionFont = $fontRegular
    $rtbInstruction.SelectionColor = $palette.Text
    $rtbInstruction.AppendText("your GitHub username (not your e-mail address). It is used for your SSH key, your git identity and your container name.`n")
    $rtbInstruction.SelectionFont = $fontBold
    $rtbInstruction.SelectionColor = $palette.AccentAlt
    $rtbInstruction.AppendText('RStudio password: ')
    $rtbInstruction.SelectionFont = $fontRegular
    $rtbInstruction.SelectionColor = $palette.Text
    $rtbInstruction.AppendText("a NEW password of at least 8 characters, for the RStudio login in your web browser. A good form is four random words: press 'Suggest'.`n")
    $rtbInstruction.SelectionFont = $fontBold
    $rtbInstruction.SelectionColor = $palette.Danger
    $rtbInstruction.AppendText("Do NOT use your GitHub password or any password you use elsewhere.`n")
    $rtbInstruction.SelectionFont = $fontSmall
    $rtbInstruction.SelectionColor = $palette.Muted
    $rtbInstruction.AppendText('(The username is checked on github.com and converted to lowercase.)')
    $form.Controls.Add($rtbInstruction)

    # Labels are wider than before (150 px) so 'RStudio password' fits; the text boxes
    # moved right and down accordingly.
    $labelUser = New-Object System.Windows.Forms.Label -Property @{ Text = 'GitHub username'; Location = New-Object System.Drawing.Point(14,220); Size = New-Object System.Drawing.Size(150,22) }
    Style-Label -Label $labelUser -Style ([System.Drawing.FontStyle]::Bold)
    $form.Controls.Add($labelUser)
    $textUser = New-Object System.Windows.Forms.TextBox -Property @{ Location = New-Object System.Drawing.Point(170,218); Size = New-Object System.Drawing.Size(330,26) }
    Style-TextBox -TextBox $textUser
    # Pre-fill with what was entered earlier (when coming back with "Back"), otherwise
    # with the name of the last session on this PC (settings file, see Get-ImpactSettings).
    if ($State.UserName) {
        $textUser.Text = [string]$State.UserName
    } else {
        $lastUserName = (Get-ImpactSettings)['LastUserName']
        if ($lastUserName) { $textUser.Text = [string]$lastUserName }
    }
    $form.Controls.Add($textUser)

    $labelPass = New-Object System.Windows.Forms.Label -Property @{ Text = 'RStudio password'; Location = New-Object System.Drawing.Point(14,255); Size = New-Object System.Drawing.Size(150,22) }
    Style-Label -Label $labelPass -Style ([System.Drawing.FontStyle]::Bold)
    $form.Controls.Add($labelPass)
    # The box is masked (UseSystemPasswordChar) and never shows the password in plain text.
    $textPass = New-Object System.Windows.Forms.TextBox -Property @{ Location = New-Object System.Drawing.Point(170,253); Size = New-Object System.Drawing.Size(232,26); UseSystemPasswordChar = $true }
    Style-TextBox -TextBox $textPass
    $form.Controls.Add($textPass)

    # "Suggest" (spec 7.1): four random words. They are shown once in a message, so that
    # the person can note them, and then only masked.
    $buttonSuggest = New-Object System.Windows.Forms.Button -Property @{ Text = 'Suggest'; Location = New-Object System.Drawing.Point(410,251); Size = New-Object System.Drawing.Size(90,30) }
    Style-Button -Button $buttonSuggest -Variant 'secondary'
    $buttonSuggest.Add_Click({
        $suggestion = New-ImpactPasswordSuggestion
        $textPass.Text = $suggestion
        [System.Windows.Forms.MessageBox]::Show("Suggested password:`n`n$suggestion`n`nWrite it down or remember it now; IMPACT does not show it again.", 'Suggested password', 'OK', 'Information') | Out-Null
    })
    $form.Controls.Add($buttonSuggest)

    # "Remember on this PC" (spec 7.8): the password is stored encrypted for the signed-in
    # Windows user (Save-ImpactRememberedPassword) and filled in, masked, next time. Only
    # shown where that protection exists (Windows).
    $canRemember = Test-ImpactPasswordRememberingAvailable
    $chkRemember = New-Object System.Windows.Forms.CheckBox -Property @{ Text = 'Remember on this PC'; Location = New-Object System.Drawing.Point(170,286); Size = New-Object System.Drawing.Size(330,22); Visible = $canRemember }
    Style-CheckBox -CheckBox $chkRemember
    $form.Controls.Add($chkRemember)
    # Pre-fill: the password entered before "Back", else the remembered one of this user.
    # The tick stays set while a password of this user is remembered.
    $remembered = $null
    if ($canRemember -and $textUser.Text) { $remembered = Get-ImpactRememberedPassword -UserName $textUser.Text }
    if ($State.Password) { $textPass.Text = [string]$State.Password }
    elseif ($remembered) { $textPass.Text = $remembered }
    if ($remembered) { $chkRemember.Checked = $true }

    $buttonOK = New-Object System.Windows.Forms.Button -Property @{ Text = 'Continue'; Location = New-Object System.Drawing.Point(170,322); Size = New-Object System.Drawing.Size(110,34) }
    Style-Button -Button $buttonOK -Variant 'primary'
    $form.Controls.Add($buttonOK)

    $buttonCancel = New-Object System.Windows.Forms.Button -Property @{ Text = 'Cancel'; Location = New-Object System.Drawing.Point(290,322); Size = New-Object System.Drawing.Size(110,34); DialogResult = [System.Windows.Forms.DialogResult]::Cancel }
    Style-Button -Button $buttonCancel -Variant 'secondary'
    $form.Controls.Add($buttonCancel)

    $form.AcceptButton = $buttonOK
    $form.CancelButton = $buttonCancel
    $form.Add_Shown({ $textUser.Focus() })

    # Filled by the Continue handler once everything is valid. A hashtable is used
    # because the handler runs in its own scope: a plain variable assigned there would
    # not be visible here after the dialog closes.
    $accepted = @{ UserName = $null; Reconnect = $null }

    # Spec 7.1: when this PC recorded a remote session, an extra choice reconnects to it.
    # It needs the key only (no password): the location and repository windows are
    # skipped, and the container manager finds the running container.
    $reconnectCandidates = @(Get-ImpactReconnectCandidates)
    if ($reconnectCandidates.Count -gt 0) {
        $form.Height += 44
        $reconnectText = if ($reconnectCandidates.Count -eq 1) { "Reconnect to $($reconnectCandidates[0].RepoFolder) on the workstation" } else { 'Reconnect to a session on the workstation' }
        $buttonReconnect = New-Object System.Windows.Forms.Button -Property @{ Text = $reconnectText; Location = New-Object System.Drawing.Point(170,366); Size = New-Object System.Drawing.Size(330,34) }
        Style-Button -Button $buttonReconnect -Variant 'secondary'
        $buttonReconnect.Add_Click({
            $pick = $reconnectCandidates[0]
            if ($reconnectCandidates.Count -gt 1) {
                $pickedText = Show-ImpactChoice -Title 'Reconnect' -Text 'Which session do you want to reconnect to?' -Choices @($reconnectCandidates | ForEach-Object { $_.Text })
                if (-not $pickedText) { return }
                $pick = @($reconnectCandidates | Where-Object { $_.Text -eq $pickedText })[0]
            }
            $accepted.Reconnect = $pick
            $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
            $form.Close()
        })
        $form.Controls.Add($buttonReconnect)
    }

    $buttonOK.Add_Click({
        # 1) Quick local checks (no network needed).
        $nameCheck = Resolve-GitHubUsernameInput -InputText $textUser.Text
        if ($nameCheck.Problem) {
            [System.Windows.Forms.MessageBox]::Show($nameCheck.Problem, 'Check your GitHub username', 'OK', 'Warning') | Out-Null
            [void]$textUser.Focus(); $textUser.SelectAll()
            return
        }
        $pwProblem = Get-RStudioPasswordProblem -Password $textPass.Text -UserName $nameCheck.UserName
        if ($pwProblem) {
            [System.Windows.Forms.MessageBox]::Show($pwProblem, 'Choose another RStudio password', 'OK', 'Warning') | Out-Null
            [void]$textPass.Focus(); $textPass.SelectAll()
            return
        }

        # 2) Ask GitHub whether this user exists. This now happens while the dialog is
        #    still open, so a typo can simply be corrected here. Before, the check ran
        #    after the dialog had closed, and any failure closed the whole application.
        $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
        $buttonOK.Enabled = $false
        try {
            $ghCheck = Test-GitHubUsername -UserName $nameCheck.UserName -Detailed
        } finally {
            $form.Cursor = [System.Windows.Forms.Cursors]::Default
            $buttonOK.Enabled = $true
        }

        if ($ghCheck.Status -eq 'Unknown') {
            # GitHub could not be asked (no network, proxy, too many checks from this
            # network). That does not mean the name is wrong, so let the user decide
            # instead of claiming the username does not exist.
            $answer = [System.Windows.Forms.MessageBox]::Show(
                "IMPACT could not check the username '$($nameCheck.UserName)' on GitHub:`n`n$($ghCheck.Message)`n`nContinue anyway with '$($nameCheck.UserName)'?`n`nChoose 'No' to correct the username or to try the check again.",
                'GitHub check not possible', 'YesNo', 'Warning')
            if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) {
                [void]$textUser.Focus()
                return
            }
            Write-Log "GitHub username '$($nameCheck.UserName)' could not be verified; user chose to continue." 'Warn'
        } elseif ($ghCheck.Status -ne 'Exists') {
            # NotFound or Organization: explain and keep the dialog open for a correction.
            [System.Windows.Forms.MessageBox]::Show($ghCheck.Message, 'Check your GitHub username', 'OK', 'Warning') | Out-Null
            [void]$textUser.Focus(); $textUser.SelectAll()
            return
        }

        $accepted.UserName = $nameCheck.UserName
        $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $form.Close()
    })

    $result = $form.ShowDialog()
    Write-Log "Credential dialog result: $result" 'Debug'
    if ($result -eq [System.Windows.Forms.DialogResult]::OK -and $accepted.Reconnect) {
        # Reconnect: the session's user, workstation and account; no password needed.
        $pick = $accepted.Reconnect
        $State.UserName = [string]$pick.UserName
        $State.RemoteUser = [string]$pick.Account
        $State.RemoteHostIp = [string]$pick.Address
        $State.RemoteHost = New-RemoteHostString -RemoteUser $State.RemoteUser -Address $State.RemoteHostIp
        $State.ContainerLocation = "REMOTE@$($State.RemoteHostIp)"
        $State.Metadata['ReconnectRepo'] = [string]$pick.RepoFolder
        Write-Log "Reconnecting to $($pick.Text) for $($State.UserName)." 'Info'
        return 'reconnect'
    }
    if ($result -ne [System.Windows.Forms.DialogResult]::OK -or -not $accepted.UserName) {
        if ($hadPreviousCredentials) {
            # Reached via "Back": keep the credentials that were already checked and
            # continue, which brings the user back to the location step.
            Write-Log 'Credential dialog closed without changes; keeping the previously entered credentials.' 'Info'
            return 'next'
        }
        Write-Log 'User cancelled the credential dialog.' 'Warn'
        return 'cancel'
    }

    $State.UserName = $accepted.UserName
    $State.Password = $textPass.Text
    # Remember the name for the next session (settings.json never holds the password).
    [void](Save-ImpactSettings -UserName $State.UserName)
    # The password: remembered encrypted when the box is ticked, forgotten when it is not.
    if ($canRemember) {
        if ($chkRemember.Checked) {
            [void](Save-ImpactRememberedPassword -UserName $State.UserName -Password $State.Password)
        } else {
            Remove-ImpactRememberedPassword
        }
    }

    Write-Log "Credentials collected for user $($State.UserName)" 'Info'
    return 'next'
}

# ══════════════════════════════════════════════════════════════════════════════
#  SSH agent + config helpers
# ══════════════════════════════════════════════════════════════════════════════
function Test-SshAgentHasKey {
    <#
    .SYNOPSIS Is the key already loaded in the ssh-agent? (pure logic, unit tested)
    .PARAMETER AgentList   The output of 'ssh-add -l': one line per key, in the form
                           '<bits> <fingerprint> <comment> (<type>)'.
    .PARAMETER Fingerprint The fingerprint of the IMPACT key ('SHA256:...'), read from the
                           key file with 'ssh-keygen -l -f'. May be empty.
    .PARAMETER KeyPath     The private key file.
    .NOTES    The comment that 'ssh-add -l' shows is the comment stored IN the key. For an
              IMPACT key that is 'IMPACT_<user>', not the file path, so a test on the path
              alone never matched and the key was added again on every start. The
              fingerprint is the reliable test; the path tests are kept for keys whose
              comment really is the file path (older key formats).
    #>
    param([string[]]$AgentList, [string]$Fingerprint, [string]$KeyPath)
    $text = (@($AgentList) | ForEach-Object { "$_" }) -join "`n"
    if (-not $text) { return $false }
    if ($Fingerprint -and $text -match "(?m)^\s*\d+\s+$([regex]::Escape($Fingerprint))(\s|$)") { return $true }
    if ($KeyPath) {
        if ($text -match [regex]::Escape($KeyPath)) { return $true }
        if ($text -match [regex]::Escape((Split-Path $KeyPath -Leaf).Replace('.','_'))) { return $true }
    }
    return $false
}

function Ensure-SshAgentRunning {
    param([string]$SshKeyPath)
    # The ssh-agent is OPTIONAL for IMPACT: IMPACT's own ssh and git calls pass the key file
    # directly (-i <key> -o IdentitiesOnly=yes), and Docker over ssh (which starts a plain
    # 'ssh' without -i) gets the key from the IMPACT entry in ~/.ssh/config (see
    # Ensure-SshConfigEntry). The IMPACT key has no passphrase. So this function only helps
    # when the agent can be used without fuss, and it must never stop or delay the
    # workflow (F66).
    Write-Log 'Checking the optional ssh-agent service (IMPACT also works without it).' 'Debug'

    # Get-Service only exists on Windows. Without this check the function threw on other
    # systems (and in the Linux test run) instead of simply skipping the optional agent.
    if (-not (Get-Command Get-Service -ErrorAction SilentlyContinue)) {
        Write-Log 'Get-Service is not available on this system; skipping the optional ssh-agent step.' 'Debug'
        return
    }
    $sshAgentService = $null
    try { $sshAgentService = Get-Service ssh-agent -ErrorAction SilentlyContinue } catch { $sshAgentService = $null }
    if (-not $sshAgentService) {
        Write-Log 'ssh-agent service not found on this system; skipping it (not needed).' 'Debug'
        return
    }

    if ($sshAgentService.Status -ne 'Running') {
        # F66: only try a normal (non-elevated) start. The old code then restarted itself
        # with "Run as administrator", so colleagues without admin rights got an unexplained
        # Windows permission (UAC) prompt on every launch, for a service IMPACT does not need.
        # Windows installs this service as 'Disabled', and only an administrator can change
        # that, so a failed start is normal and is only logged.
        try {
            Start-Service ssh-agent -ErrorAction Stop
            Write-Log 'ssh-agent service started (no elevation needed).' 'Info'
        } catch {
            Write-Log "The optional ssh-agent service is not running and could not be started without administrator rights ($($_.Exception.Message)). This is fine: IMPACT does not need the agent (it gives ssh the key file directly or through its ~/.ssh/config entry). (An administrator can enable it with: Get-Service ssh-agent | Set-Service -StartupType Automatic; Start-Service ssh-agent)" 'Info'
            return
        }
    }

    # Stale key cleanup. Note: this only finds agent entries whose comment is a file path
    # (keys in older formats). IMPACT keys are listed as 'IMPACT_<user>', so a deleted
    # IMPACT key is not found here. That is harmless: IMPACT always names its key file
    # (IdentitiesOnly), so ssh never offers an unrelated key from the agent.
    $sshAgentService = Get-Service ssh-agent -ErrorAction SilentlyContinue
    if ($sshAgentService -and $sshAgentService.Status -eq 'Running') {
        try {
            $loadedRaw = & ssh-add -l 2>&1
            if ($LASTEXITCODE -eq 0 -and $loadedRaw -notmatch 'no identities') {
                foreach ($kl in ($loadedRaw -split "`n")) {
                    $kl = $kl.Trim()
                    if (-not $kl) { continue }
                    if ($kl -match '^\d+\s+\S+\s+(.+?)\s+\(\S+\)$') {
                        $keyRef = $Matches[1].Trim()
                        $nativePath = $keyRef -replace '/', '\'
                        if ($nativePath.StartsWith('~')) { $nativePath = Join-Path $HOME $nativePath.Substring(2) }
                        if (($keyRef -match '^(/|[A-Za-z]:\\|~[/\\])') -and -not (Test-Path $nativePath)) {
                            Write-Log "Stale key in ssh-agent (file deleted): $keyRef" 'Warn'
                            $pubPath = "${nativePath}.pub"
                            if (Test-Path $pubPath) {
                                try { & ssh-add -d $pubPath 2>&1 | Out-Null; Write-Log "Removed stale key from agent: $keyRef" 'Info' } catch { }
                            } else {
                                Write-Log "Cannot auto-remove agent key (pub file also missing): $keyRef - consider running 'ssh-add -D' to clear all agent keys." 'Debug'
                            }
                        }
                    }
                }
            }
        } catch { Write-Log "Agent stale-key check failed: $($_.Exception.Message)" 'Debug' }
    }

    # Add key
    $sshAgentService = Get-Service ssh-agent -ErrorAction SilentlyContinue
    if ($sshAgentService -and $sshAgentService.Status -eq 'Running') {
        try {
            # Join the lines first: '-notmatch' on an ARRAY filters it instead of returning
            # true/false, so with several keys loaded the old check always "re-added" the key.
            $loadedKeys = (@(& ssh-add -l 2>&1) | ForEach-Object { "$_" }) -join "`n"
            # 'ssh-add -l' shows the comment stored in the key ('IMPACT_<user>'), not the
            # file path, so the path test alone never matched. Compare the key's fingerprint
            # (the second field of 'ssh-keygen -l -f <key>.pub') instead; see
            # Test-SshAgentHasKey. If the fingerprint cannot be read, the key is simply
            # added again, which is harmless (ssh-add replaces the same key).
            $fingerprint = $null
            $fingerprintSource = if (Test-Path -LiteralPath "$SshKeyPath.pub") { "$SshKeyPath.pub" } else { $SshKeyPath }
            $fingerprintRead = Invoke-ImpactSshKeygen -Arguments @('-l', '-f', $fingerprintSource)
            if ($fingerprintRead.ExitCode -eq 0) {
                $fingerprintLine = @($fingerprintRead.Output | Where-Object { $_ -match '^\s*\d+\s+\S+:\S+' }) | Select-Object -First 1
                if ($fingerprintLine) { $fingerprint = (([string]$fingerprintLine).Trim() -split '\s+')[1] }
            }
            if (-not (Test-SshAgentHasKey -AgentList $loadedKeys -Fingerprint $fingerprint -KeyPath $SshKeyPath)) {
                # Empty input on stdin: if ssh-add ever asked a question, it gets "no answer"
                # and stops instead of waiting for input in a hidden console. The exit code is
                # checked so a failure is not reported as success (F66).
                $addOut = @('' | & ssh-add $SshKeyPath 2>&1)
                if ($LASTEXITCODE -eq 0) {
                    Write-Log "SSH key added to ssh-agent: $SshKeyPath" 'Info'
                } else {
                    Write-Log "ssh-add could not add the key (exit $LASTEXITCODE): $((@($addOut) | ForEach-Object { "$_" }) -join ' '). Not a problem: IMPACT does not need the agent." 'Debug'
                }
            } else {
                Write-Log 'SSH key already loaded in ssh-agent.' 'Debug'
            }
        } catch { Write-Log "ssh-add failed: $($_.Exception.Message)" 'Debug' }
    } else {
        Write-Log 'ssh-agent service is not running; skipping ssh-add (not needed).' 'Debug'
    }
}

function Remove-SshConfigHostBlock {
    param(
        [string]$ConfigPath,
        [string]$HostPattern
    )
    Write-Log "Remove-SshConfigHostBlock called for HostPattern='$HostPattern' ConfigPath='$ConfigPath'" 'Debug'
    if (-not (Test-Path -LiteralPath $ConfigPath)) { return $false }

    # @(...): a config with a single line would otherwise be one string, and $lines[$i]
    # would then return single characters instead of lines.
    $lines = @(Get-Content -LiteralPath $ConfigPath -ErrorAction SilentlyContinue)
    if ($lines.Count -eq 0) { return $false }

    $resultLines = [System.Collections.Generic.List[string]]::new()
    # Blank and comment lines seen inside the block whose fate is not decided yet (F99).
    $pendingLines = [System.Collections.Generic.List[string]]::new()
    $inBlock = $false
    $removed = $false
    $hostEscaped = [regex]::Escape($HostPattern)

    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = [string]$lines[$i]

        if ($line -match "^\s*Host\s+$hostEscaped\s*`$") {
            $inBlock = $true
            $removed = $true
            $pendingLines.Clear()
            while ($resultLines.Count -gt 0 -and (
                $resultLines[$resultLines.Count - 1] -match '^\s*#.*IMPACT' -or
                [string]::IsNullOrWhiteSpace($resultLines[$resultLines.Count - 1])
            )) {
                $resultLines.RemoveAt($resultLines.Count - 1)
            }
            continue
        }

        if ($inBlock) {
            # F99: in ssh_config a Host block also ends at a 'Match' line, and an 'Include'
            # line written after our block is meant for the user's own settings. The old
            # code removed everything up to the next 'Host' line, so a user's Match section
            # or Include line placed after the IMPACT entry silently disappeared.
            if ($line -match '^\s*(Host|Match|Include)(\s|=)') {
                $inBlock = $false
                # Blank lines and comments directly in front of the next section belong to
                # that section (for example '# my GitHub settings' above 'Host github.com'),
                # so they are kept.
                foreach ($pl in $pendingLines) { $resultLines.Add($pl) }
                $pendingLines.Clear()
                $resultLines.Add($line)
            } elseif ([string]::IsNullOrWhiteSpace($line) -or $line -match '^\s*#') {
                $pendingLines.Add($line)
            } else {
                # A setting of the removed block: drop it, and with it any comment that
                # stood between its settings.
                $pendingLines.Clear()
            }
            continue
        }

        $resultLines.Add($line)
    }
    # Comments after the removed block at the end of the file are the user's; keep them.
    foreach ($pl in $pendingLines) { if (-not [string]::IsNullOrWhiteSpace($pl)) { $resultLines.Add($pl) } }

    if ($removed) {
        Set-Content -LiteralPath $ConfigPath -Value $resultLines -Encoding UTF8
        Write-Log "Removed SSH config Host block for '$HostPattern' from $ConfigPath" 'Info'
    } else {
        Write-Log "No matching Host block found for '$HostPattern'." 'Debug'
    }

    return $removed
}

function Backup-SshConfigFile {
    <#
    .SYNOPSIS Saves a copy of the ssh config before IMPACT changes lines the user wrote.
    .OUTPUTS  The path of the copy, or $null when no copy could be made.
    .NOTES    First choice is next to the file (config.impact-backup-<time>). If that fails
              (for example the .ssh folder does not allow new files), the copy goes to
              ~/.impact_gui/ssh-config-backups, the folder IMPACT also uses for its logs.
              A number is added when a copy with the same time already exists, so two
              changes in the same second never overwrite the first copy.
    #>
    param([Parameter(Mandatory)][string]$ConfigPath)
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $leaf = Split-Path -Leaf $ConfigPath
    $folders = @(
        (Split-Path -Parent $ConfigPath),
        (Join-Path (Join-Path $HOME '.impact_gui') 'ssh-config-backups')
    )
    foreach ($folder in $folders) {
        try {
            if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force -ErrorAction Stop | Out-Null }
            $destination = Join-Path $folder "$leaf.impact-backup-$stamp"
            $n = 2
            while (Test-Path -LiteralPath $destination) { $destination = Join-Path $folder "$leaf.impact-backup-$stamp-$n"; $n++ }
            Copy-Item -LiteralPath $ConfigPath -Destination $destination -ErrorAction Stop
            return $destination
        } catch {
            Write-Log "Could not save a copy of $ConfigPath in $folder ($($_.Exception.Message))." 'Debug'
        }
    }
    return $null
}

function Repair-SshConfigIdentityFileQuoting {
    <#
    .SYNOPSIS Puts double quotes around every unquoted IdentityFile path in the ssh config
              that contains a space, in ALL sections of the file.
    .OUTPUTS  [int] the number of lines that were repaired.
    .NOTES    One unquoted path with a space (older IMPACT versions wrote
              'IdentityFile C:/Users/Max Mustermann/.ssh/...') makes OpenSSH reject the
              WHOLE file ("garbage at end of line"), so every ssh call fails: remote Docker,
              the GitHub key check and git push. Ensure-SshConfigEntry only looks at the
              section of the workstation that is being connected to, so an old entry for
              another IP (an earlier or mistyped address) stayed broken. This helper is
              called at the start of Ensure-SshConfigEntry and from Ensure-GitKeySetup, so
              it also runs for colleagues who only use LOCAL mode.
              - Sections written by IMPACT (marker comment '# IMPACT Docker GUI' above the
                Host line) are repaired directly. If a line the user wrote is repaired, a
                copy of the file is saved first; if no copy can be made, only IMPACT's own
                lines are repaired and the user is told how to fix the others.
              - Values that contain a quote, a '#' or a backslash before a space are left
                alone: newer OpenSSH versions read those as written (comment or escaped
                space), and adding quotes would change their meaning.
              - Never throws: the caller's workflow must not stop because of this repair.
    #>
    param([string]$ConfigPath)
    try {
        if (-not $ConfigPath) { $ConfigPath = Join-Path (Join-Path $HOME '.ssh') 'config' }
        if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) { return 0 }
        # @(...): a single-line file would otherwise be one string (see Remove-SshConfigHostBlock).
        $lines = @(Get-Content -LiteralPath $ConfigPath -ErrorAction SilentlyContinue)
        if ($lines.Count -eq 0) { return 0 }

        $repairs = [System.Collections.Generic.List[object]]::new()
        $inImpactSection = $false
        $lastNonEmptyLine = ''
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $line = [string]$lines[$i]
            if ($line -match '^\s*(Host|Match)(\s|=)') {
                # Same rule as Ensure-SshConfigEntry: the section is IMPACT's when the
                # marker comment is the last non-empty line above its Host line.
                $inImpactSection = ($lastNonEmptyLine -match '^\s*#.*IMPACT Docker GUI')
            } elseif ($line -match '^\s*Include(\s|=)') {
                $inImpactSection = $false
            } elseif ($line -match '^(\s*IdentityFile(?:\s*=\s*|\s+))(.*?)\s*$') {
                $prefix = $Matches[1]
                $value = $Matches[2]
                if ($value -match '\s') {
                    if ($value -match '["#]' -or $value -match '\\\s') {
                        Write-Log "Line $($i + 1) of $ConfigPath has an IdentityFile value with a space that IMPACT does not change automatically: $value" 'Debug'
                    } else {
                        $repairs.Add([pscustomobject]@{ Index = $i; NewLine = "$prefix`"$value`""; Ours = $inImpactSection; Value = $value })
                    }
                }
            }
            if (-not [string]::IsNullOrWhiteSpace($line)) { $lastNonEmptyLine = $line }
        }
        if ($repairs.Count -eq 0) { return 0 }

        $userRepairs = @($repairs | Where-Object { -not $_.Ours })
        if ($userRepairs.Count -gt 0) {
            $backupPath = Backup-SshConfigFile -ConfigPath $ConfigPath
            if ($backupPath) {
                Write-Log "Your ssh config $ConfigPath has IdentityFile paths with a space but without quotes, which makes ssh reject the whole file. IMPACT adds the quotes; a copy of the previous file was saved as $backupPath." 'Warn'
            } else {
                foreach ($r in $userRepairs) {
                    Write-Log "Line $($r.Index + 1) of $ConfigPath ('IdentityFile $($r.Value)') needs double quotes around the path, otherwise ssh rejects the whole file and remote Docker and git fail. IMPACT could not save a copy of the file, so it does not change your line. Please open the file in a text editor and change the line to: IdentityFile `"$($r.Value)`"" 'Error'
                }
                $repairs = [System.Collections.Generic.List[object]]::new([object[]]@($repairs | Where-Object { $_.Ours }))
                if ($repairs.Count -eq 0) { return 0 }
            }
        }

        foreach ($r in $repairs) { $lines[$r.Index] = $r.NewLine }
        Set-Content -LiteralPath $ConfigPath -Value $lines -Encoding UTF8 -ErrorAction Stop
        foreach ($r in $repairs) {
            Write-Log "Added quotes around the IdentityFile path on line $($r.Index + 1) of $ConfigPath ($($r.Value)); without them ssh rejects the whole file." 'Warn'
        }
        return $repairs.Count
    } catch {
        Write-Log "Could not check or repair the IdentityFile lines in the ssh config ($($_.Exception.Message))." 'Warn'
        return 0
    }
}

function Ensure-SshConfigEntry {
    param(
        [string]$RemoteHostIp,
        [string]$RemoteUser,
        [string]$IdentityFile,
        # The ssh config file to update. Normally empty, which means the user's own
        # ~/.ssh/config. Tests pass a temporary file here so they never touch the real one.
        [string]$ConfigPath
    )

    if (-not $RemoteHostIp -or -not $RemoteUser -or -not $IdentityFile) {
        Write-Log 'Ensure-SshConfigEntry: missing parameters, skipping.' 'Debug'
        return
    }

    # Note: PowerShell variable names ignore case, so $ConfigPath and $configPath below
    # are the same variable.
    if (-not $ConfigPath) { $ConfigPath = Join-Path (Join-Path $HOME '.ssh') 'config' }
    $sshDir = Split-Path -Parent $ConfigPath
    Write-Log "Ensure-SshConfigEntry: sshDir='$sshDir' configPath='$configPath' RemoteHostIp='$RemoteHostIp'" 'Debug'
    Write-Log "Ensuring SSH config entry for $RemoteHostIp in $configPath" 'Info'

    if (-not (Test-Path -LiteralPath $sshDir)) {
        New-Item -Path $sshDir -ItemType Directory -Force | Out-Null
    }

    # First repair unquoted IdentityFile paths with a space in EVERY section of the file,
    # not only in the section for this IP: a single broken line (for example from an old
    # entry for another workstation address) makes ssh reject the whole file, including the
    # entry written below. '$null =' keeps the returned count out of this function's output.
    $null = Repair-SshConfigIdentityFileQuoting -ConfigPath $configPath

    $identityNorm = $IdentityFile -replace '\\','/'

    if (Test-Path -LiteralPath $configPath) {
        $existingConfig = Get-Content -LiteralPath $configPath -Raw -ErrorAction SilentlyContinue
        if ($existingConfig -match "(?mi)^\s*Host\s+$([regex]::Escape($RemoteHostIp))\s*`$") {
            $configLines = $existingConfig -split "`n"
            $inBlock = $false
            $existingIdentityRaw = $null
            $existingUser = $null
            # F67: remember whether IMPACT wrote this block (its marker comment is the last
            # non-empty line above the Host line) or whether the user or an admin wrote it.
            $blockIsOurs = $false
            $lastLineBeforeBlock = ''
            foreach ($cl in $configLines) {
                $cl = $cl.TrimEnd("`r")
                if ($cl -match "^\s*Host\s+$([regex]::Escape($RemoteHostIp))\s*`$") {
                    $inBlock = $true
                    $blockIsOurs = ($lastLineBeforeBlock -match '^\s*#.*IMPACT Docker GUI')
                    continue
                }
                if ($inBlock) {
                    # Same block-end rule as Remove-SshConfigHostBlock (F99).
                    if ($cl -match '^\s*(Host|Match|Include)(\s|=)') { break }
                    # 'IdentityFile=value' is also valid ssh_config syntax.
                    if ($cl -match '^\s*IdentityFile(?:\s*=\s*|\s+)(.+)$') { $existingIdentityRaw = $Matches[1].Trim() }
                    if ($cl -match '^\s*User(?:\s*=\s*|\s+)(\S+)\s*$') { $existingUser = $Matches[1] }
                } elseif (-not [string]::IsNullOrWhiteSpace($cl)) {
                    $lastLineBeforeBlock = $cl
                }
            }
            $needsUpdate = $false
            # Version 2.1: the entry must name the person's own account. A block that still
            # names another account (the shared account of version 2.0) is corrected.
            if ($existingUser -and -not [string]::Equals($existingUser, $RemoteUser, [System.StringComparison]::Ordinal)) {
                Write-Log "SSH config for $RemoteHostIp names the account '$existingUser' instead of '$RemoteUser' - updating." 'Info'
                $needsUpdate = $true
            }
            if ($needsUpdate) {
                # The reason is logged above; the key checks below are not needed.
            } elseif ($existingIdentityRaw) {
                # F06 / B4-R1: IMPACT now writes the path in double quotes (see below), so
                # remove one pair of quotes before using the value. Without this, a quoted
                # path would never be found on disk and the entry would be rewritten on
                # every start.
                $isQuoted = ($existingIdentityRaw.Length -ge 2 -and $existingIdentityRaw.StartsWith('"') -and $existingIdentityRaw.EndsWith('"'))
                $existingIdentityFile = if ($isQuoted) { $existingIdentityRaw.Substring(1, $existingIdentityRaw.Length - 2) } else { $existingIdentityRaw }
                $existingNorm = $existingIdentityFile -replace '\\','/'
                # Expand '~' and '%d' (both mean the home folder in ssh_config), so an entry
                # written as ~/.ssh/id_ed25519_<user> (the form shown in the user guide) is
                # recognised as the same key instead of being rewritten on every start.
                $homeNorm = ($HOME -replace '\\','/').TrimEnd('/')
                if ($existingNorm -match '^~(/|$)') { $existingNorm = $homeNorm + $existingNorm.Substring(1) }
                elseif ($existingNorm -match '^%d(/|$)') { $existingNorm = $homeNorm + $existingNorm.Substring(2) }
                if (-not $isQuoted -and $existingIdentityFile -match '\s') {
                    # An unquoted path with a space (for example C:/Users/Max Mustermann/...)
                    # makes OpenSSH reject the WHOLE config file, so every ssh call fails.
                    # Earlier IMPACT versions wrote exactly that; repair it.
                    Write-Log "SSH config for $RemoteHostIp has an unquoted IdentityFile path with a space ($existingIdentityFile) - rewriting it with quotes." 'Warn'
                    $needsUpdate = $true
                } elseif (-not $existingNorm -or -not (Test-Path -LiteralPath $existingNorm)) {
                    Write-Log "SSH config for $RemoteHostIp points to deleted key: $existingIdentityFile - replacing entry." 'Warn'
                    $needsUpdate = $true
                } elseif ($existingNorm -ne $identityNorm) {
                    Write-Log "SSH config for $RemoteHostIp references different key ($existingIdentityFile vs $identityNorm) - updating." 'Info'
                    $needsUpdate = $true
                } elseif ($existingIdentityFile -match '\\') {
                    Write-Log "SSH config for $RemoteHostIp has backslashes in IdentityFile - fixing slash direction." 'Warn'
                    $needsUpdate = $true
                }
            } else {
                Write-Log "SSH config entry for $RemoteHostIp has no IdentityFile - replacing." 'Warn'
                $needsUpdate = $true
            }
            if (-not $needsUpdate) {
                Write-Log "SSH config already contains valid entry for Host $RemoteHostIp - skipping." 'Debug'
                return
            }
            if (-not $blockIsOurs) {
                # F67: this Host block was written by the user or an admin and may hold
                # settings IMPACT does not know about (Port, ProxyJump, ...). Keep a copy of
                # the whole file before the block is replaced, and say where it is
                # (Backup-SshConfigFile also tries a second folder). If no copy can be made,
                # the user's block is left alone. IMPACT's own ssh and git calls pass the key
                # directly, but Docker over ssh starts a plain 'ssh' and gets the IMPACT key
                # ONLY from this entry, so remote Docker can then fail: say so clearly and
                # explain the manual fix.
                $backupPath = Backup-SshConfigFile -ConfigPath $configPath
                if ($backupPath) {
                    Write-Log "Your own 'Host $RemoteHostIp' entry in $configPath is replaced by the IMPACT entry. A copy of the previous file was saved as $backupPath." 'Warn'
                } else {
                    Write-Log "Could not save a copy of $configPath, so IMPACT leaves your own 'Host $RemoteHostIp' entry unchanged. Remote Docker may fail, because Docker finds the IMPACT key only through this entry. To fix it, open $configPath in a text editor and make the 'Host $RemoteHostIp' section contain these lines (or delete the section and start IMPACT again): User $RemoteUser / IdentityFile `"$identityNorm`" / IdentitiesOnly yes" 'Error'
                    return
                }
            }
            # F38: '$null =' because Remove-SshConfigHostBlock returns $true/$false. Without
            # it that value became part of THIS function's output and then of the caller's
            # return value, so a cancelled remote preparation counted as success.
            $null = Remove-SshConfigHostBlock -ConfigPath $configPath -HostPattern $RemoteHostIp
        }
    }

    # F06 / B4-R1: the key path is written in double quotes. It is built from the Windows
    # profile folder, which can contain a space (C:/Users/Max Mustermann/...); unquoted,
    # OpenSSH stops reading the config ("garbage at end of line") and EVERY ssh call fails.
    $entry = @"

# IMPACT Docker GUI - auto-generated entry for remote workstation
Host $RemoteHostIp
    User $RemoteUser
    IdentityFile "$identityNorm"
    IdentitiesOnly yes
    StrictHostKeyChecking accept-new
    ConnectTimeout 10
"@

    try {
        Add-Content -LiteralPath $configPath -Value $entry -Encoding UTF8 -ErrorAction Stop
        Write-Log "SSH config entry added for Host $RemoteHostIp" 'Info'
    } catch { Write-Log "Failed to write SSH config: $($_.Exception.Message)" 'Warn' }
}

# ══════════════════════════════════════════════════════════════════════════════
#  Git key setup
# ══════════════════════════════════════════════════════════════════════════════
function Invoke-ImpactSshKeygen {
    <#
    .SYNOPSIS Runs ssh-keygen and returns [pscustomobject] @{ ExitCode; Output } (Output =
              the text lines ssh-keygen printed, errors included).
    .NOTES    - 'Standard' argument passing makes sure an EMPTY argument (the empty
                passphrase in -N '' or -P '') really reaches ssh-keygen. The old "Legacy"
                mode dropped it, so ssh-keygen took the next argument ('-q') as passphrase.
              - An empty line is sent on stdin. If ssh-keygen ever asks a question (for
                example "Overwrite (y/n)?"), it reads that empty line as "no" and stops,
                instead of waiting forever in a console window nobody looks at (F65).
              - All output is captured here, so it can never leak into the return value of
                the caller (which must be a plain $true/$false), and it can be shown to the
                user when something goes wrong.
              - ExitCode is -1 when ssh-keygen could not be started at all.
    #>
    param([string[]]$Arguments)
    $lines = @()
    $exitCode = -1
    try {
        $raw = @(& {
            $PSNativeCommandArgumentPassing = 'Standard'
            '' | & ssh-keygen @Arguments 2>&1
        })
        $exitCode = $LASTEXITCODE
        $lines = @($raw | ForEach-Object { "$_".TrimEnd() } | Where-Object { $_ })
    } catch {
        $lines = @("ssh-keygen could not be run: $($_.Exception.Message)")
        $exitCode = -1
    }
    return [pscustomobject]@{ ExitCode = $exitCode; Output = $lines }
}

function Initialize-ImpactSshKeyPair {
    <#
    .SYNOPSIS Makes sure the IMPACT key pair (<KeyPath> and <KeyPath>.pub) is complete and
              that the private key works WITHOUT a passphrase. Creates a new pair only when
              there is no private key. No dialogs, so it can be unit tested; the caller
              shows Message to the user when Success is $false.
    .OUTPUTS  [pscustomobject] @{ Success; Generated; Status; Message; Details }
              Status is one of:
                'Ready'             the existing pair is fine,
                'PublicKeyRebuilt'  the .pub file was missing and was rebuilt from the key,
                'PassphraseRemoved' an old key had the accidental passphrase '-q'; removed,
                'Unverified'        the pair exists but ssh-keygen could not check it,
                'Generated'         a new pair was created,
                'Encrypted'         the key has a passphrase IMPACT does not know (fails),
                'Unreadable'        the .pub is missing and cannot be rebuilt (fails),
                'GenerateFailed'    a new key could not be created (fails).
    #>
    param(
        [Parameter(Mandatory)][string]$KeyPath,
        [string]$Comment
    )
    $pubPath = "$KeyPath.pub"
    $keyDir  = Split-Path -Parent $KeyPath
    $keyLeaf = Split-Path -Leaf $KeyPath
    $newResult = {
        param([bool]$Ok, [bool]$Generated, [string]$Status, [string]$Message, [string]$Details)
        [pscustomobject]@{ Success = $Ok; Generated = $Generated; Status = $Status; Message = $Message; Details = $Details }
    }
    $newKeyAdvice = "IMPACT then creates a new key, which you must add to GitHub (https://github.com/settings/keys). For the remote workstation you will be asked for its password once."
    $encryptedMessage = "Your IMPACT SSH key is protected by a passphrase, so IMPACT cannot use it.`n`nKey file: $KeyPath`n`nHow to fix it (choose one):`n`n1. Remove the passphrase. The key itself stays the same, so nothing changes on GitHub. Open a terminal and run:`n     ssh-keygen -p -f `"$KeyPath`"`n   Type the current passphrase, then press Enter twice (empty new passphrase).`n`n2. Or rename or delete the two files $keyLeaf and $keyLeaf.pub in the folder $keyDir. $newKeyAdvice`n`nThen start IMPACT again."

    $privateExists = Test-Path -LiteralPath $KeyPath -PathType Leaf
    $publicExists  = Test-Path -LiteralPath $pubPath -PathType Leaf

    if ($privateExists) {
        # Read the public key back out of the private key. '-P ""' means: try the empty
        # passphrase only and never ask. This fails for a passphrase-protected key, which
        # would otherwise make ssh and ssh-add wait for a passphrase nobody can type in.
        $read = Invoke-ImpactSshKeygen -Arguments @('-y', '-P', '', '-f', $KeyPath)
        $status = 'Ready'
        if ($read.ExitCode -ne 0 -and ((@($read.Output) -join ' ') -match 'passphrase')) {
            # F14 leftover / B6a-R1: IMPACT versions run with PowerShell 7.0-7.2 created keys
            # with the passphrase '-q' by mistake (the empty -N '' argument was dropped).
            # Removing exactly that passphrase keeps the same key, so the copy on GitHub and
            # in the workstation's authorized_keys stays valid. A passphrase the user chose
            # is not touched (this command then simply fails).
            $fix = Invoke-ImpactSshKeygen -Arguments @('-p', '-P', '-q', '-N', '', '-f', $KeyPath)
            if ($fix.ExitCode -eq 0) {
                Write-Log "Removed the accidental passphrase ('-q', created by an older IMPACT version) from $KeyPath. The key itself is unchanged." 'Warn'
                $status = 'PassphraseRemoved'
                $read = Invoke-ImpactSshKeygen -Arguments @('-y', '-P', '', '-f', $KeyPath)
            }
        }
        $readText = (@($read.Output) -join ' ')
        if ($read.ExitCode -ne 0 -and $readText -match 'passphrase') {
            Write-Log "SSH key $KeyPath is protected by a passphrase: $readText" 'Error'
            return (& $newResult $false $false 'Encrypted' $encryptedMessage $readText)
        }
        $derivedPublicKey = @($read.Output | Where-Object { $_ -match '^(ssh-|ecdsa-|sk-)\S+\s+\S+' }) | Select-Object -First 1
        if ($publicExists) {
            if ($read.ExitCode -ne 0) {
                # Not a passphrase problem (ssh-keygen missing, unusual file permissions, ...).
                # Keep the previous behaviour and use the pair, but leave a trace in the log.
                Write-Log "Could not check the SSH key $KeyPath with ssh-keygen (exit $($read.ExitCode)): $readText. Using it anyway." 'Warn'
                $status = 'Unverified'
            }
            return (& $newResult $true $false $status '' $readText)
        }
        # F65: the private key exists but its .pub file is missing. Do NOT create a new key
        # (ssh-keygen would ask "Overwrite (y/n)?" in a hidden console, and a new key would
        # invalidate the one already registered on GitHub and on the workstation). Rebuild
        # the .pub from the private key instead.
        if ($read.ExitCode -ne 0 -or -not $derivedPublicKey) {
            Write-Log "Public key $pubPath is missing and could not be rebuilt: $readText" 'Error'
            $msg = "The IMPACT SSH key $KeyPath exists, but its public part ($keyLeaf.pub) is missing and could not be rebuilt from it.`n`nDetails: $readText`n`nTo fix it, rename or delete the file $keyLeaf in the folder $keyDir and start IMPACT again. $newKeyAdvice"
            return (& $newResult $false $false 'Unreadable' $msg $readText)
        }
        $publicLine = [string]$derivedPublicKey
        # Older ssh-keygen versions print the key without its comment; add it back so the
        # key is recognisable (IMPACT_<user>) on GitHub and in authorized_keys.
        if ($Comment -and @($publicLine -split '\s+').Count -lt 3) { $publicLine = "$publicLine $Comment" }
        try {
            Set-Content -LiteralPath $pubPath -Value $publicLine -Encoding ascii -ErrorAction Stop
        } catch {
            $msg = "The public part of your IMPACT SSH key ($pubPath) is missing and could not be written: $($_.Exception.Message)"
            return (& $newResult $false $false 'Unreadable' $msg $_.Exception.Message)
        }
        Write-Log "Rebuilt the missing public key $pubPath from the existing private key." 'Warn'
        if ($status -eq 'Ready') { $status = 'PublicKeyRebuilt' }
        return (& $newResult $true $false $status '' '')
    }

    # No private key: create a new pair.
    if ($publicExists) {
        # F65: a .pub file without its private key cannot be used; remove it so the new
        # pair is consistent.
        Write-Log "Removing $pubPath because its private key is missing; a new key pair will be created." 'Warn'
        Remove-Item -LiteralPath $pubPath -Force -ErrorAction SilentlyContinue
    }
    if ($keyDir -and -not (Test-Path -LiteralPath $keyDir)) {
        New-Item -Path $keyDir -ItemType Directory -Force | Out-Null
        Write-Log "Created .ssh directory at $keyDir" 'Info'
    }
    Write-Log "Generating SSH key at $KeyPath (comment=$Comment)" 'Info'
    $gen = Invoke-ImpactSshKeygen -Arguments @('-t', 'ed25519', '-C', $Comment, '-f', $KeyPath, '-N', '', '-q')
    $genText = (@($gen.Output) -join ' ')
    if ($gen.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $pubPath -PathType Leaf)) {
        Write-Log "SSH key generation failed (exit $($gen.ExitCode)): $genText" 'Error'
        $msg = "IMPACT could not create your SSH key at $KeyPath.`n`nDetails: $genText`n`nPlease check that you can create files in the folder $keyDir, then start IMPACT again."
        return (& $newResult $false $false 'GenerateFailed' $msg $genText)
    }
    # B6a-R1: make sure the new key really has no passphrase (see the PowerShell version
    # note in Test-PowerShellVersionSupported).
    $check = Invoke-ImpactSshKeygen -Arguments @('-y', '-P', '', '-f', $KeyPath)
    if ($check.ExitCode -ne 0) {
        $checkText = (@($check.Output) -join ' ')
        Write-Log "The new SSH key $KeyPath cannot be read without a passphrase: $checkText" 'Error'
        $msg = "IMPACT created a new SSH key at $KeyPath, but it cannot be used without a passphrase.`n`nDetails: $checkText`n`nPlease delete the two files $keyLeaf and $keyLeaf.pub in the folder $keyDir and start IMPACT again. If this happens again, please contact the IMPACT maintainer."
        return (& $newResult $false $true 'GenerateFailed' $msg $checkText)
    }
    return (& $newResult $true $true 'Generated' '' $genText)
}

function Get-GitHubSshAuthStatus {
    <#
    .SYNOPSIS Reads the answer of 'ssh -T git@github.com' (pure logic, unit tested).
    .OUTPUTS  [pscustomobject] @{ Status; Account } where Status is
                'Authenticated'  GitHub accepted the key (Account = the GitHub name of the
                                 account the key belongs to),
                'KeyUnusable'    ssh could not use the key file itself (for example "bad
                                 permissions" or "invalid format"), so GitHub never saw it,
                'NotRegistered'  GitHub refused the key: it is not added to a GitHub account,
                'HostKeyProblem' the github.com host key stored on this PC does not match,
                'Unreachable'    github.com could not be reached (offline, VPN, firewall),
                'Unknown'        anything else (for example a broken ~/.ssh/config).
    .PARAMETER KeyPath  Optional: the key that was tested. When given, 'KeyUnusable' is only
              reported when ssh's complaint names THIS key file, not another key that the
              user's own ~/.ssh/config adds (that one does not matter for IMPACT).
    .NOTES    GitHub never opens a shell, so even a SUCCESSFUL login ends with exit code 1
              and the text "Hi <name>! You've successfully authenticated, but GitHub does
              not provide shell access." Exit code 1 together with that text means "OK".
    #>
    param([string[]]$Output, [int]$ExitCode, [string]$KeyPath)
    $text = (@($Output) | ForEach-Object { "$_" }) -join "`n"
    $account = $null
    if ($text -match 'Hi ([^!\s]+)!') { $account = $Matches[1] }

    # When ssh cannot load the key file (on Windows mostly because other users may read it:
    # "UNPROTECTED PRIVATE KEY FILE!" / 'Load key "...": bad permissions'), it still ends
    # with "Permission denied (publickey)". Telling the user to add the key to GitHub would
    # then be wrong, and 'Check again' could never succeed. ssh names the file in
    # 'Load key "<file>": <reason>' and in "Permissions for '<file>' are too open".
    $keyUnusable = $false
    $keyLeaf = if ($KeyPath) { [System.IO.Path]::GetFileName(($KeyPath -replace '\\+', '/')) } else { $null }
    foreach ($m in [regex]::Matches($text, 'Load key "([^"]+)"\s*:|Permissions (?:\S+ )?for ''([^'']+)'' are too open')) {
        $complainedFile = if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value }
        $complainedLeaf = [System.IO.Path]::GetFileName(($complainedFile -replace '\\+', '/'))
        if (-not $keyLeaf -or $complainedLeaf -eq $keyLeaf) { $keyUnusable = $true }
    }

    $status = 'Unknown'
    if (($ExitCode -eq 1 -or $ExitCode -eq 0) -and $text -match 'successfully authenticated') {
        $status = 'Authenticated'
    } elseif ($keyUnusable) {
        $status = 'KeyUnusable'
    } elseif ($text -match 'Permission denied \(publickey') {
        $status = 'NotRegistered'
    } elseif ($text -match 'REMOTE HOST IDENTIFICATION HAS CHANGED|Host key verification failed') {
        $status = 'HostKeyProblem'
    } elseif ($text -match 'Could not resolve hostname|timed out|Connection refused|No route to host|Network is unreachable|Connection closed|Connection reset|kex_exchange_identification|connect to host') {
        $status = 'Unreachable'
    }
    return [pscustomobject]@{ Status = $status; Account = $account }
}

function Test-GitHubSshKeyAuth {
    <#
    .SYNOPSIS Asks GitHub whether it accepts the given private key (ssh -T git@github.com).
    .OUTPUTS  [pscustomobject] @{ Status; Account; Output; ExitCode } (Status: see
              Get-GitHubSshAuthStatus).
    .NOTES    Only this one key is offered (-i plus IdentitiesOnly=yes), as inside the
              container. BatchMode=yes: never ask for anything. accept-new: trust github.com
              on first contact, but refuse a host key that differs from a stored one.
              ConnectTimeout=10: do not hang when port 22 is blocked.
    #>
    param([Parameter(Mandatory)][string]$KeyPath)
    $sshArgs = @(
        '-T', '-n',
        '-i', $KeyPath,
        '-o', 'BatchMode=yes',
        '-o', 'IdentitiesOnly=yes',
        '-o', 'StrictHostKeyChecking=accept-new',
        '-o', 'ConnectTimeout=10',
        'git@github.com'
    )
    $out = @()
    $exitCode = -1
    try {
        $out = @(& ssh @sshArgs 2>&1 | ForEach-Object { "$_" })
        $exitCode = $LASTEXITCODE
    } catch {
        $out = @("ssh could not be run: $($_.Exception.Message)")
        $exitCode = -1
    }
    $parsed = Get-GitHubSshAuthStatus -Output $out -ExitCode $exitCode -KeyPath $KeyPath
    return [pscustomobject]@{ Status = $parsed.Status; Account = $parsed.Account; Output = $out; ExitCode = $exitCode }
}

function Show-GitHubKeyRegistrationDialog {
    <#
    .SYNOPSIS F68: explains that GitHub does not accept the IMPACT key yet, shows the public
              key and where to add it, and asks whether to check again or to continue.
    .OUTPUTS  'retry' or 'continue'.
    #>
    param([string]$PublicKey, [string]$UserName)
    $settingsUrl = 'https://github.com/settings/keys'
    try { $PublicKey | Set-Clipboard } catch { Write-Log 'Could not copy key to clipboard.' 'Debug' }

    $formRegister = New-Object System.Windows.Forms.Form -Property @{
        Text = 'Add your SSH key to GitHub'
        Size = New-Object System.Drawing.Size(820,470)
        FormBorderStyle = 'FixedDialog'
        MaximizeBox = $false
        MinimizeBox = $false
    }
    Set-FormCenterOnCurrentScreen -Form $formRegister
    Apply-ThemeToForm -Form $formRegister

    $labelRegisterTitle = New-Object System.Windows.Forms.Label -Property @{ Text = 'GitHub does not accept your IMPACT SSH key yet'; Location = New-Object System.Drawing.Point(24,16); Size = New-Object System.Drawing.Size(770,30) }
    Style-Label -Label $labelRegisterTitle -Style ([System.Drawing.FontStyle]::Bold)
    $formRegister.Controls.Add($labelRegisterTitle)

    $accountText = if ($UserName) { " as $UserName" } else { '' }
    $labelRegisterSteps = New-Object System.Windows.Forms.Label -Property @{
        Text = "Without it, git pull and push do not work (neither in RStudio's Git pane nor when IMPACT offers to commit after you stop a container).`n`n1. Click 'Open GitHub' (or open $settingsUrl in your browser) and sign in$accountText.`n2. Click 'New SSH key', paste the key shown below (it is already copied) and click 'Add SSH key'.`n3. Come back here and click 'Check again'."
        Location = New-Object System.Drawing.Point(24,52)
        Size = New-Object System.Drawing.Size(770,140)
    }
    Style-Label -Label $labelRegisterSteps
    $formRegister.Controls.Add($labelRegisterSteps)

    $textBoxRegisterKey = New-Object System.Windows.Forms.TextBox -Property @{
        Location = New-Object System.Drawing.Point(24,200)
        Size = New-Object System.Drawing.Size(770,150)
        Multiline = $true
        ScrollBars = 'Vertical'
        ReadOnly = $true
        Text = $PublicKey
        WordWrap = $true
    }
    Style-TextBox -TextBox $textBoxRegisterKey
    $textBoxRegisterKey.BackColor = $script:ThemePalette.Panel
    $textBoxRegisterKey.Font = New-Object System.Drawing.Font('Consolas', 10, [System.Drawing.FontStyle]::Regular)
    $formRegister.Controls.Add($textBoxRegisterKey)

    $buttonRegisterCopy = New-Object System.Windows.Forms.Button -Property @{ Text = 'Copy key'; Location = New-Object System.Drawing.Point(24,370); Size = New-Object System.Drawing.Size(120,36) }
    Style-Button -Button $buttonRegisterCopy -Variant 'secondary'
    $formRegister.Controls.Add($buttonRegisterCopy)
    $buttonRegisterCopy.Add_Click({
        try { $PublicKey | Set-Clipboard; $buttonRegisterCopy.Text = 'Copied!' } catch {
            [System.Windows.Forms.MessageBox]::Show('Could not copy the key. Please select the text and press Ctrl+C.', 'Copy failed', 'OK', 'Warning') | Out-Null
        }
    })

    $buttonRegisterOpen = New-Object System.Windows.Forms.Button -Property @{ Text = 'Open GitHub'; Location = New-Object System.Drawing.Point(154,370); Size = New-Object System.Drawing.Size(140,36) }
    Style-Button -Button $buttonRegisterOpen -Variant 'secondary'
    $formRegister.Controls.Add($buttonRegisterOpen)
    $buttonRegisterOpen.Add_Click({
        try { Start-Process $settingsUrl } catch {
            [System.Windows.Forms.MessageBox]::Show("Could not open the web browser. Please open this address yourself:`n`n$settingsUrl", 'Open GitHub', 'OK', 'Information') | Out-Null
        }
    })

    $buttonRegisterRetry = New-Object System.Windows.Forms.Button -Property @{ Text = 'Check again'; Location = New-Object System.Drawing.Point(474,370); Size = New-Object System.Drawing.Size(140,36); DialogResult = [System.Windows.Forms.DialogResult]::Retry }
    Style-Button -Button $buttonRegisterRetry -Variant 'primary'
    $formRegister.Controls.Add($buttonRegisterRetry)

    $buttonRegisterContinue = New-Object System.Windows.Forms.Button -Property @{ Text = 'Continue anyway'; Location = New-Object System.Drawing.Point(624,370); Size = New-Object System.Drawing.Size(170,36); DialogResult = [System.Windows.Forms.DialogResult]::Ignore }
    Style-Button -Button $buttonRegisterContinue -Variant 'secondary'
    $formRegister.Controls.Add($buttonRegisterContinue)

    $formRegister.AcceptButton = $buttonRegisterRetry
    $formRegister.CancelButton = $buttonRegisterContinue
    $dialogResult = $formRegister.ShowDialog()
    $formRegister.Dispose()
    if ($dialogResult -eq [System.Windows.Forms.DialogResult]::Retry) { return 'retry' }
    return 'continue'
}

function Confirm-GitHubKeyRegistered {
    <#
    .SYNOPSIS F68: checks that GitHub accepts the IMPACT key. When GitHub answers that the
              key is not registered, the user sees the key and where to add it, and can
              check again or continue. Never blocks the workflow: when GitHub cannot be
              reached (offline, port 22 blocked), the result is only written to the log.
    .OUTPUTS  The last status ('Authenticated', 'NotRegistered', 'KeyUnusable',
              'Unreachable', 'HostKeyProblem', 'Unknown'), or 'Skipped' in NonInteractive
              mode.
    .NOTES    The result is remembered for the session in $State.Metadata['GitHubKeyCheck']
              (key path + status). 'Back' in the location dialog runs the key setup again;
              without this memory every Back repeated the check (up to about 10 seconds
              when port 22 is blocked) and showed the key dialog again to a user who had
              already chosen 'Continue anyway'. A different key (another GitHub user name
              entered after Back) is checked again.
    #>
    param([pscustomobject]$State, [string]$KeyPath, [string]$PublicKey)
    if ($script:NonInteractive) {
        Write-Log 'NonInteractive: skipping the GitHub SSH key check.' 'Debug'
        return 'Skipped'
    }
    # Read the session memory carefully: under StrictMode, reading a property or key that
    # does not exist with dot notation throws (tests also pass a State without Metadata).
    $sessionMemory = $null
    if ($State -and $State.PSObject.Properties['Metadata'] -and $State.Metadata -is [System.Collections.IDictionary]) {
        $sessionMemory = $State.Metadata
        $previous = if ($sessionMemory.Contains('GitHubKeyCheck')) { $sessionMemory['GitHubKeyCheck'] } else { $null }
        if ($previous -is [System.Collections.IDictionary] -and $previous['KeyPath'] -eq $KeyPath -and $previous['Status']) {
            Write-Log "The GitHub SSH key check was already done in this session (result: $($previous['Status'])); not repeating it." 'Info'
            return [string]$previous['Status']
        }
    }
    while ($true) {
        Write-Host 'Checking that GitHub accepts your IMPACT SSH key...'
        $check = Test-GitHubSshKeyAuth -KeyPath $KeyPath
        $details = (@($check.Output) | Select-Object -Last 5) -join ' '
        if ($check.Status -eq 'Authenticated') {
            if ($check.Account -and $State.UserName -and $check.Account -ne $State.UserName) {
                # The key works, but it was added to another GitHub account than the one
                # entered in IMPACT. Pushing then works only if that account has access.
                Write-Log "GitHub accepts the IMPACT SSH key, but for the GitHub account '$($check.Account)', not '$($State.UserName)'." 'Warn'
            } else {
                Write-Log 'GitHub accepts the IMPACT SSH key.' 'Info'
            }
            if ($null -ne $sessionMemory) { $sessionMemory['GitHubKeyCheck'] = @{ KeyPath = $KeyPath; Status = 'Authenticated' } }
            return 'Authenticated'
        }
        if ($check.Status -ne 'NotRegistered') {
            # No dialog here: a blocked port 22 or a missing internet connection says
            # nothing about the key, and nagging on every start would only confuse.
            # 'if': Split-Path throws on an empty path, and this check must never stop the workflow.
            $keyLeaf = if ($KeyPath) { Split-Path -Leaf $KeyPath } else { 'the key file' }
            $userForIcacls = if ($env:USERNAME) { $env:USERNAME } else { '<your Windows user name>' }
            $hint = switch ($check.Status) {
                'Unreachable'    { 'github.com could not be reached on port 22 (no internet, VPN or firewall).' }
                'HostKeyProblem' { "The github.com host key stored on this PC does not match. If GitHub really changed its key, run 'ssh-keygen -R github.com' once." }
                # The key file itself cannot be used (see Get-GitHubSshAuthStatus). Adding it
                # to GitHub would not help, so the registration dialog is not shown.
                'KeyUnusable'    { "ssh could not use the key file $KeyPath itself, so GitHub never saw the key (adding it to GitHub does not help). On Windows this usually means that other users may read the file ('bad permissions'). To fix it, run in PowerShell: icacls `"$KeyPath`" /inheritance:r /grant:r `"$($userForIcacls):F`"  Or rename both files $keyLeaf and $keyLeaf.pub and start IMPACT again: it then creates a new key, which you add to GitHub (and the workstation asks for its password once)." }
                default          { 'Unexpected answer.' }
            }
            Write-Log "Could not check whether GitHub accepts the IMPACT SSH key: $hint Details: $details" 'Warn'
            if ($null -ne $sessionMemory) { $sessionMemory['GitHubKeyCheck'] = @{ KeyPath = $KeyPath; Status = [string]$check.Status } }
            return $check.Status
        }
        Write-Log "GitHub does not accept the IMPACT SSH key yet ($details)." 'Warn'
        $choice = Show-GitHubKeyRegistrationDialog -PublicKey $PublicKey -UserName $State.UserName
        if ($choice -ne 'retry') {
            Write-Log 'Continuing without the SSH key on GitHub: git pull and push will fail until the key is added at https://github.com/settings/keys.' 'Warn'
            # Remembered, so the dialog does not come back after 'Back' in this session.
            if ($null -ne $sessionMemory) { $sessionMemory['GitHubKeyCheck'] = @{ KeyPath = $KeyPath; Status = 'NotRegistered' } }
            return 'NotRegistered'
        }
    }
}

function Ensure-GitKeySetup {
    param([pscustomobject]$State)
    Write-Log 'Preparing SSH keys for GitHub integration' 'Info'

    if (-not $State.UserName) {
        Write-Log 'Username missing before SSH key setup.' 'Error'
        return $false
    }

    $sshDir = Join-Path $HOME '.ssh'
    $sshKeyPath = Join-Path $sshDir "id_ed25519_$($State.UserName)"
    $sshPublicKeyPath = "$sshKeyPath.pub"

    $State.Paths.SshPrivate = $sshKeyPath
    $State.Paths.SshPublic = $sshPublicKeyPath

    $privateKeyExists = Test-Path -LiteralPath $sshKeyPath
    $publicKeyExists = Test-Path -LiteralPath $sshPublicKeyPath
    Write-Log "Existing SSH key? private=$privateKeyExists, public=$publicKeyExists" 'Debug'

    # F65 / F14 / B6a-R1: one helper makes sure the pair is complete and usable without a
    # passphrase. It rebuilds a missing .pub file from the private key (instead of making
    # ssh-keygen ask "Overwrite?" in a hidden console), removes the accidental '-q'
    # passphrase of keys made by older versions, or creates a new pair. It captures all
    # ssh-keygen output, so nothing can hang or end up in this function's return value.
    $keyResult = Initialize-ImpactSshKeyPair -KeyPath $sshKeyPath -Comment "IMPACT_$($State.UserName)"
    if (-not $keyResult.Success) {
        Write-Log "SSH key setup failed ($($keyResult.Status)): $($keyResult.Details)" 'Error'
        # Without a message the app used to just close here (exit code 0, no explanation).
        if (-not $script:NonInteractive) {
            [System.Windows.Forms.MessageBox]::Show($keyResult.Message, 'SSH key problem', 'OK', 'Error') | Out-Null
        }
        return $false
    }

    # Repair unquoted IdentityFile paths with a space in ~/.ssh/config (written by older
    # IMPACT versions). One such line makes ssh reject the whole file, which breaks the
    # GitHub check below and the local git push. Done here (and not only in the remote
    # preparation) so it also runs for colleagues who only use LOCAL mode.
    $null = Repair-SshConfigIdentityFileQuoting

    if (-not $keyResult.Generated) {
        Write-Log "Using existing SSH key at $sshKeyPath" 'Info'
        $publicKey = Get-Content -LiteralPath $sshPublicKeyPath -ErrorAction Stop
        $State.Metadata.PublicKey = ($publicKey -join "`n")

        Write-Host "The following Public Key will be used:"
        Write-Host "----------------------------------------"
        Write-Host $publicKey
        Write-Host "----------------------------------------"
        Write-Host "If you cannot authenticate with GitHub, add this key in GitHub -> Settings -> SSH and GPG keys"

        # '$null =': only $true/$false may leave this function (the caller tests it).
        $null = Ensure-SshAgentRunning -SshKeyPath $sshKeyPath
        # F68: check that GitHub really accepts the key; offer help if it does not.
        $null = Confirm-GitHubKeyRegistered -State $State -KeyPath $sshKeyPath -PublicKey ($publicKey -join "`n")
        return $true
    }

    Write-Log "SSH key generated successfully at $sshKeyPath" 'Info'
    $publicKey = Get-Content $sshPublicKeyPath -ErrorAction Stop
    $State.Metadata.PublicKey = ($publicKey -join "`n")

    try { $publicKey | Set-Clipboard | Out-Null } catch { Write-Log 'Could not copy key to clipboard.' 'Warn' }

    if (-not $script:NonInteractive) {
        $message = "A new SSH public key has been generated.`n`nPath: $sshPublicKeyPath`n`nAdd this key to GitHub: Settings -> SSH and GPG keys -> New SSH key."
        [System.Windows.Forms.MessageBox]::Show($message, 'SSH Key Setup', 'OK', 'Information') | Out-Null

        $formKeyDisplay = New-Object System.Windows.Forms.Form -Property @{
            Text = 'SSH Public Key - GitHub Integration'
            Size = New-Object System.Drawing.Size(820,520)
            FormBorderStyle = 'FixedDialog'
            MaximizeBox = $false
            MinimizeBox = $false
        }
        Set-FormCenterOnCurrentScreen -Form $formKeyDisplay
        Apply-ThemeToForm -Form $formKeyDisplay

        $labelTitle = New-Object System.Windows.Forms.Label -Property @{ Text = 'SSH Public Key Generated'; Location = New-Object System.Drawing.Point(24,16); Size = New-Object System.Drawing.Size(780,36); TextAlign = 'MiddleCenter' }
        Style-Label -Label $labelTitle -Style ([System.Drawing.FontStyle]::Bold)
        $formKeyDisplay.Controls.Add($labelTitle)

        $labelKeyInstruction = New-Object System.Windows.Forms.Label -Property @{
            Text = "To enable GitHub integration, copy this SSH public key to your GitHub account:`n`nGitHub > Settings > SSH and GPG keys > New SSH key"
            Location = New-Object System.Drawing.Point(24,58)
            Size = New-Object System.Drawing.Size(780,64)
        }
        Style-Label -Label $labelKeyInstruction
        $formKeyDisplay.Controls.Add($labelKeyInstruction)

        $textBoxKey = New-Object System.Windows.Forms.TextBox -Property @{
            Location = New-Object System.Drawing.Point(24,132)
            Size = New-Object System.Drawing.Size(780,260)
            Multiline = $true
            ScrollBars = 'Vertical'
            ReadOnly = $true
            Font = New-Object System.Drawing.Font('Consolas', 10, [System.Drawing.FontStyle]::Regular)
            Text = $publicKey
            WordWrap = $false
            BorderStyle = 'FixedSingle'
        }
        Style-TextBox -TextBox $textBoxKey
        $textBoxKey.BackColor = $script:ThemePalette.Panel
        $textBoxKey.Font = New-Object System.Drawing.Font('Consolas', 10, [System.Drawing.FontStyle]::Regular)
        $formKeyDisplay.Controls.Add($textBoxKey)

        $formKeyDisplay.Add_Shown({ $textBoxKey.SelectAll(); $textBoxKey.Focus() })

        $buttonCopyKey = New-Object System.Windows.Forms.Button -Property @{ Text = 'Copy to Clipboard'; Location = New-Object System.Drawing.Point(520,412); Size = New-Object System.Drawing.Size(140,36) }
        Style-Button -Button $buttonCopyKey -Variant 'primary'
        $formKeyDisplay.Controls.Add($buttonCopyKey)
        $buttonCopyKey.Add_Click({
            try {
                $publicKey | Set-Clipboard | Out-Null
                $buttonCopyKey.Text = 'Copied!'
                $buttonCopyKey.BackColor = [System.Drawing.Color]::LightBlue
                $buttonCopyKey.Enabled = $false
                $script:CopyTimer = New-Object System.Windows.Forms.Timer
                $script:CopyTimer.Interval = 2000
                $script:CopyTimer.Add_Tick({
                    try {
                        if ($buttonCopyKey -and -not $buttonCopyKey.IsDisposed) { $buttonCopyKey.Text = 'Copy to Clipboard'; $buttonCopyKey.BackColor = [System.Drawing.Color]::LightGreen; $buttonCopyKey.Enabled = $true }
                        if ($script:CopyTimer -and -not $script:CopyTimer.Disposed) { $script:CopyTimer.Stop(); $script:CopyTimer.Dispose(); $script:CopyTimer = $null }
                    } catch { if ($script:CopyTimer) { try { $script:CopyTimer.Dispose() } catch { }; $script:CopyTimer = $null } }
                })
                $script:CopyTimer.Start()
            } catch {
                [System.Windows.Forms.MessageBox]::Show('Failed to copy to clipboard. Please select all text and copy manually using Ctrl+C.', 'Copy Failed', 'OK', 'Warning') | Out-Null
            }
        })

        $buttonCloseKey = New-Object System.Windows.Forms.Button -Property @{ Text = 'Close'; Location = New-Object System.Drawing.Point(670,412); Size = New-Object System.Drawing.Size(120,36); DialogResult = [System.Windows.Forms.DialogResult]::OK }
        Style-Button -Button $buttonCloseKey -Variant 'secondary'
        $formKeyDisplay.Controls.Add($buttonCloseKey)
        $buttonCloseKey.Add_Click({ $formKeyDisplay.DialogResult = [System.Windows.Forms.DialogResult]::OK; $formKeyDisplay.Close() })
        $formKeyDisplay.AcceptButton = $buttonCloseKey
        $formKeyDisplay.CancelButton = $buttonCloseKey
        $null = $formKeyDisplay.ShowDialog()
    }

    Write-Host "Public Key (copy this to GitHub):"
    Write-Host "----------------------------------------"
    Write-Host $publicKey
    Write-Host "----------------------------------------"

    $null = Ensure-SshAgentRunning -SshKeyPath $sshKeyPath
    # F68: the new key only works for git once it is added to GitHub. Check that now, so a
    # colleague who closed the key window without adding it is told so right away instead
    # of getting "Permission denied (publickey)" much later in RStudio.
    $null = Confirm-GitHubKeyRegistered -State $State -KeyPath $sshKeyPath -PublicKey ($publicKey -join "`n")
    return $true
}

# ══════════════════════════════════════════════════════════════════════════════
#  Location selection
# ══════════════════════════════════════════════════════════════════════════════
function Test-WorkstationIpAddress {
    <#
    .SYNOPSIS F23: is the text a normal IPv4 address: four numbers from 0 to 255 separated
              by dots (for example 192.168.1.100)? Pure logic, unit tested.
    .NOTES    [IPAddress]::TryParse alone is not enough: it also accepts '10.1' (read as
              10.0.0.1). Leading zeros ('010') are refused as well, because ssh reads such
              a number as octal (010 = 8) and would connect to a different machine.
              [0-9] instead of \d: in .NET, \d also matches non-ASCII digits.
    #>
    param([string]$Address)
    if ([string]::IsNullOrWhiteSpace($Address)) { return $false }
    $octet = '(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])'
    return ($Address -match "^$octet\.$octet\.$octet\.$octet\z")
}

function Get-DotEnvValue {
    <#
    .SYNOPSIS F100: returns the value of one NAME=value line from the lines of a .env file,
              or $null when the name is not there. Pure logic, unit tested.
    .NOTES    Understands 'export NAME=value', a value in "..." or '...', and a comment
              after the value ('WORKSTATION_IP=10.0.0.5  # lab PC'). As in other .env
              readers, '#' starts a comment only at the start of an unquoted value or
              after a space.
    #>
    param([string[]]$Lines, [string]$Name)
    $namePattern = [regex]::Escape($Name)
    foreach ($line in @($Lines)) {
        if ("$line" -match "^\s*(?:export\s+)?$namePattern\s*=(.*)$") {
            $value = $Matches[1].Trim()
            if ($value -match '^"([^"]*)"' -or $value -match "^'([^']*)'") { return $Matches[1].Trim() }
            return ($value -replace '(^|\s+)#.*$', '').Trim()
        }
    }
    return $null
}

# ══════════════════════════════════════════════════════════════════════════════
#  Files on the PC: ~/.impact_gui/settings.json
#  The last GitHub user name and, per workstation address, the account, the time
#  of the last use and the remembered ports. Never a password and never a key.
# ══════════════════════════════════════════════════════════════════════════════

# The format number of the files that these functions write. A file with a higher
# number was written by a newer version of IMPACT; it is read as empty and never
# overwritten, so that the newer version keeps its data.
$script:ImpactFileFormatVersion = 1

function Get-ImpactSettingsPath {
    <#
    .SYNOPSIS
        The path of the settings file: ~/.impact_gui/settings.json.
    .DESCRIPTION
        The environment variable IMPACT_SETTINGS_FILE replaces the path (the tests use
        it, so that they never touch the real file), in the same way as IMPACT_LOG_FILE
        does for the log.
    #>
    if ($env:IMPACT_SETTINGS_FILE) { return $env:IMPACT_SETTINGS_FILE }
    return (Join-Path (Join-Path $HOME '.impact_gui') 'settings.json')
}

function Invoke-WithImpactFileLock {
    <#
    .SYNOPSIS
        Runs a script block while this process holds the lock of a file.
    .DESCRIPTION
        The lock is a second file next to the data file, '<file>.lock', opened with
        FileShare.None: as long as one GUI window holds it, another window cannot open it
        and waits (every 100 ms, at most TimeoutMs). So two windows never read, change and
        write the same file at the same time. The lock file stays; it is empty.
        Returns the output of the script block. Throws when the lock cannot be taken in time.
    .PARAMETER Path
        The data file whose lock is taken.
    .PARAMETER Action
        The script block to run while the lock is held.
    .PARAMETER TimeoutMs
        How long to wait for the lock, in milliseconds (default 5000).
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][scriptblock]$Action,
        [int]$TimeoutMs = 5000
    )
    $folder = Split-Path -Parent $Path
    if ($folder -and -not (Test-Path -LiteralPath $folder)) {
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
    }
    $lockPath = "$Path.lock"
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    $lock = $null
    while (-not $lock) {
        try {
            $lock = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate,
                [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        } catch [System.IO.IOException] {
            # Another window holds the lock: wait a moment and try again, until the deadline.
            if ([DateTime]::UtcNow -ge $deadline) {
                throw "The file $Path is in use by another IMPACT window (no lock within $TimeoutMs ms)."
            }
            Start-Sleep -Milliseconds 100
        }
    }
    try {
        return (& $Action)
    } finally {
        $lock.Dispose()
    }
}

function Read-ImpactJsonFile {
    <#
    .SYNOPSIS
        Reads a JSON file of IMPACT on the PC and returns its content as a hashtable.
    .DESCRIPTION
        Returns $null when the file does not exist.
        A file that cannot be read as JSON, or that carries no usable format number, is
        set aside: it is renamed to '<file>.unreadable-<UTC time>' (kept for a look by the
        administrator) and $null is returned, so the caller starts with an empty file.
        A file with a higher format number than this version writes is left in place and
        $null is returned with a warning in the log; the result has the key
        'NewerFormat' = $true in that case, so that a caller does not overwrite it.
    .PARAMETER Path
        The JSON file.
    #>
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $data = $null
    try {
        $text = [System.IO.File]::ReadAllText($Path)
        $data = $text | ConvertFrom-Json -AsHashtable -ErrorAction Stop
    } catch {
        $data = $null
    }
    $version = 0
    if ($data -is [hashtable] -and $data.ContainsKey('FormatVersion')) {
        [void][int]::TryParse([string]$data['FormatVersion'], [ref]$version)
    }
    if ($version -gt $script:ImpactFileFormatVersion) {
        Write-Log "The file $Path was written by a newer version of IMPACT (format $version); it is not changed." 'Warn'
        return @{ NewerFormat = $true }
    }
    if ($version -lt 1) {
        $aside = '{0}.unreadable-{1}' -f $Path, [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ')
        try {
            Move-Item -LiteralPath $Path -Destination $aside -Force -ErrorAction Stop
            Write-Log "The file $Path could not be read; it was set aside as $aside and is replaced." 'Warn'
        } catch {
            Write-Log "The file $Path could not be read and could not be set aside: $($_.Exception.Message)" 'Warn'
        }
        return $null
    }
    return $data
}

function Write-ImpactJsonFile {
    <#
    .SYNOPSIS
        Writes a hashtable as a JSON file of IMPACT on the PC, in one step.
    .DESCRIPTION
        Sets the format number, writes the text to a temporary file in the same folder
        ('<file>.tmp-<random>') and then puts that file in the place of the old one. A
        reader therefore sees either the old or the new file, never a half-written one.
        The caller holds the lock (Invoke-WithImpactFileLock).
    .PARAMETER Path
        The JSON file.
    .PARAMETER Data
        The content.
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][hashtable]$Data
    )
    $Data['FormatVersion'] = $script:ImpactFileFormatVersion
    $json = $Data | ConvertTo-Json -Depth 6
    $temp = '{0}.tmp-{1}' -f $Path, ([guid]::NewGuid().ToString('N').Substring(0, 8))
    try {
        [System.IO.File]::WriteAllText($temp, $json, (New-Object System.Text.UTF8Encoding($false)))
        # The third argument: replace an existing file.
        [System.IO.File]::Move($temp, $Path, $true)
    } finally {
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
    }
}

function Get-ImpactSettings {
    <#
    .SYNOPSIS
        The content of the settings file, completed with defaults.
    .DESCRIPTION
        Returns a hashtable with:
          LastUserName   the GitHub user name of the last session ($null at first)
          Workstations   per workstation address a hashtable with Account, LastUsedUtc
                         (ISO 8601 text) and Ports (a list, filled by later versions)
          NewerFormat    $true when the file was written by a newer IMPACT version
        A missing or unreadable file gives the defaults (see Read-ImpactJsonFile).
        Never throws: any problem is logged and gives the defaults.
    #>
    $settings = @{ LastUserName = $null; Workstations = @{}; NewerFormat = $false }
    try {
        $data = Read-ImpactJsonFile -Path (Get-ImpactSettingsPath)
        if ($data -and $data['NewerFormat']) { $settings['NewerFormat'] = $true; return $settings }
        if ($data) {
            if ($data['LastUserName'] -is [string]) { $settings['LastUserName'] = $data['LastUserName'] }
            if ($data['Workstations'] -is [hashtable]) {
                foreach ($address in @($data['Workstations'].Keys)) {
                    $entry = $data['Workstations'][$address]
                    if ($entry -isnot [hashtable]) { continue }
                    $settings['Workstations'][$address] = @{
                        Account     = if ($entry['Account'] -is [string]) { $entry['Account'] } else { $null }
                        # ConvertFrom-Json turns a date text into a [datetime] by itself;
                        # both forms are kept as the same ISO 8601 text in UTC.
                        LastUsedUtc = if ($entry['LastUsedUtc'] -is [datetime]) { $entry['LastUsedUtc'].ToUniversalTime().ToString('o') }
                                      elseif ($entry['LastUsedUtc'] -is [string]) { $entry['LastUsedUtc'] } else { $null }
                        Ports       = @($entry['Ports'] | Where-Object { $_ -ne $null })
                    }
                }
            }
        }
    } catch {
        Write-Log "The settings file could not be read: $($_.Exception.Message)" 'Warn'
    }
    return $settings
}

function Save-ImpactSettings {
    <#
    .SYNOPSIS
        Stores the last GitHub user name and/or one workstation in the settings file.
    .DESCRIPTION
        Takes the lock, reads the file, changes only the values that are given, and writes
        the file in one step. Values of other workstations stay as they are.
        Returns $true when the file was written, $false otherwise (the reason is in the
        log). Never throws: the settings file is a convenience, and a problem with it must
        not stop a session.
    .PARAMETER UserName
        The GitHub user name to remember.
    .PARAMETER Address
        The workstation address; with -Account.
    .PARAMETER Account
        The account on that workstation.
    .EXAMPLE
        Save-ImpactSettings -UserName 'alice'
        Save-ImpactSettings -Address '192.0.2.10' -Account 'shared-account'
    #>
    param(
        [string]$UserName,
        [string]$Address,
        [string]$Account
    )
    # The values are copied into variables with their own names: the script block below
    # runs inside Invoke-WithImpactFileLock and finds them there through PowerShell's
    # scope rules (it has no parameters of its own).
    $settingsFile = Get-ImpactSettingsPath
    $newUserName  = $UserName
    $newAddress   = $Address
    $newAccount   = $Account
    try {
        return [bool](Invoke-WithImpactFileLock -Path $settingsFile -Action {
            $current = Get-ImpactSettings
            if ($current['NewerFormat']) {
                Write-Log "The settings file $settingsFile belongs to a newer version of IMPACT; nothing was saved." 'Warn'
                return $false
            }
            $data = @{ LastUserName = $current['LastUserName']; Workstations = $current['Workstations'] }
            if ($newUserName) { $data['LastUserName'] = $newUserName }
            if ($newAddress) {
                $entry = $data['Workstations'][$newAddress]
                if (-not $entry) { $entry = @{ Account = $null; LastUsedUtc = $null; Ports = @() } }
                if ($newAccount) { $entry['Account'] = $newAccount }
                $entry['LastUsedUtc'] = [DateTime]::UtcNow.ToString('o')
                $data['Workstations'][$newAddress] = $entry
            }
            Write-ImpactJsonFile -Path $settingsFile -Data $data
            return $true
        })
    } catch {
        Write-Log "The settings file $settingsFile could not be written: $($_.Exception.Message)" 'Warn'
        return $false
    }
}

# ══════════════════════════════════════════════════════════════════════════════
#  The site settings file of the workstation: /etc/impact/impact.conf (spec 6.2)
#  The GUI reads it by EXACTLY the rules of the workstation commands
#  (workstation/lib/impact-settings.sh: impact_kv_parse, impact_conf_check_value,
#  impact_conf_validate). Both readers are tested with the same cases in
#  tests/workstation/vectors/. The file is only read as text, never executed.
# ══════════════════════════════════════════════════════════════════════════════

# The keys of the site settings file, and the keys that may be missing.
$script:ImpactSiteSettingKeys = @(
    'IMPACT_CONF_VERSION', 'MIN_GUI_VERSION', 'ACCESS_MODE', 'REPO_BASE', 'MODEL_DIR',
    'SHARED_GROUP', 'SHARED_ROOTS', 'MIN_FREE_GB', 'PORT_MIN', 'PORT_MAX',
    'KNOWN_DIRECT_CONTAINERS', 'ADMIN_CONTACT', 'DEPUTY_CONTACT'
)
$script:ImpactSiteSettingOptionalKeys = @('KNOWN_DIRECT_CONTAINERS', 'DEPUTY_CONTACT')

function ConvertFrom-ImpactKeyValueBytes {
    <#
    .SYNOPSIS
        Reads the bytes of a KEY=value file (rules of impact_kv_parse).
    .DESCRIPTION
        Rules, the same as on the workstation:
          - UTF-8 text; a byte order mark at the very start is skipped. A zero byte or
            bytes that are no valid UTF-8 refuse the whole file.
          - A line ends with LF or CR LF; any other carriage return is an error.
          - Blanks are space and tab only (a form feed or a non-breaking space is an
            ordinary character).
          - Empty lines, lines of blanks and lines whose first character after blanks
            is '#' are skipped.
          - Every other line is KEY=value: KEY matches ^[A-Z][A-Z0-9_]*$, blanks around
            key and value are removed, the value is everything after the first '='
            (no quotes, no escapes, no variables, no comment at the end).
          - A key that appears twice is an error.
        Returns a hashtable: Values (an ordered dictionary, keys in file order) and
        Errors (a list of texts; empty when the file follows the rules).
    .PARAMETER Bytes
        The content of the file.
    #>
    param([AllowEmptyCollection()][byte[]]$Bytes = @())
    $values = [ordered]@{}
    $errors = [System.Collections.Generic.List[string]]::new()
    if ($Bytes -contains 0) {
        $errors.Add('The file contains a zero byte (NUL). The format allows plain text only: save the file again as UTF-8 text.')
        return @{ Values = $values; Errors = @($errors) }
    }
    try {
        # The second argument makes the decoder throw on bytes that are no valid UTF-8.
        $text = (New-Object System.Text.UTF8Encoding($false, $true)).GetString($Bytes)
    } catch {
        $errors.Add('The file is no valid UTF-8 text. Save it again with the encoding UTF-8.')
        return @{ Values = $values; Errors = @($errors) }
    }
    # The byte order mark (U+FEFF) is skipped at the very start only. Every comparison in
    # this reader looks at single characters (ordinal): .NET's StartsWith(string) and
    # PowerShell's -eq compare by language rules, which ignore invisible characters such
    # as U+FEFF or U+200B, so they would say yes where the workstation says no.
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    $blanks = [char[]]@([char]' ', [char]"`t")
    $lines = $text.Split([char]"`n")
    # A file that ends with a line feed has no line after it (bash 'read' sees none).
    $count = $lines.Count
    if ($count -gt 0 -and $lines[$count - 1] -eq '') { $count-- }
    for ($i = 0; $i -lt $count; $i++) {
        $number = $i + 1
        $line = $lines[$i]
        if ($line.Length -gt 0 -and $line[$line.Length - 1] -eq [char]13) { $line = $line.Substring(0, $line.Length - 1) }
        if ($line.IndexOf([char]13) -ge 0) {
            $errors.Add("Line $number contains a carriage return (CR) inside the line. A line must end with LF or with CR LF.")
            continue
        }
        $line = $line.Trim($blanks)
        if ($line.Length -eq 0 -or $line[0] -eq [char]'#') { continue }
        $equals = $line.IndexOf('=')
        if ($equals -lt 0) {
            $errors.Add("Line $number is neither a comment nor KEY=value.")
            continue
        }
        $key = $line.Substring(0, $equals).Trim($blanks)
        $value = $line.Substring($equals + 1).Trim($blanks)
        # -cmatch: case-sensitive; \z: the very end (in .NET, $ also matches before a final line feed).
        if ($key -cnotmatch '^[A-Z][A-Z0-9_]*\z') {
            $errors.Add("Line ${number}: the key is no valid key (upper-case letters, digits and _).")
            continue
        }
        if ($values.Contains($key)) {
            $errors.Add("Line ${number}: the key $key appears a second time.")
            continue
        }
        $values[$key] = $value
    }
    return @{ Values = $values; Errors = @($errors) }
}

function Test-ImpactAbsolutePath {
    <#
    .SYNOPSIS
        An absolute path of letters, digits and . _ / - only, at most 255 characters,
        without '/' at the end, without '//', '.' or '..' parts (impact_valid_abs_path).
    #>
    param([AllowNull()][AllowEmptyString()][string]$Path)
    if ($Path -cnotmatch '^/[A-Za-z0-9._/-]+\z') { return $false }
    if ($Path.Length -gt 255) { return $false }
    if ($Path[$Path.Length - 1] -eq [char]'/' -or $Path.Contains('//')) { return $false }
    $withSlash = "$Path/"
    return -not ($withSlash.Contains('/./') -or $withSlash.Contains('/../'))
}

function Test-ImpactPathIsBelow {
    <#
    .SYNOPSIS
        $true when Child lies inside Parent (impact_path_is_below of the workstation).
    #>
    param([string]$Child, [string]$Parent)
    if (-not ($Child.StartsWith('/', [System.StringComparison]::Ordinal) -and $Parent.StartsWith('/', [System.StringComparison]::Ordinal))) { return $false }
    foreach ($p in @($Child, $Parent)) {
        if ("$p/".Contains('/./') -or "$p/".Contains('/../') -or $p.Contains('//')) { return $false }
    }
    if ($Parent -eq '/') { return ($Child -ne '/') }
    $Parent = $Parent.TrimEnd('/')
    return $Child.StartsWith("$Parent/", [System.StringComparison]::Ordinal)
}

function Test-ImpactContactText {
    <#
    .SYNOPSIS
        A name for "contact the administrator" messages (impact_valid_contact): 1 to 80
        characters (Unicode code points), no control characters, no invisible format
        characters (zero-width and direction marks, soft hyphen, byte order mark, tags),
        and no space of any kind at the start or the end.
    #>
    param([AllowNull()][AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return $false }
    $codes = @()
    foreach ($rune in $Text.EnumerateRunes()) { $codes += $rune.Value }
    # A lone half of a surrogate pair is no character; EnumerateRunes gives U+FFFD for it.
    if ($Text.Contains([string][char]0xFFFD) -eq $false -and ($codes -contains 0xFFFD)) { return $false }
    if ($codes.Count -gt 80) { return $false }
    foreach ($c in $codes) {
        if ($c -le 0x1F -or ($c -ge 0x7F -and $c -le 0x9F) -or $c -eq 0x2028 -or $c -eq 0x2029 -or
            $c -eq 0xFFFE -or $c -eq 0xFFFF -or $c -eq 0xAD -or ($c -ge 0x600 -and $c -le 0x605) -or
            $c -eq 0x61C -or $c -eq 0x6DD -or $c -eq 0x70F -or $c -eq 0x890 -or $c -eq 0x891 -or
            $c -eq 0x8E2 -or $c -eq 0x180E -or ($c -ge 0x200B -and $c -le 0x200F) -or
            ($c -ge 0x202A -and $c -le 0x202E) -or ($c -ge 0x2060 -and $c -le 0x2064) -or
            ($c -ge 0x2066 -and $c -le 0x206F) -or $c -eq 0xFEFF -or ($c -ge 0xFFF9 -and $c -le 0xFFFB) -or
            $c -eq 0x110BD -or $c -eq 0x110CD -or ($c -ge 0x13430 -and $c -le 0x1343F) -or
            ($c -ge 0x1BCA0 -and $c -le 0x1BCA3) -or ($c -ge 0x1D173 -and $c -le 0x1D17A) -or
            $c -eq 0xE0001 -or ($c -ge 0xE0020 -and $c -le 0xE007F)) {
            return $false
        }
    }
    $isSpace = {
        param($c)
        $c -eq 0x20 -or $c -eq 0xA0 -or $c -eq 0x1680 -or ($c -ge 0x2000 -and $c -le 0x200A) -or
        $c -eq 0x202F -or $c -eq 0x205F -or $c -eq 0x3000
    }
    if ((& $isSpace $codes[0]) -or (& $isSpace $codes[-1])) { return $false }
    return $true
}

function Test-ImpactSiteSettingValue {
    <#
    .SYNOPSIS
        Checks one value of the site settings file (rules of impact_conf_check_value).
    .DESCRIPTION
        Returns a hashtable: Ok ($true or $false) and Reason (the text of the workstation
        commands for a refused value; empty when the value is fine).
    .PARAMETER Key
        One of the keys of the site settings file.
    .PARAMETER Value
        The value as the line reader returns it (without blanks at both ends).
    #>
    param([string]$Key, [AllowNull()][AllowEmptyString()][string]$Value)
    if ($null -eq $Value) { $Value = '' }
    # Ordinal comparison of two texts (see ConvertFrom-ImpactKeyValueBytes for why).
    $same = { param($a, $b) [string]::Equals($a, $b, [System.StringComparison]::Ordinal) }
    $part = '(0|[1-9][0-9]{0,4})'
    $wholeNumber = {
        param($text, $low, $high)
        if ($text -cnotmatch '^(0|[1-9][0-9]{0,8})\z') { return $false }
        $n = [long]$text
        return ($n -ge $low -and $n -le $high)
    }
    switch -CaseSensitive ($Key) {
        'IMPACT_CONF_VERSION' {
            if (& $same $Value '1') { return @{ Ok = $true; Reason = '' } }
            return @{ Ok = $false; Reason = 'this version of the GUI understands format version 1 only' }
        }
        'MIN_GUI_VERSION' {
            if ($Value -cmatch "^$part\.$part\.$part\z") { return @{ Ok = $true; Reason = '' } }
            return @{ Ok = $false; Reason = 'expected three numbers with dots, for example 2.1.0, each with one to five digits and without a leading zero' }
        }
        'ACCESS_MODE' {
            if ((& $same $Value 'tunnel') -or (& $same $Value 'direct')) { return @{ Ok = $true; Reason = '' } }
            return @{ Ok = $false; Reason = 'expected tunnel or direct' }
        }
        'REPO_BASE' {
            $ok = $Value -cmatch '^[A-Za-z0-9._/%-]+\z'
            if ($ok -and $Value.Contains('%h')) {
                $ok = ((& $same $Value '%h') -or $Value.StartsWith('%h/', [System.StringComparison]::Ordinal)) -and -not $Value.Substring(2).Contains('%h')
            }
            if ($ok) { $ok = -not $Value.Replace('%h', '').Replace('%u', '').Contains('%') }
            if ($ok) { $ok = Test-ImpactAbsolutePath -Path $Value.Replace('%h', '/home/example').Replace('%u', 'example') }
            if ($ok) { return @{ Ok = $true; Reason = '' } }
            return @{ Ok = $false; Reason = 'expected a path that is absolute after replacing %h (home folder) and %u (account name), made of letters, digits and . _ / - only, with %h at most once and only at the start, followed by / or the end, for example %h/Repositories' }
        }
        'MODEL_DIR' {
            if (Test-ImpactAbsolutePath -Path $Value) { return @{ Ok = $true; Reason = '' } }
            return @{ Ok = $false; Reason = 'expected an absolute path made of letters, digits and . _ / - only, without .. and without / at the end' }
        }
        'SHARED_GROUP' {
            if ($Value -cmatch '^[a-z][-a-z0-9_]{0,31}\z') { return @{ Ok = $true; Reason = '' } }
            return @{ Ok = $false; Reason = 'expected a group name: a lower-case letter, then up to 31 lower-case letters, digits, - or _' }
        }
        'SHARED_ROOTS' {
            $general = 'expected one or more absolute paths separated by commas, without spaces, each made of letters, digits and . _ / - only'
            if ($Value.Length -eq 0) { return @{ Ok = $false; Reason = $general } }
            # Split at every comma; an empty part (for example after a final comma) is refused below.
            $entries = $Value.Split(',')
            foreach ($entry in $entries) {
                if (-not (Test-ImpactAbsolutePath -Path $entry)) { return @{ Ok = $false; Reason = $general } }
            }
            foreach ($entry in $entries) {
                $same = 0
                foreach ($other in $entries) {
                    if ($entry -ceq $other) { $same++ }
                    elseif (Test-ImpactPathIsBelow -Child $entry -Parent $other) {
                        return @{ Ok = $false; Reason = "the storage root $entry lies inside the storage root $other; give separate folders" }
                    }
                }
                if ($same -gt 1) { return @{ Ok = $false; Reason = "the storage root $entry is listed twice" } }
                if (@('/media', '/mnt', '/opt', '/srv', '/lost+found') -ccontains $entry) {
                    return @{ Ok = $false; Reason = "the storage root $entry is a top folder of the system; give a folder on a storage disk, for example /mnt/disk_a/shared" }
                }
                foreach ($folder in @('/bin', '/boot', '/dev', '/etc', '/home', '/lib', '/lib32', '/lib64', '/libx32', '/proc', '/root', '/run', '/sbin', '/snap', '/sys', '/tmp', '/usr', '/var', '/opt/impact')) {
                    if ($entry -ceq $folder -or (Test-ImpactPathIsBelow -Child $entry -Parent $folder)) {
                        return @{ Ok = $false; Reason = "the storage root $entry is the system or home folder $folder or lies inside it; give a folder on a storage disk, for example /mnt/disk_a/shared" }
                    }
                }
            }
            return @{ Ok = $true; Reason = '' }
        }
        'MIN_FREE_GB' {
            if (& $wholeNumber $Value 0 100000) { return @{ Ok = $true; Reason = '' } }
            return @{ Ok = $false; Reason = 'expected a whole number from 0 to 100000' }
        }
        { $_ -ceq 'PORT_MIN' -or $_ -ceq 'PORT_MAX' } {
            if (& $wholeNumber $Value 1024 65535) { return @{ Ok = $true; Reason = '' } }
            return @{ Ok = $false; Reason = 'expected a port number from 1024 to 65535' }
        }
        'KNOWN_DIRECT_CONTAINERS' {
            if ($Value.Length -eq 0) { return @{ Ok = $true; Reason = '' } }
            foreach ($entry in $Value.Split(',')) {
                if ($entry -cnotmatch '^[A-Za-z0-9_.*?-]{1,128}\z' -or $entry -cnotmatch '[A-Za-z0-9_.-]') {
                    return @{ Ok = $false; Reason = 'expected nothing, or container name patterns separated by commas, made of letters, digits and _ . - * ? only, each with at least one letter, digit or _ . - (a pattern of wildcards only would accept every container)' }
                }
            }
            return @{ Ok = $true; Reason = '' }
        }
        'ADMIN_CONTACT' {
            if (Test-ImpactContactText -Text $Value) { return @{ Ok = $true; Reason = '' } }
            return @{ Ok = $false; Reason = 'expected a text of 1 to 80 characters with at least one visible character, without control characters, without invisible format characters (zero-width or direction marks) and without a space at the start or the end' }
        }
        'DEPUTY_CONTACT' {
            if ($Value.Length -eq 0 -or (Test-ImpactContactText -Text $Value)) { return @{ Ok = $true; Reason = '' } }
            return @{ Ok = $false; Reason = 'expected nothing, or a text of at most 80 characters with at least one visible character, without control characters, without invisible format characters (zero-width or direction marks) and without a space at the start or the end' }
        }
    }
    return @{ Ok = $false; Reason = 'unknown key' }
}

function ConvertFrom-ImpactSiteSettings {
    <#
    .SYNOPSIS
        Reads the site settings file of the workstation from its bytes (rules of
        impact_conf_parse_file and impact_conf_validate).
    .DESCRIPTION
        Returns a hashtable:
          Settings  every known key with its value ('' for a missing optional key);
                    $null when the file breaks a rule
          Errors    texts for every broken rule (line rules, a missing required key, a
                    refused value, MODEL_DIR inside a storage root, the port range)
          Warnings  texts for unknown keys (they are ignored, as on the workstation)
    .PARAMETER Bytes
        The content of /etc/impact/impact.conf.
    #>
    param([AllowEmptyCollection()][byte[]]$Bytes = @())
    $parsed = ConvertFrom-ImpactKeyValueBytes -Bytes $Bytes
    $errors = [System.Collections.Generic.List[string]]::new()
    $warnings = [System.Collections.Generic.List[string]]::new()
    if ($parsed.Errors.Count -gt 0) {
        return @{ Settings = $null; Errors = @($parsed.Errors); Warnings = @() }
    }
    $values = @{}
    foreach ($key in $parsed.Values.Keys) {
        if ($script:ImpactSiteSettingKeys -ccontains $key) { $values[$key] = $parsed.Values[$key] }
        else { $warnings.Add("The key $key is unknown and is ignored.") }
    }
    foreach ($key in $script:ImpactSiteSettingKeys) {
        if (-not $values.ContainsKey($key)) {
            if ($script:ImpactSiteSettingOptionalKeys -cnotcontains $key) { $errors.Add("The required key $key is missing.") }
            continue
        }
        $check = Test-ImpactSiteSettingValue -Key $key -Value $values[$key]
        if (-not $check.Ok) { $errors.Add("$key has the value '$($values[$key])': $($check.Reason).") }
    }
    if ($values.ContainsKey('MODEL_DIR') -and $values.ContainsKey('SHARED_ROOTS') -and
        (Test-ImpactAbsolutePath -Path $values['MODEL_DIR']) -and (Test-ImpactSiteSettingValue -Key 'SHARED_ROOTS' -Value $values['SHARED_ROOTS']).Ok) {
        foreach ($root in $values['SHARED_ROOTS'].Split(',')) {
            if ($values['MODEL_DIR'] -ceq $root -or (Test-ImpactPathIsBelow -Child $values['MODEL_DIR'] -Parent $root)) {
                $errors.Add("MODEL_DIR ($($values['MODEL_DIR'])) lies inside the storage root $root; the model folder belongs outside the shared storage.")
            }
        }
    }
    if ($values.ContainsKey('PORT_MIN') -and $values.ContainsKey('PORT_MAX') -and
        (Test-ImpactSiteSettingValue -Key 'PORT_MIN' -Value $values['PORT_MIN']).Ok -and
        (Test-ImpactSiteSettingValue -Key 'PORT_MAX' -Value $values['PORT_MAX']).Ok) {
        $low = [int]$values['PORT_MIN']; $high = [int]$values['PORT_MAX']
        if ($low -gt $high) { $errors.Add("PORT_MIN ($low) is larger than PORT_MAX ($high).") }
        elseif ($high - $low + 1 -gt 200) { $errors.Add("The port range $low to $high has $($high - $low + 1) ports; at most 200 are allowed.") }
    }
    if ($errors.Count -gt 0) { return @{ Settings = $null; Errors = @($errors); Warnings = @($warnings) } }
    $settings = @{}
    foreach ($key in $script:ImpactSiteSettingKeys) { $settings[$key] = if ($values.ContainsKey($key)) { $values[$key] } else { '' } }
    return @{ Settings = $settings; Errors = @(); Warnings = @($warnings) }
}

# ══════════════════════════════════════════════════════════════════════════════
#  The site information of the workstation, read in ONE SSH call after the key
#  login (spec 6.2 and 7.1): the site settings file and the numbers of the account
# ══════════════════════════════════════════════════════════════════════════════

function Test-ImpactGuiVersionAllowed {
    <#
    .SYNOPSIS
        $true when this GUI's version is at least MIN_GUI_VERSION of the workstation.
    .PARAMETER GuiVersion
        The version of this GUI, for example 2.1.0.
    .PARAMETER MinGuiVersion
        MIN_GUI_VERSION from the site settings file (three numbers with dots).
    #>
    param([string]$GuiVersion, [string]$MinGuiVersion)
    $gui = $null; $min = $null
    if (-not [version]::TryParse($GuiVersion, [ref]$gui) -or -not [version]::TryParse($MinGuiVersion, [ref]$min)) { return $false }
    return ($gui -ge $min)
}

function Expand-ImpactRepoBase {
    <#
    .SYNOPSIS
        Replaces %h (the home folder) and %u (the account name) in REPO_BASE, as the
        workstation commands do (impact_expand_repo_base_template).
    .EXAMPLE
        Expand-ImpactRepoBase -Template '%h/Repositories' -HomeFolder '/home/alice' -Account 'alice'
        # -> '/home/alice/Repositories'
    #>
    param([string]$Template, [string]$HomeFolder, [string]$Account)
    return $Template.Replace('%h', $HomeFolder).Replace('%u', $Account)
}

function Get-ImpactAdminContactText {
    <#
    .SYNOPSIS
        The name for "contact the administrator" messages: ADMIN_CONTACT, and
        DEPUTY_CONTACT when it is set, from the site settings; a general text when the
        settings are not known (yet).
    #>
    param([hashtable]$SiteSettings)
    if ($SiteSettings -and $SiteSettings['ADMIN_CONTACT']) {
        if ($SiteSettings['DEPUTY_CONTACT']) { return "$($SiteSettings['ADMIN_CONTACT']) (or $($SiteSettings['DEPUTY_CONTACT']))" }
        return [string]$SiteSettings['ADMIN_CONTACT']
    }
    return 'the workstation administrator'
}

# The command of the one SSH call. Every part prints a marker line first, so the
# answer can be read even when the login prints extra lines (a message of the day).
# The settings file is sent as base64 text, so its bytes arrive unchanged and the
# GUI reads them by the same rules as the workstation (ConvertFrom-ImpactSiteSettings).
$script:ImpactSiteInfoCommand = "printf 'IMPACT_SITE_BEGIN\n'; " +
    "if [ -r /etc/impact/impact.conf ]; then printf 'CONF '; base64 -w0 /etc/impact/impact.conf; printf '\n'; " +
    "elif [ -e /etc/impact/impact.conf ]; then printf 'CONF_UNREADABLE\n'; else printf 'CONF_MISSING\n'; fi; " +
    "printf 'HOME %s\n' ""`$HOME""; printf 'USER %s\n' ""`$(id -un)""; printf 'UID %s\n' ""`$(id -u)""; " +
    "printf 'GIDS %s\n' ""`$(id -G)""; printf 'GROUPS %s\n' ""`$(id -Gn)""; printf 'IMPACT_SITE_END\n'"

function ConvertFrom-ImpactRemoteSiteInfo {
    <#
    .SYNOPSIS
        Reads the answer of the one SSH call (see $script:ImpactSiteInfoCommand).
    .DESCRIPTION
        Returns a hashtable:
          Ok          $true when the workstation is prepared for this GUI
          Problem     $null, or one of NoAnswer, ConfMissing, ConfUnreadable, ConfInvalid,
                      GuiTooOld, NotInSharedGroup
          Message     a text for the person (in English, as all GUI texts)
          Settings    the site settings (hashtable), when the file could be read
          Errors      the rule violations of the file (for the log and the message)
          Home, Account, Uid    the home folder, name and user number of the account
          SharedGid   the number of the group SHARED_GROUP
          Groups      the names of the account's groups
    .PARAMETER Lines
        The output lines of the SSH call.
    .PARAMETER GuiVersion
        The version of this GUI.
    #>
    param([AllowEmptyCollection()][string[]]$Lines = @(), [string]$GuiVersion)
    $result = @{ Ok = $false; Problem = $null; Message = $null; Settings = $null; Errors = @()
                 Home = $null; Account = $null; Uid = $null; SharedGid = $null; Groups = @() }
    $inside = $false; $seenEnd = $false
    $fields = @{}
    foreach ($raw in @($Lines)) {
        $line = "$raw".TrimEnd([char]13)
        if ([string]::Equals($line, 'IMPACT_SITE_BEGIN', [System.StringComparison]::Ordinal)) { $inside = $true; continue }
        if (-not $inside) { continue }
        if ([string]::Equals($line, 'IMPACT_SITE_END', [System.StringComparison]::Ordinal)) { $seenEnd = $true; break }
        $space = $line.IndexOf(' ')
        $name = if ($space -lt 0) { $line } else { $line.Substring(0, $space) }
        $fields[$name] = if ($space -lt 0) { '' } else { $line.Substring($space + 1) }
    }
    if (-not $seenEnd) {
        $result.Problem = 'NoAnswer'
        $result.Message = 'The workstation did not send the expected answer to the start-up check.'
        return $result
    }
    $result.Home = $fields['HOME']; $result.Account = $fields['USER']; $result.Uid = $fields['UID']
    $result.Groups = @(([string]$fields['GROUPS']).Split(' ', [System.StringSplitOptions]::RemoveEmptyEntries))
    $gids = @(([string]$fields['GIDS']).Split(' ', [System.StringSplitOptions]::RemoveEmptyEntries))
    if ($fields.ContainsKey('CONF_MISSING')) {
        $result.Problem = 'ConfMissing'
        $result.Message = 'This workstation is not prepared for IMPACT version 2.1: its settings file /etc/impact/impact.conf does not exist.'
        return $result
    }
    if ($fields.ContainsKey('CONF_UNREADABLE') -or -not $fields.ContainsKey('CONF')) {
        $result.Problem = 'ConfUnreadable'
        $result.Message = 'This workstation is not prepared for IMPACT version 2.1: its settings file /etc/impact/impact.conf cannot be read by your account.'
        return $result
    }
    try { $bytes = [Convert]::FromBase64String($fields['CONF']) } catch { $bytes = $null }
    if ($null -eq $bytes) {
        $result.Problem = 'ConfUnreadable'
        $result.Message = 'The settings file of the workstation arrived damaged. Please try again.'
        return $result
    }
    $parsed = ConvertFrom-ImpactSiteSettings -Bytes $bytes
    if (-not $parsed.Settings) {
        $result.Problem = 'ConfInvalid'
        $result.Errors = @($parsed.Errors)
        $result.Message = "The settings file of the workstation (/etc/impact/impact.conf) does not follow its rules:`n  - " + ($parsed.Errors -join "`n  - ")
        return $result
    }
    $result.Settings = $parsed.Settings
    $contact = Get-ImpactAdminContactText -SiteSettings $parsed.Settings
    if (-not (Test-ImpactGuiVersionAllowed -GuiVersion $GuiVersion -MinGuiVersion $parsed.Settings['MIN_GUI_VERSION'])) {
        $result.Problem = 'GuiTooOld'
        $result.Message = "This workstation needs IMPACT version $($parsed.Settings['MIN_GUI_VERSION']) or newer; this is version $GuiVersion. Please install the new version (ask $contact)."
        return $result
    }
    $index = [array]::IndexOf([string[]]$result.Groups, [string]$parsed.Settings['SHARED_GROUP'])
    if ($index -lt 0 -or $index -ge $gids.Count) {
        $result.Problem = 'NotInSharedGroup'
        $result.Message = "Your workstation account '$($result.Account)' is not a member of the group '$($parsed.Settings['SHARED_GROUP'])', so it cannot use the shared storage. Please ask $contact to finish your enrolment."
        return $result
    }
    $result.SharedGid = $gids[$index]
    $result.Ok = $true
    return $result
}

function Get-ImpactRemoteSiteInfo {
    <#
    .SYNOPSIS
        Runs the one SSH call of the remote preparation and reads its answer.
    .PARAMETER SshArgs
        The ssh arguments up to and including the target (key, options, account@address).
    .PARAMETER GuiVersion
        The version of this GUI (default: from Get-BuildInfo).
    #>
    param([string[]]$SshArgs, [string]$GuiVersion)
    if (-not $GuiVersion) { $GuiVersion = (Get-BuildInfo).Version }
    $out = @()
    try { $out = @(& ssh @SshArgs $script:ImpactSiteInfoCommand 2>&1 | ForEach-Object { "$_" }) } catch { $out = @("$($_.Exception.Message)") }
    $info = ConvertFrom-ImpactRemoteSiteInfo -Lines $out -GuiVersion $GuiVersion
    if ($info.Problem -eq 'NoAnswer') { Write-Log "Start-up check of the workstation gave no answer: $($out -join ' | ')" 'Error' }
    return $info
}

function Move-ImpactKeyPairAside {
    <#
    .SYNOPSIS
        Renames the key pair <KeyPath> and <KeyPath>.pub to '<name>.old-<UTC time>', so a
        new pair can be created in their place. Nothing is deleted.
    .OUTPUTS
        One @{ From; To } per file that was moved.
    #>
    param(
        [Parameter(Mandatory)][string]$KeyPath,
        [string]$Stamp = ([DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ'))
    )
    $moved = @()
    foreach ($file in @($KeyPath, "$KeyPath.pub")) {
        if (Test-Path -LiteralPath $file) {
            $target = "$file.old-$Stamp"
            Move-Item -LiteralPath $file -Destination $target -ErrorAction Stop
            $moved += @{ From = $file; To = $target }
        }
    }
    return $moved
}

function Restore-ImpactKeyPair {
    <#
    .SYNOPSIS
        Undoes Move-ImpactKeyPairAside after a failed renewal: removes what was created at
        <KeyPath> since, and moves the old files back.
    #>
    param(
        [Parameter(Mandatory)][string]$KeyPath,
        [object[]]$Moved = @()
    )
    foreach ($file in @($KeyPath, "$KeyPath.pub")) {
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
    }
    foreach ($item in $Moved) { Move-Item -LiteralPath $item.To -Destination $item.From -Force -ErrorAction SilentlyContinue }
}

function Show-ImpactKeyRenewedDialog {
    <#
    .SYNOPSIS
        After "Renew key": the new public key with a copy button, and the step that is left
        for the workstation (the administrator enrols the new key).
    #>
    param([string]$PublicKey, [string[]]$OldFiles = @())
    if ($script:NonInteractive) { return }
    $oldText = if ($OldFiles.Count -gt 0) { "The old key files are kept on this PC as:`r`n  " + ($OldFiles -join "`r`n  ") + "`r`n`r`n" } else { '' }
    $text = "Your new key is ready on this PC. $($oldText)Step left for the workstation: the administrator must enrol the new public key for your workstation account; the old key no longer works there. Send the public key below to the administrator (for example by e-mail; it is not secret). Until then, IMPACT can start containers on this PC only.`r`n`r`nOn GitHub, delete your old IMPACT key (https://github.com/settings/keys) once the new one works."
    $form = New-Object System.Windows.Forms.Form -Property @{ Text = 'Key renewed'; Size = New-Object System.Drawing.Size(640, 450); FormBorderStyle = 'FixedDialog'; MaximizeBox = $false; MinimizeBox = $false }
    Set-FormCenterOnCurrentScreen -Form $form
    Apply-ThemeToForm -Form $form
    $label = New-Object System.Windows.Forms.TextBox -Property @{ Text = $text; Multiline = $true; ReadOnly = $true; BorderStyle = 'None'; Location = New-Object System.Drawing.Point(14, 12); Size = New-Object System.Drawing.Size(600, 200) }
    Style-TextBox -TextBox $label
    $form.Controls.Add($label)
    $keyBox = New-Object System.Windows.Forms.TextBox -Property @{ Text = $PublicKey; Multiline = $true; ReadOnly = $true; WordWrap = $true; Location = New-Object System.Drawing.Point(14, 220); Size = New-Object System.Drawing.Size(600, 110) }
    Style-TextBox -TextBox $keyBox
    $form.Controls.Add($keyBox)
    $copy = New-Object System.Windows.Forms.Button -Property @{ Text = 'Copy public key'; Location = New-Object System.Drawing.Point(14, 345); Size = New-Object System.Drawing.Size(160, 34) }
    Style-Button -Button $copy -Variant 'primary'
    $copy.Add_Click({ if ($PublicKey) { [System.Windows.Forms.Clipboard]::SetText($PublicKey) } })
    $form.Controls.Add($copy)
    $close = New-Object System.Windows.Forms.Button -Property @{ Text = 'Close'; Location = New-Object System.Drawing.Point(494, 345); Size = New-Object System.Drawing.Size(120, 34); DialogResult = [System.Windows.Forms.DialogResult]::OK }
    Style-Button -Button $close -Variant 'secondary'
    $form.Controls.Add($close)
    $form.AcceptButton = $close
    [void]$form.ShowDialog()
}

function Invoke-ImpactKeyRenewal {
    <#
    .SYNOPSIS
        "Renew key" (spec 7.1): creates a new key pair and guides through the two follow-up
        steps, GitHub and the administrator.
    .DESCRIPTION
        After a confirmation the old pair is renamed (Move-ImpactKeyPairAside), the old key
        is taken out of the ssh-agent, and the normal key setup (Ensure-GitKeySetup) creates
        the new pair and runs the GitHub step (show the key, check that GitHub accepts it).
        A last window shows the public key for the administrator. When the new pair cannot
        be created, the old pair is put back.
        Returns $true when a new key is in place. Always $false in NonInteractive mode.
    #>
    param([Parameter(Mandatory)][pscustomobject]$State)
    if ($script:NonInteractive) { return $false }
    $keyPath = $State.Paths.SshPrivate
    if (-not $keyPath) { $keyPath = Join-Path (Join-Path $HOME '.ssh') "id_ed25519_$($State.UserName)" }
    $question = "Renew key creates a new key pair for $($State.UserName) on this PC and replaces the current one.`n`nAfterwards:`n1. GitHub: add the new key (IMPACT shows it and checks it).`n2. Workstation: the administrator must enrol the new key for your account; until then the workstation refuses the new key.`n`nRunning containers keep working with the old key until they are stopped. Continue?"
    if ((Show-ImpactMessage -Text $question -Title 'Renew key' -Icon 'Warning' -Buttons 'YesNo') -ne 'Yes') { return $false }
    try {
        $moved = @(Move-ImpactKeyPairAside -KeyPath $keyPath)
    } catch {
        [void](Show-ImpactMessage -Text "The current key files could not be renamed, so no new key was created:`n$($_.Exception.Message)" -Title 'Renew key' -Icon 'Error')
        return $false
    }
    Write-Log "Key renewal: old key files set aside: $(@($moved | ForEach-Object { $_.To }) -join ', ')" 'Info'
    $oldPublic = @($moved | Where-Object { $_.From -like '*.pub' } | ForEach-Object { $_.To }) | Select-Object -First 1
    if ($oldPublic) { try { & ssh-add -d $oldPublic 2>$null | Out-Null } catch { } }
    $ok = $false
    try { $ok = [bool](Ensure-GitKeySetup -State $State) } catch { Write-Log "Key renewal failed: $($_.Exception.Message)" 'Error' }
    if (-not $ok -or -not (Test-Path -LiteralPath $keyPath)) {
        Restore-ImpactKeyPair -KeyPath $keyPath -Moved $moved
        [void](Show-ImpactMessage -Text 'The new key could not be created. The old key is back in place and works as before.' -Title 'Renew key' -Icon 'Error')
        return $false
    }
    Show-ImpactKeyRenewedDialog -PublicKey ([string]$State.Metadata.PublicKey) -OldFiles @($moved | ForEach-Object { $_.To })
    return $true
}

function Show-ImpactKeyNotEnrolledDialog {
    <#
    .SYNOPSIS
        Tells the person that the workstation account is not enrolled for this PC's key,
        shows the public key with a copy button, and names the next step.
    .DESCRIPTION
        Version 2.1 never sends a password to the workstation: the administrator enrols
        each person's public key (impact-add-user on the workstation). NonInteractive:
        only the log line.
    #>
    param([pscustomobject]$State, [string]$RemoteUser, [string]$RemoteIp)
    $publicKey = ''
    try { $publicKey = "$(Get-Content -LiteralPath $State.Paths.SshPublic -Raw -ErrorAction Stop)".Trim() } catch { $publicKey = '' }
    $text = "The workstation ($RemoteIp) did not accept the key of this PC for the account '$RemoteUser'.`r`n`r`n" +
            "This means one of these:`r`n" +
            "  - you are not enrolled on the workstation yet, or not with the key of this PC;`r`n" +
            "  - the account name is not '$RemoteUser' (the administrator tells you your account name; enter it in the box 'Workstation account').`r`n`r`n" +
            "Next step: send the public key below to the workstation administrator and ask to be enrolled with it. The public key is not secret; never send the file without '.pub'."
    Write-Log "Key not enrolled for '$RemoteUser' on $RemoteIp; the person was asked to send the public key $($State.Paths.SshPublic)." 'Warn'
    if ($script:NonInteractive) { return }
    $form = New-Object System.Windows.Forms.Form -Property @{ Text = 'Not enrolled on the workstation'; Size = New-Object System.Drawing.Size(640, 430); FormBorderStyle = 'FixedDialog'; MaximizeBox = $false }
    Set-FormCenterOnCurrentScreen -Form $form
    Apply-ThemeToForm -Form $form
    $label = New-Object System.Windows.Forms.TextBox -Property @{ Text = $text; Multiline = $true; ReadOnly = $true; BorderStyle = 'None'; Location = New-Object System.Drawing.Point(14, 12); Size = New-Object System.Drawing.Size(600, 180) }
    Style-TextBox -TextBox $label
    $form.Controls.Add($label)
    $keyBox = New-Object System.Windows.Forms.TextBox -Property @{ Text = $publicKey; Multiline = $true; ReadOnly = $true; WordWrap = $true; Location = New-Object System.Drawing.Point(14, 200); Size = New-Object System.Drawing.Size(600, 110) }
    Style-TextBox -TextBox $keyBox
    $form.Controls.Add($keyBox)
    $copy = New-Object System.Windows.Forms.Button -Property @{ Text = 'Copy public key'; Location = New-Object System.Drawing.Point(14, 325); Size = New-Object System.Drawing.Size(160, 34) }
    Style-Button -Button $copy -Variant 'primary'
    $copy.Add_Click({ if ($publicKey) { [System.Windows.Forms.Clipboard]::SetText($publicKey) } })
    $form.Controls.Add($copy)
    $close = New-Object System.Windows.Forms.Button -Property @{ Text = 'Close'; Location = New-Object System.Drawing.Point(494, 325); Size = New-Object System.Drawing.Size(120, 34); DialogResult = [System.Windows.Forms.DialogResult]::OK }
    Style-Button -Button $close -Variant 'secondary'
    $form.Controls.Add($close)
    $form.AcceptButton = $close
    [void]$form.ShowDialog()
    $form.Dispose()
}

# ══════════════════════════════════════════════════════════════════════════════
#  The SSH tunnel on the PC (spec 7.3 and 7.4)
#  A hidden ssh.exe forwards a port on this PC (127.0.0.1 only) to the port of the
#  person's container on the workstation (also 127.0.0.1 there). The browser opens
#  http://127.0.0.1:<PC port>/ (or a .localhost name for it).
#  The functions work on Windows and on Linux, so the real ssh flow can also be tested
#  on a Linux machine; the Windows tunnel tests run the same functions with ssh.exe.
# ══════════════════════════════════════════════════════════════════════════════

# Ports on the PC for REMOTE tunnels (spec 7.4).
$script:ImpactTunnelPortMin = 18787
$script:ImpactTunnelPortMax = 18799

function Get-ImpactTunnelsPath {
    <#
    .SYNOPSIS
        The file with the tunnel records: ~/.impact_gui/tunnels.json
        (IMPACT_TUNNELS_FILE replaces the path, for the tests).
    #>
    if ($env:IMPACT_TUNNELS_FILE) { return $env:IMPACT_TUNNELS_FILE }
    return (Join-Path (Join-Path $HOME '.impact_gui') 'tunnels.json')
}

function Get-ImpactSshExePath {
    <#
    .SYNOPSIS
        The full path of the ssh program for the tunnel, found once per call: on Windows
        the Windows OpenSSH folder first (System32\OpenSSH\ssh.exe), then the first ssh
        on the PATH. $null when there is none.
    #>
    if ($IsWindows -and $env:SystemRoot) {
        $windowsSsh = Join-Path $env:SystemRoot 'System32\OpenSSH\ssh.exe'
        if (Test-Path -LiteralPath $windowsSsh) { return $windowsSsh }
    }
    $cmd = Get-Command ssh -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return $null
}

function Get-ImpactTunnelForwardText {
    <#
    .SYNOPSIS
        The forward of a tunnel as ssh's -L argument: 127.0.0.1:<PC port>:127.0.0.1:<workstation port>.
        It is also the text that identifies the tunnel in the command line of its process.
    #>
    param([int]$PcPort, [int]$WorkstationPort)
    return "127.0.0.1:${PcPort}:127.0.0.1:$WorkstationPort"
}

function New-ImpactTunnelArgumentString {
    <#
    .SYNOPSIS
        The ONE argument string for the tunnel's ssh process (spec 7.3).
    .DESCRIPTION
          -N -T                      no command and no terminal on the workstation
          -F none                    no ssh configuration file of the person is read
          ExitOnForwardFailure=yes   end when the forward cannot be set up
          GatewayPorts=no            other computers cannot use the port on this PC
          BatchMode=yes              never ask a question (a hidden process cannot answer)
          IdentitiesOnly=yes         offer only the key given with -i
          StrictHostKeyChecking=accept-new   trust the workstation's key on first contact
          ConnectTimeout=10, ServerAliveInterval=15, ServerAliveCountMax=3
                                     notice a dead connection after about 45 seconds
          ForwardAgent=no, ForwardX11=no
          -i "<key file>" -E "<log file>"   in double quotes: paths can hold spaces
          -L <forward> <account>@<address>
        -p <port> is added only for an SSH port other than 22 (the tests use one).
    #>
    param(
        [Parameter(Mandatory)][string]$KeyFile,
        [Parameter(Mandatory)][string]$LogFile,
        [Parameter(Mandatory)][int]$PcPort,
        [Parameter(Mandatory)][int]$WorkstationPort,
        [Parameter(Mandatory)][string]$Account,
        [Parameter(Mandatory)][string]$Address,
        [int]$SshPort = 22
    )
    $parts = @('-N', '-T', '-F none',
        '-o ExitOnForwardFailure=yes -o GatewayPorts=no -o BatchMode=yes -o IdentitiesOnly=yes',
        '-o StrictHostKeyChecking=accept-new -o ConnectTimeout=10',
        '-o ServerAliveInterval=15 -o ServerAliveCountMax=3 -o ForwardAgent=no -o ForwardX11=no',
        ('-i "{0}"' -f $KeyFile), ('-E "{0}"' -f $LogFile))
    if ($SshPort -ne 22) { $parts += "-p $SshPort" }
    $parts += '-L ' + (Get-ImpactTunnelForwardText -PcPort $PcPort -WorkstationPort $WorkstationPort)
    $parts += "$Account@$Address"
    return ($parts -join ' ')
}

function Get-ImpactProcessIdentity {
    <#
    .SYNOPSIS
        What identifies a running process: computer name, process number, start time
        (UTC, ISO 8601), program path and command line. $null when the process does not run.
    .DESCRIPTION
        Windows: Get-Process and the CIM class Win32_Process (command line and path).
        Linux: Get-Process and /proc/<number>/cmdline and /proc/<number>/exe.
    #>
    param([int]$ProcessId)
    $process = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    if (-not $process) { return $null }
    $start = $null
    try { $start = $process.StartTime.ToUniversalTime().ToString('o') } catch { $start = $null }
    $path = $null; $commandLine = $null
    if ($IsWindows) {
        $cim = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId=$ProcessId" -ErrorAction SilentlyContinue
        if ($cim) { $path = $cim.ExecutablePath; $commandLine = $cim.CommandLine }
    } else {
        try { $path = [System.IO.File]::ResolveLinkTarget("/proc/$ProcessId/exe", $true).FullName } catch { $path = $null }
        try { $commandLine = ([System.IO.File]::ReadAllText("/proc/$ProcessId/cmdline")).Replace([char]0, ' ').Trim() } catch { $commandLine = $null }
    }
    return @{ ComputerName = [Environment]::MachineName; ProcessId = $ProcessId; StartTimeUtc = $start; Path = $path; CommandLine = $commandLine }
}

function Test-ImpactTunnelIsOurs {
    <#
    .SYNOPSIS
        $true only when a running process is the tunnel of a record (spec 7.3): computer
        name, process number, start time, program path and the forward text in its
        command line all match. Only such a process is ever ended.
    .PARAMETER Record
        A tunnel record (hashtable).
    .PARAMETER Identity
        The result of Get-ImpactProcessIdentity for the record's process number.
    #>
    param([hashtable]$Record, [hashtable]$Identity)
    if (-not $Record -or -not $Identity) { return $false }
    $ignoreCase = [System.StringComparison]::OrdinalIgnoreCase
    $pathCompare = if ($IsWindows) { $ignoreCase } else { [System.StringComparison]::Ordinal }
    if (-not [string]::Equals([string]$Record['ComputerName'], [string]$Identity['ComputerName'], $ignoreCase)) { return $false }
    if ([int]$Record['ProcessId'] -ne [int]$Identity['ProcessId']) { return $false }
    # ConvertFrom-Json (Read-ImpactJsonFile) turns the stored start time text back into a
    # [datetime]; it is turned into the same text form ('o') before the comparison.
    $recordStart = $Record['StartTimeUtc']
    if ($recordStart -is [datetime]) { $recordStart = $recordStart.ToUniversalTime().ToString('o') }
    if (-not $recordStart -or -not [string]::Equals([string]$recordStart, [string]$Identity['StartTimeUtc'], [System.StringComparison]::Ordinal)) { return $false }
    if (-not $Record['SshPath'] -or -not [string]::Equals([string]$Record['SshPath'], [string]$Identity['Path'], $pathCompare)) { return $false }
    $forward = Get-ImpactTunnelForwardText -PcPort ([int]$Record['PcPort']) -WorkstationPort ([int]$Record['WorkstationPort'])
    return ([string]$Identity['CommandLine']).Contains("-L $forward")
}

function Get-ImpactTunnelRecords {
    <#
    .SYNOPSIS
        The tunnel records of tunnels.json (a list of hashtables; empty when there is none).
    #>
    $data = $null
    try { $data = Read-ImpactJsonFile -Path (Get-ImpactTunnelsPath) } catch { $data = $null }
    if (-not $data -or $data['NewerFormat'] -or -not $data['Tunnels']) { return @() }
    return @($data['Tunnels'] | Where-Object { $_ -is [hashtable] })
}

function Get-ImpactReconnectCandidates {
    <#
    .SYNOPSIS
        The remote sessions of this PC that the first window offers to reconnect to
        (spec 7.1): tunnel records of this computer that name the GitHub user, the
        repository folder, the workstation address and the account. One entry per session.
    .OUTPUTS
        @(@{ UserName; RepoFolder; Address; Account; Text })
    #>
    $seen = @{}
    $candidates = @()
    foreach ($record in @(Get-ImpactTunnelRecords)) {
        if ([string]$record['ComputerName'] -ne [Environment]::MachineName) { continue }
        $userName = [string]$record['UserName']; $folder = [string]$record['RepoFolder']
        $address = [string]$record['Address']; $account = [string]$record['Account']
        if (-not ($userName -and $folder -and $address -and $account)) { continue }
        $key = "$account@$address/$folder"
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $candidates += @{ UserName = $userName; RepoFolder = $folder; Address = $address; Account = $account; Text = "$folder ($account@$address)" }
    }
    return $candidates
}

function Update-ImpactTunnelRecords {
    <#
    .SYNOPSIS
        Changes tunnels.json under its lock: removes the record of PcPort (when given)
        and adds Add (when given). Returns $true when the file was written.
    #>
    param([int]$RemovePcPort = 0, [hashtable]$Add)
    $tunnelsFile = Get-ImpactTunnelsPath
    $portToRemove = $RemovePcPort
    $recordToAdd = $Add
    try {
        return [bool](Invoke-WithImpactFileLock -Path $tunnelsFile -Action {
            $data = Read-ImpactJsonFile -Path $tunnelsFile
            if ($data -and $data['NewerFormat']) {
                Write-Log "The file $tunnelsFile belongs to a newer version of IMPACT; it is not changed." 'Warn'
                return $false
            }
            $list = @()
            if ($data -and $data['Tunnels']) { $list = @($data['Tunnels'] | Where-Object { $_ -is [hashtable] }) }
            $machine = [Environment]::MachineName
            if ($portToRemove) { $list = @($list | Where-Object { -not ([int]$_['PcPort'] -eq $portToRemove -and [string]::Equals([string]$_['ComputerName'], $machine, [System.StringComparison]::OrdinalIgnoreCase)) }) }
            if ($recordToAdd) { $list += , $recordToAdd }
            Write-ImpactJsonFile -Path $tunnelsFile -Data @{ Tunnels = @($list) }
            return $true
        })
    } catch {
        Write-Log "The file $tunnelsFile could not be written: $($_.Exception.Message)" 'Warn'
        return $false
    }
}

function Get-ImpactWindowsExcludedPortRanges {
    <#
    .SYNOPSIS
        The TCP port ranges that Windows has reserved ('netsh interface ipv4 show
        excludedportrange protocol=tcp'); a port in them cannot be opened. Empty on other
        systems or when netsh gives no answer. Each range is @{ Start; End }.
    .PARAMETER Lines
        The output of netsh (for the tests); without it, netsh is asked.
    #>
    param([string[]]$Lines)
    if (-not $PSBoundParameters.ContainsKey('Lines')) {
        if (-not $IsWindows) { return @() }
        try { $Lines = @(& netsh interface ipv4 show excludedportrange protocol=tcp 2>$null) } catch { return @() }
    }
    $ranges = @()
    foreach ($line in @($Lines)) {
        # A range line holds two numbers, sometimes followed by '*' (an administrator's range).
        if ("$line" -match '^\s*(\d{1,5})\s+(\d{1,5})\s*\*?\s*$') { $ranges += @{ Start = [int]$Matches[1]; End = [int]$Matches[2] } }
    }
    return $ranges
}

function Test-ImpactPcPortFree {
    <#
    .SYNOPSIS
        $true when no program listens on the TCP port on any address of this PC and the
        port is not in a range that Windows has reserved (spec 7.4).
    .PARAMETER ExcludedRanges
        The reserved ranges (Get-ImpactWindowsExcludedPortRanges); asked when not given.
    #>
    param([int]$Port, [object[]]$ExcludedRanges)
    if (-not $PSBoundParameters.ContainsKey('ExcludedRanges')) { $ExcludedRanges = @(Get-ImpactWindowsExcludedPortRanges) }
    foreach ($range in @($ExcludedRanges)) { if ($Port -ge $range.Start -and $Port -le $range.End) { return $false } }
    try {
        $listeners = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
        foreach ($endpoint in $listeners) { if ($endpoint.Port -eq $Port) { return $false } }
    } catch {
        Write-Log "The list of listening ports could not be read: $($_.Exception.Message)" 'Debug'
    }
    return $true
}

function Select-ImpactPcPort {
    <#
    .SYNOPSIS
        The port on the PC for a tunnel: the remembered port when it is free, else the
        first free one from 18787 to 18799, else one that the system assigns (spec 7.4).
    .DESCRIPTION
        Returns a hashtable: Port, and Changed ($true when it differs from the preferred
        port, so the GUI can tell the person that the address changed).
    #>
    param([int]$PreferredPort = 0)
    $ranges = @(Get-ImpactWindowsExcludedPortRanges)
    if ($PreferredPort -gt 0 -and (Test-ImpactPcPortFree -Port $PreferredPort -ExcludedRanges $ranges)) {
        return @{ Port = $PreferredPort; Changed = $false }
    }
    for ($p = $script:ImpactTunnelPortMin; $p -le $script:ImpactTunnelPortMax; $p++) {
        if (Test-ImpactPcPortFree -Port $p -ExcludedRanges $ranges) { return @{ Port = $p; Changed = ($PreferredPort -gt 0) } }
    }
    # The whole range is in use: the system gives a free port (bind to port 0).
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    try { $listener.Start(); $free = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port } finally { $listener.Stop() }
    return @{ Port = $free; Changed = $true }
}

function Get-ImpactPortListenerProcessIds {
    <#
    .SYNOPSIS
        The process numbers that listen on the TCP port (Windows: Get-NetTCPConnection).
        $null where the system cannot tell (then the caller cannot confirm the owner).
    #>
    param([int]$Port)
    if (-not $IsWindows) { return $null }
    try { return @(Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction Stop | ForEach-Object { [int]$_.OwningProcess } | Sort-Object -Unique) }
    catch { return @() }
}

function Test-ImpactRStudioAnswer {
    <#
    .SYNOPSIS
        $true when RStudio answers through the tunnel: GET http://127.0.0.1:<port>/ without
        a proxy, without following redirects, within TimeoutSeconds; a status from 200 to
        399 counts (spec 7.3).
    #>
    param([int]$Port, [int]$TimeoutSeconds = 3)
    $handler = [System.Net.Http.HttpClientHandler]::new()
    $handler.UseProxy = $false
    $handler.AllowAutoRedirect = $false
    $client = [System.Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSeconds)
    try {
        $response = $client.GetAsync("http://127.0.0.1:$Port/").GetAwaiter().GetResult()
        $code = [int]$response.StatusCode
        $response.Dispose()
        return ($code -ge 200 -and $code -le 399)
    } catch {
        return $false
    } finally {
        $client.Dispose()
    }
}

function Wait-ImpactTunnelReady {
    <#
    .SYNOPSIS
        Asks every second whether RStudio answers through the tunnel, at most MaxSeconds;
        ends at once when the tunnel process has ended. Returns 'Ready', 'ProcessEnded'
        or 'TimedOut'.
    #>
    param([int]$PcPort, [int]$ProcessId, [int]$MaxSeconds = 90)
    $deadline = [DateTime]::UtcNow.AddSeconds($MaxSeconds)
    while ($true) {
        if (-not (Get-Process -Id $ProcessId -ErrorAction SilentlyContinue)) { return 'ProcessEnded' }
        if (Test-ImpactRStudioAnswer -Port $PcPort) { return 'Ready' }
        if ([DateTime]::UtcNow -ge $deadline) { return 'TimedOut' }
        Start-Sleep -Seconds 1
    }
}

function Get-ImpactTunnelFailureKind {
    <#
    .SYNOPSIS
        Sorts the log text of a tunnel that ended into the cases of spec 7.3:
        KeyNotEnrolled, HostKeyChanged, NotConnected, PcPortBusy, ForwardRefused or Unknown.
    #>
    param([AllowNull()][AllowEmptyString()][string]$LogText)
    $t = [string]$LogText
    if ($t -match 'Permission denied \(publickey') { return 'KeyNotEnrolled' }
    if ($t -match 'REMOTE HOST IDENTIFICATION HAS CHANGED|Host key verification failed|Host key for .* has changed') { return 'HostKeyChanged' }
    if ($t -match '(?i)bind \[?127\.0\.0\.1\]?:\d+: (Address already in use|Permission denied)|cannot listen to port|Could not request local forwarding') { return 'PcPortBusy' }
    if ($t -match '(?i)administratively prohibited|open failed|remote port forwarding failed|forwarding.*refused') { return 'ForwardRefused' }
    if ($t -match '(?i)timed out|No route to host|Could not resolve hostname|Name or service not known|Network is unreachable|Connection refused') { return 'NotConnected' }
    return 'Unknown'
}

function Start-ImpactTunnel {
    <#
    .SYNOPSIS
        Starts the tunnel as a hidden, separate ssh process and writes its record to
        tunnels.json (spec 7.3). Returns a hashtable: Process, Record.
    .DESCRIPTION
        Test the PC port BEFORE (Select-ImpactPcPort): on Windows a second ssh.exe on a
        taken port does not end by itself, despite ExitOnForwardFailure (probe of package
        0). The log file lies under ~/.impact_gui/tunnel-logs unless one is given.
    #>
    param(
        [Parameter(Mandatory)][string]$KeyFile,
        [Parameter(Mandatory)][int]$PcPort,
        [Parameter(Mandatory)][int]$WorkstationPort,
        [Parameter(Mandatory)][string]$Account,
        [Parameter(Mandatory)][string]$Address,
        [int]$SshPort = 22,
        [string]$ContainerId,
        [string]$ContainerName,
        [string]$LogFile,
        [string]$SshExe,
        # For the "Reconnect" choice of the first window (spec 7.1): the GitHub name and
        # the repository folder of the session.
        [string]$UserName,
        [string]$RepoFolder
    )
    if (-not $SshExe) { $SshExe = Get-ImpactSshExePath }
    if (-not $SshExe) { throw 'No ssh program was found on this PC (Windows OpenSSH client).' }
    if (-not $LogFile) {
        $logDir = Join-Path (Split-Path -Parent (Get-ImpactTunnelsPath)) 'tunnel-logs'
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        $LogFile = Join-Path $logDir ("tunnel-{0}-{1}.log" -f $PcPort, [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ'))
    }
    $argumentString = New-ImpactTunnelArgumentString -KeyFile $KeyFile -LogFile $LogFile -PcPort $PcPort -WorkstationPort $WorkstationPort -Account $Account -Address $Address -SshPort $SshPort
    Write-Log "Starting the tunnel: $SshExe $argumentString" 'Info'
    $startArgs = @{ FilePath = $SshExe; ArgumentList = $argumentString; PassThru = $true; ErrorAction = 'Stop' }
    if ($IsWindows) { $startArgs['WindowStyle'] = 'Hidden' }
    $process = Start-Process @startArgs
    $identity = $null
    for ($i = 0; $i -lt 20 -and -not $identity; $i++) {
        $identity = Get-ImpactProcessIdentity -ProcessId $process.Id
        if (-not $identity -or -not $identity.CommandLine) { $identity = $null; Start-Sleep -Milliseconds 100 }
    }
    $record = @{
        ComputerName = [Environment]::MachineName; ProcessId = $process.Id
        StartTimeUtc = if ($identity) { $identity.StartTimeUtc } else { $null }
        SshPath = if ($identity -and $identity.Path) { $identity.Path } else { $SshExe }
        PcPort = $PcPort; Address = $Address; Account = $Account; WorkstationPort = $WorkstationPort
        ContainerId = $ContainerId; ContainerName = $ContainerName; LogFile = $LogFile
        UserName = $UserName; RepoFolder = $RepoFolder
        StartedUtc = [DateTime]::UtcNow.ToString('o')
    }
    [void](Update-ImpactTunnelRecords -RemovePcPort $PcPort -Add $record)
    return @{ Process = $process; Record = $record }
}

function Stop-ImpactTunnel {
    <#
    .SYNOPSIS
        Ends the tunnel of a record, but only when its process is still that tunnel
        (Test-ImpactTunnelIsOurs); removes the record in every case. Returns 'Stopped',
        'NotRunning' or 'LeftAlone' (the process number now belongs to another program).
    #>
    param([Parameter(Mandatory)][hashtable]$Record)
    $identity = Get-ImpactProcessIdentity -ProcessId ([int]$Record['ProcessId'])
    $result = 'NotRunning'
    if ($identity) {
        if (Test-ImpactTunnelIsOurs -Record $Record -Identity $identity) {
            Stop-Process -Id ([int]$Record['ProcessId']) -Force -ErrorAction SilentlyContinue
            for ($i = 0; $i -lt 50 -and (Get-Process -Id ([int]$Record['ProcessId']) -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 100 }
            $result = 'Stopped'
        } else {
            Write-Log "The process $($Record['ProcessId']) is no longer the tunnel of port $($Record['PcPort']); it is left alone." 'Warn'
            $result = 'LeftAlone'
        }
    }
    [void](Update-ImpactTunnelRecords -RemovePcPort ([int]$Record['PcPort']))
    return $result
}

function Restart-ImpactTunnel {
    <#
    .SYNOPSIS
        Reconnect (spec 7.3): ends the checked old tunnel, waits until its PC port is free
        (at most 10 seconds) and starts a new tunnel on the same port, so the address and
        bookmarks stay valid. Returns the result of Start-ImpactTunnel, or $null when the
        port did not become free.
    #>
    param([Parameter(Mandatory)][hashtable]$Record, [Parameter(Mandatory)][string]$KeyFile, [int]$SshPort = 22, [string]$SshExe)
    [void](Stop-ImpactTunnel -Record $Record)
    $port = [int]$Record['PcPort']
    for ($i = 0; $i -lt 100 -and -not (Test-ImpactPcPortFree -Port $port); $i++) { Start-Sleep -Milliseconds 100 }
    if (-not (Test-ImpactPcPortFree -Port $port)) {
        Write-Log "The PC port $port did not become free; the tunnel is not restarted on it." 'Warn'
        return $null
    }
    return Start-ImpactTunnel -KeyFile $KeyFile -PcPort $port -WorkstationPort ([int]$Record['WorkstationPort']) -Account $Record['Account'] -Address $Record['Address'] -SshPort $SshPort -ContainerId $Record['ContainerId'] -ContainerName $Record['ContainerName'] -SshExe $SshExe -UserName ([string]$Record['UserName']) -RepoFolder ([string]$Record['RepoFolder'])
}

# ══════════════════════════════════════════════════════════════════════════════
#  The address of a session (spec 7.4)
# ══════════════════════════════════════════════════════════════════════════════

function ConvertTo-ImpactShortName {
    <#
    .SYNOPSIS
        The short name of a model in the address (spec 7.4).
    .DESCRIPTION
        The short_name of docker_setup/impact_model.json when it is valid (lower-case
        letters, digits and hyphens, 1 to 30 characters, no hyphen at either end).
        Otherwise derived from the folder name: lower case; every run of other characters
        becomes one hyphen; hyphens at both ends are removed; a name longer than 30
        characters is cut to 25 and completed with '-' and a code of four characters from
        the folder name, so two long names stay apart. 'model' when nothing is left.
    .PARAMETER FolderName
        The name of the repository folder.
    .PARAMETER ShortName
        short_name from impact_model.json, when the file has one.
    #>
    param([string]$FolderName, [string]$ShortName)
    if ($ShortName -and $ShortName -cmatch '^[a-z0-9](?:[a-z0-9-]{0,28}[a-z0-9])?\z') { return $ShortName }
    $name = ([string]$FolderName).ToLowerInvariant() -replace '[^a-z0-9]+', '-'
    $name = $name.Trim('-')
    if (-not $name) { return 'model' }
    if ($name.Length -gt 30) {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { $hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes([string]$FolderName)) } finally { $sha.Dispose() }
        $code = (($hash[0..1] | ForEach-Object { $_.ToString('x2') }) -join '')
        $name = $name.Substring(0, 25).TrimEnd('-') + '-' + $code
    }
    return $name
}

function Get-ImpactModelShortName {
    <#
    .SYNOPSIS
        The short name of the selected repository, read once per repository and kept in
        $State.Metadata (LOCAL: the file on the PC; REMOTE: the file on the workstation,
        read over SSH).
    #>
    param([pscustomobject]$State)
    $folder = if ($State.ContainerLocation -eq 'LOCAL') { $State.Paths.LocalRepo } else { $State.Paths.RemoteRepo }
    if ($State.Metadata['ShortNameFor'] -and [string]::Equals([string]$State.Metadata['ShortNameFor'], [string]$folder, [System.StringComparison]::Ordinal) -and $State.Metadata['ShortName']) {
        return [string]$State.Metadata['ShortName']
    }
    $json = $null
    try {
        if ($State.ContainerLocation -eq 'LOCAL') {
            $file = Join-Path (Join-Path ([string]$folder) 'docker_setup') 'impact_model.json'
            if (Test-Path -LiteralPath $file) { $json = Get-Content -Raw -LiteralPath $file -ErrorAction Stop }
        } elseif ($folder) {
            $remoteHost = Get-RemoteHostString -State $State
            $target = ConvertTo-PosixShellLiteral -Value "$folder/docker_setup/impact_model.json"
            $json = (& ssh -n -i $State.Paths.SshPrivate -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 $remoteHost "cat $target 2>/dev/null") -join "`n"
        }
    } catch { $json = $null }
    $fromFile = $null
    if ($json) { try { $fromFile = [string](($json | ConvertFrom-Json -ErrorAction Stop).short_name) } catch { $fromFile = $null } }
    $short = ConvertTo-ImpactShortName -FolderName $State.SelectedRepo -ShortName $fromFile
    $State.Metadata['ShortName'] = $short
    $State.Metadata['ShortNameFor'] = [string]$folder
    return $short
}

function Get-ImpactSessionAddress {
    <#
    .SYNOPSIS
        The address of a running session (spec 7.4):
          LOCAL                 http://<short name>.local.impact.localhost:<port>
          REMOTE with a tunnel  http://<short name>.remote.impact.localhost:<PC port>
          REMOTE direct         http://<workstation address>:<port>
        The browsers open names below .localhost on this PC without any set-up; the plain
        forms http://localhost:<port> and http://127.0.0.1:<port> keep working.
    .PARAMETER Port
        The port of the container (LOCAL), or of the workstation (REMOTE direct).
    .PARAMETER ShortName
        The short name; read with Get-ImpactModelShortName when not given.
    #>
    param([pscustomobject]$State, [string]$Port, [string]$ShortName)
    if ($State.ContainerLocation -ne 'LOCAL' -and -not $State.Metadata['TunnelPcPort']) {
        return "http://$($State.RemoteHostIp):$Port"
    }
    if (-not $ShortName) { $ShortName = Get-ImpactModelShortName -State $State }
    if ($State.ContainerLocation -eq 'LOCAL') { return "http://$ShortName.local.impact.localhost:$Port" }
    return "http://$ShortName.remote.impact.localhost:$($State.Metadata['TunnelPcPort'])"
}

# ══════════════════════════════════════════════════════════════════════════════
#  REMOTE sessions through the tunnel (spec 7.2, 7.3, 7.4)
# ══════════════════════════════════════════════════════════════════════════════

function Get-ImpactAccessMode {
    <#
    .SYNOPSIS
        'tunnel' or 'direct' for REMOTE (ACCESS_MODE of the site settings; 'direct' when
        the settings are not known), $null for LOCAL.
    #>
    param([pscustomobject]$State)
    if ($State.ContainerLocation -eq 'LOCAL') { return $null }
    $settings = $State.Metadata['SiteSettings']
    if ($settings -and [string]::Equals([string]$settings['ACCESS_MODE'], 'tunnel', [System.StringComparison]::Ordinal)) { return 'tunnel' }
    return 'direct'
}

function ConvertFrom-ImpactListeningPorts {
    <#
    .SYNOPSIS
        The TCP ports in the output of 'ss -Htln' (one listening socket per line; the
        fourth field is the local address and port, for example 127.0.0.1:8787 or [::]:22).
    #>
    param([AllowEmptyCollection()][string[]]$Lines = @())
    $ports = @()
    foreach ($line in @($Lines)) {
        $fields = @(("$line".Trim()) -split '\s+')
        if ($fields.Count -ge 4 -and $fields[3] -match ':(\d{1,5})$') { $ports += [int]$Matches[1] }
    }
    return @($ports | Sort-Object -Unique)
}

function Select-ImpactWorkstationPort {
    <#
    .SYNOPSIS
        The first free workstation port from PORT_MIN to PORT_MAX (spec 7.2 step 5). A port
        is busy when any program or container on the workstation listens on it ('ss -Htln'
        over SSH, which also covers the preparation containers), or when a container
        publishes it. $null when none is free.
    .PARAMETER UsedPorts
        For the tests: the busy ports; without it the workstation is asked.
    #>
    param([pscustomobject]$State, [int[]]$UsedPorts)
    $settings = $State.Metadata['SiteSettings']
    $min = if ($settings -and $settings['PORT_MIN']) { [int]$settings['PORT_MIN'] } else { 8787 }
    $max = if ($settings -and $settings['PORT_MAX']) { [int]$settings['PORT_MAX'] } else { 8830 }
    if (-not $PSBoundParameters.ContainsKey('UsedPorts')) {
        $remoteHost = Get-RemoteHostString -State $State
        $lines = @(& ssh -n -i $State.Paths.SshPrivate -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 $remoteHost 'ss -Htln' 2>$null)
        $UsedPorts = @(ConvertFrom-ImpactListeningPorts -Lines $lines)
        try { $UsedPorts += @(Get-UsedPorts -ContextArgs (Get-DockerContextArgs -State $State) | ForEach-Object { [int]$_ }) } catch { }
    }
    for ($p = $min; $p -le $max; $p++) { if (@($UsedPorts) -notcontains $p) { return $p } }
    return $null
}

function Get-ImpactRememberedPcPort {
    <#
    .SYNOPSIS
        The PC port remembered for a model on a workstation (settings file), or 0.
    #>
    param([string]$Address, [string]$Model)
    $entry = (Get-ImpactSettings)['Workstations'][$Address]
    if (-not $entry) { return 0 }
    foreach ($item in @($entry['Ports'])) {
        if ($item -is [System.Collections.IDictionary] -and [string]::Equals([string]$item['Model'], $Model, [System.StringComparison]::Ordinal)) { return [int]$item['Port'] }
    }
    return 0
}

function Save-ImpactRememberedPcPort {
    <#
    .SYNOPSIS
        Remembers the PC port of a model on a workstation in the settings file, so the
        model keeps its address on this PC (spec 7.4). Returns $true when it was written.
    #>
    param([string]$Address, [string]$Model, [int]$Port)
    $settingsFile = Get-ImpactSettingsPath
    $where = $Address; $what = $Model; $number = $Port
    try {
        return [bool](Invoke-WithImpactFileLock -Path $settingsFile -Action {
            $current = Get-ImpactSettings
            if ($current['NewerFormat']) { return $false }
            $data = @{ LastUserName = $current['LastUserName']; Workstations = $current['Workstations'] }
            $entry = $data['Workstations'][$where]
            if (-not $entry) { $entry = @{ Account = $null; LastUsedUtc = $null; Ports = @() } }
            $ports = @(@($entry['Ports']) | Where-Object { $_ -is [System.Collections.IDictionary] -and -not [string]::Equals([string]$_['Model'], $what, [System.StringComparison]::Ordinal) })
            $ports += , @{ Model = $what; Port = $number }
            $entry['Ports'] = @($ports)
            $data['Workstations'][$where] = $entry
            Write-ImpactJsonFile -Path $settingsFile -Data $data
            return $true
        })
    } catch {
        Write-Log "The PC port could not be remembered: $($_.Exception.Message)" 'Warn'
        return $false
    }
}

function Find-ImpactTunnelRecord {
    <#
    .SYNOPSIS
        The tunnel record of this PC for a container (same workstation address, account
        and container name), or $null.
    #>
    param([string]$Address, [string]$Account, [string]$ContainerName)
    $machine = [Environment]::MachineName
    foreach ($r in @(Get-ImpactTunnelRecords)) {
        if ([string]::Equals([string]$r['ComputerName'], $machine, [System.StringComparison]::OrdinalIgnoreCase) -and
            [string]::Equals([string]$r['Address'], $Address, [System.StringComparison]::Ordinal) -and
            [string]::Equals([string]$r['Account'], $Account, [System.StringComparison]::Ordinal) -and
            [string]::Equals([string]$r['ContainerName'], $ContainerName, [System.StringComparison]::Ordinal)) { return $r }
    }
    return $null
}

function Get-ImpactTunnelFailureMessage {
    <#
    .SYNOPSIS
        The message for a tunnel that did not become ready (the table of spec 7.3).
    #>
    param([string]$Kind, [string]$Address, [string]$Contact)
    switch ($Kind) {
        'KeyNotEnrolled'  { return "The workstation ($Address) did not accept the key of this PC for the tunnel. Your account is not enrolled for this key; send your public key to $Contact." }
        'HostKeyChanged'  { return "The workstation at $Address identified itself with a different SSH host key than the one this PC remembers, so IMPACT does not connect. Ask $Contact whether the workstation was reinstalled. If it was, run this in PowerShell and start IMPACT again:`n  ssh-keygen -R $Address" }
        'NotConnected'    { return "This PC is not connected to the workstation ($Address). Please check the institute network or the VPN, then press Reconnect." }
        'PcPortBusy'      { return 'The port on this PC was taken by another program. Press Reconnect: IMPACT then takes the next free port, and the address changes.' }
        'ForwardRefused'  { return "The workstation refused the connection to your container (its SSH rules). Please tell $Contact." }
        'NotReady'        { return 'RStudio did not answer in time through the connection. The container keeps running; press Reconnect to try again.' }
        default           { return "The connection to the workstation ($Address) could not be set up. Press Reconnect to try again; if it keeps failing, tell $Contact." }
    }
}

function Get-ImpactSessionWorkstationPort {
    <#
    .SYNOPSIS
        The workstation port of the running container (the port this session started it
        on, or the one read from Docker), as a number; 0 when it is not known. A text such
        as '127.0.0.1:8801' or '8801 8802' gives 8801.
    #>
    param([pscustomobject]$State)
    # Index access: a missing key gives $null instead of a StrictMode error.
    $recovered = $State.Metadata['Recovered']
    $recoveredPort = if ($recovered -is [hashtable]) { $recovered['Port'] } else { $null }
    foreach ($text in @($State.Metadata['ActivePort'], $recoveredPort)) {
        $first = @(("$text".Trim()) -split '\s+')[0]
        if ($first -match '(?:^|:)(\d{1,5})$') { return [int]$Matches[1] }
    }
    return 0
}

function Start-ImpactSessionTunnel {
    <#
    .SYNOPSIS
        Starts (or, with a record, restarts) the tunnel of the REMOTE session and waits
        until RStudio answers through it (spec 7.2 step 9). Returns a hashtable: Ok,
        PcPort, Record, Kind and Message (for a failure), PortChanged.
    .DESCRIPTION
        The PC port: the one remembered for this workstation and model, when free; else
        the next free one (the person is told that the address changed). The port is
        remembered again after a successful start.
    #>
    param([pscustomobject]$State, [int]$WorkstationPort, [string]$ContainerId, [int]$MaxSeconds = 90,
        # The SSH port of the workstation; 22 there. The tunnel tests use another one.
        [int]$SshPort = 22)
    $contact = Get-ImpactAdminContactText -SiteSettings $State.Metadata['SiteSettings']
    $model = [string]$State.SelectedRepo
    $existing = $State.Metadata['TunnelRecord']
    if (-not $existing) { $existing = Find-ImpactTunnelRecord -Address $State.RemoteHostIp -Account $State.RemoteUser -ContainerName $State.ContainerName }
    $choice = $null
    $result = $null
    try {
        if ($existing -and [int]$existing['WorkstationPort'] -eq $WorkstationPort) {
            $result = Restart-ImpactTunnel -Record $existing -KeyFile $State.Paths.SshPrivate -SshPort $SshPort
        }
        if (-not $result) {
            if ($existing) { [void](Stop-ImpactTunnel -Record $existing) }
            $choice = Select-ImpactPcPort -PreferredPort (Get-ImpactRememberedPcPort -Address $State.RemoteHostIp -Model $model)
            $result = Start-ImpactTunnel -KeyFile $State.Paths.SshPrivate -PcPort $choice.Port -WorkstationPort $WorkstationPort `
                -Account $State.RemoteUser -Address $State.RemoteHostIp -ContainerId $ContainerId -ContainerName $State.ContainerName -SshPort $SshPort `
                -UserName $State.UserName -RepoFolder ([string](([string]$State.Paths.RemoteRepo) -split '/')[-1])
        }
    } catch {
        Write-Log "The tunnel could not be started: $($_.Exception.Message)" 'Error'
        return @{ Ok = $false; Kind = 'Unknown'; Message = (Get-ImpactTunnelFailureMessage -Kind 'Unknown' -Address $State.RemoteHostIp -Contact $contact) }
    }
    $pcPort = [int]$result.Record['PcPort']
    $readiness = Wait-ImpactTunnelReady -PcPort $pcPort -ProcessId $result.Process.Id -MaxSeconds $MaxSeconds
    if ($readiness -eq 'Ready') {
        # Windows can tell who listens on the port: it must be the tunnel's ssh.exe.
        $owners = Get-ImpactPortListenerProcessIds -Port $pcPort
        if ($null -ne $owners -and @($owners).Count -gt 0 -and @($owners) -notcontains $result.Process.Id) {
            Write-Log "Another program listens on PC port $pcPort (process $(@($owners) -join ', ')); the tunnel is ended." 'Error'
            [void](Stop-ImpactTunnel -Record $result.Record)
            return @{ Ok = $false; Kind = 'PcPortBusy'; Message = (Get-ImpactTunnelFailureMessage -Kind 'PcPortBusy' -Address $State.RemoteHostIp -Contact $contact) }
        }
        $State.Metadata['TunnelRecord'] = $result.Record
        $State.Metadata['TunnelPcPort'] = $pcPort
        [void](Save-ImpactRememberedPcPort -Address $State.RemoteHostIp -Model $model -Port $pcPort)
        return @{ Ok = $true; PcPort = $pcPort; Record = $result.Record; PortChanged = [bool]($choice -and $choice.Changed) }
    }
    $kind = 'NotReady'
    if ($readiness -eq 'ProcessEnded') {
        $log = ''
        try { $log = Get-Content -Raw -LiteralPath $result.Record['LogFile'] -ErrorAction Stop } catch { $log = '' }
        $kind = Get-ImpactTunnelFailureKind -LogText $log
        Write-Log "The tunnel ended ($kind): $log" 'Error'
    } else {
        Write-Log "RStudio did not answer through the tunnel within $MaxSeconds seconds." 'Error'
    }
    [void](Stop-ImpactTunnel -Record $result.Record)
    # The session stays listed for "Reconnect" in the first window (spec 7.1): the record is
    # kept without a process (ProcessId -1, no start time), so it never counts as a running
    # tunnel, and the next tunnel of this session replaces it.
    $keep = $result.Record.Clone()
    $keep['ProcessId'] = -1
    $keep['StartTimeUtc'] = $null
    [void](Update-ImpactTunnelRecords -Add $keep)
    $State.Metadata['TunnelRecord'] = $keep
    $State.Metadata['TunnelPcPort'] = $null
    return @{ Ok = $false; Kind = $kind; Message = (Get-ImpactTunnelFailureMessage -Kind $kind -Address $State.RemoteHostIp -Contact $contact) }
}

function Test-ImpactSessionTunnel {
    <#
    .SYNOPSIS
        $true when the tunnel of the session is good (spec 7.3): the recorded process is
        our tunnel and RStudio answers through it.
    #>
    param([pscustomobject]$State)
    $record = $State.Metadata['TunnelRecord']
    if (-not $record) { return $false }
    # The tunnel must lead to the workstation port that the person's container uses now: an
    # old tunnel can outlive a Stop and Start done from another PC, and its port may belong
    # to a colleague's container by then.
    $wsPort = Get-ImpactSessionWorkstationPort -State $State
    if ($wsPort -gt 0 -and $wsPort -ne [int]$record['WorkstationPort']) { return $false }
    $identity = Get-ImpactProcessIdentity -ProcessId ([int]$record['ProcessId'])
    if (-not (Test-ImpactTunnelIsOurs -Record $record -Identity $identity)) { return $false }
    return (Test-ImpactRStudioAnswer -Port ([int]$record['PcPort']))
}

function Stop-ImpactSessionTunnel {
    <#
    .SYNOPSIS
        Ends the tunnel of the session after Stop (spec 7.2) and forgets it.
    #>
    param([pscustomobject]$State)
    $record = $State.Metadata['TunnelRecord']
    if (-not $record) { $record = Find-ImpactTunnelRecord -Address $State.RemoteHostIp -Account $State.RemoteUser -ContainerName $State.ContainerName }
    if ($record) { [void](Stop-ImpactTunnel -Record $record) }
    $State.Metadata['TunnelRecord'] = $null
    $State.Metadata['TunnelPcPort'] = $null
}

# ══════════════════════════════════════════════════════════════════════════════
#  The storage path routine at Start in REMOTE (spec 6.4)
# ══════════════════════════════════════════════════════════════════════════════

function ConvertFrom-ImpactModelConf {
    <#
    .SYNOPSIS
        Reads the model file of the workstation, MODEL_DIR/<model>/model.conf, from its
        bytes (line rules of the site settings, value rules of impact_model_check_value
        for STORAGE_NAME and STORAGE_ROOTS). Returns a hashtable: Ok, StorageName,
        StorageRoots (a list), Errors.
    .PARAMETER SharedRoots
        SHARED_ROOTS of the site settings: every storage root of the model must be one.
    #>
    param([AllowEmptyCollection()][byte[]]$Bytes = @(), [string]$SharedRoots)
    $parsed = ConvertFrom-ImpactKeyValueBytes -Bytes $Bytes
    $errors = [System.Collections.Generic.List[string]]::new()
    foreach ($e in $parsed.Errors) { $errors.Add($e) }
    $v = $parsed.Values
    if ($errors.Count -eq 0) {
        if (-not [string]::Equals([string]$v['MODEL_CONF_VERSION'], '1', [System.StringComparison]::Ordinal)) { $errors.Add('MODEL_CONF_VERSION must be 1.') }
        if ([string]$v['STORAGE_NAME'] -cnotmatch '^[A-Za-z0-9][A-Za-z0-9_.-]{0,39}\z') { $errors.Add('STORAGE_NAME is missing or no valid folder name.') }
        $allowed = @(([string]$SharedRoots).Split(',') | Where-Object { $_ })
        $roots = @(([string]$v['STORAGE_ROOTS']).Split(','))
        if (-not $v.Contains('STORAGE_ROOTS') -or $roots.Count -lt 1) { $errors.Add('STORAGE_ROOTS is missing.') }
        foreach ($r in $roots) {
            if (-not (Test-ImpactAbsolutePath -Path $r) -or ($allowed -cnotcontains $r)) { $errors.Add("The storage root '$r' of the model is not one of SHARED_ROOTS."); break }
        }
    }
    if ($errors.Count -gt 0) { return @{ Ok = $false; StorageName = $null; StorageRoots = @(); Errors = @($errors) } }
    return @{ Ok = $true; StorageName = [string]$v['STORAGE_NAME']; StorageRoots = @($roots); Errors = @() }
}

function Test-ImpactStoragePaths {
    <#
    .SYNOPSIS
        Checks output_dir and synthpop_dir against the model's storage folders (spec 6.4
        step 2): output_dir must be <allowed root>/<storage name>/outputs or a folder
        inside it, synthpop_dir <allowed root>/<storage name>/inputs/synthpop or a folder
        inside it. The two may lie on different roots. Returns a hashtable: Ok, OutputOk,
        SynthpopOk, OutputRoot, SynthpopRoot (the root each path lies on).
    #>
    param([string]$OutputDir, [string]$SynthpopDir, [string]$StorageName, [string[]]$StorageRoots)
    $result = @{ Ok = $false; OutputOk = $false; SynthpopOk = $false; OutputRoot = $null; SynthpopRoot = $null }
    $out = ([string]$OutputDir).TrimEnd('/'); $syn = ([string]$SynthpopDir).TrimEnd('/')
    foreach ($root in @($StorageRoots)) {
        $o = "$root/$StorageName/outputs"; $p = "$root/$StorageName/inputs/synthpop"
        if (-not $result.OutputOk -and ((Test-ImpactAbsolutePath -Path $out) -and ([string]::Equals($out, $o, [System.StringComparison]::Ordinal) -or (Test-ImpactPathIsBelow -Child $out -Parent $o)))) { $result.OutputOk = $true; $result.OutputRoot = $root }
        if (-not $result.SynthpopOk -and ((Test-ImpactAbsolutePath -Path $syn) -and ([string]::Equals($syn, $p, [System.StringComparison]::Ordinal) -or (Test-ImpactPathIsBelow -Child $syn -Parent $p)))) { $result.SynthpopOk = $true; $result.SynthpopRoot = $root }
    }
    $result.Ok = ($result.OutputOk -and $result.SynthpopOk)
    return $result
}

function Set-ImpactSimDesignPathLines {
    <#
    .SYNOPSIS
        The text of sim_design.yaml with only the lines output_dir and synthpop_dir
        changed (the first line of each key at the start of a line; its indentation is
        kept). Every other line stays exactly as it was.
    #>
    param([string]$Text, [string]$OutputDir, [string]$SynthpopDir)
    $newline = if ($Text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = $Text -split '\r?\n'
    $doneOut = $false; $doneSyn = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if (-not $doneOut -and $lines[$i] -cmatch '^(\s*)output_dir\s*:') { $lines[$i] = "$($Matches[1])output_dir: $OutputDir"; $doneOut = $true; continue }
        if (-not $doneSyn -and $lines[$i] -cmatch '^(\s*)synthpop_dir\s*:') { $lines[$i] = "$($Matches[1])synthpop_dir: $SynthpopDir"; $doneSyn = $true }
    }
    $result = $lines -join $newline
    if (-not $doneOut) { $result = $result.TrimEnd("`r", "`n") + "$($newline)output_dir: $OutputDir$newline" }
    if (-not $doneSyn) { $result = $result.TrimEnd("`r", "`n") + "$($newline)synthpop_dir: $SynthpopDir$newline" }
    return $result
}

function ConvertFrom-ImpactDfOutput {
    <#
    .SYNOPSIS
        Free space in GB from the output of 'df -P -B1G <folder>' (the fourth field of the
        second line); $null when it cannot be read.
    #>
    param([AllowEmptyCollection()][string[]]$Lines = @())
    $data = @($Lines | Where-Object { "$_".Trim() })
    if ($data.Count -lt 2) { return $null }
    $fields = @(("$($data[-1])".Trim()) -split '\s+')
    if ($fields.Count -ge 4 -and $fields[3] -match '^(\d+)(G)?$') { return [long]$Matches[1] }
    return $null
}

function Invoke-ImpactRemoteText {
    <#
    .SYNOPSIS
        Runs one command on the workstation over the session's SSH login and returns its
        output lines.
    #>
    param([pscustomobject]$State, [string]$Command)
    $remoteHost = Get-RemoteHostString -State $State
    return @(& ssh -n -i $State.Paths.SshPrivate -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 $remoteHost $Command 2>$null)
}

function Invoke-ImpactStorageRoutine {
    <#
    .SYNOPSIS
        The storage path routine of spec 6.4 at Start in REMOTE. Returns a hashtable:
        Continue ($false: Start stops here), StorageFolders (the model's storage folder on
        each allowed root, mounted into the container under the same path).
    .DESCRIPTION
        Reads model.conf of the model (MODEL_DIR/<repository folder>/model.conf), checks
        both paths, warns when a disk in use has less than MIN_FREE_GB free, and for
        invalid paths shows the right ones and offers to write them into sim_design.yaml
        (only these two lines change; Start is then refused, and the person presses Start
        again with the corrected file).
    #>
    param([pscustomobject]$State, [string]$SimDesign, [string]$OutputDir, [string]$SynthpopDir)
    $site = $State.Metadata['SiteSettings']
    $contact = Get-ImpactAdminContactText -SiteSettings $site
    $model = Split-Path -Leaf ([string]$State.Paths.RemoteRepo)
    $confPath = "$($site['MODEL_DIR'])/$model/model.conf"
    $b64 = (Invoke-ImpactRemoteText -State $State -Command "base64 -w0 $(ConvertTo-PosixShellLiteral -Value $confPath) 2>/dev/null") -join ''
    $bytes = $null
    try { if ($b64) { $bytes = [Convert]::FromBase64String($b64) } } catch { $bytes = $null }
    if (-not $bytes) {
        Show-ImpactMessage -Text "The model '$model' is not registered on the workstation (no file $confPath), so IMPACT does not know its storage folders. Please tell $contact." -Title 'Model not registered' -Icon 'Error'
        return @{ Continue = $false }
    }
    $conf = ConvertFrom-ImpactModelConf -Bytes $bytes -SharedRoots $site['SHARED_ROOTS']
    if (-not $conf.Ok) {
        Show-ImpactMessage -Text "The model file $confPath on the workstation does not follow its rules:`n  - $($conf.Errors -join "`n  - ")`n`nPlease tell $contact." -Title 'Model file not valid' -Icon 'Error'
        return @{ Continue = $false }
    }
    $folders = @($conf.StorageRoots | ForEach-Object { "$_/$($conf.StorageName)" })
    $check = Test-ImpactStoragePaths -OutputDir $OutputDir -SynthpopDir $SynthpopDir -StorageName $conf.StorageName -StorageRoots $conf.StorageRoots
    if ($check.Ok) {
        # Free space of each disk in use (spec 6.4 step 3).
        $minFree = [long]$site['MIN_FREE_GB']
        $low = @()
        foreach ($folder in @($OutputDir, $SynthpopDir) | Sort-Object -Unique) {
            $free = ConvertFrom-ImpactDfOutput -Lines (Invoke-ImpactRemoteText -State $State -Command "df -P -B1G $(ConvertTo-PosixShellLiteral -Value $folder)")
            if ($null -ne $free -and $free -lt $minFree) { $low += "$folder ($free GB free)" }
        }
        if ($low.Count -gt 0) {
            $answer = Show-ImpactMessage -Text "Little free space on the disk of:`n  $($low -join "`n  ")`n`nThe site settings ask for at least $minFree GB. Start anyway?" -Title 'Little free space' -Icon 'Warning' -Buttons 'YesNo'
            if ($answer -ne 'Yes') { return @{ Continue = $false } }
        }
        return @{ Continue = $true; StorageFolders = $folders }
    }
    # Not valid: show the right paths and offer to write them (spec 6.4 step 4).
    $root = $conf.StorageRoots[0]
    if ($conf.StorageRoots.Count -gt 1) {
        $choice = Show-ImpactChoice -Text "The folders in $SimDesign are not the storage folders of the model '$($conf.StorageName)'. This model may use more than one disk. Which disk should hold its results?" -Title 'Choose the disk' -Choices $conf.StorageRoots
        if (-not $choice) { return @{ Continue = $false } }
        $root = $choice
    }
    $newOut = "$root/$($conf.StorageName)/outputs"; $newSyn = "$root/$($conf.StorageName)/inputs/synthpop"
    $text = "The folders in $SimDesign are not the storage folders of the model:`n  output_dir: $OutputDir`n  synthpop_dir: $SynthpopDir`n`nThe right folders are:`n  output_dir: $newOut`n  synthpop_dir: $newSyn`n`nWrite these two lines into $SimDesign? Nothing else in the file changes. Start is not run now; press Start again afterwards."
    if ((Show-ImpactMessage -Text $text -Title 'Storage folders' -Icon 'Warning' -Buttons 'YesNo') -ne 'Yes') { return @{ Continue = $false } }
    $yamlB64 = (Invoke-ImpactRemoteText -State $State -Command "base64 -w0 $(ConvertTo-PosixShellLiteral -Value $SimDesign)") -join ''
    try { $yamlText = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($yamlB64)) } catch { $yamlText = $null }
    if ($null -eq $yamlText) { Show-ImpactMessage -Text "IMPACT could not read $SimDesign on the workstation." -Title 'Storage folders' -Icon 'Error'; return @{ Continue = $false } }
    $newText = Set-ImpactSimDesignPathLines -Text $yamlText -OutputDir $newOut -SynthpopDir $newSyn
    $newB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($newText))
    $target = ConvertTo-PosixShellLiteral -Value $SimDesign
    $tmp = ConvertTo-PosixShellLiteral -Value "$SimDesign.impact-tmp"
    $written = Invoke-ImpactRemoteText -State $State -Command "printf '%s' '$newB64' | base64 -d > $tmp && mv -f $tmp $target && echo WRITTEN"
    if ((@($written) -join ' ') -notmatch 'WRITTEN') { Show-ImpactMessage -Text "IMPACT could not write $SimDesign on the workstation." -Title 'Storage folders' -Icon 'Error'; return @{ Continue = $false } }
    Write-Log "Storage folders written into ${SimDesign}: output_dir $newOut, synthpop_dir $newSyn" 'Info'
    Show-ImpactMessage -Text "Written into $($SimDesign):`n  output_dir: $newOut`n  synthpop_dir: $newSyn`n`nPress Start again." -Title 'Storage folders' -Icon 'Information'
    return @{ Continue = $false }
}

# ══════════════════════════════════════════════════════════════════════════════
#  Images in REMOTE and the rebuild check at Start (spec 6.5)
# ══════════════════════════════════════════════════════════════════════════════

# The docker_setup version this GUI needs in REMOTE (the setup_version of
# docker_setup/impact_model.json, spec 8.4). LOCAL works with older versions too.
$script:ImpactRequiredSetupVersion = 2

function Get-ImpactRequiredSetupVersion {
    <#
    .SYNOPSIS
        The docker_setup version this GUI needs in REMOTE (for the launcher script, which
        cannot read the module's own variables).
    #>
    return $script:ImpactRequiredSetupVersion
}

function ConvertTo-ImpactImageTag {
    <#
    .SYNOPSIS
        The workstation account as a Docker image tag: lower case, characters Docker does
        not allow in a tag become '_', at most 128 characters, never starting with '.' or
        '-'.
    #>
    param([Parameter(Mandatory)][string]$Account)
    $tag = ($Account.ToLowerInvariant() -replace '[^a-z0-9_.-]', '_')
    if ($tag -match '^[.-]') { $tag = "_$tag" }
    if ($tag.Length -gt 128) { $tag = $tag.Substring(0, 128) }
    return $tag
}

function Get-ImpactRemoteImageName {
    <#
    .SYNOPSIS
        The name of the person's own image of this model in REMOTE: '<repository>:<account>'
        (spec 6.5), for example 'impactncd_germany:alice'. LOCAL keeps '<repository>'.
    #>
    param([Parameter(Mandatory)][pscustomobject]$State)
    return '{0}:{1}' -f $State.SelectedRepo.ToLowerInvariant(), (ConvertTo-ImpactImageTag -Account ([string]$State.RemoteUser))
}

function ConvertFrom-ImpactModelFileText {
    <#
    .SYNOPSIS
        Reads the values of docker_setup/impact_model.json that the rebuild check needs.
    .OUTPUTS
        @{ Found; SetupVersion = <int, 0 when missing>; RPackageDir = <relative folder> }
        RPackageDir is 'Rpackage' when the file does not name a usable folder: a relative
        path of plain folder names, without '..' and without a leading '/' or '-'.
    #>
    param([string]$Text)
    $result = @{ Found = $false; SetupVersion = 0; RPackageDir = 'Rpackage' }
    if ([string]::IsNullOrWhiteSpace($Text)) { return $result }
    try { $json = $Text | ConvertFrom-Json -ErrorAction Stop } catch { return $result }
    $result.Found = $true
    # Through PSObject.Properties, because a missing key would stop the module (StrictMode).
    $properties = $json.PSObject.Properties
    $versionText = if ($properties['setup_version']) { [string]$properties['setup_version'].Value } else { '' }
    $version = 0
    if ([int]::TryParse($versionText, [ref]$version) -and $version -ge 0) { $result.SetupVersion = $version }
    $dir = if ($properties['rpackage_dir']) { [string]$properties['rpackage_dir'].Value } else { '' }
    if ($dir -match '^[A-Za-z0-9_][A-Za-z0-9._-]*(/[A-Za-z0-9_][A-Za-z0-9._-]*)*$' -and $dir -notmatch '(^|/)\.\.(/|$)') {
        $result.RPackageDir = $dir
    }
    return $result
}

function Get-ImpactModelFileInfo {
    <#
    .SYNOPSIS
        Reads docker_setup/impact_model.json of the repository copy on the workstation
        (one SSH call) and returns ConvertFrom-ImpactModelFileText's result.
    #>
    param(
        [Parameter(Mandatory)][pscustomobject]$State,
        [Parameter(Mandatory)][string]$RepoPath
    )
    $target = ConvertTo-PosixShellLiteral -Value "$RepoPath/docker_setup/impact_model.json"
    $text = (@(Invoke-ImpactRemoteText -State $State -Command "cat $target 2>/dev/null") -join "`n")
    return (ConvertFrom-ImpactModelFileText -Text $text)
}

function Get-ImpactBuildCodeCommand {
    <#
    .SYNOPSIS
        The shell command that prints the commit and the two content codes of a repository
        copy on the workstation (spec 6.5).
    .DESCRIPTION
        A content code is the first 16 hexadecimal digits of a SHA-256 over the list
        "SHA-256 of the file, file name" of every file in the folder that git tracks or would
        track (tracked files and new files that .gitignore does not exclude), in a fixed
        order. It therefore changes with every edit, also before a commit ("uncommitted
        changes count as changed"), with new and with deleted files. Compiled files (*.o,
        *.so, *.dll) are left out, because the model compiles itself in a session.
        Output lines: COMMIT=<sha>, SETUP_CODE=<code>, RPACKAGE_CODE=<code>.
    #>
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$RPackageDir
    )
    $repo = ConvertTo-PosixShellLiteral -Value $RepoPath
    $pkg = ConvertTo-PosixShellLiteral -Value $RPackageDir
    $code = "git ls-files -z -c -o --exclude-standard -- `"`$1`" ':!*.o' ':!*.so' ':!*.dll' | LC_ALL=C sort -z | xargs -0 -r sha256sum 2>/dev/null | sha256sum | cut -c1-16"
    return "cd $repo || exit 3; impact_code() { $code; }; echo `"COMMIT=`$(git rev-parse HEAD 2>/dev/null)`"; echo `"SETUP_CODE=`$(impact_code docker_setup)`"; echo `"RPACKAGE_CODE=`$(impact_code $pkg)`""
}

function ConvertFrom-ImpactBuildCodeOutput {
    <#
    .SYNOPSIS
        Reads the output of Get-ImpactBuildCodeCommand.
    .OUTPUTS
        @{ Ok; Commit; SetupCode; RPackageCode }. Ok is $true when both codes are 16
        hexadecimal digits.
    #>
    param([string[]]$Lines = @())
    $result = @{ Ok = $false; Commit = ''; SetupCode = ''; RPackageCode = '' }
    foreach ($line in $Lines) {
        $text = ([string]$line).Trim()
        if ($text -cmatch '^COMMIT=([0-9a-f]{40,64})$') { $result.Commit = $Matches[1] }
        elseif ($text -cmatch '^SETUP_CODE=([0-9a-f]{16})$') { $result.SetupCode = $Matches[1] }
        elseif ($text -cmatch '^RPACKAGE_CODE=([0-9a-f]{16})$') { $result.RPackageCode = $Matches[1] }
    }
    $result.Ok = [bool]($result.SetupCode -and $result.RPackageCode)
    return $result
}

function Get-ImpactRepoBuildCodes {
    <#
    .SYNOPSIS
        The commit and the two content codes of the person's repository copy on the
        workstation (one SSH call; see Get-ImpactBuildCodeCommand).
    #>
    param(
        [Parameter(Mandatory)][pscustomobject]$State,
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$RPackageDir
    )
    $lines = @(Invoke-ImpactRemoteText -State $State -Command (Get-ImpactBuildCodeCommand -RepoPath $RepoPath -RPackageDir $RPackageDir))
    $codes = ConvertFrom-ImpactBuildCodeOutput -Lines $lines
    if (-not $codes.Ok) { Write-Log "The content codes of $RepoPath could not be computed; output: $($lines -join ' | ')" 'Warn' }
    return $codes
}

function Get-ImpactImageLabels {
    <#
    .SYNOPSIS
        Does the image exist, and which labels does it carry?
    .OUTPUTS
        @{ Exists = $true|$false|$null; Labels = <hashtable>; Error = <text> }.
        Exists is $null when Docker could not be asked.
    #>
    param(
        [Parameter(Mandatory)][pscustomobject]$State,
        [Parameter(Mandatory)][string]$ImageName
    )
    $result = @{ Exists = $null; Labels = @{}; Error = '' }
    $ctx = @(Get-DockerContextArgs -State $State)
    $out = @(& docker @ctx image inspect --format '{{json .Config.Labels}}' $ImageName 2>&1)
    $text = ($out | ForEach-Object { "$_" }) -join "`n"
    if ($LASTEXITCODE -ne 0) {
        if ($text -match '(?i)no such image') { $result.Exists = $false } else { $result.Error = $text }
        return $result
    }
    $result.Exists = $true
    try {
        $labels = $text | ConvertFrom-Json -AsHashtable -ErrorAction Stop
        if ($labels -is [hashtable]) { $result.Labels = $labels }
    } catch { }
    return $result
}

function Get-ImpactRebuildDecision {
    <#
    .SYNOPSIS
        The rebuild check of spec 6.5: compares the labels of the person's image with the
        repository copy. Pure logic.
    .OUTPUTS
        @{ Action; Reason }. Action is one of:
          Build     the image does not exist yet;
          Rebuild   docker_setup changed, the setup version differs, or the image records
                    no codes (built by an older GUI): rebuilt before the start;
          Offer     the R package folder changed: "Rebuild now" or "Start anyway";
          UpToDate  nothing changed (or the codes could not be computed: then nothing is
                    forced, as before version 2.1).
    #>
    param(
        [Parameter(Mandatory)][hashtable]$Image,
        [Parameter(Mandatory)][hashtable]$Codes,
        [int]$RepoSetupVersion
    )
    if (-not $Image.Exists) { return @{ Action = 'Build'; Reason = 'Your image of this model does not exist yet.' } }
    $labels = $Image.Labels
    $imageVersion = 0
    [void][int]::TryParse([string]$labels['impact.setup_version'], [ref]$imageVersion)
    if ($imageVersion -ne $RepoSetupVersion) {
        return @{ Action = 'Rebuild'; Reason = "The image was built from docker_setup version $imageVersion, the repository has version $RepoSetupVersion." }
    }
    if (-not $Codes.Ok) { return @{ Action = 'UpToDate'; Reason = 'The repository could not be compared with the image.' } }
    if (-not $labels['impact.docker_setup_code'] -or [string]$labels['impact.docker_setup_code'] -cne $Codes.SetupCode) {
        return @{ Action = 'Rebuild'; Reason = 'docker_setup changed since the image was built.' }
    }
    if ([string]$labels['impact.rpackage_code'] -cne $Codes.RPackageCode) {
        return @{ Action = 'Offer'; Reason = 'The R package of the model changed since your image was built.' }
    }
    return @{ Action = 'UpToDate'; Reason = '' }
}

function Get-ImpactImageBuildLabels {
    <#
    .SYNOPSIS
        The '--label' arguments for the build of a REMOTE image: account, commit and the two
        content codes (spec 6.5). The setup version comes from the Dockerfile itself.
    #>
    param(
        [Parameter(Mandatory)][string]$Account,
        [Parameter(Mandatory)][hashtable]$Codes
    )
    $labelArgs = @('--label', "impact.account=$Account")
    if ($Codes.Commit) { $labelArgs += @('--label', "impact.commit=$($Codes.Commit)") }
    if ($Codes.Ok) {
        $labelArgs += @('--label', "impact.docker_setup_code=$($Codes.SetupCode)",
                        '--label', "impact.rpackage_code=$($Codes.RPackageCode)")
    }
    return $labelArgs
}

function Test-ImpactCommitTouchesFolder {
    <#
    .SYNOPSIS
        Did the last commit of the repository copy on the workstation change files in this
        folder? Used for the note at Stop (spec 6.5). $false when it cannot be found out.
    #>
    param(
        [Parameter(Mandatory)][pscustomobject]$State,
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$Folder
    )
    $command = 'git -C {0} diff-tree --no-commit-id --name-only -r HEAD -- {1} 2>/dev/null' -f (ConvertTo-PosixShellLiteral -Value $RepoPath), (ConvertTo-PosixShellLiteral -Value $Folder)
    return [bool](@(Invoke-ImpactRemoteText -State $State -Command $command | Where-Object { "$_".Trim() }).Count -gt 0)
}

# ══════════════════════════════════════════════════════════════════════════════
#  Repository list in REMOTE (spec 7.1): the person's copies, the models of the
#  workstation, "Add repository" and "Update docker_setup"
# ══════════════════════════════════════════════════════════════════════════════

function Get-ImpactRepoScanCommand {
    <#
    .SYNOPSIS
        The shell command that lists, in one SSH call, the person's repository copies and
        the models of the workstation.
    .DESCRIPTION
        Output lines (fields separated by a TAB):
          REPO   <folder>  <1 when docker_setup exists, else 0>  <impact_model.json in base64, or ->
          MODEL  <model folder in MODEL_DIR that holds a model.conf>
          SCAN_DONE   (last line; it shows that the scan ran to the end)
        Hidden folders and unfinished copies of impact-get-repo (<model>.partial) are left
        out. A missing repository folder simply gives no REPO lines.
    #>
    param(
        [Parameter(Mandatory)][string]$RepoBase,
        [Parameter(Mandatory)][string]$ModelDir
    )
    $base = ConvertTo-PosixShellLiteral -Value $RepoBase
    $models = ConvertTo-PosixShellLiteral -Value $ModelDir
    return @(
        "base=$base; models=$models"
        "find `"`$base`" -mindepth 1 -maxdepth 1 -xtype d ! -name '.*' ! -name '*.partial' -printf '%f\n' 2>/dev/null | LC_ALL=C sort | while IFS= read -r d; do"
        "  f=`"`$base/`$d/docker_setup/impact_model.json`"; j=-; s=0"
        "  [ -d `"`$base/`$d/docker_setup`" ] && s=1"
        "  [ -f `"`$f`" ] && j=`$(base64 -w0 < `"`$f`" 2>/dev/null)"
        "  printf 'REPO\t%s\t%s\t%s\n' `"`$d`" `"`$s`" `"`${j:--}`""
        'done'
        "find `"`$models`" -mindepth 1 -maxdepth 1 -xtype d ! -name '.*' -printf '%f\n' 2>/dev/null | LC_ALL=C sort | while IFS= read -r m; do"
        "  [ -f `"`$models/`$m/model.conf`" ] && printf 'MODEL\t%s\n' `"`$m`""
        'done'
        'echo SCAN_DONE'
    ) -join "`n"
}

function ConvertFrom-ImpactRepoScanOutput {
    <#
    .SYNOPSIS
        Reads the output of Get-ImpactRepoScanCommand.
    .OUTPUTS
        @{ Done; Repos = @(@{ Name; HasDockerSetup; SetupVersion; ModelFileFound }); Models = @(names) }
        Lines of any other form (for example messages of ssh) are ignored.
    #>
    param([string[]]$Lines = @())
    $repos = New-Object System.Collections.Generic.List[hashtable]
    $models = New-Object System.Collections.Generic.List[string]
    $done = $false
    foreach ($line in $Lines) {
        $text = ([string]$line).TrimEnd("`r")
        if ($text -ceq 'SCAN_DONE') { $done = $true; continue }
        $fields = $text -split "`t"
        if ($fields.Count -eq 4 -and $fields[0] -ceq 'REPO' -and $fields[1]) {
            $modelText = ''
            if ($fields[3] -and $fields[3] -ne '-') {
                try { $modelText = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($fields[3])) } catch { $modelText = '' }
            }
            $info = ConvertFrom-ImpactModelFileText -Text $modelText
            $repos.Add(@{ Name = $fields[1]; HasDockerSetup = ($fields[2] -eq '1'); SetupVersion = $info.SetupVersion; ModelFileFound = $info.Found })
        } elseif ($fields.Count -eq 2 -and $fields[0] -ceq 'MODEL' -and $fields[1]) {
            $models.Add($fields[1])
        }
    }
    return @{ Done = $done; Repos = $repos.ToArray(); Models = $models.ToArray() }
}

function Get-ImpactRepoListText {
    <#
    .SYNOPSIS
        The line of one repository copy in the list: its name, with a note when its
        docker_setup is missing or older than this GUI needs in REMOTE.
    #>
    param(
        [Parameter(Mandatory)][hashtable]$Repo,
        [int]$RequiredVersion = (Get-ImpactRequiredSetupVersion)
    )
    if (-not $Repo.HasDockerSetup) { return "$($Repo.Name)   (no docker_setup)" }
    if ($Repo.SetupVersion -lt $RequiredVersion) {
        $shown = if ($Repo.ModelFileFound) { "version $($Repo.SetupVersion)" } else { 'old version' }
        return "$($Repo.Name)   (docker_setup $($shown): update needed)"
    }
    return [string]$Repo.Name
}

function ConvertFrom-ImpactResultLine {
    <#
    .SYNOPSIS
        Reads the last result line of impact-get-repo or impact-update-setup:
        'IMPACT_RESULT status=<ok|error> code=<exit code> path=<path> reason=<word>'.
    .OUTPUTS
        @{ Status; Code; Path; Reason }, or $null when there is no such line.
    #>
    param([string[]]$Lines = @())
    for ($i = $Lines.Count - 1; $i -ge 0; $i--) {
        if (([string]$Lines[$i]).Trim() -cmatch '^IMPACT_RESULT status=(ok|error) code=(\d+) path=(\S*) reason=([a-z0-9_]*)$') {
            return @{ Status = $Matches[1]; Code = [int]$Matches[2]; Path = $Matches[3]; Reason = $Matches[4] }
        }
    }
    return $null
}

function Get-ImpactWorkstationCommandMessage {
    <#
    .SYNOPSIS
        A plain message for the reason word of impact-get-repo or impact-update-setup.
    #>
    param(
        [string]$Reason,
        [Parameter(Mandatory)][string]$Model,
        [string]$Contact = 'the administrator'
    )
    switch ($Reason) {
        'cloned'        { return "Your copy of $Model is ready." }
        'updated'       { return "docker_setup of your copy of $Model was updated. The new files are staged and go to GitHub with your next commit (for example at Stop). The next Start builds your image again." }
        'up_to_date'    { return "docker_setup of your copy of $Model is already up to date." }
        'exists'        { return "You already have a copy of $Model in your repository folder." }
        'target_in_use' { return "Another folder in your repository folder is called $Model. Rename or remove it first." }
        'no_copy'       { return "You have no copy of $Model in your repository folder." }
        'local_changes' { return "Your copy of $Model has changes in docker_setup that are not committed. Commit or undo them first (for example in the RStudio Git pane), then update again." }
        { $_ -in @('no_key', 'several_keys', 'key_unusable') } { return "Your key copy on the workstation is missing or cannot be used. Close IMPACT and start it again: the remote preparation sets up the key copy." }
        { $_ -in @('key_refused', 'no_access') } { return "GitHub refused your key for the repository of $Model. Check that your key is added to GitHub (https://github.com/settings/keys) and that you have access to the repository; if it is private, $Contact can arrange access." }
        'network'       { return 'The workstation could not reach GitHub. Please try again later.' }
        'busy'          { return 'Another command works in your repository folder right now. Please try again in a minute.' }
        'interrupted'   { return 'The command was interrupted (for example by a lost connection). Please try again.' }
        { $_ -in @('host_key', 'branch_missing', 'wrong_origin', 'no_docker_setup', 'extras_invalid', 'extras_clash', 'extras_not_ignored', 'unknown_model', 'model_invalid', 'not_member', 'not_prepared') } {
            return "The workstation is not set up correctly for $Model (reason: $Reason). Please tell $Contact."
        }
        default         { return "The command on the workstation ended with the reason '$Reason'. The details are in the log file; please tell $Contact if this happens again." }
    }
}

function Invoke-ImpactWorkstationCommand {
    <#
    .SYNOPSIS
        Runs impact-get-repo or impact-update-setup for one model on the workstation, as
        the person, and reads its result line.
    .OUTPUTS
        @{ Ok; Reason; Message; Output = <all lines> }
    #>
    param(
        [Parameter(Mandatory)][pscustomobject]$State,
        [Parameter(Mandatory)][ValidateSet('impact-get-repo', 'impact-update-setup')][string]$Command,
        [Parameter(Mandatory)][string]$Model
    )
    $contact = Get-ImpactAdminContactText -SiteSettings $State.Metadata['SiteSettings']
    $remoteCommand = '{0} {1} --github-name {2} 2>&1' -f $Command, (ConvertTo-PosixShellLiteral -Value $Model), (ConvertTo-PosixShellLiteral -Value $State.UserName)
    Write-Log "Running on the workstation: $remoteCommand" 'Info'
    $remoteHost = Get-RemoteHostString -State $State
    $lines = @(& ssh -n -i $State.Paths.SshPrivate -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 -o ServerAliveInterval=30 $remoteHost $remoteCommand 2>&1 | ForEach-Object { "$_" })
    Write-Log "$Command output: $((@($lines) | Select-Object -Last 15) -join ' | ')" 'Debug'
    $result = ConvertFrom-ImpactResultLine -Lines $lines
    if (-not $result) {
        $tail = (@($lines) | Select-Object -Last 5) -join "`n"
        return @{ Ok = $false; Reason = ''; Output = $lines; Message = "The workstation did not answer as expected (no result line from $Command). Check the connection and try again; if it happens again, please tell $contact.`n`n$tail" }
    }
    return @{
        Ok      = ($result.Status -eq 'ok')
        Reason  = $result.Reason
        Output  = $lines
        Message = (Get-ImpactWorkstationCommandMessage -Reason $result.Reason -Model $Model -Contact $contact)
    }
}

function Show-ImpactMessage {
    <#
    .SYNOPSIS
        A message box (NonInteractive: only the log, and the answer 'No' for a question).
        Returns 'OK', 'Yes' or 'No'.
    #>
    param([string]$Text, [string]$Title, [ValidateSet('Information','Warning','Error')][string]$Icon = 'Information', [ValidateSet('OK','YesNo')][string]$Buttons = 'OK')
    Write-Log "$($Title): $Text" $(if ($Icon -eq 'Error') { 'Error' } elseif ($Icon -eq 'Warning') { 'Warn' } else { 'Info' })
    if ($script:NonInteractive) { return $(if ($Buttons -eq 'YesNo') { 'No' } else { 'OK' }) }
    return [string]([System.Windows.Forms.MessageBox]::Show($Text, $Title, $Buttons, $Icon))
}

function Show-ImpactChoice {
    <#
    .SYNOPSIS
        A small dialog with one button per choice; returns the chosen text, or $null
        (NonInteractive: $null).
    #>
    param([string]$Text, [string]$Title, [string[]]$Choices)
    Write-Log "$($Title): $Text ($($Choices -join ', '))" 'Info'
    if ($script:NonInteractive) { return $null }
    $form = New-Object System.Windows.Forms.Form -Property @{ Text = $Title; Size = New-Object System.Drawing.Size(560, (170 + 40 * $Choices.Count)); FormBorderStyle = 'FixedDialog'; MaximizeBox = $false }
    Set-FormCenterOnCurrentScreen -Form $form
    Apply-ThemeToForm -Form $form
    $label = New-Object System.Windows.Forms.Label -Property @{ Text = $Text; Location = New-Object System.Drawing.Point(14, 12); Size = New-Object System.Drawing.Size(520, 80) }
    Style-Label -Label $label
    $form.Controls.Add($label)
    $picked = @{ Value = $null }
    $y = 100
    foreach ($c in $Choices) {
        $b = New-Object System.Windows.Forms.Button -Property @{ Text = $c; Location = New-Object System.Drawing.Point(14, $y); Size = New-Object System.Drawing.Size(520, 32); Tag = $c }
        Style-Button -Button $b -Variant 'secondary'
        $b.Add_Click({ param($sender) $picked.Value = [string]$sender.Tag; $form.Close() })
        $form.Controls.Add($b)
        $y += 40
    }
    [void]$form.ShowDialog()
    $form.Dispose()
    return $picked.Value
}

function Get-ImpactWorkstationPrefill {
    <#
    .SYNOPSIS
        The workstation address (and its account) to pre-fill in the location dialog.
    .DESCRIPTION
        First the settings file: the workstation used last (newest LastUsedUtc). Then
        WORKSTATION_IP from the first of the given .env files that has it. Returns a
        hashtable with Address, Account ($null when unknown) and Source ('settings',
        '.env' or $null when nothing was found).
    .PARAMETER EnvPaths
        The .env files to look in, in this order.
    #>
    param([string[]]$EnvPaths = @())
    $settings = Get-ImpactSettings
    $newest = $null
    foreach ($address in @($settings['Workstations'].Keys)) {
        $entry = $settings['Workstations'][$address]
        if (-not (Test-WorkstationIpAddress -Address $address)) { continue }
        if (-not $newest -or [string]$entry['LastUsedUtc'] -gt [string]$newest.LastUsedUtc) {
            $newest = [pscustomobject]@{ Address = $address; Account = $entry['Account']; LastUsedUtc = $entry['LastUsedUtc'] }
        }
    }
    if ($newest) { return @{ Address = $newest.Address; Account = $newest.Account; Source = 'settings' } }
    foreach ($ep in @($EnvPaths)) {
        if ($ep -and (Test-Path -LiteralPath $ep)) {
            # F100: Get-DotEnvValue also removes a comment after the value
            # ('WORKSTATION_IP=10.0.0.5  # lab PC'), which used to end up in the IP box and
            # then failed the IP check.
            $envValue = Get-DotEnvValue -Lines @(Get-Content -LiteralPath $ep -ErrorAction SilentlyContinue) -Name 'WORKSTATION_IP'
            if ($envValue) {
                Write-Log "Loaded WORKSTATION_IP from $ep" 'Debug'
                return @{ Address = $envValue; Account = $null; Source = '.env' }
            }
        }
    }
    return @{ Address = $null; Account = $null; Source = $null }
}

function Set-ImpactDockerContext {
    <#
    .SYNOPSIS
        Makes sure the Docker context for the workstation exists and points to the right
        account: creates it when it is missing, and corrects it when it points to another
        host, for example the shared account of version 2.0 (spec 7.6).
    .DESCRIPTION
        Returns 'Created', 'Updated', 'Unchanged' or 'Failed'. A failing docker command
        does not throw in PowerShell, so the exit codes are checked.
    .PARAMETER ContextName
        The name of the context, for example remote-192.0.2.10.
    .PARAMETER DockerHost
        The address Docker uses, for example ssh://alice@192.0.2.10.
    #>
    param([string]$ContextName, [string]$DockerHost)
    $names = @(& docker context ls --format '{{.Name}}' 2>$null)
    if ($names -contains $ContextName) {
        $current = "$(& docker context inspect $ContextName --format '{{.Endpoints.docker.Host}}' 2>$null)".Trim()
        if ($LASTEXITCODE -eq 0 -and [string]::Equals($current, $DockerHost, [System.StringComparison]::Ordinal)) { return 'Unchanged' }
        & docker context update $ContextName --docker "host=$DockerHost" 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Write-Log "Docker context $ContextName pointed to '$current'; it now points to $DockerHost." 'Info'
            return 'Updated'
        }
        return 'Failed'
    }
    & docker context create $ContextName --docker "host=$DockerHost" 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { return 'Created' }
    return 'Failed'
}

function Get-ImpactDefaultAccountName {
    <#
    .SYNOPSIS
        The workstation account a person gets by default: the GitHub user name in lower
        case, when it is a valid Linux account name (^[a-z][-a-z0-9_]{0,31}$, spec 5).
        Otherwise $null: then the administrator chose another name, and the person enters
        it once in the box "Workstation account".
    #>
    param([string]$UserName)
    if (-not $UserName) { return $null }
    $name = $UserName.ToLowerInvariant()
    if ($name -cmatch '^[a-z][-a-z0-9_]{0,31}\z') { return $name }
    return $null
}

function Select-Location {
    param([pscustomobject]$State)

    if ($script:NonInteractive) {
        Write-Log 'NonInteractive: using pre-set ContainerLocation from State.' 'Info'
        if (-not $State.ContainerLocation) {
            Write-Log 'NonInteractive: ContainerLocation not pre-set on state.' 'Error'
            return 'cancel'
        }
        if ($State.ContainerLocation -like 'REMOTE@*') {
            if (-not $State.RemoteHostIp) {
                Write-Log 'NonInteractive: RemoteHostIp not pre-set for remote mode.' 'Error'
                return 'cancel'
            }
            # The personal account: pre-set on the state, else the default from the user name.
            if (-not $State.RemoteUser) { $State.RemoteUser = Get-ImpactDefaultAccountName -UserName $State.UserName }
            if (-not $State.RemoteUser) {
                Write-Log 'NonInteractive: no workstation account pre-set, and the user name is no valid account name.' 'Error'
                return 'cancel'
            }
            $State.RemoteHost = New-RemoteHostString -RemoteUser $State.RemoteUser -Address $State.RemoteHostIp
            # The real folder comes from REPO_BASE of the workstation (remote preparation).
            $State.RemoteRepoBase = if ($State.RemoteRepoBase) { $State.RemoteRepoBase } else { (Get-RemoteAccountPaths -RemoteUser $State.RemoteUser).RepoBase }
        } else {
            $State.RemoteRepoBase = $null
        }
        return 'next'
    }

    Write-Log 'Opening container location selection dialog.' 'Info'

    $formConnection = New-Object System.Windows.Forms.Form -Property @{
        Text = 'Container Location - IMPACT NCD Germany'
        Size = New-Object System.Drawing.Size(480,300)
        Location = New-Object System.Drawing.Point(400,300)
        FormBorderStyle = 'FixedDialog'
        MaximizeBox = $false
    }
    Set-FormCenterOnCurrentScreen -Form $formConnection
    Apply-ThemeToForm -Form $formConnection

    $rtbConnectionInstruction = New-Object System.Windows.Forms.RichTextBox -Property @{
        Location = New-Object System.Drawing.Point(20,12)
        Size = New-Object System.Drawing.Size(430,58)
        Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Regular)
        ReadOnly = $true
        BorderStyle = 'None'
        BackColor = $formConnection.BackColor
        ScrollBars = 'None'
    }
    # F95: apply the theme to the box FIRST. Style-InfoBox sets one font for ALL text in
    # the box; when it ran after the text had been added (as before), it wiped out the
    # bold parts. The fonts below use the theme's Segoe UI (same as the credential dialog).
    Style-InfoBox -Box $rtbConnectionInstruction
    $rtbConnectionInstruction.SelectionFont = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $rtbConnectionInstruction.AppendText('Please choose whether you want to work locally')
    $rtbConnectionInstruction.SelectionFont = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Regular)
    $rtbConnectionInstruction.AppendText(' (e.g. for testing) ')
    $rtbConnectionInstruction.SelectionFont = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $rtbConnectionInstruction.AppendText('or remotely on the workstation')
    $rtbConnectionInstruction.SelectionFont = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Regular)
    $rtbConnectionInstruction.AppendText(' (e.g. running simulations for output)!')
    $formConnection.Controls.Add($rtbConnectionInstruction)

    $buttonLocal = New-Object System.Windows.Forms.Button -Property @{ Text = 'Local Container'; Location = New-Object System.Drawing.Point(20,72); Size = New-Object System.Drawing.Size(150,42) }
    Style-Button -Button $buttonLocal -Variant 'primary'
    $formConnection.Controls.Add($buttonLocal)

    $buttonRemote = New-Object System.Windows.Forms.Button -Property @{ Text = 'Remote Container'; Location = New-Object System.Drawing.Point(20,122); Size = New-Object System.Drawing.Size(150,42) }
    Style-Button -Button $buttonRemote -Variant 'secondary'
    $formConnection.Controls.Add($buttonRemote)

    $labelRemoteIP = New-Object System.Windows.Forms.Label -Property @{ Text = 'Remote IP Address'; Location = New-Object System.Drawing.Point(190,126); Size = New-Object System.Drawing.Size(140,22) }
    Style-Label -Label $labelRemoteIP
    $formConnection.Controls.Add($labelRemoteIP)

    # Pre-fill the address: first the workstation used last on this PC (settings file),
    # then WORKSTATION_IP from a .env file next to the GUI or one folder above it.
    $envPaths = @(
        (Join-Path $PSScriptRoot '.env'),
        (Join-Path (Split-Path $PSScriptRoot -Parent) '.env')
    )
    $prefill = Get-ImpactWorkstationPrefill -EnvPaths $envPaths
    $defaultIP = if ($prefill.Address) { [string]$prefill.Address } else { '' }
    if ($prefill.Source) { Write-Log "Workstation address pre-filled from $($prefill.Source)." 'Debug' }

    $textRemoteIP = New-Object System.Windows.Forms.TextBox -Property @{ Location = New-Object System.Drawing.Point(330,124); Size = New-Object System.Drawing.Size(120,24); Text = $defaultIP }
    Style-TextBox -TextBox $textRemoteIP
    $formConnection.Controls.Add($textRemoteIP)

    # The personal account on the workstation (spec 5). Pre-filled: the account used last
    # with this address (settings file), else the GitHub user name when it is a valid
    # account name. The administrator tells a person whose account has another name.
    $labelAccount = New-Object System.Windows.Forms.Label -Property @{ Text = 'Workstation account'; Location = New-Object System.Drawing.Point(190,154); Size = New-Object System.Drawing.Size(140,22) }
    Style-Label -Label $labelAccount
    $formConnection.Controls.Add($labelAccount)
    $defaultAccount = if ($prefill.Account) { [string]$prefill.Account } else { [string](Get-ImpactDefaultAccountName -UserName $State.UserName) }
    $textAccount = New-Object System.Windows.Forms.TextBox -Property @{ Location = New-Object System.Drawing.Point(330,152); Size = New-Object System.Drawing.Size(120,24); Text = $defaultAccount }
    Style-TextBox -TextBox $textAccount
    $formConnection.Controls.Add($textAccount)

    $checkBoxDebug = New-Object System.Windows.Forms.CheckBox -Property @{ Text = 'Enable Debug Mode (show detailed progress messages)'; Location = New-Object System.Drawing.Point(20,180); Size = New-Object System.Drawing.Size(380,22); Checked = $false }
    Style-CheckBox -CheckBox $checkBoxDebug
    $formConnection.Controls.Add($checkBoxDebug)

    $buttonBack = New-Object System.Windows.Forms.Button -Property @{ Text = [char]0x2190 + ' Back'; Location = New-Object System.Drawing.Point(20,218); Size = New-Object System.Drawing.Size(100,32) }
    Style-Button -Button $buttonBack -Variant 'secondary'
    $formConnection.Controls.Add($buttonBack)

    # "Renew key" (spec 7.1): a new key pair, then GitHub and the administrator.
    $buttonRenew = New-Object System.Windows.Forms.Button -Property @{ Text = 'Renew key'; Location = New-Object System.Drawing.Point(330,218); Size = New-Object System.Drawing.Size(120,32) }
    Style-Button -Button $buttonRenew -Variant 'secondary'
    $buttonRenew.Add_Click({ [void](Invoke-ImpactKeyRenewal -State $State) })
    $formConnection.Controls.Add($buttonRenew)
    $buttonBack.Add_Click({
        $formConnection.Tag = 'back'
        $formConnection.DialogResult = [System.Windows.Forms.DialogResult]::Abort
        $formConnection.Close()
    })

    $State.ContainerLocation = $null

    $buttonLocal.Add_Click({
        $State.Flags.Debug = $checkBoxDebug.Checked
        $script:GlobalDebugFlag = $State.Flags.Debug
        $State.ContainerLocation = 'LOCAL'
        $State.RemoteHost = $null
        $State.RemoteHostIp = $null
        $State.RemoteRepoBase = $null
        Write-Log 'User selected LOCAL container location.' 'Info'
        $formConnection.DialogResult = [System.Windows.Forms.DialogResult]::Yes
        $formConnection.Close()
    })

    $buttonRemote.Add_Click({
        $State.Flags.Debug = $checkBoxDebug.Checked
        $script:GlobalDebugFlag = $State.Flags.Debug
        $userProvidedIP = $textRemoteIP.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($userProvidedIP)) {
            [System.Windows.Forms.MessageBox]::Show('Please enter a valid IP address for the remote host.', 'Invalid IP Address', 'OK', 'Error') | Out-Null
            return
        }
        # F23: the old pattern only checked the shape, so '999.1.2.3' was accepted and only
        # failed later as an unreachable workstation. Test-WorkstationIpAddress also checks
        # that each number is 0-255.
        if (-not (Test-WorkstationIpAddress -Address $userProvidedIP)) {
            [System.Windows.Forms.MessageBox]::Show("'$userProvidedIP' is not a valid IP address.`n`nPlease enter four numbers from 0 to 255, separated by dots and without leading zeros (for example 192.168.1.100).", 'Invalid IP Format', 'OK', 'Error') | Out-Null
            return
        }
        $account = $textAccount.Text.Trim()
        if ($account -cnotmatch '^[a-z][-a-z0-9_]{0,31}\z') {
            [System.Windows.Forms.MessageBox]::Show("'$account' is not a valid workstation account name.`n`nThe name starts with a lower-case letter, followed by up to 31 lower-case letters, digits, '-' or '_'. Usually it is your GitHub username in lower case; the administrator tells you when your account has another name.", 'Invalid account name', 'OK', 'Error') | Out-Null
            return
        }
        $State.RemoteUser = $account
        $State.RemoteHostIp = $userProvidedIP
        $State.RemoteHost = New-RemoteHostString -RemoteUser $State.RemoteUser -Address $userProvidedIP
        # The real folder comes from REPO_BASE of the workstation (remote preparation).
        $State.RemoteRepoBase = (Get-RemoteAccountPaths -RemoteUser $State.RemoteUser).RepoBase
        $State.ContainerLocation = "REMOTE@$userProvidedIP"
        Write-Log "User selected REMOTE container location at IP=$userProvidedIP." 'Info'
        # Remember the workstation and its account for the next session.
        [void](Save-ImpactSettings -Address $userProvidedIP -Account $State.RemoteUser)
        $formConnection.DialogResult = [System.Windows.Forms.DialogResult]::No
        $formConnection.Close()
    })

    $result = $formConnection.ShowDialog()
    if ($result -eq [System.Windows.Forms.DialogResult]::Yes -or $result -eq [System.Windows.Forms.DialogResult]::No) {
        return 'next'
    }
    if ($formConnection.Tag -eq 'back') {
        Write-Log 'User navigated back from location dialog.' 'Info'
        return 'back'
    }

    Write-Log 'No container location selected.' 'Warn'
    return 'cancel'
}

# ══════════════════════════════════════════════════════════════════════════════
#  Container lifecycle - EXTRACTED from Show-ContainerManager event handlers
# ══════════════════════════════════════════════════════════════════════════════

<#
.SYNOPSIS Reads the base image name from the first FROM line of a Dockerfile.
.DESCRIPTION The "Image build failed" fallback in the Start handler builds the
             prerequisite image locally. 'docker build' only uses that local image
             for the main build if it has exactly the name that the main
             Dockerfile names in its FROM line. This function finds that name, so
             IMPACT does not depend on a name written into its own code.
             Rules (a simplified version of Docker's own reading of the file):
             - empty lines and lines starting with '#' (comments and parser
               directives such as '# syntax=...') are skipped;
             - 'ARG' lines before the first FROM are skipped (they set build
               variables, they do not name an image);
             - options such as '--platform=linux/amd64' after FROM are skipped;
             - 'AS <stage>' after the image name is ignored.
             Returns $null when there is no FROM line, when the image name uses a
             build variable (for example FROM ${BASE}), which cannot be resolved
             here, or when it is 'scratch' (Docker's empty image).
.PARAMETER Content The Dockerfile text: one string with line breaks, or an array
             of lines as returned by Get-Content or by ssh.
.OUTPUTS [string] the image name, e.g. 'kalleef/prerequisite.impactncdger:latest', or $null.
.EXAMPLE Get-DockerfileBaseImage -Content (Get-Content -LiteralPath $dockerfilePath)
#>
function Get-DockerfileBaseImage {
    param(
        # AllowNull/AllowEmptyCollection: a missing or empty file should give $null,
        # not a parameter-binding error.
        [AllowNull()][AllowEmptyCollection()][string[]]$Content
    )
    if (-not $Content) { return $null }
    # Join and split again, so one string with line breaks and an array of lines are
    # handled the same way. '\r?\n' also handles Windows line endings (CRLF).
    $lines = ($Content -join "`n") -split "\r?\n"
    foreach ($line in $lines) {
        $trimmed = $line.Trim()
        if ($trimmed -eq '' -or $trimmed.StartsWith('#')) { continue }
        # PowerShell's -match ignores upper/lower case, so 'from' and 'FROM' both match.
        if ($trimmed -match '^ARG\s') { continue }
        if ($trimmed -match '^FROM\s+(.+)$') {
            # Split the rest of the line into words and drop options that start with '--'.
            $words = @($matches[1].Trim() -split '\s+' | Where-Object { $_ -and -not $_.StartsWith('--') })
            if ($words.Count -eq 0) { return $null }
            $image = $words[0]
            # A '$' means a build variable (FROM $BASE or FROM ${BASE}); we cannot know its value.
            if ($image.Contains('$') -or $image -eq 'scratch') { return $null }
            return $image
        }
        # The first instruction that is neither a comment, ARG nor FROM means the file
        # does not start with FROM, which Docker would reject anyway.
        return $null
    }
    return $null
}

<#
.SYNOPSIS Value for GIT_SSH_COMMAND inside the IMPACT container.
.DESCRIPTION Git (also when started from the RStudio Git pane) uses this command
             to reach GitHub. It points at the user's private key and at a
             known_hosts file in the rstudio user's home directory, which
             Get-ContainerSshSetupCommand fills with github.com's host key.
             StrictHostKeyChecking=accept-new trusts github.com on first contact
             if that pre-fill failed (e.g. no network at container start), and
             still refuses a host key that differs from a stored one.
#>
function Get-ContainerGitSshCommand {
    param([Parameter(Mandatory)][string]$UserName)
    $keyPath   = "/home/rstudio/.ssh/id_ed25519_$UserName"
    $knownHost = '/home/rstudio/.ssh/known_hosts'
    return "ssh -i $keyPath -o IdentitiesOnly=yes -o UserKnownHostsFile=$knownHost -o StrictHostKeyChecking=accept-new"
}

<#
.SYNOPSIS Shell command (run as root via 'docker exec') that prepares SSH for git.
.DESCRIPTION 1. Copies the read-only mounted private key to ~rstudio/.ssh, strips
                Windows CR characters, sets mode 600 and rstudio ownership.
             2. Writes github.com's host keys to ~rstudio/.ssh/known_hosts with
                ssh-keyscan, run inside the container. The host's own known_hosts
                is not used: on many Windows machines it has no github.com entry
                (or is missing entirely), which made 'git pull' fail with
                "Host key verification failed".
             Prints KEY_FIXED at the end so the caller can confirm it ran.
             -Remote (version 2.1, REMOTE): the image's own start-up (docker_setup version
             2, git-identity.sh) has already copied the key with the right owner, stored
             GitHub's published host keys and set git's SSH command. The command then only
             checks that result and writes nothing: no key scan (whose keys SSH would use
             under 'ssh -F' or a person's own HostKeyAlias), no change of owners, nothing
             in a mounted .ssh folder. LOCAL keeps the steps below unchanged (LOCAL
             guarantee, spec 7.7), also for images of an older docker_setup.
             The docker_setup tests (tests/docker_setup/run-tests.sh) read the lines of
             $remoteSteps from this file and run them against the real image.
#>
function Get-ContainerSshSetupCommand {
    param(
        [Parameter(Mandatory)][string]$UserName,
        [string]$ContainerUid = '1000',
        [string]$ContainerGid = '1000',
        [switch]$Remote
    )
    $sshDir    = '/home/rstudio/.ssh'
    $keySource = "/keys/id_ed25519_$UserName"
    $keyTarget = "$sshDir/id_ed25519_$UserName"
    $knownHost = "$sshDir/known_hosts"
    $owner     = "${ContainerUid}:${ContainerGid}"

    $steps = @(
        "mkdir -p $sshDir",
        "chmod 700 $sshDir",
        "tr -d '\r' < $keySource > $keyTarget",
        "chmod 600 $keyTarget",
        "touch $knownHost",
        # Keep existing lines except old github.com entries, then add fresh ones.
        # '|| true' keeps a failed scan (e.g. no network yet) from aborting the
        # chain, so the ownership fix below still runs; accept-new in
        # GIT_SSH_COMMAND then records github.com on the first pull.
        "{ grep -v '^github.com ' $knownHost 2>/dev/null; ssh-keyscan -T 10 -t ed25519,ecdsa,rsa github.com 2>/dev/null || true; } > $knownHost.tmp",
        "mv $knownHost.tmp $knownHost",
        "chmod 644 $knownHost",
        "chown -R $owner $sshDir",
        "echo KEY_FIXED"
    )
    $remoteSteps = @(
        "test -f $keyTarget",
        "test -s $knownHost",
        "echo KEY_FIXED"
    )
    if ($Remote) { return ($remoteSteps -join ' && ') }
    return ($steps -join ' && ')
}

<#
.SYNOPSIS Turn a repository folder name into a name Docker accepts (pure logic).
.DESCRIPTION The repository folder name is reused in several Docker places: the
             container name ("<repo>_<user>"), the image name (lower-cased), the
             REPO_NAME build argument and the folder inside the container
             (/home/rstudio/<repo>). Docker only accepts plain letters, digits and
             single '.', '_' or '-' between them. A folder such as
             'IMPACTncd_Germany - Kopie' or 'IMPACTncd_Germany-main (1)' therefore
             made Start fail with a generic "Docker build failed" message.
             Names that are already valid are returned UNCHANGED, so normal users
             keep exactly the container and image names they had before.
             Otherwise: accents are removed (a-umlaut becomes a), every run of other
             characters becomes one '_', and separators at the start/end are dropped.
.PARAMETER Name The folder name (leaf only, not a full path).
.OUTPUTS   [string] The safe name, or '' when nothing usable is left (for example a
           name made only of symbols). The caller must handle the empty case.
#>
function ConvertTo-DockerSafeRepoName {
    param([string]$Name)

    if ([string]::IsNullOrWhiteSpace($Name)) { return '' }

    # Already valid? Docker's image-name rule (checked on the lower-cased name) is the
    # stricter of the two rules; a name that passes it is also a valid container name.
    # The first test makes sure the ORIGINAL name is plain ASCII: some non-ASCII letters
    # (for example the Kelvin sign) turn into ASCII letters when lower-cased.
    # -cmatch (case-sensitive) is used on purpose: with case-insensitive matching .NET
    # lets some non-ASCII letters match [a-z].
    if ($Name -cmatch '^[A-Za-z0-9._-]+$' -and
        $Name.ToLowerInvariant() -cmatch '^[a-z0-9]+((\.|_|__|-+)[a-z0-9]+)*$') { return $Name }

    # Replace accented letters by their plain letter (e-acute -> e, o-umlaut -> o):
    # FormD splits a letter from its accent, then we drop the accent marks.
    # Sharp s has no plain form, so it is mapped by hand.
    $decomposed = $Name.Replace([string][char]0x00DF, 'ss').Normalize([System.Text.NormalizationForm]::FormD)
    $plain = -join ($decomposed.ToCharArray() | Where-Object {
        [System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($_) -ne [System.Globalization.UnicodeCategory]::NonSpacingMark
    })

    # Every run of characters that are not plain ASCII letters/digits becomes ONE separator.
    # A lone '.', '_' or '-' is kept as it is (so 'IMPACTncd_Germany-main' style names stay
    # readable); anything else (spaces, brackets, several separators in a row) becomes '_'.
    # -creplace/-cmatch: case-sensitive for the same reason as above.
    $safe = $plain -creplace '[^A-Za-z0-9]+', {
        if ($_.Value -cmatch '^[._-]$') { $_.Value } else { '_' }
    }

    # Docker names must start (and image names must end) with a letter or digit.
    return $safe.Trim('.', '_', '-')
}

<#
.SYNOPSIS Build the argument list for 'docker run' (pure logic, nothing is started).
.DESCRIPTION Returns the arguments that start the IMPACT container, in the order in
             which docker receives them. The Start button of the GUI calls this
             function and hands the result to docker, so this is the ONLY place where
             that list is written.
             The function only puts texts together: it does not run docker, does not
             look at the disk and does not change $State. That is why it can be tested
             without Docker.
             The tests 'LOCAL start arguments: stored reference' in tests/Unit.Tests.ps1
             compare the complete list with stored lists. When something is changed
             here on purpose, those stored lists must be updated in the same change.
.PARAMETER State        The session state. Used here: ContainerLocation ('LOCAL' or
                        'REMOTE@<ip>'), ContainerName, Password, SelectedRepo, UserName.
.PARAMETER Port         Port under which RStudio is reachable. It must not be empty.
                        The Start button checks the Port box (Test-PortValue) before
                        it calls this function, so an empty box never gets this far.
.PARAMETER UseVolumes   $true: results and synthpop are kept in two Docker volumes (the
                        caller creates them first). $false: the two folders are mounted.
.PARAMETER HighCompute  $true adds '--cpus 32 -m 384g', on the workstation only.
.PARAMETER CustomParams Text of the 'Custom Params' box; added right after the port.
.PARAMETER ImageName    Name of the Docker image; always the last argument.
.PARAMETER ProjectRoot  The repository folder (LOCAL: Windows path, REMOTE: Linux path).
.PARAMETER OutputDir    Result folder from the YAML file.
.PARAMETER SynthpopDir  Synthpop folder from the YAML file.
.PARAMETER SshKeyPath   The private key file that is mounted for git; used unchanged.
.PARAMETER ContainerUid User id of the rstudio user inside the container.
.PARAMETER ContainerGid Group id of the rstudio user inside the container.
.OUTPUTS   The arguments as a list of texts: 'run' first, the image name last.
#>
function Build-DockerRunCommand {
    param(
        [pscustomobject]$State,
        [string]$Port          = '8787',
        [bool]$UseVolumes      = $false,
        [bool]$HighCompute     = $false,
        [string]$CustomParams  = '',
        [string]$ImageName,
        [string]$ProjectRoot,
        [string]$OutputDir,
        [string]$SynthpopDir,
        [string]$SshKeyPath,
        [string]$ContainerUid  = '1000',
        [string]$ContainerGid  = '1000',
        # REMOTE (spec 6.4 step 5): the model's storage folder on each allowed disk, shown
        # inside the container under the same path, so the paths of sim_design.yaml are
        # valid there too. Empty in LOCAL.
        [string[]]$StorageFolders = @()
    )

    # The repository folder in the form Docker uses. LOCAL: 'C:\repos\x' becomes
    # '/c/repos/x'. REMOTE: the Linux path on the workstation is used as it is.
    $repoMountSource = if ($State.ContainerLocation -eq 'LOCAL') { Convert-PathToDockerFormat -Path $ProjectRoot } else { $ProjectRoot }
    # F13: in LOCAL mode RStudio is published on 127.0.0.1 only, so nobody else on the
    # same Wi-Fi or network can reach the login page (and, after a login, the GitHub
    # key). The GUI shows http://localhost:<port>, which keeps working. On the
    # workstation the colleague's PC must reach the port, so REMOTE is published on all
    # interfaces.
    # LOCAL and REMOTE in tunnel mode: published on 127.0.0.1 only (F13, spec 7.2 step 6),
    # so only this PC (LOCAL) or the tunnel on the workstation (REMOTE) reaches it.
    # REMOTE direct: on every interface, as in version 2.0 (the way back).
    $accessMode = Get-ImpactAccessMode -State $State
    $publishSpec = if ($State.ContainerLocation -eq 'LOCAL' -or $accessMode -eq 'tunnel') { "127.0.0.1:${Port}:8787" } else { "${Port}:8787" }

    # The user and group numbers of the container's user rstudio. LOCAL: USERID and
    # GROUPID, the variables of the Rocker image (as in version 2.0). REMOTE: IMPACT_UID
    # and IMPACT_GID, which docker_setup version 2 reads (spec 8.2): the numbers of the
    # person's account and of the shared group, set without changing mounted folders.
    $idArgs = if ($State.ContainerLocation -eq 'LOCAL') {
        @('-e',"USERID=$ContainerUid",'-e',"GROUPID=$ContainerGid")
    } else {
        @('-e',"IMPACT_UID=$ContainerUid",'-e',"IMPACT_GID=$ContainerGid")
    }
    # The RStudio password (spec 7.8). LOCAL: as in version 2.0, in the container's
    # settings on the person's own PC. REMOTE: not in the settings, where every account with
    # Docker rights could read it; the GUI sets it after the start-up through the encrypted
    # connection (Set-ImpactContainerPassword).
    $passwordArgs = if ($State.ContainerLocation -eq 'LOCAL') { @('-e',"PASSWORD=$($State.Password)") } else { @() }
    $dockerArgs = @('run','-d','--rm','--name',$State.ContainerName) + $passwordArgs + @(
        '-e','DISABLE_AUTH=false') + $idArgs + @(
        '-e',"CONTAINER_REPO_NAME=$($State.SelectedRepo)",
        '-e','SYNC_ENABLED=false',
        '-e',"GIT_SSH_COMMAND=$(Get-ContainerGitSshCommand -UserName $State.UserName)",
        '--mount',"type=bind,source=$repoMountSource,target=/home/rstudio/$($State.SelectedRepo)",
        '-p',$publishSpec
    )

    # Tokenise like a shell (quotes keep a value with spaces together, no empty
    # arguments), see Split-DockerCustomParams (F102).
    # REMOTE (spec 7.6): only the allowed list. The Start button checks it first and
    # explains a refusal; this check is the safety net.
    if ($CustomParams) {
        $customTokens = @(Split-DockerCustomParams -Text $CustomParams)
        if ($State.ContainerLocation -ne 'LOCAL') {
            $paramsProblem = Get-ImpactCustomParamsProblem -Tokens $customTokens
            if ($paramsProblem) { throw $paramsProblem }
        }
        $dockerArgs += $customTokens
    }

    # REMOTE (spec 7.6): every new start runs without Docker volumes, whatever the
    # control says; the folders are mounted directly.
    if ($State.ContainerLocation -ne 'LOCAL') { $UseVolumes = $false }

    $volOut = ''
    $volSyn = ''
    if ($UseVolumes) {
        # Volume names include the container name (repo + user), so two repos of the
        # same user no longer share one volume (F48).
        $volNames = Get-ImpactVolumeNames -ContainerName $State.ContainerName
        $volOut = $volNames.Output
        $volSyn = $volNames.Synthpop
        $dockerArgs += @('-v',"$($volOut):/home/rstudio/$($State.SelectedRepo)/outputs",
                         '-v',"$($volSyn):/home/rstudio/$($State.SelectedRepo)/inputs/synthpop")
    } else {
        # Bind mode: the two folders from the YAML file are mounted directly. The
        # repository itself is already mounted above, so only these two are added here.
        $outDocker = if ($State.ContainerLocation -eq 'LOCAL') { Convert-PathToDockerFormat -Path $OutputDir } else { $OutputDir }
        $synDocker = if ($State.ContainerLocation -eq 'LOCAL') { Convert-PathToDockerFormat -Path $SynthpopDir } else { $SynthpopDir }
        $dockerArgs += @('--mount',"type=bind,source=$outDocker,target=/home/rstudio/$($State.SelectedRepo)/outputs",
                         '--mount',"type=bind,source=$synDocker,target=/home/rstudio/$($State.SelectedRepo)/inputs/synthpop")
    }

    if ($HighCompute -and $State.ContainerLocation -like 'REMOTE@*') {
        $dockerArgs += @('--cpus','32','-m','384g')
    }

    # F01/F04: record how this container is started (volume mode, result folders, volume
    # names) as Docker labels. A GUI that is closed and reopened reads them back
    # (Get-ContainerRuntimeInfo), for LOCAL and REMOTE alike, so Stop can still copy
    # the results to the right folders.
    # F84: -RepoPath also records WHICH repository folder is mounted, so a reopened GUI
    # can notice when the user selected a different clone with the same folder name.
    $dockerArgs += @(Get-ImpactContainerLabelArgs -UseVolumes $UseVolumes -OutputDir $OutputDir -SynthpopDir $SynthpopDir -VolumeOutput $volOut -VolumeSynthpop $volSyn -RepoPath $ProjectRoot)
    # REMOTE: the labels of spec 6.5 that say whose container this is. The workstation
    # commands and the GUI find containers by them. impact.setup_version comes from the
    # image (docker_setup/Dockerfile.IMPACTncdGER). impact.access says how the port is
    # published: 'tunnel' (127.0.0.1 only, reached through the tunnel) or 'direct' (on
    # every network interface, as in version 2.0). LOCAL keeps its
    # labels unchanged (LOCAL guarantee, spec 7.7).
    if ($State.ContainerLocation -ne 'LOCAL') {
        $dockerArgs += @('--label', "impact.account=$($State.RemoteUser)",
                         '--label', "impact.github_user=$($State.UserName)",
                         '--label', "impact.gui_version=$((Get-BuildInfo).Version)",
                         '--label', "impact.access=$accessMode")
    }

    # Only the private key is mounted from the host. The github.com host key is
    # written inside the container by Get-ContainerSshSetupCommand, so the
    # container does not depend on the host's known_hosts file.
    if ($State.ContainerLocation -ne 'LOCAL') {
        foreach ($folder in @($StorageFolders | Where-Object { $_ })) { $dockerArgs += @('--mount', "type=bind,source=$folder,target=$folder") }
    }
    $dockerArgs += @('--mount',"type=bind,source=$SshKeyPath,target=/keys/id_ed25519_$($State.UserName),readonly",
                     '--workdir',"/home/rstudio/$($State.SelectedRepo)",
                     $ImageName)

    return $dockerArgs
}

# ══════════════════════════════════════════════════════════════════════════════
#  Docker volume helpers (used by the Start and Stop buttons of the GUI)
# ══════════════════════════════════════════════════════════════════════════════

<#
.SYNOPSIS Names of the two Docker volumes used in 'Use Docker Volumes' mode.
.DESCRIPTION The names contain the container name, which is "<repo>_<user>". Older
             versions used only the user name, so two repositories of the same user
             shared (and mixed) one pair of volumes (F48). Characters Docker does not
             allow in volume names are replaced by '_'.
#>
function Get-ImpactVolumeNames {
    param([string]$ContainerName)
    $safe = $ContainerName -replace '[^a-zA-Z0-9_.-]','_'
    return [pscustomobject]@{
        Output   = "impactncd_output_$safe"
        Synthpop = "impactncd_synthpop_$safe"
    }
}

function Get-ImpactOldVolumeNames {
    <#
    .SYNOPSIS
        The names version 2.0 gave its two Docker volumes: impactncd_germany_output_<user>
        and impactncd_germany_synthpop_<user> (spec 7.6).
    .DESCRIPTION
        Version 2.0 named them after the GitHub user name only. Such a volume can hold the
        only copy of results of a session that was never copied back, so a REMOTE Start
        looks for these names too. No target folder is recorded for them.
    #>
    param([Parameter(Mandatory)][string]$UserName)
    # Version 2.0 replaced every character other than letters, digits and '_' with '_'
    # (for example 'jane-doe' gave impactncd_germany_output_jane_doe).
    return [pscustomobject]@{
        Output   = ("impactncd_germany_output_$UserName" -replace '[^a-zA-Z0-9_]', '_')
        Synthpop = ("impactncd_germany_synthpop_$UserName" -replace '[^a-zA-Z0-9_]', '_')
    }
}

function Select-ImpactLeftoverTarget {
    <#
    .SYNOPSIS
        The folder a leftover volume is copied back to.
    .DESCRIPTION
        LOCAL (as before): the folder recorded when the volume was created, else the
        folder of sim_design.yaml. REMOTE: the recorded folder only when it lies inside one
        of the model's storage folders (spec 6.4); otherwise, and for volumes of version 2.0
        that record no folder, the folder of sim_design.yaml, which the storage routine has
        checked. The person sees the folder and decides before anything is copied.
    #>
    param(
        [Parameter(Mandatory)][pscustomobject]$State,
        [string]$RecordedDir,
        [string]$CurrentDir,
        [string[]]$StorageFolders = @()
    )
    if ($State.ContainerLocation -eq 'LOCAL') {
        if ($RecordedDir) { return $RecordedDir }
        return $CurrentDir
    }
    if ($RecordedDir) {
        foreach ($folder in $StorageFolders) {
            if ($RecordedDir -ceq $folder -or (Test-ImpactPathIsBelow -Child $RecordedDir -Parent $folder)) { return $RecordedDir }
        }
    }
    return $CurrentDir
}

<#
.SYNOPSIS Splits the 'Custom Params' text box into separate docker arguments.
.DESCRIPTION Works like a simple shell: whitespace separates arguments, and text in
             single or double quotes stays together (the quotes are removed). Empty
             arguments are never produced. Backslashes are kept as they are, so
             Windows paths survive. Splitting on spaces alone (the old behaviour)
             produced empty arguments, which docker then took as the image name, and
             cut quoted values in half (F102).
#>
function Split-DockerCustomParams {
    param([string]$Text)
    $tokens = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($Text)) { return }
    $current = New-Object System.Text.StringBuilder
    $inToken = $false
    $quote = [char]0
    foreach ($ch in $Text.ToCharArray()) {
        if ($quote -ne [char]0) {
            # Inside quotes: everything up to the matching quote belongs to the token.
            if ($ch -eq $quote) { $quote = [char]0 } else { [void]$current.Append($ch) }
            continue
        }
        if ($ch -eq [char]'"' -or $ch -eq [char]"'") { $quote = $ch; $inToken = $true; continue }
        if ([char]::IsWhiteSpace($ch)) {
            if ($inToken) { $tokens.Add($current.ToString()); [void]$current.Clear(); $inToken = $false }
            continue
        }
        [void]$current.Append($ch)
        $inToken = $true
    }
    # A missing closing quote is forgiven: the rest of the text becomes the last token.
    if ($inToken) { $tokens.Add($current.ToString()) }
    return $tokens.ToArray()
}

# Variables of the container's settings that IMPACT sets itself, or that change the
# account or its rights inside the container (the Rocker image reads USER, ROOT, UMASK,
# RUNROOTLESS and DEFAULT_USER). Custom Params in REMOTE must not set them (spec 7.6);
# every name that starts with IMPACT_ is refused as well.
$script:ImpactReservedEnvNames = @('PASSWORD', 'DISABLE_AUTH', 'USERID', 'GROUPID', 'USER', 'ROOT', 'UMASK',
    'RUNROOTLESS', 'DEFAULT_USER', 'CONTAINER_REPO_NAME', 'SYNC_ENABLED', 'GIT_SSH_COMMAND')

function Test-ImpactPortTakenError {
    <#
    .SYNOPSIS
        Does this error of 'docker run' say that the published port is taken?
    #>
    param([string]$Text)
    return [bool]($Text -match '(?i)port is already allocated|address already in use')
}

function Set-ImpactPublishPort {
    <#
    .SYNOPSIS
        A copy of the 'docker run' arguments with another port in the '-p' argument of
        RStudio ('127.0.0.1:<port>:8787' or '<port>:8787'). Used when Docker reports the
        chosen workstation port as taken at the start (spec 7.2 step 5).
    #>
    param(
        [Parameter(Mandatory)][string[]]$Arguments,
        [Parameter(Mandatory)][string]$Port
    )
    $copy = @($Arguments)
    for ($i = 0; $i -lt $copy.Count - 1; $i++) {
        if ($copy[$i] -ceq '-p' -and $copy[$i + 1] -match '^(127\.0\.0\.1:)?\d+:8787$') {
            $copy[$i + 1] = '{0}{1}:8787' -f $Matches[1], $Port
        }
    }
    return $copy
}

function Invoke-ImpactDockerRun {
    <#
    .SYNOPSIS
        Runs 'docker run' with the list of Build-DockerRunCommand (the Docker context in
        front) and returns its output and exit code.
    .DESCRIPTION
        REMOTE through the tunnel (spec 7.2 step 5): when Docker reports the published port
        as taken, because a colleague started at the same moment, the container of the
        failed attempt is removed (it carries this person's container name, in case Docker
        kept it), the next free workstation port is chosen and the start repeated, at most
        MaxRetries times. LOCAL and REMOTE direct run once, as before.
    .OUTPUTS
        @{ Output; ExitCode; Port = <the new workstation port, or $null when unchanged> }
    #>
    param(
        [Parameter(Mandatory)][pscustomobject]$State,
        [Parameter(Mandatory)][string[]]$Arguments,
        [int]$MaxRetries = 3
    )
    $output = & docker @Arguments 2>&1
    $exitCode = $LASTEXITCODE
    $port = $null
    $tries = 0
    while ($exitCode -ne 0 -and $tries -lt $MaxRetries -and (Get-ImpactAccessMode -State $State) -eq 'tunnel' -and (Test-ImpactPortTakenError -Text ([string]$output))) {
        $tries++
        & docker @(Get-DockerContextArgs -State $State) rm -f $State.ContainerName 2>&1 | Out-Null
        $next = Select-ImpactWorkstationPort -State $State
        if (-not $next) { break }
        Write-Log "The workstation port was taken at the start; trying port $next." 'Warn'
        $port = [string]$next
        $Arguments = @(Set-ImpactPublishPort -Arguments $Arguments -Port $port)
        $output = & docker @Arguments 2>&1
        $exitCode = $LASTEXITCODE
    }
    return @{ Output = $output; ExitCode = $exitCode; Port = $port }
}

function Get-ImpactCustomParamsProblem {
    <#
    .SYNOPSIS
        Checks the Custom Params of a REMOTE start against the allowed list of spec 7.6.
        Returns $null when they are allowed, otherwise a message for the person.
    .DESCRIPTION
        Allowed: --shm-size, --cpus, -m or --memory, --memory-swap, --gpus, --ulimit, each
        with its value as the next argument or after '=' (long names only), and
        -e NAME=value or --env NAME=value for names IMPACT does not use itself. Each value
        must have the form Docker expects (for example 8g, 4, 1.5, nofile=1024:2048).
        The list protects against mistakes such as switching off the RStudio login
        (-e DISABLE_AUTH=true) or a second port. Options are compared with exact case,
        like Docker does.
    .PARAMETER Tokens
        The arguments as Split-DockerCustomParams returns them.
    #>
    param([string[]]$Tokens = @())
    $allowedText = 'In REMOTE, Custom Params accept only: --shm-size, --cpus, -m or --memory, --memory-swap, --gpus, --ulimit, and -e NAME=value for names that IMPACT does not set itself.'
    $sizePattern = '^\d+(\.\d+)?[bkmgBKMG]?$'
    $patterns = @{
        '--shm-size'    = $sizePattern
        '--cpus'        = '^\d+(\.\d+)?$'
        '--memory'      = $sizePattern
        '--memory-swap' = '^(-1|\d+(\.\d+)?[bkmgBKMG]?)$'
        '--gpus'        = '^[A-Za-z0-9=,:."]+$'
        '--ulimit'      = '^[a-z]+=-?\d+(:-?\d+)?$'
        '--env'         = ''
    }
    $i = 0
    while ($i -lt $Tokens.Count) {
        $token = [string]$Tokens[$i]
        $option = $token
        $value = $null
        if ($token -cmatch '^(--[a-z-]+)=(.*)$') { $option = $Matches[1]; $value = $Matches[2] }
        if ($option -ceq '-m') { $option = '--memory' }
        elseif ($option -ceq '-e') { $option = '--env' }
        # The keys are compared with exact case (Docker's options are lower case).
        $known = @($patterns.Keys | Where-Object { $_ -ceq $option })
        if ($known.Count -eq 0) { return "'$token' is not allowed. $allowedText" }
        if ($null -eq $value) {
            if ($i + 1 -ge $Tokens.Count) { return "'$token' needs a value. $allowedText" }
            $value = [string]$Tokens[$i + 1]
            $i += 2
        } else {
            $i += 1
        }
        if ($option -ceq '--env') {
            if ($value -notmatch '^([A-Za-z_][A-Za-z0-9_]*)=(.*)$') { return "'$value' is not of the form NAME=value. $allowedText" }
            $envName = $Matches[1]
            if ($Matches[2] -match '[\x00-\x1f\x7f]') { return "The value of $envName contains a control character." }
            if ($script:ImpactReservedEnvNames -contains $envName -or $envName -like 'IMPACT_*') {
                return "The variable $envName is set by IMPACT itself (or changes the account in the container) and cannot be given in Custom Params."
            }
        } elseif ($value -cnotmatch $patterns[$option]) {
            return "'$value' is not a valid value for $option."
        }
    }
    return $null
}

<#
.SYNOPSIS The '--label' arguments that record how a container was started.
.DESCRIPTION Docker keeps labels with the container, so they can be read back with
             'docker inspect' after the GUI was closed and reopened, both for LOCAL
             and REMOTE containers. Get-ContainerRuntimeInfo reads them. Without them
             a resumed session did not know where to copy results back to, and Stop
             deleted the volumes anyway (F01/F04).
             impact.repo_path records the repository folder that is mounted into the
             container (F84). A running container is found by NAME only, so a second
             clone with the same folder name elsewhere looked like the same repository,
             and Stop then checked git changes in the wrong folder. With this label the
             GUI can tell the two apart when it reconnects to a running container.
#>
function Get-ImpactContainerLabelArgs {
    param(
        [bool]$UseVolumes,
        [string]$OutputDir,
        [string]$SynthpopDir,
        [string]$VolumeOutput,
        [string]$VolumeSynthpop,
        # Optional: the repository folder mounted into the container (F84).
        [string]$RepoPath
    )
    $labelArgs = @('--label', ("impact.use_volumes=" + $(if ($UseVolumes) { 'true' } else { 'false' })))
    if ($RepoPath)    { $labelArgs += @('--label', "impact.repo_path=$RepoPath") }
    if ($OutputDir)   { $labelArgs += @('--label', "impact.output_dir=$OutputDir") }
    if ($SynthpopDir) { $labelArgs += @('--label', "impact.synthpop_dir=$SynthpopDir") }
    if ($UseVolumes -and $VolumeOutput)   { $labelArgs += @('--label', "impact.volume_output=$VolumeOutput") }
    if ($UseVolumes -and $VolumeSynthpop) { $labelArgs += @('--label', "impact.volume_synthpop=$VolumeSynthpop") }
    return $labelArgs
}

<#
.SYNOPSIS Looks up one Docker volume.
.OUTPUTS  Object with Exists ($true, $false, or $null when Docker could not be asked),
          TargetDir (host folder recorded when the volume was created, may be $null),
          UsedBy (names of containers, running or stopped, that still use it) and Error.
#>
function Get-ImpactVolumeInfo {
    param([pscustomobject]$State, [string]$VolumeName)
    $result = [pscustomobject]@{ Name = $VolumeName; Exists = $null; TargetDir = $null; UsedBy = @(); Error = '' }
    $ctx = Get-DockerContextArgs -State $State
    try {
        $out = & docker @ctx @('volume','inspect','--format','{{json .Labels}}',$VolumeName) 2>&1
        $code = $LASTEXITCODE
        $text = (@($out) | ForEach-Object { "$_" }) -join ' '
        if ($code -ne 0) {
            # "No such volume" is the normal answer for a volume that does not exist.
            # Anything else (Docker not running, ssh dropped) means we do not know.
            if ($text -match '(?i)no such volume') { $result.Exists = $false }
            else { $result.Error = $text }
            return $result
        }
        $result.Exists = $true
        $json = (@($out) | Where-Object { $_ -is [string] }) -join ''
        if ($json -and $json.Trim() -ne 'null') {
            $labels = $json | ConvertFrom-Json -AsHashtable
            if ($labels -and $labels['impact.target_dir']) { $result.TargetDir = [string]$labels['impact.target_dir'] }
        }
        $users = & docker @ctx @('ps','-a','--filter',"volume=$VolumeName",'--format','{{.Names}}') 2>$null
        $result.UsedBy = @($users | Where-Object { $_ -match '\S' } | ForEach-Object { "$_".Trim() })
    } catch {
        $result.Exists = $null
        $result.Error = $_.Exception.Message
    }
    return $result
}

<#
.SYNOPSIS Makes sure the small 'rsync-alpine' helper image exists (builds it if not).
.DESCRIPTION The image is used to copy results out of the Docker volumes. Returns
             $true only when the image really exists afterwards: the old code never
             checked the build, so a failed download only showed up hours later at
             Stop (F17). The Dockerfile is passed on stdin with '-' as build context,
             so no local folder is uploaded (over ssh in remote mode).
#>
function Initialize-RsyncHelperImage {
    param([pscustomobject]$State)
    $ctx = Get-DockerContextArgs -State $State
    & docker @ctx @('image','inspect','rsync-alpine') 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) { return $true }
    Write-Log 'rsync-alpine helper image not found; building it (needs internet access to Docker Hub).' 'Info'
    $dockerfileInline = "FROM alpine:latest`nRUN apk add --no-cache rsync"
    try {
        $buildOut = $dockerfileInline | & docker @ctx @('build','-t','rsync-alpine','-') 2>&1
        Write-Log ("rsync-alpine build finished (exit {0}): {1}" -f $LASTEXITCODE, ((@($buildOut) | Select-Object -Last 5) -join ' | ')) 'Debug'
    } catch {
        Write-Log "rsync-alpine build failed: $($_.Exception.Message)" 'Warn'
    }
    # Check again instead of trusting the build's exit code alone.
    & docker @ctx @('image','inspect','rsync-alpine') 2>$null | Out-Null
    return ($LASTEXITCODE -eq 0)
}

<#
.SYNOPSIS Copies the contents of one Docker volume into a host folder with rsync.
.DESCRIPTION Returns an object with Success, Missing (the volume does not exist, so
             there was nothing to copy) and Message. It never deletes anything; the
             caller removes a volume only after Success is $true for it (F01). An empty
             target folder is refused, because docker would otherwise get an invalid
             mount like ':/backup' (this is what happened in resumed sessions).
             A target folder that does not exist (renamed, moved, a drive that is not
             connected) is refused too, so the caller keeps the volume (B3-R4).
.PARAMETER KeepNewerOnHost
             Do not overwrite a file in the target folder that is NEWER than the copy in
             the volume (rsync --update). Used when copying volumes left over from an
             earlier session: since then, newer results may have been written straight
             into the folder, and the old volume copy must not replace them (B3-R1).
#>
function Sync-ImpactVolumeToHost {
    param(
        [pscustomobject]$State,
        [string]$VolumeName,
        [string]$HostDir,
        [switch]$KeepNewerOnHost,
        # REMOTE: 'uid:gid' of the person's account and the shared group, so the copied
        # files belong to the person (the helper otherwise runs as root). Empty in LOCAL.
        [string]$RunAs = ''
    )
    $result = [pscustomobject]@{ Success = $false; Missing = $false; Message = '' }
    if ([string]::IsNullOrWhiteSpace($VolumeName) -or [string]::IsNullOrWhiteSpace($HostDir)) {
        $result.Message = "Cannot copy volume '$VolumeName': the folder to copy it to is unknown."
        return $result
    }
    $vol = Get-ImpactVolumeInfo -State $State -VolumeName $VolumeName
    if ($vol.Exists -eq $false) {
        $result.Success = $true
        $result.Missing = $true
        $result.Message = "Volume '$VolumeName' does not exist; nothing to copy."
        return $result
    }
    if ($null -eq $vol.Exists) {
        $result.Message = "Could not check volume '$VolumeName': $($vol.Error)"
        return $result
    }
    if (-not (Initialize-RsyncHelperImage -State $State)) {
        $result.Message = "The rsync-alpine helper image is missing and could not be built (no internet access to Docker Hub?)."
        return $result
    }
    $ctx = Get-DockerContextArgs -State $State
    $backup = if ($State.ContainerLocation -eq 'LOCAL') { Convert-PathToDockerFormat -Path $HostDir } else { $HostDir }
    Write-Log "Copying volume $VolumeName back to $backup" 'Info'
    # Same rsync options as before; only '-v' was dropped to keep the log small.
    $rsyncArgs = @('rsync','-ac','--no-owner','--no-group','--no-times','--no-perms','--chmod=ugo=rwX')
    if ($KeepNewerOnHost) { $rsyncArgs += '--update' }
    $rsyncArgs += @('/volume/','/backup/')
    try {
        # The target folder is mounted with '--mount' instead of '-v' (B3-R4): for '-v'
        # Docker silently CREATES a missing host folder (on the workstation even owned by
        # root), so a copy to a folder that no longer exists "succeeded" into a new, empty
        # folder and the caller then deleted the volume. '--mount' refuses a missing folder.
        $userArgs = if ($RunAs) { @('--user', $RunAs) } else { @() }
        $out = & docker @ctx (@('run','--rm') + $userArgs + @('-v',"$($VolumeName):/volume",'--mount',"type=bind,source=$backup,target=/backup",'rsync-alpine') + $rsyncArgs) 2>&1
        $code = $LASTEXITCODE
    } catch {
        $out = $_.Exception.Message
        $code = -1
    }
    if ($code -eq 0) {
        $result.Success = $true
        $result.Message = "Copied volume '$VolumeName' to $HostDir."
    } else {
        $tail = (@($out) | ForEach-Object { "$_" } | Select-Object -Last 5) -join ' '
        if ($tail -match 'bind source path does not exist') {
            # Plain-language version of Docker's mount error (see '--mount' above).
            $result.Message = "The folder '$HostDir' does not exist (it may have been renamed or moved, or it is on a drive that is not connected), so volume '$VolumeName' was not copied."
        } else {
            $result.Message = "Copying volume '$VolumeName' to $HostDir failed (exit $code): $tail"
        }
        Write-Log "$($result.Message) Docker said: $tail" 'Error'
    }
    return $result
}

<#
.SYNOPSIS Test if Docker daemon is reachable.
#>
function Test-DockerDaemonReady {
    try {
        $out = & docker info 2>&1
        return ($LASTEXITCODE -eq 0)
    } catch { return $false }
}

<#
.SYNOPSIS Start Docker Desktop if not running, with polling.
.OUTPUTS $true if Docker daemon became reachable, $false on timeout.
#>
function Start-DockerDesktopIfNeeded {
    param([int]$TimeoutSeconds = 30)

    if (Test-DockerDaemonReady) { return $true }

    Write-Log 'Docker engine is not running; attempting to start Docker Desktop.' 'Warn'
    try {
        $dockerDesktopPath = "${env:ProgramFiles}\Docker\Docker\Docker Desktop.exe"
        if (Test-Path $dockerDesktopPath) {
            Start-Process -FilePath $dockerDesktopPath -WindowStyle Hidden
        } else {
            $dockerDesktopAlt = "${env:LOCALAPPDATA}\Programs\Docker\Docker\Docker Desktop.exe"
            if (Test-Path $dockerDesktopAlt) {
                Start-Process -FilePath $dockerDesktopAlt -WindowStyle Hidden
            } else {
                Start-Service -Name 'com.docker.service' -ErrorAction SilentlyContinue
            }
        }

        $attempt = 0
        do {
            Start-Sleep -Seconds 1
            $attempt++
            if (Test-DockerDaemonReady) { return $true }
            if ($attempt % 10 -eq 0) { Write-Log 'Docker is still starting up...' 'Info' }
        } while ($attempt -lt $TimeoutSeconds)
    } catch {
        Write-Log "Failed to start Docker Desktop: $($_.Exception.Message)" 'Error'
    }

    return (Test-DockerDaemonReady)
}

# ══════════════════════════════════════════════════════════════════════════════
#  GitHub SSH key API helpers (for CI testing)
# ══════════════════════════════════════════════════════════════════════════════

<#
.SYNOPSIS Add an SSH public key to a GitHub account using the REST API.
.PARAMETER PublicKey The full public key string (e.g. "ssh-ed25519 AAAA... comment")
.PARAMETER Title     The title for the key in GitHub.
.PARAMETER Token     GitHub PAT with admin:public_key scope.
.OUTPUTS   The numeric key ID (for later deletion).
#>
function Add-GitHubSshKey {
    param(
        [Parameter(Mandatory)][string]$PublicKey,
        [string]$Title = "IMPACT-CI-$(Get-Date -Format 'yyyyMMdd-HHmmss')",
        [Parameter(Mandatory)][string]$Token
    )
    Write-Log "Adding SSH key to GitHub with title '$Title'" 'Info'
    $body = @{ title = $Title; key = $PublicKey } | ConvertTo-Json
    $headers = @{ Authorization = "Bearer $Token"; Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28' }
    $response = Invoke-RestMethod -Uri 'https://api.github.com/user/keys' -Method Post -Headers $headers -Body $body -ContentType 'application/json'
    Write-Log "GitHub SSH key added: id=$($response.id)" 'Info'
    return $response.id
}

<#
.SYNOPSIS Remove an SSH key from a GitHub account.
.PARAMETER KeyId The numeric key ID returned by Add-GitHubSshKey.
.PARAMETER Token GitHub PAT with admin:public_key scope.
#>
function Remove-GitHubSshKey {
    param(
        [Parameter(Mandatory)][int]$KeyId,
        [Parameter(Mandatory)][string]$Token
    )
    Write-Log "Removing GitHub SSH key id=$KeyId" 'Info'
    $headers = @{ Authorization = "Bearer $Token"; Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28' }
    Invoke-RestMethod -Uri "https://api.github.com/user/keys/$KeyId" -Method Delete -Headers $headers
    Write-Log "GitHub SSH key id=$KeyId removed." 'Info'
}

<#
.SYNOPSIS  Check whether a GitHub username exists via the public API.
.PARAMETER UserName  The GitHub username to validate.
.PARAMETER Detailed  Return an object that says WHY the check failed, instead of a
                     plain $true/$false. A plain $false cannot tell "this user does not
                     exist" apart from "GitHub could not be reached", and treating both
                     as "not found" locked out colleagues who were offline, behind a
                     proxy, or over GitHub's limit of 60 anonymous checks per hour (which
                     a whole institute behind one internet address shares).
.OUTPUTS   Without -Detailed: $true if the GitHub user exists, $false otherwise.
           With -Detailed: [pscustomobject] @{ Status; Message } where Status is
             'Exists'       the personal account exists,
             'NotFound'     GitHub answered 404: there is no such account (typo?),
             'Organization' the name belongs to an organisation, not a person,
             'Unknown'      GitHub could not be asked (offline, proxy, rate limit, ...).
           Message is a text for the user (empty for 'Exists').
#>
function Test-GitHubUsername {
    param(
        [Parameter(Mandatory)][string]$UserName,
        [switch]$Detailed
    )
    Write-Log "Validating GitHub username '$UserName'" 'Info'
    $status = 'Unknown'
    $message = ''
    try {
        $headers = @{ Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28' }
        # EscapeDataString: characters such as ? # / must stay part of the name (and then
        # give "not found") instead of changing the address that is asked; 'jdoe?x' used
        # to be checked as 'jdoe'.
        $uri = 'https://api.github.com/users/' + [uri]::EscapeDataString($UserName)
        # -TimeoutSec: do not hang for minutes when the network is broken.
        $response = Invoke-RestMethod -Uri $uri -Method Get -Headers $headers -TimeoutSec 15 -ErrorAction Stop
        # The same address also answers for organisations, which are not personal
        # accounts. Read 'type' carefully: StrictMode throws on a missing property.
        $accountType = $null
        $accountLogin = $null
        if ($response -is [System.Collections.IDictionary]) {
            if ($response.Contains('type')) { $accountType = [string]$response['type'] }
            if ($response.Contains('login')) { $accountLogin = [string]$response['login'] }
        } elseif ($null -ne $response -and $response.PSObject.Properties['type']) {
            $accountType = [string]$response.type
        }
        if ($null -ne $response -and $response -isnot [System.Collections.IDictionary] -and $response.PSObject.Properties['login']) {
            $accountLogin = [string]$response.login
        }
        if (-not $accountLogin) {
            # B6a-R6: a real GitHub answer for an account always has 'login'. A proxy, a
            # firewall or a Wi-Fi login page can answer with HTTP 200 and an HTML page
            # instead; that must not count as "the user exists", or every typo would be
            # accepted without the "could not check" question.
            $status = 'Unknown'
            $message = 'GitHub returned an unexpected answer (a proxy or firewall may be blocking github.com).'
            Write-Log "GitHub username check for '$UserName' got an answer without a 'login' field; treating it as unknown." 'Warn'
        } elseif ($accountType -eq 'Organization') {
            $status = 'Organization'
            $message = "'$UserName' is a GitHub organisation, not a personal account. Please enter your own GitHub username."
            Write-Log "GitHub name '$UserName' belongs to an organisation, not a user." 'Warn'
        } else {
            $status = 'Exists'
            Write-Log "GitHub username '$UserName' validated successfully." 'Info'
        }
    } catch {
        $statusCode = $null
        try { $statusCode = [int]$_.Exception.Response.StatusCode } catch { }
        $errorText = $_.Exception.Message
        if ($statusCode -eq 404) {
            # Only a real 404 answer from GitHub means "this user does not exist".
            $status = 'NotFound'
            $message = "The username '$UserName' was not found on GitHub. Please check the spelling.`n`nTo find your username, log in to github.com and click your profile picture (top right): the name shown there is your username. It is also the last part of your profile address github.com/<username>."
            Write-Log "GitHub username '$UserName' does not exist (404)." 'Warn'
        } else {
            # Everything else says nothing about the username itself.
            $status = 'Unknown'
            if ($statusCode -eq 403 -or $statusCode -eq 429) {
                $message = "GitHub refused the check (HTTP $statusCode). This usually means that too many checks were made from your network within the last hour (GitHub's limit for anonymous checks). Try again later, or continue if you are sure the username is right."
            } elseif ($statusCode -eq 407) {
                $message = 'Your network proxy requires a login (HTTP 407), so GitHub could not be reached.'
            } elseif ($statusCode) {
                $message = "GitHub answered with an error (HTTP $statusCode). Details: $errorText"
            } else {
                $message = "github.com could not be reached (no internet connection, proxy or firewall?). Details: $errorText"
            }
            Write-Log "GitHub username validation failed (status=$statusCode): $errorText" 'Warn'
        }
    }

    if ($Detailed) {
        return [pscustomobject]@{ Status = $status; Message = $message }
    }
    return ($status -eq 'Exists')
}

# ══════════════════════════════════════════════════════════════════════════════
#  Remaining orchestration functions (Ensure-RemotePreparation,
#  Ensure-LocalPreparation, Get-ContainerStatus, Show-ContainerManager,
#  Invoke-ImpactGui) are kept in the main .ps1 launcher because they contain
#  deeply interleaved UI + side-effect logic that will be refactored
#  incrementally. They call the extracted functions above.
# ══════════════════════════════════════════════════════════════════════════════

# ── Module exports ────────────────────────────────────────────────────────────
Export-ModuleMember -Function @(
    # Non-interactive mode
    'Enable-NonInteractiveMode'
    'Disable-NonInteractiveMode'
    'Test-NonInteractiveMode'
    # Logging
    'Initialize-Logging'
    'Write-Log'
    # Build info
    'Get-BuildInfo'
    # State
    'New-SessionState'
    # PS7
    'Ensure-PowerShell7'
    # SSH / Docker helpers
    'Get-RemoteHostString'
    'New-RemoteHostString'
    'Get-RemoteAccountPaths'
    'Get-ContainerUserNumbers'
    'Set-DockerSSHEnvironment'
    'Get-DockerContextArgs'
    'Get-DockerCredentialsFromDotEnv'
    # Called by the GUI's remote build retry; it was missing here, so that call always
    # failed with "command not found" (the GUI imports this .psm1, not the .psd1).
    'Ensure-RemoteDockerLogin'
    'Convert-PathToDockerFormat'
    # Remote SSH
    'Test-RemoteSSHKeyFiles'
    'Get-SshFailureKind'
    'Get-ContainerRuntimeInfo'
    # Port helpers
    'Get-NextAvailablePort'
    'Test-PortValue'
    'Get-UsedPorts'
    # Docker error helpers
    'Format-DockerError'
    # YAML / paths
    'Get-YamlPathValue'
    'Test-AndCreateDirectory'
    # Safe quoting of paths inside commands run by the workstation's shell (the GUI's
    # Start button uses it for its remote YAML check and remote image build).
    'ConvertTo-PosixShellLiteral'
    # Git
    'Get-GitRepositoryState'
    'Show-GitCommitDialog'
    'Invoke-GitChangeDetection'
    # UI / theme
    'Set-FormCenterOnCurrentScreen'
    'Initialize-ThemePalette'
    'Get-ThemePalette'
    'Apply-ThemeToForm'
    'Style-Label'
    'Style-TextBox'
    'Style-CheckBox'
    'Style-Button'
    'Style-InfoBox'
    # Startup
    'Test-StartupPrerequisites'
    'Ensure-Prerequisites'
    'Show-CredentialDialog'
    # SSH agent / config
    'Ensure-SshAgentRunning'
    'Remove-SshConfigHostBlock'
    'Ensure-SshConfigEntry'
    # Git keys
    'Ensure-GitKeySetup'
    # Location
    'Select-Location'
    'Get-ImpactDefaultAccountName'
    'Set-ImpactDockerContext'
    'Get-ImpactSessionAddress'
    'Get-ImpactAccessMode'
    'Select-ImpactWorkstationPort'
    'Start-ImpactSessionTunnel'
    'Get-ImpactSessionWorkstationPort'
    'Invoke-ImpactStorageRoutine'
    'Show-ImpactMessage'
    'Show-ImpactChoice'
    'New-ImpactPasswordSuggestion'
    'Get-ImpactRememberedPasswordPath'
    'Test-ImpactPasswordRememberingAvailable'
    'Save-ImpactRememberedPassword'
    'Get-ImpactRememberedPassword'
    'Remove-ImpactRememberedPassword'
    'ConvertTo-ImpactChpasswdInput'
    'Invoke-ImpactNativeWithInput'
    'Set-ImpactContainerPassword'
    'Wait-ImpactContainerReady'
    'Get-ImpactNotReadyMessage'
    'Show-ImpactNewPasswordDialog'
    'Get-ImpactCustomParamsProblem'
    'Get-ImpactOldVolumeNames'
    'Select-ImpactLeftoverTarget'
    'ConvertTo-ImpactImageTag'
    'Get-ImpactRemoteImageName'
    'ConvertFrom-ImpactModelFileText'
    'Get-ImpactModelFileInfo'
    'Get-ImpactBuildCodeCommand'
    'ConvertFrom-ImpactBuildCodeOutput'
    'Get-ImpactRepoBuildCodes'
    'Get-ImpactImageLabels'
    'Get-ImpactRebuildDecision'
    'Get-ImpactImageBuildLabels'
    'Test-ImpactCommitTouchesFolder'
    'Get-ImpactRequiredSetupVersion'
    'Get-ImpactRepoScanCommand'
    'ConvertFrom-ImpactRepoScanOutput'
    'Get-ImpactRepoListText'
    'ConvertFrom-ImpactResultLine'
    'Get-ImpactWorkstationCommandMessage'
    'Invoke-ImpactWorkstationCommand'
    'Move-ImpactKeyPairAside'
    'Restore-ImpactKeyPair'
    'Show-ImpactKeyRenewedDialog'
    'Invoke-ImpactKeyRenewal'
    'Get-ImpactReconnectCandidates'
    'Test-ImpactPortTakenError'
    'Set-ImpactPublishPort'
    'Invoke-ImpactDockerRun'
    'ConvertFrom-GitQuotedPath'
    'ConvertFrom-GitStatusLines'
    'Get-ImpactPickedCommitCommand'
    'Test-ImpactSessionTunnel'
    'Stop-ImpactSessionTunnel'
    'Find-ImpactTunnelRecord'
    'Get-ImpactRemoteSiteInfo'
    'Show-ImpactKeyNotEnrolledDialog'
    'Get-ImpactAdminContactText'
    'Expand-ImpactRepoBase'
    # Container lifecycle (extracted)
    'ConvertTo-DockerSafeRepoName'
    'Build-DockerRunCommand'
    'Get-DockerfileBaseImage'
    'Get-ContainerGitSshCommand'
    'Get-ContainerSshSetupCommand'
    # Docker volume helpers
    'Get-ImpactVolumeNames'
    'Split-DockerCustomParams'
    'Get-ImpactContainerLabelArgs'
    'Get-ImpactVolumeInfo'
    'Initialize-RsyncHelperImage'
    'Sync-ImpactVolumeToHost'
    'Test-DockerDaemonReady'
    'Start-DockerDesktopIfNeeded'
    # GitHub SSH key API
    'Add-GitHubSshKey'
    'Remove-GitHubSshKey'
    # GitHub username validation
    'Test-GitHubUsername'
)
