use crate::connection::Connection;
use crate::dart::{DartPort, RawDartCObject, RawDartCObjectArray, RawDartCObjectValue};
use crate::pool::ExternalFunctions;
use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::mem;
use std::ptr::NonNull;

#[derive(Default)]
pub struct CollectedTableUpdates {
    /// Tables that have been updated in the current transaction (that hasn't been committed yet).
    uncommitted_updates: Vec<CString>,
    /// Tables that have been updated and committed but for which Dart clients have not been
    /// notified yet.
    ///
    /// We can't notify Dart clients directly in a commit hook because the notification then runs
    /// concurrently to the rest of the commit. So we might issue reads before the transaction is
    /// fully committed, causing stale data to get returned.
    outstanding_notification: Vec<CString>,
}

impl CollectedTableUpdates {
    pub fn attach_to(
        ptr: *mut CollectedTableUpdates,
        functions: &ExternalFunctions,
        connection: Connection,
    ) {
        extern "C" fn update_hook(
            context: NonNull<c_void>,
            _write_kind: c_int,
            _database: *const c_char,
            table: *const c_char,
            _rowid: i64,
        ) {
            let table = unsafe { CStr::from_ptr(table) };
            let context = unsafe { context.cast::<CollectedTableUpdates>().as_mut() };
            context.handle_update(table)
        }

        extern "C" fn rollback_hook(context: NonNull<c_void>) {
            let context = unsafe { context.cast::<CollectedTableUpdates>().as_mut() };
            context.handle_rollback()
        }

        extern "C" fn commit_hook(context: NonNull<c_void>) -> c_int {
            let context = unsafe { context.cast::<CollectedTableUpdates>().as_mut() };
            context.handle_commit();
            // Returning zero makes the COMMIT operation continue normally.
            0
        }

        (functions.sqlite.sqlite3_update_hook)(connection, Some(update_hook), ptr.cast());
        (functions.sqlite.sqlite3_commit_hook)(connection, Some(commit_hook), ptr.cast());
        (functions.sqlite.sqlite3_rollback_hook)(connection, Some(rollback_hook), ptr.cast());
    }

    fn handle_update(&mut self, table: &CStr) {
        // The number of distinct tables is small, we use a linear scan here to avoid the code size
        // associated with hash sets. We search from the end to handle consecutive updates quickly.
        let known = |set: &Vec<CString>| set.iter().rev().any(|t| t.as_c_str() == table);
        if !known(&self.uncommitted_updates) && !known(&self.outstanding_notification) {
            self.uncommitted_updates.push(table.to_owned());
        }
    }

    fn handle_commit(&mut self) {
        // Entries in uncommitted_updates are never in outstanding_notification, so we don't need to
        // de-duplicate here.
        self.outstanding_notification
            .append(&mut self.uncommitted_updates);
    }

    fn handle_rollback(&mut self) {
        self.uncommitted_updates.clear()
    }

    pub fn send_notification(&mut self, listeners: &[DartPort], functions: &ExternalFunctions) {
        let updates = mem::take(&mut self.outstanding_notification);
        if updates.is_empty() {
            return;
        }

        send_update_notification(updates.iter().map(|c| c.as_c_str()), listeners, functions);
    }
}

pub fn send_update_notification<'a>(
    updates: impl IntoIterator<Item = &'a CStr>,
    listeners: &[DartPort],
    functions: &ExternalFunctions,
) {
    if listeners.is_empty() {
        return;
    }

    let mut dart_strings: Vec<RawDartCObject> = updates
        .into_iter()
        .map(|update| RawDartCObject {
            type_: RawDartCObject::TYPE_STRING,
            value: RawDartCObjectValue {
                as_string: update.as_ptr(),
            },
        })
        .collect();

    raw_send_update_notification(&mut dart_strings, listeners, functions);
}

fn raw_send_update_notification(
    updates: &mut [RawDartCObject],
    listeners: &[DartPort],
    functions: &ExternalFunctions,
) {
    let mut dart_string_references: Vec<*mut RawDartCObject> =
        updates.iter_mut().map(std::ptr::from_mut).collect();

    // Create Dart list of strings.
    let mut dart_msg = RawDartCObject {
        type_: RawDartCObject::TYPE_ARRAY,
        value: RawDartCObjectValue {
            as_array: RawDartCObjectArray {
                length: dart_string_references.len() as isize,
                values: dart_string_references.as_mut_ptr(),
            },
        },
    };

    // Send to registered update ports.
    for listener in listeners {
        (functions.dart.post_c_object)(*listener, &mut dart_msg);
    }
}
