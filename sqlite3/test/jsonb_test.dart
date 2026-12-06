@Tags(['ffi'])
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  final supportsJsonb = sqlite3.version.versionNumber >= 3045000;

  group('encode', () {
    void expectEncoded(Object? object, String expectedHex) {
      final encoded = jsonb.encode(object);
      final hex = encoded
          .map((e) => e.toRadixString(16).padLeft(2, '0'))
          .join();
      expect(hex, expectedHex);
    }

    test('null', () {
      expectEncoded(null, '00');
    });

    test('booleans', () {
      expectEncoded(true, '01');
      expectEncoded(false, '02');
    });

    test('integers', () {
      expectEncoded(0, '1330');
      expectEncoded(-1, '232d31');
    });

    test('doubles', () {
      expectEncoded(0.0, '35302e30');
      expectEncoded(-0.0, '452d302e30');
    });

    test('array', () {
      expectEncoded([], '0b');
      expectEncoded([true], 'fb000000000000000101');
    });

    test('object', () {
      expectEncoded({}, '0c');
      expectEncoded({'a': true}, 'fc00000000000000031a6101');
    });

    test('does not encode circular elements', () {
      final selfContainingList = [];
      selfContainingList.add(selfContainingList);
      final selfContainingMap = {};
      selfContainingMap['.'] = selfContainingMap;

      expect(
        () => jsonb.encode(selfContainingList),
        throwsA(isA<JsonCyclicError>()),
      );
      expect(
        () => jsonb.encode(selfContainingMap),
        throwsA(isA<JsonCyclicError>()),
      );
    });

    test('does not encode invalid elements', () {
      expect(
        () => jsonb.encode(jsonb),
        throwsA(isA<JsonUnsupportedObjectError>()),
      );
    });

    test('can call toJson', () {
      expectEncoded(_CustomJsonRepresentation(), '01');
    });
  });

  group('decode', () {
    Object? decode(String hex) {
      expect(hex.length.isEven, true);
      final bytes = Uint8List(hex.length ~/ 2);
      for (var i = 0; i < bytes.length; i++) {
        bytes[i] = int.parse(hex.substring(i * 2, (i * 2) + 2), radix: 16);
      }
      return jsonb.decode(bytes);
    }

    void expectDecoded(String hex, Object? decoded) {
      expect(decode(hex), decoded);
    }

    test('null', () {
      expectDecoded('00', null);
    });

    test('true', () {
      expectDecoded('01', true);
    });

    test('false', () {
      expectDecoded('02', false);
    });

    test('integers', () {
      expectDecoded('1330', 0);
      expectDecoded('232d31', -1);
    });

    test('doubles', () {
      expectDecoded('35302e30', 0.0);
      expectDecoded('452d302e30', -0.0);
    });

    test('array', () {
      expectDecoded('0b', []);
      expectDecoded('1b01', [true]);
    });

    test('object', () {
      expectDecoded('0c', {});
      expectDecoded('3c1a6101', {'a': true});
    });

    test('supports long primitives', () {
      // "Future versions of SQLite might extend the JSONB format with elements
      // that have a zero element type but a non-zero size. In that way, legacy
      // versions of SQLite will interpret the element as a NULL for backwards
      // compatibility while newer versions will interpret the element in some
      // other way. "
      expectDecoded('30000000', null);
    });

    test('fails for invalid element types', () {
      expect(() => decode('0d'), throwsA(_isMalformedJsonException));
      expect(() => decode('0e'), throwsA(_isMalformedJsonException));
      expect(() => decode('0f'), throwsA(_isMalformedJsonException));
    });

    test('fails for invalid text5 escapes', () {
      // \q, \01, \x4 and \xZZ
      expect(() => decode('295c71'), throwsFormatException);
      expect(() => decode('395c3031'), throwsFormatException);
      expect(() => decode('395c7834'), throwsFormatException);
      expect(() => decode('495c785a5a'), throwsFormatException);
    });

    test('fails for json5 syntax in textj', () {
      // Escapes only valid in JSON5: \x41, \v, \', \0 and a line continuation.
      expect(() => decode('485c783431'), throwsFormatException);
      expect(() => decode('285c76'), throwsFormatException);
      expect(() => decode('285c27'), throwsFormatException);
      expect(() => decode('285c30'), throwsFormatException);
      expect(() => decode('285c0a'), throwsFormatException);

      // Unescaped control characters and double quotes.
      expect(() => decode('1801'), throwsFormatException);
      expect(() => decode('1809'), throwsFormatException);
      expect(() => decode('1822'), throwsFormatException);

      // The same payloads are fine for text5.
      expect(decode('495c783431'), 'A');
      expect(decode('1909'), '\t');
      expect(decode('1922'), '"');
    });

    test('fails for trailing data', () {
      expect(() => decode('10'), throwsA(_isMalformedJsonException));
    });
  });

  group('decode integers written by sqlite3', () {
    late Database database;

    setUpAll(() => database = sqlite3.openInMemory());
    tearDownAll(() => database.close());

    // Decodes the JSONB sqlite3 writes for the integer [source] (which is
    // an INT or INT5 element), and compares it to what SQLite reads from it.
    void check(String source, Object expected) {
      final blob =
          database.select('SELECT jsonb(?)', [source]).single.values.single
              as Uint8List;
      expect(blob[0] & 0xf, anyOf(3, 4));

      final decoded = jsonb.decode(blob);
      expect(decoded, expected);
      expect(decoded.runtimeType, expected.runtimeType);

      final sqliteValue = database
          .select(r"SELECT ? ->> '$'", [blob])
          .single
          .values
          .single;
      expect(decoded, sqliteValue);
      expect(decoded.runtimeType, sqliteValue.runtimeType);

      if (!source.contains('x')) {
        final fromJson = json.decode(source);
        expect(fromJson, expected);
        expect(fromJson.runtimeType, expected.runtimeType);
      }
    }

    final skip = supportsJsonb ? null : 'SQLite does not support JSONB.';

    test('64-bit boundaries', () {
      check('9223372036854775807', 9223372036854775807);
      check('-9223372036854775808', -9223372036854775808);
      check('0x7FFFFFFFFFFFFFFF', 9223372036854775807);
    }, skip: skip);

    test('integers outside of 64 bits', () {
      check('9223372036854775808', 9223372036854775808.0);
      check('-9223372036854775809', -9223372036854775809.0);
      check('18446744073709551616', 18446744073709551616.0);
      check('123456789012345678901234567890', 123456789012345678901234567890.0);
      check(
        '-123456789012345678901234567890',
        -123456789012345678901234567890.0,
      );
    }, skip: skip);

    // Older SQLite versions wrap these to a negative integer when reading
    // them, so this only runs against the SQLite built for this package.
    test(
      'hex integers outside of 64 bits',
      () {
        check('0x8000000000000000', 9223372036854775808.0);
        check('0xFFFFFFFFFFFFFFFF', 18446744073709551615.0);
      },
      skip: skip,
      tags: 'require_built',
    );
  });

  group('decode strings written by sqlite3', () {
    late Database database;

    setUpAll(() => database = sqlite3.openInMemory());
    tearDownAll(() => database.close());

    // Decodes the JSONB sqlite3 writes for [source], which has to be a single
    // string element of the given type (7: TEXT, 8: TEXTJ, 9: TEXT5).
    void check(String source, int elementType, String expected) {
      final blob =
          database.select('SELECT jsonb(?)', [source]).single.values.single
              as Uint8List;
      expect(blob[0] & 0xf, elementType);

      final decoded = jsonb.decode(blob);
      expect(decoded, expected);

      final sqliteJson =
          database.select('SELECT json(?)', [blob]).single.values.single
              as String;
      expect(decoded, json.decode(sqliteJson));
    }

    final skip = supportsJsonb ? null : 'SQLite does not support JSONB.';

    test('simple', () {
      check(r'"hello world"', 7, 'hello world');
    }, skip: skip);

    test('json escapes', () {
      check(r'"\u0061"', 8, 'a');

      check("'\\\"yes\\\"'", 8, '"yes"');
      check(r'"\\"', 8, r'\');
      check(r'"\/"', 8, '/');
      check(r'"\b"', 8, '\b');
      check(r'"\f"', 8, '\f');
      check(r'"\n"', 8, '\n');
      check(r'"\r"', 8, '\r');
      check(r'"\t"', 8, '\t');
    }, skip: skip);

    test('unicode escapes', () {
      const u = r'\u';
      check('"${u}00e9${u}00E9"', 8, '\u{e9}\u{e9}');
      check('"${u}D83D${u}DE00"', 8, '\u{1F600}');
      // Lone surrogates are allowed by JSON and preserved.
      check(r'"\ud83d"', 8, '\ud83d');
    }, skip: skip);

    test('text5 hex escapes', () {
      check(r'"\x41"', 9, 'A');
      check(r'"\x41\x5cB"', 9, 'A\\B');
      check(r'"\x41\n\t"', 9, 'A\n\t');
      check(r'"\xff\xFF\xaB"', 9, 'ÿÿ«');
    }, skip: skip);

    test('text5 quotes', () {
      check(r"'it\'s'", 9, "it's");
      check(r'''"\'"''', 9, "'");
    }, skip: skip);

    test('text5 vertical tab and null', () {
      check(r'"\v"', 9, '\u000b');
      check(r'"\0"', 9, '\u0000');
      check(r'"\0a"', 9, '\u0000a');
      check(r'"\0\0"', 9, '\u0000\u0000');
    }, skip: skip);

    test('text5 line continuations', () {
      check('"a\\\nb"', 9, 'ab');
      check('"a\\\r\nb"', 9, 'ab');
      check('"a\\\rb"', 9, 'ab');
      check('"a\\\u2028b"', 9, 'ab');
      check('"a\\\u2029b"', 9, 'ab');

      // Continuations at the end of the string
      check('"a\\\r"', 9, 'a');
      check('"a\\\n"', 9, 'a');
    }, skip: skip);

    test('text5 keeps escaped backslashes', () {
      check(r'"\x41\\x41"', 9, 'A\\x41');
    }, skip: skip);

    test('text5 unescaped double quotes', () {
      check(r"""'a"b'""", 9, 'a"b');
    }, skip: skip);

    test('text5 control characters', () {
      check('"a\tb"', 9, 'a\tb');
      check('"a\nb"', 9, 'a\nb');
      check('"a\u0001b"', 9, 'a\u0001b');
    }, skip: skip);
  }, tags: 'require_built');

  group('round trips', () {
    late Database database;
    late PreparedStatement jsonb2json, json2jsonb;

    setUpAll(() {
      database = sqlite3.openInMemory();
      if (supportsJsonb) {
        jsonb2json = database.prepare('SELECT json(?);');
        json2jsonb = database.prepare('SELECT jsonb(?);');
      }
    });

    tearDownAll(() => database.close());

    void check(Object? value, {String? expectDecodesAs}) {
      final valueMatcher = switch (value) {
        double(isNaN: true) => isNaN,
        _ => equals(value),
      };

      // Check our encoder -> our decoder roundtrip
      expect(jsonb.decode(jsonb.encode(value)), valueMatcher);

      if (supportsJsonb) {
        // Check our encoder -> sqlite3 decoder rountrip
        final sqliteDecoded =
            jsonb2json.select([jsonb.encode(value)]).single.values.single
                as String;
        if (expectDecodesAs != null) {
          expect(sqliteDecoded, expectDecodesAs);
        } else {
          expect(json.decode(sqliteDecoded), valueMatcher);
        }

        // Check sqlite3 encoder -> our decoder roundtrip
        final sqliteEncoded =
            json2jsonb.select([jsonb.encode(value)]).single.values.single
                as Uint8List;
        expect(jsonb.decode(sqliteEncoded), valueMatcher);
      }
    }

    test('primitives', () {
      check(null);
      check(true);
      check(false);
      check(0);
      check(-1);
      check(0.0);
      check(double.infinity, expectDecodesAs: 'Infinity');
      check(double.negativeInfinity, expectDecodesAs: '-Infinity');
      check('hello world');
      check('hello " world');
      check('hello \n world');
    });

    test('arrays', () {
      check([]);
      check([1, 2, 3]);
      check([0, 1.1, 'hello', false, null, 'world']);
    });

    test('objects', () {
      check({});
      check({'foo': 'bar'});
      check({'a': null, 'b': true, 'c': 0, 'd': 0.1, 'e': 'hi'});
    });

    test('throws on nan', () {
      expect(
        () => jsonb.encode(double.nan),
        throwsA(isA<JsonUnsupportedObjectError>()),
      );
    });

    test(
      'did use sqlite3 decoder',
      () {},
      skip: supportsJsonb
          ? null
          : 'Roundtrip tests with SQLite were skipped because the available '
                'SQLite version does not support JSONB.',
    );
  });
}

final class _CustomJsonRepresentation {
  Object? toJson() => true;
}

final _isMalformedJsonException = isA<ArgumentError>().having(
  (e) => e.message,
  'message',
  'Malformed JSONB',
);
