# Images of projects

A project is run on MetaCentrum in a Singularity image of its environment, named by its fingerprint:
`<images>/<name>-<tag>.sif`, with `tag` the first 12 hex digits of sha256 of `uv.lock`, `.python-version` and
`Dockerfile`, in this order. Any change of the dependencies, of the Python or of the Dockerfile therefore means a new
image, and a commit always finds the image of its own environment; old images stay for old commits. A job needs no
network or SSH keys for its environment, and the image is the same on every node.

`sif image` prints that path for the project you are in, the one place that names an image: `sif build` uses it on
your machine, the job script of the project in the job. Both take `<images>`, the folder of the images, from the file
`.metaenv` in the root of the project, the settings of metaenv for the project in the format of git config,
versioned with the commits; `name` is the name of the repository (by its remote `origin`, else its folder). Its
section `sif` also names the image or the files of its environment otherwise (e.g. without uv):

```ini
[sif]
images = /storage/<storage>/projects/<project>/images
name = myproject
files = Dockerfile conanfile.lock
```

Each key is optional; a folder given on the command line (`sif build <images>`) wins over `images`, e.g. on a
machine that mounts the storage elsewhere. [`example.metaenv`](example.metaenv) shows all settings with their
defaults.

The image holds only the environment, outside `/app`; the job (below) mounts the clone of the commit over `/app`. A
Dockerfile for that, with uv's own image (no Python) and the Python of `.python-version` installed by uv, so the
version of Python is written in one place:

```dockerfile
# syntax=docker/dockerfile:1
FROM ghcr.io/astral-sh/uv:0.13.10-trixie-slim

# git and ssh for the private dependencies (and the git history hatch-vcs takes the version from)
RUN apt-get update \
    && apt-get install -y --no-install-recommends git openssh-client \
    && rm -rf /var/lib/apt/lists/*

# Python of .python-version and the environment outside /root and /app: Singularity runs the image as you, not as
# root, and the job mounts the clone over /app; the project is installed editable from /app, so the job runs the code
# of its commit. Bytecode compiled now, the image is read-only in a job.
ENV UV_PYTHON_INSTALL_DIR=/opt/python UV_PYTHON_PREFERENCE=only-managed UV_PROJECT_ENVIRONMENT=/opt/venv \
    UV_COMPILE_BYTECODE=1 UV_LINK_MODE=copy PATH=/opt/venv/bin:$PATH

COPY . /app
WORKDIR /app
# uv's cache in a cache mount of Docker, kept between the builds and not in the image (hence UV_LINK_MODE=copy)
RUN --mount=type=cache,target=/root/.cache/uv --mount=type=ssh uv sync --frozen
```

Keep the data and the environments of your machine out of the build context in `.dockerignore` (e.g. `.venv`,
`.dvc/cache`, `data`, `output`): they are not part of the image, and the context is copied in full.

## Where the images are and who builds them

The images of a project are in one folder on the storage of the project, shared by everyone in it (e.g. next to its
DVC remote), named by `images` of `.metaenv`, so it is versioned. Whoever changes `uv.lock`,
`.python-version` or the `Dockerfile` builds the image at that commit, as `dvc push` goes with new data; a job at a
commit without its image ends at once and prints how to build it.

An image takes one to several GB, so put the folder on the storage of your project rather than into your home.
`sif build` creates it when missing, only in a folder that exists (e.g. `/storage/<storage>/projects/<project>`), so a
typo in the path does not make a tree of folders:

```bash
cd ~/projects/<project>
sif build              # builds the image of the project as it is, or does nothing when it exists
```

So `sif build` before you submit a job costs nothing when the environment did not change.

Without Apptainer, `docker save` the image and convert it in a job on MetaCentrum by `sif from-docker` (`sif build`
prints the commands).

## Jobs

A job of the project is its own job script, the same as [a job of a uv project](job_scripts.md) with the image in
place of uv: copy [`meta_worker_sif.sh`](meta_worker_sif.sh) into the project (e.g. `app/meta_worker.sh`), fill in its
`TODO`s and submit it from the clone on the storage, with metaenv on your `PATH`:

```bash
qsub -v COMMIT=$(git rev-parse HEAD) app/meta_worker.sh
```

The job clones the commit from the clone on the storage into its scratch and takes the image of the commit by
`sif image` (metaenv from `PBS_O_PATH`, the `PATH` qsub was run with; a batch job does not read `~/.bashrc`); a
missing image ends it at once, before the work. Its commands run in the image (`singularity exec`) with the clone at
`/app`, the scratch and `/storage` mounted, the GPUs only when the job has some.
