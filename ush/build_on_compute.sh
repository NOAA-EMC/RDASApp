#!/bin/bash
# Run the make step of build.sh as a batch job on one compute node and wait for it.
# build.sh configures on the login node first, since compute nodes have no internet access.
#
# Usage: build_on_compute.sh <build_dir> <account> <jobs> <verbose> [subdir ...]
#   With no subdirs the whole bundle is built; otherwise make runs in each subdir in turn.
# Optional environment overrides: BUILD_QUEUE, BUILD_WALLTIME

set -eu

build_dir=$1
account=$2
jobs=$3
verbose=$4
shift 4
make_dirs="$*"

ushdir="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
source ${ushdir}/detect_machine.sh

walltime=${BUILD_WALLTIME:-01:30:00}
jobfile=${build_dir}/build_compute.job
logfile=${build_dir}/build_compute.log

case ${MACHINE_ID} in
  ursa)
    queue=${BUILD_QUEUE:-batch}
    # Slurm on Ursa hands out memory in proportion to the cores requested (~1.9 GB per core)
    cat > ${jobfile} << EOF
#!/bin/bash
#SBATCH --job-name=rdasapp_build
#SBATCH --account=${account}
#SBATCH --qos=${queue}
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=${jobs}
#SBATCH --time=${walltime}
#SBATCH --output=${logfile}
#SBATCH --export=ALL
EOF
    submit="sbatch --wait"
    cancel="scancel <jobid>  (printed by sbatch below)"
    ;;
  wcoss2)
    queue=${BUILD_QUEUE:-dev}
    cat > ${jobfile} << EOF
#!/bin/bash
#PBS -N rdasapp_build
#PBS -A ${account}
#PBS -q ${queue}
#PBS -l select=1:ncpus=${jobs}:mem=$((jobs * 3))GB
#PBS -l walltime=${walltime}
#PBS -j oe
#PBS -o ${logfile}
#PBS -V
EOF
    submit="qsub -W block=true"
    cancel="qdel <jobid>  (see qstat -u \$USER)"
    ;;
  *)
    echo "Compute-node builds are not set up for ${MACHINE_ID}" >&2
    exit 1
    ;;
esac

# The job inherits the login-node environment through the export flag above, but the batch shell's
# startup files can load or swap modules (e.g. a default intel or rocoto), so reload the RDAS stack
cat >> ${jobfile} << EOF
set -e
source ${ushdir}/load_rdas.sh   # Lmod scripts are not set -u clean
set -ux
cd ${build_dir}
if [[ -z "${make_dirs}" ]]; then
  make -j ${jobs} VERBOSE=${verbose}
else
  for b in ${make_dirs}; do
    make -C \${b} -j ${jobs} VERBOSE=${verbose}
  done
fi
EOF

rm -f ${logfile}
echo "Submitting the make step to a ${MACHINE_ID} compute node (account ${account}, queue ${queue}, ${jobs} cores, walltime ${walltime})"
echo "  job script: ${jobfile}"
echo "  job log:    ${logfile}"
echo "  If you interrupt build.sh the job keeps running; cancel it with: ${cancel}"

# Stream the job log into this script's output so build.sh logs look the same as a login-node build
touch ${logfile}
tail -n +1 -F ${logfile} 2> /dev/null &
tail_pid=$!

rc=0
${submit} ${jobfile} || rc=$?

# Give the shared filesystem a moment to flush the end of the job log before stopping tail
sleep 5
kill ${tail_pid} 2> /dev/null || true

if [[ ${rc} -ne 0 ]]; then
  echo "Compute-node build failed (exit ${rc}); see ${logfile}" >&2
  exit ${rc}
fi
echo "Compute-node build finished"
