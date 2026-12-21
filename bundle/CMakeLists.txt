# ------------------------------------------------------------------------- #
# JEDI RDAS Bundle             #
# ------------------------------------------------------------------------- #

# Check for minimim cmake requirement
cmake_minimum_required( VERSION 3.20 FATAL_ERROR )

find_package(ecbuild 3.5 REQUIRED HINTS ${CMAKE_CURRENT_SOURCE_DIR} ${CMAKE_CURRENT_SOURCE_DIR}/../ecbuild)

# Default build type. This must be set before project(): ecbuild overrides project() and
# otherwise sets CMAKE_BUILD_TYPE to its own default, RelWithDebInfo (-O2).
set( ECBUILD_DEFAULT_BUILD_TYPE Release )

project(RDAS-bundle VERSION 1.0.0 LANGUAGES C CXX Fortran )

include(GNUInstallDirs)
enable_testing()

# Build type.
if(NOT CMAKE_BUILD_TYPE MATCHES "^(Debug|Release|RelWithDebInfo|MinSizeRel)$")
  message(STATUS "Setting build type to 'Release' as none was specified.")
  set(CMAKE_BUILD_TYPE
      "Release"
      CACHE STRING "Choose the type of build." FORCE)
  set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS "Debug" "Release"
                                               "MinSizeRel" "RelWithDebInfo")
endif()

# Find dependencies.
find_package(Python3 REQUIRED COMPONENTS Interpreter)

# Include ecbuild_bundle macro
include( ecbuild_bundle )

# Enable MPI
set( ENABLE_MPI ON CACHE BOOL "Compile with MPI" )

# Handle user options.
option(BUILD_RDASBUNDLE "Build RDAS Bundle" ON)

# Build and install only the executables RDAS uses (see BUILD_ALL_EXECUTABLES)
include(../sorc/rdas_executables.cmake)

# Initialize bundle
# -----------------
ecbuild_bundle_initialize()

# Build bundle source code.
if(BUILD_RDASBUNDLE)

  if(BUILD_RDAS_TOOLS)
    ecbuild_bundle( PROJECT rdas_tools.fd SOURCE "../sorc/rdas_tools.fd" )
  endif()

# jedi-cmake
  ecbuild_bundle( PROJECT jedicmake SOURCE "../sorc/jedicmake" )
  include( jedicmake/cmake/Functions/git_functions.cmake )

# ECMWF libraries
  option("BUNDLE_SKIP_ECKIT" "Don't build eckit" "ON" ) # Skip eckit build unless user passes -DBUNDLE_SKIP_ECKIT=OFF
  option("BUNDLE_SKIP_FCKIT" "Don't build fckit" "ON") # Skip fckit build unless user passes -DBUNDLE_SKIP_FCKIT=OFF
  option("BUNDLE_SKIP_ATLAS" "Don't build atlas" "OFF") # Build atlas unless user passes -DBUNDLE_SKIP_ATLAS=ON
  option(ATLAS_ENABLE_TESTS "Build atlas unit tests" OFF)

# turn off optional OOPS toy models
  option( ENABLE_LORENZ95_MODEL "Build LORENZ95 toy model" OFF )
  option( ENABLE_QG_MODEL "Build QG toy model" OFF )

  ecbuild_bundle( PROJECT eckit GIT "https://github.com/ecmwf/eckit.git" TAG 1.16.0 )
  ecbuild_bundle( PROJECT fckit GIT "https://github.com/ecmwf/fckit.git" TAG 0.9.2 )
  ecbuild_bundle( PROJECT atlas GIT "https://github.com/ecmwf/atlas.git" TAG 0.44.1 )

# External (required) observation operators
  # TODO remove the CRTM from here and use it as a library
  #option("BUNDLE_SKIP_CRTM" "Don't build CRTM" "OFF") # Don't build crtm unless user passes -DBUNDLE_SKIP_CRTM=OFF
  #ecbuild_bundle( PROJECT crtm GIT "https://github.com/JCSDA/crtm.git"   TAG v2.4.1-jedi.1 )
  # CRTM_VERSION=2 builds sorc/crtm (CRTM v2.4.1); CRTM_VERSION=3 builds sorc/crtmv3 (CRTM v3.x).
  # Both provide the "crtm" package; UFO detects the version and sets -DCRTM_VERSION accordingly.
  set(CRTM_VERSION "2" CACHE STRING "CRTM major version to build")
  if(CRTM_VERSION STREQUAL "2")
    ecbuild_bundle( PROJECT crtm SOURCE "../sorc/crtm" )
  elseif(CRTM_VERSION STREQUAL "3")
    ecbuild_bundle( PROJECT crtm SOURCE "../sorc/crtmv3" )
  else()
    message(FATAL_ERROR "Invalid CRTM_VERSION=${CRTM_VERSION}; valid values are 2 or 3")
  endif()

# Build GSI-B
  option(BUILD_GSIBEC "Build GSI-B" OFF)
  if(BUILD_GSIBEC)
    ecbuild_bundle( PROJECT gsibec SOURCE "../sorc/gsibec" )
  endif()

# EMC BUFR-query library
  ecbuild_bundle( PROJECT bufr-query SOURCE "../sorc/bufr-query" )

# Core JEDI repositories
  ecbuild_bundle( PROJECT oops SOURCE "../sorc/oops" )
  ecbuild_bundle( PROJECT vader SOURCE "../sorc/vader" )
  ecbuild_bundle( PROJECT saber SOURCE "../sorc/saber" )
  option(ENABLE_IODA_DATA "Obtain ioda test data from ioda-data repository (vs tarball)" ON)
  ecbuild_bundle( PROJECT ioda SOURCE "../sorc/ioda" )
  option(ENABLE_UFO_DATA "Obtain ufo test data from ufo-data repository (vs tarball)" ON)
  ecbuild_bundle( PROJECT ufo SOURCE "../sorc/ufo" )

# I-JEDI (interface to JEDI) and mist, which only i-jedi depends on.
# Off by default so rrfs-workflow builds skip them until we switch over.
  option(BUILD_IJEDI "Build I-JEDI" OFF)
  if(BUILD_IJEDI)
    ecbuild_bundle( PROJECT mist  SOURCE "../sorc/mist" )
    ecbuild_bundle( PROJECT ijedi SOURCE "../sorc/i-jedi" )
  endif()

  if(FV3_DYCORE)
    # FMS and FV3 dynamical core
    include(../sorc/fv3-interface.cmake)
    ecbuild_bundle( PROJECT fv3 SOURCE "../sorc/fv3" )

    # fv3-jedi and associated repositories
    ecbuild_bundle( PROJECT femps SOURCE "../sorc/femps" )
    ecbuild_bundle( PROJECT fv3-jedi-lm SOURCE "../sorc/fv3-jedi-lm" )
    option(ENABLE_FV3_JEDI_DATA "Obtain fv3-jedi test data from fv3-jedi-data repository (vs tarball)" ON)
    ecbuild_bundle( PROJECT fv3-jedi SOURCE "../sorc/fv3-jedi" )
  endif()

  if(MPAS_DYCORE)
    set(MPAS_DOUBLE_PRECISION "ON" CACHE STRING "MPAS-Model: Use double precision 64-bit Floating point.")
    if(REDUCED_SCALARS)
      set(MPAS_JEDI_IO "ON" CACHE STRING "MPAS-Model: Use reduced scalars var_array")
    endif()
    set(MPAS_CORES init_atmosphere atmosphere CACHE STRING "MPAS-Model: cores to build.")
    ecbuild_bundle( PROJECT MPAS SOURCE "../sorc/mpas" )
    option(ENABLE_MPAS_JEDI_DATA "Obtain mpas-jedi test data from mpas-jedi-data repository (vs tarball)" ON)
    ecbuild_bundle( PROJECT mpas-jedi SOURCE "../sorc/mpas-jedi" )
  endif()

# Build IODA converters
  option(BUILD_IODA_CONVERTERS "Build IODA Converters" ON)
  if(BUILD_IODA_CONVERTERS)
    ecbuild_bundle( PROJECT iodaconv SOURCE "../sorc/iodaconv" )
  endif()

# rdas tests and super executables
  if(BUILD_RRFS_TEST)
    ecbuild_bundle( PROJECT rrfs-test SOURCE "../rrfs-test" )
    ecbuild_bundle( PROJECT rrfs-test-na3km SOURCE "../rrfs-test-na3km" )
  endif()
  if(BUILD_SUPER_EXE)
    ecbuild_bundle( PROJECT rdas SOURCE "../mains" )
  endif()

endif(BUILD_RDASBUNDLE)

rdas_trim_executables()

# Finalize bundle
# ---------------
ecbuild_bundle_finalize()
