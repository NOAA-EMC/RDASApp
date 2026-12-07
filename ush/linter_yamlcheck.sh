#!/usr/bin/env bash
run_dir="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
# shellcheck disable=SC1091
source "${run_dir}/detect_machine.sh"

case ${MACHINE_ID} in
  wcoss2)
    EXEC_DIR=/to/be/added
    ;;
  hera)
    # Note: pyDAmonitor env installed on Ursa but linter checks still work on Hera
    EXEC_DIR=/scratch3/BMC/wrfruc/gge/Miniforge3/envs/pyDAmonitor/bin
    ;;
  ursa)
    EXEC_DIR=/scratch3/BMC/wrfruc/gge/Miniforge3/envs/pyDAmonitor/bin
    ;;
  orion)
    EXEC_DIR=/work3/noaa/zrtrr/gge/orion/Miniforge3/envs/pyDAmonitor/bin
    ;;
  hercules)
    EXEC_DIR=/work3/noaa/zrtrr/gge/hercules/Miniforge3/envs/pyDAmonitor/bin
    ;;
  gaeac?)
    if [[ -d /gpfs/f5 ]]; then
      EXEC_DIR=/to/be/added
    elif [[ -d /gpfs/f6 ]]; then
      EXEC_DIR=/gpfs/f6/bil-fire10-oar/world-shared/gge/Miniforge3/envs/pyDAmonitor/bin
    elif [[ -d /gpfs/f7 ]]; then
      EXEC_DIR=/gpfs/f7/wrfruc/world-shared/gge/Miniforge3/envs/pyDAmonitor/bin
    else
      echo "unsupported gaea cluster: ${MACHINE_ID}"
      exit 1
    fi
    ;;
  *)
    EXEC_DIR=/unknown/location
    echo "platform not supported: ${MACHINE_ID}"
    exit 1
    ;;
esac
"${EXEC_DIR}/yamllint" "$@"
