import 'dart:async';
import 'dart:typed_data';

import '../../abi/abi_item.dart';
import '../../abi/encode_parameters.dart';
import '../../abi/event_log.dart';
import '../../abi/function_data.dart';
import '../../client/client.dart';
import '../../client/wallet_client.dart';
import '../../errors/abi_error.dart';
import '../../errors/address_error.dart';
import '../../errors/base_error.dart';
import '../../errors/contract_error.dart';
import '../../errors/transaction_error.dart';
import '../../errors/wrap_error.dart';
import '../../utils/hex.dart';
import '../assert_request.dart';
import '../state_override.dart';
import '../wallet/wallet_actions.dart'; // for WalletClient.sendTransaction()
import 'multicall_actions.dart'; // for MulticallActions.multicall3Address
import 'multicall_raw.dart';
import 'state_actions.dart'; // for PublicClient.call()/getLogs()
import 'watch_actions.dart'; // for PublicClient.watchEvent()

/// Contract-aware actions available on every [PublicClient]: read/simulate a
/// function call, or query/watch a specific event — built on top of
/// [StateActions] and the ABI encode/decode layer.
extension ContractActions on PublicClient {
  /// Calls the read-only (or any) function [abi] on the contract at
  /// [address] with [args], returning its decoded return value(s):
  /// a single value if [abi] has exactly one output, otherwise the full
  /// `List<Object?>` of outputs in order.
  ///
  /// Any failure of the call is thrown as a
  /// [ContractFunctionExecutionError] (viem's `getContractError`) carrying
  /// the function name, [address], [args] and the function, with the
  /// original error as its `cause`:
  ///
  /// - when the node reports a revert (see [RpcError.isExecutionReverted]),
  ///   the cause is a [ContractFunctionRevertedError]: `raw` is the revert
  ///   data, `reason` the revert string or panic description, `data` the
  ///   decoded error, and its own `cause` the [CallExecutionError] with the
  ///   [RpcError] (the node's message is `details` there). Custom errors are
  ///   decoded against [errors], which takes what viem takes from the whole
  ///   ABI: only its `error` items. Data that matches none of them gives
  ///   `signature`;
  /// - when the function has outputs and the call returns `0x`, the cause is
  ///   a [ContractFunctionZeroDataError];
  /// - any other failure (a transport error, a node error that is not a
  ///   revert) is the cause as it is.
  ///
  /// An invalid [address] ([InvalidAddressError]) is thrown before anything
  /// is sent, unwrapped; viem wraps it too.
  ///
  /// When [PublicClient.multicallBatch] is set, concurrent calls sharing
  /// the same [blockNumber]/[blockTag] are auto-combined into a single
  /// `multicall` — see `MulticallBatchConfig`. A batched call that reverts
  /// throws the same [ContractFunctionExecutionError] with a
  /// [ContractFunctionRevertedError] cause (multicall's `allowFailure`
  /// reports the revert as data, so the cause has no [RpcError] of its own).
  ///
  /// [stateOverride] runs the call against temporarily modified account
  /// state (see [AccountStateOverride]). A call with an override is never
  /// batched: a multicall can't carry per-call overrides.
  Future<Object?> readContract({
    required String address,
    required AbiFunction abi,
    List<Object?> args = const [],
    BigInt? blockNumber,
    String blockTag = 'latest',
    List<AccountStateOverride>? stateOverride,
    List<AbiError> errors = const [],
  }) async {
    assertRequestAddresses(to: address);
    final batchConfig = multicallBatch;
    if (batchConfig == null || stateOverride != null) {
      return _readContractDirect(
        address: address,
        abi: abi,
        args: args,
        errors: errors,
        blockNumber: blockNumber,
        blockTag: blockTag,
        stateOverride: stateOverride,
      );
    }
    return _enqueueForMulticallBatch(
      batchConfig,
      address: address,
      abi: abi,
      args: args,
      errors: errors,
      blockNumber: blockNumber,
      blockTag: blockTag,
    );
  }

  Future<Object?> _readContractDirect({
    required String address,
    required AbiFunction abi,
    required List<Object?> args,
    required List<AbiError> errors,
    required BigInt? blockNumber,
    required String blockTag,
    List<AccountStateOverride>? stateOverride,
  }) async {
    final callData = encodeFunctionData(abi, args);
    try {
      final result = await call(
        to: address,
        data: bytesToHex(callData),
        blockNumber: blockNumber,
        blockTag: blockTag,
        stateOverride: stateOverride,
      );
      return _decodeResult(abi, result);
    } on Object catch (error) {
      throw wrapContractError(
        error,
        abi: abi,
        errors: errors,
        args: args,
        address: address,
      );
    }
  }

  Future<Object?> _enqueueForMulticallBatch(
    MulticallBatchConfig batchConfig, {
    required String address,
    required AbiFunction abi,
    required List<Object?> args,
    required List<AbiError> errors,
    required BigInt? blockNumber,
    required String blockTag,
  }) {
    final queues = _multicallQueuesByClient[this] ??= {};
    // Every sub-call in one multicall executes against the same block, so
    // only calls sharing the same (blockNumber, blockTag) can share a batch.
    final blockKey = '${blockNumber ?? ''}:$blockTag';
    final queue = queues.putIfAbsent(blockKey, () => _MulticallQueue());

    final completer = Completer<Object?>();
    queue.pending.add(
      _PendingReadCall(
        address: address,
        abi: abi,
        args: args,
        errors: errors,
        completer: completer,
      ),
    );

    if (queue.pending.length >= batchConfig.batchSize) {
      _flushMulticallQueue(
        queues,
        blockKey,
        queue,
        batchConfig,
        blockNumber: blockNumber,
        blockTag: blockTag,
      );
    } else {
      queue.timer ??= Timer(batchConfig.wait, () {
        _flushMulticallQueue(
          queues,
          blockKey,
          queue,
          batchConfig,
          blockNumber: blockNumber,
          blockTag: blockTag,
        );
      });
    }
    return completer.future;
  }

  void _flushMulticallQueue(
    Map<String, _MulticallQueue> queues,
    String blockKey,
    _MulticallQueue queue,
    MulticallBatchConfig batchConfig, {
    required BigInt? blockNumber,
    required String blockTag,
  }) {
    queue.timer?.cancel();
    queue.timer = null;
    if (queue.pending.isEmpty) return;
    final batch = List<_PendingReadCall>.of(queue.pending);
    queue.pending.clear();
    queues.remove(blockKey);
    unawaited(
      _sendMulticallBatch(
        batch,
        batchConfig,
        blockNumber: blockNumber,
        blockTag: blockTag,
      ),
    );
  }

  Future<void> _sendMulticallBatch(
    List<_PendingReadCall> batch,
    MulticallBatchConfig batchConfig, {
    required BigInt? blockNumber,
    required String blockTag,
  }) async {
    // Not worth a multicall for just one call — send it directly instead.
    if (batch.length == 1) {
      final pending = batch.single;
      try {
        final result = await _readContractDirect(
          address: pending.address,
          abi: pending.abi,
          args: pending.args,
          errors: pending.errors,
          blockNumber: blockNumber,
          blockTag: blockTag,
        );
        pending.completer.complete(result);
      } catch (error, stackTrace) {
        pending.completer.completeError(error, stackTrace);
      }
      return;
    }

    try {
      final results = await multicallRaw(
        this,
        calls: batch
            .map(
              (p) => MulticallCall(
                address: p.address,
                abi: p.abi,
                args: p.args,
                errors: p.errors,
              ),
            )
            .toList(),
        multicallAddress:
            batchConfig.multicallAddress ?? MulticallActions.multicall3Address,
        blockNumber: blockNumber,
        blockTag: blockTag,
      );
      if (results.length != batch.length) {
        throw ViemError(
          'Multicall returned ${results.length} results for '
          '${batch.length} calls.',
        );
      }
      for (var i = 0; i < batch.length; i++) {
        final result = results[i];
        if (result.success) {
          // Decoded per call: an empty or undecodable result fails only its
          // own read, as in viem.
          try {
            batch[i].completer.complete(
              _decodeResult(batch[i].abi, bytesToHex(result.returnData)),
            );
          } on Object catch (error, stackTrace) {
            batch[i].completer.completeError(
              wrapContractError(
                error,
                abi: batch[i].abi,
                errors: batch[i].errors,
                args: batch[i].args,
                address: batch[i].address,
              ),
              stackTrace,
            );
          }
        } else {
          batch[i].completer.completeError(
            wrapRevertData(
              result.returnData,
              abi: batch[i].abi,
              errors: batch[i].errors,
              args: batch[i].args,
              address: batch[i].address,
            ),
          );
        }
      }
    } catch (error, stackTrace) {
      // As viem's `call` does for a failure of the scheduled multicall: the
      // error is the cause of a `CallExecutionError` for the Multicall3
      // address, which `getContractError` keeps as the read's cause (a `0x`
      // answer is not turned into a zero-data error of the read's function).
      final wrapped = error is CallExecutionError
          ? error
          : wrapCallError(
              error,
              chain: chain,
              to:
                  batchConfig.multicallAddress ??
                  MulticallActions.multicall3Address,
            );
      for (final pending in batch) {
        pending.completer.completeError(
          wrapContractError(
            wrapped,
            abi: pending.abi,
            errors: pending.errors,
            args: pending.args,
            address: pending.address,
          ),
          stackTrace,
        );
      }
    }
  }

  /// Simulates calling [abi] on the contract at [address] as if sent
  /// [from] a given account with [value] — useful for previewing a
  /// state-changing function's result or confirming it wouldn't revert,
  /// without submitting a transaction (`eth_call` never commits state
  /// regardless of the function's mutability). [stateOverride] runs the
  /// simulation against temporarily modified account state (see
  /// [AccountStateOverride]).
  ///
  /// A failure is thrown as [readContract] throws it, a
  /// [ContractFunctionExecutionError] with the function, [address], [args]
  /// and [from] (viem's `sender`), and the revert as its cause; custom
  /// errors are decoded against [errors].
  Future<Object?> simulateContract({
    required String address,
    required AbiFunction abi,
    List<Object?> args = const [],
    String? from,
    BigInt? value,
    BigInt? blockNumber,
    String blockTag = 'latest',
    List<AccountStateOverride>? stateOverride,
    List<AbiError> errors = const [],
  }) async {
    assertRequestAddresses(from: from, to: address);
    final callData = encodeFunctionData(abi, args);
    try {
      final result = await call(
        from: from,
        to: address,
        data: bytesToHex(callData),
        value: value,
        blockNumber: blockNumber,
        blockTag: blockTag,
        stateOverride: stateOverride,
      );
      return _decodeResult(abi, result);
    } on Object catch (error) {
      throw wrapContractError(
        error,
        abi: abi,
        errors: errors,
        args: args,
        address: address,
        sender: from,
      );
    }
  }

  /// Fetches and decodes past logs for [event] emitted by the contract at
  /// [address], optionally filtered by indexed parameter values in [args].
  ///
  /// As in viem, [strict] defaults to `false`: a log that does not fit
  /// [event] (fewer topics than indexed parameters, data that does not
  /// decode) is kept, decoded as far as [decodeEventLog] gets with
  /// `strict: false`; one that cannot be decoded at all (a topic shorter than
  /// 32 bytes) is kept with no arguments. A log with another `topics[0]` is
  /// skipped. With `strict: true` every log that does not fit is skipped.
  /// With [args], a log that lacks a filtered argument is skipped too. None
  /// of them fails the call. See `_decodeLog` for the differences from
  /// viem's `parseEventLogs`.
  Future<List<Map<String, Object?>>> getContractEvents({
    required String address,
    required AbiEvent event,
    Map<String, Object?> args = const {},
    BigInt? fromBlockNumber,
    String fromBlockTag = 'earliest',
    BigInt? toBlockNumber,
    String toBlockTag = 'latest',
    bool strict = false,
  }) async {
    final topics = encodeEventTopics(event, args);
    final logs = await getLogs(
      address: address,
      topics: topics,
      fromBlockNumber: fromBlockNumber,
      fromBlockTag: fromBlockTag,
      toBlockNumber: toBlockNumber,
      toBlockTag: toBlockTag,
    );
    return [
      for (final log in logs)
        ?_decodeLog(
          event,
          log.topics,
          log.data,
          strict: strict,
          args: args,
          selector: event.anonymous ? null : topics.first,
        ),
    ];
  }

  /// Emits each new decoded occurrence of [event] from the contract at
  /// [address], optionally filtered by indexed parameter values in [args].
  ///
  /// [strict], the skipping and the [args] check work as in
  /// [getContractEvents]; none raises an error on the stream.
  ///
  /// Differences from viem: over a `WebSocketTransport` viem does not use
  /// `parseEventLogs`. Its subscription decodes strictly by default and
  /// emits a log that does not fit with empty `args`, even with
  /// `strict: true` when a topic does not decode. Here both transports
  /// follow the rule of [getContractEvents].
  Stream<Map<String, Object?>> watchContractEvent({
    required String address,
    required AbiEvent event,
    Map<String, Object?> args = const {},
    Duration pollingInterval = const Duration(seconds: 4),
    bool strict = false,
  }) {
    // Encoded here, but an invalid argument arrives as an error event on the
    // stream (not thrown from the call), as it did before and as viem's
    // `watchContractEvent` reports it through `onError`.
    final List<String?> topics;
    try {
      topics = encodeEventTopics(event, args);
    } on Object catch (error, stackTrace) {
      return Stream.error(error, stackTrace);
    }
    final selector = event.anonymous ? null : topics.first;
    return watchEvent(
          address: address,
          topics: topics,
          pollingInterval: pollingInterval,
        )
        .map(
          (log) => _decodeLog(
            event,
            log.topics,
            log.data,
            strict: strict,
            args: args,
            selector: selector,
          ),
        )
        .where((decoded) => decoded != null)
        .cast<Map<String, Object?>>();
  }
}

/// Decodes one log for [ContractActions.getContractEvents] and
/// [ContractActions.watchContractEvent] as viem's `parseEventLogs` does for a
/// single event. Returns `null` for a skipped log, never throws.
///
/// - A log whose `topics[0]` is not [event]'s signature hash (or that has no
///   topics) fits no event and is skipped, strict or not. For an anonymous
///   event, which has no signature topic, a log fits when it has as many
///   topics as the event has indexed parameters.
/// - A log that decodes strictly is returned.
/// - Otherwise it is skipped with `strict: true`. With `strict: false` it is
///   kept: decoded as far as `decodeEventLog(strict: false)` gets, or, when
///   even that throws (a topic shorter than 32 bytes), with an empty map, as
///   viem keeps the event name with empty `args`. An anonymous event is
///   skipped instead, as in viem. `data` that is not hex counts as data that
///   cannot be decoded.
/// - With [args], a kept log that lacks a filtered argument (a non-null
///   value) is skipped, as viem's `includesArgs` skips it.
///
/// Differences: viem returns the whole log with `eventName` and `args`; here
/// the result is the `args` map alone, so a kept log with nothing decoded is
/// `{}`. A filtered value that is present but not equal is not compared
/// again: the node has matched it through the topics, and a log that
/// decoded strictly carries the topic values. A decoded value that differs
/// from the filter (a partial decode of a non-strict log) is kept; viem
/// would skip it.
Map<String, Object?>? _decodeLog(
  AbiEvent event,
  List<String> topics,
  String data, {
  required bool strict,
  required Map<String, Object?> args,
  required String? selector,
}) {
  if (event.anonymous) {
    final indexed = event.inputs.where((p) => p.indexed == true).length;
    if (topics.length != indexed) return null;
  } else if (topics.isEmpty || topics[0] != selector) {
    return null;
  }
  Uint8List bytes;
  try {
    bytes = hexToBytes(data);
  } on Object {
    bytes = Uint8List(0);
  }
  Map<String, Object?> decoded;
  try {
    decoded = decodeEventLog(event, topics: topics, data: bytes, strict: true);
  } on Object {
    if (strict || event.anonymous) return null;
    try {
      decoded = decodeEventLog(
        event,
        topics: topics,
        data: bytes,
        strict: false,
      );
    } on Object {
      decoded = <String, Object?>{};
    }
  }
  for (final entry in args.entries) {
    if (entry.value != null && !decoded.containsKey(entry.key)) return null;
  }
  return decoded;
}

/// Contract-aware write actions available on every [WalletClient].
extension ContractWalletActions on WalletClient {
  /// Calls the state-changing function [abi] on the contract at [address]
  /// with [args], signing and submitting the transaction (via
  /// [WalletActions.sendTransaction]) and returning its hash. Unlike
  /// [ContractActions.simulateContract], this actually commits state.
  ///
  /// A failure is thrown as viem's `writeContract` throws it (through
  /// `getContractError`): a [ContractFunctionExecutionError] (function,
  /// address, arguments, sender) whose `cause` is
  ///
  /// - a [ContractFunctionRevertedError] when the node reports a revert (the
  ///   gas estimate reverts, as it does before a node accepts a failing
  ///   transaction), decoded against [errors] (the `error` items of the ABI;
  ///   `Contract.write` and the generated writes pass them) and Solidity's
  ///   `Error` / `Panic`, with the [TransactionExecutionError] of
  ///   [WalletActions.sendTransaction] as its own `cause`;
  /// - that [TransactionExecutionError] otherwise.
  ///
  /// The encoding of [args] is thrown first, unwrapped, as in viem. An
  /// invalid address ([InvalidAddressError]) is thrown unwrapped too, where
  /// viem wraps it (the same difference as for `call`).
  Future<String> writeContract({
    required String address,
    required AbiFunction abi,
    List<Object?> args = const [],
    List<AbiError> errors = const [],
    String? from,
    BigInt? value,
    BigInt? gas,
    BigInt? maxFeePerGas,
    BigInt? maxPriorityFeePerGas,
    int? nonce,
  }) async {
    final callData = encodeFunctionData(abi, args);
    try {
      return await sendTransaction(
        from: from,
        to: address,
        data: bytesToHex(callData),
        value: value,
        gas: gas,
        maxFeePerGas: maxFeePerGas,
        maxPriorityFeePerGas: maxPriorityFeePerGas,
        nonce: nonce,
      );
    } on InvalidAddressError {
      rethrow;
    } on Object catch (error, stackTrace) {
      Error.throwWithStackTrace(
        wrapContractError(
          error,
          abi: abi,
          errors: errors,
          args: args,
          address: address,
          sender: from ?? account.address,
        ),
        stackTrace,
      );
    }
  }

  /// Deploys a contract: signs and submits a `to`-less transaction whose
  /// data is [bytecode] followed by the ABI-encoded [args] (per [abi]'s
  /// constructor inputs, if any), returning the deployment transaction's
  /// hash. Pass [abi] (and [args]) only when the contract has constructor
  /// parameters to encode — omit both to deploy [bytecode] as-is.
  ///
  /// The deployed contract's address isn't returned directly — read it off
  /// `contractAddress` on the receipt once mined, e.g. via
  /// `waitForTransactionReceipt`.
  Future<String> deployContract({
    required Uint8List bytecode,
    AbiConstructor? abi,
    List<Object?> args = const [],
    String? from,
    BigInt? value,
    BigInt? gas,
    BigInt? maxFeePerGas,
    BigInt? maxPriorityFeePerGas,
    int? nonce,
  }) {
    final encodedArgs = abi == null
        ? Uint8List(0)
        : encodeAbiParameters(abi.inputs, args);
    final data = Uint8List.fromList([...bytecode, ...encodedArgs]);
    return sendTransaction(
      from: from,
      data: bytesToHex(data),
      value: value,
      gas: gas,
      maxFeePerGas: maxFeePerGas,
      maxPriorityFeePerGas: maxPriorityFeePerGas,
      nonce: nonce,
    );
  }
}

/// Per-[PublicClient] readContract batch queues, keyed by block context —
/// attached via [Expando] rather than a field on [PublicClient] itself, so
/// this batching machinery stays co-located with the action it serves
/// instead of leaking into the core client class.
final Expando<Map<String, _MulticallQueue>> _multicallQueuesByClient =
    Expando();

class _MulticallQueue {
  final List<_PendingReadCall> pending = [];
  Timer? timer;
}

class _PendingReadCall {
  _PendingReadCall({
    required this.address,
    required this.abi,
    required this.args,
    required this.errors,
    required this.completer,
  });
  final String address;
  final AbiFunction abi;
  final List<Object?> args;
  final List<AbiError> errors;
  final Completer<Object?> completer;
}

/// Decodes [result], the hex return data of a call to [abi]. Like viem's
/// `decodeFunctionResult`, empty data for a function with outputs is an
/// [AbiDecodingZeroDataError] (the caller turns it into a
/// [ContractFunctionZeroDataError]).
Object? _decodeResult(AbiFunction abi, String result) {
  final bytes = hexToBytes(result);
  if (abi.outputs.isNotEmpty && bytes.isEmpty) {
    throw const AbiDecodingZeroDataError();
  }
  return _unwrapSingle(decodeFunctionResult(abi, bytes));
}

Object? _unwrapSingle(List<Object?> outputs) =>
    outputs.length == 1 ? outputs.single : outputs;
