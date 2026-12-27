## 3.9.5 (unreleased)

- SQLCipher: Fix race condition in library initialization.
- Expose `sqlite3_initialize` via `CommonSqlite3.initialize`.
- Add `sqlite3_sql`, `sqlite3_stmt_status`, `sqlite3_stmt_scanstatus_v2`,
  `sqlite3_stmt_scanstatus_reset` and `sqlite3_bind_pointer` to
  `package:sqlite3/unstable/ffi_bindings.dart`. The scanstatus functions require
  SQLite to be compiled with `SQLITE_ENABLE_STMT_SCANSTATUS`.

## 3.9.4

- Update SQLite to 3.55.0.
- Hook: Introduce `source: sqlcipher4` as an alias for `source: sqlcipher`.
- Hook: Experimentally bundle SQLCipher version 5 with `source: sqlcipher5`.
- Hook: Retry downloads of the pre-compiled library after server errors and
  timeouts ([#444](https://github.com/simolus3/sqlite3.dart/issues/444)).
- Hook: Add the `additional_exported_symbols` user define to keep extra symbols
  exported when compiling SQLite from source.

## 3.9.3

- Update SQLCipher to version 4.21.0.
- Consistently remove unused functions from precompiled libraries.
- Apply control flow guards on precompiled libraries for all targets (these were only enabled on Linux and Android before).
- Complete `updates`, `updatesSync`, `commits` and `rollbacks` subscriptions that
  were paused when the database was closed.
- Fix issues in the `jsonb` decoder for large integers and JSON5 texts.

## 3.9.2

- Fix native finalizers for statements and databases running a second time on
  an already-released handle when the isolate is killed while a statement or
  database is being closed. This caused crashes in `sqlite3_finalize` during
  isolate shutdown.
- Update SQLite3 Multiple Ciphers to version 2.7.0.
- Fix `prepare`, `prepareMultiple` and `select` never returning for SQL
  containing a NUL character. A NUL now separates statements, so a statement
  after one is found by `prepareMultiple` and refused as a trailing statement
  by `select` and `prepare(checkNoTail: true)`.
- Fix a few locking issues in `WasmVfs` ([#439](https://github.com/simolus3/sqlite3.dart/issues/439)).
- Web: `JsBigInt.asDartInt` and `JsBigInt.fromInt` now convert 64-bit integers outside
  the safe integer range of a JavaScript number exactly (dart2wasm).
- Consistently disable `SQLITE_ENABLE_MEMORY_MANAGEMENT` (it was previously enabled by default for SQLCipher).

## 3.9.1

- Hook: Improve error message when a download from GitHub releases fails.

## 3.9.0

- Add `CommonDatabase.trace`, reporting statement trace events through a
  callback registered with `sqlite3_trace_v2`.
- Add `Database.interrupt()` and `Database.isInterrupted` on native platforms.
- IndexedDB file system: Treat unexpected abort events as errors.
- Update SQLCipher to version 4.20.0.

## 3.8.0

- Fix `InMemoryFileSystem` (and `IndexedDbFileSystem`, which reads through it)
  copying the rest of the file on every read when compiled with dart2wasm,
  which made opening a database quadratic in its size.
- Add `RawPreparedStatement.busy`.
- Fix a number of memory safety violations, mostly on the web.

## 3.7.1

- Update SQLite to 3.54.0.
- Update SQLite3 Multiple Cipher to 2.6.1.

## 3.7.0

- Update bundled OpenSSL for SQLCipher to 4.0.3.
- Add `RawPreparedStatement.columnBytes` and `RawPreparedStatement.columnBlobInto`, which copies a
  column into an existing buffer instead of allocating a new list for each value.
- Hooks: `defines` accepts a map with per-OS entries and a `default`, like `source` and `name`.
- Add `CommonDatabase.status()` reporting status counters.
- Add `Database.releaseMemory()` on native platforms.

## 3.6.0

- Hooks: Support relative paths in `additional_includes` and `additional_lib_directories`.
- Hooks: Support multiple source files to compile with `source: source`.
- Hooks: `source` and `name` accept a map with per-OS entries and a `default` (e.g. `source: {android: system, default: sqlite3}`). Names containing a path (like `foo.framework/foo`) are passed to the loader as-is with `source: system`.
- Update SQLCipher to version 4.19.0.
- Linux: Pre-compiled libraries now support glibc 2.24.x as a minimum version (was 2.38.x before).
- Fix `IndexedDbFileSystem.flush()` not awaiting an ongoing write transaction.

## 3.5.2

- Fix `WasmSqlite3.loadFromUrl` silently dropping request headers and a custom WASM loader.
- Fix OPFS atomics VFS causing IO errors for files larger than 2GB.
- Upgrade SQLCipher to 4.18.0.

## 3.5.1

- Upgrade SQLite to 3.53.4 and SQLite3 Multiple Ciphers to 2.5.0.

## 3.5.0

- Add `CommonPreparedStatement.raw` and `RawPreparedStatement`, providing raw access to prepared statements. On the web, this also allows binding JS big integers directly.

## 3.4.0

- Add `VirtualFileSystemFileV1`, allowing VFS implementations in Dart to implement `xFileControl` and `xSectorSize`.
- Enable `SQLITE_ENABLE_BATCH_ATOMIC_WRITE` to support atomic writes on compatible VFS implementations.
- IndexedDB fileystem: Add `writeAutomatically` option. When disabled, writes are not automatically
  persisted and one needs to call `flush` manually. This explicit control can make database access more
  efficient in some cases.
- IndexedDB filesystem: Restructure IndexedDB code to use much fewer transactions, improving performance.
- Update SQLite to 3.53.3, SQLite3 Multiple Ciphers to 2.3.6 and SQLCipher to 4.17.0.
- Mark a few functions as `isLeaf`, reducing the native overhead of calling them.
- Reset statements after `execute` and `select`.
- Allow custom download URLs for pre-compiled binaries through the `url_pattern` user-define.

## 3.3.4

- Build hook: Fix assets being re-downloaded too often.

## 3.3.3

- Restore support for SQLCipher (thanks to [@davidmartos96](https://github.com/davidmartos96)!).
- Fix crash when loading IndexedDB databases with blocks past the file length ([#380](https://github.com/simolus3/sqlite3.dart/issues/380)).
- Don't uninstall update hooks when closing databases if no update hooks
  were installed by this package.

## 3.3.2

- Support `package:native_toolchain_c` versions `0.18.x` and `0.19.x`.
- Support `hooks` versions `2.x`.
- Upgrade to SQLite version 3.53.1.
- Allow disabling `BigInt` support via `-Dsqlite3.dartbigints=false`, which can be used to
  reduce code size on the web if nothing else uses `BigInt` values.

## 3.3.1

- Avoid memory leaks when `tempDirectory` is set multiple times.
- Update to SQLite 3.53.0 and SQLite3 Multiple Ciphers version 2.3.3.

## 3.3.0

- Web: Add `WasmModuleLoader` API to customize how WebAssembly modules are loaded.
- Hook: Improve error message for failing downloads.

## 3.2.0

- Add `package:sqlite3/unstable/ffi_bindings.dart` providing low-level access to generated `libsqlite3` bindings.
- Add `PreparedStatement.leak` to transfer ownership of a prepared statement into native code.
- Add `Database.statementFromPointer`, which can be used to access a statement prepared in native code from Dart.

## 3.1.7

- Update to sqlite version 3.52.0.

## 3.1.6

- Expose the address of `sqlite3_close_v2` as static field on `Sqlite3` class.
- Allow wrapping databases without closing them with the `borrowed` parameter
  on `Sqlite3.fromPointer`.
- Add `Database.leak()`, which extracts a `sqlite3*` pointer and disables
  finalizers.

## 3.1.5

- Build hook: Ensure we use consistent filenames to fix issues on Apple platforms.

## 3.1.4

- Build hook: Fix paths not resolving on Windows when building from source.

## 3.1.3

- Update to SQLite version 3.51.2.

## 3.1.2

- `Database.select()` will now throw an exception if the SQL string contains
  invalid text after the first statement.
- Build hook: Support OS-specific names when using `source: system`.

## 3.1.1

- Hooks: Respect `HTTPS_PROXY` and related environment variables when
  downloading SQLite (requires Dart 3.11 or later).
- Update SQLite to version 3.51.1.

## 3.1.0

- Build hook: Allow using `name` key with `source: system` to load SQLite
  libraries under a different name (e.g. `name: sqlcipher` to load SQLCipher).
- Wasm: Fix an internal memory corruption issue when more than 16 Dart handles
  are referenced from C.

## 3.0.1

- Build hook: Use clang from XCode when pre-compiling SQLite for iOS and macOS.

## 3.0.0

- __Breaking change__: Use [build hooks](https://dart.dev/tools/hooks) to load
  SQLite instead of `DynamicLibrary`.
  - The SQLite library can only be customized with user defines.
  - You should drop your dependencies on `sqlite3_flutter_libs` and
    `sqlcipher_flutter_libs` when upgrading.
  - You can also remove dependencies on `sqlite3_native_assets`, since that
    package is now part of `package:sqlite3`.
- __Breaking change__: Parameters to `SqliteException`s are now named.
- Deprecated `dispose()` on `CommonDatabase` and `CommonPreparedStatement`. Use `close()`
  instead.
- On native platforms, use native finalizers to reliably clear statements and databases.
- On the web, use regular finalizers more consistently.
- Refactor binding text and blob values to reduce the chance of memory leaks.
- On the web, use `externref`s to call Dart functions from compiled WebAssembly sources.
- Add `busyHandler` setter to install a custom `sqlite3_busy_handler` on databases.

## 2.9.4

- `SimpleOpfsFileSystem`: Allow opening with `readwrite-unsafe`, which can be used to implement
  multi-tab OPFS databases on Chrome with an outer locking scheme.

## 2.9.3

- Allow iterating over statements after `SQLITE_BUSY` errors.

## 2.9.2

- Fix a bug introduced in version `2.9.1` where the SQLite framework provided by
  `sqlite3_flutter_libs` would not load correctly on iOS.

## 2.9.1

- Check for error codes when binding values to prepared statements.
- Flutter: Fix loading SwiftPM libraries from `sqlite3_flutter_libs`.

## 2.9.0

- Add `CommonDatabase.updatesSync`, a synchronous variant of the updates stream.

## 2.8.0

- Support creating changesets and patchsets via the session extension.
- Add the `SubtypedValue` extension type to allow returning values with a subtype.
- Add the `subtypeOf` method to the `SqliteArguments` interface passed to user-defined
  functions. It returns the subtype assigned to an argument.
- Web: Refactor SQLite bindings to make them easier for compilers to optimize.

## 2.7.7

- `jsonb` codec: Refuse to encode NaN values since recent SQLite versions
  reject them.

## 2.7.6

- Export `package:sqlite3/native_assets.dart`, making it easier for libraries
  to support both the regular `sqlite3` getter and the upcoming
  `sqlite3NativeAssets` variant.
- Fix dereferencing null pointer when reading file names for temporary files in
  native VFS implementation.

## 2.7.5

- On Windows, try loading `winsqlite3.dll` as a fallback if loading
  `sqlite3.dll` fails.

## 2.7.4

- Prepare support for accessing SQLite through native assets. This is available
  as a preview through `package:sqlite3_native_assets`.

## 2.7.3

- Web: Support `localtime` datetime modifier in SQLite.
- Introduce topics to dartdoc documentation.
- Report locations of syntax errors in `SqliteException`.

## 2.7.2

- Web: Fix update events not being delivered in some shared worker setups.

## 2.7.1

- Web: Fix a crash when using version `2.7.0` of this package with an older
  WebAssembly bundle.
  Note: Version `2.7.0` has been retracted from pub.dev for this reason.

## 2.7.0

- Add support for commit and rollback hooks as well as a predicate that can
  revert transactions. Thanks to [@jackd](https://github.com/jackd)!

## 2.6.1

- Fix out-of-bound reads in the `xWrite` implementation of the OPFS-locks based
  file-system implementation when writing more than 64 KiB in one operation.
- Support SQLite libraries compiled with `SQLITE_OMIT_AUTOINIT`.

## 2.6.0

- Add `SimpleOpfsFileSystem.deleteFromStorage` to delete OPFS-based file
  systems.
- Add `jsonb`, a Dart `Codec` converting Dart object from and to SQLite
  `JSONB` values.
- __Experimentally__ support encryption on the web through SQLite Multiple
  Ciphers. The readme provides more information on how to use encryption on the
  web.

## 2.5.0

- Allow registering custom virtual file systems on all platforms. Previously,
  this was only supported on the web.
- IndexedDB file system: Store `ArrayBuffer`s instead of `Blob`s when it looks
  like storing blobs would cause issues.

## 2.4.7

- Web: Improve performance of in-memory and IndexedDB file system implementations.

## 2.4.6

- WebAssembly: Call `_initialize` function of sqlite3 module if one is present.
- Support version 1.0.0 of `package:web`.

## 2.4.5

- Fix a bug in the OPFS-locks implementation causing a deadlock when the `xSleep`
  VFS call is issued.
- Fix selecting large integers (being represented as a `BigInt` in Dart)
  not working when compiled with dartdevc.

## 2.4.4

- Add a temporary workaround for [a Dart bug](https://github.com/dart-lang/sdk/issues/56064)
  causing spurious exceptions when databases are closed and a debugger is attached.

## 2.4.3

- Migrate away from legacy web APIs: `dart:html`, `dart:js`, `dart:indexeddb`
  and `package:js` are no longer imported from this package.
- Experimentally support being compiled to WebAssembly. Strong caveats apply,
  please check [#230](https://github.com/simolus3/sqlite3.dart/issues/230)
  before relying on this!

## 2.4.2

- Fix string and blob arguments to prepared statements never being
  deallocated ([#225](https://github.com/simolus3/sqlite3.dart/issues/225)).

## 2.4.1+1

- Allow version `0.7.x` of the `js` package.
- Reduce size of `sqlite3.wasm` bundle by removing symbols not referenced in
  Dart.

## 2.4.0

- Add `isReadOnly` and `isExplain` getters to prepared statements.
- Set `NativeCallable.keepIsolateAlive` to `false` for callables managed by
  this package.

## 2.3.0

- Add the `autocommit` getter on databases wrapping `sqlite3_get_autocommit`.
- Improve the error message in the exception when opening a database fails.

## 2.2.0

- Add `updatedRows` getter to eventually replace `getUpdatedRows()` method.
- Clarify documentation on `lastInsertRowId` and `updatedRows`.
- Allow customizing the amount of pages to lock at a time in `backup`. A larger
  amount will result in better backup performance.
- Use `NativeCallable`s for user-defined functions, collations and update
  streams.

## 2.1.0

- Add `config` getter to `CommonDatabase` to access `sqlite3_db_config`.

## 2.0.0

- __Breaking__: The WASM implementation no longer registers a default virtual
  file system. Instead, `registerVirtualFileSystem` needs to be used to add
  desired file system implementations.
- __Breaking__: Fix a typo, `CommmonSqlite3` is now called `CommonSqlite3`.
- __Breaking__: Introduce class modifiers on classes of this package that aren't
  meant to be extended or implemented by users.
- Add `PreparedStatement.reset()`.
- Add the `CustomStatementParameter` class which can be passed as a statement
  parameter with a custom `sqlite3_bind_*` call.
- Add the `StatementParameters` class and `executeWith`/`selectWith` methods
  on `CommonPreparedStatement`. They can be used to control whether values are
  bound by index or by name. The `selectMap` and `executeMap` methods have
  been deprecated.

## 1.11.2

- Report correct column names for statements that have been re-compiled due to
  schema changes.

## 1.11.1

- Fix user-defined functions returning text not supporting multi-byte utf8
  characters.

## 1.11.0

- Add `WasmSqlite3.loadFromUrl` which uses a streaming `fetch()` request to
  load the sqlite3 WASM binary.
- Add `OpfsFileSystem`, a file system implementation for the WASM library that
  is based on the synchronous File System Access API.
- The WASM version of sqlite3 used by this library is now compiled with `-Oz`
  instead of `-Ofast`.

## 1.10.1

- Fix a regression introduced in 1.10.0 causing crashes when SQL statements
  containing non-ASCII characters are prepared.

## 1.10.0

- Rewrite the implementation to allow more code reuse between `dart:ffi` and
  the WASM-based web implementation.

## 1.9.3

- Provide more information about the source of sqlite exceptions.
- Fix prepared statements without parameters not being reused properly.

## 1.9.2

- Include parameters when throwing an exception in prepared statements.

## 1.9.1

- Change `Row.keys` and `Row.values` to return a list.

## 1.9.0

- Add an API for sqlite3's backup API via `Database.backup()`.
- Add an API to load extensions via `sqlite3.ensureExtensionLoaded`.

## 1.8.0

- Use a `Finalizer` to automatically dispose databases and statements. As
  finalizers in Dart aren't reliable, you should still make sure to call
  `dispose` manually after you're done with a database or a statement.
- Avoid using generative constructors on `@staticInterop` classes.

## 1.7.2

- Optimizations in the wasm-based file system.
- Fix the `mutex` parameter not doing anything in the FFI-based implementation.

## 1.7.1

- Allow binding `BigInt`s to statements and functions. They must still be
  representable as a 64-bit int, but this closes a compatibility gap between
  the web and the native implementations.
- Use ABI-specific integer types internally.

## 1.7.0

- Add support for application-defined window functions. To register a custom
  window function, implement `WindowFunction` and register your function with
  `database.registerAggregateFunction`.
- __Breaking__ (For the experimental `package:sqlite3/wasm.dart` library):
  - The IndexedDB implementation now stores data in 4k blocks instead of full files.
  - Removed `IndexedDbFileSystem.load`. Use `IndexedDbFileSystem.open` instead.
  - An `IndexedDbFileSystem` now stores all files, the concept of a persistence
    root has been removed.
    To access independent databases, use two `IndexedDbFileSystem`s with a different
    database name.

## 1.6.4

- Add `FileSystem.listFiles()` to list all files in a virtual WASM file system.

## 1.6.3

- Support running `sqlite3/wasm.dart` in web workers.

## 1.6.2

- Fix `CURRENT_TIMESTAMP` not working with the WebAssembly backend.

## 1.6.1

- Better support loading sqlite3 on Linux when using `sqlite3_flutter_libs`.

## 1.6.0

- Very experimental web support, based on compiling sqlite3 to web assembly
  with a custom file system implementation.

## 1.5.1

- Fix `checkNoTail` throwing for harmless whitespace or comments following a
  SQL statement.
- Fix a native null-pointer dereference when calling `prepare` with a statement
  exclusively containing whitespace or comments.
- Fix a potential out-of-bounds read when preparing statements.

## 1.5.0

- Add `prepareMultiple` method to prepare multiple statements from one SQL string.
- Add `selectMap` and `executeMap` on `PreparedStatement` to bind SQL parameters by
  their name instead of their index.
- Add support for custom collations with `createCollation`.

## 1.4.0

- Report writes on the database through the `Database.updates` stream
- Internal: Use `ffigen` to generate native bindings

## 1.3.1

- Fix a crash with common iOS and macOS configurations.
  The crash has been introduced in version 1.3.0, which should be avoided.
  Please consider adding `sqlite3: ^1.3.1` to your pubspec to avoid getting the
  broken version

## 1.3.0

- Add `Cursor.tableNames` and `Row.toTableColumnMap()` to obtain tables
  involved in a result set.
  Thanks to [@juancastillo0](https://github.com/juancastillo0)!

## 1.2.0

- Add the `selectCursor` API on `PreparedStatement` to step through a result set row by row.
- Report the causing SQL statement in exceptions
- Use a new Dart API to determine whether symbols are available

## 1.1.2

- Attempt opening sqlite3 from `DynamicLibrary.process()` on macOS

## 1.1.1

- Fix memory leak when preparing statements!
- Don't allow `execute` with arguments when the provided sql string contains
  more than one argument.

## 1.1.0

- Add optional parameters to `execute`.

## 1.0.1

- Don't throw when `PreparedStatement.execute` is used on a statement returning
  rows.

## 1.0.0

- Support version `1.0.0` of `package:ffi`

## 0.1.10-nullsafety.0

- Support version `0.3.0` of `package:ffi`
- Migrate library to support breaking ffi changes in Dart 2.13:
  - Use `Opaque` instead of empty structs
  - Use `Allocator` api

## 0.1.9-nullsafety.2

- Fix loading sqlite3 on iOS

## 0.1.9-nullsafety.1

- Migrate package to null safety

## 0.1.8

- Added the `mutex` parameter to control the serialization mode
  when opening databases.

## 0.1.7

- Expose the `sqlite3_temp_directory` global variable

## 0.1.6

- Expose underlying database and statement handles
- Support opening databases from uris

## 0.1.5

- Use `sqlite3_version` to determine if `sqlite3_prepare_v3` is available
  instead of catching an error.

## 0.1.4

- Use `sqlite3_prepare_v2` if `sqlite3_prepare_v3` is not available

## 0.1.3

- Lower minimum version requirement on `collection` to `^1.14.0`

## 0.1.2

- Enable extended result codes
- Expose raw rows from a `ResultSet`

## 0.1.1

- Expose the `ResultSet` class

## 0.1.0

- Initial version
