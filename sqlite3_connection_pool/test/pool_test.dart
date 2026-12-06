import 'dart:async';
import 'dart:isolate';

import 'package:async/async.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite3_connection_pool/sqlite3_connection_pool.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:test_descriptor/test_descriptor.dart';

void main() {
  SqliteConnectionPool testPool({
    int readConnections = 5,
    int preparedStatementCacheSize = 0,
    bool enableUpdateHooks = true,
  }) {
    final pool = createPool(
      directory: sandbox,
      readConnections: readConnections,
      preparedStatementCacheSize: preparedStatementCacheSize,
      enableUpdateHooks: enableUpdateHooks,
    );
    addTearDown(pool.close);
    return pool;
  }

  test('opening pools is synchronized', () async {
    const numIsolates = 100;
    final receiveControl = ReceivePort();
    var countOpened = 0;
    final allOpened = Completer();
    final closePorts = <SendPort>[];

    receiveControl.listen((message) {
      final (didOpen, receiveClose) = message as (bool, SendPort);
      if (didOpen) {
        countOpened++;
      }

      closePorts.add(receiveClose);
      if (closePorts.length == numIsolates) {
        allOpened.complete();
      }
    });

    // Spawn 100 isolates attempting to open the same pool.
    for (var i = 0; i < numIsolates; i++) {
      final notify = receiveControl.sendPort;
      _startIsolateForOpenTest(notify);
    }

    await allOpened.future;
    expect(countOpened, 1);
    for (final port in closePorts) {
      port.send(null);
    }
    receiveControl.close();
  });

  test('can open pool asynchronously', () async {
    final pool = await SqliteConnectionPool.openAsync(
      name: sandbox,
      openConnections: poolConnectionOpener(sandbox, 5, 0, true),
    );
    addTearDown(pool.close);

    await pool.execute('CREATE TABLE foo (bar TEXT) STRICT;');
    expect(await pool.readQuery('SELECT * FROM foo'), isEmpty);
  });

  test('can catch exceptions from async opening', () async {
    final path = p.join(sandbox, 'test.db');
    expectLater(
      SqliteConnectionPool.openAsync(
        name: path,
        openConnections: () => throw 'exception',
      ),
      throwsA('exception'),
    );
  });

  test('simple queries', () async {
    final pool = testPool();
    await pool.execute('CREATE TABLE foo (bar TEXT) STRICT;');
    expect(await pool.readQuery('SELECT * FROM foo'), isEmpty);

    await pool.execute('INSERT INTO foo DEFAULT VALUES;');
    expect(await pool.readQuery('SELECT * FROM foo'), hasLength(1));
  });

  test('does not allow concurrent writers', () async {
    final pool = testPool();

    final futures = <Future<void>>[];
    var writers = 0;
    for (var i = 0; i < 10_000; i++) {
      futures.add(
        Future(() async {
          final writer = await pool.writer();
          expect(writers += 1, 1);
          await pumpEventQueue(times: 5);
          expect(writers -= 1, 0);
          writer.returnLease();
        }),
      );
    }

    await Future.wait(futures);
  });

  test('returning a lease twice is a no-op', () async {
    final pool = testPool();
    final writer = await pool.writer();
    writer.returnLease();
    writer.returnLease();

    // The pool must still be usable.
    await pool.execute('CREATE TABLE foo (bar TEXT);');
  });

  test('allows concurrent readers', () async {
    final pool = testPool();
    {
      final exclusive = await pool.exclusiveAccess();
      await exclusive.writer.execute('CREATE TEMPORARY TABLE conn(id);');
      await exclusive.writer.execute('INSERT INTO conn VALUES (?)', ['writer']);

      for (final (i, reader) in exclusive.readers.indexed) {
        await reader.execute('CREATE TEMPORARY TABLE conn(id);');
        await reader.execute('INSERT INTO conn VALUES (?)', ['reader-$i']);
      }
      exclusive.close();
    }

    final futures = <Future<void>>[];

    final connectionDistribution = <String, int>{};
    for (var i = 0; i < 10_000; i++) {
      futures.add(
        Future(() async {
          final results = await pool.readQuery('SELECT id FROM conn');
          final id = results.single.columnAt(0) as String;
          connectionDistribution[id] = (connectionDistribution[id] ?? 0) + 1;
        }),
      );
    }

    await Future.wait(futures);
    expect(connectionDistribution['writer'], isNull);

    // Connections should be distributed somewhat evenly.
    expect(connectionDistribution.values.fold(0, (a, b) => a + b), 10_000);
    for (final amount in connectionDistribution.values) {
      expect(amount, lessThan(4000));
    }
  });

  group('close', () {
    test('waits for outstanding requests', () async {
      final pool = testPool();
      await pool.execute('CREATE TABLE t (x INTEGER)');

      final reader = await pool.reader();
      final close = pool.exclusiveAccess().then((access) {
        access.close();
        return pool.close();
      });

      // Requested while close() waits for exclusive access.
      final pending = pool.readQuery('SELECT 1');

      reader.returnLease();
      await close;
      await expectLater(pending, completes);
    });

    test('can abort outstanding requests', () async {
      final pool = testPool(readConnections: 1);
      final reader = await pool.reader();

      // Queued behind the only read connection, which we're holding.
      final pending = expectLater(
        pool.readQuery('SELECT 1'),
        throwsA(isA<PoolAbortException>()),
      );

      await pool.close(abortOutstandingRequests: true);
      await pending;

      reader.returnLease();
    });

    test('can abort outstanding requests on second close call', () async {
      final pool = testPool();
      await pool.execute('CREATE TABLE t (x INTEGER)');

      final reader = await pool.reader();
      final close = pool.exclusiveAccess().then((access) {
        access.close();
        return pool.close(abortOutstandingRequests: true);
      });

      // Requested while close() waits for exclusive access.
      final pending = expectLater(
        pool.readQuery('SELECT 1'),
        throwsA(isA<PoolAbortException>()),
      );

      pool.close();

      reader.returnLease();
      await close;
      await pending;
    });

    test('cannot use afterwards', () async {
      final pool = testPool();
      pool.close();

      expect(() => pool.writer(), throwsStateError);
      expect(() => pool.reader(), throwsStateError);
      expect(() => pool.exclusiveAccess(), throwsStateError);
      expect(() => pool.dispatchUpdateNotification([]), throwsStateError);
    });
  });

  test('autocommit', () async {
    final pool = testPool();
    final db = await pool.writer();
    expect(await db.autocommit, isTrue);
    await db.execute('CREATE TABLE foo (id INTEGER NOT NULL PRIMARY KEY);');

    await db.execute('BEGIN');
    expect(await db.autocommit, isFalse);
    expect(
      (await db.execute('INSERT INTO foo DEFAULT VALUES;')).autoCommit,
      isFalse,
    );
    await expectLater(
      () => db.execute('INSERT OR ROLLBACK INTO foo VALUES (1);'),
      throwsA(isA<SqliteException>()),
    );

    expect(await db.autocommit, isTrue);

    db.returnLease();
  });

  // status() requires SQLite 3.51.0, which older system libraries lack.
  test('closes statements failing while running', () async {
    final pool = testPool();
    final writer = await pool.writer();
    addTearDown(writer.returnLease);
    await writer.execute('CREATE TABLE foo (bar TEXT NOT NULL);');

    await writer.unsafeAccess((conn) {
      expect(
        () => conn.select('SELECT json(?)', ['{']),
        throwsA(isA<SqliteException>()),
      );
      expect(
        () => conn.execute('INSERT INTO foo VALUES (?)', [null]),
        throwsA(isA<SqliteException>()),
      );
      expect(conn.database.status(StatusParameter.statementUsed).current, 0);
    });
  }, tags: 'require_built');

  test('notifying on read connection does not interact with pool', () async {
    final pool = testPool();
    List<String>? update;

    pool.updatedTables.first.then((v) => update = v);

    final writer = await pool.writer();
    addTearDown(writer.returnLease);
    await writer.execute('CREATE TABLE foo (id INTEGER NOT NULL PRIMARY KEY);');
    await writer.execute('INSERt INTO foo DEFAULT VALUES');
    await pumpEventQueue();
    expect(update, isNull);

    final reader = await pool.reader();
    addTearDown(reader.returnLease);
    await reader.notifyUpdates();
    await pumpEventQueue();
    expect(update, isNull);

    await writer.notifyUpdates();
    await pumpEventQueue();
    expect(update, isNotNull);
  });

  test('can use single-connection pool', () async {
    final pool = testPool(readConnections: 0);

    final writer = await pool.writer();
    final readerFuture = pool.reader();

    writer.returnLease();
    final reader = await readerFuture;
    reader.returnLease();
  });

  group('can add additional readers', () {
    test('completes previous requests', () async {
      final pool = testPool(readConnections: 1);
      final originalRead = await pool.reader();
      final secondReadFuture = pool.reader();

      pool.addReaders([for (var i = 0; i < 10; i++) openDatabase(sandbox)]);
      final secondRead = await secondReadFuture;

      originalRead.returnLease();
      secondRead.returnLease();

      final exclusive = await pool.exclusiveAccess();
      expect(exclusive.readers, hasLength(11));
      exclusive.close();
    });

    test('while readers wait on a writer', () async {
      // Note: This essentially tests an implementation detail, we just want it
      // to not deadlock. Allowing readers to obtain the write connection in any
      // state (when all readers are busy) would be valid too.

      final pool = testPool(readConnections: 0);
      final w1 = await pool.writer();
      final r1f = pool.reader();
      final r2f = pool.reader();
      final w2f = pool.writer();

      pool.addReaders([openDatabase(sandbox)]);
      var hasr3 = false;
      final r3f = pool.reader().whenComplete(() => hasr3 = true);
      final r1 = await r1f;
      w1.returnLease();
      // r2f was added to the write queue since there was no read connection, so
      // it must be able to return in this state.
      final r2 = await r2f;

      r2.returnLease(); // unblocks w2f
      final w2 = await w2f;
      w2.returnLease();

      // The third read request is added with a read connection in the pool, so
      // it doesn't acquire the (idle) write connection.
      await pumpEventQueue();
      expect(hasr3, isFalse);

      r1.returnLease();
      final r3 = await r3f;

      r3.returnLease();
    });

    test('can use write connection for reads', () async {
      final pool = testPool(readConnections: 0);
      // Pool has no readers, this should still resolve (to the writer).
      final originalReader = await pool.reader();

      // Which means there can't be a concurrent write.
      var hasWriter = false;
      final originalWriterFuture = pool.writer().whenComplete(
        () => hasWriter = true,
      );
      expect(hasWriter, isFalse);
      await pumpEventQueue();
      expect(hasWriter, isFalse);

      originalReader.returnLease();
      final originalWriter = await originalWriterFuture;
      expect(hasWriter, isTrue);

      // This read request can resolve to the writer (which is currently locked)
      // or a reader.
      final secondReaderFuture = pool.reader();
      pool.addReaders([openDatabase(sandbox)]);
      final secondReader = await secondReaderFuture;

      // At this stage, because there is a read connection in the pool,
      // subsequent read requests must go to a read connection.
      var hasThirdReader = false;
      final thirdReaderFuture = pool.reader().whenComplete(
        () => hasThirdReader = true,
      );
      originalWriter.returnLease();
      await pumpEventQueue();
      expect(hasThirdReader, isFalse);

      secondReader.returnLease();
      final thirdReader = await thirdReaderFuture;
      expect(hasThirdReader, isTrue);
      thirdReader.returnLease();
    });
  });

  group('updates stream', () {
    test('emits updates', () async {
      final pool = testPool();
      final updates = StreamQueue(pool.updatedTables);

      await pool.execute('CREATE TABLE foo (id INTEGER NOT NULL PRIMARY KEY)');
      await pool.execute('INSERT INTO foo DEFAULT VALUES;');
      await expectLater(updates, emits(['foo']));
    });

    test('can disable builtin update tracking', () async {
      final pool = testPool(enableUpdateHooks: false);
      final updates = StreamQueue(pool.updatedTables);

      expect(updates, neverEmits(anything));
      await pool.execute('CREATE TABLE foo (id INTEGER NOT NULL PRIMARY KEY)');
      await pool.execute('INSERT INTO foo DEFAULT VALUES;');
      await pumpEventQueue();
      pool.close();
    });

    test('custom update notification', () async {
      void Function() notificationSender(String name) {
        return () {
          final pool = SqliteConnectionPool.open(
            name: name,
            openConnections: () => throw StateError('should already be open'),
          );
          pool.dispatchUpdateNotification(['baz']);
          pool.close();
        };
      }

      final pool = testPool();
      final updates = StreamQueue(pool.updatedTables);
      pool.dispatchUpdateNotification(['foo', 'bar']);
      await expectLater(updates, emits(['foo', 'bar']));

      await Isolate.run(notificationSender(pool.name));
      await expectLater(updates, emits(['baz']));

      pool.close();
      expect(() => pool.dispatchUpdateNotification([]), throwsStateError);
    });

    test('emits updates for isolate write', () async {
      final pool = testPool();
      final updates = StreamQueue(pool.updatedTables);
      await pool.execute('CREATE TABLE foo (id INTEGER NOT NULL PRIMARY KEY)');
      final name = pool.name;

      await Isolate.run(() async {
        final pool = SqliteConnectionPool.open(
          name: name,
          openConnections: () => throw StateError('should already be open'),
        );
        await pool.execute('INSERT INTO foo DEFAULT VALUES;');
      });

      await expectLater(updates, emits(['foo']));
    });

    test('does not emit update after rollback', () async {
      final pool = testPool();
      final updates = StreamQueue(pool.updatedTables);
      await pool.execute('CREATE TABLE foo (id INTEGER NOT NULL PRIMARY KEY)');
      await pool.execute('CREATE TABLE bar (id INTEGER NOT NULL PRIMARY KEY)');

      await pool.execute('BEGIN; INSERT INTO foo DEFAULT VALUES; ROLLBACK;');
      await pool.execute('INSERT INTO bar DEFAULT VALUES;');

      await expectLater(updates, emits(['bar']));
    });

    test('waits for returned connection before emitting', () async {
      final pool = testPool();
      await pool.execute('CREATE TABLE foo (id INTEGER NOT NULL PRIMARY KEY)');
      var hadEvent = false;
      final event = pool.updatedTables.first.whenComplete(
        () => hadEvent = true,
      );

      final writer = await pool.writer();
      await writer.execute('INSERT INTO foo DEFAULT VALUES');
      expect(hadEvent, isFalse);
      await pumpEventQueue();
      expect(hadEvent, isFalse);

      writer.returnLease();
      await event;
      expect(hadEvent, isTrue);
    });

    test('can manually emit during write', () async {
      final pool = testPool();
      await pool.execute('CREATE TABLE foo (id INTEGER NOT NULL PRIMARY KEY)');

      final events = StreamQueue(pool.updatedTables);

      final writer = await pool.writer();
      final firstEvent = events.next;
      await writer.execute('INSERT INTO foo DEFAULT VALUES');
      await writer.notifyUpdates();
      await firstEvent;

      final nextEvent = events.next;
      await writer.execute('INSERT INTO foo DEFAULT VALUES');
      writer.returnLease();
      await nextEvent;
    });
  });

  group('prepared statement cache', () {
    test('can cache statements', () async {
      final pool = testPool(preparedStatementCacheSize: 16);
      final writer = await pool.writer();

      for (var i = 0; i < 16; i++) {
        await writer.select('SELECT $i');
      }

      await writer.unsafeAccess((connection) {
        for (var i = 0; i < 16; i++) {
          final statement = connection.lookupCachedStatement('SELECT $i');
          expect(statement, isNotNull, reason: 'Should lookup $i');
          expect(statement!.select(), [
            {'$i': i},
          ]);
        }
      });

      // Prepare more statements replacing existing ones.
      for (var i = 0; i < 16; i++) {
        await writer.select('SELECT $i AS another');
      }

      await writer.unsafeAccess((connection) {
        for (var i = 0; i < 16; i++) {
          expect(connection.lookupCachedStatement('SELECT $i'), isNull);
        }
      });

      writer.returnLease();
    });

    test('does not cache EXPLAIN statements', () async {
      final pool = testPool(preparedStatementCacheSize: 16);
      final writer = await pool.writer();

      await writer.execute(
        'create table test(id integer primary key, description text)',
      );
      await writer.execute('create index i1 on test(description)');
      final (firstPlan, _) = await writer.select(
        'explain query plan select * from test where description = ?',
        ['test'],
      );
      expect(firstPlan.single['detail'], contains('USING COVERING INDEX i1'));

      await writer.execute('drop index i1');
      final (secondPlan, _) = await writer.select(
        'explain query plan select * from test where description = ?',
        ['test'],
      );
      expect(
        secondPlan.single['detail'],
        isNot(contains('USING COVERING INDEX i1')),
      );
      writer.returnLease();
    });
  });

  group('shared connection', () {
    test('before return', () async {
      final pool = testPool();
      final reader = await pool.reader();
      await reader.unsafeAccess((_) async {
        final shared = reader.shareableConnection;
        final clone = shared.obtainConnection();
        expect(clone, isNotNull);
        clone!.returnLease();
      });

      reader.returnLease();
    });

    test('after return', () async {
      final pool = testPool();
      final reader = await pool.reader();

      final shared = reader.shareableConnection;
      reader.returnLease();
      expect(shared.obtainConnection(), isNull);

      expect(() => reader.shareableConnection, throwsStateError);
    });
  });

  group('aborting request', () {
    test('writer abort', () async {
      final pool = testPool();
      final firstWriteDone = Completer();

      pool.writer().then((writer) async {
        await firstWriteDone.future;
        writer.returnLease();
      });

      final shouldThrow = pool.writer(abortSignal: Future.value());
      var secondLockGranted = false;
      pool.writer().then((writer) {
        secondLockGranted = true;
        writer.returnLease();
      });

      await expectLater(shouldThrow, throwsA(isA<PoolAbortException>()));

      await pumpEventQueue();
      expect(secondLockGranted, false);

      firstWriteDone.complete();
      await pumpEventQueue();
      expect(secondLockGranted, true);
    });

    test('reader abort', () async {
      final pool = testPool(readConnections: 1);

      final firstReadDone = Completer();
      pool.reader().then((reader) async {
        await firstReadDone.future;
        reader.returnLease();
      });

      final shouldThrow = pool.reader(abortSignal: Future.value());
      var secondReadGranted = false;
      pool.reader().then((reader) {
        secondReadGranted = true;
        reader.returnLease();
      });

      await expectLater(shouldThrow, throwsA(isA<PoolAbortException>()));

      // Aborting the request should not grant the subsequent waiter the mutex.
      await pumpEventQueue();
      expect(secondReadGranted, false);

      firstReadDone.complete();
      await pumpEventQueue();
      expect(secondReadGranted, true);
    });

    test('exclusive', () async {
      final pool = testPool(readConnections: 2);

      final firstReadDone = Completer();
      pool.reader().then((reader) async {
        await firstReadDone.future;
        reader.returnLease();
      });
      await pumpEventQueue();

      final exclusive = pool.exclusiveAccess(abortSignal: Future(() {}));
      await expectLater(exclusive, throwsA(isA<PoolAbortException>()));

      // The exclusive request should have obtained (and released) the writer
      // and one reader.
      final writer = await pool.writer();
      final secondReader = await pool.reader();

      // The second reader should still be locked.
      await expectLater(
        pool.reader(abortSignal: Future(() {})),
        throwsA(isA<PoolAbortException>()),
      );

      writer.returnLease();
      secondReader.returnLease();
      firstReadDone.complete();
    });

    test('interrupts a statement that is already running', () async {
      final pool = testPool(readConnections: 1);
      final reader = await pool.reader();

      // Runs on a separate isolate, so this one stays free to interrupt while
      // the statement sits in sqlite3_step.
      final running = reader.unsafeAccessOnIsolate(
        (conn) => conn.select(
          'WITH RECURSIVE c(x) AS ('
          '  VALUES(1) UNION ALL SELECT x + 1 FROM c WHERE x < 1000000000'
          ') SELECT count(*) FROM c',
        ),
      );

      // Give the isolate time to start stepping.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      reader.interrupt();

      // SQLite fails the running statement with SQLITE_INTERRUPT, but callers
      // see the same exception as an interrupt between statements.
      await expectLater(running, throwsA(isA<PoolAbortException>()));
      reader.returnLease();
    });

    test('an interrupt from outside the pool stays a SqliteException', () async {
      // Only an abort on the lease is reported as a `PoolAbortException`. An
      // interrupt someone issues on the raw handle is a regular failure.
      final pool = testPool(readConnections: 1);
      final reader = await pool.reader();

      final running = reader.unsafeAccessOnIsolate(
        (conn) => conn.select(
          'WITH RECURSIVE c(x) AS ('
          '  VALUES(1) UNION ALL SELECT x + 1 FROM c WHERE x < 1000000000'
          ') SELECT count(*) FROM c',
        ),
      );

      await Future<void>.delayed(const Duration(milliseconds: 500));
      reader.unsafeRawConnection.database.interrupt();

      await expectLater(
        running,
        throwsA(
          isA<SqliteException>().having(
            (e) => e.resultCode,
            'resultCode',
            SqlError.SQLITE_INTERRUPT,
          ),
        ),
      );
      reader.returnLease();
    });

    test('interrupt is noticed by a statement that still needs compiling', () async {
      // The flag is checked before compiling and again before stepping, since
      // SQLite discards an interrupt that arrives before a statement's first
      // step.
      final pool = testPool(readConnections: 1);
      final reader = await pool.reader();
      reader.interrupt();

      await expectLater(
        reader.unsafeAccess((conn) => conn.select('SELECT ?', [1])),
        throwsA(isA<PoolAbortException>()),
      );
      await expectLater(
        reader.unsafeAccess((conn) => conn.execute('SELECT ?', [1])),
        throwsA(isA<PoolAbortException>()),
      );
      reader.returnLease();
    });

    test('an interrupted statement does not stay in the cache', () async {
      // Same SQL text both times, so the cached statement is reused. The bound
      // decides whether it finishes instantly or runs long enough to interrupt.
      const sql =
          'WITH RECURSIVE c(x) AS ('
          '  VALUES(1) UNION ALL SELECT x + 1 FROM c WHERE x < ?'
          ') SELECT count(*) FROM c';
      final pool = testPool(readConnections: 1, preparedStatementCacheSize: 16);

      final first = await pool.reader();
      await first.unsafeAccess((conn) {
        conn.select(sql, [10]);
        expect(conn.lookupCachedStatement(sql), isNotNull, reason: 'cached');
      });
      first.returnLease();

      final second = await pool.reader();
      final running = second.unsafeAccessOnIsolate(
        (conn) => conn.select(sql, [1000000000]).length,
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      second.interrupt();
      await expectLater(running, throwsA(isA<PoolAbortException>()));

      // Read through the raw connection: the lease stays interrupted until it
      // is returned, so anything going through `unsafeAccess` would throw.
      expect(
        second.unsafeRawConnection.lookupCachedStatement(sql),
        isNull,
        reason: 'the interrupted statement must have been dropped',
      );
      second.returnLease();

      // The pool is still usable and caches the statement again.
      final third = await pool.reader();
      await third.unsafeAccess((conn) {
        expect(conn.select(sql, [10]).single.values.single, 10);
        expect(conn.lookupCachedStatement(sql), isNotNull);
      });
      third.returnLease();
    });

    test('interrupting a returned lease is a no-op', () async {
      final pool = testPool(readConnections: 1);
      final first = await pool.reader();
      first.returnLease();

      final second = await pool.reader();
      // The connection belongs to the second lease now, so this must not
      // interrupt it.
      first.interrupt();

      expect(await second.unsafeAccess((conn) => conn.select('SELECT 1')), [
        {'1': 1},
      ]);
      second.returnLease();
    });

    test('a shared connection interrupts from another isolate', () async {
      final pool = testPool(readConnections: 1);
      final reader = await pool.reader();
      final shared = reader.shareableConnection;

      final running = reader.unsafeAccessOnIsolate(
        (conn) => conn.select(
          'WITH RECURSIVE c(x) AS ('
          '  VALUES(1) UNION ALL SELECT x + 1 FROM c WHERE x < 1000000000'
          ') SELECT count(*) FROM c',
        ),
      );

      await Future<void>.delayed(const Duration(milliseconds: 500));
      await Isolate.run(shared.interrupt);

      await expectLater(running, throwsA(isA<PoolAbortException>()));
      reader.returnLease();
    });

    test('interrupting a shared connection after return is a no-op', () async {
      final pool = testPool(readConnections: 1);
      final first = await pool.reader();
      final shared = first.shareableConnection;
      first.returnLease();

      final second = await pool.reader();
      shared.interrupt();

      expect(await second.unsafeAccess((conn) => conn.select('SELECT 1')), [
        {'1': 1},
      ]);
      second.returnLease();
    });

    test('interrupting a lease does not affect the next one', () async {
      final pool = testPool(readConnections: 1);
      final first = await pool.reader();

      first.interrupt();
      await expectLater(
        first.unsafeAccess((conn) => conn.select('SELECT 1')),
        throwsA(isA<PoolAbortException>()),
      );
      first.returnLease();

      final second = await pool.reader();
      expect(await second.unsafeAccess((conn) => conn.select('SELECT 1')), [
        {'1': 1},
      ]);
      second.returnLease();
    });

  });

  group('rolls back transactions', () {
    Future<void> leaveInTransaction(
      SqliteConnectionPool pool, {
      required bool write,
    }) async {
      final port = ReceivePort();
      final name = pool.name;
      Isolate.spawn((SendPort port) async {
        final pool = SqliteConnectionPool.open(
          name: name,
          openConnections: () => throw 'already open',
        );
        final connection = await (write ? pool.writer() : pool.reader());
        connection.unsafeAccess((conn) {
          conn.database.execute('BEGIN');
          if (write) {
            conn.database.execute('INSERT INTO users VALUES (?)', ['exit']);
          }
        });

        // the connection is in a transaction at this point. Let's say we don't
        // have a chance to commit.
        Isolate.exit(port, 'done');
      }, port.sendPort);

      await port.first;
    }

    test('write connection', () async {
      final pool = testPool();
      await pool.execute('CREATE TABLE users (name TEXT);');

      await leaveInTransaction(pool, write: true);

      // Even though the connection was left in a transaction, it should be
      // rolled back once we receive it.
      final conn = await pool.writer();
      expect(conn.unsafeRawConnection.database.autocommit, isTrue);
      expect((await conn.select('SELECT * FROM users')).$1, isEmpty);
      conn.returnLease();
    });

    test('read connection', () async {
      final pool = testPool(readConnections: 1);
      await leaveInTransaction(pool, write: false);

      final conn = await pool.reader();
      expect(conn.unsafeRawConnection.database.autocommit, isTrue);
      conn.returnLease();
    });

    test('exclusive access', () async {
      final pool = testPool(readConnections: 1);
      await leaveInTransaction(pool, write: true);
      await leaveInTransaction(pool, write: false);

      final exclusive = await pool.exclusiveAccess();
      expect(exclusive.writer.unsafeRawConnection.database.autocommit, isTrue);
      for (final reader in exclusive.readers) {
        expect(reader.unsafeRawConnection.database.autocommit, isTrue);
      }
      exclusive.close();
    });
  });

  group('cannot use database after returning lease', () {
    test('read', () async {
      final pool = testPool();
      final reader = await pool.reader();
      reader.returnLease();

      expect(reader.select('SELECT 1'), throwsStateError);
      expect(
        () => reader.unsafeRawConnection.database.select('SELECT 1'),
        throwsStateError,
      );
    });

    test('write', () async {
      final pool = testPool();
      final writer = await pool.writer();
      writer.returnLease();

      await pumpEventQueue(times: 1);
      expect(writer.select('SELECT 1'), throwsStateError);
      expect(
        () => writer.unsafeRawConnection.database.select('SELECT 1'),
        throwsStateError,
      );
    });

    test('exclusive', () async {
      final pool = testPool();
      final exclusive = await pool.exclusiveAccess();
      exclusive.close();

      expect(exclusive.writer.select('SELECT 1'), throwsStateError);
      for (final reader in exclusive.readers) {
        expect(reader.select('SELECT 1'), throwsStateError);
      }
    });
  });
}

SqliteConnectionPool createPool({
  required String directory,
  int readConnections = 5,
  int preparedStatementCacheSize = 0,
  bool enableUpdateHooks = true,
}) {
  return SqliteConnectionPool.open(
    name: directory,
    openConnections: poolConnectionOpener(
      directory,
      readConnections,
      preparedStatementCacheSize,
      enableUpdateHooks,
    ),
  );
}

PoolConnections Function() poolConnectionOpener(
  String directory,
  int readConnections,
  int preparedStatementCacheSize,
  bool enableUpdateHooks,
) {
  return () => PoolConnections(
    openDatabase(directory),
    [for (var i = 0; i < readConnections; i++) openDatabase(directory)],
    preparedStatementCacheSize: preparedStatementCacheSize,
    enableNativeUpdateHooks: enableUpdateHooks,
  );
}

Database openDatabase(String directory) {
  return sqlite3.open(p.join(directory, 'test.db'))
    ..execute('pragma journal_mode = wal;');
}

void _startIsolateForOpenTest(SendPort notify) {
  Isolate.run(() async {
    var didOpenConnections = false;
    final receiveCloseInstruction = ReceivePort();

    final pool = SqliteConnectionPool.open(
      name: 'pool',
      openConnections: () {
        didOpenConnections = true;
        return PoolConnections(sqlite3.openInMemory(), []);
      },
    );

    notify.send((didOpenConnections, receiveCloseInstruction.sendPort));

    await receiveCloseInstruction.first;
    pool.close();
  });
}
