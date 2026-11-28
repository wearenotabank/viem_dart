// Runs the generated `get<Name>Events` / `watch<Name>Event` of an event with
// an indexed `bytes` parameter on logs that do not fit it, against a fake
// transport (no node needed): generated source is written to a scratch
// directory next to a driver, which `dart test` runs. A log that carries no
// topic for the indexed `bytes` parameter has its value read from the data by
// a non-strict decode; the generated methods must skip it, not throw a
// `TypeError` or end the stream.
import 'dart:io';

import 'package:dart_style/dart_style.dart';
import 'package:test/test.dart';
import 'package:viem_dart/abi.dart';
import 'package:viem_dart_builders/src/generate_abi_generator.dart';

const _driver = r'''
import 'package:test/test.dart';
import 'package:viem_dart/abi.dart';
import 'package:viem_dart/utils.dart';
import 'package:viem_dart/viem_dart.dart';

import 'generated_notes_contract.dart';

class _Transport extends Transport {
  _Transport(this.handler) : super(const TransportConfig());
  final Object? Function(String method) handler;

  @override
  Future<JsonRpcResponse> request(JsonRpcRequest request) async =>
      JsonRpcResponse(id: request.id, result: handler(request.method));
}

const _address = '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB';

void main() {
  final note =
      parseAbiItem('event Note(bytes indexed tag, uint256 n)') as AbiEvent;
  final signature = encodeEventTopics(note).first!;
  final tag = hexToBytes('0xabcd');
  // As the contract emitted it: `tag` indexed (its hash is the second topic).
  final fitting = <String, Object?>{
    'address': _address,
    'topics': [signature, bytesToHex(keccak256(tag))],
    'data': bytesToHex(
      encodeAbiParameters(
        [const AbiParameter(name: 'n', type: 'uint256')],
        [BigInt.from(7)],
      ),
    ),
  };
  // Same signature hash, `tag` not indexed: the value is in the data.
  final unfit = <String, Object?>{
    'address': _address,
    'topics': [signature],
    'data': bytesToHex(
      encodeAbiParameters(
        [
          const AbiParameter(name: 'tag', type: 'bytes'),
          const AbiParameter(name: 'n', type: 'uint256'),
        ],
        [tag, BigInt.from(9)],
      ),
    ),
  };

  test('getNoteEvents skips a log whose indexed bytes was read from data',
      () async {
    final client = PublicClient(
      transport: _Transport((method) => [unfit, fitting]),
    );
    final events = await NotesContract(
      client: client,
      address: _address,
    ).getNoteEvents();
    expect(events, hasLength(1));
    expect(events.single.n, BigInt.from(7));
  });

  test('watchNoteEvent skips it and the stream stays open', () async {
    var polls = 0;
    final client = PublicClient(
      transport: _Transport(
        (method) => switch (method) {
          'eth_newFilter' => '0xfilter',
          'eth_getFilterChanges' => polls++ == 0 ? [unfit, fitting] : [fitting],
          'eth_uninstallFilter' => true,
          _ => throw StateError('unexpected method $method'),
        },
      ),
    );
    final events = await NotesContract(client: client, address: _address)
        .watchNoteEvent(pollingInterval: const Duration(milliseconds: 5))
        .take(2)
        .toList();
    expect(events.map((e) => e.n), [BigInt.from(7), BigInt.from(7)]);
  });

  test('cancelling watchNoteEvent returns well inside one polling interval',
      () async {
    final client = PublicClient(
      transport: _Transport(
        (method) => switch (method) {
          'eth_newFilter' => '0xfilter',
          'eth_getFilterChanges' => <Object?>[],
          'eth_uninstallFilter' => true,
          _ => throw StateError('unexpected method $method'),
        },
      ),
    );
    final subscription = NotesContract(client: client, address: _address)
        .watchNoteEvent(pollingInterval: const Duration(seconds: 30))
        .listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await subscription.cancel().timeout(const Duration(seconds: 2));
  });
}
''';

void main() {
  test(
    'generated event methods skip a log whose indexed bytes came from data',
    () async {
      final abi = [parseAbiItem('event Note(bytes indexed tag, uint256 n)')];
      final source =
          DartFormatter(
            languageVersion: DartFormatter.latestLanguageVersion,
          ).format('''
import 'dart:typed_data';

import 'package:viem_dart/abi.dart';
import 'package:viem_dart/viem_dart.dart';

${generateContractSource('Notes', abi)}
''');

      // Ignored by git; see /.gitignore.
      final dir = Directory('test/.generated_probe/event_runtime');
      await dir.create(recursive: true);
      addTearDown(() => dir.delete(recursive: true));
      File(
        '${dir.path}/generated_notes_contract.dart',
      ).writeAsStringSync(source);
      final driver = File('${dir.path}/notes_driver.dart')
        ..writeAsStringSync(_driver);

      final result = await Process.run('dart', [
        'test',
        driver.path,
        '--reporter=expanded',
      ]);
      expect(
        result.exitCode,
        0,
        reason:
            'The generated Note methods failed:\n${result.stdout}\n'
            '${result.stderr}\n\nGenerated source:\n$source',
      );
      expect(result.stdout, contains('All tests passed'));
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
