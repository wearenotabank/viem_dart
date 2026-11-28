import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:viem_dart/abi.dart';
import 'package:viem_dart/accounts.dart';
import 'package:viem_dart/utils.dart';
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

/// A node answering `eth_newFilter`, then `eth_getFilterChanges` with
/// [first] once and [later] on every further poll.
_FakeTransport _watchTransport(List<Object?> first, Object? later) {
  var polls = 0;
  return _FakeTransport(
    (method, params) => switch (method) {
      'eth_newFilter' => '0xfilter',
      'eth_getFilterChanges' => polls++ == 0 ? first : [later],
      'eth_uninstallFilter' => true,
      _ => throw StateError('unexpected method $method'),
    },
  );
}

void main() {
  final balanceOf =
      parseAbiItem('function balanceOf(address owner) view returns (uint256)')
          as AbiFunction;
  final transfer =
      parseAbiItem(
            'function transfer(address to, uint256 amount) returns (bool)',
          )
          as AbiFunction;
  final multiOutput =
      parseAbiItem(
            'function stats() view returns (uint256 total, uint256 count)',
          )
          as AbiFunction;
  final transferEvent =
      parseAbiItem(
            'event Transfer(address indexed from, address indexed to, uint256 value)',
          )
          as AbiEvent;

  group('readContract', () {
    test('encodes the call data and decodes a single output', () async {
      final transport = _FakeTransport((method, params) {
        expect(method, 'eth_call');
        final callObject = (params[0] as Map)['data'] as String;
        expect(
          callObject,
          startsWith('0x70a08231'),
        ); // balanceOf(address) selector
        return '0x000000000000000000000000000000000000000000000000000000000000002a';
      });
      final client = PublicClient(transport: transport);

      final result = await client.readContract(
        address: '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB',
        abi: balanceOf,
        args: ['0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed'],
      );
      expect(result, BigInt.from(42));
    });

    test('returns a List for multi-output functions', () async {
      final transport = _FakeTransport((method, params) {
        return bytesToHex(
          encodeAbiParameters(multiOutput.outputs, [
            BigInt.from(100),
            BigInt.from(2),
          ]),
        );
      });
      final client = PublicClient(transport: transport);

      final result = await client.readContract(
        address: '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB',
        abi: multiOutput,
      );
      expect(result, [BigInt.from(100), BigInt.from(2)]);
    });
  });

  group('readContract with multicallBatch', () {
    const resultsType = AbiParameter(
      name: '',
      type: 'tuple[]',
      components: [
        AbiParameter(name: 'success', type: 'bool'),
        AbiParameter(name: 'returnData', type: 'bytes'),
      ],
    );

    test(
      'combines concurrent calls sharing a block context into one multicall',
      () async {
        var ethCallCount = 0;
        final transport = _FakeTransport((method, params) {
          expect(method, 'eth_call');
          ethCallCount++;
          final callObject = params[0] as Map;
          expect(callObject['to'], MulticallActions.multicall3Address);

          final results = [
            [
              true,
              encodeAbiParameters(balanceOf.outputs, [BigInt.from(1)]),
            ],
            [
              true,
              encodeAbiParameters(balanceOf.outputs, [BigInt.from(2)]),
            ],
          ];
          return bytesToHex(encodeAbiParameters([resultsType], [results]));
        });
        final client = PublicClient(
          transport: transport,
          multicallBatch: const MulticallBatchConfig(),
        );

        final first = client.readContract(
          address: '0xab798a4d408a373b7c3ddc0ac4bdd9daac241243',
          abi: balanceOf,
          args: ['0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed'],
        );
        final second = client.readContract(
          address: '0xf666b8d00471fdb83eb7407577b8e37ff67e366b',
          abi: balanceOf,
          args: ['0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359'],
        );

        expect(await first, BigInt.one);
        expect(await second, BigInt.two);
        expect(ethCallCount, 1);
      },
    );

    test('calls with different block contexts are not combined', () async {
      var ethCallCount = 0;
      final transport = _FakeTransport((method, params) {
        ethCallCount++;
        final callObject = params[0] as Map;
        // Neither call was worth batching alone, so both go direct to
        // the contract address, not through Multicall3.
        expect(callObject['to'], isNot(MulticallActions.multicall3Address));
        return bytesToHex(
          encodeAbiParameters(balanceOf.outputs, [BigInt.from(1)]),
        );
      });
      final client = PublicClient(
        transport: transport,
        multicallBatch: const MulticallBatchConfig(),
      );

      final atLatest = client.readContract(
        address: '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB',
        abi: balanceOf,
        args: ['0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed'],
      );
      final atBlockOne = client.readContract(
        address: '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB',
        abi: balanceOf,
        args: ['0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed'],
        blockNumber: BigInt.one,
      );

      await Future.wait([atLatest, atBlockOne]);
      expect(ethCallCount, 2);
    });

    test('a reverted call in a batch throws ContractFunctionRevertedError '
        'without affecting the others', () async {
      final transport = _FakeTransport((method, params) {
        final results = [
          [
            true,
            encodeAbiParameters(balanceOf.outputs, [BigInt.from(1)]),
          ],
          [false, Uint8List(0)],
        ];
        return bytesToHex(encodeAbiParameters([resultsType], [results]));
      });
      final client = PublicClient(
        transport: transport,
        multicallBatch: const MulticallBatchConfig(),
      );

      final ok = client.readContract(
        address: '0xab798a4d408a373b7c3ddc0ac4bdd9daac241243',
        abi: balanceOf,
        args: ['0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed'],
      );
      final reverted = client.readContract(
        address: '0xf666b8d00471fdb83eb7407577b8e37ff67e366b',
        abi: balanceOf,
        args: ['0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359'],
      );

      expect(await ok, BigInt.one);
      await expectLater(
        reverted,
        throwsA(
          isA<ContractFunctionExecutionError>().having(
            (e) => e.cause,
            'cause',
            isA<ContractFunctionRevertedError>(),
          ),
        ),
      );
    });

    group('a reverted call in a batch carries its revert data', () {
      Future<Object> revertOf(Uint8List returnData) async {
        final transport = _FakeTransport((method, params) {
          final results = [
            [false, returnData],
            [false, returnData],
          ];
          return bytesToHex(encodeAbiParameters([resultsType], [results]));
        });
        final client = PublicClient(
          transport: transport,
          multicallBatch: const MulticallBatchConfig(),
        );
        final calls = [
          for (final address in [
            '0xab798a4d408a373b7c3ddc0ac4bdd9daac241243',
            '0xf666b8d00471fdb83eb7407577b8e37ff67e366b',
          ])
            client
                .readContract(
                  address: address,
                  abi: balanceOf,
                  args: ['0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed'],
                )
                .then<Object>((v) => v!, onError: (Object e) => e),
        ];
        return (await Future.wait(calls)).first;
      }

      ContractFunctionRevertedError causeOf(Object error) {
        final wrapped = error as ContractFunctionExecutionError;
        expect(wrapped.functionName, 'balanceOf');
        expect(wrapped.contractAddress, isNotNull);
        expect(wrapped.args, ['0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed']);
        return wrapped.cause as ContractFunctionRevertedError;
      }

      test(
        'an Error(string) revert keeps its data and decodes the reason',
        () async {
          final data = Uint8List.fromList([
            0x08, 0xc3, 0x79, 0xa0, //
            ...encodeAbiParameters(
              const [AbiParameter(name: '', type: 'string')],
              ['boom'],
            ),
          ]);

          final error = causeOf(await revertOf(data));

          expect(error.raw, data);
          expect(error.reason, 'boom');
          expect(error.functionName, 'balanceOf');
        },
      );

      test('a custom-error revert keeps its data and is not decoded without '
          'the error', () async {
        final nope = parseAbiItem('error Nope(uint256 code)') as AbiError;
        final data = encodeErrorResult(nope, [BigInt.from(42)]);

        final error = causeOf(await revertOf(data));

        expect(error.reason, isNull);
        expect(error.data, isNull);
        expect(error.signature, bytesToHex(data.sublist(0, 4)));
        expect(decodeErrorResult(nope, error.raw!), [BigInt.from(42)]);
      });

      test('a bare revert has empty data and no reason', () async {
        final error = causeOf(await revertOf(Uint8List(0)));

        expect(error.raw, isEmpty);
        expect(error.reason, isNull);
      });

      test(
        'malformed Error(string) data keeps the data and drops the reason',
        () async {
          final data = Uint8List.fromList([0x08, 0xc3, 0x79, 0xa0, 0x01]);

          final error = causeOf(await revertOf(data));

          expect(error.raw, data);
          expect(error.reason, isNull);
        },
      );
    });

    test('flushes early once batchSize is reached, without waiting', () async {
      var ethCallCount = 0;
      final transport = _FakeTransport((method, params) {
        ethCallCount++;
        final results = [
          [
            true,
            encodeAbiParameters(balanceOf.outputs, [BigInt.one]),
          ],
          [
            true,
            encodeAbiParameters(balanceOf.outputs, [BigInt.two]),
          ],
        ];
        return bytesToHex(encodeAbiParameters([resultsType], [results]));
      });
      final client = PublicClient(
        transport: transport,
        multicallBatch: const MulticallBatchConfig(
          batchSize: 2,
          wait: Duration(seconds: 30),
        ),
      );

      final results = await Future.wait([
        client.readContract(
          address: '0xab798a4d408a373b7c3ddc0ac4bdd9daac241243',
          abi: balanceOf,
          args: ['0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed'],
        ),
        client.readContract(
          address: '0xf666b8d00471fdb83eb7407577b8e37ff67e366b',
          abi: balanceOf,
          args: ['0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359'],
        ),
      ]);

      expect(results, [BigInt.one, BigInt.two]);
      expect(ethCallCount, 1);
    });
  });

  group('simulateContract', () {
    test('sends from/value and decodes the result', () async {
      final transport = _FakeTransport((method, params) {
        final callObject = params[0] as Map;
        expect(
          callObject['from'],
          '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed',
        );
        expect(
          callObject['data'],
          startsWith('0xa9059cbb'),
        ); // transfer selector
        return '0x0000000000000000000000000000000000000000000000000000000000000001';
      });
      final client = PublicClient(transport: transport);

      final result = await client.simulateContract(
        address: '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB',
        abi: transfer,
        args: ['0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359', BigInt.from(1000)],
        from: '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed',
      );
      expect(result, true);
    });
  });

  group('writeContract', () {
    Map<String, Object?> blockWithBaseFee() => {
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

    test(
      'encodes the call, sends it as a transaction, returns the hash',
      () async {
        final account = privateKeyToAccount(hexToBytes(padHex('0x1')));
        const contractAddress = '0x70997970c51812dc3a010c7d01b50e0d17dc79c8';
        String? sentData;

        final transport = _FakeTransport((method, params) {
          switch (method) {
            case 'eth_getBlockByNumber':
              return blockWithBaseFee();
            case 'eth_maxPriorityFeePerGas':
              return '0x59682f00';
            case 'eth_getTransactionCount':
              return '0x0';
            case 'eth_estimateGas':
              sentData = (params[0] as Map)['data'] as String;
              return '0x5208';
            case 'eth_chainId':
              return '0x1';
            case 'eth_sendRawTransaction':
              return '0xtxhash';
            default:
              throw StateError('unexpected method $method');
          }
        });
        final client = WalletClient(transport: transport, account: account);

        final hash = await client.writeContract(
          address: contractAddress,
          abi: transfer,
          args: [
            '0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359',
            BigInt.from(1000),
          ],
        );

        expect(hash, '0xtxhash');
        expect(sentData, startsWith('0xa9059cbb')); // transfer selector
      },
    );
  });

  group('deployContract', () {
    Map<String, Object?> blockWithBaseFee() => {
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

    test('deploys raw bytecode with no constructor args', () async {
      final account = privateKeyToAccount(hexToBytes(padHex('0x1')));
      final bytecode = hexToBytes('0x60806040');
      String? sentTo;
      String? sentData;

      final transport = _FakeTransport((method, params) {
        switch (method) {
          case 'eth_getBlockByNumber':
            return blockWithBaseFee();
          case 'eth_maxPriorityFeePerGas':
            return '0x59682f00';
          case 'eth_getTransactionCount':
            return '0x0';
          case 'eth_estimateGas':
            final callObject = params[0] as Map;
            sentTo = callObject['to'] as String?;
            sentData = callObject['data'] as String;
            return '0x5208';
          case 'eth_chainId':
            return '0x1';
          case 'eth_sendRawTransaction':
            return '0xtxhash';
          default:
            throw StateError('unexpected method $method');
        }
      });
      final client = WalletClient(transport: transport, account: account);

      final hash = await client.deployContract(bytecode: bytecode);

      expect(hash, '0xtxhash');
      expect(sentTo, isNull); // contract creation: no `to`
      expect(sentData, bytesToHex(bytecode));
    });

    test('appends ABI-encoded constructor args to the bytecode', () async {
      final account = privateKeyToAccount(hexToBytes(padHex('0x1')));
      final bytecode = hexToBytes('0x60806040');
      final constructor =
          parseAbiItem('constructor(address owner, uint256 supply)')
              as AbiConstructor;
      String? sentData;

      final transport = _FakeTransport((method, params) {
        switch (method) {
          case 'eth_getBlockByNumber':
            return blockWithBaseFee();
          case 'eth_maxPriorityFeePerGas':
            return '0x59682f00';
          case 'eth_getTransactionCount':
            return '0x0';
          case 'eth_estimateGas':
            sentData = (params[0] as Map)['data'] as String;
            return '0x5208';
          case 'eth_chainId':
            return '0x1';
          case 'eth_sendRawTransaction':
            return '0xtxhash';
          default:
            throw StateError('unexpected method $method');
        }
      });
      final client = WalletClient(transport: transport, account: account);

      await client.deployContract(
        bytecode: bytecode,
        abi: constructor,
        args: ['0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359', BigInt.from(1000)],
      );

      final expectedArgs = encodeAbiParameters(constructor.inputs, [
        '0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359',
        BigInt.from(1000),
      ]);
      expect(
        sentData,
        bytesToHex(bytecode) + bytesToHex(expectedArgs).substring(2),
      );
    });
  });

  group('watchContractEvent arguments', () {
    test('an invalid argument is an error event, not a throw at the call', () {
      final client = PublicClient(
        transport: _FakeTransport((method, params) => throw StateError('no')),
      );
      late final Stream<Map<String, Object?>> stream;
      expect(
        () => stream = client.watchContractEvent(
          address: '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB',
          event: transferEvent,
          args: {'from': 'not-an-address'},
        ),
        returnsNormally,
      );
      expect(stream, emitsInOrder([emitsError(isA<Object>()), emitsDone]));
    });
  });

  group('getContractEvents', () {
    test('filters by the event signature and decodes returned logs', () async {
      final transport = _FakeTransport((method, params) {
        expect(method, 'eth_getLogs');
        final filter = params[0] as Map;
        expect(filter['address'], '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB');
        final topics = filter['topics'] as List;
        expect(topics[0], isNotNull); // signature hash always present

        return [
          {
            'address': '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB',
            'topics': [topics[0], padHex('0xabc'), padHex('0xdef')],
            'data': bytesToHex(
              encodeAbiParameters(
                [const AbiParameter(name: 'value', type: 'uint256')],
                [BigInt.from(500)],
              ),
            ),
          },
        ];
      });
      final client = PublicClient(transport: transport);

      final events = await client.getContractEvents(
        address: '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB',
        event: transferEvent,
      );
      expect(events, hasLength(1));
      expect(events.single['value'], BigInt.from(500));
    });

    group(
      'a log that does not fit the event (viem: strict defaults to false)',
      () {
        // ERC-721's `Transfer` indexes the token id; an ERC-20 contract emits
        // the same signature hash with the value in the data instead.
        final erc721 =
            parseAbiItem(
                  'event Transfer(address indexed from, address indexed to, uint256 indexed tokenId)',
                )
                as AbiEvent;
        const token = '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB';
        final from = padHex('0x5aaeb6053f3e94c9b9a09f33669435e7ef1beaed');
        final to = padHex('0xfb6916095ca1df60bb79ce92ce3ea74c37c5d359');
        final signature = encodeEventTopics(erc721).first!;
        final fitting = <String, Object?>{
          'address': token,
          'topics': [signature, from, to, padHex('0x7')],
          'data': '0x',
        };
        final unfit = <String, Object?>{
          'address': token,
          'topics': [signature, from, to],
          'data': bytesToHex(
            encodeAbiParameters(
              [const AbiParameter(name: 'value', type: 'uint256')],
              [BigInt.from(5)],
            ),
          ),
        };

        test(
          'getContractEvents keeps it by default, decoded as far as it goes',
          () async {
            final client = PublicClient(
              transport: _FakeTransport((method, params) => [fitting, unfit]),
            );
            final events = await client.getContractEvents(
              address: token,
              event: erc721,
            );
            expect(events, hasLength(2));
            expect(events[0]['tokenId'], BigInt.from(7));
            // The missing indexed value is read from the data, as viem does.
            expect(events[1]['tokenId'], BigInt.from(5));
          },
        );

        test(
          'getContractEvents skips it with strict: true, without failing',
          () async {
            final client = PublicClient(
              transport: _FakeTransport((method, params) => [fitting, unfit]),
            );
            final events = await client.getContractEvents(
              address: token,
              event: erc721,
              strict: true,
            );
            expect(events, hasLength(1));
            expect(events.single['tokenId'], BigInt.from(7));
          },
        );

        test(
          'watchContractEvent keeps it by default and keeps polling',
          () async {
            final client = PublicClient(
              transport: _watchTransport([fitting, unfit], fitting),
            );
            final events = await client
                .watchContractEvent(
                  address: token,
                  event: erc721,
                  pollingInterval: const Duration(milliseconds: 5),
                )
                .take(3)
                .toList();
            expect(events.map((e) => e['tokenId']), [
              BigInt.from(7),
              BigInt.from(5),
              BigInt.from(7),
            ]);
          },
        );

        test(
          'watchContractEvent: cancel returns well inside one interval',
          () async {
            final client = PublicClient(
              transport: _watchTransport([fitting], fitting),
            );
            final subscription = client
                .watchContractEvent(
                  address: token,
                  event: erc721,
                  pollingInterval: const Duration(seconds: 30),
                )
                .listen((_) {});
            await Future<void>.delayed(const Duration(milliseconds: 50));
            await subscription.cancel().timeout(const Duration(seconds: 2));
          },
        );

        test(
          'watchContractEvent skips it with strict: true; the stream stays open',
          () async {
            final client = PublicClient(
              transport: _watchTransport([fitting, unfit], fitting),
            );
            final events = await client
                .watchContractEvent(
                  address: token,
                  event: erc721,
                  pollingInterval: const Duration(milliseconds: 5),
                  strict: true,
                )
                .take(2)
                .toList();
            expect(events.map((e) => e['tokenId']), [
              BigInt.from(7),
              BigInt.from(7),
            ]);
          },
        );

        test(
          'data that cannot be decoded: kept by default, skipped when strict',
          () async {
            final said =
                parseAbiItem('event Said(address indexed from, string s)')
                    as AbiEvent;
            final data = Uint8List.fromList(
              encodeAbiParameters(
                [const AbiParameter(name: 's', type: 'string')],
                ['hello'],
              ),
            );
            final garbled = <String, Object?>{
              'address': token,
              'topics': [encodeEventTopics(said).first!, from],
              'data': bytesToHex(data.sublist(0, 40)),
            };
            final client = PublicClient(
              transport: _FakeTransport((method, params) => [garbled]),
            );
            final kept = await client.getContractEvents(
              address: token,
              event: said,
            );
            expect(kept, hasLength(1));
            expect(kept.single.keys, ['from']);
            expect(
              await client.getContractEvents(
                address: token,
                event: said,
                strict: true,
              ),
              isEmpty,
            );
          },
        );

        group('a malformed log (viem: skipped, or kept with no arguments)', () {
          final shortTopic = <String, Object?>{
            'address': token,
            'topics': [signature, from, '0x${'00' * 31}', padHex('0x7')],
            'data': '0x',
          };
          final badData = <String, Object?>{
            'address': token,
            'topics': [signature, from, to],
            'data': '0xzz',
          };
          final otherEvent = <String, Object?>{
            'address': token,
            'topics': [padHex('0x1234'), from, to, padHex('0x7')],
            'data': '0x',
          };
          final noTopics = <String, Object?>{
            'address': token,
            'topics': <String>[],
            'data': '0x',
          };
          final malformed = [shortTopic, badData, otherEvent, noTopics];

          test(
            'getContractEvents keeps the first two, skips the rest',
            () async {
              final client = PublicClient(
                transport: _FakeTransport((method, params) => malformed),
              );
              final events = await client.getContractEvents(
                address: token,
                event: erc721,
              );
              // A 31-byte topic: nothing decodes, empty arguments.
              expect(events[0], isEmpty);
              // Data that is not hex: the topics still decode, the argument
              // read from the data is left out.
              expect(events[1].keys, ['from', 'to']);
              expect(events, hasLength(2));
            },
          );

          test('getContractEvents with args skips a kept log that lacks the '
              'filtered argument', () async {
            final client = PublicClient(
              transport: _FakeTransport(
                (method, params) => [shortTopic, badData, fitting],
              ),
            );
            final events = await client.getContractEvents(
              address: token,
              event: erc721,
              args: {'from': '0x5aaeb6053f3e94c9b9a09f33669435e7ef1beaed'},
            );
            // The 31-byte topic log decodes to {}: no `from`, so dropped.
            expect(events, hasLength(2));
            expect(events[0].keys, ['from', 'to']);
            expect(events[1]['tokenId'], BigInt.from(7));
          });

          test('getContractEvents with strict: true skips all four', () async {
            final client = PublicClient(
              transport: _FakeTransport((method, params) => malformed),
            );
            expect(
              await client.getContractEvents(
                address: token,
                event: erc721,
                strict: true,
              ),
              isEmpty,
            );
          });

          test(
            'watchContractEvent stays open and emits what viem keeps',
            () async {
              final client = PublicClient(
                transport: _watchTransport(malformed, fitting),
              );
              final events = await client
                  .watchContractEvent(
                    address: token,
                    event: erc721,
                    pollingInterval: const Duration(milliseconds: 5),
                  )
                  .take(3)
                  .toList();
              expect(events[0], isEmpty);
              expect(events[1].keys, ['from', 'to']);
              expect(events[2]['tokenId'], BigInt.from(7));
            },
          );

          test('watchContractEvent with strict: true stays open', () async {
            final client = PublicClient(
              transport: _watchTransport(malformed, fitting),
            );
            final events = await client
                .watchContractEvent(
                  address: token,
                  event: erc721,
                  pollingInterval: const Duration(milliseconds: 5),
                  strict: true,
                )
                .take(1)
                .toList();
            expect(events.single['tokenId'], BigInt.from(7));
          });

          test('an anonymous event is skipped when it does not fit', () async {
            final anon =
                parseAbiItem('event Ping(address indexed from) anonymous')
                    as AbiEvent;
            final client = PublicClient(
              transport: _FakeTransport(
                (method, params) => [
                  {
                    'address': token,
                    'topics': [from],
                    'data': '0x',
                  },
                  {
                    'address': token,
                    'topics': [from, to],
                    'data': '0x',
                  },
                  {
                    'address': token,
                    'topics': ['0x12'],
                    'data': '0x',
                  },
                ],
              ),
            );
            final events = await client.getContractEvents(
              address: token,
              event: anon,
            );
            expect(events, hasLength(1));
            expect(events.single.keys, ['from']);
          });
        });

        test('Contract.getEvents passes strict on', () async {
          final contract = getContract(
            client: PublicClient(
              transport: _FakeTransport((method, params) => [fitting, unfit]),
            ),
            address: token,
            abi: [erc721],
          );
          expect(await contract.getEvents('Transfer'), hasLength(2));
          expect(
            await contract.getEvents('Transfer', strict: true),
            hasLength(1),
          );
        });

        test('Contract.watchEvent passes strict on', () async {
          final contract = getContract(
            client: PublicClient(
              transport: _watchTransport([fitting, unfit], fitting),
            ),
            address: token,
            abi: [erc721],
          );
          const interval = Duration(milliseconds: 5);
          final kept = await contract
              .watchEvent('Transfer', pollingInterval: interval)
              .take(3)
              .toList();
          expect(kept.map((e) => e['tokenId']), [
            BigInt.from(7),
            BigInt.from(5),
            BigInt.from(7),
          ]);

          final strict = getContract(
            client: PublicClient(
              transport: _watchTransport([fitting, unfit], fitting),
            ),
            address: token,
            abi: [erc721],
          );
          final skipped = await strict
              .watchEvent('Transfer', pollingInterval: interval, strict: true)
              .take(2)
              .toList();
          expect(skipped.map((e) => e['tokenId']), [
            BigInt.from(7),
            BigInt.from(7),
          ]);
        });
      },
    );
  });
}
