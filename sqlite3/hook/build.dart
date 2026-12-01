import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';
import 'package:path/path.dart' as p;

import 'package:sqlite3/src/hook/compile/description.dart';
import 'package:sqlite3/src/hook/compile/used_symbols.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) {
      return;
    }

    final sqlite = SqliteBinary.forBuild(input);
    switch (sqlite) {
      case PrecompiledBinary():
        final library = sqlite.resolveLibrary(input.config.code);
        library.checkSupported();

        final downloaded = await sqlite.downloadIntoOutputDirectoryShared(
          input,
          output,
          library,
        );

        output.assets.code.add(
          CodeAsset(
            package: package,
            name: name,
            linkMode: DynamicLoadingBundled(),
            file: downloaded.uri,
          ),
        );
      case CompileSqlite(
        :final sourceFiles,
        :final defines,
        :final additionalIncludes,
        :final additionalFlags,
        :final additionalLibraryDirectories,
        :final additionalLibraries,
      ):
        final targetOS = input.config.code.targetOS;

        // On Linux and Android, enable -BSymbolic for slightly faster lookups
        // and to avoid issues when the process already has a copy of SQLite
        // (mainly an issue on Linux, where gtk depends on SQLite). For details,
        // see https://github.com/dart-lang/native/issues/2724.
        String? linkerScript;
        if (targetOS == OS.linux) {
          linkerScript = input.outputDirectory.resolve('sqlite.map').path;

          await File(linkerScript).writeAsString('''
{
  global:
${usedSqliteSymbols.map((symbol) => '    $symbol;').join('\n')}
  local:
    *;
};
''');
        }

        final library = CBuilder.library(
          name: 'sqlite3',
          packageName: 'sqlite3',
          assetName: name,
          sources: sourceFiles,
          includes: {
            for (final source in sourceFiles) p.dirname(source),
            ...additionalIncludes,
          }.toList(),
          defines: defines,
          flags: [
            if (targetOS case OS.android || OS.linux) ...[
              // This avoids loading issues on Linux, see comment above.
              '-Wl,-Bsymbolic',
              '-Wl,--no-undefined',
              '-ffunction-sections',
              '-fdata-sections',
              '-Wl,--gc-sections',
              '-fstack-protector-strong',
              '-D_FORTIFY_SOURCE=2',
              // TODO: Check if we should also use -z,now, given that we already
              // have -Bsymbolic
              '-Wl,-z,relro,-z,noexecstack',
              ...switch (input.config.code.targetArchitecture) {
                Architecture.x64 ||
                Architecture.ia32 => ['-fcf-protection=full'],
                Architecture.arm64 => ['-mbranch-protection=standard'],
                _ => const <String>[],
              },
            ],
            if (targetOS == OS.linux) ...[
              // And since we already have a designated list of symbols to
              // export, we might as well strip the rest.
              // TODO: Port this to other targets too.
              '-Wl,--version-script=$linkerScript',
              '-fstack-clash-protection',
            ],
            // Setting DT_SONAME makes loading the library faster
            // (https://github.com/simolus3/sqlite3.dart/issues/451).
            if (targetOS == OS.android) '-Wl,-soname,libsqlite3.so',
            if (targetOS case OS.iOS || OS.macOS) ...[
              '-headerpad_max_install_names',
              // clang would use the temporary directory passed by
              // native_toolchain_c otherwise. So this makes improves
              // reproducibility.
              '-install_name',
              '@rpath/libsqlite3.dylib',
            ],
            ...additionalFlags,
          ],
          libraryDirectories: [...additionalLibraryDirectories],
          libraries: [
            if (targetOS case OS.android || OS.linux) ...['m'],
            ...additionalLibraries,
          ],
        );

        await library.run(input: input, output: output);
      case ExternalSqliteBinary():
        output.assets.code.add(
          CodeAsset(
            package: package,
            name: name,
            linkMode: sqlite.resolveLinkMode(input),
          ),
        );
    }
  });
}

const package = 'sqlite3';
const name = 'src/ffi/libsqlite3.g.dart';
