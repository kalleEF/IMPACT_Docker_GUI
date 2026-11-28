# Reference copy of `docker_setup`

Every model repository of the IMPACT models (for example GLP1, Meat and Base) carries a
folder `docker_setup`. The IMPACT Docker GUI builds the model image from the folder in the
model repository. This folder is the reference copy of it: the version that the GUI code and
the tests in `tests/docker_setup/` of this repository are written for. `README.md` describes
the folder itself.

Two files exist only here:

- `REFERENCE.md`, this file;
- `dockerignore_for_repository_root`, the text of the file `.dockerignore` that lies at the
  top of every model repository, next to `docker_setup`.

`impact_model.json` here carries the values of the Base model. The other model repositories
keep their own values in `impact_model.json` (see `README.md`, section 5).

`Dockerfile.IMPACTncdGER` was made from the `Dockerfile.IMPACTncdGER` that the main
branches of the GLP1 and Meat repositories carry before version 2 of this folder. Its
default names are those of the Base model (the repository `IMPACT-NCD-Germany_Base` and
the package folder `Rpackage/IMPACTncd_Ger_model_pkg`). The Base repository's own
`Dockerfile.IMPACTncdGER` names the repository in other lines (`ARG REPO_NAME` and
`ENV FINAL_REPO_NAME`), so Base gets the changes of this folder by hand, as point 2 below
says for such a repository. In the step-by-step guide that the administrator received with
version 2 of this folder (`README_FIRST.md`, which is not part of this repository), this is the path of step 3 for a
`Dockerfile.IMPACTncdGER` that differs: step 5 leaves out the line that copies this file,
and the changes of `Dockerfile.changes.md` (a file of the same delivery) are made by hand.

This repository is public. In both Dockerfiles of this copy, the line `LABEL maintainer=...`
therefore holds the placeholder `(as in the model repository)`. Each model repository keeps
its own maintainer line.

How the copies are kept in step:

1. A change is made here first, on a branch, and must pass the tests:
   `bash tests/docker_setup/run-tests.sh`, then `bash tests/docker_setup/check-the-tests.sh`.
   GitHub runs both in the job `docker-setup-tests` of `.github/workflows/test.yml`: for
   every push to `main` or `dev-v2.1` and every pull request into one of them that changes
   `docker_setup/`, `tests/docker_setup/` or the GUI module
   `current_version/IMPACT_Docker_GUI.psm1` (the tests run the GUI's in-container SSH
   set-up from that file), at every manual start of the workflow, and once a week. A
   change of another GUI file alone does not start them.
2. Then the change goes into every model repository and every branch used with the GUI:
   the changed files of this folder, except the two files above and `impact_model.json`
   (each model keeps its own values there; `setup_version` is raised there by hand, see
   point 4), and `dockerignore_for_repository_root` as `.dockerignore` at the top of the
   repository. The line `LABEL maintainer=...` of the model repository stays as it is
   there. A model repository whose `Dockerfile.IMPACTncdGER` differs from this one gets the
   same change by hand.
3. A change that was made in a model repository first is copied back here, and tested here.
4. When a change alters what the GUI can expect from an image, raise `setup_version` in
   `impact_model.json` and the label `impact.setup_version` in `Dockerfile.IMPACTncdGER`
   together, in every copy.

To check that a model repository is in step, compare its folder with this one, for example
`git diff --no-index --stat <GUI repository>/docker_setup <model repository>/docker_setup`.
These may differ:

- `impact_model.json` and the two files above;
- the line `LABEL maintainer=...` of both Dockerfiles (a placeholder here);
- the files each model keeps for its own packages: `Dockerfile.prerequisite.IMPACTncdGER`,
  `apt-packages.txt`, `r-packages.txt`, `install_packages.sh`, `update-apt-packages.sh` and
  `update-apt-packages.ps1`;
- for a model whose Dockerfile has lines of its own (for example another repository name),
  those lines of `Dockerfile.IMPACTncdGER`.

All other files must be identical.
