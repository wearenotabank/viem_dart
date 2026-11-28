import 'dart:async';

import '../../client/block.dart';
import '../../client/client.dart';
import '../../client/log.dart';
import '../../transports/websocket_transport.dart';
import '../../utils/hex.dart';
import 'filter_actions.dart'; // for PublicClient filter actions
import 'public_actions.dart'; // for PublicClient.getBlockNumber()/getBlock()

/// The default polling interval for `watch*` actions, matching viem's
/// default.
const Duration _defaultPollingInterval = Duration(seconds: 4);

/// "Watch" actions available on every [PublicClient]. Each returns a
/// [Stream] — cancel it (`subscription.cancel()`) to stop watching and
/// clean up any underlying filter/subscription, the same role viem's
/// returned `unwatch` function plays. A polling watch stops at once on
/// cancel, without waiting for its next event or polling interval; the
/// future of `cancel()` completes after the filter is uninstalled (a failing
/// uninstall is dropped, as in viem), and no polling request follows it.
/// A request already in flight finishes first, except the `getBlock` of
/// [watchBlocks], whose result is dropped.
///
/// When [PublicClient.transport] is a [WebSocketTransport], these use real
/// `eth_subscribe`/`eth_unsubscribe` push notifications instead of polling
/// — no wasted round-trips, and updates arrive as soon as the node emits
/// them. Any other transport (including a [FallbackTransport] that happens
/// to wrap a `WebSocketTransport` — subscriptions need one stable
/// connection, which per-request fallback can't provide) falls back to the
/// original polling implementation.
extension WatchActions on PublicClient {
  /// Emits each new block number as it's produced.
  Stream<BigInt> watchBlockNumber({
    Duration pollingInterval = _defaultPollingInterval,
  }) {
    final ws = transport;
    return ws is WebSocketTransport
        ? _watchBlockNumberViaSubscription(ws)
        : _watchBlockNumberViaPolling(pollingInterval: pollingInterval);
  }

  Stream<BigInt> _watchBlockNumberViaPolling({
    required Duration pollingInterval,
  }) {
    BigInt? last;
    return _pollingStream<BigInt, void>(
      pollingInterval: pollingInterval,
      pollFirst: true,
      setup: () async {},
      poll: (_) async {
        final current = await getBlockNumber(cacheTime: Duration.zero);
        if (last != null && current <= last!) return const [];
        last = current;
        return [current];
      },
    );
  }

  Stream<BigInt> _watchBlockNumberViaSubscription(WebSocketTransport ws) =>
      _subscribe(ws, 'newHeads', const []).map(
        (result) =>
            hexToBigInt((result as Map<String, dynamic>)['number'] as String),
      );

  /// Emits each new block as it's produced, from [watchBlockNumber] (so it
  /// inherits the push-vs-poll behavior above) followed by a [getBlock]
  /// fetch for the full, normalized block data. A failing
  /// `eth_getBlockByNumber` is an error event and the stream stays open; a
  /// failing `eth_blockNumber` ends it, as for [watchBlockNumber].
  Stream<Block> watchBlocks({
    Duration pollingInterval = _defaultPollingInterval,
    bool includeTransactions = false,
  }) => watchBlockNumber(pollingInterval: pollingInterval)
      .asyncMap(
        (blockNumber) => getBlock(
          blockNumber: blockNumber,
          includeTransactions: includeTransactions,
        ),
      )
      .where((block) => block != null)
      .cast<Block>();

  /// Emits each new pending transaction hash.
  Stream<String> watchPendingTransactions({
    Duration pollingInterval = _defaultPollingInterval,
  }) {
    final ws = transport;
    return ws is WebSocketTransport
        ? _subscribe(
            ws,
            'newPendingTransactions',
            const [],
          ).map((result) => result as String)
        : _watchPendingTransactionsViaPolling(pollingInterval: pollingInterval);
  }

  Stream<String> _watchPendingTransactionsViaPolling({
    required Duration pollingInterval,
  }) => _pollingStream<String, String>(
    pollingInterval: pollingInterval,
    setup: createPendingTransactionFilter,
    poll: (filterId) async => [
      for (final hash in await getFilterChanges(filterId)) hash as String,
    ],
    teardown: uninstallFilter,
  );

  /// Emits each new log matching the given filter criteria.
  Stream<Log> watchEvent({
    String? address,
    List<Object?>? topics,
    Duration pollingInterval = _defaultPollingInterval,
  }) {
    final ws = transport;
    return ws is WebSocketTransport
        ? _subscribe(ws, 'logs', [
            <String, Object?>{'address': ?address, 'topics': ?topics},
          ]).map((result) => Log.fromJson(result as Map<String, dynamic>))
        : _watchEventViaPolling(
            address: address,
            topics: topics,
            pollingInterval: pollingInterval,
          );
  }

  Stream<Log> _watchEventViaPolling({
    required String? address,
    required List<Object?>? topics,
    required Duration pollingInterval,
  }) => _pollingStream<Log, String>(
    pollingInterval: pollingInterval,
    setup: () => createEventFilter(address: address, topics: topics),
    poll: (filterId) async => [
      for (final item in await getFilterChanges(filterId))
        Log.fromJson(item as Map<String, dynamic>),
    ],
    teardown: uninstallFilter,
  );

  /// A polling watch stream whose cancellation takes effect at once, as
  /// viem's `unwatch` does, instead of when the next event arrives.
  ///
  /// On listen, [setup] runs (it creates the filter, whose result is passed
  /// on), then [poll] runs every [pollingInterval] (right away when
  /// [pollFirst] is set, else after the first interval) and its items are
  /// emitted. Cancelling the subscription wakes the loop out of its sleep,
  /// lets a request already in flight finish, calls [teardown] (it
  /// uninstalls the filter) and only then completes the `cancel()` future,
  /// so no polling request follows it. An error from [setup] or [poll] ends
  /// the stream with that error, after [teardown].
  ///
  /// A failing [teardown] is dropped, as in viem. Differences from viem:
  /// `await subscription.cancel()` waits for the filter to be uninstalled
  /// (viem's `unwatch` returns at once), and a failed poll ends the stream
  /// with its error, where viem reports it to `onError` and keeps polling.
  /// A paused subscription keeps polling and buffers what it receives (as
  /// viem always polls); pause only holds back delivery.
  Stream<T> _pollingStream<T, S>({
    required Duration pollingInterval,
    required Future<S> Function() setup,
    required Future<List<T>> Function(S state) poll,
    Future<void> Function(S state)? teardown,
    bool pollFirst = false,
  }) {
    late final StreamController<T> controller;
    var active = true;
    Timer? sleeper;
    Completer<void>? sleeping;
    Future<void>? loop;

    void wake() {
      sleeper?.cancel();
      final waiting = sleeping;
      if (waiting != null && !waiting.isCompleted) waiting.complete();
    }

    Future<void> run() async {
      S? state;
      var ready = false;
      try {
        state = await setup();
        ready = true;
        var first = pollFirst;
        while (active) {
          if (!first) {
            final waiting = sleeping = Completer<void>();
            sleeper = Timer(pollingInterval, waiting.complete);
            await waiting.future;
            if (!active) break;
          }
          first = false;
          final items = await poll(state as S);
          for (final item in items) {
            if (!active) break;
            controller.add(item);
          }
        }
      } on Object catch (error, stackTrace) {
        if (active) controller.addError(error, stackTrace);
      } finally {
        active = false;
        if (ready && teardown != null) {
          try {
            await teardown(state as S);
          } on Object {
            // A failed cleanup is dropped, as viem's `observe` drops it
            // (`cleanup().catch(() => {})`): it must neither replace the
            // error that ended the stream nor surface as an uncaught error
            // from the cancel that `await for` makes on its own.
          }
        }
        // Not awaited: `close` completes only once the stream is listened to
        // or cancelled, which the caller may do later.
        unawaited(controller.close());
      }
    }

    controller = StreamController<T>(
      onListen: () => loop = run(),
      onCancel: () async {
        active = false;
        wake();
        await loop;
      },
    );
    return controller.stream;
  }

  /// Subscribes via `eth_subscribe(subscriptionType, ...subscribeArgs)` on
  /// [ws], yielding each push notification's raw `result` payload, and
  /// unsubscribing (`eth_unsubscribe`) when the stream is cancelled.
  ///
  /// [ws.notifications] is a broadcast stream, which drops events when
  /// there's no active listener — so a notification for our subscription
  /// could in principle arrive and be lost between `eth_subscribe`'s
  /// response and this generator resuming to listen for it. To rule that
  /// out regardless of the transport's internal event-dispatch timing, a
  /// private single-subscription buffer attaches to [ws.notifications]
  /// *before* sending `eth_subscribe` at all — single-subscription
  /// `StreamController`s queue events added before anything's listening,
  /// so nothing pushed after that attach point can be missed.
  Stream<Object?> _subscribe(
    WebSocketTransport ws,
    String subscriptionType,
    List<Object?> subscribeArgs,
  ) async* {
    final buffered = StreamController<Map<String, dynamic>>();
    final rawSubscription = ws.notifications.listen(buffered.add);
    try {
      final subscriptionId =
          await rpc.request('eth_subscribe', [
                subscriptionType,
                ...subscribeArgs,
              ])
              as String;
      try {
        await for (final notification in buffered.stream) {
          if (notification['method'] != 'eth_subscription') continue;
          final params = notification['params'] as Map<String, dynamic>;
          if (params['subscription'] != subscriptionId) continue;
          yield params['result'];
        }
      } finally {
        await rpc.request('eth_unsubscribe', [subscriptionId]);
      }
    } finally {
      await rawSubscription.cancel();
      await buffered.close();
    }
  }
}
