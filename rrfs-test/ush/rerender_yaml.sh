#!/bin/bash
# Rerender a ctest yaml from a JCB config, for experiments in a ctest run directory.
# Usage: ./rerender_yaml.sh [jcb-<case>.yaml]   (default: the jcb-*.yaml in the current directory)
# Writes <case>.yaml to the current directory and keeps the previous one as <case>.yaml.bak.
# Reconfiguring the build overwrites the jcb config and yaml in the ctest run directories.

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  sed -n '2,5p' "${BASH_SOURCE[0]}"
  exit 0
fi

# This script is linked into each run directory, so resolve the link to find RDASApp
ushdir="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
RDASApp="$(cd "${ushdir}/../.." && pwd)"

# Use the given jcb config, else jcb-<case>.yaml for this rundir-<case>, else the only jcb-*.yaml here
rundir_case="$(basename "${PWD}")"
rundir_case="${rundir_case#rundir-}"
if [[ -n "${1:-}" ]]; then
  jcb_config="$1"
elif [[ -f "jcb-${rundir_case}.yaml" ]]; then
  jcb_config="jcb-${rundir_case}.yaml"
else
  shopt -s nullglob
  jcb_configs=( jcb-*.yaml )
  shopt -u nullglob
  if [[ ${#jcb_configs[@]} -ne 1 ]]; then
    echo "Found ${#jcb_configs[@]} jcb-*.yaml files in ${PWD}; pass the jcb config to use" >&2
    exit 1
  fi
  jcb_config="${jcb_configs[0]}"
fi
if [[ ! -f "${jcb_config}" ]]; then
  echo "${jcb_config} not found" >&2
  exit 1
fi

# The yaml is named after the jcb config and the cycle comes from the case name
case_name="$(basename "${jcb_config}" .yaml)"
if [[ "${case_name}" != jcb-* ]]; then
  echo "The jcb config name must start with jcb- (e.g. jcb-<case>.yaml)" >&2
  exit 1
fi
case_name="${case_name#jcb-}"
ctest_yaml="${case_name}.yaml"
cycle="$(sed -nE 's/.*_([0-9]{10})(_.*)?$/\1/p' <<< "${case_name}")"
if [[ -z "${cycle}" ]]; then
  cycle="$(sed -nE 's/.*_([0-9]{10})(_.*)?$/\1/p' <<< "${rundir_case}")"
fi
if [[ -z "${cycle}" ]]; then
  echo "Could not find a YYYYMMDDHH cycle in '${case_name}' or '${rundir_case}'" >&2
  exit 1
fi

# The mesonet use lists named in the jcb config are read from the current directory
for key in mesonet_gsd_sfcobs_uselist mesonet_gsd_sfcobs_provider; do
  uselist="$(sed -nE "s/^${key}:[[:space:]]*([^[:space:]#]+).*/\1/p" "${jcb_config}")"
  if [[ -n "${uselist}" && ! -e "${uselist}" ]]; then
    echo "${uselist} (${key} in ${jcb_config}) not found in ${PWD}" >&2
    echo "Link it from ${RDASApp}/rrfs-test/testinput/${uselist}" >&2
    exit 1
  fi
done

export PYTHONPATH="${PYTHONPATH:+${PYTHONPATH}:}${RDASApp}/sorc/jcb/src:${RDASApp}/sorc/wxflow/src"

# Load the RDAS modules only if the current python cannot render
if ! python3 -c "import yaml, jinja2, jcb, wxflow" > /dev/null 2>&1; then
  echo "Loading RDAS modules for python ..."
  source "${RDASApp}/ush/detect_machine.sh"
  source "${RDASApp}/ush/module-setup.sh"
  set +eu
  source "${RDASApp}/ush/load_rdas.sh" > /dev/null 2>&1
  export PYTHONPATH="${PYTHONPATH:+${PYTHONPATH}:}${RDASApp}/sorc/jcb/src:${RDASApp}/sorc/wxflow/src"
fi

if [[ -f "${ctest_yaml}" ]]; then
  cp -p "${ctest_yaml}" "${ctest_yaml}.bak"
fi

if ! python3 "${RDASApp}/parm/jcb-rdas/test/ci/run_jcb_ctest.py" "${cycle}" "${jcb_config}" "${ctest_yaml}"; then
  echo "Failed to render ${jcb_config}" >&2
  if [[ -f "${ctest_yaml}.bak" ]]; then
    echo "The previous yaml is in ${ctest_yaml}.bak" >&2
  fi
  exit 1
fi
