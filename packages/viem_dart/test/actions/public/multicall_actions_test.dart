import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:viem_dart/abi.dart';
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

class _Node extends Transport {
  _Node(this.onCall) : super(const TransportConfig());
  final Object Function(Map<String, Object?> callObject) onCall;
  int calls = 0;

  @override
  Future<JsonRpcResponse> request(JsonRpcRequest request) async {
    calls++;
    final answer = onCall((request.params.first! as Map).cast());
    return answer is JsonRpcErrorPayload
        ? JsonRpcResponse(id: request.id, error: answer)
        : JsonRpcResponse(id: request.id, result: answer);
  }
}

Future<Object> _thrownBy(Future<Object?> Function() action) async {
  try {
    await action();
  } on Object catch (error) {
    return error;
  }
  fail('expected the call to throw');
}

const _tokenAddress = '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB';

const _resultsType = AbiParameter(
  name: '',
  type: 'tuple[]',
  components: [
    AbiParameter(name: 'success', type: 'bool'),
    AbiParameter(name: 'returnData', type: 'bytes'),
  ],
);

void main() {
  final balanceOf =
      parseAbiItem('function balanceOf(address owner) view returns (uint256)')
          as AbiFunction;

  group('multicall', () {
    test(
      'calls Multicall3 aggregate3 and decodes per-call success/failure',
      () async {
        final ownerA = '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed';
        final ownerB = '0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359';

        final transport = _FakeTransport((method, params) {
          expect(method, 'eth_call');
          final callObject = params[0] as Map;
          expect(callObject['to'], MulticallActions.multicall3Address);

          final successReturnData = encodeAbiParameters(balanceOf.outputs, [
            BigInt.from(1000),
          ]);
          final results = [
            [true, successReturnData],
            [false, Uint8List(0)],
          ];
          return bytesToHex(encodeAbiParameters([_resultsType], [results]));
        });
        final client = PublicClient(transport: transport);

        final results = await client.multicall(
          calls: [
            MulticallCall(
              address: _tokenAddress,
              abi: balanceOf,
              args: [ownerA],
            ),
            MulticallCall(
              address: _tokenAddress,
              abi: balanceOf,
              args: [ownerB],
            ),
          ],
        );

        expect(results, hasLength(2));
        expect(results[0].success, isTrue);
        expect(results[0].result, BigInt.from(1000));
        expect(results[1].success, isFalse);
        expect(results[1].result, isNull);
        // A call that reverted with no data has the revert as its error.
        expect(results[0].error, isNull);
        expect(results[1].error, isA<ContractFunctionExecutionError>());
      },
    );

    test(
      'sends each call with its own encoded calldata and allowFailure flag',
      () async {
        final transport = _FakeTransport((method, params) {
          final callObject = params[0] as Map;
          final data = hexToBytes(callObject['data'] as String);
          final decodedArgs =
              decodeAbiParameters([_aggregate3Input], data.sublist(4)).single
                  as List<Object?>;
          final calls = decodedArgs.cast<List<Object?>>();
          expect(calls, hasLength(1));
          expect(calls[0][0], _tokenAddress); // target
          expect(calls[0][1], true); // allowFailure
          expect(
            (calls[0][2] as List).length,
            greaterThan(0),
          ); // callData bytes

          final results = [
            [
              true,
              encodeAbiParameters(balanceOf.outputs, [BigInt.zero]),
            ],
          ];
          return bytesToHex(encodeAbiParameters([_resultsType], [results]));
        });
        final client = PublicClient(transport: transport);

        await client.multicall(
          calls: [
            MulticallCall(
              address: _tokenAddress,
              abi: balanceOf,
              args: ['0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed'],
            ),
          ],
        );
      },
    );

    group('per-call errors and allowFailure', () {
      const owner = '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed';
      final insufficient =
          parseAbiItem('error Insufficient(uint256 available, uint256 needed)')
              as AbiError;
      final transfer =
          parseAbiItem('function transfer(address to, uint256 amount)')
              as AbiFunction;

      Uint8List balance(int n) =>
          encodeAbiParameters(balanceOf.outputs, [BigInt.from(n)]);

      /// A node answering with [entries] (`[success, returnData]`).
      _Node answering(
        List<List<Object?>> entries, {
        void Function(Map<String, Object?>)? onCall,
      }) => _Node((call) {
        onCall?.call(call);
        return bytesToHex(encodeAbiParameters([_resultsType], [entries]));
      });

      MulticallCall balanceCall([String address = _tokenAddress]) =>
          MulticallCall(address: address, abi: balanceOf, args: [owner]);

      test('always sends allowFailure true to Multicall3', () async {
        late List<List<Object?>> sent;
        final client = PublicClient(
          transport: answering(
            [
              [true, balance(1)],
            ],
            onCall: (call) {
              final data = hexToBytes(call['data']! as String);
              sent =
                  (decodeAbiParameters([
                            _aggregate3Input,
                          ], data.sublist(4)).single
                          as List<Object?>)
                      .cast();
            },
          ),
        );

        await client.multicall(calls: [balanceCall()], allowFailure: false);

        expect(sent.single[1], isTrue);
      });

      test('a reverted call carries a ContractFunctionExecutionError with a '
          'decoded ContractFunctionRevertedError', () async {
        final client = PublicClient(
          transport: answering([
            [true, balance(7)],
            [
              false,
              encodeErrorResult(solidityError, ['nope']),
            ],
            [
              false,
              encodeErrorResult(insufficient, [BigInt.one, BigInt.two]),
            ],
          ]),
        );

        final results = await client.multicall(
          calls: [
            balanceCall(),
            balanceCall(),
            MulticallCall(
              address: _tokenAddress,
              abi: transfer,
              args: [owner, BigInt.one],
              errors: [insufficient],
            ),
          ],
        );

        expect(results[0].success, isTrue);
        expect(results[0].result, BigInt.from(7));
        final error = results[1].error! as ContractFunctionExecutionError;
        expect(error.functionName, 'balanceOf');
        expect(error.contractAddress, _tokenAddress);
        expect(error.args, [owner]);
        final cause = error.cause as ContractFunctionRevertedError;
        expect(cause.reason, 'nope');
        final custom =
            (results[2].error! as ContractFunctionExecutionError).cause
                as ContractFunctionRevertedError;
        expect(custom.data?.errorName, 'Insufficient');
      });

      test('a success with no data for a function with outputs is a '
          'ContractFunctionZeroDataError', () async {
        final client = PublicClient(
          transport: answering([
            [true, Uint8List(0)],
          ]),
        );

        final results = await client.multicall(calls: [balanceCall()]);

        expect(results.single.success, isFalse);
        final error = results.single.error! as ContractFunctionExecutionError;
        expect(error.cause, isA<ContractFunctionZeroDataError>());
      });

      test('a success that does not decode keeps the decoding error as the '
          'cause', () async {
        final client = PublicClient(
          transport: answering([
            [
              true,
              Uint8List.fromList([1, 2, 3]),
            ],
          ]),
        );

        final results = await client.multicall(calls: [balanceCall()]);

        final error = results.single.error! as ContractFunctionExecutionError;
        expect(error.cause, isNot(isA<ContractFunctionRevertedError>()));
        expect(error.cause, isNot(isA<ContractFunctionZeroDataError>()));
      });

      test(
        'allowFailure false throws the first failed call\'s error',
        () async {
          final client = PublicClient(
            transport: answering([
              [true, balance(1)],
              [
                false,
                encodeErrorResult(solidityError, ['first']),
              ],
              [
                false,
                encodeErrorResult(solidityError, ['second']),
              ],
            ]),
          );

          final error = await _thrownBy(
            () => client.multicall(
              calls: [balanceCall(), balanceCall(), balanceCall()],
              allowFailure: false,
            ),
          );

          expect(error, isA<ContractFunctionExecutionError>());
          expect(
            ((error as ContractFunctionExecutionError).cause
                    as ContractFunctionRevertedError)
                .reason,
            'first',
          );
        },
      );

      test('allowFailure false returns plain successes', () async {
        final client = PublicClient(
          transport: answering([
            [true, balance(1)],
          ]),
        );

        final results = await client.multicall(
          calls: [balanceCall()],
          allowFailure: false,
        );

        expect(results.single.success, isTrue);
        expect(results.single.result, BigInt.one);
      });

      test('a failed request is a ContractFunctionExecutionError for '
          'aggregate3, on every call', () async {
        final client = PublicClient(
          transport: _Node(
            (_) => JsonRpcErrorPayload(code: -32000, message: 'boom'),
          ),
        );

        final results = await client.multicall(
          calls: [balanceCall(), balanceCall()],
        );

        expect(results.map((r) => r.success), [false, false]);
        final error = results[0].error! as ContractFunctionExecutionError;
        expect(error.functionName, 'aggregate3');
        expect(error.contractAddress, MulticallActions.multicall3Address);
        expect(error.cause, isA<CallExecutionError>());
        expect(results[1].error, same(error));

        final thrown = await _thrownBy(
          () => client.multicall(calls: [balanceCall()], allowFailure: false),
        );
        expect(
          (thrown as ContractFunctionExecutionError).functionName,
          'aggregate3',
        );
      });

      test('a node revert of the request is a ContractFunctionRevertedError '
          'for aggregate3', () async {
        final client = PublicClient(
          transport: _Node(
            (_) => JsonRpcErrorPayload(
              code: 3,
              message: 'execution reverted',
              data: '0x',
            ),
          ),
        );

        final results = await client.multicall(calls: [balanceCall()]);

        final error = results.single.error! as ContractFunctionExecutionError;
        expect(error.cause, isA<ContractFunctionRevertedError>());
      });

      test('an empty answer to the request is a ContractFunctionZeroDataError '
          'for aggregate3, not a RangeError', () async {
        final client = PublicClient(transport: _Node((_) => '0x'));

        final results = await client.multicall(calls: [balanceCall()]);

        final error = results.single.error! as ContractFunctionExecutionError;
        expect(error.functionName, 'aggregate3');
        expect(error.cause, isA<ContractFunctionZeroDataError>());
      });

      test('a call that cannot be encoded throws before any request without '
          'allowFailure', () async {
        final node = answering([]);
        final client = PublicClient(transport: node);

        final error = await _thrownBy(
          () => client.multicall(
            calls: [
              MulticallCall(
                address: _tokenAddress,
                abi: balanceOf,
                args: const ['not an address'],
              ),
            ],
            allowFailure: false,
          ),
        );

        expect(error, isA<ContractFunctionExecutionError>());
        expect(
          (error as ContractFunctionExecutionError).cause,
          isA<InvalidAddressError>(),
        );
        expect(node.calls, 0);
      });

      test(
        'a call that cannot be encoded is sent with empty call data and '
        'reports zero data whatever the node answers for it, as viem does',
        () async {
          // The empty call data runs the target's fallback, which here succeeds
          // with data (entry 0 of the first run) or reverts (second run).
          for (final answer in [
            [true, balance(5)],
            [
              false,
              encodeErrorResult(solidityError, ['fallback']),
            ],
          ]) {
            late List<List<Object?>> sent;
            final client = PublicClient(
              transport: answering(
                [
                  answer,
                  [true, balance(3)],
                ],
                onCall: (call) {
                  final data = hexToBytes(call['data']! as String);
                  sent =
                      (decodeAbiParameters([
                                _aggregate3Input,
                              ], data.sublist(4)).single
                              as List<Object?>)
                          .cast();
                },
              ),
            );

            final results = await client.multicall(
              calls: [
                MulticallCall(
                  address: _tokenAddress,
                  abi: balanceOf,
                  args: const ['not an address'],
                ),
                balanceCall(),
              ],
            );

            expect((sent[0][2] as List), isEmpty);
            expect(results[0].success, isFalse);
            final error = results[0].error! as ContractFunctionExecutionError;
            expect(error.cause, isA<ContractFunctionZeroDataError>());
            expect(results[1].result, BigInt.from(3));
          }
        },
      );

      test('allowFailure false throws a failure that is not a revert, ahead '
          'of a later revert', () async {
        final client = PublicClient(
          transport: answering([
            [true, balance(1)],
            [true, Uint8List(0)],
            [
              false,
              encodeErrorResult(solidityError, ['later']),
            ],
          ]),
        );

        final error = await _thrownBy(
          () => client.multicall(
            calls: [balanceCall(), balanceCall(), balanceCall()],
            allowFailure: false,
          ),
        );

        expect(
          (error as ContractFunctionExecutionError).cause,
          isA<ContractFunctionZeroDataError>(),
        );
      });

      for (final entries in [
        <List<Object?>>[
          [true, balance(1)],
        ],
        <List<Object?>>[
          [true, balance(1)],
          [true, balance(2)],
          [true, balance(3)],
        ],
      ]) {
        for (final allowFailure in [true, false]) {
          test('${entries.length} results for 2 calls throw "multicall '
              'results mismatch" (allowFailure: $allowFailure)', () async {
            final client = PublicClient(transport: answering(entries));

            final error = await _thrownBy(
              () => client.multicall(
                calls: [balanceCall(), balanceCall()],
                allowFailure: allowFailure,
              ),
            );

            expect(error, isA<ViemError>());
            expect(
              (error as ViemError).shortMessage,
              'multicall results mismatch',
            );
          });
        }
      }
    });
  });
}

const _aggregate3Input = AbiParameter(
  name: '',
  type: 'tuple[]',
  components: [
    AbiParameter(name: 'target', type: 'address'),
    AbiParameter(name: 'allowFailure', type: 'bool'),
    AbiParameter(name: 'callData', type: 'bytes'),
  ],
);
