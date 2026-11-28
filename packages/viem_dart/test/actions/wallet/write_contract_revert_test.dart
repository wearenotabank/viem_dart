import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:viem_dart/abi.dart';
import 'package:viem_dart/accounts.dart';
import 'package:viem_dart/chains.dart';
import 'package:viem_dart/utils.dart';
import 'package:viem_dart/viem_dart.dart';

/// A node answering each method with [answer]: a result, or a
/// [JsonRpcErrorPayload] for an `error` response.
class _Node extends Transport {
  _Node(this.answer) : super(const TransportConfig());
  final Object? Function(String method, List<Object?> params) answer;
  final List<String> methods = [];

  @override
  Future<JsonRpcResponse> request(JsonRpcRequest request) async {
    methods.add(request.method);
    final result = answer(request.method, request.params);
    return result is JsonRpcErrorPayload
        ? JsonRpcResponse(id: request.id, error: result)
        : JsonRpcResponse(id: request.id, result: result);
  }
}

JsonRpcErrorPayload _error(String message, {int code = 3, Object? data}) =>
    JsonRpcErrorPayload(code: code, message: message, data: data);

/// A node that works, except for the methods [failing] answers with an error.
_Node _node({
  JsonRpcErrorPayload? estimateGas,
  JsonRpcErrorPayload? sendRawTransaction,
}) => _Node((method, params) {
  switch (method) {
    case 'eth_getBlockByNumber':
      return {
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
    case 'eth_maxPriorityFeePerGas':
      return '0x59682f00';
    case 'eth_getTransactionCount':
      return '0x5';
    case 'eth_estimateGas':
      return estimateGas ?? '0x5208';
    case 'eth_chainId':
      return '0x1';
    case 'eth_sendRawTransaction':
      return sendRawTransaction ?? '0xtxhash';
    default:
      throw StateError('unexpected method $method');
  }
});

const _token = '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6FB';
final _recipient = getAddress('0xfB6916095ca1df60bB79Ce92cE3Ea74c37c5d359');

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
  fail('expected the action to throw');
}

void main() {
  final account = privateKeyToAccount(hexToBytes(padHex('0x1')));

  WalletClient walletOver(_Node node, {Chain? chain}) =>
      WalletClient(transport: node, account: account, chain: chain);

  Future<Object> write(
    WalletClient client, {
    List<AbiError> errors = const [],
    BigInt? gas,
  }) => _thrownBy(
    () => client.writeContract(
      address: _token,
      abi: _transfer,
      args: [_recipient, BigInt.from(1000)],
      errors: errors,
      gas: gas,
    ),
  );

  group('writeContract', () {
    test('wraps a revert of the gas estimate as viem does', () async {
      final data = _errorString('not enough');
      final client = walletOver(
        _node(estimateGas: _error('execution reverted', data: data)),
      );

      final error = await write(client) as ContractFunctionExecutionError;

      expect(error.functionName, 'transfer');
      expect(error.contractAddress, _token);
      expect(error.args, [_recipient, BigInt.from(1000)]);
      expect(error.abi, _transfer);
      expect(error.sender, account.address);
      final revert = error.cause as ContractFunctionRevertedError;
      expect(revert.reason, 'not enough');
      expect(revert.raw, hexToBytes(data));
      expect(revert.data!.errorName, 'Error');
      expect(
        error.shortMessage,
        'The contract function "transfer" reverted with the following '
        'reason:\nnot enough',
      );
      // viem's chain below the revert: sendTransaction's error, the node
      // error it makes of the failed estimate, the estimate's error, the
      // node error below it, and the node's own answer.
      final transaction = revert.cause as TransactionExecutionError;
      final outer = transaction.cause as ExecutionRevertedError;
      final estimate = outer.cause as EstimateGasExecutionError;
      expect(estimate.cause, isA<ExecutionRevertedError>());
      expect(transaction.metaMessages, contains('Request Arguments:'));
      expect(estimate.metaMessages, contains('Estimate Gas Arguments:'));
      final rpc = error.walk((e) => e is RpcError)! as RpcError;
      expect(rpc.code, 3);
      expect(rpc.revertData, data);
      expect(
        error.metaMessages.join('\n'),
        allOf(
          contains('Contract Call:'),
          contains('function:  transfer(address to, uint256 amount)'),
          contains('sender:    ${account.address}'),
        ),
      );
    });

    test('decodes a custom error that the ABI lists', () async {
      final node = _node(
        estimateGas: _error('execution reverted', data: _insufficientData),
      );

      final decoded =
          (await write(walletOver(node), errors: [_insufficient])
                  as ContractFunctionExecutionError)
              .cause;
      final unknown =
          (await write(walletOver(node)) as ContractFunctionExecutionError)
              .cause;

      final revert = decoded as ContractFunctionRevertedError;
      expect(revert.data!.errorName, 'Insufficient');
      expect(revert.data!.args, [BigInt.one, BigInt.from(5)]);
      expect(
        (unknown as ContractFunctionRevertedError).signature,
        _insufficientData.substring(0, 10),
      );
    });

    test('wraps a revert of the send itself, when gas is given', () async {
      final data = _errorString('paused');
      final node = _node(
        sendRawTransaction: _error('execution reverted', data: data),
      );

      final error =
          await write(walletOver(node), gas: BigInt.from(100000))
              as ContractFunctionExecutionError;

      final revert = error.cause as ContractFunctionRevertedError;
      expect(revert.reason, 'paused');
      final transaction = revert.cause as TransactionExecutionError;
      expect(transaction.cause, isA<ExecutionRevertedError>());
      expect(node.methods, isNot(contains('eth_estimateGas')));
    });

    test('a failure that is no revert is the transaction error', () async {
      final node = _node(
        sendRawTransaction: _error('nonce too low', code: -32000),
      );

      final error =
          await write(walletOver(node), gas: BigInt.from(100000))
              as ContractFunctionExecutionError;

      expect(error.cause, isA<TransactionExecutionError>());
      expect(error.shortMessage, contains('nonce too low'));
      final transaction = error.cause as TransactionExecutionError;
      expect(transaction.cause, isA<RpcError>());
    });

    test(
      'an invalid address is thrown unwrapped, before any request',
      () async {
        final node = _node();
        final error = await _thrownBy(
          () => walletOver(node).writeContract(
            address: '0xdbF03B407c01E7cD3CBea99509d93f8DDDC8C6Fb',
            abi: _transfer,
            args: [_recipient, BigInt.one],
          ),
        );
        expect(error, isA<InvalidAddressError>());
        expect(node.methods, isEmpty);
      },
    );

    test('the encoding of the arguments is thrown unwrapped', () async {
      final error = await _thrownBy(
        () => walletOver(
          _node(),
        ).writeContract(address: _token, abi: _transfer, args: [_recipient]),
      );
      expect(error, isNot(isA<ContractFunctionExecutionError>()));
    });

    test('Contract.write decodes against the error items of the ABI', () async {
      final client = walletOver(
        _node(
          estimateGas: _error('execution reverted', data: _insufficientData),
        ),
      );
      final contract = getWalletContract(
        address: _token,
        abi: [_transfer, _insufficient],
        client: client,
      );

      final error =
          await _thrownBy(
                () => contract.write('transfer', [_recipient, BigInt.one]),
              )
              as ContractFunctionExecutionError;

      expect(
        (error.cause as ContractFunctionRevertedError).data!.errorName,
        'Insufficient',
      );
    });
  });

  group('sendTransaction', () {
    test(
      'wraps a revert with the request, the chain and its currency',
      () async {
        final client = walletOver(
          _node(estimateGas: _error('execution reverted: no way')),
          chain: mainnet,
        );

        final error =
            await _thrownBy(
                  () => client.sendTransaction(
                    to: _token,
                    data: '0xdeadbeef',
                    value: BigInt.from(10).pow(18),
                    maxFeePerGas: BigInt.from(2000000000),
                    maxPriorityFeePerGas: BigInt.from(1500000000),
                    nonce: 7,
                  ),
                )
                as TransactionExecutionError;

        final revert = error.cause as ExecutionRevertedError;
        expect(revert.shortMessage, 'Execution reverted with reason: no way.');
        expect(error.shortMessage, revert.shortMessage);
        expect(revert.cause, isA<EstimateGasExecutionError>());
        expect(error.chain, mainnet);
        expect(error.from, account.address);
        expect(error.to, _token);
        expect(error.nonce, 7);
        expect(error.metaMessages, contains('Request Arguments:'));
        expect(
          error.metaMessages.join('\n'),
          allOf(
            contains('chain:                 ${mainnet.name} (id: 1)'),
            contains('from:                  ${account.address}'),
            contains('to:                    $_token'),
            contains('value:                 1 ETH'),
            contains('data:                  0xdeadbeef'),
          ),
        );
        expect(
          error.metaMessages.join('\n'),
          allOf(
            contains('maxFeePerGas:          2 gwei'),
            contains('maxPriorityFeePerGas:  1.5 gwei'),
            contains('nonce:                 7'),
          ),
        );
      },
    );

    test(
      'a revert worded by the node without code 3 is a revert too',
      () async {
        final client = walletOver(
          _node(estimateGas: _error('Execution Reverted', code: -32000)),
        );
        final error =
            await _thrownBy(() => client.sendTransaction(to: _token))
                as TransactionExecutionError;
        // Found again by the wrapper above the estimate's, as viem finds it.
        final revert = error.cause as ExecutionRevertedError;
        expect(revert.cause, isA<EstimateGasExecutionError>());
      },
    );

    test('another failure stays the cause, as the node sent it', () async {
      final client = walletOver(
        _node(sendRawTransaction: _error('nonce too low', code: -32000)),
      );
      final error =
          await _thrownBy(() => client.sendTransaction(to: _token))
              as TransactionExecutionError;
      expect(error.cause, isA<RpcError>());
      expect((error.cause! as RpcError).details, 'nonce too low');
      expect(error.shortMessage, contains('nonce too low'));
    });

    test('a failed gas estimate that is no revert is wrapped too', () async {
      final client = walletOver(
        _node(estimateGas: _error('boom', code: -32000)),
      );
      final error =
          await _thrownBy(() => client.sendTransaction(to: _token))
              as TransactionExecutionError;
      expect(error.cause, isA<EstimateGasExecutionError>());
      expect(
        (error.cause! as EstimateGasExecutionError).cause,
        isA<RpcError>(),
      );
    });

    test(
      'an invalid address is thrown unwrapped, before any request',
      () async {
        final node = _node();
        final error = await _thrownBy(
          () => walletOver(node).sendTransaction(to: '0xnope'),
        );
        expect(error, isA<InvalidAddressError>());
        expect(node.methods, isEmpty);
      },
    );
  });

  group('estimateGas', () {
    test('wraps a revert with the estimate arguments', () async {
      final client = PublicClient(
        transport: _node(estimateGas: _error('execution reverted: no way')),
        chain: mainnet,
      );

      final error =
          await _thrownBy(
                () => client.estimateGas(
                  from: account.address,
                  to: _token,
                  data: '0xdeadbeef',
                  value: BigInt.from(10).pow(18),
                ),
              )
              as EstimateGasExecutionError;

      final revert = error.cause as ExecutionRevertedError;
      expect(revert.cause, isA<RpcError>());
      expect(error.shortMessage, 'Execution reverted with reason: no way.');
      expect(error.from, account.address);
      expect(error.to, _token);
      expect(error.data, '0xdeadbeef');
      expect(error.metaMessages, contains('Estimate Gas Arguments:'));
      expect(
        error.metaMessages.join('\n'),
        allOf(
          contains('from:   ${account.address}'),
          contains('to:     $_token'),
          contains('value:  1 ETH'),
          contains('data:   0xdeadbeef'),
          isNot(contains('chain:')),
        ),
      );
    });

    test('another failure stays the cause', () async {
      final client = PublicClient(
        transport: _node(estimateGas: _error('boom', code: -32000)),
      );
      final error =
          await _thrownBy(() => client.estimateGas(to: _token))
              as EstimateGasExecutionError;
      expect(error.cause, isA<RpcError>());
      expect(error.shortMessage, contains('boom'));
      expect(error.metaMessages.sublist(2), [
        'Estimate Gas Arguments:',
        '  to:  $_token',
      ]);
    });

    test('an invalid address is thrown unwrapped', () async {
      final client = PublicClient(transport: _node());
      final error = await _thrownBy(() => client.estimateGas(to: '0xnope'));
      expect(error, isA<InvalidAddressError>());
    });
  });

  group('message shape', () {
    test(
      'the chain line and the currency come from the client chain',
      () async {
        final withChain = await _thrownBy(
          () => walletOver(
            _node(sendRawTransaction: _error('boom', code: -32000)),
            chain: polygon,
          ).sendTransaction(to: _recipient, value: BigInt.from(10).pow(18)),
        );
        final without = await _thrownBy(
          () => walletOver(
            _node(sendRawTransaction: _error('boom', code: -32000)),
          ).sendTransaction(to: _recipient, value: BigInt.from(10).pow(18)),
        );

        // viem shows the chain only when the call passes one; the port has no
        // per-call chain, so the client's chain is always shown.
        expect(
          (withChain as TransactionExecutionError).metaMessages.join('\n'),
          allOf(
            contains('chain:  ${polygon.name} (id: ${polygon.id})'),
            contains('value:  1 ${polygon.nativeCurrency.symbol}'),
          ),
        );
        final plain = (without as TransactionExecutionError).metaMessages.join(
          '\n',
        );
        expect(plain, contains('value:  1 ETH'));
        expect(plain, isNot(contains('chain:')));
      },
    );

    test(
      'no blank line precedes the arguments of a cause without meta lines',
      () async {
        final revert = _error('execution reverted: no way');
        final transaction =
            await _thrownBy(
                  () => walletOver(
                    _node(estimateGas: revert),
                  ).sendTransaction(to: _token),
                )
                as TransactionExecutionError;
        final estimate =
            await _thrownBy(
                  () => PublicClient(
                    transport: _node(estimateGas: revert),
                  ).estimateGas(to: _token),
                )
                as EstimateGasExecutionError;
        const bare = ViemError('bare');

        expect(transaction.metaMessages.first, 'Request Arguments:');
        expect(estimate.metaMessages.first, 'Estimate Gas Arguments:');
        expect(
          CallExecutionError(cause: bare).metaMessages.first,
          'Raw Call Arguments:',
        );
        expect(
          ContractFunctionExecutionError(
            cause: bare,
            functionName: 'transfer',
          ).metaMessages.first,
          'Contract Call:',
        );
        // A cause with meta lines still gets the separating blank line.
        expect(
          CallExecutionError(
            cause: const ViemError('x', metaMessages: ['a']),
          ).metaMessages,
          ['a', ' ', 'Raw Call Arguments:', ''],
        );
      },
    );
  });

  group('other write paths', () {
    test('deployContract throws the TransactionExecutionError', () async {
      final error = await _thrownBy(
        () => walletOver(
          _node(estimateGas: _error('execution reverted: ctor')),
        ).deployContract(bytecode: Uint8List.fromList([0x60, 0x00])),
      );
      final transaction = error as TransactionExecutionError;
      expect(transaction.to, isNull);
      expect(transaction.cause, isA<ExecutionRevertedError>());
    });

    test(
      'a revert answered with -32603 is decoded on the write path',
      () async {
        final node = _node(
          estimateGas: _error(
            'execution reverted',
            code: -32603,
            data: _insufficientData,
          ),
        );
        final error =
            await write(walletOver(node), errors: [_insufficient])
                as ContractFunctionExecutionError;
        final revert = error.cause as ContractFunctionRevertedError;
        expect(revert.data!.errorName, 'Insufficient');
      },
    );
  });

  group('stack traces', () {
    Future<StackTrace> traceOf(Future<Object?> Function() action) async {
      try {
        await action();
      } on Object catch (_, stackTrace) {
        return stackTrace;
      }
      fail('expected the action to throw');
    }

    test(
      'the wrapped actions keep the trace of the original failure',
      () async {
        final wallet = WalletClient(
          transport: _ExplodingNode(),
          account: account,
        );
        final traces = [
          await traceOf(() => wallet.sendTransaction(to: _token)),
          await traceOf(
            () => wallet.writeContract(
              address: _token,
              abi: _transfer,
              args: [_recipient, BigInt.one],
            ),
          ),
          await traceOf(
            () => PublicClient(
              transport: _ExplodingNode(),
            ).estimateGas(to: _token),
          ),
        ];
        for (final trace in traces) {
          expect(trace.toString(), contains('_explodeInTransport'));
        }
      },
    );
  });
}

Never _explodeInTransport() => throw StateError('transport exploded');

/// A transport that fails with a plain error, from a named function.
class _ExplodingNode extends Transport {
  _ExplodingNode() : super(const TransportConfig());

  @override
  Future<JsonRpcResponse> request(JsonRpcRequest request) async =>
      _explodeInTransport();
}
