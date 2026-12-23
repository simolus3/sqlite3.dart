@Tags(['ffi', 'require_built'])
library;

import 'dart:ffi';

import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite3/src/ffi/memory.dart';
import 'package:sqlite3/unstable/ffi_bindings.dart' as libsqlite3;
import 'package:test/test.dart';

/// Tests for functions that are only exposed through
/// `package:sqlite3/unstable/ffi_bindings.dart`.
void main() {
  const fullScanStep = 1; // SQLITE_STMTSTATUS_FULLSCAN_STEP
  const scanStatNLoop = 0; // SQLITE_SCANSTAT_NLOOP

  late Database database;

  setUp(() {
    database = sqlite3.openInMemory()
      ..execute('CREATE TABLE foo (a INTEGER);')
      ..execute('INSERT INTO foo VALUES (1), (2), (3);');
  });
  tearDown(() => database.close());

  test('sqlite3_sql', () {
    final stmt = database.prepare('SELECT a FROM foo WHERE a > ?');
    expect(
      libsqlite3.sqlite3_sql(stmt.handle.cast()).readString(),
      'SELECT a FROM foo WHERE a > ?',
    );
    stmt.close();
  });

  test('sqlite3_stmt_status', () {
    final stmt = database.prepare('SELECT a FROM foo');
    final handle = stmt.handle.cast<libsqlite3.sqlite3_stmt>();
    expect(libsqlite3.sqlite3_stmt_status(handle, fullScanStep, 0), 0);

    stmt.select();
    // Reading with resetFlg returns the old value and then clears it.
    expect(
      libsqlite3.sqlite3_stmt_status(handle, fullScanStep, 1),
      greaterThan(0),
    );
    expect(libsqlite3.sqlite3_stmt_status(handle, fullScanStep, 0), 0);
    stmt.close();
  });

  test('sqlite3_bind_pointer', () {
    final data = allocate<Int>();
    final type = Utf8Utils.allocateZeroTerminated('test');
    final destroyed = <int>[];
    final destructor =
        NativeCallable<Void Function(Pointer<Void>)>.isolateLocal(
          (Pointer<Void> ptr) => destroyed.add(ptr.address),
        );

    final stmt = database.prepare('SELECT ?');
    expect(
      libsqlite3.sqlite3_bind_pointer(
        stmt.handle.cast(),
        1,
        data.cast(),
        type,
        destructor.nativeFunction,
      ),
      SqlError.SQLITE_OK,
    );
    expect(destroyed, isEmpty);

    stmt.close();
    expect(destroyed, [data.address]);

    destructor.close();
    type.free();
    data.free();
  });

  test('sqlite3_stmt_scanstatus', () {
    if (!sqlite3.usedCompileOption('ENABLE_STMT_SCANSTATUS')) {
      markTestSkipped('Requires SQLITE_ENABLE_STMT_SCANSTATUS');
      return;
    }

    final stmt = database.prepare('SELECT a FROM foo');
    final handle = stmt.handle.cast<libsqlite3.sqlite3_stmt>();
    final out = allocate<Int64>();

    int loops() {
      expect(
        libsqlite3.sqlite3_stmt_scanstatus_v2(
          handle,
          0,
          scanStatNLoop,
          0,
          out.cast(),
        ),
        0,
      );
      return out.value;
    }

    stmt.select();
    expect(loops(), 1);

    libsqlite3.sqlite3_stmt_scanstatus_reset(handle);
    expect(loops(), 0);

    out.free();
    stmt.close();
  });
}
