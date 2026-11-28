import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:viem_dart/abi.dart';
import 'package:viem_dart/utils.dart';
import 'package:viem_dart/viem_dart.dart';

/// A node answering every `eth_call` with [onCall]: a result string, or a
/// [JsonRpcErrorPayload] for an `error` response.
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

JsonRpcErrorPayload _revert(String message, {int code = 3, Object? data}) =>
    JsonRpcErrorPayload(code: code, message: message, data: data);

const _token = '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB';
const _owner = '0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed';

final _balanceOf =
    parseAbiItem('function balanceOf(address owner) view returns (uint256)')
        as AbiFunction;
final _transfer =
    parseAbiItem('function transfer(address to, uint256 amount)')
        as AbiFunction;
final _insufficient =
    parseAbiItem('error Insufficient(uint256 available, uint256 needed)')
        as AbiError;

String _errorString(String reason) => bytesToHex(
  Uint8List.fromList([
    0x08, 0xc3, 0x79, 0xa0, //
    ...encodeAbiParameters(
      const [AbiParameter(name: '', type: 'string')],
      [reason],
    ),
  ]),
);

final _insufficientData = bytesToHex(
  encodeErrorResult(_insufficient, [BigInt.from(1), BigInt.from(5)]),
);

/// The error [action] throws.
Future<Object> _thrownBy(Future<Object?> Function() action) async {
  try {
    await action();
  } on Object catch (error) {
    return error;
  }
  fail('expected the call to throw');
}

ContractFunctionRevertedError _revertedCause(Object error) {
  final wrapped = error as ContractFunctionExecutionError;
  expect(wrapped.cause, isA<ContractFunctionRevertedError>());
  return wrapped.cause as ContractFunctionRevertedError;
}

void main() {
  group('call', () {
    test(
      'wraps a revert in a CallExecutionError with the call arguments',
      () async {
        final client = PublicClient(
          transport: _Node(
            (_) => _revert('execution reverted: no way', data: '0x1234'),
          ),
        );

        final error =
            await _thrownBy(
                  () => client.call(
                    from: _owner,
                    to: _token,
                    data: '0xdeadbeef',
                    value: BigInt.from(10).pow(18),
                    gas: BigInt.from(21000),
                  ),
                )
                as CallExecutionError;

        final revert = error.cause as ExecutionRevertedError;
        expect(revert.shortMessage, 'Execution reverted with reason: no way.');
        expect(error.shortMessage, revert.shortMessage);
        // The node's error, with the revert data, stays reachable.
        final rpc = error.walk((e) => e is RpcError)! as RpcError;
        expect(rpc.code, 3);
        expect(rpc.revertData, '0x1234');
        expect(rpc.details, 'execution reverted: no way');
        expect(error.to, _token);
        expect(error.data, '0xdeadbeef');
        expect(
          error.metaMessages.join('\n'),
          allOf(
            contains('Raw Call Arguments:'),
            contains('from:   $_owner'),
            contains('to:     $_token'),
            contains('value:  1 ETH'),
            contains('data:   0xdeadbeef'),
            contains('gas:    21000'),
          ),
        );
      },
    );

    test("shows the client chain's currency symbol for the value", () async {
      final client = PublicClient(
        transport: _Node((_) => _revert('execution reverted')),
        chain: Chain(
          id: 137,
          name: 'Polygon',
          nativeCurrency: const NativeCurrency(
            name: 'POL',
            symbol: 'POL',
            decimals: 18,
          ),
          rpcUrls: const [],
        ),
      );
      final error =
          await _thrownBy(
                () => client.call(to: _token, value: BigInt.from(10).pow(18)),
              )
              as CallExecutionError;
      expect(error.metaMessages.join('\n'), contains('value:  1 POL'));
    });

    test('a bare revert reads "for an unknown reason"', () async {
      final client = PublicClient(
        transport: _Node((_) => _revert('execution reverted')),
      );
      final error =
          await _thrownBy(() => client.call(to: _token)) as CallExecutionError;
      expect(
        (error.cause as ExecutionRevertedError).shortMessage,
        'Execution reverted for an unknown reason.',
      );
    });

    test(
      'a revert worded by the node without code 3 is a revert too',
      () async {
        final client = PublicClient(
          transport: _Node((_) => _revert('Execution Reverted', code: -32000)),
        );
        final error =
            await _thrownBy(() => client.call(to: _token))
                as CallExecutionError;
        expect(error.cause, isA<ExecutionRevertedError>());
      },
    );

    test(
      'any other failure is wrapped with the original error as cause',
      () async {
        final client = PublicClient(
          transport: _Node((_) => _revert('rate limit exceeded', code: -32005)),
        );
        final error =
            await _thrownBy(() => client.call(to: _token))
                as CallExecutionError;
        expect(error.cause, isA<RpcError>());
        expect((error.cause as RpcError).code, -32005);
        expect(error.shortMessage, (error.cause as RpcError).shortMessage);
      },
    );

    test(
      'an invalid address is thrown unwrapped, before any request',
      () async {
        final node = _Node((_) => '0x');
        final client = PublicClient(transport: node);
        await expectLater(
          client.call(to: '0xnope'),
          throwsA(isA<InvalidAddressError>()),
        );
        expect(node.calls, 0);
      },
    );
  });

  group('readContract', () {
    PublicClient clientAnswering(Object answer) =>
        PublicClient(transport: _Node((_) => answer));

    test('wraps a revert with a reason, carrying what viem carries', () async {
      final data = _errorString('not enough');
      final client = clientAnswering(_revert('execution reverted', data: data));

      final error =
          await _thrownBy(
                () => client.readContract(
                  address: _token,
                  abi: _balanceOf,
                  args: [_owner],
                ),
              )
              as ContractFunctionExecutionError;

      expect(error.functionName, 'balanceOf');
      expect(error.contractAddress, _token);
      expect(error.args, [_owner]);
      expect(error.abi, _balanceOf);
      expect(error.sender, isNull);
      final revert = error.cause as ContractFunctionRevertedError;
      expect(revert.reason, 'not enough');
      expect(revert.raw, hexToBytes(data));
      expect(revert.data!.errorName, 'Error');
      expect(
        revert.shortMessage,
        'The contract function "balanceOf" reverted with the following '
        'reason:\nnot enough',
      );
      expect(error.shortMessage, revert.shortMessage);
      // The cause chain reaches the call and the node's error.
      expect(revert.cause, isA<CallExecutionError>());
      final rpc = error.walk((e) => e is RpcError)! as RpcError;
      expect(rpc.details, 'execution reverted');
      expect(
        error.metaMessages.join('\n'),
        allOf(
          contains('Contract Call:'),
          contains('address:   $_token'),
          contains('function:  balanceOf(address owner)'),
          contains('args:               ($_owner)'),
        ),
      );
    });

    test('a matched selector with undecodable arguments makes the decoding '
        'error the cause and drops the call chain, as in viem', () async {
      final data = bytesToHex(
        Uint8List.fromList([
          ...encodeErrorResult(_insufficient, [
            BigInt.one,
            BigInt.two,
          ]).sublist(0, 4),
          1,
        ]),
      );
      final client = clientAnswering(_revert('execution reverted', data: data));

      final error = await _thrownBy(
        () => client.readContract(
          address: _token,
          abi: _balanceOf,
          args: [_owner],
          errors: [_insufficient],
        ),
      );

      final revert = _revertedCause(error);
      expect(revert.cause, isA<AbiDecodingDataSizeTooSmallError>());
      expect(
        revert.shortMessage,
        'The contract function "balanceOf" reverted.',
      );
      final wrapped = error as ContractFunctionExecutionError;
      expect(wrapped.walk((e) => e is RpcError), isNull);
      expect(wrapped.walk((e) => e is ExecutionRevertedError), isNull);
      expect(wrapped.walk((e) => e is CallExecutionError), isNull);
    });

    test('decodes a custom error that the ABI lists', () async {
      final client = clientAnswering(
        _revert('execution reverted', data: _insufficientData),
      );

      final error = await _thrownBy(
        () => client.readContract(
          address: _token,
          abi: _balanceOf,
          args: [_owner],
          errors: [_insufficient],
        ),
      );

      final revert = _revertedCause(error);
      expect(revert.data!.errorName, 'Insufficient');
      expect(revert.data!.args, [BigInt.one, BigInt.from(5)]);
      expect(revert.reason, isNull);
      expect(revert.signature, isNull);
      expect(revert.raw, hexToBytes(_insufficientData));
      expect(
        revert.metaMessages,
        contains('Error: Insufficient(uint256 available, uint256 needed)'),
      );
    });

    test(
      'names the signature of a custom error the ABI does not list',
      () async {
        final client = clientAnswering(
          _revert('execution reverted', data: _insufficientData),
        );

        final error = await _thrownBy(
          () => client.readContract(
            address: _token,
            abi: _balanceOf,
            args: [_owner],
          ),
        );

        final revert = _revertedCause(error);
        final selector = _insufficientData.substring(0, 10);
        expect(revert.signature, selector);
        expect(revert.data, isNull);
        // The node's error stays reachable, although the data did not decode.
        expect(revert.walk((e) => e is RpcError), isA<RpcError>());
        expect(revert.raw, hexToBytes(_insufficientData));
        expect(
          revert.shortMessage,
          'The contract function "balanceOf" reverted with the following '
          'signature:\n$selector',
        );
      },
    );

    test(
      'a revert without data takes the node message as the reason',
      () async {
        final bare = clientAnswering(_revert('execution reverted'));
        final plain = _revertedCause(
          await _thrownBy(
            () => bare.readContract(
              address: _token,
              abi: _balanceOf,
              args: [_owner],
            ),
          ),
        );
        expect(plain.raw, isNull);
        expect(
          plain.shortMessage,
          'The contract function "balanceOf" reverted.',
        );

        final reasoned = clientAnswering(
          _revert('execution reverted: paused', code: -32603),
        );
        final withReason = _revertedCause(
          await _thrownBy(
            () => reasoned.readContract(
              address: _token,
              abi: _balanceOf,
              args: [_owner],
            ),
          ),
        );
        expect(withReason.reason, 'execution reverted: paused');
        expect(withReason.raw, isNull);
      },
    );

    test('reads the revert data of a node that nests it as {data}', () async {
      final client = clientAnswering(
        _revert(
          'execution reverted',
          code: -32000,
          data: {'data': _errorString('nested')},
        ),
      );
      final revert = _revertedCause(
        await _thrownBy(
          () => client.readContract(
            address: _token,
            abi: _balanceOf,
            args: [_owner],
          ),
        ),
      );
      expect(revert.reason, 'nested');
    });

    test('a -32000 error without data is not a revert, as viem', () async {
      final client = clientAnswering(
        _revert('execution reverted', code: -32000),
      );
      final error =
          await _thrownBy(
                () => client.readContract(
                  address: _token,
                  abi: _balanceOf,
                  args: [_owner],
                ),
              )
              as ContractFunctionExecutionError;
      expect(error.cause, isA<CallExecutionError>());
    });

    test(
      'any other failure is wrapped, with the original error as cause',
      () async {
        final client = clientAnswering(_revert('rate limit', code: -32005));
        final error =
            await _thrownBy(
                  () => client.readContract(
                    address: _token,
                    abi: _balanceOf,
                    args: [_owner],
                  ),
                )
                as ContractFunctionExecutionError;
        expect(error.cause, isA<CallExecutionError>());
        expect((error.walk((e) => e is RpcError)! as RpcError).code, -32005);
      },
    );

    test(
      'empty return data of a function with outputs is a zero-data error',
      () async {
        final client = clientAnswering('0x');
        final error =
            await _thrownBy(
                  () => client.readContract(
                    address: _token,
                    abi: _balanceOf,
                    args: [_owner],
                  ),
                )
                as ContractFunctionExecutionError;
        final cause = error.cause as ContractFunctionZeroDataError;
        expect(cause.functionName, 'balanceOf');
        expect(cause.cause, isA<AbiDecodingZeroDataError>());
        expect(
          error.shortMessage,
          'The contract function "balanceOf" returned no data ("0x").',
        );
      },
    );

    test(
      'empty return data of a function without outputs is not an error',
      () async {
        final client = clientAnswering('0x');
        expect(
          await client.readContract(
            address: _token,
            abi: _transfer,
            args: [_owner, BigInt.one],
          ),
          isEmpty,
        );
      },
    );

    test(
      'an invalid address is thrown unwrapped, before any request',
      () async {
        final node = _Node((_) => '0x');
        final client = PublicClient(transport: node);
        await expectLater(
          client.readContract(
            address: '0xnope',
            abi: _balanceOf,
            args: [_owner],
          ),
          throwsA(isA<InvalidAddressError>()),
        );
        expect(node.calls, 0);
      },
    );
  });

  group('simulateContract', () {
    test(
      'wraps a revert with the sender and the decoded custom error',
      () async {
        final client = PublicClient(
          transport: _Node(
            (_) => _revert('execution reverted', data: _insufficientData),
          ),
        );

        final error =
            await _thrownBy(
                  () => client.simulateContract(
                    address: _token,
                    abi: _transfer,
                    args: [_owner, BigInt.from(5)],
                    from: _owner,
                    errors: [_insufficient],
                  ),
                )
                as ContractFunctionExecutionError;

        expect(error.functionName, 'transfer');
        expect(error.sender, _owner);
        expect(error.contractAddress, _token);
        expect(error.args, [_owner, BigInt.from(5)]);
        expect(error.metaMessages.join('\n'), contains('sender:    $_owner'));
        final revert = error.cause as ContractFunctionRevertedError;
        expect(revert.data!.errorName, 'Insufficient');
        expect(revert.raw, hexToBytes(_insufficientData));
      },
    );

    test('a revert with a reason and no ABI error list', () async {
      final client = PublicClient(
        transport: _Node(
          (_) => _revert('execution reverted', data: _errorString('frozen')),
        ),
      );
      final revert = _revertedCause(
        await _thrownBy(
          () => client.simulateContract(
            address: _token,
            abi: _transfer,
            args: [_owner, BigInt.one],
          ),
        ),
      );
      expect(revert.reason, 'frozen');
    });

    test('a failure that is not a revert is wrapped as it is', () async {
      final client = PublicClient(
        transport: _Node((_) => _revert('boom', code: -32005)),
      );
      final error =
          await _thrownBy(
                () => client.simulateContract(
                  address: _token,
                  abi: _transfer,
                  args: [_owner, BigInt.one],
                ),
              )
              as ContractFunctionExecutionError;
      expect(error.cause, isA<CallExecutionError>());
    });
  });

  group('Contract', () {
    test('decodes a revert against the error items of its ABI', () async {
      final client = PublicClient(
        transport: _Node(
          (_) => _revert('execution reverted', data: _insufficientData),
        ),
      );
      final contract = getContract(
        address: _token,
        abi: [_balanceOf, _transfer, _insufficient],
        client: client,
      );

      final read = _revertedCause(
        await _thrownBy(() => contract.read('balanceOf', [_owner])),
      );
      final simulated = _revertedCause(
        await _thrownBy(
          () => contract.simulate('transfer', [_owner, BigInt.one]),
        ),
      );

      expect(read.data!.errorName, 'Insufficient');
      expect(simulated.data!.errorName, 'Insufficient');
    });
  });

  group('batched readContract', () {
    const resultsType = AbiParameter(
      name: '',
      type: 'tuple[]',
      components: [
        AbiParameter(name: 'success', type: 'bool'),
        AbiParameter(name: 'returnData', type: 'bytes'),
      ],
    );
    const eoa = '0xf666b8d00471fdb83eb7407577b8e37ff67e366b';
    final seven = encodeAbiParameters(_balanceOf.outputs, [BigInt.from(7)]);

    PublicClient batching(List<List<Object?>> results) => PublicClient(
      transport: _Node(
        (_) => bytesToHex(encodeAbiParameters([resultsType], [results])),
      ),
      multicallBatch: const MulticallBatchConfig(),
    );

    Future<Object> settled(Future<Object?> read) =>
        read.then<Object>((v) => v!, onError: (Object e) => e);

    Future<List<Object>> readBoth(
      PublicClient client, {
      List<AbiError> firstErrors = const [],
      List<AbiError> secondErrors = const [],
    }) => Future.wait([
      settled(
        client.readContract(
          address: _token,
          abi: _balanceOf,
          args: [_owner],
          errors: firstErrors,
        ),
      ),
      settled(
        client.readContract(
          address: eoa,
          abi: _balanceOf,
          args: [_owner],
          errors: secondErrors,
        ),
      ),
    ]);

    test(
      'an empty result fails only its own read, as a zero-data error',
      () async {
        final outcomes = await readBoth(
          batching([
            [true, seven],
            [true, Uint8List(0)],
          ]),
        );
        expect(outcomes[0], BigInt.from(7));
        final error = outcomes[1] as ContractFunctionExecutionError;
        expect(error.functionName, 'balanceOf');
        expect(error.contractAddress, eoa);
        final cause = error.cause as ContractFunctionZeroDataError;
        expect(cause.cause, isA<AbiDecodingZeroDataError>());
        expect(error.walk((e) => e is RangeError), isNull);
      },
    );

    test('a 0x answer to the batch keeps a CallExecutionError cause for the '
        'Multicall3 address, as viem does', () async {
      final client = PublicClient(
        transport: _Node((_) => '0x'),
        multicallBatch: const MulticallBatchConfig(),
      );
      final outcomes = await Future.wait([
        settled(
          client.readContract(address: _token, abi: _balanceOf, args: [_owner]),
        ),
        settled(
          client.readContract(address: eoa, abi: _balanceOf, args: [_owner]),
        ),
      ]);
      for (final outcome in outcomes) {
        final error = outcome as ContractFunctionExecutionError;
        expect(error.functionName, 'balanceOf');
        final cause = error.cause as CallExecutionError;
        expect(cause.to, MulticallActions.multicall3Address);
        expect(cause.cause, isA<AbiDecodingZeroDataError>());
        expect(error.walk((e) => e is ContractFunctionZeroDataError), isNull);
        expect(error.walk((e) => e is RangeError), isNull);
      }
    });

    for (final entries in [
      <List<Object?>>[
        [true, seven],
      ],
      <List<Object?>>[
        [true, seven],
        [true, seven],
        [true, seven],
      ],
    ]) {
      test('${entries.length} results for 2 reads fail both reads with a '
          'CallExecutionError', () async {
        final outcomes = await readBoth(batching(entries));
        for (final outcome in outcomes) {
          final cause = (outcome as ContractFunctionExecutionError).cause;
          expect(cause, isA<CallExecutionError>());
          expect(
            ((cause as CallExecutionError).cause as ViemError).shortMessage,
            'Multicall returned ${entries.length} results for 2 calls.',
          );
        }
      });
    }

    test('an empty result of a function without outputs is fine', () async {
      final client = batching([
        [true, seven],
        [true, Uint8List(0)],
      ]);
      final outcomes = await Future.wait([
        client.readContract(address: _token, abi: _balanceOf, args: [_owner]),
        client.readContract(
          address: eoa,
          abi: _transfer,
          args: [_owner, BigInt.one],
        ),
      ]);
      expect(outcomes[0], BigInt.from(7));
      expect(outcomes[1], isEmpty);
    });

    test('undecodable data fails only its own read, with the decode '
        'error as cause', () async {
      final outcomes = await readBoth(
        batching([
          [
            true,
            Uint8List.fromList([1, 2, 3]),
          ],
          [true, seven],
        ]),
      );
      final error = outcomes[0] as ContractFunctionExecutionError;
      expect(error.cause, isNot(isA<ContractFunctionZeroDataError>()));
      expect(error.cause, isNot(isA<ContractFunctionRevertedError>()));
      expect(outcomes[1], BigInt.from(7));
    });

    test('a reverted call fails only its own read and decodes against its '
        'own errors', () async {
      final data = encodeErrorResult(_insufficient, [BigInt.one, BigInt.two]);
      final outcomes = await readBoth(
        batching([
          [false, data],
          [false, data],
        ]),
        firstErrors: [_insufficient],
      );
      final first = _revertedCause(outcomes[0]);
      final second = _revertedCause(outcomes[1]);
      expect(first.data!.errorName, 'Insufficient');
      expect(second.data, isNull);
      expect(second.signature, bytesToHex(data.sublist(0, 4)));
      expect(
        (outcomes[1] as ContractFunctionExecutionError).contractAddress,
        eoa,
      );
    });

    test(
      'a failure of the whole multicall fails every read, wrapped',
      () async {
        final client = PublicClient(
          transport: _Node((_) => _revert('limit', code: -32005)),
          multicallBatch: const MulticallBatchConfig(),
        );
        final outcomes = await readBoth(client);
        for (final outcome in outcomes) {
          final error = outcome as ContractFunctionExecutionError;
          expect(error.cause, isA<CallExecutionError>());
          expect((error.walk((e) => e is RpcError)! as RpcError).code, -32005);
        }
      },
    );
  });

  group('unmatched revert selector', () {
    test('keeps AbiErrorSignatureNotFoundError in the chain, with the '
        'node error below it', () async {
      final client = PublicClient(
        transport: _Node(
          (_) => _revert('execution reverted', data: '0xdeadbeef'),
        ),
      );
      final error =
          await _thrownBy(
                () => client.readContract(
                  address: _token,
                  abi: _balanceOf,
                  args: [_owner],
                ),
              )
              as ContractFunctionExecutionError;
      final revert = _revertedCause(error);
      expect(revert.signature, '0xdeadbeef');
      expect(revert.cause, isA<AbiErrorSignatureNotFoundError>());
      final notFound =
          error.walk((e) => e is AbiErrorSignatureNotFoundError)!
              as AbiErrorSignatureNotFoundError;
      expect(notFound.signature, '0xdeadbeef');
      expect(notFound.cause, isA<CallExecutionError>());
      expect((error.walk((e) => e is RpcError)! as RpcError).code, 3);
    });
  });
}
