# Known issues and limitations

Problems we know about in the current version, with a workaround where there is one. The IDs in brackets refer to the internal review (findings `F..`, review items `B..-R..` and `C..-R..`); remove an entry here when it is fixed.

## Design limitations

- **Enrolled colleagues can reach each other's containers and key copies on the workstation.** Every enrolled account is in the group `docker`, and Docker's documentation states that this group grants root-level privileges. With them, any enrolled person can enter any container and read every account's files, including the copy of your private key that IMPACT keeps in your workstation account for git. Personal accounts give order and protect against mistakes; between enrolled colleagues, the Docker rights stay open. If you suspect misuse of your key, use **Renew key**, ask the administrator to enrol the new key, and remove the old key from GitHub.
- **Local mode keeps the RStudio password in the container's settings.** On your own PC, `docker inspect` shows it to anyone who can use Docker there. Remote mode starts the container without it and sets it afterwards, so the workstation holds no readable copy.
- **Two clones with the same folder name (F84):** both get the same container name `<repo>_<user>`, so only one of them can run at a time. Containers record their folder (label `impact.repo_path`), and Stop uses that folder.
- **Commit e-mail (F104):** commits use `<user>@users.noreply.github.com`. GitHub links newer accounts by `<id>+<user>@users.noreply.github.com`, so such commits may not show your avatar.
- **No pinning of the workstation's SSH host key (F24):** the first connection trusts whatever key the workstation presents (`StrictHostKeyChecking=accept-new`); later connections refuse a changed key.
- **Local builds start from scratch (B4-R2):** in local mode the first build of the main image, the prerequisite build and every build with **Rebuild image** run with `--no-cache`. Remote builds reuse the unchanged layers.
- **Docker volumes of older versions:** remote mode never uses Docker volumes. Volumes left over from version 2.0 on the workstation are found under their old names at Start and offered for copy-back into the model's storage folders; nothing is deleted before a successful copy. A volume whose files the helper cannot read as your account stays in place; the administrator can copy it back by hand.

## Bugs

- If the folder paths in `sim_design_local.yaml` are set to folders inside the repository with other names (for example `...output_local` and `...synthpop_local`), the container shows them twice: once at their own place in the repository and once as `outputs` and `inputs/synthpop`.
- **Closing the window during a long step (C4-R4):** image builds, Start, Stop (including copying the results back from the Docker volumes) and the git check run on the window's thread, so Windows can show IMPACT as "Not Responding" and the "Please wait" protection cannot run. If Windows asks whether to close IMPACT, choose **Wait**; "Close the program" stops IMPACT in the middle of that step.

## Not verified yet

- **`DOCKER_SSH_OPTS`:** `Set-DockerSSHEnvironment` sets this variable with the IMPACT key, but it is not certain that the docker command-line program reads it. Docker over ssh (the `remote-<ip>` context and the `DOCKER_HOST=ssh://...` fallback) therefore relies on the IMPACT entry in `~/.ssh/config` to find the key.
- **Not yet run on real Windows with a real workstation** (checked with tests on Windows runners and with stand-ins on Linux): the windows and dialogs of version 2.1 (password suggestion and remembering, Set new password, Renew key, the repository list buttons, Reconnect, the Stop dialog with tick boxes); a complete remote session through the tunnel; addresses below `.localhost` in the browsers of managed PCs; setting the password with `chpasswd` through the Docker context from Windows; the rebuild check against a real model image; RStudio's Git pane using the IMPACT key through `core.sshCommand`; the network-drive check for mapped drives; the error dialog for unexpected errors in window handlers.
- **A failed remote start on a taken port:** IMPACT removes the container of the failed attempt before it tries the next port, in case Docker kept it. Whether Docker keeps such a container of an `--rm` start was not checked.
