@TestOn('vm')
library;

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/src/hook/asset_hashes.dart';
import 'package:sqlite3/src/hook/compile/description.dart';
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;

import '../../hook/build.dart' as hook;

void main() {
  test('system with custom name', () async {
    await testBuildHook(
      userDefines: PackageUserDefines(
        workspacePubspec: PackageUserDefinesSource(
          defines: {'source': 'system', 'name': 'sqlcipher'},
          basePath: Uri.file(d.sandbox),
        ),
      ),
      mainMethod: hook.main,
      check: (input, output) {
        expect(output.assets.code, [
          isA<CodeAsset>().having(
            (e) => e.linkMode,
            'linkMode',
            DynamicLoadingSystem(Uri.parse('sqlcipher.dll')),
          ),
        ]);
      },
      extensions: [
        CodeAssetExtension(
          targetArchitecture: Architecture.arm64,
          targetOS: OS.windows,
          linkModePreference: LinkModePreference.dynamic,
        ),
      ],
    );
  });

  test('system with path-like name', () async {
    expect(
      await systemLinkMode(OS.iOS, {
        'source': 'system',
        'name_ios': 'my_lib.framework/my_lib',
      }),
      DynamicLoadingSystem(Uri.parse('my_lib.framework/my_lib')),
    );
    expect(
      await systemLinkMode(OS.macOS, {
        'source': 'system',
        'name': '@rpath/libsqlcipher.dylib',
      }),
      DynamicLoadingSystem(Uri.parse('@rpath/libsqlcipher.dylib')),
    );
    // Plain names are still turned into platform-specific file names.
    expect(
      await systemLinkMode(OS.iOS, {'source': 'system', 'name': 'sqlcipher'}),
      DynamicLoadingSystem(Uri.parse('libsqlcipher.dylib')),
    );
  });

  test('os-specific source', () async {
    const defines = {
      'source': {'ios': 'system', 'default': 'sqlite3'},
    };

    expect(
      await resolveForOS(OS.iOS, defines, (_, binary) => binary),
      isA<LookupSystem>(),
    );
    expect(
      await resolveForOS(OS.macOS, defines, (_, binary) => binary),
      isA<PrecompiledFromGithubAssets>(),
    );
  });

  test('os-specific name', () async {
    const defines = {
      'source': 'system',
      'name': {'ios': 'my_lib.framework/my_lib', 'default': 'sqlcipher'},
    };

    expect(
      await systemLinkMode(OS.iOS, defines),
      DynamicLoadingSystem(Uri.parse('my_lib.framework/my_lib')),
    );
    expect(
      await systemLinkMode(OS.macOS, defines),
      DynamicLoadingSystem(Uri.parse('libsqlcipher.dylib')),
    );
  });

  test('map without entry for target os', () async {
    expect(
      await resolveForOS(OS.macOS, {
        'source': {'android': 'system'},
      }, (_, binary) => binary),
      isA<PrecompiledFromGithubAssets>(),
    );
    expect(
      await systemLinkMode(OS.macOS, {
        'source': 'system',
        'name': {'android': 'my_lib'},
      }),
      DynamicLoadingSystem(Uri.parse('libsqlite3.dylib')),
    );
  });

  test('resolves relative paths against the pubspec', () async {
    await testBuildHook(
      userDefines: PackageUserDefines(
        workspacePubspec: PackageUserDefinesSource(
          defines: {
            'source': 'source',
            'path': 'native/sqlite3.c',
            'additional_includes': ['native/include', '/absolute/include'],
            'additional_lib_directories': ['native/lib'],
          },
          basePath: Uri.file(p.join(d.sandbox, 'pubspec.yaml')),
        ),
      ),
      mainMethod: (args) {
        return build(args, (input, outputs) async {
          final config = SqliteBinary.forBuild(input) as CompileSqlite;

          expect(config.sourceFiles, [
            p.join(d.sandbox, 'native', 'sqlite3.c'),
          ]);
          expect(config.additionalIncludes, [
            p.join(d.sandbox, 'native', 'include'),
            '/absolute/include',
          ]);
          expect(config.additionalLibraryDirectories, [
            p.join(d.sandbox, 'native', 'lib'),
          ]);
        });
      },
      check: (_, _) {},
      extensions: [
        CodeAssetExtension(
          targetArchitecture: Architecture.arm64,
          targetOS: OS.macOS,
          linkModePreference: LinkModePreference.dynamic,
          macOS: MacOSCodeConfig(deploymentVersion: AppleVersion(13)),
        ),
      ],
    );
  });

  test('multiple source files', () async {
    await testBuildHook(
      userDefines: PackageUserDefines(
        workspacePubspec: PackageUserDefinesSource(
          defines: {
            'source': 'source',
            'path': ['native/sqlite3.c', 'native/extra.c'],
          },
          basePath: Uri.file(p.join(d.sandbox, 'pubspec.yaml')),
        ),
      ),
      mainMethod: (args) {
        return build(args, (input, outputs) async {
          final config = SqliteBinary.forBuild(input) as CompileSqlite;

          expect(config.sourceFiles, [
            p.join(d.sandbox, 'native', 'sqlite3.c'),
            p.join(d.sandbox, 'native', 'extra.c'),
          ]);
        });
      },
      check: (_, _) {},
      extensions: [
        CodeAssetExtension(
          targetArchitecture: Architecture.arm64,
          targetOS: OS.macOS,
          linkModePreference: LinkModePreference.dynamic,
          macOS: MacOSCodeConfig(deploymentVersion: AppleVersion(13)),
        ),
      ],
    );
  });

  test('additional exported symbols', () async {
    await testBuildHook(
      userDefines: PackageUserDefines(
        workspacePubspec: PackageUserDefinesSource(
          defines: {
            'source': 'source',
            'path': 'native/sqlite3.c',
            'additional_exported_symbols': [
              'my_init',
              'sqlite3_load_extension',
            ],
          },
          basePath: Uri.file(p.join(d.sandbox, 'pubspec.yaml')),
        ),
      ),
      mainMethod: (args) {
        return build(args, (input, outputs) async {
          final config = SqliteBinary.forBuild(input) as CompileSqlite;

          expect(config.additionalExportedSymbols, [
            'my_init',
            'sqlite3_load_extension',
          ]);
        });
      },
      check: (_, _) {},
      extensions: [
        CodeAssetExtension(
          targetArchitecture: Architecture.arm64,
          targetOS: OS.macOS,
          linkModePreference: LinkModePreference.dynamic,
          macOS: MacOSCodeConfig(deploymentVersion: AppleVersion(13)),
        ),
      ],
    );
  });

  group('per-OS defines', () {
    Future<CompilerDefines> definesFor(OS os, Object defines) {
      return resolveForOS(os, {
        'source': 'source',
        'path': 'sqlite3.c',
        'defines': defines,
      }, (_, binary) => (binary as CompileSqlite).defines);
    }

    const perOS = {
      'windows': ['SQLITE_WINDOWS_OPTION'],
      'ios': {
        'default_options': false,
        'defines': ['SQLITE_IOS_OPTION=1'],
      },
      'default': ['SQLITE_OTHER_OPTION'],
    };

    test('uses entry for target OS', () async {
      final windows = await definesFor(OS.windows, perOS);
      expect(windows, containsPair('SQLITE_WINDOWS_OPTION', null));
      expect(windows, containsPair('SQLITE_ENABLE_FTS5', null));
      expect(windows, isNot(contains('SQLITE_OTHER_OPTION')));

      expect(await definesFor(OS.iOS, perOS), {'SQLITE_IOS_OPTION': '1'});
    });

    test('falls back to default entry', () async {
      final macOS = await definesFor(OS.macOS, perOS);
      expect(macOS, containsPair('SQLITE_OTHER_OPTION', null));
      expect(macOS, isNot(contains('SQLITE_WINDOWS_OPTION')));
    });

    test('uses default options without matching entry', () async {
      expect(
        await definesFor(OS.linux, {
          'windows': ['SQLITE_WINDOWS_OPTION'],
        }),
        CompilerDefines.defaults(),
      );
    });

    test('keeps treating a map without OS keys as options', () async {
      expect(
        await definesFor(OS.linux, {
          'default_options': false,
          'defines': ['SQLITE_CUSTOM_OPTION=2'],
        }),
        {'SQLITE_CUSTOM_OPTION': '2'},
      );
    });

    test('rejects mixing OS keys with options', () async {
      await expectLater(
        definesFor(OS.linux, {
          'default_options': false,
          'windows': ['SQLITE_WINDOWS_OPTION'],
        }),
        throwsArgumentError,
      );
    });
  });

  test('can use custom download url', () async {
    await testBuildHook(
      mainMethod: (args) {
        return build(args, (input, outputs) async {
          final config =
              SqliteBinary.forBuild(input) as PrecompiledFromGithubAssets;

          expect(
            config.downloadUri('test.so').toString(),
            'https://github.com/simolus3/sqlite3.dart/releases/download/$releaseTag/test.so',
          );
        });
      },
      check: (_, _) {},
      extensions: [
        CodeAssetExtension(
          targetArchitecture: Architecture.arm64,
          targetOS: OS.linux,
          linkModePreference: LinkModePreference.dynamic,
        ),
      ],
    );

    await testBuildHook(
      userDefines: PackageUserDefines(
        workspacePubspec: PackageUserDefinesSource(
          defines: {
            'source': 'sqlcipher',
            'url_pattern':
                r'https://artifacts.example.org/$RELEASE_TAG/$FILENAME',
          },
          basePath: Uri.file(d.sandbox),
        ),
      ),
      mainMethod: (args) {
        return build(args, (input, outputs) async {
          final config =
              SqliteBinary.forBuild(input) as PrecompiledFromGithubAssets;

          expect(
            config.downloadUri('test.so').toString(),
            'https://artifacts.example.org/$releaseTag/test.so',
          );
        });
      },
      check: (_, _) {},
      extensions: [
        CodeAssetExtension(
          targetArchitecture: Architecture.arm64,
          targetOS: OS.linux,
          linkModePreference: LinkModePreference.dynamic,
        ),
      ],
    );
  });
}

/// Resolves the [SqliteBinary] for a build targeting [os] with [defines] as
/// user-defines and returns the result of [body].
Future<T> resolveForOS<T>(
  OS os,
  Map<String, Object?> defines,
  T Function(BuildInput input, SqliteBinary binary) body,
) async {
  late T result;
  await testBuildHook(
    userDefines: PackageUserDefines(
      workspacePubspec: PackageUserDefinesSource(
        defines: defines,
        basePath: Uri.file(d.sandbox),
      ),
    ),
    mainMethod: (args) {
      return build(args, (input, output) async {
        result = body(input, SqliteBinary.forBuild(input));
      });
    },
    check: (_, _) {},
    extensions: [
      CodeAssetExtension(
        targetArchitecture: Architecture.arm64,
        targetOS: os,
        linkModePreference: LinkModePreference.dynamic,
        iOS: os == OS.iOS
            ? IOSCodeConfig(
                targetSdk: IOSSdk.iPhoneOS,
                deploymentVersion: AppleVersion(13),
              )
            : null,
        macOS: os == OS.macOS
            ? MacOSCodeConfig(deploymentVersion: AppleVersion(13))
            : null,
      ),
    ],
  );
  return result;
}

Future<LinkMode> systemLinkMode(OS os, Map<String, Object?> defines) {
  return resolveForOS(
    os,
    defines,
    (input, binary) => (binary as LookupSystem).resolveLinkMode(input),
  );
}
