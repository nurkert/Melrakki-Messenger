// SPDX-License-Identifier: AGPL-3.0-or-later

/// The country codes with two digits, by the list of the ITU (E.164). Of the
/// others 1 and 7 have one, and all the rest three.
const _two = {
  '20', '27', '30', '31', '32', '33', '34', '36', '39', '40', '41', '43', //
  '44', '45', '46', '47', '48', '49', '51', '52', '53', '54', '55', '56',
  '57', '58', '60', '61', '62', '63', '64', '65', '66', '81', '82', '84',
  '86', '90', '91', '92', '93', '94', '95', '98',
};

/// The first digits of those with three that are given to somebody.
final _three = RegExp(
  r'^(21[1-368]|22|23|24|25[0-8]|26|29[01789]|35|37[0-8]|38[0-35-79]|42[013]|50|59'
  r'|67[02-9]|68[0-35-9]|69[0-2]|80[08]|85[02356]|870|878|88[0-368]|96[0-8]|97[0-79]'
  r'|99[2-68])',
);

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
      : _three.hasMatch(digits)
      ? 3
      : 0;
  return code == 0
      ? '+${_inThrees(digits)}'
      : '+${digits.substring(0, code)} ${_inThrees(digits.substring(code))}';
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
