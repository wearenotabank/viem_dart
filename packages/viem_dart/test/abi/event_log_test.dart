import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:viem_dart/abi.dart';
import 'package:viem_dart/utils.dart';

void main() {
  final transferEvent =
      AbiItem.fromJson({
            'type': 'event',
            'name': 'Transfer',
            'inputs': [
              {'name': 'from', 'type': 'address', 'indexed': true},
              {'name': 'to', 'type': 'address', 'indexed': true},
              {'name': 'value', 'type': 'uint256', 'indexed': false},
            ],
            'anonymous': false,
          })
          as AbiEvent;

  const from = '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed';
  const to = '0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359';

  group('encodeEventTopics', () {
    // Universally-known ERC-20 Transfer event signature hash, verified
    // independently.
    test(
      'topics[0] is the Transfer(address,address,uint256) signature hash',
      () {
        final topics = encodeEventTopics(transferEvent, {
          'from': from,
          'to': to,
        });
        expect(
          topics[0],
          '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef',
        );
      },
    );

    test('indexed value-type params encode directly (left-padded)', () {
      final topics = encodeEventTopics(transferEvent, {'from': from, 'to': to});
      expect(topics[1], padHex(from.toLowerCase()));
      expect(topics[2], padHex(to.toLowerCase()));
    });

    test('an omitted indexed param becomes a null (wildcard) topic', () {
      final topics = encodeEventTopics(transferEvent, {'from': from});
      expect(topics[1], isNotNull);
      expect(topics[2], isNull);
    });

    test('anonymous events omit the signature-hash topic', () {
      final anonymousEvent =
          AbiItem.fromJson({
                'type': 'event',
                'name': 'Anon',
                'inputs': [
                  {'name': 'x', 'type': 'address', 'indexed': true},
                ],
                'anonymous': true,
              })
              as AbiEvent;
      final topics = encodeEventTopics(anonymousEvent, {'x': from});
      expect(topics, hasLength(1));
      expect(topics[0], padHex(from.toLowerCase()));
    });

    test(
      'a dynamic indexed param (string) is keccak256 of the raw UTF-8 bytes',
      () {
        final event =
            AbiItem.fromJson({
                  'type': 'event',
                  'name': 'Named',
                  'inputs': [
                    {'name': 'label', 'type': 'string', 'indexed': true},
                  ],
                  'anonymous': false,
                })
                as AbiEvent;
        final topics = encodeEventTopics(event, {'label': 'hello'});
        expect(
          topics[1],
          bytesToHex(keccak256(Uint8List.fromList(utf8.encode('hello')))),
        );
      },
    );
  });

  group('decodeEventLog', () {
    test('decodes indexed and non-indexed params from topics + data', () {
      final topics = encodeEventTopics(transferEvent, {
        'from': from,
        'to': to,
      }).cast<String>();
      final data = encodeAbiParameters(
        [const AbiParameter(name: 'value', type: 'uint256')],
        [BigInt.from(1000)],
      );

      final decoded = decodeEventLog(transferEvent, topics: topics, data: data);
      expect(decoded['from'], from);
      expect(decoded['to'], to);
      expect(decoded['value'], BigInt.from(1000));
    });

    test(
      'throws AbiEventSignatureNotFoundError for a log whose topics[0] does not match the event signature',
      () {
        final data = Uint8List(0);
        expect(
          () => decodeEventLog(
            transferEvent,
            topics: [
              '0x${'00' * 32}',
              padHex(from.toLowerCase()),
              padHex(to.toLowerCase()),
            ],
            data: data,
          ),
          throwsA(
            isA<AbiEventSignatureNotFoundError>().having(
              (e) => e.signature,
              'signature',
              '0x${'00' * 32}',
            ),
          ),
        );
      },
    );

    test(
      'a dynamic indexed param decodes to its topic hash, not the original value',
      () {
        final event =
            AbiItem.fromJson({
                  'type': 'event',
                  'name': 'Named',
                  'inputs': [
                    {'name': 'label', 'type': 'string', 'indexed': true},
                  ],
                  'anonymous': false,
                })
                as AbiEvent;
        final topics = encodeEventTopics(event, {
          'label': 'hello',
        }).cast<String>();
        final decoded = decodeEventLog(
          event,
          topics: topics,
          data: Uint8List(0),
        );
        expect(
          decoded['label'],
          bytesToHex(keccak256(Uint8List.fromList(utf8.encode('hello')))),
        );
      },
    );
  });

  group('encodeEventTopics with hex text (viem parity)', () {
    final hashEvent =
        parseAbiItem(
              'event Seen(bytes32 indexed id, bytes indexed blob, uint256 n)',
            )
            as AbiEvent;
    final id = Uint8List.fromList(List.generate(32, (i) => i + 1));

    test('a bytes32 argument may be hex text, same topic as Uint8List', () {
      final fromHex = encodeEventTopics(hashEvent, {'id': bytesToHex(id)});
      final fromBytes = encodeEventTopics(hashEvent, {'id': id});
      expect(fromHex[1], bytesToHex(id));
      expect(fromHex, fromBytes);
    });

    test('a bytes argument may be hex text, hashed over its bytes', () {
      final blob = Uint8List.fromList([1, 2, 3]);
      final fromHex = encodeEventTopics(hashEvent, {'blob': '0x010203'});
      expect(fromHex[2], bytesToHex(keccak256(blob)));
    });

    test('a bytesN argument that is not hex text is rejected', () {
      final event = parseAbiItem('event S(bytes1 indexed a)') as AbiEvent;
      // `int.parse` would take a sign, turning these into 0xff / 0x0f.
      for (final bad in ['0x-1', '0x+f', '0xzz', 'ff']) {
        expect(
          () => encodeEventTopics(event, {'a': bad}),
          throwsArgumentError,
          reason: bad,
        );
      }
      expect(encodeEventTopics(event, {'a': '0xff'})[1], '0xff${'00' * 31}');
    });

    test(
      'a bytes argument that is not hex is hashed as UTF-8, like toBytes',
      () {
        final topics = encodeEventTopics(hashEvent, {'blob': 'hi'});
        expect(
          topics[2],
          bytesToHex(keccak256(Uint8List.fromList(utf8.encode('hi')))),
        );
      },
    );
  });

  group('decodeEventLog strict mode (viem parity)', () {
    final event =
        parseAbiItem(
              'event Moved(address indexed from, address indexed to, uint256 value)',
            )
            as AbiEvent;
    final signature = encodeEventTopics(event).first!;
    final fromTopic = padHex(from.toLowerCase());
    final toTopic = padHex(to.toLowerCase());
    final valueData = encodeAbiParameters(
      const [AbiParameter(name: 'value', type: 'uint256')],
      [BigInt.from(5)],
    );

    test('strict (the default) throws when a topic is missing', () {
      expect(
        () => decodeEventLog(
          event,
          topics: [signature, fromTopic],
          data: valueData,
        ),
        throwsA(isA<DecodeLogTopicsMismatchError>()),
      );
    });

    test('strict throws when the data is missing or too short', () {
      expect(
        () => decodeEventLog(
          event,
          topics: [signature, fromTopic, toTopic],
          data: Uint8List(0),
        ),
        throwsA(isA<DecodeLogDataMismatchError>()),
      );
      expect(
        () => decodeEventLog(
          event,
          topics: [signature, fromTopic, toTopic],
          data: Uint8List(8),
        ),
        throwsA(isA<DecodeLogDataMismatchError>()),
      );
    });

    test('non-strict keeps a log with too few topics, reading from data', () {
      final decoded = decodeEventLog(
        event,
        topics: [signature, fromTopic],
        data: encodeAbiParameters(
          const [
            AbiParameter(name: 'to', type: 'address'),
            AbiParameter(name: 'value', type: 'uint256'),
          ],
          [to, BigInt.from(5)],
        ),
        strict: false,
      );
      expect(decoded, {'from': from, 'to': to, 'value': BigInt.from(5)});
    });

    test(
      'non-strict keeps the topics of a log whose data cannot be decoded',
      () {
        final text =
            parseAbiItem('event Said(address indexed from, string s)')
                as AbiEvent;
        final data = Uint8List.fromList(
          encodeAbiParameters(
            const [AbiParameter(name: 's', type: 'string')],
            ['hello'],
          ),
        );
        final cut = data.sublist(0, 40); // length word and offset cut short
        final topics = [encodeEventTopics(text).first!, fromTopic];
        expect(decodeEventLog(text, topics: topics, data: cut, strict: false), {
          'from': from,
        });
        expect(
          () => decodeEventLog(text, topics: topics, data: cut),
          throwsA(isA<DecodeLogDataMismatchError>()),
        );
      },
    );

    test('non-strict keeps the topics of a log whose data is missing', () {
      final decoded = decodeEventLog(
        event,
        topics: [signature, fromTopic, toTopic],
        data: Uint8List(0),
        strict: false,
      );
      expect(decoded, {'from': from, 'to': to});
    });

    test('non-strict keeps the topics of a log whose data is too short', () {
      final decoded = decodeEventLog(
        event,
        topics: [signature, fromTopic, toTopic],
        data: Uint8List(8),
        strict: false,
      );
      expect(decoded, {'from': from, 'to': to});
    });

    test('a log that fits decodes the same in both modes', () {
      final topics = [signature, fromTopic, toTopic];
      final strict = decodeEventLog(event, topics: topics, data: valueData);
      final lax = decodeEventLog(
        event,
        topics: topics,
        data: valueData,
        strict: false,
      );
      expect(lax, strict);
      expect(strict['value'], BigInt.from(5));
    });
  });
}
