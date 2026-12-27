import { StorageMode } from "./api.js";
import { indexedDb, inMemory, opfs } from "./constants.js";

/**
 * Deletes a database from the given storage, if it exists.
 *
 * This method should not be called while the database is open.
 */
export async function deleteDatabase(
  name: string,
  storage: StorageMode,
): Promise<void> {
  switch (storage) {
    case opfs:
      const pathSegments = ["drift_db", ...name.split("/")];

      try {
        let parent: FileSystemDirectoryHandle =
          await navigator.storage.getDirectory();
        let handle: FileSystemDirectoryHandle = parent;

        for (const segment of pathSegments) {
          if (segment.length == 0) continue;

          parent = handle;
          handle = await handle.getDirectoryHandle(name);
        }

        await parent.removeEntry(handle.name, { recursive: true });
      } catch (e) {
        if (
          e instanceof DOMException &&
          (e.name == "NotFoundError" || e.name == "TypeMismatchError")
        ) {
          // Directory doesn't exist, ignore.
          return;
        } else {
          throw e;
        }
      }

      break;
    case indexedDb: {
      const request = indexedDB.deleteDatabase(name);
      await new Promise<void>((resolve, reject) => {
        request.onsuccess = () => resolve();
        request.onerror = () => reject(request.error!);
        request.onblocked = () =>
          reject(new Error("deleting idb database blocked"));
      });
      break;
    }

    case inMemory:
      break; // Nothing to do here
  }
}
