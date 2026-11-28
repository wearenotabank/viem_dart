import '../errors/address_error.dart';
import '../utils/address.dart';

/// Rejects, before anything is sent or signed, a request whose [to] or
/// sender [from] is not a valid address, with the checksum check on: viem's
/// `assertRequest` calls `isAddress` strictly for both.
void assertRequestAddresses({String? from, String? to}) {
  for (final address in [from, to]) {
    if (address != null && address.isNotEmpty && !isAddress(address)) {
      throw InvalidAddressError(address: address);
    }
  }
}
