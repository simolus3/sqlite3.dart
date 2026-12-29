@Tags(['ffi'])
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import '../common/prepared_statement.dart';

void main() {
  final version = sqlite3.version;
  final hasReturning = version.versionNumber > 3035000;

  testPreparedStatements(() => sqlite3, supportsReturning: hasReturning);

  test('can bind pointers', () {
    final db = sqlite3.openInMemory();
    var didFree = false;

    void destructor(Pointer<Void> _) {
      didFree = true;
    }

    final callable = NativeCallable<Void Function(Pointer<Void>)>.isolateLocal(
      destructor,
    )..keepIsolateAlive = false;

    using((alloc) {
      final type = 'dart'.toNativeUtf8(allocator: alloc);

      final stmt = db.prepare('SELECT ?');
      stmt.raw.bindPointer(1, type.cast(), type, callable.nativeFunction);
      stmt.close();
    });

    // We can't currently read bound pointers, but we can verify that SQLite ran
    // the destructor.
    expect(didFree, isTrue);
  });
}
