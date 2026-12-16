import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';
import 'package:native_toolchain_c/src/native_toolchain/msvc.dart' as msvc;
import 'package:native_toolchain_c/src/tool/tool_resolver.dart';

/// Compiles static OpenSSL libraries.
///
/// To use this script:
///
///   1. Download an OpenSSL 4.x release to `openssl-src/`.
///   2. `dart tool/build_openssl.dart <linux | android | windows | apple>`.
///
/// Outputs are written to `openssl-compiled/<os>-<arch>/`. For iOS targets, we
/// also compile for `ios_sim`.
void main(List<String> args) async {
  final src = Directory('openssl-src');
  if (!await src.exists()) {
    print('Expected openssl-src to exist');
    exit(1);
  }

  final target = Directory('openssl-compiled');
  if (await target.exists()) {
    await target.delete(recursive: true);
  }
  await target.create(recursive: true);

  var hadFailure = false;

  for (final platform in args) {
    final List<_Target> targets;

    switch (platform) {
      case 'linux':
        targets = _linuxTargets;
      case 'android':
        targets = _androidTargets;
      case 'windows':
        targets = _windowsTargets;
      case 'apple':
        targets = _appleTargets;
      default:
        throw UnsupportedError(
          'Unsupported target OS, expected linux, windows, android or apple.',
        );
    }

    for (final buildTarget in targets) {
      try {
        await _buildOpenSSL(
          target: buildTarget,
          sharedOutputDirectory: target,
          openSslSrcDir: src,
        );
      } catch (e, s) {
        hadFailure = true;
        print('Build failed for ${buildTarget.directoryName}: $e');
        print(s);
      }
    }
  }

  if (hadFailure) exit(1);
}

Future<void> _buildOpenSSL({
  required _Target target,
  required Directory sharedOutputDirectory,
  required Directory openSslSrcDir,
}) async {
  final _Target(os: targetOS, architecture: targetArchitecture) = target;
  final tmp = await Directory.systemTemp.createTemp('compile-openssl');

  final outputDirectory = Directory.fromUri(
    sharedOutputDirectory.uri.resolve(target.directoryName),
  ).absolute;

  // We configure the project from a separate folder per ABI, to support parallel builds

  final openSslBuildDirPath = tmp.path;

  // Absolute path of the Configure program in the src folder
  final String configureProgramPath = openSslSrcDir.absolute.uri
      .resolve('Configure')
      .toFilePath();

  final configName = _resolveConfigName(target);

  final Map<String, String> extraEnv = {};
  if (targetOS == OS.android) {
    final String? ndkRoot = Platform.environment['ANDROID_NDK_ROOT'];

    if (ndkRoot == null) {
      throw Exception('Android NDK not found. Set ANDROID_NDK_ROOT');
    }

    final existingPath = Platform.environment['PATH'] ?? '';
    extraEnv['PATH'] =
        '$ndkRoot/toolchains/llvm/prebuilt/linux-x86_64/bin:$existingPath';
  }

  final extraConfigureArgs = <String>[
    '--prefix=${outputDirectory.path}',
    '--openssldir=${outputDirectory.path}',
    if (targetOS == OS.linux) ...[
      '-fPIC',
      '-ffunction-sections',
      '-fdata-sections',
      '-fvisibility=hidden',
      '-fstack-protector-strong',
      '-fstack-clash-protection',
      '-D_FORTIFY_SOURCE=2',
      ...switch (targetArchitecture) {
        Architecture.x64 || Architecture.ia32 => ['-fcf-protection=full'],
        Architecture.arm64 => ['-mbranch-protection=standard'],
        _ => const <String>[],
      },
      '--cross-compile-prefix=${_linuxCrossCompilePrefix(targetArchitecture)}',
    ],
    if (targetOS == OS.macOS || targetOS == OS.iOS) ...[
      '-fvisibility=hidden',
      // Keep in sync with deployment targets in build_sqlite.dart
      switch (target) {
        _Target(os: OS.macOS) => '-mmacosx-version-min=13.0',
        _Target(os: OS.iOS, iOSSimulator: true) =>
          '-mios-simulator-version-min=12.0',
        _ => '-miphoneos-version-min=12.0',
      },
    ],
  ];

  switch (OS.current) {
    case OS.windows:
      extraEnv.addAll(await _resolveWindowsBuildConfig(targetArchitecture));

      await _run(
        'perl',
        [
          configureProgramPath,
          configName,
          ..._configArgs,
          ...extraConfigureArgs,
        ],
        workingDirectory: openSslBuildDirPath,
        environment: extraEnv,
      );

      // Build static libraries
      await _run(
        'nmake',
        [],
        inShell: true,
        workingDirectory: openSslBuildDirPath,
        environment: extraEnv,
      );

      // Copy compiled libraries into output directory
      await _run(
        'nmake',
        ['install'],
        inShell: true,
        workingDirectory: openSslBuildDirPath,
        environment: extraEnv,
      );
    case OS.linux || OS.macOS:
      // run ./Configure with the target OS and architecture
      await _run(
        'perl',
        [
          configureProgramPath,
          configName,
          ..._configArgs,
          ...extraConfigureArgs,
        ],
        workingDirectory: openSslBuildDirPath,
        environment: extraEnv,
      );

      // Build static libraries
      await _run(
        'make',
        ['-j', '${Platform.numberOfProcessors}'],
        workingDirectory: openSslBuildDirPath,
        environment: extraEnv,
      );

      // Copy compiled libraries into output directory
      await _run(
        'make',
        ['install'],
        workingDirectory: openSslBuildDirPath,
        environment: extraEnv,
      );

    default:
      throw UnsupportedError('Unsupported host OS: ${OS.current}');
  }

  await tmp.delete(recursive: true);
}

Future<Map<String, String>> _resolveWindowsBuildConfig(
  Architecture arch,
) async {
  final vcvars = switch (arch) {
    Architecture.arm64 => msvc.vcvarsarm64,
    Architecture.ia32 => msvc.vcvars32,
    Architecture.x64 => msvc.vcvars64,
    _ => throw ArgumentError.value(arch),
  };

  final resolved = await vcvars.defaultResolver!.resolve(
    ToolResolvingContext(logger: null),
  );
  return await environmentFromBatchFile(resolved.first.uri);
}

Future<void> _run(
  String executable,
  List<String> args, {
  String? workingDirectory,
  Map<String, String>? environment,
  bool inShell = false,
}) async {
  final proc = await Process.start(
    executable,
    args,
    runInShell: inShell,
    mode: ProcessStartMode.inheritStdio,
    workingDirectory: workingDirectory,
    environment: environment,
  );
  final exitCode = await proc.exitCode;

  if (exitCode != 0) {
    throw ProcessException(
      executable,
      args,
      'Expected $executable ${args.join(' ')} to complete',
      exitCode,
    );
  }
}

String _resolveConfigName(_Target target) {
  final _Target(:os, :architecture) = target;

  if (os == OS.iOS) {
    return switch ((architecture, target.iOSSimulator)) {
      (Architecture.arm64, false) => 'ios64-xcrun',
      (Architecture.arm64, true) => 'iossimulator-arm64-xcrun',
      (Architecture.x64, true) => 'iossimulator-x86_64-xcrun',
      _ => throw UnsupportedError(
        'Unsupported target: ${target.directoryName}',
      ),
    };
  }

  return switch ((os, architecture)) {
    (OS.android, Architecture.arm) => 'android-arm',
    (OS.android, Architecture.arm64) => 'android-arm64',
    (OS.android, Architecture.ia32) => 'android-x86',
    (OS.android, Architecture.x64) => 'android-x86_64',
    (OS.android, Architecture.riscv64) => 'android-riscv64',
    (OS.linux, Architecture.arm) => 'linux-armv4',
    (OS.linux, Architecture.arm64) => 'linux-aarch64',
    (OS.linux, Architecture.ia32) => 'linux-x86',
    (OS.linux, Architecture.x64) => 'linux-x86_64',
    (OS.linux, Architecture.riscv64) => 'linux64-riscv64',
    (OS.windows, Architecture.arm64) => 'VC-WIN64-ARM',
    (OS.windows, Architecture.ia32) => 'VC-WIN32',
    (OS.windows, Architecture.x64) => 'VC-WIN64A',
    (OS.macOS, Architecture.arm64) => 'darwin64-arm64',
    (OS.macOS, Architecture.x64) => 'darwin64-x86_64',
    _ => throw UnsupportedError(
      'Unsupported target combination: ${os.name}-${architecture.name}',
    ),
  };
}

// Disable features we don't need for SQLCipher.
const _configArgs = [
  'no-shared',
  // TODO: Re-enable after https://github.com/openssl/openssl/issues/33386
  //'no-apps',
  'no-docs',
  'no-tests',
  'no-engine',
  'no-module',
  'no-ssl',
  'no-tls',
  'no-dtls',
  'no-comp',
  'no-legacy',
  'no-fips',
  'no-async',
  'no-aria',
  'no-bf',
  'no-blake2',
  'no-camellia',
  'no-cast',
  'no-chacha',
  'no-des',
  'no-dh',
  'no-dsa',
  'no-ec',
  'no-md4',
  'no-mdc2',
  'no-ocsp',
  'no-poly1305',
  'no-rc2',
  'no-rc4',
  'no-rc5',
  'no-rmd160',
  'no-seed',
  'no-siphash',
  'no-sm2',
  'no-sm3',
  'no-sm4',
  'no-srp',
  'no-ts',
  'no-whirlpool',
];

String _linuxCrossCompilePrefix(Architecture architecture) {
  return switch (architecture) {
    Architecture.arm => 'arm-linux-gnueabihf-',
    Architecture.arm64 => 'aarch64-linux-gnu-',
    Architecture.x64 => 'x86_64-linux-gnu-',
    Architecture.ia32 => 'i686-linux-gnu-',
    Architecture.riscv64 => 'riscv64-linux-gnu-',
    _ => throw ArgumentError('Unhandled architecture'),
  };
}

const _linuxTargets = [
  _Target(OS.linux, Architecture.arm),
  _Target(OS.linux, Architecture.arm64),
  _Target(OS.linux, Architecture.ia32),
  _Target(OS.linux, Architecture.x64),
  _Target(OS.linux, Architecture.riscv64),
];

const _androidTargets = [
  _Target(OS.android, Architecture.arm),
  _Target(OS.android, Architecture.arm64),
  _Target(OS.android, Architecture.ia32),
  _Target(OS.android, Architecture.x64),
];

const _windowsTargets = [
  _Target(OS.windows, Architecture.ia32),
  _Target(OS.windows, Architecture.x64),
  _Target(OS.windows, Architecture.arm64),
];

const _appleTargets = [
  _Target(OS.macOS, Architecture.arm64),
  _Target(OS.macOS, Architecture.x64),
  _Target(OS.iOS, Architecture.arm64),
  _Target(OS.iOS, Architecture.arm64, iOSSimulator: true),
  _Target(OS.iOS, Architecture.x64, iOSSimulator: true),
];

final class _Target {
  final OS os;
  final Architecture architecture;
  final bool iOSSimulator;

  const _Target(this.os, this.architecture, {this.iOSSimulator = false});

  String get directoryName {
    final osName = iOSSimulator ? 'ios_sim' : os.name;
    return '$osName-${architecture.name}';
  }
}
