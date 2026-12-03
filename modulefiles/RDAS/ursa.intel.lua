help([[
Load environment for running the RDAS application with Intel compilers and MPI.
]])

local pkgName    = myModuleName()
local pkgVersion = myModuleVersion()
local pkgNameVer = myModuleFullName()

prepend_path("MODULEPATH", '/contrib/spack-stack/spack-stack-2.2.0/envs/ue-oneapi-2025.3.1/modules/Core')

load("stack-intel-oneapi-compilers/2025.3.1")
load("stack-intel-oneapi-mpi/2021.17")
-- intel-oneapi-mpi/2021.17.1 prepends the /apps/spack-2024-12 MPI hierarchy to MODULEPATH,
-- shadowing spack-stack's netcdf-c, netcdf-fortran and hdf5, so re-prepend spack-stack.
prepend_path("MODULEPATH", '/contrib/spack-stack/spack-stack-2.2.0/envs/ue-oneapi-2025.3.1/modules/intel-oneapi-mpi/2021.17/intel-oneapi-compilers/2025.3.1')
load("python/3.13.13")
load("jedi-mpas-env/1.0.0")
load("jedi-fv3-env/1.0.0")
-- spack-stack 2.x jedi-base-env no longer provides bufr and the python packages
load("bufr/12.3.0")
load("py-jinja2/3.1.6")
load("py-eccodes/1.5.0")
load("py-f90nml/1.4.3")
load("py-h5py/3.16.0")
load("py-netcdf4/1.7.2")
load("py-pandas/2.3.3")
load("py-pycodestyle/2.14.0")
load("py-pyhdf/0.11.4")
load("py-python-dateutil/2.9.0.post0")
load("py-pyyaml/6.0.3")
load("py-scipy/1.17.1")
load("py-xarray/2026.4.0")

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
