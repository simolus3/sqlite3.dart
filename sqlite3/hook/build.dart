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
        :final additionalExportedSymbols,
      ):
        final targetOS = input.config.code.targetOS;
        final toolchain = _Toolchain.forBuild(input.config.code);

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
            // Common build hardening options for the target toolchain.
            ...await toolchain.extraBuildFlags(
              input,
              defines,
              additionalExportedSymbols,
            ),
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

enum _Toolchain {
  msvc,
  gnuLike,
  apple,
  unknown;

  Iterable<String> _expectedSymbols(
    CompilerDefines defines,
    List<String> additionalExportedSymbols,
  ) sync* {
    bool isEnabled(String define) {
      return defines.flags.containsKey(define) && defines.flags[define] != '0';
    }

    for (final symbol in usedSqliteSymbols) {
      var available = true;
      if (symbol == 'sqlite3_column_table_name') {
        available = isEnabled('SQLITE_ENABLE_COLUMN_METADATA');
      } else if (symbol.startsWith('sqlite3_stmt_scanstatus_')) {
        available = isEnabled('SQLITE_ENABLE_STMT_SCANSTATUS');
      } else if (symbol.startsWith('sqlite3session_') ||
          symbol.startsWith('sqlite3changeset_')) {
        available =
            isEnabled('SQLITE_ENABLE_SESSION') &&
            isEnabled('SQLITE_ENABLE_PREUPDATE_HOOK');
      }

      if (available) yield symbol;
    }

    yield* additionalExportedSymbols;
  }

  Future<void> _makeDir(Uri dir) {
    return Directory.fromUri(dir).create(recursive: true);
  }

  /// Generates a linker script file hiding internal symbols.
  Future<String> _gnuLikeLinkerScript(
    Uri outputDirectory,
    CompilerDefines defines,
    List<String> additionalExportedSymbols,
  ) async {
    await _makeDir(outputDirectory);
    final linkerScript = outputDirectory.resolve('sqlite.map').toFilePath();
    await File(linkerScript).writeAsString('''
{
  global:
${_expectedSymbols(defines, additionalExportedSymbols).map((symbol) => '    $symbol;').join('\n')}
  local:
    *;
};
''');
    return linkerScript;
  }

  /// Generates a symbols list for Apple ld
  Future<String> _appleSymbolsFile(
    Uri outputDirectory,
    CompilerDefines defines,
    List<String> additionalExportedSymbols,
  ) async {
    await _makeDir(outputDirectory);
    final path = outputDirectory.resolve('sqlite.symbols').toFilePath();
    await File(path).writeAsString(
      _expectedSymbols(
        defines,
        additionalExportedSymbols,
      ).map((s) => '_$s').join('\n'),
    );

    return path;
  }

  /// Generates a module-definition file listing exports for MSVC.
  Future<String> _msvcDefFile(
    Uri outputDirectory,
    CompilerDefines defines,
    List<String> additionalExportedSymbols,
  ) async {
    await _makeDir(outputDirectory);
    final path = outputDirectory.resolve('sqlite3.def').toFilePath();
    await File(path).writeAsString(
      [
        'EXPORTS',
        ..._expectedSymbols(
          defines,
          additionalExportedSymbols,
        ).map((s) => '    $s'),
      ].join('\n'),
    );
    return path;
  }

  Future<List<String>> extraBuildFlags(
    BuildInput input,
    CompilerDefines defines,
    List<String> additionalExportedSymbols,
  ) async {
    final architecture = input.config.code.targetArchitecture;

    if (this == msvc) {
      return [
        // Control Flow Guard. When compiling and linking with a single cl
        // invocation, cl forwards this to the linker as well.
        '/guard:cf',
        '/Gy', // enable function-level linking
        '/Gw', // Package global data in COMDAT sections for optimization.
        // cl passes .def files to the linker as `/DEF:`.
        await _msvcDefFile(
          input.outputDirectory,
          defines,
          additionalExportedSymbols,
        ),
      ];
    } else if (this == unknown) {
      return const [];
    }

    final isGnuLike = this == gnuLike;

    return [
      if (isGnuLike) ...[
        // This avoids loading issues on Linux when SQLite is already loaded in
        // the process, and makes the ELF slightly faster to load. It's not
        // supported on Apple targets, but those use namespaces anyway.
        // See https://github.com/dart-lang/native/issues/2724 for details.
        '-Wl,-Bsymbolic',
        // Already the default for Apple toolchains
        '-Wl,--no-undefined',
        // Not applicable to Mach-O
        '-ffunction-sections',
        '-fdata-sections',
        '-Wl,--gc-sections',
        // Not needed on Apple platforms, where the stack is never executable
        // to begin with.
        // TODO: Check if we should also use -z,now, given that we already
        // have -Bsymbolic
        '-Wl,-z,relro,-z,noexecstack',
        // Not supported by clang on 32-bit ARM (it emits an unused argument
        // warning there), and ignored on Apple targets.
        if (architecture != Architecture.arm) '-fstack-clash-protection',
      ] else
        '-Wl,-dead_strip',

      '-fstack-protector-strong',
      '-D_FORTIFY_SOURCE=2',
      if (isGnuLike)
        '-Wl,--version-script=${await _gnuLikeLinkerScript(input.outputDirectory, defines, additionalExportedSymbols)}'
      else
        '-Wl,-exported_symbols_list,${await _appleSymbolsFile(input.outputDirectory, defines, additionalExportedSymbols)}',
      ...switch (architecture) {
        Architecture.x64 || Architecture.ia32 => ['-fcf-protection=full'],
        Architecture.arm64 => ['-mbranch-protection=standard'],
        _ => const <String>[],
      },
    ];
  }

  static _Toolchain forBuild(CodeConfig config) {
    return switch (config.targetOS) {
      .windows => .msvc,
      .android || .linux => .gnuLike,
      .iOS || .macOS => .apple,
      _ => .unknown,
    };
  }
}
