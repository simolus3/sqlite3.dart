## 0.9.10

- Expose VFS of a database in `CustomClientDatabaseRequest`.

## 0.9.9

- Add `DatabaseImplementation.preferrableMode` to sort implementations by quality.
- Allow including objects to transfer with custom requests.

## 0.9.8

- Add `WebSqlite.exportDatabase` to export contents of a persisted database
  without opening it.

## 0.9.7

- Fix integers outside the safe range of a JavaScript number (beyond 2^53) being
  rounded when sent to or read from a worker, or an in-context database, with
  dart2wasm: such values are now transferred as `BigInt`s and read back exactly.
- Remove worker timeout, report worker errors in feature detection.

# 0.9.6

- Improve contention handling in `opfsWithExternalLocksWorkaround` mode.

## 0.9.5

- Add `WorkerDatabase.close`, which can be used to customize how databases are
  closed in workers.

## 0.9.4

- For apps compiled with dart2wasm, preserve types of doubles that are exact
  integers (e.g. `3.0`) when binding parameters and reading results.

## 0.9.3

- Automatically flush pending IndexedDB writes after each write.

## 0.9.2

- Allow caching prepared statements via the `preparedStatementCacheSize` option on `WebSqlite.connect`.

## 0.9.1

- Avoid races when opening a database in multiple tabs causing OPFS to be reported as unsupported.
- Add `package:sqlite3_web/types.dart` import exposing types that can be
  imported on all platforms.

## 0.9.0

- __Breaking__: Add `WorkerEnvironment.close()` to close workers.
- Add `WebSqlite.close` to close dedicated workers opened for a web sqlite instance.

## 0.8.1

- Throw when new requests are made to a database closed remotely.

## 0.8.0

- Remove `stream_channel` dependency with custom implementation, slightly decreasing compiled size.
- __Breaking__: Use strings instead of URLs to reduce code size.
- __Breaking__: Custom Dart objects can no longer be serialized via `serializeParameters` and `serializeResultSet`.
  Only SQLite values are supported.
- __Breaking__: Remove `opfsAtomics` file system implementation. The new `opfsWithExternalLocksWorkaround` supports
  the same browsers while being faster and not requiring special headers.
- Fix raw file system writes not acquiring database locks.
- Optimize use of navigator locks to avoid acquiring them in single-tab scenarios.

## 0.7.1

- Fix internal mutex throwing when not given an abort signal.
- Fix internal mutex never aborting when given a signal that has already been aborted.

## 0.7.0

- __Breaking__: Introduce `CustomClientRequest` and `CustomClientDatabaseRequest` classes representing
  client requests. They expose an abort signal for requests and a way to interact with database locks.
- Add `LockToken? token` and `Future<void>? abortTrigger` parameters to `Database.customRequest`.

## 0.6.0

- Replace `worker` URI parameter with `WorkerConnector` interface. Use
  `WorkerConnector.defaultWorkers` to keep passing an URI.
- Refactor worker messages to use JS-interop objects directly instead of
  serializing Dart objects. This makes the package slightly more efficient.

## 0.5.0

- Use version 3 of `package:sqlite3`.

## 0.4.1

- Support older versions of `package:meta`.

## 0.4.0

- Remove `userVersion` and `setUserVersion`. Users should run the pragma statements manually.
- Add `requestLock`, which can be used to make multiple database calls in a locked context.
- Allow aborting requests.
- Add support for a new Web FS (OPFS) access mode based on `readwrite-unsafe`.

## 0.3.2

- Allow workers to send requests to clients. Previously, only the other
  direction was implemented.

## 0.3.1

- Fix hooks not being delivered to all databases.

## 0.3.0

- Allow passing data to worker when opening databases.
- Support `dart2wasm`.
- Serialize `SqliteException`s in workers.
- Serialize parameters and rows instead of using `jsify()` / `dartify()`.

## 0.2.2

- Recover from worker errors at startup.

## 0.2.1

- Add `WebSqlite.deleteDatabase` to delete databases.
- Support opening databases without workers.

## 0.2.0

- Make `FileSystem` implementation functional, add `FileSystem.flush()`.

## 0.1.3

- Support latest version of `package:web`.

## 0.1.2-wip

- Fix preferred databases not being sorted correctly.

## 0.1.1-wip

- Fix remote error after closing databases.

## 0.1.0-wip

- Initial WIP version.
