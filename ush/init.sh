#!/bin/sh
#
ushdir="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
source ${ushdir}/detect_machine.sh
basedir="$(dirname "$ushdir")"

case ${MACHINE_ID} in
  wcoss2)
    RDAS_DATA=/lfs/h2/emc/lam/noscrub/RDAS_DATA
    ;;
  hera)
    RDAS_DATA=/scratch4/BMC/rtrr/RDAS_DATA
    ;;
  ursa)
    RDAS_DATA=/scratch4/BMC/rtrr/RDAS_DATA
    ;;
  orion|hercules)
    RDAS_DATA=/work3/noaa/zrtrr/RDAS_DATA
    ;;
  derecho)
    RDAS_DATA=/glade/work/geguo/RDAS_DATA
    ;;
  gaeac?)
    if [[ -d /gpfs/f5 ]]; then
      RDAS_DATA=/gpfs/f5/gsl-glo/world-shared/role.rrfsfix/RDAS_DATA
    elif [[ -d /gpfs/f6 ]]; then
      RDAS_DATA=/gpfs/f6/bil-fire10-oar/world-shared/role.rrfsfix/RDAS_DATA
    elif [[ -d /gpfs/f7 ]]; then
      RDAS_DATA=/gpfs/f7/wrfruc/world-shared/role.rrfsfix/RDAS_DATA
    else
      echo "unsupported gaea cluster: ${MACHINE_ID}"
    fi
    ;;
  hostgeneric)
    exit 0
    ;;
  *)
    echo "platform not supported: ${MACHINE_ID}"
    ;;
esac

agentfile=${basedir}/fix/.agent
filetype=$(file ${agentfile})
if [[ ! "${filetype}" == *"symbolic link"* ]]; then
  rm -rf ${agentfile}
fi
mkdir -p ${basedir}/fix
ln -snf ${RDAS_DATA}/fix ${agentfile}
# Data for the optional RRFS NA 3 km ctest (rrfs-test-na3km)
case ${MACHINE_ID} in
  ursa)
    NA3KM_DATA=/scratch4/BMC/zrtrr/Samuel.Degelia/rrfs-test-na3km_data
    ;;
  wcoss2)
    NA3KM_DATA=/lfs/h3/emc/lam/noscrub/samuel.degelia/rrfs-test-na3km_data
    ;;
  gaeac7)
    NA3KM_DATA=/gpfs/f7/wrfruc/world-shared/sdegelia/rrfs-test-na3km_data
    ;;
esac
if [[ -n "${NA3KM_DATA:-}" ]]; then
  ln -snf ${NA3KM_DATA} ${basedir}/fix/.agent_na3km
fi
touch ${basedir}/fix/INIT_DONE
