// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

/// Whether [address], as its 4 or 16 bytes, is one of the open internet. A mail
/// must not reach the router, a printer or a service on the computer itself.
/// Everything that the registries of IANA do not call global is refused, also
/// what is only a way of writing an address of IPv4 in IPv6.
bool isPublicAddress(Uint8List address) => switch (address.length) {
  4 => !_v4.any((range) => range.has(address)),
  // A network that has only IPv6 answers with this for everybody who has only
  // IPv4. Its gateway goes to the address at the end.
  16 when _translated.has(address) => isPublicAddress(
    Uint8List.sublistView(address, 12),
  ),
  // Only this part of IPv6 is given out to anybody.
  16 => _global.has(address) && !_v6.any((range) => range.has(address)),
  _ => false,
};

final class _Range {
  const _Range(this.start, this.bits);

  final List<int> start;
  final int bits;

  bool has(Uint8List address) {
    for (var bit = 0; bit < bits; bit += 8) {
      final left = bits - bit;
      final mask = left >= 8 ? 0xFF : 0xFF << (8 - left) & 0xFF;
      final own = bit ~/ 8 < start.length ? start[bit ~/ 8] : 0;
      if (address[bit ~/ 8] & mask != own & mask) return false;
    }
    return true;
  }
}

const _v4 = [
  _Range([0], 8),
  _Range([10], 8),
  _Range([100, 64], 10),
  _Range([127], 8),
  _Range([169, 254], 16),
  _Range([172, 16], 12),
  _Range([192, 0, 0], 24),
  _Range([192, 0, 2], 24),
  _Range([192, 88, 99], 24),
  _Range([192, 168], 16),
  _Range([198, 18], 15),
  _Range([198, 51, 100], 24),
  _Range([203, 0, 113], 24),
  // For groups, for later, and for everybody.
  _Range([224], 3),
];

const _translated = _Range([0x00, 0x64, 0xFF, 0x9B], 96);
const _global = _Range([0x20], 3);
const _v6 = [
  // Teredo and others for special uses, examples, 6to4.
  _Range([0x20, 0x01, 0x00], 23),
  _Range([0x20, 0x01, 0x0D, 0xB8], 32),
  _Range([0x20, 0x02], 16),
  _Range([0x3F, 0xFF, 0x00], 20),
];
