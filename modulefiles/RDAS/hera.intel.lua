help([[
Load environment for running the RDAS application with Intel compilers and MPI.
]])

local pkgName    = myModuleName()
local pkgVersion = myModuleVersion()
local pkgNameVer = myModuleFullName()

prepend_path("MODULEPATH", '/scratch3/BMC/zrtrr/gge/spack-stack/2.1.1/envs/ue-oneapi-2024.2.1/modules/Core')

load("stack-intel-oneapi-compilers/2024.2.1")
load("stack-intel-oneapi-mpi/2021.13")
load("jedi-mpas-env/1.0.0")
load("jedi-fv3-env/1.0.0")
load("py-jinja2/3.1.4")

-- icc/icpc/ifort wrappers are not used with oneAPI; use the LLVM-based icx/icpx/ifx ones
setenv("CC","mpiicx")
setenv("FC","mpiifx")
setenv("CXX","mpiicpx")

local mpiexec = '/apps/slurm/default/bin/srun'
local mpinproc = '-n'
setenv('MPIEXEC_EXEC', mpiexec)
setenv('MPIEXEC_NPROC', mpinproc)

whatis("Name: ".. pkgName)
whatis("Version: ".. pkgVersion)
whatis("Category: RDASApp")
whatis("Description: Load all libraries needed for RDASApp")
