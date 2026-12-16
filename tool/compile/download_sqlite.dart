import 'dart:io';

// Note: When updating these sources, also change
// sqlite3_wasm_build/src/CMakeLists.txt
const sqlitePath = 'sqlite-amalgamation-3550000';
const sqliteSource = 'https://sqlite.org/2026/$sqlitePath.zip';
const sqliteMultipleCiphersSource =
    'https://github.com/utelle/SQLite3MultipleCiphers/releases/download/v2.8.0/sqlite3mc-2.8.0-sqlite-3.54.1-amalgamation.zip';

const sqlcipher4Version = '4.22.0';
const sqlcipher5Version = '5.0.0-rc.1';

const tmpDir = 'tmp';

/// This runs as part of a GitHub actions workflow in this repository. It's not
/// really supposed to be used outside of that, but can be used to reproduce
/// what hooks are doing in the CI.
void main(List<String> args) async {
  if (await Directory(tmpDir).exists()) {
    await Directory(tmpDir).delete(recursive: true);
  }
  await Directory(tmpDir).create();

  await _downloadAndExtract(sqliteSource, 'sqlite3');
  await _downloadAndExtract(sqliteMultipleCiphersSource, 'sqlite3mc');
  await _downloadAndExtract(_sqlcipherSource(sqlcipher4Version), 'sqlcipher4');
  await _downloadAndExtract(_sqlcipherSource(sqlcipher5Version), 'sqlcipher5');

  if (await Directory('sqlite-src').exists()) {
    await Directory('sqlite-src').delete(recursive: true);
  }
  await Directory('sqlite-src').create();

  await Directory('sqlite-src/sqlite3mc').create();
  await File('$tmpDir/sqlite3mc_amalgamation.h')
      .copy('sqlite-src/sqlite3mc/sqlite3mc_amalgamation.h');
  await File('$tmpDir/sqlite3mc_amalgamation.c')
      .copy('sqlite-src/sqlite3mc/sqlite3mc_amalgamation.c');

  await Directory('sqlite-src/sqlite3').create();
  await File('$tmpDir/$sqlitePath/sqlite3.h')
      .copy('sqlite-src/sqlite3/sqlite3.h');
  await File('$tmpDir/$sqlitePath/sqlite3.c')
      .copy('sqlite-src/sqlite3/sqlite3.c');
  await File('$tmpDir/$sqlitePath/sqlite3ext.h')
      .copy('sqlite-src/sqlite3/sqlite3ext.h');

  await _buildSqlcipherAmalgamation(sqlcipher4Version, 'sqlcipher4');
  await _buildSqlcipherAmalgamation(sqlcipher5Version, 'sqlcipher5');
}

Future<void> _downloadAndExtract(String url, String filename) async {
  final forwardToken = switch (Platform.environment['GH_TOKEN']) {
    final token? when token.isNotEmpty && Uri.parse(url).host == 'github.com' =>
      '-H "Authorization: Bearer \$GH_TOKEN" ',
    _ => '',
  };

  await _run(
    'curl -fL $forwardToken$url --output $filename.zip',
    workingDirectory: tmpDir,
  );
  await _run('unzip $filename.zip', workingDirectory: tmpDir);
}

Future<void> _buildSqlcipherAmalgamation(String version, String name) async {
  final dir = Directory(tmpDir).uri.resolve('sqlcipher-$version').path;
  await _run('./configure', workingDirectory: dir);
  await _run('make sqlite3.c -j', workingDirectory: dir);

  await Directory('sqlite-src/$name').create();
  await File('$dir/sqlite3.c')
      .copy('sqlite-src/$name/sqlcipher_amalgamation.c');
}

Future<void> _run(String command, {String? workingDirectory}) async {
  print('Running $command');

  final proc = await Process.start(
    'sh',
    ['-c', command],
    mode: ProcessStartMode.inheritStdio,
    workingDirectory: workingDirectory,
  );
  final exitCode = await proc.exitCode;

  if (exitCode != 0) {
    exit(exitCode);
  }
}

String _sqlcipherSource(String version) {
  return 'https://github.com/sqlcipher/sqlcipher/archive/refs/tags/v$version.zip';
}
