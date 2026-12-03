#!/bin/bash
#PBS -l select=1:ncpus=1:mem=8gb:scratch_local=10gb
#PBS -l walltime=4:00:00
#PBS -N my_job
#PBS -j oe
#PBS -o logs/
# ? 1a. Select the resources for the job
# ! https://my.metacentrum.cz/qsub-assembler

# ? 1b. Prepare the job
# A job of a uv project: the project at a commit, in its uv environment, both in the job's scratch; needs nothing of
# metaenv (docs/job_scripts.md). Submit it after `uv sync` of the clone in a session (it fills uv's cache the job
# takes the environment from) and from the root of the clone on the storage: its log (output and errors, -j oe) goes
# to its logs/, ignored by git; from elsewhere PBS would not find that folder.

# ? 2. Queue this job
# qsub app/meta_worker.sh  # * HEAD of the clone when the job starts (do not commit, pull or switch branches until then)
# qsub -v COMMIT=$(git rev-parse HEAD) app/meta_worker.sh  # * set an explicit commit
# qsub -J 1-100 -v COMMIT=$(git rev-parse HEAD) app/meta_worker.sh  # * a batch: 100 subjobs, indexes 1 to 100

# fail on any error, unset variable, or pipe failure; clean the scratch automatically on exit or termination
set -euo pipefail
trap clean_scratch EXIT TERM

# ? 3. Clone the repository from the storage into the scratch, checkout the commit, and run the command
# the project in the scratch, at COMMIT (by default HEAD of the clone when the job starts); its environment there too,
# only from uv's cache in the home of the frontend (PBS gives the node's own one), so no git server is needed. uv from
# its installer (~/.local/bin); a batch job does not read ~/.bashrc.
export HOME=$PBS_O_HOME TMPDIR=$SCRATCHDIR PATH=$PBS_O_HOME/.local/bin:$PATH
export UV_LINK_MODE=copy UV_OFFLINE=1 UV_FROZEN=1
storage_repo_dir=$(git -C "$PBS_O_WORKDIR" rev-parse --show-toplevel)  # the root of the clone qsub was run in
git clone --quiet "$storage_repo_dir" "$SCRATCHDIR/repo"
cd "$SCRATCHDIR/repo"
git checkout --quiet --detach "${COMMIT:-HEAD}"
commit=$(git rev-parse HEAD)
echo "job $PBS_JOBID on $(hostname -f): commit $commit"

# ? 4. Prepare data and outputs
# TODO: only for a project with DVC (otherwise delete): the data of the commit the job needs, from the DVC remote on
# the storage into the cache of the clone in the scratch (count them in scratch_local above)
# uv run dvc pull data/<data>.dvc

# TODO: results to the clone on the storage (an absolute path), as on your machine, since the scratch is cleaned at the
# end; e.g. to its ignored outputs/, a folder named by the commit and the batch (or the job), one for each index (or let
# your command name it). The index of a subjob of a batch (qsub -J), 1 for a single job.
index=${PBS_ARRAY_INDEX:-1}
batch=${PBS_ARRAY_ID:-$PBS_JOBID}  # 12345[].pbs-m1.metacentrum.cz or 12345.pbs-m1.metacentrum.cz
batch=${batch%%.*} batch=${batch%%\[*}  # 12345, the number alone
output_dir=$storage_repo_dir/outputs/${commit:0:8}-$batch/$index
mkdir -p "$output_dir"

# how to get them next to the other results of a clone on your machine
echo "results, from the root of your clone:"
echo "rsync -a $storage_repo_dir/outputs/ outputs/"

# ? 5. Run your command
# TODO: your command, its settings versioned in the repository (in this script, or a config it reads); in a batch, the
# index picks the scenario of the subjob from a list in the repository
uv run python app/my_awesome_experiment.py --scenario "$index" --output "$output_dir"
