# Testing Guide: IMPACT Docker GUI

How the tests are organised, how to run them locally, and what CI runs.

> **Platform note.** The GUI runs **only on Windows** (WinForms, Docker Desktop). The Docker images it manages are **Linux** containers. Unit and Integration tests therefore run on Windows in CI, and the Docker-based suites run on Ubuntu with PowerShell 7 (`pwsh`). On Linux or macOS some Unit tests and many Integration tests fail or are skipped because Windows path rules, WinForms/System.Drawing, the Windows service cmdlets or OpenSSH (`ssh`, `ssh-keygen`) are missing; that is expected.

---

## Architecture

| File | Purpose |
|---|---|
| `current_version/IMPACT_Docker_GUI.psm1` | Module with the core functions (logic, SSH, Docker, git, dialogs). Imported by the GUI script and by the tests. |
| `current_version/IMPACT_Docker_GUI.psd1` | Manifest. `FunctionsToExport` must list exactly the functions in the `.psm1`'s `Export-ModuleMember` (a unit test checks this). |
| `current_version/IMPACT_Docker_GUI_v2.ps1` | GUI script: imports the module and runs the workflow (remote/local preparation, Container Manager with the Start/Stop handlers). Not imported by the tests; one unit test parses it to check that every module function it calls is exported. |

### NonInteractive mode

```powershell
Enable-NonInteractiveMode    # dialogs are skipped; values come from the session state
Disable-NonInteractiveMode
Test-NonInteractiveMode
```

In NonInteractive mode the dialog functions (`Show-CredentialDialog`, `Select-Location`, `Ensure-GitKeySetup`, `Show-GitCommitDialog`, message boxes in the git flow, ...) read their input from `$State` instead of showing a window. `Show-CredentialDialog` then only warns about a weak RStudio password, so fixed test passwords keep working. The GitHub key check (`Confirm-GitHubKeyRegistered`, `ssh -T git@github.com`) is skipped in NonInteractive mode.

---

## Test framework

[Pester](https://pester.dev/), the test tool for PowerShell, version **6.2.0**. The tests
need PowerShell 7.4 or newer (`pwsh`): the IMPACT module needs PowerShell 7.3 or newer, and
in PowerShell 7 Pester 6 needs version 7.4 or newer. Pester 6 itself also supports Windows
PowerShell 5.1 (`powershell.exe`). The IMPACT module does not load there, so the tests
cannot run in it.

The version is fixed on purpose: the tests are checked with it, and a new Pester release
can change how tests behave. CI always installs exactly this version (`PESTER_VERSION` in
`.github/workflows/test.yml`), and the runner uses the same one (`$requiredPesterVersion`
in `tests/Invoke-Tests.ps1`). When Pester 6.2.0 is not installed, the runner installs it
for the current user:

```powershell
Install-Module Pester -Force -Scope CurrentUser -RequiredVersion 6.2.0 -SkipPublisherCheck
```

Other Pester versions on the same PC can stay: several versions can be installed side by
side, and one PowerShell session can load only one of them. The banner of the runner shows
which Pester it uses. The runner uses a newer Pester 6 in two cases only, and then prints a
note: when that version is already loaded in the PowerShell session (for example by an
editor), and when Pester 6.2.0 cannot be installed and a newer Pester 6 is installed. The
results on GitHub, with 6.2.0, are the reference. The runner stops with a message when a
Pester version older than 6.2.0, or Pester 7 or newer, is already loaded, when no usable
Pester can be found or installed, or when this is not PowerShell 7.4 or newer.

**Moving to a newer Pester:** read its release notes, set `$requiredPesterVersion` and
`PESTER_VERSION` to the new version, run all suites with it (locally and on GitHub) and
fix what it reports.

Many tests use **mocks**. A mock is a stand-in for a command during a test: Pester's
`Mock` command replaces the command with a small piece of test code, and `Should -Invoke`
checks how often it was called. A mock with `-ParameterFilter` handles only the calls its
filter accepts. Pester stops every other call with the error
`No mock for command ... matched the call`. So such a mock needs a default mock (a mock
without a filter) for the same command, unless the filters of the mocks for that command
together accept every possible call; see [Writing new tests](#writing-new-tests).

---

## Test suites

| Level | File | Tag | What it covers | CI runner | Needs |
|---|---|---|---|---|---|
| 1 | `tests/Unit.Tests.ps1` | `Unit` | Pure logic: session state, path conversion, Docker context args, YAML parsing (quotes, `~`, empty values), `docker run` arguments (127.0.0.1 binding, labels, custom params), volume names, SSH config entries and the `IdentityFile` quoting repair (in a temp folder), SSH key repair, the GitHub key check (classifier, dialog flow with mocks, session memory), ssh-agent key detection, workstation IP and `.env` parsing, container SSH/git setup commands, port checks, Docker error messages, `.env` credentials, logging, PowerShell version guard, GitHub username/password rules, shell quoting, git push hints, manifest/export consistency | Windows | Nothing (`ssh-keygen` for one test, which is skipped without it) |
| 2 | `tests/Integration.Tests.ps1` | `Integration` | Mocked multi-step flows: NonInteractive dialogs, SSH key setup (existing key and new key, in a temp folder), Docker daemon checks, ssh-agent, Write-Log output, remote container flow, git status/commit/push flow (local and remote), remote metadata, remote key check, Docker Desktop start, remote docker login, volume helpers | Windows | Nothing (everything mocked) |
| 3 | `tests/DockerSsh.Tests.ps1` | `DockerSsh` | Live SSH against an SSHD container; plus the production in-container SSH setup command (`Get-ContainerSshSetupCommand`) run in a real container, with a strict host-key check against github.com (no token needed) | Ubuntu | Docker, SSHD image, internet for the github.com checks; with `Invoke-Tests.ps1` also github.com for Preflight (without it the suite is NOT RUN) |
| 4 | `tests/ImageValidation.Tests.ps1` | `ImageValidation` | Builds the real IMPACT image, starts it, checks RStudio, R packages, `global.R`, the production SSH setup, known_hosts, a strict host-key check, `GIT_SSH_COMMAND` in a clean R session (as RStudio starts them), and with a token GitHub auth and `git pull` | Ubuntu | Docker, internet |
| 5 | `tests/RemoteE2E.Tests.ps1` | `RemoteE2E` | Full SSH to workstation to Docker flow (Docker-out-of-Docker): clone, build, start, RStudio, `global.R`, the production SSH setup and `GIT_SSH_COMMAND`, and with a token GitHub auth and `git pull` over SSH | Ubuntu | Docker, internet, Docker socket |
| - | `tests/Preflight.Tests.ps1` | `Preflight` | Quick checks run by `Invoke-Tests.ps1` before suites 3 to 5; in CI only before ImageValidation and RemoteE2E: Docker reachable, git and GitHub reachable, `ssh-keygen` present, test keys usable, temp folder writable | Ubuntu | Docker, git, `ssh-keygen`, access to github.com |
| - | `tests/docker_setup/run-tests.sh` and `tests/docker_setup/check-the-tests.sh` | none (bash scripts, not Pester) | The start-up scripts of the model images in `docker_setup/`, with real containers: user and group numbers, that nothing in a mounted folder changes, the ready marker, the RStudio sign-in, R sessions, git and GitHub's host keys; and a check that the tests notice fourteen deliberate mistakes. See [docker_setup tests](#docker_setup-tests-bash-and-docker) | Ubuntu | A Linux computer with Docker and bash; internet on the first run |
| - | `tests/workstation/run-tests.sh` and `tests/workstation/scenario.sh` | none (bash scripts, not Pester) | The workstation commands in `workstation/`: unit tests of the library, system tests of each command as root at its real place (normal run, `--dry-run`, second run, wrong input), and one end-to-end scenario from the untouched machine to the removal of the commands. See [Workstation command tests](#workstation-command-tests-bash) | Ubuntu 22.04 or 24.04 | bash; root and a disposable machine for the system tests and the scenario; Docker for a few system tests |
| - | `tests/Tunnel.Tests.ps1` | `Tunnel` | The SSH tunnel of the GUI with the real ssh program against an SSH server on the same computer (a stand-in for the workstation) and a stand-in for RStudio: start, readiness, the identity rule of the tunnel records, reconnect on the same PC port, stop and free port, a reused process number is left alone, an unknown key | Windows (CI), Linux by hand | ssh, an SSH server with a key login (`IMPACT_TUNNEL_TEST_ACCOUNT`, `IMPACT_TUNNEL_TEST_KEY`, `IMPACT_TUNNEL_TEST_SSH_PORT`); not run by `Invoke-Tests.ps1` |

The number of tests changes often; the runner prints the counts per suite.
`Invoke-Tests.ps1` runs only the Pester suites; the docker_setup tests and the workstation
command tests have their own scripts.

### LOCAL vs REMOTE coverage

| Layer | LOCAL | REMOTE |
|---|---|---|
| Unit | Relative YAML paths, local `docker run` arguments | Absolute YAML paths, remote host string, context args, remote `docker run` arguments |
| Integration | Local credential/git flows, Docker checks | Mocked remote flow (YAML, folders, `docker run`), remote git commit/push, metadata, key checks |
| DockerSsh | - | Live SSH commands against an SSHD container; in-container SSH setup |
| ImageValidation | The image itself, started like a local container | - |
| RemoteE2E | - | Full SSH to Docker lifecycle via a workstation container |
| docker_setup | A start with the options of LOCAL (`PASSWORD`, `USERID`/`GROUPID` 1000), compared with a stored expectation | Starts with `IMPACT_UID`/`IMPACT_GID` and no password, mounted folders unchanged, the password set after the start, git against a stand-in SSH server |

### Docker-out-of-Docker (DooD) for RemoteE2E

```
+--- CI host / your PC ---------------------------------------------------+
|  Docker daemon (host)                                                   |
|  +--- workstation-test container -----------------------------------+   |
|  |  Ubuntu 22.04 + SSHD + Docker CLI (no daemon)                     |   |
|  |  /var/run/docker.sock mounted from the host                       |   |
|  |  SSH port 22 -> host 2223 (Invoke-Tests.ps1) or 2222 (CI)         |   |
|  |  testuser runs docker build / docker run                          |   |
|  |    -> talks to the HOST daemon -> creates SIBLING containers      |   |
|  +-------------------------------------------------------------------+   |
|  +--- impact_remote_e2e_inner (sibling) ------------------------------+  |
|  |  RStudio Server (reached from the workstation via its container IP)|  |
|  +--------------------------------------------------------------------+  |
+-------------------------------------------------------------------------+
```

- No nested Docker daemon and no `--privileged`: only the socket is mounted.
- Bind mounts would refer to the HOST's file system, so the repository and the key are copied into the inner container with `docker cp`. The key goes to `/keys/id_ed25519_e2e`, the same place the GUI bind-mounts it, and then the **production** `Get-ContainerSshSetupCommand` runs (sent base64-encoded because it contains quotes). `USERID`/`GROUPID` are the workstation account's `id -u`/`id -g`, as in the GUI.
- If the socket's group is not root, the entrypoint gives the container's `docker` group the socket's GID. If the socket belongs to group 0 (root), the entrypoint changes the socket's group to GID 999 and makes it group-writable. This changes the Docker socket of the machine that runs the tests until the Docker engine restarts.

---

## Running tests locally

### The test runner: `tests/Invoke-Tests.ps1`

| Command | What runs |
|---|---|
| `pwsh tests/Invoke-Tests.ps1` | Unit + Integration (default) |
| `pwsh tests/Invoke-Tests.ps1 -Tag Unit` | One suite (also `Integration`, `DockerSsh`, `ImageValidation`, `RemoteE2E`) |
| `pwsh tests/Invoke-Tests.ps1 -Level DockerSsh` | Unit, Integration and DockerSsh |
| `pwsh tests/Invoke-Tests.ps1 -Level ImageValidation` | ... plus ImageValidation (15-25 min) |
| `pwsh tests/Invoke-Tests.ps1 -Level RemoteE2E` | ... plus RemoteE2E (20-40 min) |
| `pwsh tests/Invoke-Tests.ps1 -Level All` | Everything |
| `pwsh tests/Invoke-Tests.ps1 -Level All -GitHubToken ghp_xxx` | Everything, including the GitHub SSH auth tests |
| `-ExcludeTag <tag>` | Skip tests with that tag |
| `-SkipBuild` / `-KeepArtifacts` | Reuse an existing image / keep clone and image after the E2E suites |
| `-AllowSkip` | Exit 0 even if some suites could not run |
| `-CodeCoverage` | Measures coverage of the module and writes `tests/coverage-<suite>.xml` |

`-Tag` and `-Level` cannot be combined.

The runner:

- loads `KEY=value` lines from a `.env` file in the repository root into environment variables (tokens are shown masked); `IMPACT_E2E_SKIP_BUILD` and `IMPACT_E2E_KEEP_ARTIFACTS` are then set from `-SkipBuild` and `-KeepArtifacts` (see [Environment variables](#environment-variables)),
- builds and starts the SSHD container (`sshd-test`, port **2222**) and the workstation container (`workstation-test`, port **2223**) when those suites are requested, creates throw-away test keys in `<temp>/impact_test_ssh` and sets the `IMPACT_TEST_SSH_*` / `IMPACT_REMOTE_E2E_SSH_*` variables,
- runs the Preflight checks before DockerSsh, ImageValidation and RemoteE2E,
- runs the suites in order and removes the containers it created,
- saves artifacts (result XML, container logs, environment info) to `tests/artifacts/<suite>/<timestamp>/` **only when a suite failed or tests were skipped** (the folder is git-ignored), then deletes the `tests/TestResults-*.xml` files,
- prints a summary table with a **Status** per suite: `PASS`, `FAIL` or `NOT RUN` with the reason.

**A suite that could not run is never silently left out.** If Docker is not running, a container could not be set up, the Preflight checks failed, the file is missing or the suite name is unknown, it is listed as `NOT RUN` with the reason, and the summary says the run is INCOMPLETE. A test file that cannot be loaded, or a failing `BeforeAll`/`AfterAll`, counts as `FAIL` even though no single test failed.

**Exit codes:**

| Code | Meaning |
|---|---|
| 0 | Every requested suite ran and passed. |
| 1 | A test failed, a test file / `BeforeAll` / `AfterAll` failed, the parameters are invalid (for example `-Tag` with `-Level`, or an unknown `-Level`), this is not PowerShell 7.4 or newer (`pwsh`), or no usable Pester (6.2.0 or a newer 6.x) could be loaded or installed (the message says why). |
| 2 | Nothing failed, but at least one requested suite was NOT RUN. Use `-AllowSkip` to get 0 in that case (for example on a PC without Docker). |

### Direct Pester invocation

```powershell
Import-Module Pester -RequiredVersion 6.2.0
Invoke-Pester ./tests/Unit.Tests.ps1 -Output Detailed
Invoke-Pester ./tests/Integration.Tests.ps1 -Output Detailed
```

There is no shared Pester configuration file; the runner and CI build their configuration in code.

### DockerSsh tests by hand

1. Build and start the SSHD container:

   ```bash
   docker build -t impact-sshd-test -f tests/Helpers/SshdContainer.Dockerfile .
   ssh-keygen -t ed25519 -f /tmp/id_test -N "" -q
   docker run -d -p 2222:22 --name sshd-test impact-sshd-test
   docker cp /tmp/id_test.pub sshd-test:/home/testuser/.ssh/authorized_keys
   docker exec sshd-test chown testuser:testuser /home/testuser/.ssh/authorized_keys
   docker exec sshd-test chmod 600 /home/testuser/.ssh/authorized_keys
   ```

2. Run:

   ```powershell
   $env:IMPACT_TEST_SSH_HOST = 'localhost'
   $env:IMPACT_TEST_SSH_PORT = '2222'
   $env:IMPACT_TEST_SSH_USER = 'testuser'
   $env:IMPACT_TEST_SSH_KEY  = '/tmp/id_test'
   Invoke-Pester ./tests/DockerSsh.Tests.ps1 -Output Detailed
   ```

   The "Container SSH setup command in a real container" tests reuse the `impact-sshd-test` image. They are skipped (with the reason) when the image, `docker` or `ssh-keygen` is missing, and their github.com checks are skipped when github.com cannot be reached.

3. Clean up: `docker stop sshd-test && docker rm sshd-test`

### RemoteE2E tests by hand

1. Build and start the workstation container:

   ```bash
   docker build -t impact-workstation-test -f tests/Helpers/WorkstationContainer.Dockerfile .
   ssh-keygen -t ed25519 -f /tmp/id_ws_test -N "" -q
   docker run -d -p 2223:22 -v /var/run/docker.sock:/var/run/docker.sock --name workstation-test impact-workstation-test
   docker cp /tmp/id_ws_test.pub workstation-test:/home/testuser/.ssh/authorized_keys
   docker exec workstation-test chown testuser:testuser /home/testuser/.ssh/authorized_keys
   docker exec workstation-test chmod 600 /home/testuser/.ssh/authorized_keys
   ```

2. Check that Docker works through SSH:

   ```bash
   ssh -p 2223 -i /tmp/id_ws_test -o StrictHostKeyChecking=no testuser@localhost "docker info --format '{{.ServerVersion}}'"
   ```

3. Run:

   ```powershell
   $env:IMPACT_REMOTE_E2E_SSH_HOST = 'localhost'
   $env:IMPACT_REMOTE_E2E_SSH_PORT = '2223'
   $env:IMPACT_REMOTE_E2E_SSH_USER = 'testuser'
   $env:IMPACT_REMOTE_E2E_SSH_KEY  = '/tmp/id_ws_test'
   # Optional: $env:IMPACT_E2E_GITHUB_TOKEN = 'ghp_...'
   Invoke-Pester ./tests/RemoteE2E.Tests.ps1 -Output Detailed
   ```

4. Clean up: `docker stop workstation-test && docker rm workstation-test`

### docker_setup tests (bash and Docker)

The folder `docker_setup/` is the reference copy of the folder that every model repository
carries: the Dockerfiles of the model image and the scripts that run when a container
starts (`docker_setup/REFERENCE.md` explains how the copies are kept in step). Its tests are
two bash scripts in `tests/docker_setup/`. They need only bash and Docker on a Linux
computer; on a Windows PC, use WSL 2 (the Linux part of Windows that Docker Desktop also
uses). PowerShell and Pester are not needed.

`run-tests.sh` builds a small test image: the Rocker image named in
`docker_setup/Dockerfile.prerequisite.IMPACTncdGER` plus a few packages (a stand-in for the
large prerequisite image of the models), then the real `docker_setup/Dockerfile.IMPACTncdGER`
on top of it, with a tiny stand-in repository as build context. It starts real containers
with the options the GUI uses and prints one line per test (`ok`, `FAIL` with the reason, or
`skip` with the reason) and a summary.

```bash
bash tests/docker_setup/run-tests.sh                  # all tests (about 8 minutes)
bash tests/docker_setup/run-tests.sh --list           # the names of the test groups
bash tests/docker_setup/run-tests.sh --only session   # only the groups whose name matches
bash tests/docker_setup/run-tests.sh --keep           # keep containers and files of failed tests
bash tests/docker_setup/check-the-tests.sh            # the fourteen deliberate mistakes (about 18 minutes)
```

- The first run downloads the Rocker image (about 760 MB) and installs packages with
  `apt-get`, so it needs the internet once. The images stay (names starting with
  `impact-setup-test`), so later runs are faster and need no network. Eight tests check
  GitHub's host keys against the real servers, github.com on port 22 and ssh.github.com on
  port 443, each with the key type SSH chooses and once for each published key type;
  without internet they are reported as `skip`, and with `IMPACT_TEST_REQUIRE_GITHUB=1` as
  `FAIL`. Only an answer that shows that GitHub cannot be reached counts as no internet (the
  name cannot be resolved, the network is unreachable, the connection is refused or times
  out); any other unexpected answer is a `FAIL`.
- The tests run the GUI's REMOTE in-container step (`Get-ContainerSshSetupCommand -Remote`,
  the lines of `$remoteSteps`), which scans no host keys and writes nothing. Three tests of
  the group `git` check that a false `github.com` is refused after that step also with a
  person's own `HostKeyAlias github.com` in `~/.ssh/config` and with `ssh -F`
  (`docker_setup/README.md`, section 3.4). If the GUI's command scanned keys again, these
  tests would report the gap as `skip`. Local run: 527 tests, 519 passed, 0 failed, 8 skipped
  (the eight checks against the real GitHub servers, without internet).
- `check-the-tests.sh` proves that the tests notice the mistakes they exist to catch. It
  makes copies of `docker_setup/`, each with one deliberate mistake (a "mutant") in
  `entrypoint.sh` or `git-identity.sh`, and checks that the tests named for each mistake
  fail. Run it after `run-tests.sh` has passed, and after every change to these two scripts
  or to the tests. `bash tests/docker_setup/check-the-tests.sh usermod` runs one mutant only.
- The tests read the GUI's in-container SSH set-up (`Get-ContainerSshSetupCommand` and
  `Get-ContainerGitSshCommand` in `current_version/IMPACT_Docker_GUI.psm1`) and run it inside
  the test containers. Run them also after a change to these two functions; CI runs them
  for every change of that file (see [CI](#ci-github-actions)).
- Exit codes of `run-tests.sh`: 0 all tests passed, 1 at least one failed, 2 the tests could
  not run (Docker missing, an image could not be built). `check-the-tests.sh`: 0 every
  mutant was caught, 1 at least one was not, 2 a mutant could not be made (the line it
  changes is no longer in the script).

Settings (environment variables, all optional; the header of `run-tests.sh` lists all of
them):

| Variable | Purpose |
|---|---|
| `IMPACT_TEST_TMP` | Folder where the scripts create their work folder, with the folders they mount into the test containers (default: `$TMPDIR` or `/tmp`). Docker must be able to mount folders from there. |
| `IMPACT_DOCKER_SETUP_DIR` | The `docker_setup` folder to test (default: `docker_setup/` of this repository), for example the folder of a model repository. |
| `IMPACT_TEST_BASE_IMAGE` | An existing image to build the test image on, used as it is, for example the real prerequisite image of a model after `docker pull`. |
| `IMPACT_TEST_BUILD_OPTS` | Extra options for `docker build`, for example `--network host`. |
| `IMPACT_TEST_REQUIRE_GITHUB` | `1`: the eight checks of the real GitHub must run, so a check that cannot reach GitHub is a `FAIL`. The job `docker-setup-tests` sets it, because GitHub's runners reach GitHub. Leave it unset on a computer without internet. Any value other than `1` or `0` ends the script with exit code 2. |
| `IMPACT_TEST_FAKE_GITHUB` | Only for a check of the tests themselves; leave it unset. Each value runs the checks of the real GitHub once more in the group `git`, against a stand-in under the names github.com and ssh.github.com: `accepted` (the stand-in SSH server, its keys stored as GitHub's): they must all pass; `refused` (its keys not stored): they must all fail; `unreachable` (a helper that refuses the connection on port 22 and never answers on port 443): they must all be `skip`, or `FAIL` with `IMPACT_TEST_REQUIRE_GITHUB=1`; `unexpected` (a helper that ends or breaks off every connection): they must all fail. Any other value ends the script with exit code 2. |

What the scripts change on the computer: Docker images named `impact-setup-test*:local`
(they stay; `check-the-tests.sh` removes its own `impact-setup-mutant-*` images at the end),
and containers, one network and volumes with the label `impact.test`, plus one work folder
below `IMPACT_TEST_TMP`, all removed at the end (`--keep` keeps them when a test failed). They
never change the repository.

---

### Workstation command tests (bash)

The folder `workstation/` holds the bash commands for the administrator of the shared Linux
workstation (REMOTE mode). Their tests are plain bash scripts in `tests/workstation/`;
`tests/workstation/README.md` explains them in detail, for a reader who has not written tests
in bash before.

```bash
bash tests/workstation/run-tests.sh unit                                     # anywhere, as any account; changes nothing
sudo env IMPACT_TEST_DISPOSABLE=yes bash tests/workstation/run-tests.sh system  # only on a disposable machine
sudo env IMPACT_TEST_DISPOSABLE=yes bash tests/workstation/scenario.sh          # only on a disposable machine
```

The system tests and the scenario change the machine: they create accounts, groups and files
at the real places. They need root and refuse to start unless `IMPACT_TEST_DISPOSABLE=yes` is
set. Run them only on a machine that is thrown away afterwards, for example a CI runner or a
virtual machine, never on the real workstation. The tests that need a Docker daemon are
reported as `skip` on a machine without one.

## Environment variables

| Variable | Used by | Purpose |
|---|---|---|
| `IMPACT_TEST_SSH_HOST` | DockerSsh | SSH host of the SSHD container (`localhost`). The suite is skipped if it or the key is not set. |
| `IMPACT_TEST_SSH_PORT` | DockerSsh | SSH port (default `2222`). |
| `IMPACT_TEST_SSH_USER` | DockerSsh | SSH user (default `testuser`). |
| `IMPACT_TEST_SSH_KEY` | DockerSsh, Preflight | Private key for the SSHD container. Preflight checks that it has no passphrase. |
| `IMPACT_REMOTE_E2E_SSH_HOST` | RemoteE2E | SSH host of the workstation container (default `localhost`). |
| `IMPACT_REMOTE_E2E_SSH_PORT` | RemoteE2E | SSH port (default `2222`; the runner uses `2223`). |
| `IMPACT_REMOTE_E2E_SSH_USER` | RemoteE2E | SSH user (default `testuser`). |
| `IMPACT_REMOTE_E2E_SSH_KEY` | RemoteE2E, Preflight | Private key for the workstation container. |
| `IMPACT_E2E_GITHUB_TOKEN` | ImageValidation, RemoteE2E | Fine-grained token with **SSH keys: Read and Write**. Enables the GitHub SSH auth and `git pull` tests; they are skipped without it. |
| `IMPACT_E2E_SKIP_BUILD` | ImageValidation, RemoteE2E | `1` = reuse the existing image. `Invoke-Tests.ps1` sets this from `-SkipBuild` and ignores a value from `.env` or the shell; set it yourself only for direct Invoke-Pester runs. |
| `IMPACT_E2E_KEEP_ARTIFACTS` | ImageValidation, RemoteE2E | `1` = keep the clone and the image after the tests. `Invoke-Tests.ps1` sets this from `-KeepArtifacts` and ignores a value from `.env` or the shell; set it yourself only for direct Invoke-Pester runs. |
| `IMPACT_E2E_DOCKER_SETUP_DIR` | ImageValidation | Full path of a `docker_setup` folder, normally the reference copy `docker_setup/` of this repository. Before the build, ImageValidation copies its `Dockerfile.IMPACTncdGER`, `entrypoint.sh`, `git-identity.sh` and `impact-ready.sh` over those of the cloned model repository, and its `dockerignore_for_repository_root` to `.dockerignore` at the top of the clone. The model repository keeps its own package lists and prerequisite Dockerfile. A missing file stops the suite in its Preflight test. Not set: the clone is built as it is. CI sets it; for a local run, set it in the shell or in `.env` (for example `IMPACT_E2E_DOCKER_SETUP_DIR=/full/path/to/IMPACT_Docker_GUI/docker_setup`). RemoteE2E does not read it. |

---

## Typical workflow after a change

1. Edit the module (`IMPACT_Docker_GUI.psm1`) or the GUI script (`IMPACT_Docker_GUI_v2.ps1`).
2. Run the unit tests: `pwsh tests/Invoke-Tests.ps1 -Tag Unit`.
3. Run Unit + Integration: `pwsh tests/Invoke-Tests.ps1`.
4. If SSH/remote logic or the container SSH setup changed: `pwsh tests/Invoke-Tests.ps1 -Level DockerSsh`.
5. If the image, the container start or `global.R` handling changed: `pwsh tests/Invoke-Tests.ps1 -Level RemoteE2E -GitHubToken ghp_xxx`.
6. If `docker_setup/`, `tests/docker_setup/` or the in-container SSH set-up of the module changed: `bash tests/docker_setup/run-tests.sh`, then `bash tests/docker_setup/check-the-tests.sh` (see [docker_setup tests](#docker_setup-tests-bash-and-docker)).
7. Push. CI runs Unit, Integration and DockerSsh, and the docker_setup tests when `docker_setup/`, `tests/docker_setup/` or `current_version/IMPACT_Docker_GUI.psm1` changed (see below); start the E2E jobs by hand when needed.

---

## CI: GitHub Actions

Workflows: `.github/workflows/test.yml` (the GUI and `docker_setup/`) and
`.github/workflows/workstation-tests.yml` (the workstation commands, see below).

**Triggers:**

- **Push** to `main` or `dev-v2.1`, but **only when** files under `current_version/`, `tests/`, `workstation/`, `docker_setup/` or the workflow file change (documentation-only pushes do not run CI): Unit, Integration, DockerSsh; and the docker_setup tests when the push changes a file below `docker_setup/` or `tests/docker_setup/`, or the module `current_version/IMPACT_Docker_GUI.psm1`.
- **Pull request** into `main` or `dev-v2.1` (any change): the same jobs, with the same rule for the docker_setup tests.
- **Manual run** (`workflow_dispatch`): Unit, Integration, DockerSsh and the docker_setup tests; ImageValidation and RemoteE2E only when **run_e2e** is ticked.
- **Weekly** (Sunday 03:00 UTC): all five tiers and the docker_setup tests.

**When the docker_setup tests run.** GitHub can limit a whole workflow to changes of
certain paths. A single job cannot see which files changed, so the small job
`docker-setup-gate` compares the commits with git: for a push, the commit before
the push with the newest one; for a pull request, its changes since it branched off. It
tells `docker-setup-tests` to run when a file below `docker_setup/` or `tests/docker_setup/`
changed, or the module `current_version/IMPACT_Docker_GUI.psm1` (the tests run the module's
in-container SSH set-up), and whenever it cannot compare (for example after a forced push).
A change of another file of `current_version/` alone does not start them. After a change of
the job `docker-setup-tests` in `test.yml`, start the workflow by hand: the gate does not
look at the workflow file.

| Job | Runner | Runs on | What it does |
|---|---|---|---|
| `unit-tests` | `windows-latest` | push, PR, manual, weekly | Installs Pester, runs the `Unit` tag. |
| `integration-tests` | `windows-latest` | same; after `unit-tests` | Checks that the docker CLI exists, runs the `Integration` tag (everything mocked). |
| `docker-ssh-tests` | `ubuntu-latest` | same; after `unit-tests` | Builds the SSHD image, starts it with a fresh key, runs the `DockerSsh` tag, including the production in-container SSH setup in a real container and the strict github.com host-key check (no token). |
| `image-validation` | `ubuntu-latest` | manual with run_e2e, weekly; after `docker-ssh-tests` | Preflight, then builds the real image and validates the container. Before the build it copies the start-up files of `docker_setup/` of this repository over the cloned model repository (`IMPACT_E2E_DOCKER_SETUP_DIR`, see [Environment variables](#environment-variables)), so the real model image is built with the reference start-up scripts. 45 min timeout. |
| `remote-e2e` | `ubuntu-latest` | manual with run_e2e, weekly; after `docker-ssh-tests` | Builds the workstation container (SSH port 2222), Preflight (the key path is set for the whole job, so Preflight checks it), then the full DooD flow. It builds the model repository with its own `docker_setup`. 60 min timeout. |
| `tunnel-tests-windows` | `windows-latest` | push, PR, manual, weekly; after `unit-tests` | Sets up the Windows OpenSSH server with a key login (`tests/Probes/Probe-WindowsTunnel.ps1 -ServerOnly`), then runs the `Tunnel` tag. `IMPACT_TUNNEL_TEST_REQUIRE=1`: a missing server fails the job instead of skipping the tests. 45 min timeout. |
| `docker-setup-gate` | `ubuntu-latest` | every run of the workflow | Decides with git whether `docker-setup-tests` runs (see above). |
| `docker-setup-tests` | `ubuntu-latest` | when `docker-setup-gate` says so: push or pull request that changes `docker_setup/`, `tests/docker_setup/` or `current_version/IMPACT_Docker_GUI.psm1`, manual, weekly | Builds the test images (`run-tests.sh --only '^build$'`: only the build, which always comes first), runs all docker_setup tests, then `check-the-tests.sh`, and checks the reference `.dockerignore` with a real build. The job sets `IMPACT_TEST_REQUIRE_GITHUB=1`, so the eight checks of the real GitHub must run there. About 27 minutes once the images are downloaded; the first download and build add a few minutes. 60 min timeout. No token needed. |

Failed jobs upload their result XML; the E2E jobs also upload container logs and `docker inspect` output. `docker-setup-tests` prints its results into the job log and uploads the full output of each mutant that was not caught.

**The deliberate mistakes run every time `docker-setup-tests` runs.** `check-the-tests.sh`
can only find something new when the scripts or the tests change, and exactly then the job
runs; a check once a week would report a weakened test days after it was merged. A change
to `entrypoint.sh` or `git-identity.sh` can also remove a line that a mutant changes, and
the push that made the change should show that. A test that fails by chance cannot make
this step red, because a mutant counts as caught when the tests named for it fail. The
step adds about 18 minutes, and pushes that change these files are rare.

**Re-run with debug logging:** when a job is re-run on GitHub with *Enable debug logging*, Pester 6 also prints the verbose and debug messages written inside the test files (`Write-Verbose`, `Write-Debug`, and the `VERBOSE:` lines of `Import-Module`), so the test log gets much longer. The test results stay the same. This is Pester's setting `Output.CIDebugOutput` (default `Auto`); `$config.Output.CIDebugOutput = 'None'` in a Pester step of the workflow switches it off.

**The workstation commands** have their own workflow, `workstation-tests.yml`, with one job
`workstation-commands` on `ubuntu-22.04` (the Ubuntu release of the workstation). It runs on a
push to `main` or `dev-v2.1` and on a pull request when a file below `workstation/` or
`tests/workstation/`, or the workflow file itself, changed, and by hand. In order: shellcheck
0.9.0, the unit tests as the runner's own account, the system tests and the scenario as root
(the runner is thrown away afterwards), and the scenario once more with the commands from the
delivery archive that `workstation/build-archive.sh` builds. The logs and the archive are
uploaded as a file of the job. 60 min timeout. No token needed.

### Why Windows and Ubuntu

| Runner | Why |
|---|---|
| Windows for Unit and Integration | The GUI only runs on Windows; WinForms-dependent code can only be tested there. |
| Ubuntu for the Docker suites | The images are Linux containers; GitHub's Windows runners cannot run Linux containers. |

### Adding the GitHub token (optional)

1. Create a **fine-grained personal access token** with **SSH keys: Read and Write**.
2. Add it as the repository secret `IMPACT_E2E_GITHUB_TOKEN`.
3. ImageValidation and RemoteE2E use it to register a temporary key (removed afterwards). Without it, only the token tests are skipped; the token-free host-key checks still run.

---

## Test helpers

| File | Contents |
|---|---|
| `tests/Helpers/TestSessionState.ps1` | `New-TestSessionState` (state for `LOCAL` or `REMOTE@<ip>`, key paths in the temp folder), `Invoke-RealCommand` (runs the built-in command behind a mock inside the module; used by default mocks), `New-DummySshKeyPair`, `Test-IsSshKeyUsable`, `Save-TestArtifacts`, `Remove-TestArtifacts`, `Assert-PreflightPassed`, `Wait-ForRStudioReady` (treats HTTP 200/302/401/403 as "ready", also for PowerShell 7's `HttpResponseException`), `Invoke-DockerExecSafe`, `ConvertTo-Base64Script` |
| `tests/Helpers/SshdContainer.Dockerfile` | Ubuntu 22.04 with SSHD, `testuser` and a fake `IMPACTncd_Germany` repository with the workstation's folder layout. Also used for the in-container SSH setup tests. |
| `tests/Helpers/WorkstationContainer.Dockerfile` | Built from `ubuntu:22.04` with the same SSH set-up as the SSHD image (a separate copy: change both files), plus the Docker CLI (no daemon) for DooD. The entrypoint matches the `docker` group to the socket's GID, or changes the socket's group (see [DooD](#docker-out-of-docker-dood-for-remotee2e)). |
| `tests/Invoke-Tests.ps1` | The runner described above. |

---

## Test hygiene: what the tests may touch

- **The tests never write to your real `~/.ssh`.** PowerShell's `$HOME` cannot be changed, so the tests of `Ensure-SshConfigEntry` and `Ensure-GitKeySetup` mock `Join-Path` for the `Join-Path $HOME '.ssh'` calls inside the module (also the one the ssh config repair uses) and work in a temp folder. Guard mocks make any write below the real `~/.ssh` throw an error, so such a write fails loudly: `Add-Content`, `Set-Content` and `Remove-Item` (with `-Path` or `-LiteralPath`), `New-Item` (`-Path`) and `Copy-Item` (`-Destination`). They turn every `\` into `/` before they compare paths, so they also catch a path that mixes the two (on Windows, `"$HOME/.ssh/config"` gives `C:\Users\me/.ssh/config`). Each of these commands, and `Join-Path`, also has a default mock that passes every other call on to the real command (`Invoke-RealCommand`), so the module still builds its paths, writes the config file in the temp folder and writes its log as usual. `ssh-keygen`, `Set-Clipboard` and `ssh-agent` (`Get-Service`, `Start-Service`, `ssh-add`) are mocked (the `ssh-keygen` stand-in of the `Ensure-GitKeySetup` tests writes dummy key files in the temp folder and refuses to write below the real `~/.ssh`), and a `Start-Process` mock fails if the code ever tries to start an elevated process, so no real key is created, nothing is copied to the clipboard and no UAC prompt appears. Tests of the ssh config backup fallback folder mock it, so nothing is written to the real `~/.impact_gui/ssh-config-backups`.
- **Older versions of the tests did write there.** If you ran them before, you may want to remove, by hand: the `Host 198.51.100.99` block in `~/.ssh/config`, and the files `~/.ssh/id_ed25519_gitsetup` and `~/.ssh/id_ed25519_gitsetup.pub` (and `ssh-add -d ~/.ssh/id_ed25519_gitsetup` if it was loaded into ssh-agent).
- The Unit and Integration files point the IMPACT log at a temp file (`IMPACT_LOG_FILE`, set in their top-level `BeforeAll` and restored in `AfterAll`), so the real `~/.impact_gui/logs/impact.log` is not touched. They do the same for the settings file (`IMPACT_SETTINGS_FILE`), so the real `~/.impact_gui/settings.json` is never read or written; the password tests use their own `IMPACT_PASSWORD_FILE`. The `Write-Log` tests use their own temp file and restore the setting afterwards. The DockerSsh, ImageValidation and RemoteE2E files do not redirect the log.
- If the socket of the Docker engine that runs the tests belongs to group 0 (root), the workstation container used by RemoteE2E changes the socket's group to GID 999 and makes it group-writable (see [DooD](#docker-out-of-docker-dood-for-remotee2e)). This lasts until the Docker engine restarts.
- Temp paths: on Linux `$env:TEMP` is empty, so the Unit and Integration files set it to the system temp folder when it is missing.

---

## Writing new tests

1. Add new `Describe` blocks at the **end** of the right `.Tests.ps1` file, tagged `Unit`, `Integration`, `DockerSsh`, `ImageValidation` or `RemoteE2E`.
2. Import the module in `BeforeAll`:

   ```powershell
   BeforeAll {
       Import-Module (Join-Path $PSScriptRoot '..' 'current_version' 'IMPACT_Docker_GUI.psm1') -Force
   }
   ```

3. **Pester scoping:** define variables inside `BeforeAll`/`BeforeEach`/`It`. Values set in `BeforeDiscovery` (or between it and `Describe`) are only available while `-Skip:` is evaluated, not while the tests run.
4. Mock functions that the module calls with `Mock <name> -ModuleName IMPACT_Docker_GUI`, and check them with `Should -Invoke ... -ModuleName IMPACT_Docker_GUI`.
5. A mock with `-ParameterFilter` handles only the calls its filter accepts, and any other call of that command stops with `No mock for command ... matched the call`. The module often catches that error and carries on quietly, so the test can pass while the module skipped work. Add a default mock (without a filter) for the same command, unless the filters together accept every possible call (like the two `Copy-Item` mocks of the test for the ssh config backup, whose filters use `-like` and `-notlike` on the same value):
   - when the other calls should do what they normally do, let the default mock call the real command:

     ```powershell
     Mock Join-Path -ModuleName 'IMPACT_Docker_GUI' { Invoke-RealCommand -Name 'Join-Path' -Parameters $PesterBoundParameters }
     Mock Join-Path -ModuleName 'IMPACT_Docker_GUI' -ParameterFilter { $Path -eq $HOME -and $ChildPath -eq '.ssh' } { $script:fakeSshDir }
     ```

     Pester tries the mocks with a filter first and uses the default mock only for the rest. `Invoke-RealCommand` (in `tests/Helpers/TestSessionState.ps1`) runs the built-in command inside the module, with the parameters of the call (`$PesterBoundParameters`). It works for built-in commands (cmdlets) only;
   - when no other call may happen, let the default mock throw an error that says so.
6. Pester can only mock commands that exist. For `ssh`, `ssh-keygen`, `ssh-add`, `docker`, `Get-Service` or `Start-Service` on a machine without them, define a temporary global stub that throws when called without a mock (`function global:ssh { throw 'ssh stub called without a mock' }`), and remove it in `AfterAll` with `Remove-Item Function:\ssh`.
7. Native commands (and stubs without a `param()` block) receive their arguments in `$args`, also in mock bodies and `-ParameterFilter`. Set `$global:LASTEXITCODE` in a mock when the code checks it.
8. The module runs under `Set-StrictMode -Version Latest`: reading a missing hashtable key with dot notation throws, so use `$h['key']` or `ContainsKey` in test helpers that touch the session state.
9. Use `New-TestSessionState` for a ready-made state, and `-Location 'REMOTE@<ip>'` plus mocked `ssh` for remote tests.
10. Code that uses WinForms or System.Drawing cannot even be compiled on Linux; mark such tests `-Skip:(-not $IsWindows)` with a comment.
11. If you add or export a module function, update **both** `Export-ModuleMember` in the `.psm1` and `FunctionsToExport` in the `.psd1`.
