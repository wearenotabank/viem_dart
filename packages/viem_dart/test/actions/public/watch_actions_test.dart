import 'dart:async';

import 'package:test/test.dart';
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

const _fastPolling = Duration(milliseconds: 5);

void main() {
  group('watchBlockNumber', () {
    test('emits only strictly-increasing block numbers', () async {
      final sequence = ['0x1', '0x1', '0x2', '0x2', '0x3'];
      var i = 0;
      final transport = _FakeTransport((method, params) {
        expect(method, 'eth_blockNumber');
        final value = sequence[i];
        if (i < sequence.length - 1) i++;
        return value;
      });
      final client = PublicClient(transport: transport);

      final emitted = await client
          .watchBlockNumber(pollingInterval: _fastPolling)
          .take(3)
          .toList();
      expect(emitted, [BigInt.one, BigInt.two, BigInt.from(3)]);
    });
  });

  group('watchBlockNumber and the block-number cache', () {
    test('every poll asks the node, whatever the client cacheTime', () async {
      var next = 1;
      final client = PublicClient(
        transport: _FakeTransport((method, params) => '0x${next++}'),
        cacheTime: const Duration(minutes: 1),
      );
      final emitted = await client
          .watchBlockNumber(pollingInterval: _fastPolling)
          .take(3)
          .toList()
          .timeout(const Duration(seconds: 5));
      expect(emitted, [BigInt.one, BigInt.two, BigInt.from(3)]);
    });
  });

  group('watchBlocks', () {
    Map<String, Object?> block({required bool full}) => {
      'number': '0x10',
      'hash': '0xb1',
      'transactions': [
        if (full)
          {
            'hash': '0x02',
            'nonce': '0x1',
            'from': '0x00000000000000000000000000000000000000aa',
            'value': '0x0',
            'gas': '0x5208',
            'input': '0x',
            'type': '0x2',
          }
        else
          '0x02',
      ],
    };

    for (final full in [true, false]) {
      test('includeTransactions: $full is sent and parsed', () async {
        final transport = _FakeTransport((method, params) {
          if (method == 'eth_blockNumber') return '0x10';
          expect(method, 'eth_getBlockByNumber');
          expect(params, ['0x10', full]);
          return block(full: full);
        });
        final client = PublicClient(transport: transport);
        final emitted = await client
            .watchBlocks(
              includeTransactions: full,
              pollingInterval: _fastPolling,
            )
            .first
            .timeout(const Duration(seconds: 5));
        expect(emitted.transactions, ['0x02']);
        expect(emitted.transactionObjects, hasLength(full ? 1 : 0));
      });
    }

    test(
      'a failing getBlock is an error event and the stream stays open',
      () async {
        var blockNumber = 0x10;
        var fetches = 0;
        final client = PublicClient(
          transport: _FakeTransport((method, params) {
            if (method == 'eth_blockNumber') {
              return '0x${(blockNumber++).toRadixString(16)}';
            }
            if (fetches++ == 0) throw StateError('block fetch failed');
            return block(full: false);
          }),
        );
        final events = <String>[];
        final done = Completer<void>();
        final subscription = client
            .watchBlocks(pollingInterval: _fastPolling)
            .listen(
              (_) {
                events.add('block');
                if (!done.isCompleted) done.complete();
              },
              onError: (Object _) => events.add('error'),
              onDone: () => events.add('done'),
            );
        await done.future.timeout(const Duration(seconds: 5));
        await subscription.cancel();
        expect(events, ['error', 'block']);
      },
    );
  });

  group('watchPendingTransactions', () {
    test('emits hashes from filter changes and cleans up on cancel', () async {
      var uninstalled = false;
      final transport = _FakeTransport((method, params) {
        return switch (method) {
          'eth_newPendingTransactionFilter' => '0xfilter',
          'eth_getFilterChanges' => ['0xtx1', '0xtx2'],
          'eth_uninstallFilter' => (uninstalled = true),
          _ => throw StateError('unexpected method $method'),
        };
      });
      final client = PublicClient(transport: transport);

      final emitted = await client
          .watchPendingTransactions(pollingInterval: _fastPolling)
          .take(2)
          .toList();
      expect(emitted, ['0xtx1', '0xtx2']);

      // Give the stream's `finally` block a tick to run after cancellation.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(uninstalled, isTrue);
    });
  });

  group('watchEvent', () {
    test('emits decoded logs from filter changes', () async {
      final transport = _FakeTransport((method, params) {
        return switch (method) {
          'eth_newFilter' => '0xfilter',
          'eth_getFilterChanges' => [
            {'address': '0xcontract', 'topics': <String>[], 'data': '0x'},
          ],
          'eth_uninstallFilter' => true,
          _ => throw StateError('unexpected method $method'),
        };
      });
      final client = PublicClient(transport: transport);

      final emitted = await client
          .watchEvent(pollingInterval: _fastPolling)
          .take(1)
          .toList();
      expect(emitted.single.address, '0xcontract');
    });
  });

  group('cancelling a polling watch (issue #16)', () {
    const longInterval = Duration(seconds: 30);
    const promptly = Duration(seconds: 2);

    /// Records every method; answers like a node with no news.
    _FakeTransport quietNode(List<String> log) => _FakeTransport((method, _) {
      log.add(method);
      return switch (method) {
        'eth_newFilter' || 'eth_newPendingTransactionFilter' => '0xfilter',
        'eth_getFilterChanges' => <Object?>[],
        'eth_uninstallFilter' => true,
        'eth_blockNumber' => '0x1',
        'eth_getBlockByNumber' => null,
        _ => throw StateError('unexpected method $method'),
      };
    });

    final watchers = <String, Stream<Object?> Function(PublicClient, Duration)>{
      'watchEvent': (c, i) => c.watchEvent(pollingInterval: i),
      'watchPendingTransactions': (c, i) =>
          c.watchPendingTransactions(pollingInterval: i),
      'watchBlockNumber': (c, i) => c.watchBlockNumber(pollingInterval: i),
      'watchBlocks': (c, i) => c.watchBlocks(pollingInterval: i),
    };

    for (final MapEntry(key: name, value: watch) in watchers.entries) {
      test('$name: cancel returns well inside one polling interval', () async {
        final log = <String>[];
        final client = PublicClient(transport: quietNode(log));
        final subscription = watch(client, longInterval).listen((_) {});
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final stopwatch = Stopwatch()..start();
        await subscription.cancel().timeout(promptly);
        expect(stopwatch.elapsed, lessThan(promptly));
      });

      test('$name: no request is sent after the cancel completed', () async {
        final log = <String>[];
        final client = PublicClient(transport: quietNode(log));
        final subscription = watch(client, _fastPolling).listen((_) {});
        await Future<void>.delayed(const Duration(milliseconds: 60));

        await subscription.cancel().timeout(promptly);
        final sent = log.length;
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(log, hasLength(sent));
      });
    }

    for (final (name, install) in [
      ('watchEvent', 'eth_newFilter'),
      ('watchPendingTransactions', 'eth_newPendingTransactionFilter'),
    ]) {
      test('$name: cancel uninstalls the filter before it completes', () async {
        final log = <String>[];
        final client = PublicClient(transport: quietNode(log));
        final subscription = watchers[name]!(
          client,
          longInterval,
        ).listen((_) {});
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(log, [install]);

        await subscription.cancel().timeout(promptly);
        expect(log, [install, 'eth_uninstallFilter']);
      });
    }

    test('watchEvent: a cancel while the filter is being created still '
        'uninstalls it', () async {
      final created = Completer<void>();
      final log = <String>[];
      final client = PublicClient(
        transport: _GatedTransport(created.future, log),
      );
      final subscription = client
          .watchEvent(pollingInterval: _fastPolling)
          .listen((_) {});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(log, ['eth_newFilter']);

      final cancelled = subscription.cancel();
      created.complete();
      await cancelled.timeout(promptly);
      expect(log, ['eth_newFilter', 'eth_uninstallFilter']);
    });

    test(
      'a failing uninstall is dropped: cancel() completes normally',
      () async {
        final client = PublicClient(
          transport: _FakeTransport((method, _) {
            return switch (method) {
              'eth_newFilter' => '0xfilter',
              'eth_getFilterChanges' => <Object?>[],
              _ => throw StateError('uninstall failed'),
            };
          }),
        );
        final subscription = client
            .watchEvent(pollingInterval: longInterval)
            .listen((_) {});
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await subscription.cancel().timeout(promptly);
      },
    );

    test('await for, node down (poll and uninstall both fail): the poll error '
        'is thrown and nothing is uncaught', () async {
      final uncaught = <Object>[];
      Object? caught;
      await runZonedGuarded(() async {
        final client = PublicClient(
          transport: _FakeTransport((method, _) {
            if (method == 'eth_newFilter') return '0xfilter';
            throw StateError('$method failed');
          }),
        );
        try {
          await for (final _ in client.watchEvent(
            pollingInterval: _fastPolling,
          )) {}
        } on Object catch (error) {
          caught = error;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }, (error, _) => uncaught.add(error));
      expect(caught, isA<StateError>());
      expect('$caught', contains('eth_getFilterChanges'));
      expect(uncaught, isEmpty);
    });

    test('a polling error ends the stream with that error and uninstalls', () {
      final log = <String>[];
      final client = PublicClient(
        transport: _FakeTransport((method, _) {
          log.add(method);
          return switch (method) {
            'eth_newFilter' => '0xfilter',
            'eth_uninstallFilter' => true,
            _ => throw StateError('node down'),
          };
        }),
      );
      expect(
        client.watchEvent(pollingInterval: _fastPolling),
        emitsInOrder([emitsError(isA<Object>()), emitsDone]),
      );
      return Future<void>.delayed(
        const Duration(milliseconds: 100),
      ).then((_) => expect(log.last, 'eth_uninstallFilter'));
    });
  });
}

/// Answers `eth_newFilter` only once [release] completes.
class _GatedTransport extends Transport {
  _GatedTransport(this.release, this.log) : super(const TransportConfig());
  final Future<void> release;
  final List<String> log;

  @override
  Future<JsonRpcResponse> request(JsonRpcRequest request) async {
    log.add(request.method);
    if (request.method == 'eth_newFilter') await release;
    return JsonRpcResponse(
      id: request.id,
      result: switch (request.method) {
        'eth_newFilter' => '0xfilter',
        'eth_getFilterChanges' => <Object?>[],
        _ => true,
      },
    );
  }
}
