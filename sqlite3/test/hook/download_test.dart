@TestOn('vm')
library;

import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:sqlite3/src/hook/compile/description.dart';
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart' as d;

/// How the test server answers one request.
typedef _Answer = Future<void> Function(HttpRequest request);

/// Answers with [code] and an error page, as GitHub does.
_Answer _status(int code) => (request) async {
  request.response
    ..statusCode = code
    ..write('error page');
  await request.response.close();
};

/// Answers with a body that doesn't match the library's hash.
///
/// The test server can't serve the real library, so a download that reaches
/// this answer ends with a [StateError] instead of a file.
Future<void> _unexpectedHash(HttpRequest request) async {
  request.response.add([1, 2, 3]);
  await request.response.close();
}

/// Closes the connection without answering.
Future<void> _drop(HttpRequest request) async {
  final socket = await request.response.detachSocket(writeHeaders: false);
  socket.destroy();
}

/// Closes the connection partway through the body.
Future<void> _dropDuringBody(HttpRequest request) async {
  final socket = await request.response.detachSocket(writeHeaders: false);
  socket.write('HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nabc');
  await socket.flush();
  socket.destroy();
}

void main() {
  final retryDelay = PrecompiledBinary.downloadRetryDelay;
  late HttpServer server;
  late List<_Answer> answers;
  late int requests;

  setUp(() async {
    PrecompiledBinary.downloadRetryDelay = (_) => Duration.zero;
    requests = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      // A request the test didn't expect fails on the request count.
      final answer = requests < answers.length
          ? answers[requests]
          : _status(HttpStatus.notFound);
      requests++;
      answer(request);
    });
  });

  tearDown(() async {
    PrecompiledBinary.downloadRetryDelay = retryDelay;
    await server.close(force: true);
  });

  /// Downloads the library for Linux x64 from the test server, and returns the
  /// error the download failed with.
  Future<Object?> download() async {
    Object? error;
    await testBuildHook(
      userDefines: PackageUserDefines(
        workspacePubspec: PackageUserDefinesSource(
          defines: {
            'url_pattern':
                'http://${server.address.host}:${server.port}/\$FILENAME',
          },
          basePath: Uri.file(d.sandbox),
        ),
      ),
      mainMethod: (args) {
        return build(args, (input, output) async {
          final binary = SqliteBinary.forBuild(input) as PrecompiledBinary;
          final library = binary.resolveLibrary(input.config.code);
          try {
            await binary.downloadIntoOutputDirectoryShared(
              input,
              output,
              library,
            );
          } catch (e) {
            error = e;
          }
        });
      },
      check: (_, _) {},
      extensions: [
        CodeAssetExtension(
          targetArchitecture: Architecture.x64,
          targetOS: OS.linux,
          linkModePreference: LinkModePreference.dynamic,
        ),
      ],
    );
    return error;
  }

  test('retries a server error', () async {
    answers = [_status(503), _unexpectedHash];

    expect(await download(), isStateError);
    expect(requests, 2);
  });

  test('retries an expired GitHub download link', () async {
    answers = [_status(618), _unexpectedHash];

    expect(await download(), isStateError);
    expect(requests, 2);
  });

  test('retries a rate limit', () async {
    answers = [_status(HttpStatus.tooManyRequests), _unexpectedHash];

    expect(await download(), isStateError);
    expect(requests, 2);
  });

  test('retries a dropped connection', () async {
    answers = [_drop, _unexpectedHash];

    expect(await download(), isStateError);
    expect(requests, 2);
  });

  test('retries a connection closed partway through the file', () async {
    answers = [_dropDuringBody, _unexpectedHash];

    expect(await download(), isStateError);
    expect(requests, 2);
  });

  test('gives up on a connection closed partway through the file', () async {
    answers = [_dropDuringBody, _dropDuringBody, _dropDuringBody];

    expect(await download(), isA<HttpException>());
    expect(requests, 3);
  });

  test('reports the last status code after three attempts', () async {
    answers = [_status(502), _status(503), _status(504)];

    expect(
      await download(),
      isA<CouldNotDownloadException>().having(
        (e) => e.statusCode,
        'statusCode',
        504,
      ),
    );
    expect(requests, 3);
  });

  test('does not retry a missing file', () async {
    answers = [_status(HttpStatus.notFound)];

    expect(
      await download(),
      isA<CouldNotDownloadException>().having(
        (e) => e.statusCode,
        'statusCode',
        HttpStatus.notFound,
      ),
    );
    expect(requests, 1);
  });

  test('does not retry a file with an unexpected hash', () async {
    answers = [_unexpectedHash];

    expect(await download(), isStateError);
    expect(requests, 1);
  });
}
