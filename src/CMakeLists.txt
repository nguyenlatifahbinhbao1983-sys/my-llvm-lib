# THE LIST OF PLUGINS AND THE CORRESPONDING SOURCE FILES
# ======================================================
set(LLVM_PLUGINS
	HelloWorld
	MyDCE
	MyGVN
    )

set(HelloWorld_SOURCES
	HelloWorld.cpp)
set(MyDCE_SOURCES
	DCE.cpp)
set(MyGVN_SOURCES
	GVN.cpp)

# SHARED DFA LIBRARY
# ==================
# Compiled once, statically linked into each plugin below. Must be PIC since
# the plugins are shared objects. PUBLIC include dir so linking against
# DFACore also provides the DFA.h include path (header lives here in src/).
add_library(DFACore STATIC DFA.cpp)
set_target_properties(DFACore PROPERTIES POSITION_INDEPENDENT_CODE ON)
target_include_directories(
  DFACore
  PUBLIC
  "${CMAKE_CURRENT_SOURCE_DIR}"
)

# CONFIGURE THE PLUGIN LIBRARIES
# ==============================
foreach( plugin ${LLVM_PLUGINS} )
    # Create a library corresponding to 'plugin'
    add_library(
      ${plugin}
      SHARED
      ${${plugin}_SOURCES}
      )

    # Configure include directories for 'plugin'
    target_include_directories(
      ${plugin}
      PRIVATE
      "${CMAKE_CURRENT_SOURCE_DIR}/../include"
    )

    # On Darwin (unlike on Linux), undefined symbols in shared objects are not
    # allowed at the end of the link-edit. The plugins defined here:
    #  - _are_ shared objects
    #  - reference symbols from LLVM shared libraries, i.e. symbols which are
    #    undefined until those shared objects are loaded in memory (and hence
    #    _undefined_ during static linking)
    # The build will fail with errors like this:
    #    "Undefined symbols for architecture x86_64"
    # with various LLVM symbols being undefined. Since those symbols are later
    # loaded and resolved at runtime, these errors are false positives.
    # This behaviour can be modified via the '-undefined' OS X linker flag as
    # follows.
    target_link_libraries(
      ${plugin}
      PRIVATE
      DFACore
      "$<$<PLATFORM_ID:Darwin>:-undefined dynamic_lookup>"
      )
endforeach()
