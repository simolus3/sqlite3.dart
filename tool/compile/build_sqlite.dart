import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:file/local.dart';
import 'package:hooks/hooks.dart';
import 'package:pool/pool.dart';
import 'package:path/path.dart' as p;

import '../../sqlite3/hook/build.dart' as hook;

final _limitConcurrency = Pool(Platform.numberOfProcessors);

/// Invokes `package:sqlite3` build hooks for multiple operating systems and
/// architectures, merging outputs into `sqlite3-compiled/`.
void main(List<String> args) async {
  Directory.current = Directory('sqlite3');

  var operatingSystems = args.expand((arg) {
    final os = OS.fromString(arg);
    if (os == .macOS) {
      return [OS.macOS, OS.iOS];
    } else {
      return [os];
    }
  }).toList();

  if (operatingSystems.isEmpty) {
    print('Usage: dart run tool/build_sqlite3.dart <operating systems...>');
    exit(1);
  }
  print('Compiling for $operatingSystems');

  const fs = LocalFileSystem();

  final outputDirectory = fs.currentDirectory.parent.childDirectory(
    'sqlite-compiled',
  );
  print('Compiling to ${outputDirectory.path}');

  if (await outputDirectory.exists()) {
    await outputDirectory.delete(recursive: true);
  }
  await outputDirectory.create();

  final buildTasks = <Future<void>>[];

  for (final mode in SqliteFork.values) {
    final sourcePath = fs.currentDirectory.parent
        .childDirectory('sqlite-src')
        .childDirectory(mode.directoryName)
        .childFile(mode.amalgamationFileName)
        .path;

    Future<void> buildAndCopy(
      OS os,
      Architecture architecture, {
      IOSCodeConfig? iOS,
      String? osNameOverride,
    }) async {
      final osName = osNameOverride ?? os.name;
      final isAppleTarget = os == OS.iOS || os == OS.macOS;
      CCompilerConfig? compilerConfig;

      if (isAppleTarget) {
        // Ensure we use an XCode toolchain to avoid issues when uploading apps
        // to AppStore connect.
        final xcode = Process.runSync('xcode-select', ['-p']);
        final [path] = const LineSplitter().convert(xcode.stdout);

        Uri tool(String name) {
          return Uri.file(
            p.join(path, 'Toolchains/XcodeDefault.xctoolchain/usr/bin/$name'),
          );
        }

        compilerConfig = CCompilerConfig(
          archiver: tool('ar'),
          compiler: tool('clang'),
          linker: tool('ld'),
        );
      }

      final additionalIncludes = <String>[];
      final additionalFlags = <String>[];
      final additionalLibDirectories = <String>[];
      final additionalLibraries = <String>[];

      if (mode case SqliteFork.sqlcipher4 || SqliteFork.sqlcipher5) {
        if (isAppleTarget && mode == .sqlcipher4) {
          // We configure SQLCipher to link CommonCrypt, this includes required
          // frameworks. CommonCrypt is no longer supported by SQLCipher 5.
          additionalFlags.addAll([
            '-framework',
            'Foundation',
            '-framework',
            'Security',
          ]);
        } else {
          final compiledOpenSslDirectory = fs.currentDirectory.parent
              .childDirectory('openssl-compiled')
              .childDirectory('$osName-${architecture.name}');

          final openSslIncludeDir = compiledOpenSslDirectory.childDirectory(
            'include',
          );
          additionalIncludes.add(openSslIncludeDir.path);

          final openSslStaticLibrary = compiledOpenSslDirectory
              .childDirectory(
                (os == OS.linux && architecture == Architecture.x64)
                    ? 'lib64'
                    : 'lib',
              )
              .childFile(
                os.staticlibFileName(
                  // OpenSSL builds include the lib prefix even on Windows, but
                  // staticlibFileName doesn't.
                  os == OS.windows ? 'libcrypto' : 'crypto',
                ),
              );

          if (os == OS.android) {
            additionalLibraries.add('log');
          }

          if (os == OS.windows) {
            additionalLibraries.addAll([
              p.withoutExtension(openSslStaticLibrary.path),
              'crypt32',
              'user32',
              'advapi32',
              'Ws2_32',
            ]);
          } else {
            additionalLibDirectories.add(openSslStaticLibrary.parent.path);
            additionalLibraries.add('crypto');
          }
        }
      }

      await testBuildHook(
        extensions: [
          CodeAssetExtension(
            cCompiler: compilerConfig,
            targetArchitecture: architecture,
            targetOS: os,
            linkModePreference: LinkModePreference.dynamic,
            iOS: iOS,
            macOS: os == OS.macOS
                ? MacOSCodeConfig(deploymentVersion: AppleVersion(13))
                : null,
            android: os == OS.android
                ? AndroidCodeConfig(targetNdkApi: 24)
                : null,
          ),
        ],
        linkingEnabled: true,
        mainMethod: hook.main,
        check: (_, output) async {
          final name = os.dylibFileName(
            '${mode.directoryName}.${architecture.name}.${osName}',
          );
          for (final file in output.assets.code) {
            await fs
                .file(file.file!)
                .copy(outputDirectory.childFile(name).path);
          }
        },
        userDefines: PackageUserDefines(
          workspacePubspec: PackageUserDefinesSource(
            defines: {
              'source': 'source',
              'path': p.relative(sourcePath, from: fs.currentDirectory.path),
              if (mode == .sqlite)
                // The encrypted builds don't support this.
                'defines': {
                  'defines': ['SQLITE_ENABLE_BATCH_ATOMIC_WRITE'],
                },
              if (mode case SqliteFork.sqlcipher4 || SqliteFork.sqlcipher5) ...{
                'additional_includes': additionalIncludes,
                'additional_flags': additionalFlags,
                'additional_lib_directories': additionalLibDirectories,
                'additional_libraries': additionalLibraries,
                'defines': {
                  'defines': [
                    // Minimum extra flags to build SQLCipher
                    'SQLITE_TEMP_STORE=2',
                    'SQLITE_EXTRA_INIT=sqlcipher_extra_init',
                    // https://github.com/sqlcipher/sqlcipher/issues/638#issuecomment-7351457928
                    'SQLITE_EXTRA_INIT_MUTEXED=sqlcipher_extra_init',
                    'SQLITE_EXTRA_SHUTDOWN=sqlcipher_extra_shutdown',
                    // Default flags from SQLCipher community builds to keep compatibility with the old sqlcipher_flutter_libs
                    // which was using SQLCipher Community binaries under the hood
                    // https://github.com/sqlcipher/sqlcipher-android/blob/7fab57af75039e5004b087086142b11a9d2a2380/sqlcipher/src/main/jni/sqlcipher/Android.mk#L9
                    'HAVE_USLEEP',
                    'SQLITE_USE_URI',
                    if (mode == .sqlcipher4) 'SQLITE_HAS_CODEC',
                    if (mode == .sqlcipher5) 'SQLITE_DIRECT_OVERFLOW_READ=0',
                    if (isAppleTarget && mode == .sqlcipher4)
                      'SQLCIPHER_CRYPTO_CC',
                  ],
                },
                // This is the folder where all the openssl compiled archs are located
                'openssl_compiled_root': p.relative(
                  fs.currentDirectory.parent
                      .childDirectory('openssl-compiled')
                      .path,
                  from: fs.currentDirectory.path,
                ),
              },
            },
            basePath: fs.currentDirectory.uri,
          ),
        ),
      );
    }

    void scheduleTask(Future<void> Function() task) {
      buildTasks.add(_limitConcurrency.withResource(task));
    }

    for (final os in operatingSystems) {
      for (final architecture in _osToAbis[os]!) {
        if (_skipBuild(os, architecture, mode)) continue;

        scheduleTask(
          () => buildAndCopy(
            os,
            architecture,
            iOS: IOSCodeConfig(
              targetSdk: IOSSdk.iPhoneOS,
              deploymentVersion: AppleVersion(12),
            ),
          ),
        );
      }

      if (os == OS.iOS) {
        // Also compile for iOS simulators
        final simulatorConfig = IOSCodeConfig(
          targetSdk: IOSSdk.iPhoneSimulator,
          deploymentVersion: AppleVersion(12),
        );

        scheduleTask(
          () => buildAndCopy(
            os,
            Architecture.arm64,
            iOS: simulatorConfig,
            osNameOverride: 'ios_sim',
          ),
        );
        scheduleTask(
          () => buildAndCopy(
            os,
            Architecture.x64,
            iOS: simulatorConfig,
            osNameOverride: 'ios_sim',
          ),
        );
      }
    }
  }

  await Future.wait(buildTasks, eagerError: true);
  print('Done building');
}

bool _skipBuild(OS targetOS, Architecture targetArch, SqliteFork type) {
  switch (type) {
    case SqliteFork.sqlite:
      // SQLite supports all architectures.
      return false;
    case SqliteFork.sqlite3mc:
      // Compiling sqlite3mc for x86 on Linux does not work.
      return targetOS == OS.linux && targetArch == Architecture.ia32;
    case SqliteFork.sqlcipher4:
    case SqliteFork.sqlcipher5:
      return false;
  }
}

enum SqliteFork {
  sqlite('sqlite3', 'sqlite3.c'),
  sqlite3mc('sqlite3mc', 'sqlite3mc_amalgamation.c'),
  sqlcipher4('sqlcipher4', 'sqlcipher_amalgamation.c'),
  sqlcipher5('sqlcipher5', 'sqlcipher_amalgamation.c');

  final String directoryName;
  final String amalgamationFileName;

  const SqliteFork(this.directoryName, this.amalgamationFileName);
}

final _osToAbis = {
  OS.linux: [
    Architecture.arm,
    Architecture.arm64,
    Architecture.ia32,
    Architecture.x64,
    Architecture.riscv64,
  ],
  OS.android: [
    Architecture.arm,
    Architecture.arm64,
    Architecture.ia32,
    Architecture.x64,
  ],
  OS.windows: [Architecture.arm64, Architecture.ia32, Architecture.x64],
  OS.macOS: [Architecture.arm64, Architecture.x64],
  OS.iOS: [
    Architecture.arm64,
    // Note: There's a special check to also compile simulator builds for x64
  ],
};
