# Job scripts of uv projects

A project whose dependencies are all Python packages needs no image: uv installs them on the node, PyTorch's CUDA
wheels bring CUDA along and need only the driver of the node. Develop and debug it in a session (`job session -g 1`,
VS Code), run it by a job script of its own, submitted by plain `qsub`. The script needs nothing of metaenv, so it
runs for anyone and at any old commit. Copy [`meta_worker.sh`](meta_worker.sh) into the project (e.g. `app/`) and
fill in its `TODO`s. A project that needs more than Python packages runs in an image, by the same kind of script
([images.md](images.md#jobs)).

## From your repository to a job

The jobs need a clone of the project on the storage (they clone it into their scratch) and its dependencies in uv's
cache in your home on the storage (they build their environment from it, offline). Both are made in a session, not
on the frontend: the frontend is shared by everyone, and `uv sync` of a large project downloads and unpacks gigabytes.

```bash
# once: the clone and uv's cache, in a session started in ~/projects on the frontend (e.g. nympha)
cd ~/projects
job session -w 2                           # prints how to connect, e.g. `job shell <id>`
job shell <id>                             # a shell inside the session, in ~/projects
git clone <git url> my_project             # the keys of the frontend work here too (ssh.md)
cd my_project
uv sync                                    # uv's cache in the home of the frontend, .venv for the session
exit                                       # then `job kill <id>`, or keep it for the next sync

# each run, from the root of the clone on the frontend
cd ~/projects/my_project
qsub app/meta_worker.sh
job log out <id>                           # its output; job list: the ids
```

The runs of a project usually differ in a scenario (a parameter, a seed, a part of the data): a batch of them is an
array job, below.

Later, you work on your machine and push; before the next run, `git pull` in the clone, and in a session also
`uv sync` when `uv.lock` changed. The job runs what is committed in the clone, never uncommitted changes.

Do not run `uv` in the clone from your machine, e.g. over the storage mounted by NFS: a uv environment links its
Python by an absolute path of the machine it was made on, and uv's cache of your machine is not the one the jobs read.
Git itself works from anywhere, so cloning and pulling from your machine is fine.

## What the script does and why

- `PBS_O_WORKDIR` and `PBS_O_HOME` are the folder `qsub` was run in and its home: submit from the root of the clone
  (outside a clone the job ends at once), from the frontend whose home has the cache (`job shell` gives a session
  that same home).
- The log of the job (`#PBS -j oe -o logs/`): its output and errors in one file, in the folder `logs/` of the clone,
  not next to your code; relative to the folder `qsub` was run in, hence the root. The project keeps the folder in git
  by `logs/.gitignore` (`*` and `!.gitignore`), so it is in every clone and its content is not committed.
- The clone of the commit in the scratch: without `COMMIT`, HEAD of the clone when the job starts. A job may wait in
  the queue for hours; to run it at the code you submit it at while you go on committing or switch branches, give it
  the commit, `qsub -v COMMIT=$(git rev-parse HEAD) app/meta_worker.sh`; for a batch, one `qsub -J` gives it to all
  its subjobs.
- The environment in the `.venv` of the clone in the scratch, on the node's disk (git does not copy the `.venv` of the
  clone on the storage). The cache is on another file system, hence `UV_LINK_MODE=copy`.
- `UV_OFFLINE`: no git server, no SSH keys on the node; dependencies from a git server come from uv's cache too. A
  dependency missing in the cache ends the job at once, before the work; `uv sync` of the project at that commit, in
  a session, puts it there.
- The data of a project with DVC: `dvc pull` of the `.dvc` files the job needs, at the commit, from the DVC remote on
  the storage into the cache of the clone in the scratch, so the job reads them from the node's disk and its data are
  those of its commit. Data missing in the remote (not pushed) end the job at once, before the work.
- The settings of a run are versioned in the repository (in the script, or a config it reads), not passed by
  `qsub -v`, so the commit (and the index of a subjob) says all about a result. Results go to the clone on the
  storage, as on your machine, to a folder named by the commit and the batch, one for each index,
  `outputs/<commit>-<batch>/<index>` (ignored by git, e.g. in the `.gitignore` of python_package; a single job is a
  batch of index 1); the scratch is cleaned at the end.

## Batches: array jobs

`qsub -J 1-100` submits one array job of 100 subjobs (`-J 0-90:10`: 0, 10, …, 90): each runs the script as a job of its
own, with its own scratch and log, and with its index in `PBS_ARRAY_INDEX`. The script passes the index to your
command, which picks the scenario of the subjob from a list versioned in the repository (e.g. a config), so the batch
needs no `qsub -v` but `COMMIT`, and one `qsub` gives the same commit to all its subjobs.

```bash
qsub -J 1-100 -v COMMIT=$(git rev-parse HEAD) app/meta_worker.sh   # prints the batch, e.g. 12345[].pbs-m1...
job list                                   # the batch, 12345[] (B: began), and its subjobs, 12345[1], ...
job log out '12345[7]'                     # the output of subjob 7, in the file logs/my_job.o12345.7
job kill '12345[]'                         # the whole batch; '12345[7]' only subjob 7
```

The ids of an array job have brackets: quote them in the shell. So does the scratch of a subjob
(`…/pbs.12345[7].pbs-m1…`): quote `"$SCRATCHDIR"` in your scripts.
