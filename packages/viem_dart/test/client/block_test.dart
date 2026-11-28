import 'package:test/test.dart';
import 'package:viem_dart/viem_dart.dart';

void main() {
  // Shaped like a real eth_getBlockByNumber result (post-merge, post-1559).
  final json = {
    'number': '0x112a880',
    'hash': '0xaaaa000000000000000000000000000000000000000000000000000000aaaa',
    'parentHash':
        '0xbbbb000000000000000000000000000000000000000000000000000000bbbb',
    'nonce': '0x0000000000000000',
    'sha3Uncles':
        '0x1dcc4de8dec75d7aab85b567b6ccd41ad312451b948a7413f0a142fd40d49347',
    'logsBloom': '0x0',
    'transactionsRoot':
        '0xcccc000000000000000000000000000000000000000000000000000000cccc',
    'stateRoot':
        '0xdddd000000000000000000000000000000000000000000000000000000dddd',
    'receiptsRoot':
        '0xeeee000000000000000000000000000000000000000000000000000000eeee',
    'miner': '0x0000000000000000000000000000000000000000',
    'difficulty': '0x0',
    'totalDifficulty': '0x0',
    'extraData': '0x',
    'size': '0x220',
    'gasLimit': '0x1c9c380',
    'gasUsed': '0xb71b0',
    'timestamp': '0x656f9a80',
    'transactions': [
      '0x1111111111111111111111111111111111111111111111111111111111111111',
    ],
    'uncles': <String>[],
    'baseFeePerGas': '0x3b9aca00',
  };

  group('Block.fromJson', () {
    test('decodes hex-quantity fields', () {
      final block = Block.fromJson(json);
      expect(block.number, BigInt.parse('112a880', radix: 16));
      expect(block.difficulty, BigInt.zero);
      expect(block.gasLimit, BigInt.parse('1c9c380', radix: 16));
      expect(block.baseFeePerGas, BigInt.parse('3b9aca00', radix: 16));
    });

    test('passes through hex-string fields unchanged', () {
      final block = Block.fromJson(json);
      expect(block.hash, json['hash']);
      expect(block.parentHash, json['parentHash']);
      expect(block.miner, json['miner']);
    });

    test('round-trips through toJson', () {
      final block = Block.fromJson(json);
      final reencoded = Block.fromJson(block.toJson());
      expect(reencoded, block);
    });
  });

  test('a block from a node that omits fields still parses (viem parity)', () {
    // viem's formatBlock treats every field as optional and defaults
    // `transactions` to an empty list.
    final sparse = <String, dynamic>{
      'number': '0x1',
      'hash':
          '0xaaaa000000000000000000000000000000000000000000000000000000aaaa',
      'parentHash':
          '0xbbbb000000000000000000000000000000000000000000000000000000bbbb',
      'timestamp': '0x656f9a80',
      'gasLimit': '0x1c9c380',
    };
    final block = Block.fromJson(sparse);
    expect(block.number, BigInt.one);
    expect(block.timestamp, BigInt.parse('656f9a80', radix: 16));
    expect(block.difficulty, isNull);
    expect(block.size, isNull);
    expect(block.gasUsed, isNull);
    expect(block.sha3Uncles, isNull);
    expect(block.miner, isNull);
    expect(block.transactions, isEmpty);
    expect(block.uncles, isEmpty);
    expect(Block.fromJson(block.toJson()), block);
  });

  test('a post-Cancun block exposes blobGasUsed and excessBlobGas', () {
    // The keys are the ones nodes send and viem's formatBlock reads.
    final cancun = {
      ...json,
      'blobGasUsed': '0x20000',
      'excessBlobGas': '0x40000',
    };
    final block = Block.fromJson(cancun);
    expect(block.blobGasUsed, BigInt.from(0x20000));
    expect(block.excessBlobGas, BigInt.from(0x40000));
    expect(block.toJson()['excessBlobGas'], '0x40000');
    expect(Block.fromJson(block.toJson()), block);
  });

  test('a post-Cancun block without blobs has zero blob gas, not null', () {
    final block = Block.fromJson({
      ...json,
      'blobGasUsed': '0x0',
      'excessBlobGas': '0x0',
    });
    expect(block.blobGasUsed, BigInt.zero);
    expect(block.excessBlobGas, BigInt.zero);
  });

  test('the old key excessBlobGasUsed is neither read nor written', () {
    final block = Block.fromJson({...json, 'excessBlobGasUsed': '0x40000'});
    expect(block.excessBlobGas, isNull);
    expect(block.toJson().containsKey('excessBlobGasUsed'), isFalse);
  });

  test('a pre-Cancun block has null blob gas fields', () {
    final block = Block.fromJson(json);
    expect(block.blobGasUsed, isNull);
    expect(block.excessBlobGas, isNull);
  });

  test('a pending block has null number/hash and totalDifficulty', () {
    final pending = {...json}
      ..remove('number')
      ..remove('hash')
      ..remove('totalDifficulty');
    final block = Block.fromJson(pending);
    expect(block.number, isNull);
    expect(block.hash, isNull);
    expect(block.totalDifficulty, isNull);
  });

  group('Block.fromJson with full transactions', () {
    Map<String, dynamic> tx(String hash, String index) => {
      'hash': hash,
      'nonce': '0x1',
      'blockHash': json['hash'],
      'blockNumber': '0x112a880',
      'transactionIndex': index,
      'from': '0x00000000000000000000000000000000000000aa',
      'to': '0x00000000000000000000000000000000000000bb',
      'value': '0xde0b6b3a7640000',
      'gas': '0x5208',
      'gasPrice': '0x3b9aca00',
      'input': '0x',
      'type': '0x2',
      'chainId': '0x1',
      'v': '0x0',
      'r': '0x1',
      's': '0x2',
      'accessList': <Object?>[],
    };

    test('parses transaction objects and keeps their hashes', () {
      final block = Block.fromJson({
        ...json,
        'transactions': [tx('0xt1', '0x0'), tx('0xt2', '0x1')],
      });
      expect(block.transactions, ['0xt1', '0xt2']);
      expect(block.transactionObjects, hasLength(2));
      expect(block.transactionObjects[1].hash, '0xt2');
      expect(block.transactionObjects[1].transactionIndex, 1);
      expect(
        block.transactionObjects[0].value,
        BigInt.parse('de0b6b3a7640000', radix: 16),
      );
      expect(block.transactionObjects[0].type, 2);
    });

    test('hashes leave transactionObjects empty', () {
      final block = Block.fromJson(json);
      expect(block.transactions, hasLength(1));
      expect(block.transactionObjects, isEmpty);
    });

    test(
      'a mixed list reads strings as hashes and objects as transactions',
      () {
        final block = Block.fromJson({
          ...json,
          'transactions': ['0xt0', tx('0xt1', '0x1')],
        });
        expect(block.transactions, ['0xt0', '0xt1']);
        expect(block.transactionObjects.single.hash, '0xt1');
      },
    );

    test('round-trips through toJson', () {
      final block = Block.fromJson({
        ...json,
        'transactions': [tx('0xt1', '0x0')],
      });
      expect(Block.fromJson(block.toJson()), block);
    });

    test(
      'an object without hash throws a FormatException naming the index',
      () {
        final bad = tx('0xt1', '0x1')..remove('hash');
        expect(
          () => Block.fromJson({
            ...json,
            'transactions': ['0xt0', bad],
          }),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('index 1'),
            ),
          ),
        );
      },
    );

    test('an object without a required field fails the whole block', () {
      final bad = tx('0xt1', '0x0')..remove('input');
      expect(
        () => Block.fromJson({
          ...json,
          'transactions': [bad],
        }),
        throwsA(isA<TypeError>()),
      );
    });

    test('copyWith does not keep the two lists in step', () {
      final block = Block.fromJson({
        ...json,
        'transactions': [tx('0xt1', '0x0')],
      });
      final copy = block.copyWith(transactions: const []);
      expect(copy.transactionObjects, hasLength(1));
    });
  });
}
