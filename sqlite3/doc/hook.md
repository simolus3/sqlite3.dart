Most operating systems make copies of SQLite as a native library available to applications.
However, these libraries are inconsistent in their compile-time options (resulting in different
SQLite features being available on different platforms) and are often outdated.

To avoid this inconsistency, `package:sqlite3/` bundles a copy of SQLite with your application
by default, and it will prefer to use that copy over the one from the operating system.
To do that, it uses a new Dart and Flutter feature called [hooks](https://dart.dev/tools/hooks).
More information on hooks is available under that link, this page describes options relevant to
`package:sqlite3`.

## Default binaries

Each [GitHub release](https://github.com/simolus3/sqlite3.dart/releases) of the SQLite package
contains pre-compiled SQLite versions as shared libraries for all platforms supported by Dart.
These binaries are compiled directly from upstream sources in GitHub actions, and the version of
`package:sqlite3` published to pub.dev contains sha256 references that are compared against
downloaded files.

These binaries use the following compile-time options:

```
SQLITE_ENABLE_DBSTAT_VTAB
SQLITE_ENABLE_FTS5
SQLITE_ENABLE_RTREE
SQLITE_ENABLE_MATH_FUNCTIONS
SQLITE_DQS=0
SQLITE_DEFAULT_MEMSTATUS=0
SQLITE_TEMP_STORE=2
SQLITE_MAX_EXPR_DEPTH=0
SQLITE_STRICT_SUBTYPE=1
SQLITE_OMIT_AUTHORIZATION
SQLITE_OMIT_DECLTYPE
SQLITE_OMIT_DEPRECATED
SQLITE_OMIT_PROGRESS_CALLBACK
SQLITE_OMIT_SHARED_CACHE
SQLITE_OMIT_TCL_VARIABLE
SQLITE_USE_ALLOCA
SQLITE_ENABLE_SESSION
SQLITE_ENABLE_PREUPDATE_HOOK
SQLITE_UNTESTABLE
SQLITE_HAVE_ISNAN
SQLITE_HAVE_LOCALTIME_R
SQLITE_HAVE_LOCALTIME_S
SQLITE_HAVE_MALLOC_USABLE_SIZE
SQLITE_HAVE_STRCHRNUL
```

For each platform, three sets of binaries are available:

- [Upstream SQLite](https://sqlite.org/download.html).
- The [SQLite3MultipleCiphers build](https://github.com/utelle/SQLite3MultipleCiphers/releases)
  providing encryption support.
- A [SQLCipher](https://www.zetetic.net/sqlcipher/) community edition build.
  - Use `source: sqlcipher4` for the latest stable v4 release.
  - Use `source: sqlcipher5` for a pre-release of version 5. Note that these builds are currently considered experimental.

SQLite is used by default, but SQLite3MultipleCiphers can be selected through user defines, e.g.
by adding this to `pubspec.yaml`:

```yaml
hooks:
  user_defines:
    sqlite3:
      source: sqlite3mc # for SQLite3MultipleCiphers, default is sqlite3. sqlcipher4 and sqlcipher5 are also available.
```

> [!IMPORTANT]
> While SQLite3 is released into the [public domain](https://sqlite.org/copyright.html), SQLite3 Multiple Ciphers
> and SQLCipher have their own licenses. Additionally, the SQLCipher build links OpenSSL for version 5, and on version
> 4 for Windows, Linux and Android.
> The SQLCipher build included in `package:sqlite3` releases may include an older SQLite version than
> the default and SQLite3 Multiple Ciphers builds.
>
> Also, note that Dart can [silently fall back to the system's SQLite](https://github.com/dart-lang/sdk/issues/65182)
> when native assets fail to load. This should be impossible, but ensure running a `pragma cipher_version` or
> similar to make sure you have the correct binary ([example](https://drift.simonbinder.eu/platforms/encryption/#important-notice)).

In some environments, you may want to use an internal artifact repository instead of the public
GitHub releases. This is possible by providing the `url_pattern` user-define:

```yaml
hooks:
  user_defines:
    sqlite3:
      source: sqlite3
      # "$RELEASE_TAG" is replaced with the version of the `sqlite3` package (e.g. sqlite3-3.4.0).
      # "$FILENAME" is replaced with the name of the file to download, e.g. libsqlite3.arm64.macos.dylib.
      url_pattern: "https://artifacts.example.org/$RELEASE_TAG/$FILENAME"
```

## System-provided SQLite

Depending on how you distribute your app, you may want to use the SQLite version shipped with
the operating system.

To do so, use the following user defines:

```yaml
hooks:
  user_defines:
    sqlite3:
      source: system # or "process", or "excutable"
```

These options behave as follows:

1. "system" instructs the Dart embedder to lookup SQLite from the operating system, e.g. with a
   `dlopen("libsqlite3.so")` on Linux.
   When using `source: system`, you can also add a `name` key to customize the name of the library.
   For instance, `name: sqlcipher` would load `libsqlcipher.dylib` on macOS.
2. "process" looks for SQLite symbols in the current [process](https://api.dart.dev/dart-ffi/DynamicLibrary/DynamicLibrary.process.html), which can be useful when your executable already depends on
  SQLite (instead of explicitly requesting it with `dlopen`).
3. "executable" looks for SQLite symbols in the current [executable](https://api.dart.dev/dart-ffi/DynamicLibrary/DynamicLibrary.executable.html), which is useful when linking SQLite statically.

### With custom library names

When using `source: system`, you can also add a `name` key to customize the name of the name of the
library.
For instance, `name: sqlcipher` would load `libsqlcipher.dylib` on macOS, `libsqlcipher.so` on Linux
and `sqlcipher.dll` on Windows.
To further customize the name for specific operating systems, `name` can be a map with an entry per
[target operating system](https://pub.dev/documentation/code_assets/latest/code_assets/OS-class.html)
passed to hooks. The `default` entry applies to operating systems not listed in the map, and the
package's usual default (`sqlite3`) is used for them if there is no `default` entry either:

```yaml
hooks:
  user_defines:
    sqlite3:
      source: system
      # Use winsqlite3.dll on Windows, libsqlite3.{so,dylib} on Linux and macOS
      name:
        windows: winsqlite3
        default: sqlite3
```

Earlier versions used `name_$os` keys (e.g. `name_windows: winsqlite3`) for this, which keep
working and take precedence over `name`.

A name containing a directory component is passed to the dynamic loader as-is instead of being
turned into a library file name.
On iOS, this can be used to load SQLite from a framework in the app bundle, for instance when
another native library of the app already links SQLite and exports its symbols:

```yaml
hooks:
  user_defines:
    sqlite3:
      source: system
      name:
        ios: my_native_lib.framework/my_native_lib
        # Names like `@rpath/libsqlite3.dylib` are supported as well.
```

The same map syntax is available for `source` and `defines`, for instance to only use the app's own
library on mobile platforms. Without a `default` entry, the package falls back to downloading its own
binaries for the other operating systems:

```yaml
hooks:
  user_defines:
    sqlite3:
      source:
        android: system
        ios: system
        default: sqlite3
      name:
        android: my_native_lib
        ios: my_native_lib.framework/my_native_lib
```

## Custom SQLite builds

If you want to customize the SQLite build to use with `package:sqlite3`, you can
also use user defines for that.

First, download the `sqlite3.c` file you want to use into your workspace. Then,
add this section to your pubspec:

```yaml
hooks:
  user_defines:
    sqlite3:
      source: source
      path: path/to/sqlite3.c # relative to your workspace root
      defines: # optional
        default_options: false # optional, to disable default compile-time options used by package:sqlite3
        defines:
          - SQLITE_THREADSAFE=1
          - SQLITE_LIKE_DOESNT_MATCH_BLOBS
```

The build can be configured further with these additional options:

- `additional_includes`: Additional include directories to add to the header search path.
- `additional_flags`: Additional compiler options.
- `additional_lib_directories` and `additional_libraries`: Additional libraries to link.
- `additional_exported_symbols`: Additional symbols to export from the compiled library.

By default, only the symbols used by `package:sqlite3` are exported and all
others are hidden (through a linker version script, an exported symbols list
or a `.def` file, depending on the target OS). Symbols defined in your own C
sources (or SQLite functions like `sqlite3_load_extension`) can only be looked
up with `@Native` or `DynamicLibrary.lookup` if they are listed here:

```yaml
hooks:
  user_defines:
    sqlite3:
      source: source
      path: [path/to/sqlite3.c, path/to/extra.c]
      additional_exported_symbols:
        - my_extension_init
        - sqlite3_load_extension
```

If multiple C source files need to be compiled, `path` can also be set to a list of strings.

### Alternatives

Using the `source` mode to compile SQLite from sources in build hook can't
cover all customization needs you may have. When building SQLCipher for
instance, you may want to pass custom linker options to the build process.

There is no good way to support arbitrary customization in build hooks today.
However, `package:sqlite3` will work with all SQLite builds that are ABI-compatible
with standard SQLite (it also runs checks at runtime before using methods that
are not commonly enabled on all builds).
If you control the build process of your application, you can use an external
build system (like SwiftPM or CMake) to statically link SQLite into your application.
Then, use `source: executable` to make `package:sqlite3` use that copy instead
of building its own.

## Supply-chain security

By default, the `sqlite3` package downloads pre-compiled binaries from GitHub releases.
For cases where this setup is unacceptable, using [custom SQLite builds](#custom-sqlite-builds)
may be an alternative.

All released binaries are built on GitHub actions, never from developer machines.
The package uses [immutable releases](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases)
and additionally verifies downloads through sha256 hashes included in Dart sources uploaded
to pub.dev.

Starting from version 3.5.2, [SLSA level 3](https://slsa.dev/) attestations are available
for all binaries. This can be used to verify that libraries indeed come from GitHub actions.
Downloaded libraries are stored in `.dart_tool/hooks_runner/shared/sqlite3/build/download-<hash>/`.

Tools like [gh attestation verify](https://cli.github.com/manual/gh_attestation_verify)
can be used to verify the provenance of such files:

```
gh attestation verify --repo simolus3/sqlite3.dart <file path>
```

Finally, a Software Bill of Materials (SBOM) in the CycloneDX format is available for
all builds. For linked libraries, SBOMs describe packages and their version. For
the `sqlite3` package, dependencies include SQLite itself, SQLite3 Multiple Ciphers and
SQLCipher (with an OpenSSL dependency on some platforms).

SBOMs can be looked up through `gh attestation verify --predicate-type "https://cyclonedx.org/bom"`.
Note that SBOMs atteached to the `sqlite3` Dart package only cover native libraries, as
Dart dependencies should be reconstructed from pubspec locks.
