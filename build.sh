#!/bin/bash

# build.sh
# 1 - determine host, load modules on supported hosts; proceed w/o otherwise
# 2 - configure; build; install
# 4 - optional, run unit tests

# Deactivate virtual env or conda env to prevent build issues
if [[ -n "$VIRTUAL_ENV" || -n "$CONDA_PREFIX" ]]; then
  unset VIRTUAL_ENV
  unset CONDA_PREFIX
  unset CONDA_DEFAULT_ENV
  unset CONDA_SHLVL
  export PATH=$(echo "$PATH" | tr ':' '\n' | grep -vi 'conda' | grep -vi 'miniforge' | paste -sd ':' -)
  if [[ -n "$LD_LIBRARY_PATH" ]]; then
    export LD_LIBRARY_PATH=$(echo "$LD_LIBRARY_PATH" | tr ':' '\n' | grep -vi 'conda' | grep -vi 'miniforge' | paste -sd ':' -)
  fi
fi

module purge
set -eu
START=$(date +%s)
dir_root="$( cd "$( dirname "${BASH_SOURCE[0]}" )" >/dev/null 2>&1 && pwd )"

source $dir_root/ush/detect_machine.sh
$dir_root/ush/init.sh

# ==============================================================================
usage() {
  set +x
  echo
  echo "Usage example: $0 -j <num> -m MPAS -t NO | -h"
  echo
  echo "  -p  installation prefix <prefix>       DEFAULT: <none>"
  echo "  -c  additional CMake options           DEFAULT: <none>"
  echo "  -v  build with verbose output          DEFAULT: NO"
  echo "  -j  number of build jobs               DEFAULT: 4 on Orion, 6 on other machines"
  echo "  -b  build JCB                          DEFAULT: YES"
  echo "  -f  force a clean build                DEFAULT: NO"
  echo "  -s  only build a subset of the bundle  DEFAULT: NO"
  echo "  -m  select dycore                      DEFAULT: FV3andMPAS"
  echo "  -x  build super executables            DEFAULT: NO"
  echo "  -t  include RRFS,BUFR_QUERY test data  DEFAULT: YES"
  echo "  -d  compile in the debug mode          DEFAULT: NO"
  echo "  -w  compile with workaround codes      DEFAULT: YES"
  echo "  -r  compile rdas tools (ua2u)          DEFAULT: (fv3:YES; mpas:NO)"
  echo "  -i  build i-jedi (and mist)            DEFAULT: NO"
  echo "  -a  run make on a compute node, charged"
  echo "      to this account (Ursa, WCOSS2)     DEFAULT: <none> (login node)"
  echo "  -h  display this message and quit"
  echo
  exit 1
}

# ==============================================================================

# Defaults:
INSTALL_PREFIX=""
CMAKE_OPTS=""
BUILD_TARGET="${MACHINE_ID:-'localhost'}"
BUILD_VERBOSE="NO"
CLEAN_BUILD="NO"
BUILD_JCSDA="YES"
BUILD_SUPER_EXE="NO"
BUILD_RRFS_TEST="YES"
BUILD_RDAS_TOOLS="NO"
DYCORE="FV3andMPAS"
COMPILER="${COMPILER:-intel}"
DEBUG_OPT=""
BUFRQUERY_OPT=""
BUILD_JCB="YES"
BUILD_WORKAROUND="YES"
BUILD_IJEDI="NO"
BUILD_ACCOUNT=""

while getopts "p:c:m:j:t:b:r:w:i:a:hvfsxd" opt; do
  case $opt in
    p)
      INSTALL_PREFIX=$OPTARG
      ;;
    c)
      CMAKE_OPTS=$OPTARG
      ;;
    m)
      DYCORE=$OPTARG
      ;;
    j)
      BUILD_JOBS=$OPTARG
      ;;
    b)
      BUILD_JCB=$OPTARG
      ;;
    t)
      BUILD_RRFS_TEST=$OPTARG
      if [[ "$OPTARG" == "NO" ]]; then
        BUFRQUERY_OPT="-DSKIP_DOWNLOAD_TEST_DATA=ON"
      fi
      ;;
    r)
      BUILD_RDAS_TOOLS=$OPTARG
      ;;
    w)
      BUILD_WORKAROUND=$OPTARG
      ;;
    i)
      BUILD_IJEDI=$OPTARG
      ;;
    a)
      BUILD_ACCOUNT=$OPTARG
      ;;
    v)
      BUILD_VERBOSE=YES
      ;;
    d)
      DEBUG_OPT="-DCMAKE_BUILD_TYPE=Debug"
      ;;
    f)
      CLEAN_BUILD=YES
      ;;
    s)
      BUILD_JCSDA=NO
      ;;
    x)
      BUILD_SUPER_EXE=YES
      ;;
    h|\?|:)
      usage
      ;;
  esac
done

case ${BUILD_TARGET} in
  hera | orion | hercules | jet | gaeac? | wcoss2 | ursa | derecho | hostgeneric)
    echo "Building RDASApp on $BUILD_TARGET"
    echo "  Build initiated `date`"
    if [[ "${BUILD_TARGET}" != *gaea* ]] &&  [[ "${BUILD_TARGET}" != *derecho* ]]; then
      source $dir_root/ush/module-setup.sh
    fi
    module use $dir_root/modulefiles
    module load RDAS/$BUILD_TARGET.$COMPILER
    CMAKE_OPTS+=" ${DEBUG_OPT} ${BUFRQUERY_OPT} -DMPIEXEC_EXECUTABLE=$MPIEXEC_EXEC -DMPIEXEC_NUMPROC_FLAG=$MPIEXEC_NPROC -DBUILD_GSIBEC=ON -DMACHINE_ID=$MACHINE_ID"
    module list
    ;;
  *)
    echo "Building RDASApp on unknown target: $BUILD_TARGET"
    exit
    ;;
esac

# Compute-node builds are only set up for some machines; build on the login node elsewhere
if [[ -n $BUILD_ACCOUNT ]]; then
  case ${BUILD_TARGET} in
    ursa | wcoss2 )
      BUILD_JOBS=${BUILD_JOBS:-64}
      ;;
    * )
      echo "WARNING: compute-node builds (-a) are not set up for $BUILD_TARGET; building on the login node"
      BUILD_ACCOUNT=""
      ;;
  esac
fi

# Set default number of build jobs based on machine
if [[ $BUILD_TARGET == 'orion' ]]; then # lower due to memory limit on login nodes
  BUILD_JOBS=${BUILD_JOBS:-4}
elif [[ $BUILD_TARGET == gaeac* ]] || [[ $BUILD_TARGET == 'ursa' ]]; then # each node has 192 cores
  BUILD_JOBS=${BUILD_JOBS:-12}
else # hera, hercules, jet, etc
  BUILD_JOBS=${BUILD_JOBS:-6}
fi
#clt from GDASapp
# TODO: Remove LD_LIBRARY_PATH line as soon as permanent solution is available
 if [[ $BUILD_TARGET == 'wcoss2' ]]; then
     # Remove MPI 8.1.19 paths inherited from the workflow build so the
     # RDASApp module's MPI 8.1.29 libraries take precedence.
     export LD_LIBRARY_PATH=$(printf '%s\n' "$LD_LIBRARY_PATH" | tr ':' '\n' |
       grep -v '^/opt/cray/pe/mpich/8\.1\.19/' | paste -sd ':' -)
 fi

BUILD_DIR=${BUILD_DIR:-$dir_root/build}
if [[ $CLEAN_BUILD == 'YES' ]]; then
  [[ -d ${BUILD_DIR} ]] && rm -rf ${BUILD_DIR}
elif [[ -d ${BUILD_DIR} ]]; then
  # Fail early if the prompt below cannot be seen or answered (e.g. output redirected or batch job)
  if [[ ! -t 0 || ! -t 2 ]]; then
    printf "Build directory (%s) already exists and the script cannot prompt (no terminal).\n" "${BUILD_DIR}" >&2
    printf "Use -f to remove it, delete it manually, or re-run without redirecting output.\n" >&2
    exit 1
  fi
  printf "Build directory (${BUILD_DIR}) already exists\n"
  printf "Please choose what to do:\n\n"
  printf "[r]emove the existing directory\n"
  printf "[c]ontinue building in the existing directory\n"
  printf "[q]uit this build script\n"
  read -p "Choose an option (r/c/q):" choice
  case ${choice} in
    [Rr]* ) rm -rf ${BUILD_DIR} ;;
    [Cc]* ) ;;
        * ) exit 1 ;;
  esac
fi
mkdir -p ${BUILD_DIR} && cd ${BUILD_DIR}

# If INSTALL_PREFIX is not empty; install at INSTALL_PREFIX
[[ -n "${INSTALL_PREFIX:-}" ]] && CMAKE_OPTS+=" -DCMAKE_INSTALL_PREFIX=${INSTALL_PREFIX}"

# activate tests based on if this is cloned within the global-workflow
WORKFLOW_BUILD=${WORKFLOW_BUILD:-"OFF"}
CMAKE_OPTS+=" -DWORKFLOW_TESTS=${WORKFLOW_BUILD}"

# determine which dycore to use
if [[ $DYCORE == 'FV3' ]]; then
  CMAKE_OPTS+=" -DFV3_DYCORE=ON"
  builddirs="fv3-jedi iodaconv"
elif [[ $DYCORE == 'MPAS' ]]; then
  CMAKE_OPTS+=" -DFV3_DYCORE=OFF -DMPAS_DYCORE=ON"
  builddirs="mpas-jedi iodaconv"
elif [[ $DYCORE == 'FV3andMPAS' ]]; then
  CMAKE_OPTS+=" -DFV3_DYCORE=ON -DMPAS_DYCORE=ON"
  builddirs="fv3-jedi mpas-jedi iodaconv"
else
  echo "$DYCORE is not a valid dycore option. Valid options are FV3 or MPAS"
  exit 1
fi

# Install the jcb clients
if [[ $BUILD_JCB == 'YES' ]]; then
  # Use the pinned parm/jcb-algorithms submodule; jcb_client_init.py would otherwise clone develop
  ln -snf $dir_root/parm/jcb-algorithms $dir_root/sorc/jcb/src/jcb/configuration/algorithms
  cd $dir_root/sorc/jcb
  python jcb_client_init.py
  # Link the RDASApp/parm/jcb-rdas regular folder instead of submodule
  cd $dir_root/sorc/jcb/src/jcb/configuration/apps/
  ln -snf $dir_root/parm/jcb-rdas rdas
  cd ${BUILD_DIR}
fi

# Create super yamls and link in test data
if [[ $BUILD_RRFS_TEST == 'YES' ]]; then

  # Build the ctest yamls - gen_yaml
  cd $dir_root/rrfs-test/validated_yamls
  ./gen_yaml_ctest.sh

  # Build the ctest yamls - jcb
  PYTHONPATH="${PYTHONPATH}:$dir_root/sorc/jcb/src/:$dir_root/build/lib/python3.*:${dir_root}/sorc/wxflow/src"

  cd $dir_root/rrfs-test/testinput

  # Prepare private ObsSpace templates and configs in the main test input directory.
  if ! python "$dir_root/rrfs-test/ush/prepare_conv_obsspaces.py" \
    --rdas-root "$dir_root" --output-dir "$dir_root/rrfs-test/testinput"; then
    echo "Failed to prepare the conventional equivalence inputs" >&2
    exit 9
  fi

  ctest_yamls=(
    # Algorithm ctests
    rrfs_fv3jedi_2024052700_3dvar.yaml
    rrfs_fv3jedi_2024052700_3denvar.yaml
    rrfs_fv3jedi_2024052700_3denvar_mgbf.yaml
    rrfs_ijedi_2024052700_3dvar.yaml
    rrfs_ijedi_2024052700_getkf.yaml
    rrfs_fv3jedi_2024052700_getkf.yaml
    rrfs_fv3jedi_2024052700_hybrid3denvar.yaml
    rrfs_fv3jedi_2024052700_hybrid3denvar_mgbf.yaml
#    rrfs_mpasjedi_2024052700_bumploc.yaml
#    rrfs_mpasjedi_2024052700_3denvar.yaml
#    rrfs_mpasjedi_2024052700_getkf.yaml
    rrfs_mpasjedi_2024052700_3dvar.yaml

    # Observation ctests (fv3jedi & 3dvar only)
    rrfs_fv3jedi_2024052700_3dvar_conv_surface.yaml
    rrfs_fv3jedi_2024052700_3dvar_conv_upperair.yaml
    rrfs_fv3jedi_2024052700_3dvar_remote.yaml
    rrfs_fv3jedi_2024052700_3dvar_rw.yaml
    rrfs_fv3jedi_2024052700_3dvar_satrad.yaml

    # Observation ctests (fv3jedi & 3denvar only)
    rrfs_fv3jedi_2024052700_3denvar_refl.yaml

  )

  cp $dir_root/parm/jcb-rdas/test/ci/run_jcb_ctest.py .
  for ctest_yaml in "${ctest_yamls[@]}"; do
    jcb_config="jcb-$ctest_yaml"
    cp "$dir_root/parm/jcb-rdas/test/ci/$jcb_config" .
    python run_jcb_ctest.py 2024052700 $jcb_config $ctest_yaml
    err=$?
    if [[ $err != 0 ]]; then
      echo "Failed: python run_jcb_ctest.py 2024052700 "${jcb_config}" "${ctest_yaml}""
      exit 9
    fi
    ctest=${ctest_yaml%.yaml}
  done

  # Render the prepared pair without replacing their private template paths.
  for ctest_yaml in \
    rrfs_fv3jedi_2024052700_3dvar_conv_all_itemized.yaml \
    rrfs_fv3jedi_2024052700_3dvar_conv_all_combined.yaml; do
    jcb_config="jcb-$ctest_yaml"
    python run_jcb_ctest.py 2024052700 "$jcb_config" "$ctest_yaml"
    if [[ $? != 0 ]]; then
      echo "Failed to render $jcb_config" >&2
      exit 9
    fi
  done

  # NA 3 km full-analysis ctests (rrfs-test-na3km)
  cd $dir_root/rrfs-test-na3km/testinput
  cp $dir_root/parm/jcb-rdas/test/ci/run_jcb_ctest.py .
  for ctest_yaml in rrfs_fv3jedi_na3km_2024052701_analysis.yaml rrfs_fv3jedi_na3km_2024052701_getkf.yaml; do
    cp $dir_root/parm/jcb-rdas/test/ci/jcb-$ctest_yaml .
    python run_jcb_ctest.py 2024052701 jcb-$ctest_yaml $ctest_yaml
    if [[ $? != 0 ]]; then
      echo "Failed: python run_jcb_ctest.py 2024052701 jcb-${ctest_yaml} ${ctest_yaml}"
      exit 9
    fi
  done
  cd ${BUILD_DIR}

  # Link in test data for experiments: MPAS-JEDI
  if [[ $DYCORE == 'MPAS' || $DYCORE == 'FV3andMPAS' ]]; then
    # Link in case data
    echo "Linking in test data for MPAS-JEDI case"
    $dir_root/rrfs-test/scripts/link_mpasjedi_expr.sh
  fi

  # Link in test data for experiments: FV3-JEDI
  if [[ $DYCORE == 'FV3' || $DYCORE == 'FV3andMPAS' ]]; then
    # Link in case data
    echo "Linking in test data for FV3-JEDI case"
    $dir_root/rrfs-test/scripts/link_fv3jedi_expr.sh
  fi
fi

# Copy workaround codes (remove these as soon as PRs are merged)
if [[ $BUILD_WORKAROUND == 'YES' ]]; then

  # Apply workaround patches (git commit-base workaround method)
  # Need to convert all the copy-based workaround methods to commit-based method
  #$dir_root/ush/apply_patches.sh

  # Workaround for updating surface and delp states after outerloops (fv3-jedi PR1511)
  cp ../sorc/_workaround_/fv3-jedi/fv3jedi_state_mod.F90    ../sorc/fv3-jedi/src/fv3jedi/State/.
  cp ../sorc/_workaround_/fv3-jedi/FieldsMetadataDefault.h  ../sorc/fv3-jedi/src/fv3jedi/FieldMetadata/.

  # Workaround for adding new variables when writing into existing restart files (no PR yet)
  cp ../sorc/_workaround_/fv3-jedi/fv3jedi_io_fms2_mod.f90  ../sorc/fv3-jedi/src/fv3jedi/IO/FV3Restart/.

  # Workaround for ObsErrorFactorPressureCheck.cc and At2M (no PR yet)
  cp ../sorc/_workaround_/ufo/ObsErrorFactorPressureCheck.cc ../sorc/ufo/src/ufo/filters/obsfunctions/.

  # Scale conventional humidity gross-check bounds by saturation specific humidity.
  cp ../sorc/_workaround_/ufo/ObsErrorBoundConventional.{cc,h} ../sorc/ufo/src/ufo/filters/obsfunctions/.

  # GPS IPW static predictor. Register once, including on incremental builds.
  predictors=../sorc/ufo/src/ufo/predictors
  cp ../sorc/_workaround_/ufo/GpsIpwCorrection.cc "$predictors/"
  if ! grep -Fqx '  GpsIpwCorrection.cc' "$predictors/CMakeLists.txt"; then
    sed -i '/^  PredictorBase\.cc$/a\  GpsIpwCorrection.cc' "$predictors/CMakeLists.txt"
    grep -Fqx '  GpsIpwCorrection.cc' "$predictors/CMakeLists.txt" || {
      echo "Cannot register GpsIpwCorrection.cc in UFO" >&2
      exit 1
    }
  fi

  # Publish the scaled 10 m wind under the surface-wind name required by CRTM (no PR yet).
  cp ../sorc/_workaround_/vader/WindSpeedAt10m_B.cc ../sorc/vader/src/vader/betaNames_CRTMRecipes/.

  # Read the ensemble on its native geometry and convert it online to the inner-loop geometry (oops PR3346)
  cp ../sorc/_workaround_/oops/EnsembleCovariance.h ../sorc/oops/src/oops/base/.

  # GetValues: skip MPI communication and interpolator setup for rank pairs sharing no obs
  # (oops 504a70c8 + 3b65bfd8 only; remove once oops 230d34ae / PR3406 is in the submodule)
  cp ../sorc/_workaround_/oops/GetValues.h ../sorc/oops/src/oops/base/.

fi

# Build RDAS-specific tools (e.g. rdas_ua2u.x)
# Default: build only if FV3 or FV3andMPAS, or if explicitly requested with -r YES
if [[ "$BUILD_RDAS_TOOLS" == "YES" ]]; then
  echo "User override: forcing BUILD_RDAS_TOOLS=ON"
elif [[ $DYCORE == 'FV3' || $DYCORE == 'FV3andMPAS' ]]; then
  BUILD_RDAS_TOOLS="YES"
else
  BUILD_RDAS_TOOLS="NO"
fi

if [[ "$BUILD_RDAS_TOOLS" == "YES" ]]; then
  CMAKE_OPTS+=" -DBUILD_RDAS_TOOLS=ON"
else
  CMAKE_OPTS+=" -DBUILD_RDAS_TOOLS=OFF"
fi

CRTM_DATA=$dir_root/bundle/test-data-release/crtm/2.4.0
# i-jedi (and mist) are off by default; rrfs-workflow does not need them yet
if [[ "$BUILD_IJEDI" == "YES" ]]; then
  # Clone mist on demand if it has not been checked out yet.
  # mist is private (needs GitHub login), so .gitmodules sets update=none to keep recursive clones anonymous.
  if [[ ! -e $dir_root/sorc/mist/.git ]]; then
    echo "Cloning private mist submodule (requires GitHub access to JCSDA-internal) ..."
    git -C $dir_root submodule update --init --checkout sorc/mist
  fi
  CMAKE_OPTS+=" -DBUILD_IJEDI=ON"
else
  CMAKE_OPTS+=" -DBUILD_IJEDI=OFF"
fi

CMAKE_OPTS+=" -DMPIEXEC_MAX_NUMPROCS:STRING=120 -DBUILD_SUPER_EXE=$BUILD_SUPER_EXE -DBUILD_RRFS_TEST=$BUILD_RRFS_TEST -DUFO_CRTM_TESTFILES_PATH=$CRTM_DATA"
if [[ " ${CMAKE_OPTS:-} " == *" -DCRTM_VERSION=3 "* ]]; then
  export LOCAL_PATH_JEDI_TESTFILES="$dir_root/fix/crtm/fix_REL-3.1.6.0"
  echo "Using CRTMv3 3.1.6.0 coefficients from ${LOCAL_PATH_JEDI_TESTFILES}/fix"
fi

# Configure
echo "Configuring ..."
set -x
cmake \
  ${CMAKE_OPTS:-} \
  $dir_root/bundle
set +x

# Build
echo "Building ..."
set -x
if [[ -n $BUILD_ACCOUNT ]]; then
  if [[ $BUILD_JCSDA == 'YES' ]]; then
    $dir_root/ush/build_on_compute.sh ${BUILD_DIR} ${BUILD_ACCOUNT} ${BUILD_JOBS} ${BUILD_VERBOSE}
  else
    $dir_root/ush/build_on_compute.sh ${BUILD_DIR} ${BUILD_ACCOUNT} ${BUILD_JOBS} ${BUILD_VERBOSE} $builddirs
  fi
elif [[ $BUILD_JCSDA == 'YES' ]]; then
  make -j $BUILD_JOBS VERBOSE=$BUILD_VERBOSE
else
  for b in $builddirs; do
    cd $b
    make -j $BUILD_JOBS VERBOSE=$BUILD_VERBOSE
    cd ../
  done
fi
set +x

# Install
if [[ -n ${INSTALL_PREFIX:-} ]]; then
  echo "Installing ..."
  set -x
  make install
  set +x
fi

echo build finished: `date`
END=$(date +%s)
DIFF=$((END - START))
echo "Time taken to run the code: $DIFF seconds"
exit 0
