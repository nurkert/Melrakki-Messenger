// SPDX-License-Identifier: AGPL-3.0-or-later

/// The country codes with two digits, by the list of the ITU (E.164). Of the
/// others 1 and 7 have one, and all the rest three, so that cutting into threes sets
/// them apart as well.
const _two = {
  '20', '27', '30', '31', '32', '33', '34', '36', '39', '40', '41', '43', //
  '44', '45', '46', '47', '48', '49', '51', '52', '53', '54', '55', '56',
  '57', '58', '60', '61', '62', '63', '64', '65', '66', '81', '82', '84',
  '86', '90', '91', '92', '93', '94', '95', '98',
};

final _fillers = RegExp(
  // Whatever people write between digits, and the signs of direction that come
  // along when a number is copied from an address book.
  r'[\s()./\u00A0\u2007\u202F\u2010-\u2015\u200E\u200F\u202A-\u202E\u2066-\u2069-]',
);
final _international = RegExp(r'^\+[1-9][0-9]{6,14}$');

/// The telephone number that somebody has [typed], as a bridge wants it: a plus
/// sign, the code of the country and digits alone. Null without that code: which
/// country is meant is never guessed, because the code to sign in would go to
/// somebody else.
String? numberToSend(String typed) {
  final number = _withoutFillers(typed);
  return _international.hasMatch(number) && !hasZeroTooMany(typed)
      ? number
      : null;
}

/// Whether the code of the country stands before the zero that is only dialled
/// within it, as in +49 0171. Of the countries whose code has two digits, only
/// in Italy a number can begin with one.
bool hasZeroTooMany(String typed) {
  final number = _withoutFillers(typed);
  if (!RegExp(r'^\+[1-9][0-9]0').hasMatch(number)) return false;
  final code = number.substring(1, 3);
  return code != '39' && _two.contains(code);
}

/// Whether [typed] is meant as a telephone number: enough digits, and nothing
/// but what people write between them.
bool isLikeNumber(String typed) =>
    RegExp(r'^\+?[0-9]{5,20}$').hasMatch(_withoutFillers(typed));

/// The code of each country in which a number is dialled with one zero that goes
/// when it is called from abroad. Only such a number is surely one without its
/// country, and not one without the code of a town.
const _dialledWithZero = {
  'AT': '43', 'AU': '61', 'BE': '32', 'CH': '41', 'DE': '49', 'FI': '358', //
  'FR': '33', 'GB': '44', 'IE': '353', 'NL': '31', 'NZ': '64', 'SE': '46',
};

/// The same as [numberToSend], also for a number that somebody in [region], as
/// "DE", has written down without the country. Null wherever more than one
/// number could be meant.
///
/// Only to compare a number with one that is known in full. None made here may
/// be dialled or sent.
String? numberToCompare(String written, {String? region}) {
  final whole = numberToSend(written);
  if (whole != null) return whole;
  final digits = _withoutFillers(written);
  if (region == 'US' || region == 'CA') {
    return RegExp(r'^1?[2-9][0-9]{2}[2-9][0-9]{6}$').hasMatch(digits)
        ? '+1${digits.substring(digits.length - 10)}'
        : null;
  }
  final code = _dialledWithZero[region];
  return code != null && RegExp(r'^0[1-9][0-9]{6,12}$').hasMatch(digits)
      ? numberToSend('+$code${digits.substring(1)}')
      : null;
}

String _withoutFillers(String typed) {
  final number = typed
      // The zero that is only dialled within the country.
      .replaceFirst(RegExp(r'\(0\)'), '')
      .replaceAll(_fillers, '');
  return number.startsWith('00') ? '+${number.substring(2)}' : number;
}

/// The telephone number [digits], which begin with the country code, so that a
/// person can read it. Null if it cannot be one.
///
/// Only the country is set apart, and in North America what belongs together
/// there. How other countries write their numbers is not known here, so these
/// are cut into threes, which claims nothing.
String? readableNumber(String digits) {
  if (!RegExp(r'^[1-9][0-9]{6,14}$').hasMatch(digits)) return null;
  if (digits.startsWith('1')) {
    return digits.length == 11
        ? '+1 ${digits.substring(1, 4)} ${digits.substring(4, 7)} '
              '${digits.substring(7)}'
        : '+${_inThrees(digits)}';
  }
  final code = digits.startsWith('7')
      ? 1
      : _two.contains(digits.substring(0, 2))
      ? 2
      : 3;
  return '+${digits.substring(0, code)} ${_inThrees(digits.substring(code))}';
}

/// No digit stands alone at the end.
String _inThrees(String digits) {
  final parts = <String>[];
  var rest = digits;
  while (rest.length > 4) {
    parts.add(rest.substring(0, 3));
    rest = rest.substring(3);
  }
  return [...parts, rest].join(' ');
}
