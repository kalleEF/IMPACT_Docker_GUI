# IMPACT Docker GUI v2.1: User Guide

A step-by-step guide to starting and stopping your **IMPACT NCD Germany** RStudio containers, either on your own Windows PC (for testing) or on the shared Linux workstation (for heavy simulation runs).

You do not need to know Docker or the command line. Where a command is needed, this guide shows it exactly.

> **Before you use remote mode for the first time, please read [Your GitHub key on the workstation](#your-github-key-on-the-workstation) and [First time on the workstation](#first-time-on-the-workstation-enrolment).** They explain what the administrator must do for you once, and a security trade-off you should know about.

---

## Contents

1. [What this tool does](#what-this-tool-does)
2. [What you need](#what-you-need)
3. [One-time setup on a new PC](#one-time-setup-on-a-new-pc)
4. [Quick start](#quick-start)
5. [Step by step](#step-by-step)
   - [Step 1: Start the tool](#step-1-start-the-tool)
   - [Step 2: GitHub username and RStudio password](#step-2-github-username-and-rstudio-password)
   - [Step 3: Your SSH key](#step-3-your-ssh-key)
   - [Step 4: Local or remote](#step-4-local-or-remote)
   - [Step 5: Choose the repository](#step-5-choose-the-repository)
   - [Step 6: The Container Manager](#step-6-the-container-manager)
   - [Step 7: Open RStudio](#step-7-open-rstudio)
   - [Step 8: Stop the container](#step-8-stop-the-container)
6. [First time on the workstation (enrolment)](#first-time-on-the-workstation-enrolment)
7. [When the connection is lost: Reconnect](#when-the-connection-is-lost-reconnect)
8. [Your GitHub key on the workstation](#your-github-key-on-the-workstation)
9. [Options reference](#options-reference)
10. [Docker volumes: how results get back to your folders](#docker-volumes-how-results-get-back-to-your-folders)
11. [Git: commit and push when you stop](#git-commit-and-push-when-you-stop)
12. [Troubleshooting](#troubleshooting)
13. [Logs and diagnostics](#logs-and-diagnostics)
14. [Several users on the same workstation](#several-users-on-the-same-workstation)
15. [Launcher and desktop shortcut](#launcher-and-desktop-shortcut)
16. [Workstation setup (for the administrator)](#workstation-setup-for-the-administrator)
17. [Coming from version 2.0](#coming-from-version-20)
18. [Glossary](#glossary)

---

## What this tool does

The IMPACT Docker GUI is a small Windows program that:

- **builds** the Docker image with the IMPACT simulation environment (RStudio Server, R and all packages),
- **starts** an RStudio Server container on your PC or on the shared workstation,
- **connects your project folder** to that container, so you edit the real files in RStudio in your web browser,
- **creates and manages your SSH key** for GitHub and for logging in to the workstation,
- **connects your browser to the workstation** through a protected connection (a "tunnel", see [Step 7](#step-7-open-rstudio)) in remote mode,
- **copies results back** from Docker volumes when you stop (only in local mode with volumes),
- **offers to commit and push** your changes to GitHub when you stop the container.

Everything happens in a few dialog windows. A console window stays open behind them and shows progress messages.

---

## What you need

| What | Details |
|---|---|
| **Windows** | Windows 10 or 11. |
| **PowerShell 7.3 or newer** | Must be installed once (see [One-time setup](#one-time-setup-on-a-new-pc)). Windows only includes the older "Windows PowerShell 5.1", which cannot run IMPACT. |
| **Docker Desktop** | Only for **local** mode. For remote-only use, the Docker command-line program (`docker.exe`) on your PATH is enough. |
| **OpenSSH client** | `ssh` and `ssh-keygen`. Part of Windows 10/11; IMPACT offers to install it if it is missing. |
| **Network access to the workstation** | Only for **remote** mode: institute network or VPN. |
| **A personal account on the workstation** | Only for **remote** mode. The administrator creates it from your public key (see [First time on the workstation](#first-time-on-the-workstation-enrolment)). |
| **Git for Windows** | Optional. Needed in **local** mode for the commit/push offer when you stop. Without it, commit from the Git tab in RStudio. |
| **A GitHub account** | Your GitHub **username** is used for your key, your git identity and your container name. |

---

## One-time setup on a new PC

### 1. Install PowerShell 7

1. Open the Start menu, type `cmd` and open **Command Prompt**.
2. Run:
   ```
   winget install --id Microsoft.PowerShell --source winget
   ```
3. If `winget` is missing or blocked, download the installer from <https://aka.ms/powershell-release> (the file whose name ends in `-win-x64.msi`) and run it, or install **PowerShell** from the Microsoft Store.
4. If the installer asks for administrator rights that you do not have, ask your IT support to install PowerShell 7.

If PowerShell 7 is missing, `IMPACT.bat` shows these instructions itself and waits for a key press. If your PowerShell 7 is older than 7.3, it tells you to update it with `winget upgrade --id Microsoft.PowerShell --source winget`.

### 2. What IMPACT sets up by itself

A Windows permission (UAC) prompt appears only if IMPACT has to install the OpenSSH client, and only after you agreed to the install.

| Component | What happens | Admin rights? |
|---|---|---|
| **OpenSSH client** | If `ssh` is not on PATH, IMPACT first looks in `C:\Windows\System32\OpenSSH` and uses it from there (no admin needed). If it is really missing, IMPACT **asks you first** and then installs the Windows feature "OpenSSH Client" in a separate administrator window. | Yes, for the install only |
| **ssh-agent service** | Optional: IMPACT works without it. If the Windows `ssh-agent` service is running, or can be started without admin rights, IMPACT loads your key into it. If the service is disabled (the Windows default), IMPACT simply goes on without it; no permission prompt appears. | No |
| **SSH config file** | In remote mode IMPACT adds an entry for the workstation to `C:\Users\<you>\.ssh\config`. At every start it also repairs key paths in that file that contain a space but have no quotes (see below). | No |
| **Docker context** | In remote mode IMPACT creates the Docker connection to the workstation (a "Docker context") and corrects it when it points to another address or account. | No |

### 3. Manual commands (only if the automatic setup fails)

In an **administrator** PowerShell:

```powershell
# OpenSSH client
Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0

# ssh-agent service (optional, IMPACT works without it)
Set-Service ssh-agent -StartupType Automatic
Start-Service ssh-agent
```

As your normal user (no admin), in any PowerShell window:

```powershell
ssh-add $HOME\.ssh\id_ed25519_<username>
```

### The SSH config entry

In remote mode IMPACT writes this block to `C:\Users\<you>\.ssh\config` so that every SSH connection to the workstation uses your key. Docker also finds your key through this block when it talks to the workstation.

```
# IMPACT Docker GUI - auto-generated entry for remote workstation
Host 192.0.2.10
    User <your workstation account>
    IdentityFile "C:/Users/<you>/.ssh/id_ed25519_<username>"
    IdentitiesOnly yes
    StrictHostKeyChecking accept-new
    ConnectTimeout 10
```

The address `192.0.2.10` in this guide is only an example; use the address the administrator gave you. The key path is in double quotes, so a Windows user folder with a space (for example `C:\Users\Max Mustermann`) works. IMPACT changes this file only in these cases:

- **The block for the workstation is replaced** when it points to a key file that does not exist, to a different key, to a different account, uses backslashes in the key path, has a key path with a space but without quotes, or has no `IdentityFile` line. Everything after the block (other `Host`, `Match` and `Include` sections) stays as it is.
- **Missing quotes are added everywhere in the file.** An `IdentityFile` path with a space but without quotes makes ssh reject the whole file, so every ssh connection fails. IMPACT therefore adds the quotes in every section of the file, not only in its own block. This check runs at every start, also if you only use local mode.

Before IMPACT changes a line or a block that you (or an admin) wrote, that is, one without the `# IMPACT Docker GUI` comment above it, it saves a copy of the whole file as `config.impact-backup-<date>-<time>` next to it (or, if that is not possible, in `C:\Users\<you>\.impact_gui\ssh-config-backups`). If no copy can be saved, IMPACT does not change your lines. It then writes an error to the console and the log file that explains the exact change to make by hand. (Until then, remote Docker may fail if your own block points to another key.)

---

## Quick start

**Local (your own PC):**

1. Double-click **`IMPACT.bat`** (or your Desktop shortcut, see [Launcher](#launcher-and-desktop-shortcut)).
2. Enter your **GitHub username** and an **RStudio password** (click **Suggest** for four random words).
3. If IMPACT shows your public key (a new key, or a key that GitHub does not accept yet), add it to **GitHub: Settings, SSH and GPG keys, New SSH key**.
4. Click **Local Container**.
5. Pick your repository with the folder picker.
6. In the Container Manager, click **Start Container**. The first start builds the image and can take 30 minutes or more.
7. Click **Open in browser**, log in as **`rstudio`** with your RStudio password.
8. When you are done, save your files in RStudio and click **Stop Container**. Confirm with **Yes**. IMPACT copies results back (volume mode) and offers to commit and push your changes.

**Remote (the workstation):**

1. Once only: send your public key to the administrator and wait for your personal account (see [First time on the workstation](#first-time-on-the-workstation-enrolment)).
2. Start `IMPACT.bat`, enter your GitHub username and RStudio password, and check your key as in the local steps above.
3. Check the **Remote IP Address** and **Workstation account** boxes (they are pre-filled) and click **Remote Container**.
4. In the repository list, select your copy of the model. If the list is empty, click **Add repository**.
5. In the Container Manager, click **Start Container**. IMPACT chooses the port, checks the storage folders, builds or updates the image if needed and sets up the tunnel.
6. Click **Open in browser** and log in as **`rstudio`**.
7. When you are done, save your files and click **Stop Container**.

If the page in the browser stops working later (the PC slept or the VPN dropped), see [When the connection is lost: Reconnect](#when-the-connection-is-lost-reconnect).

---

## Step by step

### Step 1: Start the tool

| Method | How |
|---|---|
| **Launcher (recommended)** | Double-click `IMPACT.bat` in the IMPACT folder (`current_version`). |
| **Desktop shortcut** | Double-click `Create-Shortcut.bat` once. It creates an `IMPACT` shortcut on your Desktop that starts `IMPACT.bat`. |
| **From a PowerShell 7 terminal** | `pwsh -File .\IMPACT_Docker_GUI_v2.ps1` in the IMPACT folder. |

`IMPACT.bat`:

- checks that the IMPACT files are next to it (`IMPACT.bat` must stay in the IMPACT folder; for a Desktop icon use the shortcut made by `Create-Shortcut.bat`),
- looks for PowerShell 7 (on PATH, then in `C:\Program Files\PowerShell\7`),
- explains how to install or update PowerShell 7 if it is missing or older than 7.3,
- starts the GUI,
- keeps the window open with "Press any key to close this window..." when IMPACT stops because of an error (for example a setup step that failed) or crashes, so you can read the messages.

When you click **Cancel** in one of the first dialogs, or **Close** in the Container Manager, IMPACT ends normally and the window closes. If the window ever closes without a message, look at the end of the log file (see [Logs](#logs-and-diagnostics)).

On start, IMPACT checks that the `docker` and `ssh` programs exist, starts its log file and switches the console to UTF-8 (so umlauts display correctly). If Git for Windows is missing, a yellow warning in the console says that the commit offer is not available in local mode.

### Step 2: GitHub username and RStudio password

The first window asks for two things:

| Field | What to enter | Rules |
|---|---|---|
| **GitHub username** | Your GitHub **username** (the name on your github.com profile; an e-mail address does not work). It is filled in from your last session. | Spaces are removed and it is changed to lowercase. You may also paste your profile link (`https://github.com/<name>`) or `@name`. Only letters, digits, `-` and `_` (up to 39 characters). |
| **RStudio password** | The password you use to log in to RStudio in your browser. | At least 8 characters, not the same as your username, and not a very common password such as `12345678` or `password`. Line breaks, tabs and other control characters are refused. |

The password box has two helpers:

- **Suggest** fills in four random words from a built-in list and shows them once. Four random words are easy to type and hard to guess. Write them down or tick **Remember on this PC** before you click Continue.
- **Remember on this PC** stores the password on this PC, encrypted with the Windows data protection of the Windows user who is signed in. Only that Windows user on that PC can read it back. The next time, the box is filled in (masked). Unticking the box makes IMPACT forget the password. This tick box is only offered on Windows.

> **Use a password that you use nowhere else (not your GitHub password).** IMPACT never shows the RStudio password again after you entered it. If you forget it, use **Set new password** in the Container Manager (see [Step 6](#step-6-the-container-manager)).

If your PC recorded a remote session that is still set up, the first window also offers the extra choice **Reconnect to `<model>` on the workstation** (see [When the connection is lost: Reconnect](#when-the-connection-is-lost-reconnect)).

When you click **Continue**, IMPACT checks the username on github.com while the dialog stays open:

- **Not found**: a message explains how to find your username (click your profile picture on github.com: the name shown there is your username). Correct it and click Continue again.
- **An organisation name** or **an e-mail address**: a message explains that a personal username is needed.
- **GitHub could not be reached** (no internet, proxy, or "too many checks" from your network), or the answer did not come from GitHub (for example a proxy or a Wi-Fi login page answered): the box **GitHub check not possible** asks whether to continue anyway. Choose **No** to correct the name or try again.

If you come back to this dialog with **Back** later, your earlier entries are filled in, and **Cancel** keeps them. The first time, Cancel closes IMPACT.

### Step 3: Your SSH key

An **SSH key** is a pair of two files: a private key that stays secret on your PC and a public key that you may share. GitHub and the workstation use the public key to recognise you without a password.

IMPACT uses one key pair per GitHub username:

```
C:\Users\<you>\.ssh\id_ed25519_<username>       (private key, keep it secret)
C:\Users\<you>\.ssh\id_ed25519_<username>.pub   (public key, safe to share)
```

- **If the key already exists**, it is reused and the public key is printed in the console.
- **If it does not exist**, IMPACT creates it (an Ed25519 key **without a passphrase**, comment `IMPACT_<username>`), copies the public key to the clipboard and shows it in a window with a **Copy to Clipboard** button.

IMPACT also makes sure that the key can be used:

- If the public key file (`.pub`) is missing, IMPACT rebuilds it from the private key. The key itself stays the same, so nothing changes on GitHub or on the workstation.
- Keys made by old IMPACT versions under PowerShell 7.0-7.2 may have the accidental passphrase `-q`. IMPACT removes it by itself; the key stays the same.
- If the key has any other passphrase, or cannot be created or read, the box **SSH key problem** explains what to do (for example: remove the passphrase with `ssh-keygen -p -f "<key file>"`, or rename both key files and start IMPACT again to get a new key). IMPACT then stops and the window stays open.

**Add the public key to GitHub** (needed for git pull and push):

1. On github.com click your profile picture, then **Settings**, then **SSH and GPG keys**, then **New SSH key** (or open <https://github.com/settings/keys>).
2. Give it a title you will recognise (for example `IMPACT laptop`), paste the key and click **Add SSH key**.

**GitHub key check.** Each time you start IMPACT, it asks GitHub whether it accepts your key (with your IMPACT key only). This usually takes about a second, and up to about 10 seconds if your network blocks GitHub's SSH port 22. The check runs once per key in each session; going **Back** does not repeat it.

- If GitHub does **not** accept the key yet, the window **Add your SSH key to GitHub** shows your public key (already copied to the clipboard) with four buttons: **Copy key**, **Open GitHub** (opens <https://github.com/settings/keys>), **Check again** (after you added the key) and **Continue anyway** (git pull and push will not work until the key is on GitHub).
- If GitHub cannot be reached (offline, VPN, firewall), or the GitHub host key stored on this PC does not match, the window does not appear; a warning in the console and the log says so.
- If ssh cannot use the key file itself (on Windows usually because other users may read the file), the window does not appear either, because adding the key to GitHub would not help. The warning in the console and the log gives the fix (an `icacls` command, or rename both key files and start IMPACT again).

What happens with the private key:

- **Local mode:** it is mounted read-only into your container on your own PC, so git in RStudio can use it.
- **Remote mode:** it is **copied into your personal account on the workstation**. Please read [Your GitHub key on the workstation](#your-github-key-on-the-workstation).

If the Windows `ssh-agent` service runs, IMPACT also loads the key into it. IMPACT does not need the agent.

### Step 4: Local or remote

The dialog **Container Location - IMPACT NCD Germany** has these controls:

| Control | What it does |
|---|---|
| **Local Container** | Testing on your own PC with Docker Desktop. |
| **Remote Container** | Heavy simulation runs on the workstation. Check **Remote IP Address** and **Workstation account** first. |
| **Renew key** | Creates a new SSH key pair (see below). |
| **Enable Debug Mode** | Shows detailed progress messages in the console. Turn it on when something does not work. |
| **Back** | Returns to the username/password dialog. |

- **Remote IP Address:** four numbers from 0 to 255, separated by dots and without leading zeros, for example `192.0.2.10` (**Invalid IP Format** otherwise). The box is pre-filled with the address you used last on this PC (from IMPACT's settings file). If there is none, it is pre-filled when a file named `.env` next to the IMPACT files (or one folder above) contains a line `WORKSTATION_IP=<address>` (the address may be in quotes, the line may start with `export `, and a comment after the address, `# ...`, is ignored). Otherwise ask the administrator for the address. IMPACT remembers it on this PC after you chose Remote Container.
- **Workstation account:** your personal account on the workstation. The box is pre-filled with the account you used last with that address. For a first use it holds your GitHub username in lowercase when that is a valid account name. If the administrator created your account under another name, enter that name.
- **Renew key:** use it when you want a new key, for example after a lost PC. After a confirmation, IMPACT renames your old key pair to `<name>.old-<date and time>` (nothing is deleted) and takes it out of the ssh-agent. Then the normal key setup of [Step 3](#step-3-your-ssh-key) creates a new pair and runs the GitHub step. A last window shows the new public key, which you send to the administrator so they can enrol it on the workstation. If no new pair can be made, the old one is put back.

### Step 5: Choose the repository

If anything in this step fails or you cancel, IMPACT returns to **Step 4**.

#### 5a. Local

1. A folder picker opens (it starts in your Documents folder). Select the **main folder of the model repository**: the folder that contains `docker_setup`.
2. IMPACT checks the folder:
   - **Network Folder Not Supported**: the folder is on a network drive or share (`\\server\...` or a mapped drive). Docker Desktop cannot use it. Clone the repository to a folder on your PC, for example `C:\Users\<you>\Repositories`.
   - **Not a Model Repository**: there is no `docker_setup` folder. You probably selected the parent folder.
   - **Unsupported Folder Name**: the folder name cannot be turned into a Docker name. Rename it using only letters, digits, `-` or `_`.
   - Folder names with spaces, brackets or umlauts (for example `IMPACTncd_Germany - Kopie`) are accepted: IMPACT uses a cleaned-up name (`IMPACTncd_Germany_Kopie`) for the container and image. The folder itself is not renamed.
   - **Folder Inside OneDrive**: works, but OneDrive keeps syncing Git data and large outputs. A folder outside OneDrive is recommended. Choose **Yes** to continue anyway.
   - **No Git Repository Found**: the folder has no `.git`. You can continue, but the commit offer at Stop will not work.
3. IMPACT checks Docker Desktop:
   - If it is not running, IMPACT tries to start it and checks about 30 times whether the engine is up (at least half a minute).
   - **Docker Startup Issue**: **Yes** = start Docker Desktop yourself, wait until it says the engine is running, then click OK to check again; **No** = continue anyway (starting a container will fail until Docker runs); **Cancel** = go back.
   - **Docker Access Denied**: your Windows account may not use Docker Desktop. Ask IT to add you to the local `docker-users` group (an administrator runs `net localgroup docker-users "DOMAIN\you" /add`), then sign out of Windows and back in.
   - **Docker Not Reachable**: Docker stopped answering; start it and try again.

#### 5b. Remote

1. **Key login test.** IMPACT tries to log in to your personal workstation account with your key.
   - **Workstation not reachable**: check the network or VPN, that the workstation is on and that the IP is right.
   - **Workstation identity changed**: the workstation presented a different SSH host key than last time. This is normal after a reinstall, but could also mean someone is intercepting the connection, so IMPACT stops. Ask the administrator. If the workstation was reinstalled, run `ssh-keygen -R <ip>` in PowerShell and start IMPACT again. The message shows the command with the right address.
   - **Not enrolled on the workstation**: the workstation does not know your key (yet). See [First time on the workstation](#first-time-on-the-workstation-enrolment).
2. **Site settings check.** After the key login, IMPACT reads the settings of the workstation and the numbers of your account in one step. It stops with a message when something is not ready:
   - **Workstation not prepared**: the workstation is not set up for this IMPACT version. The message names the administrator's contact; tell them.
   - **New IMPACT version needed**: this IMPACT is older than the workstation allows. Get the current IMPACT version (see [Several users on the same workstation](#several-users-on-the-same-workstation)).
   - **Enrolment not finished**: your account exists but is not yet in the shared group that IMPACT needs. Ask the administrator to finish your enrolment.
3. **Key copy.** IMPACT copies your private key to `~/.ssh/id_ed25519_<username>` in your account on the workstation (needed by git inside the container and for pushing at Stop). See [Your GitHub key on the workstation](#your-github-key-on-the-workstation).
   - **SSH key copy failed**: the copy did not work. If the workstation still has the **same** key from an earlier session, IMPACT notices this and simply continues. Otherwise this box shows the details (and says so when an older, different copy of your key is still there, which GitHub would refuse). Check the network or VPN and try again; if it keeps happening, ask the administrator whether the workstation's disk is full or the folder `~/.ssh` is not writable.
   - IMPACT also makes sure the account's `~/.ssh/known_hosts` file exists and contains a current host key of GitHub (needed when IMPACT pushes from the workstation at Stop). It compares the stored github.com keys with the fingerprints that GitHub publishes. Only if none of them matches does it replace the github.com lines, and only with freshly downloaded keys that match those fingerprints. Lines for other servers are never changed.
4. **Repository list.** IMPACT lists your own copies of the model repositories, in your own repository folder on the workstation. The window always opens, also when the list is empty; in that case it tells you how to get a copy. Choose one and click **Select**.
   - **Add repository**: lists the models that exist on the workstation and that you have no copy of yet. Choose one and IMPACT fetches your own copy (this runs a command on the workstation and can take a while). The list is read again and the new copy is selected. If it fails, a message gives the reason; where the administrator must act, it names their contact.
   - **Update docker_setup**: a copy whose `docker_setup` folder is missing or too old carries a note in the list. Select it and click this button to bring `docker_setup` up to date. The button is enabled only for such a copy. If you start a copy with a too old `docker_setup`, Start stops with a message.
   - If the message says the connection was lost, check the network or VPN.
   - Folder names with spaces, brackets or umlauts are accepted: IMPACT uses a cleaned-up name for the container and image (as in local mode). The folder on the workstation is not renamed.
   - **Unsupported Folder Name**: the folder name cannot be turned into a Docker name. Ask the administrator to rename it using only letters, digits, `-` or `_`.
   - **Not a Model Repository**: the folder has no `docker_setup` folder. Choose the model repository (for example `IMPACTncd_Germany`).
5. **Docker on the workstation.** IMPACT checks that Docker works there:
   - **Docker Permission Denied (Remote)**: your account may not use Docker yet. The message names the administrator's contact.
   - **Docker Engine Missing (Remote)**: Docker is not installed on the workstation (administrator task).
   - Docker installed but not running: the message names the administrator's contact. You cannot start Docker yourself.
   - A warning if your account is not in the `docker` group.

> IMPACT adds the Docker contexts `local` and `remote-<ip>` and uses them only for its own commands, so your own `docker` commands and other Docker tools keep using your active context. One exception: if your active context points at a workstation (its name starts with `remote-`), IMPACT sets it back to `default`. In remote mode it does this only for the context of the selected workstation.

### Step 6: The Container Manager

Before the window opens, IMPACT asks Docker which containers exist:

- **Docker Not Reachable** (Retry/Cancel): Docker Desktop is still starting, or the workstation connection dropped. **Retry** checks again. With **Cancel** the window opens anyway; the status then shows **UNKNOWN (Docker not reachable)**, and the status line asks you to click **Back** and continue again so IMPACT can check once more.
- **Old Container Found**: a stopped container with your container's name exists (made outside IMPACT). Choose **Yes** to remove it; your files are not affected. Otherwise Start will fail.

The Container Manager window shows (remote mode, container running):

```
+-----------------------------------------------------------+
|  *  RUNNING          (or  o  STOPPED, UNKNOWN,            |
|                       or  *  RUNNING, not connected)       |
|     Address      http://base.remote.impact.localhost:18787 |
|     Login        rstudio                                  |
|     Repository   IMPACTncd_Germany                        |
|     Container    IMPACTncd_Germany_jdoe                   |
|     Location     LOCAL   (or REMOTE@<ip>)                 |
|                                                           |
|     [Open in browser]  [Copy address]  [Reconnect]        |
|     [Start Container]  [Stop Container] [Set new password]|
|                                                           |
|  Advanced Options                                         |
|  [ ] Use Docker Volumes (local only)  [ ] Rebuild image   |
|  [ ] High computational demand (remote only)              |
|  Port (remote: Workstation port, read-only)  Custom Params|
|  sim_design.yaml  [.\inputs\sim_design.yaml           ]   |
|  [<- Back]                                    [Close]     |
|  (status line)                                            |
|  Build: 2.1.0 | Commit: abc1234 | Built: 2026-...         |
+-----------------------------------------------------------+
```

- **Address.** The address contains a short name of the model (`base` in the example). LOCAL addresses look like `http://<short name>.local.impact.localhost:<port>`, REMOTE addresses like `http://<short name>.remote.impact.localhost:<PC port>`. Names that end in `.localhost` always lead to your own PC, and Chrome, Edge and Firefox handle this without any setup. The plain forms `http://localhost:<port>` and `http://127.0.0.1:<port>` also work in local mode.
- **Open in browser** and **Copy address** are enabled while the container runs. In remote mode **Open in browser** is enabled when the connection to the workstation is good.
- **Reconnect** is described in [When the connection is lost: Reconnect](#when-the-connection-is-lost-reconnect). It is used in remote mode.
- **The password is never displayed.** If you forgot it, click **Set new password** (enabled while the container runs). IMPACT asks twice (masked) and sets the new password in the running container. This works in local and remote mode. A remembered password follows the change.
- **If your container is already running** (for example you closed IMPACT without stopping), IMPACT shows **Container already running** and enables only **Stop Container** (and in remote mode **Reconnect**). In remote mode it sets up the connection to the running container again. In volume mode (local) it also restores where the results must be copied back to. IMPACT does not manage a running remote container whose repository folder lies outside your own repository folder; the message names the administrator's contact.
- **Different repository folder**: the running container was started from another folder with the same name (for example a second clone of the repository). The message shows both folders. When you click Stop, IMPACT copies results and checks git changes in the folder the container really uses.
- **Results from an earlier session are still in Docker volumes**: if volumes from an earlier session still exist (for example after a crash), IMPACT says so in the status line and offers to copy them back when you click Start (see [Docker volumes](#docker-volumes-how-results-get-back-to-your-folders)). In local mode it also ticks **Use Docker Volumes**.
- **Local mode:** if all RStudio ports (8787-8799) are already used by other containers, the status line says so. Stop another container before you click Start.
- **Back** returns to Step 4 (only when no container is running). **Close** closes IMPACT; if a container is running it asks **Close without stopping?** The container keeps running and you can reconnect later by starting IMPACT again. In local volume mode the question also reminds you that your results stay inside the Docker volumes until you reopen IMPACT and click **Stop Container**.
- If something unexpected goes wrong in the window, **IMPACT - Unexpected error** explains it in plain words and names the log file. You can try again; if it keeps happening, send the log file to the maintainer.
- The footer shows the tool version, the git commit of the tool folder (or `unknown`) and when the tool files were last changed. Include it when you report a problem.

#### What happens when you click Start Container

IMPACT checks everything that can be checked quickly **before** the long image build. The steps below apply to both modes unless marked.

1. **Local only: port.** The Port box must hold a number from 8787 to 8799 without a leading zero (**Invalid port**). In remote mode the box is called **Workstation port** and is read-only: IMPACT chooses a free port on the workstation at Start and shows it there. The port on your PC is part of the address.
2. **Remote only:** your key login must work. **SSH problem** explains the cause (key not enrolled, workstation not reachable, workstation identity changed, login refused) and what to do.
3. **Docker check**: IMPACT asks Docker which containers are running right now.
   - **Docker not reachable**: nothing is built or started, and the status shows UNKNOWN. In local mode, start Docker Desktop, wait until it says the engine is running, and click Start again. In remote mode the message says that IMPACT could log in to the workstation, but Docker there did not answer: check your network or VPN connection and click Start again in a minute; if it keeps failing, ask the administrator to check that Docker runs on the workstation.
   - **Already running**: your container is running after all (for example started from another IMPACT window or another PC). Click **Back** and continue again; IMPACT then connects to it.
4. **Local only: port in use.** If another container already uses the port in the Port box, **Port conflict** appears and IMPACT enters a free port in the box; click Start again to use it. If all ports from 8787 to 8799 are in use, **No free port** asks you to stop a container first.
5. If you already have other IMPACT containers running, IMPACT asks whether to start another.
6. **Local only:** the `docker_setup` folder must exist (**Missing docker_setup**). **Remote only:** the `docker_setup` of your copy must be recent enough; otherwise Start stops with a message (use **Update docker_setup** in the repository list).
7. The **YAML file** in the `sim_design.yaml` box must exist, also on the workstation (**Missing YAML**; **Connection problem** if the workstation could not be asked).
8. **Storage folders.** `output_dir` and `synthpop_dir` are read from the YAML file and both folders are checked:
   - **Local:**
     - **Setting missing in YAML**: add the line (for example `output_dir: ./outputs` or `synthpop_dir: ./inputs/synthpop`) to the file.
     - **Network Folder Not Supported**: the folder is on a network share (`\\server\...`) or a mapped network drive, which Docker Desktop cannot use. Use a folder on your PC, for example one inside the repository.
     - **Path error**: a Linux-style path (`/mnt/...` or `~/...`). Use `sim_design_local.yaml` with Windows or relative paths for local runs.
     - **Folder missing**: IMPACT offers to create it.
   - **Remote:** the workstation keeps the results of each model in the model's own storage folders on the storage disks. `output_dir` must be the model's `outputs` folder (or a folder inside it), and `synthpop_dir` must be the model's `inputs/synthpop` folder (or a folder inside it). If a path points anywhere else, Start stops. The message shows the right folders (with a choice of the disk when the model may use more than one) and offers to write them into your `sim_design.yaml`. Only the two lines `output_dir` and `synthpop_dir` change. After that, **press Start again**. If the model settings of the workstation are missing or broken, Start stops with a message that names the administrator's contact.
   - **Free space (remote):** when the paths are right, IMPACT compares the free space of each disk with the minimum the administrator set. If it is lower, a warning lets you stop or start anyway.
9. **Repository already in use**: another running container uses the same repository folder. If both work in it, edits, git pulls and results mix. The default answer is **No**.
10. **Earlier results found**: Docker volumes from an earlier session still exist (for example after a crash). In local mode this check runs whether **Use Docker Volumes** is ticked or not; in remote mode it looks for volumes of version 2.0 as well. See [Docker volumes](#docker-volumes-how-results-get-back-to-your-folders). If you choose to copy them, the status line shows the progress.
11. **Local, volume mode only:** the helper image `rsync-alpine` is prepared (**Volume helper missing** if it cannot be downloaded).
12. **Image check and build.**
    - **Local:** the image is built if it does not exist yet, or **Rebuild image** is ticked.
    - **Remote:** every person has an image of their own per model. IMPACT compares the image with the files of your copy. If there is no image, it is built. If the `docker_setup` folder changed (or the image has no record of what it was built from), the image is **rebuilt automatically** before the start, with a short message. If only the R package code of the model changed, the box offers **Rebuild now (recommended)** or **Start anyway**. The tick **Rebuild image** always forces a build. A remote rebuild reuses the parts that did not change, so it is faster than the first build.
    The window then switches to "busy": the buttons are greyed out, the status line says `Building the Docker image (30+ min). Progress: see the console window.`, and you should not close the IMPACT window. Follow the progress in the console window. Because the build runs on the window's own thread, Windows may show the window as "Not Responding". If Windows asks whether to close IMPACT because it is not responding, choose **Wait**. Closing it stops IMPACT in the middle of the build. If the build fails:
    - remote only: IMPACT logs in to Docker with the credentials from `docker_setup/.env` in the repository (if present) and tries once more;
    - then **Image build failed** asks whether to try a fallback: build the prerequisite image (`Dockerfile.prerequisite.IMPACTncdGER`) and then the main image again. This can take another 30 to 60 minutes. **Yes** (the default) starts it, **No** stops.
    The login retry and the second build of the main image can reuse parts that were already built. The prerequisite build always starts from scratch, so the fallback still takes a long time. **Build failed** means all attempts failed (or you chose No); see the console output.
13. **Start**: the window stays "busy" (status line `Starting the container. Please wait...`) until the container runs. In local volume mode the volumes are created and your existing files are copied into them (**Volume copy problem** if that reports errors). In remote mode the container is published only inside the workstation (not on the network), and your workstation port is chosen automatically. If the container cannot start, **Container start failed** explains why in plain words, for example "Port 8790 is already in use" or "Port ... is blocked or reserved by Windows. Choose a different port." In remote mode, when a colleague took the chosen port a moment earlier, IMPACT removes the failed container, takes the next free port and tries again (at most three times).
14. **Remote only: password.** The container starts without a password. IMPACT waits up to 60 seconds until the container has finished its start-up, then sets your RStudio password inside it through the encrypted connection. The password is stored there only as a one-way code, so no readable copy exists on the workstation. If this fails, the container is stopped and the message shows the last log lines. A message that the image was built from an older `docker_setup` means: update `docker_setup` and start again.
15. **Setup inside the container**: your SSH key is copied to `/home/rstudio/.ssh` (mode 600), GitHub's host keys are stored in `/home/rstudio/.ssh/known_hosts`, and git gets your name, your e-mail and your IMPACT key (see [Step 7](#step-7-open-rstudio)). In remote mode the image does the key and host-key part itself during its start-up, and IMPACT checks the result. If part of this fails, **Container setup incomplete** says what will not work (for example git pull from RStudio). If the container stopped right after starting, **Container stopped** appears with the path of the log file; ticking **Rebuild image** often helps.
16. **Remote only: tunnel.** IMPACT sets up the tunnel and waits until RStudio answers through it. If the tunnel does not work, the container keeps running and a message names the cause (see [Troubleshooting](#remote-mode-and-the-workstation)).
17. The status changes to **RUNNING** and the console prints the address.

### Step 7: Open RStudio

Click **Open in browser** (or **Copy address** and paste it into your browser).

| Mode | Address |
|---|---|
| **Local** | `http://<short name>.local.impact.localhost:<port>`, for example `http://base.local.impact.localhost:8787`. In local mode RStudio is reachable **only from your own PC**. |
| **Remote** | `http://<short name>.remote.impact.localhost:<PC port>`, for example `http://base.remote.impact.localhost:18787`. |

In remote mode the container on the workstation cannot be reached directly from other computers. IMPACT starts a second, hidden SSH connection on your PC, the **tunnel**. It connects a port on your PC to the RStudio port of your container inside the workstation, and all traffic travels encrypted through it. The port on your PC is taken from the range 18787 to 18799. IMPACT remembers it per workstation and model, so the address of a model stays the same from session to session. If that port is taken by another program, IMPACT uses the next free one and tells you that the address changed. The tunnel is only for your own PC: any program and any person signed in on that PC could use the forwarded port, as in local mode, and the RStudio password remains the protection.

Log in with username **`rstudio`** and your RStudio password from Step 2. After about an hour without activity RStudio may ask for the login again; this is normal.

Your repository is at `/home/rstudio/<repository>` inside RStudio. Changes there are changes to the real files (on your PC in local mode, on the workstation in remote mode). The output and synthpop folders from your YAML file appear as `outputs` and `inputs/synthpop` inside the repository folder. In remote mode the model's storage folders are available inside the container under the same paths as on the workstation, so the paths in `sim_design.yaml` are valid in RStudio and you can see all analyses of the model.

Git inside RStudio is prepared for you:

- your name and the e-mail `<username>@users.noreply.github.com` are set, and `git pull` merges when needed;
- git uses your IMPACT key for GitHub. This is stored in git's own settings inside the container, so the Git pane in RStudio and the RStudio Terminal both use the key;
- if your repository's address is `https://github.com/...` (typical for repositories cloned with GitHub Desktop), git inside the container still talks to GitHub over SSH with your key, so pull and push work. This setting exists only inside the container; the settings of your repository on your PC or on the workstation are not changed;
- GitHub's host key was stored when the container started, so the first pull does not ask "Are you sure you want to continue connecting?".

### Step 8: Stop the container

**Save your files in RStudio and let running simulations finish first.** Then click **Stop Container**.

1. **Stop container?** asks for confirmation. Running simulations are killed and unsaved editor tabs are lost; saved files and output folders are kept. The default answer is **No**, so pressing Enter by accident does nothing.
2. If Docker cannot be reached, **Docker not reachable** says so and nothing changes; check Docker Desktop or the VPN and click Stop again.
3. If the container already ended by itself (crash, reboot), IMPACT skips the confirmation and still tidies up (and copies results back in local volume mode).
4. **Local volume mode:** results are copied back to your folders. Each volume is deleted only after its own copy worked. If a copy fails (for example because the target folder was renamed or moved), **Results still in Docker volumes** lists the volumes that were kept; nothing is lost. See [Docker volumes](#docker-volumes-how-results-get-back-to-your-folders).
5. **Git:** IMPACT checks the repository and offers to commit and push. See [Git](#git-commit-and-push-when-you-stop). In remote mode, when your commit changes the R package folder of the model, a note tells you that the next Start offers a rebuild of the image.
6. **Remote:** after the container stopped, IMPACT ends the tunnel.
7. The status line tells you the result:
   - **All done. You can close this window or start another container.** when everything worked, there was nothing to commit, or you chose **Skip**;
   - **Container stopped.** followed by what was not done, for example `Committed, but the push to GitHub failed.` or `Your changes were NOT checked or committed: git is not installed on this computer. ...`;
   - **Stopped. Results are still in Docker volumes (see the message).** when a copy failed.

While IMPACT stops the container, copies the results and checks git, the window is "busy": the buttons are greyed out and the status line says what IMPACT is doing.

---

## First time on the workstation (enrolment)

Before you can use remote mode, the administrator must create your personal account on the workstation. The workstation recognises you by your public SSH key, so you do not receive a password for it. The steps from your side:

1. Start IMPACT, enter your GitHub username and RStudio password and let IMPACT create your key (Steps 2 and 3).
2. Choose **Remote Container** and check the address and the account name.
3. The workstation does not know your key yet, so IMPACT shows the dialog **Not enrolled on the workstation**. It explains that the workstation did not accept your key for the account, shows your **public key** and has a button **Copy public key**. The dialog is safe to show: a public key is meant to be shared.
4. Click **Copy public key** and send the key to the administrator (the dialog names the next step). You can also send the file `C:\Users\<you>\.ssh\id_ed25519_<username>.pub`.
5. Wait until the administrator tells you that your account exists. Then start IMPACT again and choose **Remote Container**. IMPACT shows the dialog every time until the workstation accepts the key.
6. Your repository list is empty at first. Click **Add repository** and choose the model you want. IMPACT fetches your own copy of it.
7. If you see **Enrolment not finished**, the account exists but is not complete; ask the administrator.

If you lose your PC or want a new key, use **Renew key** in the location window and send the new public key to the administrator.

---

## When the connection is lost: Reconnect

In remote mode the container runs on the workstation, and your browser reaches it through the tunnel on your PC. If your PC goes to sleep, the network changes or the VPN drops, the tunnel stops working. The container and your running R jobs continue on the workstation. Unsaved changes in the RStudio editor are not affected by the tunnel stopping either.

**What you see.** The browser page cannot be reached (or stops answering). In the Container Manager the status reads **RUNNING, not connected**, and the button **Reconnect** is available.

**What to do.**

1. Connect the VPN again (if you use one).
2. **IMPACT is still open:** wait a moment. IMPACT checks the connection every 45 seconds and sets the tunnel up again by itself when it is no longer good. You can also click **Reconnect** at once. IMPACT ends the old tunnel and starts a new one on the same PC port, so the address and your bookmarks stay valid.
3. **IMPACT was closed:** start `IMPACT.bat`. The first window now has the extra choice **Reconnect to `<model>` on the workstation**. Choose it. This needs only your key: the location and repository windows are skipped, and neither the container nor the RStudio password is asked. IMPACT finds your running container and sets up the tunnel.
4. Reload the page in your browser.

The choice lists only sessions started on the same PC. To continue on a second PC, start IMPACT there and choose the same workstation and repository: the Container Manager finds your running container, shows **RUNNING, not connected**, and **Reconnect** connects this PC to it.

A later **Start** after a reconnect asks for an RStudio password (the remembered one, or a new one).

**Other cases.**

| Situation | What you see | What to do |
|---|---|---|
| RStudio page asks for the login again | Normal after about an hour without activity | Log in with `rstudio` and your RStudio password. |
| The workstation was restarted | The container is gone. Unsaved work in RStudio is lost, files on disk are kept. | Start again in IMPACT. |
| The tunnel cannot be set up after Start | The container keeps running and a message names the cause (key not enrolled, workstation identity changed, not connected, PC port busy, forward refused, RStudio not answering) | See [Remote mode and the workstation](#remote-mode-and-the-workstation) and click **Reconnect** or Start again. |

---

## Your GitHub key on the workstation

**Please read this before using remote mode.**

In remote mode IMPACT copies your **private** GitHub SSH key into your personal account on the workstation, to `/home/<your workstation account>/.ssh/id_ed25519_<username>`. It is needed there so that git inside your container, and the push when you stop, can reach GitHub as you. The key has **no passphrase**, and it **stays there** after you stop the container.

**What this means:**

- Every colleague on the workstation has Docker rights, and Docker's own documentation says that these rights are equal to administrator (root) rights on the machine. A person with these rights can enter every container and read every colleague's key copy. The same holds for the administrator. Personal accounts bring order and protect against mistakes; they do not shield you from colleagues who are enrolled on the workstation.
- With a copy of the key, someone can **act as you on GitHub over SSH**: read, push to and delete branches in **every repository your GitHub account can access**, not only IMPACT. GitHub shows such actions as yours. This works until you delete the key on GitHub.
- The RStudio password is handled more carefully. In remote mode IMPACT never stores a readable copy of it on the workstation (it keeps only a one-way code). A colleague with Docker rights can still enter your container without the password.
- In **local** mode your key stays on your PC (it is mounted read-only into your own container, which is reachable only from your PC).

If that is not acceptable for you, use local mode, or talk to the maintainer.

**How to remove the key from GitHub** (for example when you stop working with the workstation, or if you think someone misused it):

1. In PowerShell, show your key's fingerprint:
   ```powershell
   ssh-keygen -lf $HOME\.ssh\id_ed25519_<username>.pub
   ```
   It prints something like `256 SHA256:AbCd... IMPACT_<username> (ED25519)`.
2. On github.com click your profile picture, then **Settings**, then **SSH and GPG keys**.
3. Find the key whose fingerprint (`SHA256:...`) matches, and click **Delete**.
4. If you suspect misuse, also look at **Settings, Security log** on GitHub and tell the maintainer.

After deleting the key on GitHub, the copy on the workstation is useless for GitHub. git pull/push from IMPACT and RStudio stops working until you add a key to GitHub again. For a new key, use **Renew key** in the location window (see [Step 4](#step-4-local-or-remote)); the administrator then enrols the new public key on the workstation.

**How to delete the copy on the workstation** (optional; IMPACT copies it again the next time you use remote mode):

```powershell
ssh <your workstation account>@192.0.2.10 "rm -f ~/.ssh/id_ed25519_<username>"
```

---

## Options reference

| Option | Mode | Default | What it does |
|---|---|---|---|
| **Use Docker Volumes** | Local only (hidden in remote mode) | Off (ticked when you resume a container that uses volumes, or when volumes from an earlier session still exist) | Keeps `outputs` and `inputs/synthpop` in Docker volumes while the container runs. Your existing files are copied in at Start and the results are copied back at Stop. See [Docker volumes](#docker-volumes-how-results-get-back-to-your-folders). Remote mode never uses volumes. |
| **Rebuild image** | Local and remote | Off | Builds the image again even if it exists. Use after changes to the Dockerfile. In local mode the build starts from scratch (without Docker's build cache), so this takes a long time. In remote mode it rebuilds your own image and reuses the parts that did not change. |
| **High computational demand** | Remote only | Off | Adds `--cpus 32 -m 384g` (32 CPU cores, 384 GB RAM limit). Greyed out in local mode. |
| **Set new password** | Both (a button) | Enabled while the container runs | Sets a new RStudio password in the running container. The password is never displayed. |
| **Port** | Local: 8787-8799. Remote: read-only | Local: the next free port. Remote: chosen automatically. | Local: the port RStudio is published on. Each running container needs its own port. A red text below the box explains invalid values. When you click Start, IMPACT checks the port again; if it is taken, IMPACT enters a free one in the box. It checks once more right before the container starts. Remote: the box is read-only and shows the port IMPACT chose on the workstation. |
| **Custom Params** | Both | Empty | Extra `docker run` options for advanced users, for example `--shm-size 4g`. Values in quotes stay together: `-e "MY_VAR=a b"`. In remote mode only a short list is accepted (see below). |
| **sim_design.yaml** | Both | Local: `.\inputs\sim_design_local.yaml`; remote: `.\inputs\sim_design.yaml` | The YAML file with `output_dir` and `synthpop_dir`. A relative path is relative to the repository folder. |

### Custom Params in remote mode

In remote mode these options are accepted:

- `--shm-size`, `--cpus`, `-m` (or `--memory`), `--memory-swap`, `--gpus` and `--ulimit`, each with a value in the form Docker expects,
- `-e NAME=value` for names that IMPACT does not set itself.

Refused are every other option, the variables `USER`, `ROOT`, `UMASK`, `RUNROOTLESS` and `DEFAULT_USER` (they change the account or its rights in the container), and every name that starts with `IMPACT_`. When something is refused, Start explains why. Local mode accepts the same free-form options as before.

### The YAML file

IMPACT reads only two lines of the file: `output_dir:` and `synthpop_dir:`.

- **Local mode** needs Windows paths or paths relative to the repository: `output_dir: ./outputs` or `output_dir: C:\IMPACT\outputs`. That is why local mode uses `sim_design_local.yaml` by default.
- **Remote mode** needs Linux paths in the model's storage folders on the workstation, for example `/srv/model-storage/<model storage name>/outputs` for `output_dir` and `/srv/model-storage/<model storage name>/inputs/synthpop` for `synthpop_dir` (the storage path of your site may differ; IMPACT shows the right folders). A folder inside these two is also allowed. The two folders may be on different disks. When a path is wrong, IMPACT offers to write the right two lines into the file (see Start, step 8). Paths with `..` are refused.
- Values may be in quotes (`"..."` or `'...'`). An empty value, `~` or `null` counts as "not set".
- Network folders (`\\server\...`, mapped network drives) do not work in local mode. IMPACT refuses them with **Network Folder Not Supported** before the image build.

---

## Docker volumes: how results get back to your folders

**Local mode.** With **Use Docker Volumes** ticked, the container writes `outputs` and `inputs/synthpop` into two Docker volumes. This avoids permission problems with folders shared from the host.

- The volumes are named `impactncd_output_<container>` and `impactncd_synthpop_<container>`, for example `impactncd_output_IMPACTncd_Germany_jdoe`. Every repository and user has its own pair.
- **At Start**, your existing files are copied into new volumes. If that reports errors, **Volume copy problem** asks whether to start anyway.
- **At Stop**, the results are copied back to the folders from your YAML file with `rsync`. Each volume is deleted **only after its own copy succeeded**. If a copy fails (for example because the target folder is missing: it was renamed or moved, or it is on a drive that is not connected), or the target folders are unknown, that volume is kept and **Results still in Docker volumes** shows its name. The next Start offers to copy it.
- **Earlier results found** appears at Start when volumes from an earlier session still exist, for example after a crash, a reboot or a failed copy. It appears whether **Use Docker Volumes** is ticked or not; when the Container Manager opens, IMPACT already ticks the box and says so in the status line.
  - **Yes** (recommended): copy their contents into the folders shown, then start. Files on disk that are **newer** than the copy in the volume are kept (for example results of a later run without volumes); the other files get the volume's version.
  - **No**: delete them **without copying** (a second question asks you to confirm; default No).
  - **Cancel**: do nothing.

  After Yes or No the old volumes are removed. If **Use Docker Volumes** is not ticked, the container then starts without volumes.
- **Volume in use**: another container still uses the volume; stop it first.
- If you close IMPACT without stopping, the results stay in the volumes until you start IMPACT again and click **Stop Container**. The **Close without stopping?** question reminds you of this.

**Remote mode.** A remote start never uses Docker volumes, and the control is hidden. Results are written directly into the model's storage folders on the workstation. If volumes of yours are left over from an earlier session (including volumes from version 2.0), the message at Start shows the folder each volume would be copied to:

- **Yes**: copy the contents into that folder, as your own account and the shared group (so nothing in the storage belongs to the root user). A volume is removed only after its copy succeeded.
- **No**: start without copying. The volumes are kept.

---

## Git: commit and push when you stop

After the container is stopped, IMPACT looks at the repository (on your PC in local mode, on the workstation in remote mode):

| Situation | What happens |
|---|---|
| Nothing changed and nothing waiting to be pushed | Nothing. |
| A merge, rebase, cherry-pick or revert is unfinished, or files have conflicts | **Git: unfinished merge** (or rebase, ...) lists the conflicted files and explains how to finish or cancel it in RStudio. Nothing is committed. |
| Files changed | The window **Git Changes Detected** opens (see below). |
| Files changed, but no branch is checked out (git calls this a "detached HEAD") | **Git: not on a branch**: nothing is committed, because such a commit would belong to no branch and would be easy to lose. Start the container again, click **New Branch** in the RStudio Git pane, then commit and push there. |
| No changed files, but commits that are not on GitHub yet (also on a branch that was never pushed) | **Unpushed commits** asks: "Push them to GitHub now?" |
| The changes could not be checked: Git for Windows is not installed on your PC (local mode), the workstation could not be reached, or git could not read the repository | Nothing is committed, and no git window opens. The status line says `Container stopped. Your changes were NOT checked or committed: ...` with the reason and what to do (usually: commit in the RStudio Git pane next time). If Git for Windows is missing, the console also warns about that when IMPACT starts. |

**The Git Changes Detected window**

- The list shows every changed file in its own row with a tick box (scroll sideways for long paths). **Only the files you tick are committed.** Files that were already staged in git before you stopped start ticked. New files that git does not track yet are marked **(new)**. Check the list and tick or untick files as you need. File names with umlauts are shown as they are.
- Type a **commit message** (required).
- **Push to origin after commit** starts unticked. Tick it when you also want to send the commit to GitHub.
- **Commit** commits the ticked files (and pushes when the push box is ticked). **Skip** commits nothing and is the default button, so pressing Enter by accident commits nothing. If you also have earlier commits that are not on GitHub yet, IMPACT then asks whether to push those earlier commits only (your new changes stay uncommitted on disk).

**How the commit and push work**

- The commit is made as **your GitHub username** with the e-mail `<username>@users.noreply.github.com`, in local mode too, the same identity as commits made in RStudio.
- The push uses **only your IMPACT key** (`id_ed25519_<username>`). If your repository's `origin` is an `https://github.com/...` address, only this one push goes over SSH; the `origin` setting is not changed, so GitHub Desktop keeps working.
- A branch that is not on GitHub yet is pushed as a new branch with the same name, also when there are no new changes to commit.
- **Git commit failed** shows git's message; nothing was committed or pushed.
- **Git push failed** says clearly that the commit is saved but **not** on GitHub, with the likely reason, for example: your key is not added to GitHub, your account has no write access, the branch is protected, someone else pushed first (pull in RStudio, then push), GitHub could not be reached, or you are not on a branch.

---

## Troubleshooting

### Starting the tool

| Problem | What to do |
|---|---|
| **"PowerShell 7 was not found"** (in the black window) | Install PowerShell 7 as shown in the window or in [One-time setup](#one-time-setup-on-a-new-pc). Then double-click `IMPACT.bat` again; if the message stays, sign out of Windows and back in once. |
| **"Your PowerShell 7 is too old"** / **PowerShell update required** | Run `winget upgrade --id Microsoft.PowerShell --source winget`, or install the latest version from <https://aka.ms/powershell-release>. |
| **"IMPACT_Docker_GUI_v2.ps1 or IMPACT_Docker_GUI.psm1 was not found"** | `IMPACT.bat` was copied away from the IMPACT folder. Use the one in the IMPACT folder, or create a Desktop shortcut with `Create-Shortcut.bat`. |
| A window flashes and closes | Start `IMPACT.bat` from the IMPACT folder or with the Desktop shortcut. When IMPACT stops because of an error or crashes, the window stays open until you press a key. If the window still closes without a message, look at the end of the log file (see [Logs](#logs-and-diagnostics)). If your Desktop shortcut was made by an older IMPACT version, run `Create-Shortcut.bat` once to renew it. |
| **Docker missing** | For local mode install Docker Desktop. For remote-only use, the `docker.exe` command-line program on your PATH is enough. |
| **Install OpenSSH Client?** / **SSH missing** | Click Yes and accept the Windows permission prompt. Without admin rights, ask IT to install the Windows feature "OpenSSH Client". |
| **IMPACT encountered a fatal error** | Note the message, look at the log file named in the message (see [Logs](#logs-and-diagnostics)) and contact the maintainer. |
| **IMPACT - Unexpected error** | Something unexpected went wrong in a window. Try again; if it keeps happening, send the log file named in the message to the maintainer. |
| **SSH key problem** | Your IMPACT key has a passphrase, or could not be created or read. Follow the steps in the message, then start IMPACT again. |
| **Add your SSH key to GitHub** | GitHub does not accept your IMPACT key yet. Click **Open GitHub**, add the key (it is already copied), then click **Check again**. See [Step 3](#step-3-your-ssh-key). |
| **Copy failed** (in a key window) | The key could not be copied to the clipboard. Select the key text in the window and press Ctrl+C. |
| Console warning that ssh could not use the key file | The key file's permissions are too open. Run the `icacls` command from the warning, or rename both `id_ed25519_<username>` files and start IMPACT again (then add the new key to GitHub). |

### Username and password

| Problem | What to do |
|---|---|
| **Check your GitHub username** | The name was not found, is an e-mail address or an organisation. Use the name shown when you click your profile picture on github.com. |
| **Choose another RStudio password** | At least 8 characters, not your username, not a very common password. Click **Suggest** for four random words. |
| **GitHub check not possible** | No connection to github.com, or an unexpected answer (proxy, firewall, Wi-Fi login page, offline, too many checks). Choose Yes only if you are sure the username is right. |
| You forgot your RStudio password | Start the container (or reconnect to it) and click **Set new password**. |

### Local mode and Docker Desktop

| Problem | What to do |
|---|---|
| **Network Folder Not Supported** | Clone the repository to a local folder such as `C:\Users\<you>\Repositories`. |
| **Not a Model Repository** | Select the folder that contains `docker_setup`. |
| **Docker Startup Issue** | Start Docker Desktop from the Start menu, wait until it shows that the engine is running, then click Yes and OK. |
| **Docker Access Denied** | Your account is not in the `docker-users` group. Ask IT to add it, then sign out and back in. |
| **Docker Not Reachable** | Docker Desktop stopped or is restarting. Wait until it runs and try again. |
| **Docker Not Available** / **Docker Check Failed** | IMPACT could not run the `docker` program on this PC. Install Docker Desktop, or start it and wait until it shows that the engine is running. Then choose **Local Container** again. |

### Remote mode and the workstation

| Problem | What to do |
|---|---|
| **Not enrolled on the workstation** | The workstation does not accept your key for the account. Send the public key shown in the window to the administrator and wait until your account exists (see [First time on the workstation](#first-time-on-the-workstation-enrolment)). Check also that the **Workstation account** box holds the account name the administrator gave you. |
| **Workstation not reachable** | Check the VPN/institute network, that the workstation is on and the IP address. |
| **Workstation identity changed** | Ask the administrator whether the workstation was reinstalled. If yes, run the command shown in the message: `ssh-keygen -R <ip>` in PowerShell. Then start IMPACT again. |
| **Workstation not prepared** | The workstation is not set up for this IMPACT version. Tell the administrator named in the message. |
| **New IMPACT version needed** | This IMPACT is older than the workstation allows. Update your IMPACT folder to the current version. |
| **Enrolment not finished** | Your account is not complete (it is not in the shared group). Ask the administrator. |
| **SSH key copy failed** | Check the network or VPN and start IMPACT again. If it keeps happening, ask the administrator whether the workstation's disk is full or `~/.ssh` is not writable. |
| Repository list is empty | Click **Add repository** and choose a model. |
| **Add repository** or **Update docker_setup** reports a problem | Read the message. It gives the reason and, where the administrator must act, their contact. |
| Start stops because `docker_setup` is too old | Select your copy in the repository list and click **Update docker_setup**. |
| **Unsupported Folder Name** / **Not a Model Repository** (remote) | Ask the administrator to rename the folder (letters, digits, `-`, `_`), or choose the model repository (the folder that contains `docker_setup`). |
| **Docker Permission Denied (Remote)** | Your account may not use Docker on the workstation. Contact the administrator named in the message. |
| Docker is not running on the workstation | Contact the administrator named in the message. |
| **SSH problem** (when clicking Start) | Follow the text: usually "check the VPN", or "close IMPACT and start it again". |
| **Docker not reachable** (when clicking Start, remote) | IMPACT could log in to the workstation, but Docker there did not answer. Check the network or VPN, wait a minute and click Start again. If it keeps failing, ask the administrator to check that Docker runs on the workstation. |
| Start refuses `output_dir` or `synthpop_dir` | Your `sim_design.yaml` points outside the model's storage folders. Let IMPACT write the two right lines when it offers to, then press **Start** again. |
| Warning about little free space | The disk of a storage folder has less free space than the administrator's minimum. Stop, free space or ask the administrator, or start anyway. |
| Start stops because of the model settings of the workstation | The settings of the model on the workstation are missing or broken. Contact the administrator named in the message. |
| Refused **Custom Params** | Remote mode accepts only a short list (see [Custom Params in remote mode](#custom-params-in-remote-mode)). Remove the refused option. |
| Start reports that the image was built from an older `docker_setup` | Update `docker_setup` (**Update docker_setup** in the repository list) and start again. |
| The container did not get its password | The container was stopped and the message shows the last log lines. Start again; if it repeats, send the message to the administrator. |
| Tunnel message: **key not enrolled** | The workstation does not accept your key. See **Not enrolled on the workstation** above. |
| Tunnel message: **workstation identity changed** | See **Workstation identity changed** above. |
| Tunnel message: **not connected** | Connect the VPN or check the network, then click **Reconnect**. |
| Tunnel message: **PC port busy** | Another program uses the PC port. IMPACT takes the next free port and tells you that the address changed. Use the new address. |
| Tunnel message: **forward refused** | The workstation refuses the connection. Contact the administrator named in the message. |
| Tunnel message: **RStudio does not answer** | The message shows the last lines of the container log. Try again with **Reconnect**. If it keeps happening, send the lines to the administrator. |
| Status **RUNNING, not connected** | Click **Reconnect**, or wait for the automatic check (every 45 seconds). See [When the connection is lost: Reconnect](#when-the-connection-is-lost-reconnect). |
| The container is running, but IMPACT does not manage it (repository folder outside your own folder) | The container belongs to an older setup. Contact the administrator named in the message. |

### Starting a container

| Problem | What to do |
|---|---|
| **Invalid port** (local) | Enter a number between 8787 and 8799 without a leading zero. |
| **Port conflict** (local) | Another container uses that port. IMPACT has entered a free port in the Port box; click Start again. |
| **No free port** (local) | All ports 8787-8799 are in use. Stop one of your containers. |
| **Container of an older version** (remote) | A container with your container name runs on the workstation, but it was started outside your repository folder, usually by IMPACT version 2.0 from the shared account. IMPACT leaves it alone so that no work in that folder is lost. Tell the administrator named in the message; they save its results and stop it. |
| "Port ... is already in use" (in **Container start failed**) | Local: choose another port between 8787 and 8799. Remote: IMPACT retries with the next free port by itself (up to three times); click Start again if it still fails. |
| "Port ... is blocked or reserved by Windows" | Windows (Hyper-V/WSL) reserved it. Choose another port. |
| **Missing YAML** | Check the file name in the `sim_design.yaml` box. Local mode expects `inputs\sim_design_local.yaml`. |
| **Setting missing in YAML** / **Path error** / **Folder missing** / **Network Folder Not Supported** | See [The YAML file](#the-yaml-file). |
| **Docker not reachable** (when clicking Start, local) | Start Docker Desktop, wait until it says the engine is running, then click Start again. |
| **Already running** | Your container already runs (perhaps started from another window or PC). Click **Back** and continue again to connect to it. |
| **Image build failed** | Read the console output. **Yes** tries the fallback build (another 30 to 60 minutes), **No** stops. |
| **Build failed** | Read the console output. Common causes: no internet, Docker Hub download limit, disk full. Try again later or contact the maintainer. |
| **Volume check failed** / **Volume error** | Docker could not check, create, prepare or remove a Docker volume. Check that Docker runs (in remote mode also the network or VPN) and that the disk is not full, then click Start again. |
| **Copy failed** (at Start) | The results from an earlier session could not be copied out of the Docker volumes, so the container was not started. Nothing was deleted. Do the same as for **Results still in Docker volumes** below: recreate or reconnect the folder named in the message, then click Start and choose Yes in **Earlier results found**. |
| **Volume helper missing** | Docker could not download the small Alpine Linux image. Untick **Use Docker Volumes** or check the network. |
| **Container stopped** right after starting | Tick **Rebuild image** and start again; check the log. |
| **Container setup incomplete** | Stop and start the container again. If git still does not work in RStudio, check that your key is on GitHub. |
| A stopped container with the same name exists | Answer Yes in **Old Container Found**. Local mode: you can also remove it in Docker Desktop (Containers). Remote mode: ask the administrator to remove it on the workstation. |
| **Remove Failed** | The old container could not be removed. Local mode: remove it in Docker Desktop (Containers), then click Start. Remote mode: ask the administrator to remove it on the workstation, then click Start. |

### Stopping and git

| Problem | What to do |
|---|---|
| **Results still in Docker volumes** | Nothing is lost. If the message says that a folder does not exist, create it again (or reconnect its drive). Then click Start and choose Yes in **Earlier results found**, or ask the maintainer and quote the volume names. |
| **Stop failed** | Docker did not stop the container. Local mode: check that Docker Desktop runs. Remote mode: check the network or VPN. Then click Stop again. |
| **Git error** | The commit or push stopped with an unexpected error. Read the message and the log file. Your files stay in the repository folder; next time, check the Git pane in RStudio and commit or push what is left. |
| **Git push failed** | Your commit is saved but not on GitHub. Follow the hint in the message, then push from the Git pane in RStudio. |
| **Git: unfinished merge** | Start the container, resolve the conflicts in RStudio and commit there. |
| **Git: not on a branch** | Start the container, click **New Branch** in the RStudio Git pane, then commit and push there. |
| Status line: "Your changes were NOT checked or committed" | The reason follows in the same line. Without Git for Windows on your PC (local mode), commit in the RStudio Git pane or install Git for Windows. If the workstation could not be reached, your changes are still saved there; commit them in RStudio next time. |

### Windows and dialogs

| Problem | What to do |
|---|---|
| Dialogs open on the wrong monitor | Move the mouse to the monitor you want before the dialog opens; windows open on the monitor with the mouse pointer. |
| The window says "Not Responding" during a build or another long step | Normal: the build, the rest of Start, Stop (with copying results back from Docker volumes) and the git check run on the window's thread. Watch the console window; the window comes back when the step is done. If Windows asks whether to close IMPACT because it is not responding, choose **Wait**. Closing it stops IMPACT in the middle of that step. |

---

## Logs and diagnostics

IMPACT writes a log file:

```
C:\Users\<you>\.impact_gui\logs\impact.log
```

- It is created automatically. When it is larger than 512 KB at start, it is renamed to `impact.log.1` (replacing an older `impact.log.1`) and a new log starts.
- Levels: `Info`, `Warn`, `Error`, `Debug`.
- **All levels, including Debug, are always written to the file.** The console shows Debug lines only when **Enable Debug Mode** is ticked in Step 4. The RStudio password is not written to the log.
- Environment variables:

| Variable | Effect |
|---|---|
| `IMPACT_LOG_FILE` | Path of the log file (default: `C:\Users\<you>\.impact_gui\logs\impact.log`). |
| `IMPACT_LOG_DISABLE` | `1`, `true` or `yes` switches the log file off. |

IMPACT also keeps small files in `C:\Users\<you>\.impact_gui`:

| File | What it holds |
|---|---|
| `settings.json` | Your last GitHub username and, per workstation address, your account, the time of last use and the remembered ports. No password and no key. |
| `tunnels.json` | One record per tunnel of this PC (used for Reconnect). No password and no key. |
| `rstudio-password.json` | Only when you ticked **Remember on this PC**: your RStudio password, encrypted for your Windows user. |
| tunnel log files | Why a tunnel failed, if it did. |

You can delete these files at any time; IMPACT then starts with empty boxes (and forgets a remembered password). A file that cannot be read is set aside under a new name and replaced. Without `tunnels.json` the first window offers no Reconnect choice; the normal windows lead to the running container, and **Reconnect** in the Container Manager connects to it.

When you report a problem, send the log file and the footer line of the Container Manager (Build / Commit / Built). The log, the settings file and the tunnel logs contain the workstation address: send them only to the administrator.

---

## Several users on the same workstation

- **Personal accounts and repositories:** every person has their own account and their own copy of each model repository in their own repository folder. One container runs per person and model; containers for several models can run at the same time.
- **Containers** are named after the repository and your GitHub username, so colleagues never share a container. In remote mode every person has their own image per model.
- **Ports:** IMPACT chooses a free port on the workstation by itself for every remote container. A port counts as busy when any program or container on the workstation uses it. On your PC, every model keeps its own address (port range 18787 to 18799).
- **Session details:** the details of a running container (repository, user, port, mode) are kept in the container itself, so you can reconnect after closing IMPACT.
- **Update together:** the workstation names the lowest IMPACT version it accepts. If your IMPACT is older, remote mode stops with **New IMPACT version needed**. In local volume mode, do not stop a running container with an older IMPACT version than the one that started it: older versions use other names for the Docker volumes and do not copy your results back; the results stay in the volumes until the current version offers to copy them at the next Start (**Earlier results found**). See [Known bugs](KNOWN_BUGS.md).
- **Keys and passwords:** see [Your GitHub key on the workstation](#your-github-key-on-the-workstation).
- **Copying files to your PC:** tools such as WinSCP work with your personal account and your key.

---

## Launcher and desktop shortcut

- **`IMPACT.bat`** starts the tool. It needs PowerShell 7.3 or newer and explains how to install it if it is missing. It never falls back to the old Windows PowerShell. When IMPACT stops because of an error or crashes, the window waits for a key press, so you can read the messages. When you cancel or close IMPACT normally, the window closes.
- **`Create-Shortcut.bat`** creates `IMPACT.lnk` on your Desktop with the IMPACT icon. The shortcut starts `IMPACT.bat` in the IMPACT folder, so keep the folder where it is (run `Create-Shortcut.bat` again if you move it).
- **Updating from an older IMPACT version:** run `Create-Shortcut.bat` once after updating, even if you already have an IMPACT shortcut. Older shortcuts start PowerShell directly, so they skip the checks in `IMPACT.bat`.
- **To give the tool to a colleague**, copy the whole `current_version` folder: `IMPACT.bat`, `Create-Shortcut.bat`, `IMPACT_Docker_GUI_v2.ps1`, `IMPACT_Docker_GUI.psm1`, `IMPACT_Docker_GUI.psd1` and `IMPACT_icon.ico`. The Dockerfiles (`docker_setup`) and the YAML files are part of the model repository, not of the tool.

---

## Workstation setup (for the administrator)

The administrator of the workstation has separate guides for setting up the workstation, enrolling people, fetching model repositories and checking the health of the setup. They are not part of this public guide. If something on the workstation needs the administrator, the IMPACT messages name their contact.

---

## Coming from version 2.0

Version 2.0 used one shared account on the workstation. Version 2.1 uses personal accounts. When you start remote mode, IMPACT corrects the SSH entry and the Docker connection on your PC that still point to the shared account, so you do not have to change them yourself. Ask the administrator for your personal account (see [First time on the workstation](#first-time-on-the-workstation-enrolment)).

---

## Glossary

| Term | Meaning |
|---|---|
| **Docker** | Runs programs in isolated *containers*, a bit like a light virtual machine. |
| **Docker Desktop** | Docker for Windows. Used for **local** containers. |
| **Docker Engine** | Docker on Linux. Used on the **workstation**. |
| **Image** | The blueprint of a container (Linux, R, RStudio Server, packages). Built from the Dockerfile in `docker_setup`. |
| **Container** | A running copy of the image: your RStudio Server. |
| **Bind mount** | A host folder that appears inside the container; changes are visible on both sides immediately. |
| **Docker volume** | A storage area managed by Docker. Used in local volume mode for outputs and synthpop. |
| **SSH** | Secure remote login. Used for the workstation and for git with GitHub. |
| **SSH key** | A key pair: the private key stays secret, the public key goes to GitHub and the workstation. |
| **Enrolment** | The administrator creates your personal workstation account from your public key. |
| **Tunnel** | A hidden SSH connection that forwards a port on your PC to your container on the workstation, so your browser reaches RStudio through an encrypted connection. |
| **Reconnect** | Starts a new tunnel on the same PC port for a container that is still running. |
| **known_hosts** | A file with the host keys of servers you have connected to, so SSH can tell if a server suddenly changes. |
| **Docker context** | A named setting that tells Docker which engine to talk to (your PC or the workstation). IMPACT chooses it only for its own commands; it only switches an active `remote-...` context back to `default`. |
| **sim_design.yaml** | The model's settings file; IMPACT reads `output_dir` and `synthpop_dir` from it. |
| **rsync** | A file copy program; used to copy results out of the volumes. |
| **Workstation account** | Your personal Linux account on the workstation, written `<your workstation account>` in this guide. |
| **Container name** | `<repository>_<username>`, for example `IMPACTncd_Germany_jdoe`. |

---

*IMPACT NCD Germany Docker GUI v2.1.0*
