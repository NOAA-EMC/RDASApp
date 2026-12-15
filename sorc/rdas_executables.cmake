# Build and install only the executables RDAS uses (RRFS ctests and rrfs-workflow).
# Everything else is left out of "make" and "make install" and its leftovers are moved
# from bin/ to bin_extra/; any target can still be built by name ("make <target>").
# Set -DBUILD_ALL_EXECUTABLES=ON to build and install everything.

option(BUILD_ALL_EXECUTABLES "Build every JEDI executable, not only the ones RDAS uses" OFF)

set(RDAS_EXECUTABLES
    fv3jedi_var.x
    fv3jedi_letkf.x
    mpasjedi_variational.x
    mpasjedi_enkf.x
    mpasjedi_error_covariance_toolbox.x
    bufr2ioda.x
    bufr2netcdf.x
    rdas_ua2u.x
    rdas_nexrad_superob.x
    rdas_fv3jedi.x
    rdas_mpasjedi.x
    ijedi.x)

set(RDAS_EXTRA_BIN_DIR ${CMAKE_BINARY_DIR}/bin_extra)

# Drop executables and bin/ scripts not in RDAS_EXECUTABLES from install(TARGETS|PROGRAMS);
# must be included before the ecbuild_bundle calls so every project picks it up.
if(NOT BUILD_ALL_EXECUTABLES)
  function(install mode)
    if(NOT mode STREQUAL "TARGETS" AND NOT mode STREQUAL "PROGRAMS")
      _install(${ARGV})
      return()
    endif()
    set(_items "")
    set(_rest ${ARGN})
    while(_rest)
      list(GET _rest 0 _item)
      if(mode STREQUAL "TARGETS" AND NOT TARGET ${_item})
        break()
      endif()
      if(mode STREQUAL "PROGRAMS" AND _item MATCHES "^(DESTINATION|TYPE|PERMISSIONS|CONFIGURATIONS|COMPONENT|RENAME|OPTIONAL|EXCLUDE_FROM_ALL)$")
        break()
      endif()
      list(POP_FRONT _rest)
      list(APPEND _items ${_item})
    endwhile()
    set(_keep "")
    foreach(_item ${_items})
      get_filename_component(_name ${_item} NAME)
      if(mode STREQUAL "TARGETS")
        get_target_property(_type ${_item} TYPE)
        if(NOT _type STREQUAL "EXECUTABLE" OR _name IN_LIST RDAS_EXECUTABLES)
          list(APPEND _keep ${_item})
        endif()
      elseif(_name IN_LIST RDAS_EXECUTABLES OR NOT "${_rest}" MATCHES "DESTINATION;([^;]*/)?bin(;|$)")
        list(APPEND _keep ${_item})
      endif()
    endforeach()
    if(_keep)
      _install(${mode} ${_keep} ${_rest})
    endif()
  endfunction()
endif()

# Leave unused executables and the ecbuild test stubs that pull them in ("<test>.x"
# custom targets) out of "make"; executables built anyway (e.g. MPAS registry tools)
# go to bin_extra/.
function(rdas_exclude_targets dir)
  get_property(_targets DIRECTORY ${dir} PROPERTY BUILDSYSTEM_TARGETS)
  foreach(_t ${_targets})
    get_target_property(_type ${_t} TYPE)
    if(_t IN_LIST RDAS_EXECUTABLES)
      continue()
    endif()
    if(_type STREQUAL "EXECUTABLE")
      set_target_properties(${_t} PROPERTIES EXCLUDE_FROM_ALL TRUE RUNTIME_OUTPUT_DIRECTORY ${RDAS_EXTRA_BIN_DIR})
    elseif(_type STREQUAL "UTILITY" AND _t MATCHES "\\.x$")
      set_target_properties(${_t} PROPERTIES EXCLUDE_FROM_ALL TRUE)
    endif()
  endforeach()
  get_property(_subdirs DIRECTORY ${dir} PROPERTY SUBDIRECTORIES)
  foreach(_d ${_subdirs})
    rdas_exclude_targets(${_d})
  endforeach()
endfunction()

# Call after the last ecbuild_bundle: trims the targets and moves the scripts the
# projects configured into bin/ to bin_extra/.
function(rdas_trim_executables)
  if(BUILD_ALL_EXECUTABLES)
    return()
  endif()
  rdas_exclude_targets(${CMAKE_SOURCE_DIR})
  file(MAKE_DIRECTORY ${RDAS_EXTRA_BIN_DIR})
  file(GLOB _files LIST_DIRECTORIES true ${CMAKE_BINARY_DIR}/bin/*)
  foreach(_f ${_files})
    get_filename_component(_name ${_f} NAME)
    if(NOT _name IN_LIST RDAS_EXECUTABLES)
      file(REMOVE_RECURSE ${RDAS_EXTRA_BIN_DIR}/${_name})
      file(RENAME ${_f} ${RDAS_EXTRA_BIN_DIR}/${_name})
    endif()
  endforeach()
endfunction()
