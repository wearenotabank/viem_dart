import 'base_error.dart';

/// Thrown when a read lies outside the data being decoded (viem's
/// `PositionOutOfBoundsError`): the last byte of the read is [position] in
/// data of [length] bytes.
class PositionOutOfBoundsError extends ViemError {
  /// Creates a [PositionOutOfBoundsError] for a read ending at [position]
  /// in [length] bytes of data.
  PositionOutOfBoundsError({required this.length, required this.position})
    : super(
        'Position `$position` is out of bounds (`0 < position < $length`).',
      );

  /// The size of the data in bytes.
  final int length;

  /// The position of the last byte the read needed.
  final int position;
}

/// Thrown when decoding re-reads data more often than a well-formed encoding
/// needs (viem's `RecursiveReadLimitExceededError`); `decodeAbiParameters`
/// raises it for offsets that share or point back into one tail and for a
/// huge array of zero-width elements.
class RecursiveReadLimitExceededError extends ViemError {
  /// Creates a [RecursiveReadLimitExceededError] after [count] reads against
  /// a [limit].
  RecursiveReadLimitExceededError({required this.count, required this.limit})
    : super(
        'Recursive read limit of `$limit` exceeded '
        '(recursive read count: `$count`).',
      );

  /// The number of recursive reads, counting the one that exceeded the limit.
  final int count;

  /// The limit.
  final int limit;
}
