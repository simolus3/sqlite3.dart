@JS()
library;

import 'dart:js_interop';

import 'package:web/web.dart' show Response, RequestInit;

@JS()
external JSPromise<Response> fetch(JSString resource, [RequestInit? options]);
