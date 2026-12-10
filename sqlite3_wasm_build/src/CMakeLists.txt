cmake_minimum_required(VERSION 3.24)

set(PROJECT_NAME "sqlite3_web")
project(${PROJECT_NAME} LANGUAGES C)

set(triple wasm32-wasip1)
set(wasi_sysroot "/usr/share/wasi-sysroot" CACHE PATH "Path to wasi sysroot")
set(clang "clang" CACHE FILEPATH "Path to wasm-capable clang executable")

file(GLOB headers ${CMAKE_CURRENT_SOURCE_DIR}/*.h)

include(FetchContent)

FetchContent_Declare(
    sqlite3
    # NOTE: When changing this, also update `test/wasm/sqlite3_test.dart`
    URL https://sqlite.org/2026/sqlite-amalgamation-3550000.zip
    DOWNLOAD_EXTRACT_TIMESTAMP NEW
)

FetchContent_Declare(
    sqlite3mc
    URL https://github.com/utelle/SQLite3MultipleCiphers/releases/download/v2.8.0/sqlite3mc-2.8.0-sqlite-3.54.1-amalgamation.zip
    DOWNLOAD_EXTRACT_TIMESTAMP NEW
    PATCH_COMMAND dart run ${CMAKE_CURRENT_SOURCE_DIR}/../tool/patch_sqlite3mc.dart <SOURCE_DIR>/sqlite3mc_amalgamation.c
)

FetchContent_MakeAvailable(sqlite3)
FetchContent_MakeAvailable(sqlite3mc)

# Generate symbols we need to export from the sqlite3.wasm build
add_custom_command(
    OUTPUT required_symbols.txt
    WORKING_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}/../../
    COMMAND dart run ${CMAKE_CURRENT_SOURCE_DIR}/../tool/wasm_symbols.dart ${CMAKE_CURRENT_BINARY_DIR}/required_symbols.txt
    DEPENDS ${CMAKE_CURRENT_SOURCE_DIR}/../tool/wasm_symbols.dart
    VERBATIM
)
add_custom_target(required_symbols DEPENDS required_symbols.txt)

macro(base_sqlite3_target name debug crypto)
  set(clang_output ${name}.clang.wasm)
  set(output ${clang_output})

  set(sources
    ${CMAKE_CURRENT_SOURCE_DIR}/os_web.c
    ${CMAKE_CURRENT_SOURCE_DIR}/helpers.c
    ${CMAKE_CURRENT_SOURCE_DIR}/external_objects.c
  )
  set(flags -Wall -Wextra -Wno-unused-parameter -Wno-unused-function)

  if(${crypto})
    list(APPEND sources "${sqlite3mc_SOURCE_DIR}/sqlite3mc_amalgamation.c")
    list(APPEND sources "${CMAKE_CURRENT_SOURCE_DIR}/getentropy.c")
    # We only want to support the chacha20 cipher, some of the others are tricky to
    # compile to webassembly.
    list(APPEND flags
      "-DHAVE_CIPHER_AES_128_CBC=0"
      "-DHAVE_CIPHER_AES_256_CBC=0"
      "-DHAVE_CIPHER_SQLCIPHER=0"
      "-DHAVE_CIPHER_RC4=0"
      "-DHAVE_CIPHER_ASCON128=0"
      "-DHAVE_CIPHER_AEGIS=0"
      "-DHAVE_CIPHER_AES256GCM=0"
      "-DHAVE_CIPHER_CHACHA20=1"
      "-DSQLITE3MC_WASM_USE_GETENTROPY=1"
    )
  else()
    list(APPEND sources "${sqlite3_SOURCE_DIR}/sqlite3.c")
  endif()

  if(${debug})
    list(APPEND flags "-g" "-DDEBUG")
  else()
    list(APPEND flags "-Oz" "-DNDEBUG" "-flto")
  endif()

  add_custom_command(
    OUTPUT ${clang_output}
    COMMAND ${clang} --target=${triple} -std=c23
      ${flags}
      -o ${clang_output}
      -I ${PROJECT_SOURCE_DIR} -I ${sqlite3_SOURCE_DIR}
      -DSQLITE_ENABLE_SESSION
      -DSQLITE_ENABLE_PREUPDATE_HOOK
      -D_HAVE_SQLITE_CONFIG_H
      -D__WASM__
      -mcpu=generic
      -mexec-model=reactor
      -fno-stack-protector -fno-stack-clash-protection
      --sysroot ${wasi_sysroot}
      ${sources}
      @${CMAKE_CURRENT_BINARY_DIR}/required_symbols.txt
    DEPENDS ${sources} ${headers} required_symbols
    VERBATIM
  )

  if(NOT ${debug})
    set(init_output ${name}.init.wasm)
    set(output ${name}.wasm)

    add_custom_command(
      OUTPUT ${init_output}
      COMMAND wasm-ctor-eval -c _initialize ${clang_output} -o ${init_output}
      VERBATIM
      DEPENDS ${clang_output}
    )
    add_custom_command(
        OUTPUT ${output}
        COMMAND wasm-opt --strip --strip-producers -c -O4 ${init_output} -o ${output}
        VERBATIM
        DEPENDS ${init_output}
    )
  endif()

  add_custom_target(${name} DEPENDS ${output})
endmacro()

base_sqlite3_target(sqlite3_debug true false)
base_sqlite3_target(sqlite3_opt false false)
base_sqlite3_target(sqlite3mc false true)

add_custom_target(output)
add_custom_command(TARGET output COMMAND ${CMAKE_COMMAND} -E copy ${CMAKE_BINARY_DIR}/sqlite3_opt.wasm ${PROJECT_SOURCE_DIR}/../out/sqlite3.wasm)
add_custom_command(TARGET output COMMAND ${CMAKE_COMMAND} -E copy ${CMAKE_BINARY_DIR}/sqlite3_debug.clang.wasm ${PROJECT_SOURCE_DIR}/../out/sqlite3.debug.wasm)
add_custom_command(TARGET output COMMAND ${CMAKE_COMMAND} -E copy ${CMAKE_BINARY_DIR}/sqlite3mc.wasm ${PROJECT_SOURCE_DIR}/../out/sqlite3mc.wasm)
add_dependencies(output sqlite3_debug sqlite3_opt sqlite3mc)
add_dependencies(output sqlite3_debug)
