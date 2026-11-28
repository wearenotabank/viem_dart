import 'package:test/test.dart';
import 'package:viem_dart/viem_dart.dart';

void main() {
  group('RpcError.fromResponse', () {
    test('returns UserRejectedRequestError for code 4001', () {
      final error = RpcError.fromResponse(code: 4001, rpcMessage: 'ignored');
      expect(error, isA<UserRejectedRequestError>());
      expect(error.code, 4001);
      expect(error.shortMessage, contains('User rejected the request.'));
    });

    test('returns MethodNotFoundRpcError for code -32601', () {
      final error = RpcError.fromResponse(code: -32601, rpcMessage: 'ignored');
      expect(error, isA<MethodNotFoundRpcError>());
      expect(error.code, -32601);
    });

    test('returns InvalidParamsRpcError for code -32602', () {
      final error = RpcError.fromResponse(code: -32602, rpcMessage: 'ignored');
      expect(error, isA<InvalidParamsRpcError>());
      expect(error.code, -32602);
    });

    test('returns InternalRpcError for code -32603', () {
      final error = RpcError.fromResponse(code: -32603, rpcMessage: 'ignored');
      expect(error, isA<InternalRpcError>());
      expect(error.code, -32603);
    });

    test('keeps the node message of a typed error in details', () {
      final error = RpcError.fromResponse(
        code: -32603,
        rpcMessage: 'execution reverted: no funds',
        data: '0x08c379a0',
      );
      expect(error, isA<InternalRpcError>());
      expect(error.details, 'execution reverted: no funds');
      expect(error.data, '0x08c379a0');
    });

    test('prints the node message of a typed error as a Details line', () {
      final error = RpcError.fromResponse(
        code: -32603,
        rpcMessage: 'execution reverted: no funds',
        data: '0x08c379a0',
      );
      expect(error.toString(), contains('An internal error was received.'));
      expect(error.toString(), contains('Code: -32603'));
      expect(
        error.toString(),
        contains('Details: execution reverted: no funds'),
      );
    });

    test('prints no Details line when it would repeat the message', () {
      final error = RpcError.fromResponse(code: -32000, rpcMessage: 'boom');
      expect(error.toString(), isNot(contains('Details:')));
    });

    group('revertData', () {
      test('is the data itself when it is a string', () {
        final error = RpcError.fromResponse(
          code: 3,
          rpcMessage: 'x',
          data: '0x08c379a0',
        );
        expect(error.revertData, '0x08c379a0');
      });

      test('is the data entry of an object, as viem reads data.data', () {
        final error = RpcError.fromResponse(
          code: -32603,
          rpcMessage: 'x',
          data: {'message': 'm', 'data': '0x08c379a0'},
        );
        expect(error.revertData, '0x08c379a0');
      });

      test('is null without data', () {
        expect(
          RpcError.fromResponse(code: 3, rpcMessage: 'x').revertData,
          isNull,
        );
      });
    });

    test('details of a plain RpcError is the node message', () {
      final error = RpcError.fromResponse(code: -32000, rpcMessage: 'boom');
      expect(error.details, 'boom');
    });

    group('isExecutionReverted', () {
      test('is true for code 3', () {
        expect(
          RpcError.fromResponse(code: 3, rpcMessage: 'x').isExecutionReverted,
          isTrue,
        );
      });

      test('is true for every -32603 (viem: code, plus any message)', () {
        for (final message in [
          'Execution Reverted: boom',
          "Error: VM Exception while processing transaction: reverted with reason string 'x'",
          'internal error',
        ]) {
          expect(
            RpcError.fromResponse(
              code: -32603,
              rpcMessage: message,
            ).isExecutionReverted,
            isTrue,
            reason: message,
          );
        }
      });

      test('is false for other codes, and for -32000 without data', () {
        expect(
          RpcError.fromResponse(
            code: -32602,
            rpcMessage: 'x',
          ).isExecutionReverted,
          isFalse,
        );
        expect(
          RpcError.fromResponse(
            code: -32000,
            rpcMessage: 'execution reverted',
          ).isExecutionReverted,
          isFalse,
          reason: 'no revert data',
        );
        expect(
          RpcError.fromResponse(
            code: -32000,
            rpcMessage: 'execution reverted',
            data: '',
          ).isExecutionReverted,
          isFalse,
          reason: 'an empty string is falsy in viem',
        );
        expect(
          RpcError.fromResponse(
            code: -32000,
            rpcMessage: 'out of gas',
            data: '0x',
          ).isExecutionReverted,
          isFalse,
          reason: 'only the exact message counts',
        );
      });

      test('is true for -32000 "execution reverted" carrying data', () {
        final error = RpcError.fromResponse(
          code: -32000,
          rpcMessage: 'execution reverted',
          data: '0x',
        );
        expect(error.isExecutionReverted, isTrue);
      });
    });

    test('falls back to a plain RpcError for unrecognized codes', () {
      final error = RpcError.fromResponse(
        code: -32000,
        rpcMessage: 'execution reverted',
      );
      expect(error.runtimeType, RpcError);
      expect(error.code, -32000);
      expect(error.shortMessage, 'RPC Error: execution reverted');
    });

    test('preserves attached data', () {
      final error = RpcError.fromResponse(
        code: -32000,
        rpcMessage: 'boom',
        data: {'foo': 'bar'},
      );
      expect(error.data, {'foo': 'bar'});
    });
  });
}
