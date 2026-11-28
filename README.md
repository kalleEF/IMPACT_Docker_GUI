# 🐳 IMPACT Docker GUI

A Windows tool for building, starting and stopping **IMPACT NCD Germany** RStudio Server containers, either locally with Docker Desktop or on a Linux workstation over SSH, where every person works in their own workstation account.

## What it does

- Creates a personal SSH key for GitHub and for logging in to the workstation, checks at every start that GitHub accepts it, and can renew it ("Renew key")
- Builds the Docker image from the model repository's `docker_setup` folder and starts an RStudio Server container
- Works **locally** (Docker Desktop, RStudio reachable only from your PC) or **remotely** (Docker Engine on the workstation, your personal account). In remote mode RStudio listens only inside the workstation, and the GUI connects your PC to it through an encrypted SSH tunnel; the browser opens an address on your own PC, for example `http://base.remote.impact.localhost:18787`
- Mounts the repository into the container, so you edit the real files in RStudio in your browser
- Remote mode: checks that the result folders in `sim_design.yaml` are the model's storage folders on the workstation and offers to write the right ones; builds one image per person and model and offers a rebuild when the model's R package changed
- The RStudio password is never displayed; it can be remembered on your PC, encrypted for your Windows account, and changed with "Set new password". In remote mode the workstation holds no readable copy of it
- Local mode: optional Docker volumes for outputs and synthpop, copied back to your folders when you stop (volumes are deleted only after a successful copy)
- When you stop, offers to commit the files you tick and to push them with your own GitHub identity and key, and tells you in the status line if your changes could not be checked or pushed
- Uses its own Docker contexts (`local` and `remote-<ip>`) for its own commands. It leaves your active Docker context as it is, except that an active context that points at a workstation (`remote-...`) can be set back to `default`

## Quick start

1. Install **PowerShell 7.3 or newer** once: `winget install --id Microsoft.PowerShell --source winget` (or the `.msi` from <https://aka.ms/powershell-release>).
2. Double-click `current_version\IMPACT.bat` (or create a Desktop shortcut with `Create-Shortcut.bat`). **Updating from an older version?** Run `Create-Shortcut.bat` once, because older shortcuts start PowerShell directly and skip the checks in `IMPACT.bat`.
3. Enter your **GitHub username** and choose a **new RStudio password** (at least 8 characters, **never** your GitHub password). **Suggest** proposes four random words; **Remember on this PC** keeps it, encrypted, for the next start.
4. If IMPACT shows your public key (a new key, or a key that GitHub does not accept yet), add it to GitHub (Settings, SSH and GPG keys, or click **Open GitHub** in that window).
5. Choose **Local** or **Remote**. For remote mode, the workstation address and your workstation account are filled in after the first time. Select your repository; in remote mode **Add repository** copies a model from GitHub into your own repository folder.
6. Click **Start Container**, then **Open in browser**, and log in as `rstudio` with your RStudio password.
7. Click **Stop Container** when you are done (it asks for confirmation).

> **Remote mode, first time:** the administrator of the workstation creates your personal account for your public key. Until then IMPACT shows the window **Not enrolled on the workstation** with your public key and a copy button: send that key to the administrator. The public key is not secret. Your private key is copied into your own workstation account, where git in your containers uses it. Colleagues enrolled on the same workstation have Docker rights there, and Docker rights allow reading every account's files, so treat that copy as visible to them; see [Known issues](documentation/KNOWN_BUGS.md).

## Requirements

- **Windows 10 or 11** with **PowerShell 7.3+** (`pwsh`). It is not part of Windows; `IMPACT.bat` explains how to install it if it is missing and does not fall back to Windows PowerShell 5.1. If the GUI script is started from Windows PowerShell, it restarts itself in PowerShell 7.
- **Docker Desktop** for local mode. For remote-only use, the `docker` command-line program on PATH is enough.
- **OpenSSH client** (`ssh`, `ssh-keygen`); the tool offers to install it if it is missing.
- **Network access to the workstation** (institute network or VPN) and an enrolled workstation account for remote mode.
- Optional: **Git for Windows** (commit/push offer in local mode).

## Repository structure

| Path | Contents |
|---|---|
| `current_version/` | The tool: `IMPACT.bat` (launcher), `Create-Shortcut.bat`, `IMPACT_Docker_GUI_v2.ps1` (GUI and workflow), `IMPACT_Docker_GUI.psm1` (module with the core functions), `IMPACT_Docker_GUI.psd1` (manifest), `IMPACT_icon.ico` |
| `tests/` | Pester test suites (Unit, Integration, DockerSsh, ImageValidation, RemoteE2E, Preflight), the test runner `Invoke-Tests.ps1`, helpers and test container Dockerfiles |
| `docker_setup/` | Reference copy of the folder `docker_setup` that every model repository carries: the Dockerfiles and the start-up scripts of the model images (see `docker_setup/REFERENCE.md` and `docker_setup/README.md`) |
| `tests/docker_setup/` | Tests of `docker_setup/` with real containers (bash and Docker, no Pester): `run-tests.sh` and `check-the-tests.sh` |
| `workstation/` | Bash commands for the Linux workstation used in REMOTE mode: for the administrator (accounts, keys, models, shared storage, health check) and for each person (`impact-get-repo`, `impact-update-setup`, which the GUI runs), with `install.sh`, `uninstall.sh` and `build-archive.sh` (see `workstation/README.md`) |
| `tests/workstation/` | Tests of `workstation/` (plain bash): unit and system tests and an end-to-end scenario (see `tests/workstation/README.md`) |
| `documentation/` | User guide, technical documentation, testing guide, known issues |
| `.github/workflows/test.yml` | GitHub Actions CI |
| `.gitattributes` | Keeps the `.bat` files with Windows (CRLF) line endings |

## Documentation

- **[User Guide](documentation/IMPACT_Docker_GUI_v2_User.md)**: step-by-step instructions, the main dialogs and messages, options, troubleshooting
- **[Technical Documentation](documentation/IMPACT_Docker_GUI_v2_Tech.md)**: architecture, session state, functions, workflow internals, security
- **[Testing Guide](documentation/TESTING.md)**: test suites, running tests, CI
- **[Known Issues](documentation/KNOWN_BUGS.md)**: known problems and design limitations

## Testing

```powershell
# Unit + Integration (default)
pwsh tests/Invoke-Tests.ps1

# One suite
pwsh tests/Invoke-Tests.ps1 -Tag Unit
pwsh tests/Invoke-Tests.ps1 -Tag DockerSsh

# Cumulative: Unit -> Integration -> ... -> the given level
pwsh tests/Invoke-Tests.ps1 -Level All
pwsh tests/Invoke-Tests.ps1 -Level RemoteE2E -GitHubToken ghp_xxx
```

Exit code 0 = everything requested ran and passed, 1 = failures (or invalid parameters), 2 = some suites could not run (for example Docker is not running; add `-AllowSkip` to accept that). See the **[Testing Guide](documentation/TESTING.md)**.

## License

Internal tool under the MIT License.
