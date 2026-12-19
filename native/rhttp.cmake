# rhttp 0.16.0's Cargokit filters numeric toolchains out of "rustup toolchain
# list", then tries to reinstall the pinned version on every build. Override
# only the generated runner's build_tool package, leaving the Pub cache intact.
function(venerax_configure_rhttp)
  if(NOT TARGET rhttp_cargokit)
    return()
  endif()
  get_target_property(source rhttp_cargokit SOURCE_DIR)
  get_target_property(binary rhttp_cargokit BINARY_DIR)
  set(tool "${source}/../cargokit/build_tool")
  set(runner "${binary}/cargokit_build/tool")
  set(copy "${runner}/venerax_build_tool")
  set(overrides "${runner}/pubspec_overrides.yaml")
  set(override_content "dependency_overrides:\n  build_tool:\n    path: venerax_build_tool\n")
  set(rustup "lib/src/rustup.dart")

  if(EXISTS "${overrides}")
    file(READ "${overrides}" current)
    if(NOT current STREQUAL override_content)
      message(STATUS "Keeping existing rhttp runner overrides")
      return()
    endif()
  endif()

  set(patched "")
  if(EXISTS "${tool}/${rustup}")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${tool}/${rustup}")
    file(READ "${tool}/${rustup}" original)
    string(REPLACE "^(stable|beta|nightly)"
      "^(stable|beta|nightly|[0-9]+[.][0-9]+([.][0-9]+)?(-|$))" patched "${original}")
  endif()
  if(NOT patched OR patched STREQUAL original)
    if(NOT EXISTS "${overrides}")
      return()
    endif()
    file(REMOVE "${overrides}")
  else()
    file(COPY "${tool}/lib" "${tool}/pubspec.yaml" DESTINATION "${copy}"
      PATTERN "rustup.dart" EXCLUDE)
    if(EXISTS "${copy}/${rustup}" AND EXISTS "${overrides}")
      file(READ "${copy}/${rustup}" previous)
      if(previous STREQUAL patched)
        return()
      endif()
    endif()
    file(WRITE "${copy}/${rustup}" "${patched}")
    file(WRITE "${overrides}" "${override_content}")
  endif()

  # The Windows and Unix launchers only watch the original package for changes.
  file(REMOVE "${runner}/bin/build_tool_runner.dill" "${runner}/.package_hash")
endfunction()

venerax_configure_rhttp()
