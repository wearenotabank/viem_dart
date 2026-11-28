import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:viem_dart/accounts.dart';
import 'package:viem_dart/utils.dart';
import 'package:viem_dart/chains.dart';
import 'package:viem_dart/viem_dart.dart';

class _FakeTransport extends Transport {
  _FakeTransport(this.handler) : super(const TransportConfig());
  final Object? Function(String method, List<Object?> params) handler;
  final List<String> methods = [];

  @override
  Future<JsonRpcResponse> request(JsonRpcRequest request) async {
    methods.add(request.method);
    return JsonRpcResponse(
      id: request.id,
      result: handler(request.method, request.params),
    );
  }
}

Map<String, Object?> _blockWithBaseFee() => {
  'parentHash': '0x0',
  'sha3Uncles': '0x0',
  'transactionsRoot': '0x0',
  'stateRoot': '0x0',
  'receiptsRoot': '0x0',
  'miner': '0x0',
  'difficulty': '0x0',
  'extraData': '0x',
  'size': '0x0',
  'gasLimit': '0x1c9c380',
  'gasUsed': '0x0',
  'timestamp': '0x0',
  'transactions': <String>[],
  'uncles': <String>[],
  'baseFeePerGas': '0x3b9aca00',
};

void main() {
  final account = privateKeyToAccount(hexToBytes(padHex('0x1')));
  const to = '0x70997970c51812dc3a010c7d01b50e0d17dc79c8';

  Object? handler(String method, List<Object?> params) {
    switch (method) {
      case 'eth_getBlockByNumber':
        return _blockWithBaseFee();
      case 'eth_maxPriorityFeePerGas':
        return '0x59682f00';
      case 'eth_getTransactionCount':
        return '0x5';
      case 'eth_estimateGas':
        return '0x5208';
      case 'eth_chainId':
        return '0x1';
      case 'eth_sendRawTransaction':
        return '0xtxhash';
      default:
        throw StateError('unexpected method $method');
    }
  }

  group('prepareTransactionRequest', () {
    test('fills nonce/gas/fees/chainId using the client\'s account', () async {
      final client = WalletClient(
        transport: _FakeTransport(handler),
        account: account,
      );
      final request = await client.prepareTransactionRequest(
        to: to,
        value: BigInt.from(1000),
      );

      expect(request.from, account.address);
      expect(request.to, to);
      expect(request.nonce, 5);
      expect(request.gas, BigInt.from(21000));
      expect(request.maxPriorityFeePerGas, BigInt.parse('59682f00', radix: 16));
      expect(request.chainId, BigInt.one);
    });

    test(
      'a caller-supplied tip goes into the filled fee cap, as in viem',
      () async {
        final transport = _FakeTransport(handler);
        final client = WalletClient(transport: transport, account: account);
        final tip = BigInt.from(15000000000); // above 1.2 x base + node tip
        final request = await client.prepareTransactionRequest(
          to: to,
          maxPriorityFeePerGas: tip,
        );
        expect(request.maxPriorityFeePerGas, tip);
        // base fee 1 gwei x 1.2 + the caller's 15 gwei, not the node's 1.5 gwei
        expect(request.maxFeePerGas, BigInt.from(1200000000) + tip);
        expect(transport.methods, isNot(contains('eth_maxPriorityFeePerGas')));
      },
    );

    test(
      'a tip above the given fee cap is rejected before anything is signed',
      () async {
        final transport = _FakeTransport(handler);
        final client = WalletClient(transport: transport, account: account);
        await expectLater(
          client.sendTransaction(
            to: to,
            maxFeePerGas: BigInt.from(10),
            maxPriorityFeePerGas: BigInt.from(11),
          ),
          // As in viem, `sendTransaction` wraps the failure.
          throwsA(
            isA<TransactionExecutionError>().having(
              (e) => e.cause,
              'cause',
              isA<TipAboveFeeCapError>()
                  .having(
                    (e) => e.maxFeePerGas,
                    'maxFeePerGas',
                    BigInt.from(10),
                  )
                  .having(
                    (e) => e.maxPriorityFeePerGas,
                    'maxPriorityFeePerGas',
                    BigInt.from(11),
                  ),
            ),
          ),
        );
        expect(transport.methods, isNot(contains('eth_sendRawTransaction')));
      },
    );

    test(
      'a fee cap below the node tip it is paired with is rejected too',
      () async {
        final client = WalletClient(
          transport: _FakeTransport(handler),
          account: account,
        );
        await expectLater(
          client.prepareTransactionRequest(to: to, maxFeePerGas: BigInt.one),
          throwsA(isA<TipAboveFeeCapError>()),
        );
      },
    );

    test('a tip equal to the fee cap is accepted', () async {
      final client = WalletClient(
        transport: _FakeTransport(handler),
        account: account,
      );
      final request = await client.prepareTransactionRequest(
        to: to,
        maxFeePerGas: BigInt.from(10),
        maxPriorityFeePerGas: BigInt.from(10),
      );
      expect(request.maxFeePerGas, BigInt.from(10));
    });

    test(
      'a chain with a baseFeeMultiplier (HyperEVM: 2) fills with it',
      () async {
        final client = WalletClient(
          transport: _FakeTransport(handler),
          chain: hyperEvm,
          account: account,
        );
        final request = await client.prepareTransactionRequest(to: to);
        // base fee 1 gwei x 2 + node tip 1.5 gwei
        expect(request.maxFeePerGas, BigInt.from(3500000000));
      },
    );

    test(
      'a to or from with a wrong checksum is rejected before any request',
      () async {
        const badChecksum = '0x5AAeb6053F3E94C9b9A09f33669435E7Ef1BeAed';
        final transport = _FakeTransport(handler);
        final client = WalletClient(transport: transport, account: account);
        await expectLater(
          client.prepareTransactionRequest(to: badChecksum),
          throwsA(isA<InvalidAddressError>()),
        );
        await expectLater(
          client.sendTransaction(from: badChecksum, to: to),
          throwsA(isA<InvalidAddressError>()),
        );
        await expectLater(
          client.prepareTransactionRequest(to: 'not-an-address'),
          throwsA(isA<InvalidAddressError>()),
        );
        expect(transport.methods, isEmpty);
      },
    );

    test('an explicit from overrides the client account', () async {
      final client = WalletClient(
        transport: _FakeTransport(handler),
        account: account,
      );
      final request = await client.prepareTransactionRequest(from: to, to: to);
      expect(request.from, to);
    });

    test(
      'explicit nonce/gas/fees are used as-is without extra RPC calls',
      () async {
        final transport = _FakeTransport((method, params) {
          if (method == 'eth_chainId') return '0x1';
          throw StateError(
            'unexpected method $method for fully-specified request',
          );
        });
        final client = WalletClient(transport: transport, account: account);
        final request = await client.prepareTransactionRequest(
          to: to,
          nonce: 7,
          gas: BigInt.from(30000),
          maxFeePerGas: BigInt.from(100),
          maxPriorityFeePerGas: BigInt.from(10),
        );
        expect(request.nonce, 7);
        expect(request.gas, BigInt.from(30000));
      },
    );
  });

  group('signTransaction', () {
    test('dispatches a legacy transaction to signLegacyTransaction', () {
      final client = WalletClient(
        transport: _FakeTransport(handler),
        account: account,
      );
      final tx = LegacyTransaction(
        nonce: BigInt.zero,
        gasPrice: BigInt.one,
        gasLimit: BigInt.from(21000),
        to: to,
        value: BigInt.zero,
        data: Uint8List(0),
        chainId: BigInt.one,
      );
      final expected = bytesToHex(
        serializeLegacyTransaction(signLegacyTransaction(tx, account)),
      );
      expect(client.signTransaction(tx), expected);
    });

    test('dispatches an EIP-1559 transaction to signEip1559Transaction', () {
      final client = WalletClient(
        transport: _FakeTransport(handler),
        account: account,
      );
      final tx = Eip1559Transaction(
        chainId: BigInt.one,
        nonce: BigInt.zero,
        maxPriorityFeePerGas: BigInt.one,
        maxFeePerGas: BigInt.from(2),
        gasLimit: BigInt.from(21000),
        to: to,
        value: BigInt.zero,
        data: Uint8List(0),
        accessList: const [],
      );
      final expected = bytesToHex(
        serializeEip1559Transaction(signEip1559Transaction(tx, account)),
      );
      expect(client.signTransaction(tx), expected);
    });
  });

  group('signTransaction local checks', () {
    final client = WalletClient(
      transport: _FakeTransport(handler),
      account: account,
    );
    Eip1559Transaction eip1559({String? to, BigInt? tip, BigInt? cap}) =>
        Eip1559Transaction(
          chainId: BigInt.one,
          nonce: BigInt.zero,
          maxPriorityFeePerGas: tip ?? BigInt.one,
          maxFeePerGas: cap ?? BigInt.from(2),
          gasLimit: BigInt.from(21000),
          to: to,
          value: BigInt.zero,
          data: Uint8List(0),
          accessList: const [],
        );

    test('rejects a tip above the fee cap', () {
      expect(
        () => client.signTransaction(
          eip1559(to: to, tip: BigInt.from(3), cap: BigInt.from(2)),
        ),
        throwsA(
          isA<TipAboveFeeCapError>()
              .having((e) => e.maxPriorityFeePerGas, 'tip', BigInt.from(3))
              .having((e) => e.maxFeePerGas, 'cap', BigInt.from(2)),
        ),
      );
    });

    test('accepts a tip equal to the fee cap', () {
      expect(
        client.signTransaction(
          eip1559(to: to, tip: BigInt.two, cap: BigInt.two),
        ),
        startsWith('0x02'),
      );
    });

    test('rejects a to with a wrong checksum', () {
      const badChecksum = '0x5AAeb6053F3E94C9b9A09f33669435E7Ef1BeAed';
      expect(
        () => client.signTransaction(eip1559(to: badChecksum)),
        throwsA(
          isA<InvalidAddressError>().having(
            (e) => e.address,
            'address',
            badChecksum,
          ),
        ),
      );
    });

    test('rejects a to of two bytes', () {
      expect(
        () => client.signTransaction(eip1559(to: '0x1234')),
        throwsA(isA<InvalidAddressError>()),
      );
    });

    test('rejects an invalid to of a legacy transaction', () {
      expect(
        () => client.signTransaction(
          LegacyTransaction(
            nonce: BigInt.zero,
            gasPrice: BigInt.one,
            gasLimit: BigInt.from(21000),
            to: '0x1234',
            value: BigInt.zero,
            data: Uint8List(0),
            chainId: BigInt.one,
          ),
        ),
        throwsA(isA<InvalidAddressError>()),
      );
    });

    test('rejects a tip above the fee cap of an EIP-4844 transaction', () {
      expect(
        () => client.signTransaction(
          Eip4844Transaction(
            chainId: BigInt.one,
            nonce: BigInt.zero,
            maxPriorityFeePerGas: BigInt.from(3),
            maxFeePerGas: BigInt.two,
            gasLimit: BigInt.from(21000),
            to: to,
            value: BigInt.zero,
            data: Uint8List(0),
            accessList: const [],
            maxFeePerBlobGas: BigInt.one,
            blobVersionedHashes: [Uint8List(32)..[0] = 1],
          ),
        ),
        throwsA(isA<TipAboveFeeCapError>()),
      );
    });

    test('an empty to is no to, as in viem', () {
      final empty = client.signTransaction(eip1559(to: ''));
      expect(empty, client.signTransaction(eip1559()));
    });
  });

  group('sendTransaction', () {
    test('prepares, signs, and submits an EIP-1559 transaction', () async {
      String? capturedRawTx;
      final transport = _FakeTransport((method, params) {
        if (method == 'eth_sendRawTransaction') {
          capturedRawTx = params.single as String;
        }
        return handler(method, params);
      });
      final client = WalletClient(transport: transport, account: account);

      final hash = await client.sendTransaction(
        to: to,
        value: BigInt.from(1000),
      );

      expect(hash, '0xtxhash');
      expect(capturedRawTx, isNotNull);
      final parsed = parseEip1559Transaction(hexToBytes(capturedRawTx!));
      expect(parsed.to, to);
      expect(parsed.value, BigInt.from(1000));
      expect(parsed.nonce, BigInt.from(5));
      expect(parsed.gasLimit, BigInt.from(21000));
      expect(parsed.chainId, BigInt.one);
    });

    test('an empty to is sent as no to, not a FormatException', () async {
      String? capturedRawTx;
      Map<Object?, Object?>? estimateRequest;
      final client = WalletClient(
        transport: _FakeTransport((method, params) {
          if (method == 'eth_estimateGas') {
            estimateRequest = params.first! as Map<Object?, Object?>;
          }
          if (method == 'eth_sendRawTransaction') {
            capturedRawTx = params.first! as String;
            return '0xtxhash';
          }
          return handler(method, params);
        }),
        account: account,
      );
      expect(await client.sendTransaction(to: ''), '0xtxhash');
      // viem's sendTransaction drops an empty `to` before it estimates.
      expect(estimateRequest, isNotNull);
      expect(estimateRequest!.containsKey('to'), isFalse);
      expect(parseEip1559Transaction(hexToBytes(capturedRawTx!)).to, isNull);
    });
  });

  group('sendRawTransaction', () {
    test('submits the signed transaction and returns its hash', () async {
      final transport = _FakeTransport((method, params) {
        expect(method, 'eth_sendRawTransaction');
        expect(params, ['0xsigned']);
        return '0xtxhash';
      });
      final client = WalletClient(transport: transport, account: account);
      expect(await client.sendRawTransaction('0xsigned'), '0xtxhash');
    });
  });
}
