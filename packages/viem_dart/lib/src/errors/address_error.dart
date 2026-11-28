import 'base_error.dart';

/// Thrown when a value that has to be an address is not one: not `0x` plus
/// 40 hex digits, or a mixed-case address whose EIP-55 checksum is wrong
/// (viem's `InvalidAddressError`).
class InvalidAddressError extends ViemError {
  /// Creates an [InvalidAddressError] for [address].
  InvalidAddressError({required this.address})
    : super(
        'Address "$address" is invalid.',
        metaMessages: const [
          '- Address must be a hex value of 20 bytes (40 hex characters).',
          '- Address must match its checksum counterpart.',
        ],
      );

  /// The rejected value.
  final String address;
}
