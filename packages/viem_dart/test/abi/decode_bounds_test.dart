import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:viem_dart/abi.dart';
import 'package:viem_dart/utils.dart';
import 'package:viem_dart/viem_dart.dart' show ViemError;

// The decoder reads untrusted data (call results, logs, calldata): every read
// is bounds-checked before it is made and arrays grow element by element, as
// in viem (`utils/abi/decodeAbiParameters.ts`, `utils/cursor.ts`).

Uint8List _word(BigInt value) =>
    hexToBytes(padHex('0x${value.toRadixString(16)}'));

Uint8List _words(List<BigInt> values) =>
    Uint8List.fromList([for (final v in values) ..._word(v)]);

Uint8List _intWords(List<int> values) =>
    _words([for (final v in values) BigInt.from(v)]);

const _uint256Array = AbiParameter(name: '', type: 'uint256[]');
const _string = AbiParameter(name: '', type: 'string');
const _bytesArray = AbiParameter(name: '', type: 'bytes[]');

AbiFunction _function(String params) =>
    parseAbiItem('function g($params) returns ($params)') as AbiFunction;

/// `g(uint256[])` calldata that declares [length] elements and holds none:
/// 4 + 32 + 32 = 68 bytes.
Uint8List _declaredLengthCalldata(BigInt length) {
  final g = _function('uint256[]');
  return Uint8List.fromList([
    ...abiSelector(g.name, g.inputs),
    ..._words([BigInt.from(32), length]),
  ]);
}

void main() {
  group('decodeAbiParameters bounds', () {
    test('a declared length the data cannot hold fails before any allocation '
        'of that size', () {
      final data = _words([BigInt.from(32), BigInt.from(200000000)]);
      final stopwatch = Stopwatch()..start();
      expect(
        () => decodeAbiParameters(const [_uint256Array], data),
        throwsA(isA<PositionOutOfBoundsError>()),
      );
      // Took 4.5 s and ~1.8 GB when it allocated by the declared length.
      expect(stopwatch.elapsedMilliseconds, lessThan(1000));
    });

    test('the largest declared length ends in a typed error, not '
        'an out-of-memory error', () {
      final length = BigInt.parse('7f' * 32, radix: 16);
      expect(
        () => decodeAbiParameters(const [
          _uint256Array,
        ], _words([BigInt.from(32), length])),
        throwsA(isA<PositionOutOfBoundsError>()),
      );
    });

    test('reports the position of the first element, which starts at the end '
        'of the data, as viem (`setPosition` checks the start)', () {
      expect(
        () => decodeAbiParameters(const [
          _uint256Array,
        ], _words([BigInt.from(32), BigInt.from(1)])),
        throwsA(
          isA<PositionOutOfBoundsError>()
              .having((e) => e.length, 'length', 64)
              .having((e) => e.position, 'position', 64)
              .having(
                (e) => e.shortMessage,
                'message',
                'Position `64` is out of bounds (`0 < position < 64`).',
              ),
        ),
      );
    });

    test('a read that starts in the data and ends past it reports its last '
        'byte (`assertPosition(position + length - 1)`)', () {
      expect(
        () => decodeAbiParameters(
          const [_uint256Array],
          Uint8List.fromList([
            ..._words([BigInt.from(32), BigInt.from(1)]),
            ...Uint8List(5),
          ]),
        ),
        throwsA(
          isA<PositionOutOfBoundsError>().having(
            (e) => e.position,
            'position',
            95,
          ),
        ),
      );
    });

    test('zero-width elements that start at the end of the data are out of '
        'bounds, as in viem', () {
      expect(
        () => decodeAbiParameters(const [
          AbiParameter(name: '', type: 'uint256[0][]'),
        ], _words([BigInt.from(32), BigInt.from(3)])),
        throwsA(
          isA<PositionOutOfBoundsError>().having(
            (e) => e.position,
            'position',
            64,
          ),
        ),
      );
    });

    test('an offset beyond 2^53 is out of bounds, not a wrapped position', () {
      final data = _words([BigInt.one << 64 | BigInt.from(32), BigInt.zero]);
      expect(
        () => decodeAbiParameters(const [_uint256Array], data),
        throwsA(isA<PositionOutOfBoundsError>()),
      );
    });

    test('a bytes length beyond the data is out of bounds', () {
      final data = _words([BigInt.from(32), BigInt.from(1000000000)]);
      expect(
        () => decodeAbiParameters(const [_string], data),
        throwsA(isA<PositionOutOfBoundsError>()),
      );
    });

    test('a well-formed array still decodes', () {
      final data = _words([
        BigInt.from(32),
        BigInt.two,
        BigInt.from(7),
        BigInt.from(9),
      ]);
      expect(decodeAbiParameters(const [_uint256Array], data), [
        [BigInt.from(7), BigInt.from(9)],
      ]);
    });

    test('empty data for parameters is AbiDecodingZeroDataError; fewer than '
        '32 bytes is AbiDecodingDataSizeTooSmallError', () {
      expect(
        () => decodeAbiParameters(const [_string], Uint8List(0)),
        throwsA(isA<AbiDecodingZeroDataError>()),
      );
      expect(decodeAbiParameters(const [], Uint8List(0)), isEmpty);
      expect(
        () => decodeAbiParameters(const [_string], Uint8List(31)),
        throwsA(
          isA<AbiDecodingDataSizeTooSmallError>().having(
            (e) => e.size,
            'size',
            31,
          ),
        ),
      );
    });

    test('invalid UTF-8 in a string decodes with U+FFFD and does not throw, '
        'as viem\'s TextDecoder', () {
      final data = Uint8List.fromList([
        ..._words([BigInt.from(32), BigInt.two]),
        0xc3, 0x28, ...Uint8List(30), // 0xc3 0x28 is not UTF-8
      ]);
      expect(decodeAbiParameters(const [_string], data), ['\u{fffd}(']);
    });

    test('a leading byte order mark stays in a string, as with viem\'s '
        'ignoreBOM', () {
      Object? decode(List<int> bytes) => decodeAbiParameters(
        const [_string],
        Uint8List.fromList([
          ..._words([BigInt.from(32), BigInt.from(bytes.length)]),
          ...bytes,
          ...Uint8List((32 - bytes.length % 32) % 32),
        ]),
      ).single;
      expect(decode([0xef, 0xbb, 0xbf, 0x41]), '\u{feff}A');
      expect(decode([0xef, 0xbb, 0xbf]), '\u{feff}');
      expect(decode([0x41, 0xef, 0xbb, 0xbf]), 'A\u{feff}');
    });

    test('more zero-width elements than the read limit fail with '
        'RecursiveReadLimitExceededError instead of looping', () {
      final data = _words([
        BigInt.from(32),
        BigInt.from(0x7fffffff),
        BigInt.zero,
      ]);
      expect(
        () => decodeAbiParameters(const [
          AbiParameter(name: '', type: 'uint256[0][]'),
        ], data),
        throwsA(
          isA<RecursiveReadLimitExceededError>().having(
            (e) => e.limit,
            'limit',
            8192,
          ),
        ),
      );
      expect(
        () => decodeAbiParameters(const [
          AbiParameter(name: '', type: 'uint256[0][4294967295]'),
        ], _word(BigInt.zero)),
        throwsA(isA<RecursiveReadLimitExceededError>()),
      );
    });

    test('zero-width elements: 8193 decode and the 8194th hits the read '
        'limit, as in viem', () {
      const type = AbiParameter(name: '', type: 'uint256[0][]');
      expect(
        (decodeAbiParameters(const [type], _intWords([32, 8193, 0])).single!
                as List)
            .length,
        8193,
      );
      expect(
        () => decodeAbiParameters(const [type], _intWords([32, 8194, 0])),
        throwsA(
          isA<RecursiveReadLimitExceededError>()
              .having((e) => e.count, 'count', 8193)
              .having((e) => e.limit, 'limit', 8192),
        ),
      );
    });

    group('offsets that share or point back into one tail', () {
      void expectsReadLimit(
        String type,
        Uint8List data, {
        int maxMilliseconds = 1000,
      }) {
        final stopwatch = Stopwatch()..start();
        expect(
          () => decodeAbiParameters([AbiParameter(name: '', type: type)], data),
          throwsA(isA<RecursiveReadLimitExceededError>()),
        );
        expect(stopwatch.elapsedMilliseconds, lessThan(maxMilliseconds));
      }

      test('uint256[][][] of 19 KB sharing a tail at every level', () {
        const k = 200;
        expectsReadLimit(
          'uint256[][][]',
          _intWords([
            32,
            k,
            for (var i = 0; i < k; i++) 32 * k,
            k,
            for (var i = 0; i < k; i++) 32 * k,
            k,
            for (var i = 0; i < k; i++) i,
          ]),
        );
      });

      test('uint256[][] of 256 KB sharing a tail', () {
        const k = 4000;
        expectsReadLimit(
          'uint256[][]',
          _intWords([
            32,
            k,
            for (var i = 0; i < k; i++) 32 * k,
            k,
            for (var i = 0; i < k; i++) i,
          ]),
        );
      });

      test('uint256[][] whose heads are also the inner array (no tail)', () {
        const k = 1000;
        const m = (k - 1) ~/ 33;
        expectsReadLimit(
          'uint256[][]',
          _intWords([32, k, for (var i = 0; i < k; i++) 32 * m]),
        );
      });
    });

    test('offsets that share one tail cannot decode to more than 32 times '
        'the input', () {
      const copies = 100;
      const tailBytes = 2048;
      // bytes[] of `copies` elements whose offsets all point at one tail.
      final head = <BigInt>[BigInt.from(32), BigInt.from(copies)];
      for (var i = 0; i < copies; i++) {
        head.add(BigInt.from(copies * 32));
      }
      final data = Uint8List.fromList([
        ..._words(head),
        ..._word(BigInt.from(tailBytes)),
        ...Uint8List(tailBytes),
      ]);
      expect(
        () => decodeAbiParameters(const [_bytesArray], data),
        throwsA(
          isA<AbiDecodingSizeLimitExceededError>().having(
            (e) => e.limit,
            'limit',
            data.length * 32,
          ),
        ),
      );
    });
  });

  group('malformed input surfaces only ViemErrors', () {
    test('decodeFunctionData: the 68-byte calldata of the issue', () {
      final data = _declaredLengthCalldata(BigInt.from(200000000));
      expect(data, hasLength(68));
      expect(
        () => decodeFunctionData([_function('uint256[]')], data),
        throwsA(isA<PositionOutOfBoundsError>()),
      );
      expect(
        () => decodeFunctionData([
          _function('uint256[]'),
        ], _declaredLengthCalldata(BigInt.parse('7f' * 32, radix: 16))),
        throwsA(isA<ViemError>()),
      );
    });

    test('decodeFunctionResult', () {
      final g = _function('uint256[]');
      expect(
        () => decodeFunctionResult(
          g,
          _words([BigInt.from(32), BigInt.from(200000000)]),
        ),
        throwsA(isA<PositionOutOfBoundsError>()),
      );
      expect(
        () => decodeFunctionResult(g, Uint8List(0)),
        throwsA(isA<AbiDecodingZeroDataError>()),
      );
      expect(
        () => decodeFunctionResult(g, Uint8List(7)),
        throwsA(isA<AbiDecodingDataSizeTooSmallError>()),
      );
    });

    test('decodeEventLog: strict maps it to DecodeLogDataMismatchError, '
        'non-strict keeps what decoded', () {
      final event =
          parseAbiItem('event E(address indexed a, uint256[] xs)') as AbiEvent;
      final topics = [encodeEventTopics(event).first!, padHex('0x01')];
      final data = _words([BigInt.from(32), BigInt.from(200000000)]);
      expect(
        () => decodeEventLog(event, topics: topics, data: data),
        throwsA(isA<DecodeLogDataMismatchError>()),
      );
      expect(decodeEventLog(event, topics: topics, data: data, strict: false), {
        'a': getAddress('0x${'00' * 19}01'),
      });
    });

    test('AbiEventSignatureNotFoundError puts all three lines in its message, '
        'as viem', () {
      final error = AbiEventSignatureNotFoundError(signature: '0xab');
      expect(error.shortMessage.split('\n'), hasLength(3));
      expect(error.metaMessages, isEmpty);
    });

    test('decodeEventLog: a topic that is not hex is a ViemError', () {
      final event = parseAbiItem('event E(uint256 indexed a)') as AbiEvent;
      for (final topic in ['0xzz', 'zz', '0x0g']) {
        expect(
          () => decodeEventLog(
            event,
            topics: [encodeEventTopics(event).first!, topic],
            data: Uint8List(0),
          ),
          throwsA(isA<ViemError>()),
          reason: topic,
        );
      }
    });

    test('decodeEventLog: a malformed indexed value is a ViemError', () {
      final event = parseAbiItem('event E(uint256 indexed a)') as AbiEvent;
      expect(
        () => decodeEventLog(
          event,
          topics: [encodeEventTopics(event).first!, '0x01'],
          data: Uint8List(0),
        ),
        throwsA(isA<AbiDecodingDataSizeTooSmallError>()),
      );
    });
  });
}
