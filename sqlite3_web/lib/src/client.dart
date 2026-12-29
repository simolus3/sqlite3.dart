import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:sqlite3/wasm.dart' hide WorkerOptions;
// ignore: implementation_imports
import 'package:sqlite3/src/wasm/js_interop.dart' show ReadBlob;
import 'package:web/web.dart'
    hide Response, Request, FileSystem, Notification, Lock;

import 'locks.dart';
import 'types.dart';
import 'channel.dart';
import 'database.dart';
import 'protocol.dart';
import 'shared.dart';
import 'worker/connector.dart';

final class _CommitOrRollbackStream {
  StreamSubscription<Notification>? workerSubscription;
  final StreamController<void> controller = StreamController.broadcast();
}

final class RemoteDatabase implements Database {
  final WorkerConnection connection;
  final int databaseId;
  final Completer<Object?> _isClosed = Completer();

  StreamSubscription<Notification>? _updateNotificationSubscription;
  final StreamController<SqliteUpdate> _updates = StreamController.broadcast();

  final _CommitOrRollbackStream _commits = _CommitOrRollbackStream();
  final _CommitOrRollbackStream _rollbacks = _CommitOrRollbackStream();

  RemoteDatabase({required this.connection, required this.databaseId}) {
    connection.closed.then((_) {
      _triggerClose(closeOnServer: false);
    });

    _updates
      ..onListen = (() {
        _updateNotificationSubscription ??= connection.notifications.stream
            .listen((notification) {
              if (notification.type == MessageType.notifyUpdate.name) {
                if (notification.databaseId == databaseId) {
                  final rawUpdate = notification as UpdateNotification;
                  _updates.add(rawUpdate.sqliteUpdate);
                }
              }
            });
        if (!isClosed) {
          connection.sendRequest(
            newUpdateStreamRequest(
              action: true,
              requestId: 0,
              databaseId: databaseId,
            ),
            MessageType.simpleSuccessResponse,
          );
        }
      })
      ..onCancel = (() {
        _updateNotificationSubscription?.cancel();
        _updateNotificationSubscription = null;
        if (!isClosed) {
          connection.sendRequest(
            newUpdateStreamRequest(
              action: false,
              requestId: 0,
              databaseId: databaseId,
            ),
            MessageType.simpleSuccessResponse,
          );
        }
      });

    _setupCommitOrRollbackStream(
      _commits,
      (action) => newCommitsStreamRequest(
        action: action,
        requestId: 0,
        databaseId: databaseId,
      ),
      MessageType.notifyCommit.name,
    );
    _setupCommitOrRollbackStream(
      _rollbacks,
      (action) => newRollbackStreamRequest(
        action: action,
        requestId: 0,
        databaseId: databaseId,
      ),
      MessageType.notifyRollback.name,
    );
  }

  void _setupCommitOrRollbackStream(
    _CommitOrRollbackStream stream,
    StreamRequest Function(bool action) generateRequest,
    String notificationType,
  ) {
    stream.controller
      ..onListen = (() {
        stream.workerSubscription ??= connection.notifications.stream.listen((
          notification,
        ) {
          if (notification.type == notificationType &&
              notification.databaseId == databaseId) {
            stream.controller.add(null);
          }
        });
        if (!isClosed) {
          connection.sendRequest(
            generateRequest(true),
            MessageType.simpleSuccessResponse,
          );
        }
      })
      ..onCancel = (() {
        stream.workerSubscription?.cancel();
        stream.workerSubscription = null;
        if (!isClosed) {
          connection.sendRequest(
            generateRequest(false),
            MessageType.simpleSuccessResponse,
          );
        }
      });
  }

  @override
  bool get isClosed => _isClosed.isCompleted;

  @override
  Future<void> get closed => _isClosed.future;

  @override
  Future<void> dispose() => _triggerClose();

  Future<void> _triggerClose({bool closeOnServer = true}) {
    if (!isClosed) {
      _isClosed.complete(
        [
          _updates.close(),
          _rollbacks.controller.close(),
          _commits.controller.close(),
          if (closeOnServer)
            connection.sendRequest(
              newCloseDatabase(requestId: 0, databaseId: databaseId),
              MessageType.simpleSuccessResponse,
            ),
        ].wait,
      );
    }

    return closed;
  }

  @override
  Future<JSAny?> customRequest(
    JSAny? request, {
    LockToken? token,
    Future<void>? abortTrigger,
  }) async {
    final response = await connection.sendRequest(
      newCustomRequest(
        payload: request,
        requestId: 0,
        databaseId: databaseId,
        lockId: token != null ? lockTokenToId(token) : null,
      ),
      MessageType.simpleSuccessResponse,
      abortTrigger: abortTrigger,
    );
    return response.response;
  }

  @override
  Future<DatabaseResult<void>> execute(
    String sql, {
    List<Object?> parameters = const [],
    bool checkInTransaction = false,
    LockToken? token,
    Future<void>? abortTrigger,
  }) async {
    final (serializedParameters, typeVector) = TypeCode.encodeValues(
      parameters,
    );
    final response = await connection.sendRequest(
      newRunQuery(
        requestId: 0,
        databaseId: databaseId,
        lockId: token == null ? null : lockTokenToId(token),
        sql: sql,
        parameters: serializedParameters,
        typeVector: typeVector,
        returnRows: false,
        checkInTransaction: checkInTransaction,
      ),
      MessageType.rowsResponse,
      abortTrigger: abortTrigger,
    );

    return (
      autocommit: response.autoCommit,
      lastInsertRowid: response.lastInsertRowId,
      result: null,
    );
  }

  @override
  Future<T> requestLock<T>(
    Future<T> Function(LockToken token) body, {
    Future<void>? abortTrigger,
  }) async {
    final response = await connection.sendRequest(
      newRequestExclusiveLock(requestId: 0, databaseId: databaseId),
      MessageType.simpleSuccessResponse,
      abortTrigger: abortTrigger,
    );
    final lockId = (response.response as JSNumber).toDartInt;

    try {
      return await body(lockTokenFromId(lockId));
    } finally {
      await connection.sendRequest(
        newReleaseLock(requestId: 0, databaseId: databaseId, lockId: lockId),
        MessageType.simpleSuccessResponse,
      );
    }
  }

  @override
  late final FileSystem fileSystem = RemoteFileSystem(this);

  @override
  Future<DatabaseResult<ResultSet>> select(
    String sql, {
    List<Object?> parameters = const [],
    bool checkInTransaction = false,
    LockToken? token,
    Future<void>? abortTrigger,
  }) async {
    final (serializedParameters, typeVector) = TypeCode.encodeValues(
      parameters,
    );

    final response = await connection.sendRequest(
      newRunQuery(
        requestId: 0,
        databaseId: databaseId,
        lockId: token == null ? null : lockTokenToId(token),
        sql: sql,
        parameters: serializedParameters,
        typeVector: typeVector,
        returnRows: true,
        checkInTransaction: checkInTransaction,
      ),
      MessageType.rowsResponse,
      abortTrigger: abortTrigger,
    );

    return (
      autocommit: response.autoCommit,
      lastInsertRowid: response.lastInsertRowId,
      result: response.readResultSet()!,
    );
  }

  @override
  Stream<SqliteUpdate> get updates => _updates.stream;

  @override
  Stream<void> get rollbacks => _rollbacks.controller.stream;

  @override
  Stream<void> get commits => _commits.controller.stream;

  @override
  Future<SqliteWebEndpoint> additionalConnection() async {
    final response = await connection.sendRequest(
      newOpenAdditionalConnection(requestId: 0, databaseId: databaseId),
      MessageType.endpointResponse,
    );
    final endpoint = response.endpoint;
    return (endpoint.port, endpoint.lockName!);
  }
}

final class RemoteFileSystem implements FileSystem {
  final RemoteDatabase database;

  RemoteFileSystem(this.database);

  @override
  Future<bool> exists(FileType type) async {
    final response = await database.connection.sendRequest(
      newFileSystemExistsQuery(
        databaseId: database.databaseId,
        fsType: type.index,
        requestId: 0,
      ),
      MessageType.simpleSuccessResponse,
    );

    return (response.response as JSBoolean).toDart;
  }

  @override
  Future<void> flush() async {
    await database.connection.sendRequest(
      newFileSystemFlushRequest(databaseId: database.databaseId, requestId: 0),
      MessageType.simpleSuccessResponse,
    );
  }

  @override
  Future<Uint8List> readFile(FileType type) async {
    final response = await database.connection.sendRequest(
      newFileSystemAccess(
        databaseId: database.databaseId,
        requestId: 0,
        buffer: null,
        fsType: type.index,
      ),
      MessageType.simpleSuccessResponse,
    );

    final buffer = (response.response as JSArrayBuffer);
    return buffer.toDart.asUint8List();
  }

  @override
  Future<void> writeFile(FileType type, Uint8List content) async {
    // We need to copy since we're about to transfer contents over
    final copy = Uint8List(content.length)..setAll(0, content);

    await database.connection.sendRequest(
      newFileSystemAccess(
        databaseId: database.databaseId,
        requestId: 0,
        buffer: copy.buffer.toJS,
        fsType: type.index,
      ),
      MessageType.simpleSuccessResponse,
    );
  }
}

final class WorkerConnection extends ProtocolChannel {
  final StreamController<Notification> notifications =
      StreamController.broadcast();
  final Future<JSAny?> Function(JSAny?) handleCustomRequest;

  WorkerConnection(super.channel, this.handleCustomRequest) {
    closed.whenComplete(notifications.close);
  }

  @override
  FutureOr<Response> handleCustom(
    CustomRequest request,
    AbortSignal abortSignal,
  ) async {
    final response = await handleCustomRequest(request.payload);
    return newSimpleSuccessResponse(
      response: response,
      requestId: request.requestId,
    );
  }

  @override
  void handleNotification(Notification notification) {
    notifications.add(notification);
  }

  Future<RemoteDatabase> requestDatabase({
    required String wasmUri,
    required String databaseName,
    required DatabaseImplementation implementation,
    required bool onlyOpenVfs,
    required int statementCacheSize,
    required JSAny? additionalOptions,
  }) async {
    final response = await sendRequest(
      newOpenRequest(
        requestId: 0,
        wasmUri: wasmUri,
        databaseName: databaseName,
        storageMode: implementation.resolveToVfs().toJS,
        onlyOpenVfs: onlyOpenVfs,
        additionalData: additionalOptions,
        preparedStatementCacheSize: statementCacheSize,
      ),
      MessageType.simpleSuccessResponse,
    );

    return RemoteDatabase(
      connection: this,
      databaseId: (response.response as JSNumber).toDartInt,
    );
  }
}

final class DatabaseClient implements WebSqlite {
  final WorkerConnector workers;
  final String wasmUri;
  final DatabaseController _localController;
  final Future<JSAny?> Function(JSAny?) _handleCustomRequest;

  final Mutex _startWorkers = Mutex();
  bool _startedWorkers = false;
  WorkerConnection? _connectionToDedicated;
  WorkerConnection? _connectionToShared;
  WorkerConnection? _connectionToDedicatedInShared;

  WorkerConnection? _connectionToLocal;

  final Set<MissingBrowserFeature> _missingFeatures = {};

  DatabaseClient(
    this.workers,
    this.wasmUri,
    this._localController,
    Future<JSAny?> Function(JSAny?)? handleCustomRequest,
  ) : _handleCustomRequest =
          handleCustomRequest ??
          ((_) async {
            throw StateError('No custom request handler installed');
          });

  Future<void> startWorkers() {
    return _startWorkers.withCriticalSection(() async {
      if (_startedWorkers) {
        return;
      }
      _startedWorkers = true;

      await _startDedicated();
      await _startShared();
    });
  }

  WorkerConnection _connection(ConnectableChannel channel) {
    return WorkerConnection(channel, _handleCustomRequest);
  }

  Future<void> _startDedicated() async {
    WorkerHandle? dedicated;
    try {
      dedicated = workers.spawnDedicatedWorker();
    } on Object {
      // Add missing feature and move on.
    }

    if (dedicated == null) {
      _missingFeatures.add(MissingBrowserFeature.dedicatedWorkers);
      return;
    }

    final (endpoint, channel) = await createChannel();
    channel.injectErrors = dedicated.targetForErrorEvents;
    newConnectRequest(
      endpoint: endpoint,
      requestId: 0,
      databaseId: null,
    ).sendToWorker(dedicated);

    _connectionToDedicated = _connection(channel);
  }

  Future<void> _startShared() async {
    WorkerHandle? shared;
    try {
      shared = workers.spawnSharedWorker();
    } on Object {
      // Add missing feature and move on.
    }

    if (shared == null) {
      _missingFeatures.add(MissingBrowserFeature.sharedWorkers);
      return;
    }

    final (endpoint, channel) = await createChannel();
    channel.injectErrors = shared.targetForErrorEvents;

    newConnectRequest(
      endpoint: endpoint,
      requestId: 0,
      databaseId: null,
    ).sendToWorker(shared);

    _connectionToShared = _connection(channel);
  }

  Future<WorkerConnection> _connectToDedicatedInShared() {
    return _startWorkers.withCriticalSection(() async {
      if (_connectionToDedicatedInShared case final conn?) {
        return conn;
      }

      final (endpoint, channel) = await createChannel();
      await _connectionToShared!.sendRequest(
        newConnectRequest(requestId: 0, endpoint: endpoint, databaseId: null),
        MessageType.simpleSuccessResponse,
      );

      return _connectionToDedicatedInShared = _connection(channel);
    });
  }

  Future<WorkerConnection> _connectToLocal() async {
    return _startWorkers.withCriticalSection(() async {
      if (_connectionToLocal case final conn?) {
        return conn;
      }

      final local = FakeWorkerEnvironment();
      final (endpoint, channel) = await createChannel();
      WebSqlite.workerEntrypoint(
        controller: _localController,
        environment: local,
      );

      newConnectRequest(
        requestId: 0,
        endpoint: endpoint,
        databaseId: null,
      ).sendToWorker(local);

      return _connectionToLocal = _connection(channel);
    });
  }

  @override
  Future<void> deleteDatabase({
    required String name,
    required StorageMode storage,
  }) async {
    switch (storage) {
      case StorageMode.opfs:
        await SimpleOpfsFileSystem.deleteFromStorage(pathForOpfs(name));
      case StorageMode.indexedDb:
        await IndexedDbFileSystem.deleteDatabase(name);
      case StorageMode.inMemory:
    }
  }

  @override
  Future<ExportedDatabase> exportDatabase({
    required String name,
    required StorageMode storage,
  }) async {
    switch (storage) {
      case StorageMode.opfs:
        final dir = await SimpleOpfsFileSystem.resolveDirectory(
          pathForOpfs(name),
          create: false,
        );

        Future<Uint8List> read(String path) async {
          final fileHandle = await dir.getFileHandle(path).toDart;
          final file = await fileHandle.getFile().toDart;
          return (await file.byteBuffer()).asUint8List();
        }

        var hasJournal = true;
        try {
          // Since we can't delete files synchronously, we don't actually delete
          // journal files and just mark them as deleted.
          // Nothing in normal database operation ever deletes the main database
          // file.
          final meta = await read('meta');
          if (meta.length == 2) {
            hasJournal = meta[1] != 0;
          }
        } on Object {
          // Some OPFS implementations don't store a meta file, assume contents
          // of journal reflect the actual file state.
        }

        final (database, journal) = await (
          read('database'),
          hasJournal ? read('journal') : Future.syncValue(null),
        ).wait;

        return ExportedDatabase(database: database, journal: journal);
      case StorageMode.indexedDb:
        final db = await IndexedDbFileSystem.open(
          dbName: name,
          orCreate: false,
          writeAutomatically: false,
        );

        Uint8List? read(String path) {
          if (db.xAccess(path, 0) == 0) return null;

          final file = db.xOpen(Sqlite3Filename(path), 0).file;
          final size = file.xFileSize();
          final buffer = Uint8List(size);
          file.xRead(buffer, 0);

          return buffer;
        }

        try {
          return ExportedDatabase(
            database: read('/database') ?? Uint8List(0),
            journal: read('/database-journal'),
          );
        } finally {
          await db.close();
        }

      case StorageMode.inMemory:
        throw UnsupportedError('Exporting in-memory databases');
    }
  }

  @override
  Future<FeatureDetectionResult> runFeatureDetection({
    String? databaseName,
  }) async {
    await startWorkers();

    final existing = <ExistingDatabase>{};
    final available = <DatabaseImplementation>[];
    final errors = <(Object, StackTrace)>[];
    var workersReportedIndexedDbSupport = false;

    Future<void> dedicatedCompatibilityCheck(
      WorkerConnection connection,
    ) async {
      SimpleSuccessResponse response;
      try {
        response = await connection.sendRequest(
          newDedicatedCompatibilityCheck(
            requestId: 0,
            databaseName: databaseName,
          ),
          MessageType.simpleSuccessResponse,
        );
      } on Object catch (e, s) {
        errors.add((e, s));
        return;
      }

      final result = CompatibilityResult.fromJS(response.response as JSObject);
      existing.addAll(result.existingDatabases);

      if (result.canUseIndexedDb) {
        available.add(DatabaseImplementation.indexedDbUnsafeWorker);

        workersReportedIndexedDbSupport = true;
      } else {
        _missingFeatures.add(MissingBrowserFeature.indexedDb);
      }

      if (!result.canUseOpfs) {
        _missingFeatures.add(MissingBrowserFeature.fileSystemAccess);
      }
      if (!result.opfsSupportsReadWriteUnsafe) {
        _missingFeatures.add(
          MissingBrowserFeature.createSyncAccessHandleReadWriteUnsafe,
        );
      }

      if (result.canUseOpfs) {
        // Another option is to use a single worker opening files with
        // readwrite-unsafe. That allows opening the database in multiple tabs,
        // but we'd then have to use weblocks to coordinate access.
        if (result.opfsSupportsReadWriteUnsafe) {
          available.add(DatabaseImplementation.opfsWithExternalLocks);
        }

        available.add(DatabaseImplementation.opfsWithExternalLocksWorkaround);
      }
    }

    Future<void> sharedCompatibilityCheck(WorkerConnection connection) async {
      SimpleSuccessResponse response;
      try {
        response = await connection.sendRequest(
          newSharedCompatibilityCheck(requestId: 0, databaseName: databaseName),
          MessageType.simpleSuccessResponse,
        );
      } on Object catch (e, s) {
        errors.add((e, s));
        return;
      }

      final result = CompatibilityResult.fromJS(response.response as JSObject);
      existing.addAll(result.existingDatabases);

      if (result.canUseIndexedDb) {
        workersReportedIndexedDbSupport = true;
        available.add(DatabaseImplementation.indexedDbShared);
      } else {
        _missingFeatures.add(MissingBrowserFeature.indexedDb);
      }

      if (result.canUseOpfs) {
        available.add(DatabaseImplementation.opfsShared);
      } else if (result.sharedCanSpawnDedicated) {
        // Only report OPFS as unavailable if we can spawn dedicated workers.
        // If we can't, it's known that we can't use OPFS.
        _missingFeatures.add(MissingBrowserFeature.fileSystemAccess);
      }

      available.add(DatabaseImplementation.inMemoryShared);
      if (!result.sharedCanSpawnDedicated) {
        _missingFeatures.add(
          MissingBrowserFeature.dedicatedWorkersInSharedWorkers,
        );
      }
    }

    if (_connectionToDedicated case final dedicated?) {
      await dedicatedCompatibilityCheck(dedicated);
    }
    if (_connectionToShared case final shared?) {
      await sharedCompatibilityCheck(shared);
    }

    available.add(DatabaseImplementation.inMemoryLocal);
    if (workersReportedIndexedDbSupport || await checkIndexedDbSupport()) {
      // If the workers can use IndexedDb, so can we.
      available.add(DatabaseImplementation.indexedDbUnsafeLocal);
    }

    return FeatureDetectionResult(
      missingFeatures: _missingFeatures.toList(),
      existingDatabases: existing.toList(),
      availableImplementations: available,
      errors: errors,
    );
  }

  Future<Database> connectToExisting(SqliteWebEndpoint endpoint) async {
    final channel = _connection(
      WebEndpoint(port: endpoint.$1, lockName: endpoint.$2).connect(),
    );

    return RemoteDatabase(
      connection: channel,
      // The database id for this pre-existing connection is always zero.
      // It gets assigned by the worker handling the OpenAdditonalConnection
      // request.
      databaseId: 0,
    );
  }

  @override
  Future<Database> connect(
    String name,
    DatabaseImplementation implementation, {
    bool onlyOpenVfs = false,
    JSAny? additionalOptions,
    int preparedStatementCacheSize = 0,
  }) async {
    await startWorkers();

    WorkerConnection connection;
    switch (implementation.access) {
      case AccessMode.throughSharedWorker:
        if (implementation.storage == StorageMode.opfs) {
          // Shared workers don't support OPFS, but we can spawn a dedicated
          // worker inside of the shared worker and connect to that one.
          connection = await _connectToDedicatedInShared();
        } else {
          connection = _connectionToShared!;
        }
      case AccessMode.throughDedicatedWorker:
        connection = _connectionToDedicated!;
      case AccessMode.inCurrentContext:
        connection = await _connectToLocal();
    }

    return await connection.requestDatabase(
      wasmUri: wasmUri,
      databaseName: name,
      implementation: implementation,
      onlyOpenVfs: onlyOpenVfs,
      additionalOptions: additionalOptions,
      statementCacheSize: preparedStatementCacheSize,
    );
  }

  @override
  Future<ConnectToRecommendedResult> connectToRecommended(
    String name, {
    bool onlyOpenVfs = false,
    JSAny? additionalOptions,
    int preparedStatementCacheSize = 0,
  }) async {
    final probed = await runFeatureDetection(databaseName: name);

    // If we have an existing database in storage, we want to keep using that
    // format to avoid data loss (e.g. after a browser update that enables a
    // otherwise preferred storage implementation). In the future, we might want
    // to consider migrating between storage implementations as well.
    final availableImplementations = probed.availableImplementations.toList();

    checkExisting:
    for (final (location, existingName) in probed.existingDatabases) {
      if (name == existingName) {
        availableImplementations.removeWhere((e) => e.storage != location);
        break checkExisting;
      }
    }

    // Enum values are ordered by preferrability, so just pick the best option
    // left.
    availableImplementations.sort(preferrableMode);

    final implementation =
        availableImplementations.firstOrNull ??
        DatabaseImplementation.inMemoryLocal;
    final database = await connect(
      name,
      implementation,
      onlyOpenVfs: onlyOpenVfs,
      additionalOptions: additionalOptions,
      preparedStatementCacheSize: preparedStatementCacheSize,
    );

    return ConnectToRecommendedResult(
      database: database,
      features: probed,
      implementation: implementation,
    );
  }

  @override
  void close() {
    _startedWorkers = false;

    _connectionToShared?.close();
    _connectionToDedicatedInShared?.close();
    _connectionToDedicated?.close();
    _connectionToLocal?.close();

    _connectionToShared = null;
    _connectionToDedicatedInShared = null;
    _connectionToDedicated = null;
    _connectionToLocal = null;
  }

  /// Compares available ways to access databases by the performance and
  /// and reliability of the implementation.
  ///
  /// Returns negative values if `a` is more preferrable than `b` and positive
  /// values if `b` is more preferrable than `a`.
  static int preferrableMode(
    DatabaseImplementation a,
    DatabaseImplementation b,
  ) {
    // First, prefer OPFS (an actual file system API) over IndexedDB, a custom
    // file system implementation.
    if (a.storage != b.storage) {
      return a.storage.index.compareTo(b.storage.index);
    }

    // In a storage API, prefer shared workers which cause less contention
    // because we can actually share database resources between tabs.
    if (a.access != b.access) {
      return a.access.index.compareTo(b.access.index);
    }

    // Storage and access are only equal between opfsAtomics and
    // opfsWithExternalLocks. We prefer the latter.
    return a.index.compareTo(b.index);
  }
}

extension on DatabaseImplementation {
  FileSystemImplementation resolveToVfs() {
    return switch (storage) {
      StorageMode.opfs => switch (this) {
        .opfsShared => FileSystemImplementation.opfsShared,
        .opfsWithExternalLocks => FileSystemImplementation.opfsExternalLocks,
        .opfsWithExternalLocksWorkaround =>
          FileSystemImplementation.opfsExternalLocksWorkaround,
        _ => throw AssertionError('Unknown OPFS implementation'),
      },
      StorageMode.indexedDb => FileSystemImplementation.indexedDb,
      StorageMode.inMemory => FileSystemImplementation.inMemory,
    };
  }
}
