import 'package:test/test.dart';
import 'package:viem_dart/accounts.dart';
import 'package:viem_dart/chains.dart';
import 'package:viem_dart/utils.dart';
import 'package:viem_dart/viem_dart.dart';

class _FakeTransport extends Transport {
  _FakeTransport() : super(const TransportConfig());
  @override
  Future<JsonRpcResponse> request(JsonRpcRequest request) async =>
      JsonRpcResponse(id: request.id, result: '0x1');
}

void main() {
  group('PublicClient', () {
    test('holds the transport and chain it was created with', () {
      final transport = _FakeTransport();
      final client = PublicClient(transport: transport, chain: mainnet);

      expect(client.transport, same(transport));
      expect(client.chain, mainnet);
    });

    group('cacheTime (viem: min(pollingInterval, blockTime / 2))', () {
      Duration cacheTimeOf(Chain? chain, {Duration? option}) => PublicClient(
        transport: _FakeTransport(),
        chain: chain,
        cacheTime: option,
      ).cacheTime;
      Chain withBlockTime(int ms) => Chain(
        id: 1,
        name: 'x',
        nativeCurrency: const NativeCurrency(
          name: 'E',
          symbol: 'E',
          decimals: 18,
        ),
        rpcUrls: const [],
        blockTime: Duration(milliseconds: ms),
      );

      test('is 4 s without a chain, and for a chain without a block time', () {
        expect(cacheTimeOf(null), const Duration(seconds: 4));
        expect(cacheTimeOf(sepolia), const Duration(seconds: 4));
      });

      test('follows the chain block time', () {
        expect(cacheTimeOf(base), const Duration(milliseconds: 100));
        expect(cacheTimeOf(arbitrum), const Duration(milliseconds: 125));
        expect(cacheTimeOf(polygon), const Duration(seconds: 1));
      });

      test('is capped at 4 s from a block time of 8 s up', () {
        expect(
          cacheTimeOf(withBlockTime(7998)),
          const Duration(milliseconds: 3999),
        );
        expect(cacheTimeOf(withBlockTime(8000)), const Duration(seconds: 4));
        expect(cacheTimeOf(mainnet), const Duration(seconds: 4));
        expect(cacheTimeOf(withBlockTime(60000)), const Duration(seconds: 4));
      });

      test('is half the block time below the 500 ms polling floor', () {
        expect(
          cacheTimeOf(withBlockTime(600)),
          const Duration(milliseconds: 300),
        );
        expect(
          cacheTimeOf(withBlockTime(1000)),
          const Duration(milliseconds: 500),
        );
      });

      test('an explicit option wins, also on a wallet and a test client', () {
        const own = Duration(milliseconds: 7);
        expect(cacheTimeOf(base, option: own), own);
        expect(
          createPublicClient(
            transport: _FakeTransport(),
            cacheTime: own,
          ).cacheTime,
          own,
        );
        expect(
          createTestClient(
            transport: _FakeTransport(),
            cacheTime: own,
          ).cacheTime,
          own,
        );
        expect(
          createWalletClient(
            transport: _FakeTransport(),
            cacheTime: own,
            account: privateKeyToAccount(hexToBytes(padHex('0x1'))),
          ).cacheTime,
          own,
        );
      });
    });

    test('chain is optional', () {
      final client = PublicClient(transport: _FakeTransport());
      expect(client.chain, isNull);
    });

    test('exposes a working RpcClient wired to its transport', () async {
      final client = PublicClient(transport: _FakeTransport());
      expect(await client.rpc.request('eth_chainId'), '0x1');
    });
  });
}
