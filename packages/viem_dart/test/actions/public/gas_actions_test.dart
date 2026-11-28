import 'package:test/test.dart';
import 'package:viem_dart/chains.dart';
import 'package:viem_dart/viem_dart.dart';

class _FakeTransport extends Transport {
  _FakeTransport(this.handler) : super(const TransportConfig());
  final Object? Function(String method, List<Object?> params) handler;

  @override
  Future<JsonRpcResponse> request(JsonRpcRequest request) async =>
      JsonRpcResponse(
        id: request.id,
        result: handler(request.method, request.params),
      );
}

Map<String, Object?> _blockWithBaseFee(String baseFeePerGas) => {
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
  'baseFeePerGas': baseFeePerGas,
};

void main() {
  group('GasActions', () {
    test('getGasPrice decodes the hex result', () async {
      final transport = _FakeTransport((method, params) {
        expect(method, 'eth_gasPrice');
        return '0x3b9aca00';
      });
      final client = PublicClient(transport: transport);
      expect(await client.getGasPrice(), BigInt.parse('3b9aca00', radix: 16));
    });

    test('estimateGas sends the call object and decodes the result', () async {
      final transport = _FakeTransport((method, params) {
        expect(method, 'eth_estimateGas');
        expect(params[0], {
          'from': '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed',
          'to': '0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359',
          'value': '0xde0b6b3a7640000',
        });
        return '0x5208';
      });
      final client = PublicClient(transport: transport);
      final gas = await client.estimateGas(
        from: '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed',
        to: '0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359',
        value: BigInt.parse('de0b6b3a7640000', radix: 16),
      );
      expect(gas, BigInt.from(21000));
    });

    test(
      'estimateFeesPerGas combines baseFeePerGas with maxPriorityFeePerGas',
      () async {
        final transport = _FakeTransport((method, params) {
          return switch (method) {
            'eth_getBlockByNumber' => _blockWithBaseFee('0x3b9aca00'),
            'eth_maxPriorityFeePerGas' => '0x59682f00',
            _ => throw StateError('unexpected method $method'),
          };
        });
        final client = PublicClient(transport: transport);
        final fees = await client.estimateFeesPerGas();

        final baseFee = BigInt.parse('3b9aca00', radix: 16);
        final priorityFee = BigInt.parse('59682f00', radix: 16);
        expect(fees.maxPriorityFeePerGas, priorityFee);
        // viem's default base-fee multiplier is 1.2.
        expect(
          fees.maxFeePerGas,
          baseFee * BigInt.from(12) ~/ BigInt.from(10) + priorityFee,
        );
      },
    );

    test('estimateFeesPerGas honours a custom baseFeeMultiplier', () async {
      final transport = _FakeTransport((method, params) {
        return switch (method) {
          'eth_getBlockByNumber' => _blockWithBaseFee('0x3b9aca00'),
          'eth_maxPriorityFeePerGas' => '0x1',
          _ => throw StateError('unexpected method $method'),
        };
      });
      final client = PublicClient(transport: transport);
      final fees = await client.estimateFeesPerGas(baseFeeMultiplier: 2);
      expect(fees.maxFeePerGas, BigInt.from(2000000000) + BigInt.one);
    });

    test('estimateFeesPerGas uses the chain\'s baseFeeMultiplier', () async {
      PublicClient clientFor(Chain? chain) => PublicClient(
        chain: chain,
        transport: _FakeTransport(
          (method, params) => switch (method) {
            'eth_getBlockByNumber' => _blockWithBaseFee('0x3b9aca00'),
            'eth_maxPriorityFeePerGas' => '0x1',
            _ => throw StateError('unexpected method $method'),
          },
        ),
      );
      // HyperEVM sets 2 in viem; a chain without a value keeps 1.2.
      expect(
        (await clientFor(hyperEvm).estimateFeesPerGas()).maxFeePerGas,
        BigInt.from(2000000001),
      );
      expect(
        (await clientFor(base).estimateFeesPerGas()).maxFeePerGas,
        BigInt.from(1200000001),
      );
      expect(
        (await clientFor(
          hyperEvm,
        ).estimateFeesPerGas(baseFeeMultiplier: 1.5)).maxFeePerGas,
        BigInt.from(1500000001),
        reason: 'an explicit multiplier wins over the chain\'s',
      );
    });

    test(
      'estimateFeesPerGas takes a given tip without asking the node',
      () async {
        final methods = <String>[];
        final client = PublicClient(
          transport: _FakeTransport((method, params) {
            methods.add(method);
            return _blockWithBaseFee('0x3b9aca00');
          }),
        );
        final fees = await client.estimateFeesPerGas(
          maxPriorityFeePerGas: BigInt.from(7),
        );
        expect(fees.maxPriorityFeePerGas, BigInt.from(7));
        expect(fees.maxFeePerGas, BigInt.from(1200000007));
        expect(methods, ['eth_getBlockByNumber']);
      },
    );

    test('estimateFeesPerGas rejects a multiplier below 1', () async {
      final client = PublicClient(
        transport: _FakeTransport((method, params) => null),
      );
      expect(
        () => client.estimateFeesPerGas(baseFeeMultiplier: 0.9),
        throwsArgumentError,
      );
    });

    test(
      'estimateGas leaves an empty to out of the request, as viem',
      () async {
        Map<Object?, Object?>? sent;
        final client = PublicClient(
          transport: _FakeTransport((method, params) {
            sent = params.first! as Map<Object?, Object?>;
            return '0x5208';
          }),
        );
        await client.estimateGas(to: '', data: '0x6000');
        expect(sent, {'data': '0x6000'});
      },
    );

    test('estimateGas rejects a to or from with a wrong checksum', () async {
      final client = PublicClient(
        transport: _FakeTransport((method, params) => '0x5208'),
      );
      const bad = '0x5AAeb6053F3E94C9b9A09f33669435E7Ef1BeAed';
      expect(
        () => client.estimateGas(to: bad),
        throwsA(isA<InvalidAddressError>()),
      );
      expect(
        () => client.estimateGas(
          from: bad,
          to: '0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359',
        ),
        throwsA(isA<InvalidAddressError>()),
      );
    });

    test('estimateGas sends a state override as the third parameter', () async {
      late List<Object?> sent;
      final transport = _FakeTransport((method, params) {
        sent = params;
        return '0x5208';
      });
      final client = PublicClient(transport: transport);
      await client.estimateGas(
        to: '0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359',
        stateOverride: [
          AccountStateOverride(address: '0xaaaa', balance: BigInt.from(255)),
        ],
      );
      expect(sent, hasLength(3));
      expect(sent[1], 'latest');
      expect(sent[2], {
        '0xaaaa': {'balance': '0xff'},
      });
    });

    test('estimateGas without an override sends two parameters', () async {
      late List<Object?> sent;
      final transport = _FakeTransport((method, params) {
        sent = params;
        return '0x5208';
      });
      await PublicClient(
        transport: transport,
      ).estimateGas(to: '0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359');
      expect(sent, hasLength(2));
    });

    test(
      'estimateFeesPerGas falls back to 1.5 gwei priority fee if unsupported',
      () async {
        final transport = _FakeTransport((method, params) {
          return switch (method) {
            'eth_getBlockByNumber' => _blockWithBaseFee('0x3b9aca00'),
            'eth_maxPriorityFeePerGas' => throw Exception('method not found'),
            _ => throw StateError('unexpected method $method'),
          };
        });
        final client = PublicClient(transport: transport);
        final fees = await client.estimateFeesPerGas();
        expect(fees.maxPriorityFeePerGas, BigInt.from(1500000000));
      },
    );

    test('estimateFeesPerGas throws on a pre-EIP-1559 chain', () async {
      final transport = _FakeTransport((method, params) {
        final block = _blockWithBaseFee('0x1')..remove('baseFeePerGas');
        return block;
      });
      final client = PublicClient(transport: transport);
      expect(client.estimateFeesPerGas, throwsStateError);
    });

    test('getFeeHistory decodes hex fields', () async {
      final transport = _FakeTransport((method, params) {
        expect(method, 'eth_feeHistory');
        expect(params, ['0x5', 'latest', <double>[]]);
        return {
          'oldestBlock': '0x1',
          'baseFeePerGas': ['0x1', '0x2', '0x3'],
          'gasUsedRatio': [0.5, 0.6],
        };
      });
      final client = PublicClient(transport: transport);
      final history = await client.getFeeHistory(blockCount: 5);
      expect(history.oldestBlock, BigInt.one);
      expect(history.baseFeePerGas, [BigInt.one, BigInt.two, BigInt.from(3)]);
      expect(history.gasUsedRatio, [0.5, 0.6]);
    });
  });
}
