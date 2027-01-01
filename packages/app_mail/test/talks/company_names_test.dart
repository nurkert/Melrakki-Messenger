// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_mail/src/talks/company_names.dart';
import 'package:test/test.dart';

void main() {
  for (final (name, short) in [
    ('Lantern Tea Ireland Limited', 'Lantern Tea'),
    ('Lantern Tea Ltd.', 'Lantern Tea'),
    ('Lantern Tea, Inc.', 'Lantern Tea'),
    ('Lantern Tea LLC', 'Lantern Tea'),
    ('Hüttenwerk GmbH', 'Hüttenwerk'),
    ('Hüttenwerk GmbH & Co. KG', 'Hüttenwerk'),
    ('Hüttenwerk Deutschland GmbH', 'Hüttenwerk'),
    ('Hüttenwerk GmbH Deutschland', 'Hüttenwerk'),
    ('Hüttenwerk AG (Schweiz)', 'Hüttenwerk'),
    ('Hüttenwerk UG (haftungsbeschränkt)', 'Hüttenwerk'),
    ('Lantern Europe S.à r.l.', 'Lantern'),
    ('Lantern S.a.r.l.', 'Lantern'),
    ('Lantern B.V.', 'Lantern'),
    ('Lantern SE', 'Lantern'),
    // Nobody has a legal form here.
    ('Lantern Tea', 'Lantern Tea'),
    ('Visit Ireland', 'Visit Ireland'),
    ('Lantern Deutschland', 'Lantern Deutschland'),
    ('GmbH Times', 'GmbH Times'),
    // People.
    ('Lea Berg', 'Lea Berg'),
    ('Ben Ag', 'Ben Ag'),
    ('Mai Se', 'Mai Se'),
    ('Ines Inciarte', 'Ines Inciarte'),
    ('Tom Marco', 'Tom Marco'),
    ('Jonas', 'Jonas'),
    ('Eva Salas', 'Eva Salas'),
    // Nothing would be left.
    ('GmbH', 'GmbH'),
    ('Ireland Limited', 'Ireland'),
    ('AG', 'AG'),
    ('', ''),
  ]) {
    test('"$name" is shown as "$short"', () {
      expect(shortCompanyName(name), short);
    });
  }
}
