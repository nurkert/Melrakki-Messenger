// SPDX-License-Identifier: AGPL-3.0-or-later
import 'hidden_senders.dart';
import 'sender_names.dart';

/// What of [address] tells it apart from [others] that are called the same, as
/// short as it can be without hiding whose it is: the domain of its owner, or
/// the whole domain, or the address without what a program has made up in it.
///
/// At a provider of personal mail the domain says nothing about anybody, so the
/// whole address stands there.
String tellingAddress(String address, Iterable<String> others) {
  String readable(String one) => switch (hiddenSender(one)) {
    null => one,
    (:final local, :final domain) => '$local@$domain',
  };
  final own = readable(address);
  final at = own.lastIndexOf('@');
  final house = houseOf(address);
  if (at < 1 || house == null) return own;
  final host = own.substring(at + 1);
  final rest = [
    for (final one in others)
      if (one != address) readable(one),
  ];
  if (!rest.any((one) => houseOf(one) == house)) {
    // As it is written there. It may be another spelling than that of the list
    // of owners.
    return host.length > house.length && host.endsWith('.$house')
        ? house
        : host;
  }
  if (!rest.any((one) => one.endsWith('@$host'))) return host;
  final short = '${_withoutTokens(own.substring(0, at))}@$host';
  return rest.any((one) {
        final end = one.lastIndexOf('@');
        return end > 0 &&
            '${_withoutTokens(one.substring(0, end))}@${one.substring(end + 1)}' ==
                short;
      })
      ? own
      : short;
}

/// "no-reply-k3x9LmPqRsTuVw" is "no-reply…".
String _withoutTokens(String local) {
  final words = local.split(_gaps);
  final first = words.indexWhere(_isToken);
  if (first < 0)
    return local.length > 40 ? '${local.substring(0, 24)}…' : local;
  final kept = words.take(first).fold(0, (sum, one) => sum + one.length + 1);
  return first == 0 ? '…' : '${local.substring(0, kept - 1)}…';
}

final _gaps = RegExp(r'[-_.+=]');

/// Whether nobody has chosen that: long, and with digits or capitals inside.
bool _isToken(String word) =>
    word.length >= 8 &&
    (word.contains(RegExp('[0-9]')) && word.contains(RegExp('[A-Za-z]')) ||
        word.contains(RegExp('[a-z][A-Z]')));
