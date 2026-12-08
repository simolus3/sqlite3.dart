## 0.2.18-wip

- Add `ConnectionLease.interrupt()` and `ShareableAsyncConnection.interrupt()` to stop a statement already running on a leased connection. Unlike other operations on a pool connection, these may be called while another isolate is using it, and `ShareableAsyncConnection.interrupt()` works from any isolate.
- A statement stopped by an interrupt on its lease now fails with a `PoolAbortException` instead of a `SqliteException`. An interrupt from outside the pool still fails with a `SqliteException`.
- Statements interrupted while running are no longer kept in the prepared statement cache.

## 0.2.17

- Add `ShareableAsyncConnection` to safely share pool leases across isolates.

## 0.2.16

- Fix dangling references to existing pool connections when pool grows.
- Fix deadlock when a read is requested on a pool without any read connections.

## 0.2.15

- Fix pool corruption when an exclusive lease holding some read connections is aborted.

## 0.2.14

- Fix a double-free when `returnLease()` is called twice.

## 0.2.13

- Reset and cache (or close) prepared statements that fail while running in
  `PoolConnection.select` and `PoolConnection.execute` instead of leaking them.

## 0.2.12

- Make `SqliteConnectionPool.close()` return a future completing once outstanding
  requests were resolved.

## 0.2.11

- Support `code_assets` versions 2.x.

## 0.2.10

- Fix race condition when `ConnectionLease.notifyUpdates` is called on a
  read-only connection.

## 0.2.9

- Avoid `NativeCallable` to support platforms like GrapheneOS where `mprotect` is forbidden.

## 0.2.8

- Add `SqliteConnectionPool.addReaders` to add new read connections to a connection pool.
- Support single-connection pools without dedicated readers.

## 0.2.7

- Avoid caching `EXPLAIN` statements.

## 0.2.6

- Allow disabling builtin update hooks.
- Add `SqliteConnectionPool.dispatchUpdateNotification` to dispatch custom update notifications.

## 0.2.5

- Support `package:hooks` versions `2.x`.

## 0.2.4

- Fix `SqliteConnectionPool.updatedTables` emitting updates before a transaction has completed.

## 0.2.3

- Close read connections before write connection to clean up `-wal` and `-shm` files.
- Add `select` and `execute` helpers to `PoolConnection`.
- Add `PoolConnection.unsafePointer` and `PoolConnection.unsafeFromPointer`.

## 0.2.2

- Rollback transactions potentially left from killed isolates previously using a connection.

## 0.2.1

- Export the `PoolConnection` class.
- Fix errors in `openAsync` being unhandled.

## 0.2.0+1

- Add `SqliteConnectionPool.openAsync` to open pools asynchronously.
- Add `SqliteConnectionPool.updatedTables` to listen for table updates.
- Add `PoolConnections.preparedStatementCacheSize`. When set to a positive value, `execute` and `select` will cache used prepared statements.

## 0.1.1

- Migrate to automated publishing.

## 0.1.0

- Initial version.
