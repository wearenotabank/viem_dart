import 'dart:typed_data';

import '../utils/hex.dart';

/// The bytes of a transaction's `to`: empty for no `to` (`null` or `''`, as
/// viem's serialisers encode `to ?? '0x'` and an empty string as no bytes).
Uint8List transactionToBytes(String? to) =>
    to == null || to.isEmpty ? Uint8List(0) : hexToBytes(to);
