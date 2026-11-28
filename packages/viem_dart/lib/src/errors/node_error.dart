import 'base_error.dart';

/// The node reports that the call reverted (viem's `ExecutionRevertedError`,
/// from `getNodeError`): the node answered code `3`, or with a message
/// matching [nodeMessage]. The node's own text, when it carries a reason, is
/// shown as the reason.
///
/// viem's other node errors (nonce, fee cap, intrinsic gas and so on) are not
/// ported; a failure that is not a revert stays the error it was.
class ExecutionRevertedError extends ViemError {
  /// Creates an [ExecutionRevertedError] for [cause], with the node's
  /// [message] (`execution reverted: <reason>` or a bare
  /// `execution reverted`).
  ExecutionRevertedError({super.cause, String? message})
    : super(
        'Execution reverted ${_reasonOf(message) ?? 'for an unknown reason'}.',
      );

  /// The JSON-RPC code of a revert (`3`).
  static const int errorCode = 3;

  /// The node messages that count as a revert, matched against the
  /// lowercased message.
  static final RegExp nodeMessage = RegExp(
    r'execution reverted|gas required exceeds allowance',
  );

  static String? _reasonOf(String? message) {
    final reason = message
        ?.replaceFirst('execution reverted: ', '')
        .replaceFirst('execution reverted', '');
    return reason == null || reason.isEmpty ? null : 'with reason: $reason';
  }
}
