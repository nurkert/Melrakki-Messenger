// SPDX-License-Identifier: AGPL-3.0-or-later

/// Legal forms as they stand at the end of a company's name. The short ones only
/// in the letters in which they are written: "Ben Ag" is a person.
final _form = RegExp(
  r'(?:^|[\s,.&+(-]+)(?:'
  r'(?:[Gg]emeinnützige\s+)?[Gg][Mm][Bb][Hh]|[Gg][Gg][Mm][Bb][Hh]'
  r'|[Ll]imited|LIMITED|[Ll][Tt][Dd]a?|L\.?T\.?D|[Ii]nc|INC|[Ii]ncorporated'
  r'|[Cc]orp|CORP|[Cc]orporation|[Ll]{2}[Cc]|L\.L\.C|LLP|PLC|[Pp]lc|Pte|PTE|Pty|PTY'
  r'|AG|SE|KG|KGaA|OHG|GbR|UG|eG|mbH|e\.\s?[KVG]|Co'
  r'|S\.?\s?[àaAÀ]\.?\s?[rR]\.?\s?[lL]|SARL|SAS|S\.A\.S|SA|S\.A|SpA|S\.p\.A|Srl|S\.r\.l'
  r'|SL|S\.L|B\.?V|N\.?V|A/S|ApS|AS|ASA|AB|Oy|Oyj|Sp\.\s?z\s?o\.\s?o|s\.r\.o|Kft'
  r'|\(haftungsbeschränkt\)'
  r')[.)]*\s*$',
);

/// Where a company says for which country a part of it is there.
final _country = RegExp(
  r'(?:^|[\s,(-]+)(?:Ireland|Irland|Germany|Deutschland|Austria|Österreich'
  r'|Switzerland|Schweiz|Luxembourg|Luxemburg|Netherlands|Nederland|France'
  r'|Frankreich|Belgium|Belgien|Italy|Italia|Italien|Spain|España|Spanien'
  r'|Poland|Polska|Polen|Denmark|Dänemark|Sweden|Schweden|Norway|Norwegen'
  r'|UK|U\.K|United Kingdom|USA|U\.S|US|EU|EMEA|Europe|Europa|International)'
  r'[.)]*\s*$',
);

final _end = RegExp(r'[\s,&+(-]+$');
final _isSaying = RegExp(r'[\p{L}\p{N}]{2}', unicode: true);

/// [name] without the legal form at its end and the country beside that:
/// "Lantern Tea Ireland Limited" is "Lantern Tea". Only for showing. What does
/// not end with a legal form stays as it is, and so does a name of which nothing
/// would be left.
String shortCompanyName(String name) {
  String? without(String text, RegExp end) {
    final match = end.firstMatch(text);
    if (match == null) return null;
    final rest = text.substring(0, match.start).replaceFirst(_end, '');
    return _isSaying.hasMatch(rest) ? rest : null;
  }

  // Also "Hut GmbH Deutschland".
  final inCountry = without(name, _country);
  var short = without(name, _form);
  if (short == null && inCountry != null) short = without(inCountry, _form);
  if (short == null) return name;
  // Several of them, as in "GmbH & Co. KG".
  while (true) {
    final shorter = without(short!, _form);
    if (shorter == null) break;
    short = shorter;
  }
  return without(short, _country) ?? short;
}
