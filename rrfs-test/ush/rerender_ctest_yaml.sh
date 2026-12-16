#!/bin/bash
# Rerender a ctest yaml from the jcb-<case>.yaml next to it, for experiments in a ctest run directory.
# Usage: edit jcb-<case>.yaml in rundir-<case>, then run ./rerender_yaml.sh from that directory.
# The previous <case>.yaml is kept as <case>.yaml.bak. Reconfiguring the build overwrites both files.

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  sed -n '2,4p' "$(readlink -f "${BASH_SOURCE[0]}")"
  exit 0
fi

# This script is linked into each run directory, so resolve the link to find RDASApp
ushdir="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
RDASApp="$(cd "${ushdir}/../.." && pwd)"

# The case comes from the run directory name and the cycle from the case name
case_name="$(basename "${PWD}")"
case_name="${case_name#rundir-}"
cycle="$(sed -nE 's/.*_([0-9]{10})(_.*)?$/\1/p' <<< "${case_name}")"
jcb_config="jcb-${case_name}.yaml"
ctest_yaml="${case_name}.yaml"

if [[ -z "${cycle}" ]]; then
  echo "Could not find a YYYYMMDDHH cycle in '${case_name}'; run this from a rundir-<case> directory" >&2
  exit 1
fi
if [[ ! -f "${jcb_config}" ]]; then
  echo "${jcb_config} not found in ${PWD}; this ctest may not be rendered with JCB" >&2
  exit 1
fi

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
  echo "Failed to render ${jcb_config}; the previous yaml is in ${ctest_yaml}.bak" >&2
  exit 1
fi
