// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

void main() {
  const long = 'no-reply-k3x9LmPqRsTuVw-7Abcde@mail.example.com';

  test('the owner is enough if nobody else there is called the same', () {
    expect(tellingAddress(long, ['info@example.net']), 'example.com');
    expect(tellingAddress('hi@example.net', [long]), 'example.net');
    expect(tellingAddress(long, [long]), 'example.com');
  });

  test('then the domain, then the address without what is made up', () {
    expect(tellingAddress(long, ['info@news.example.com']), 'mail.example.com');
    expect(
      tellingAddress(long, ['billing@mail.example.com']),
      'no-reply…@mail.example.com',
    );
    expect(
      tellingAddress('billing@mail.example.com', [long]),
      'billing@mail.example.com',
    );
    // Shortened they would be the same.
    const other = 'no-reply-Zz81LmPqRsTuVw-9Abcde@mail.example.com';
    expect(tellingAddress(long, [other]), long);
  });

  test('a provider of personal mail says nothing about anybody', () {
    expect(
      tellingAddress('lantern.service@gmail.com', ['info@example.com']),
      'lantern.service@gmail.com',
    );
  });

  test('a domain that only begins or ends alike is shown as what it is', () {
    expect(
      tellingAddress('info@example.com.example.net', ['info@example.com']),
      'example.net',
    );
    expect(
      tellingAddress('info@my-example.com', ['info@example.com']),
      'my-example.com',
    );
  });
}
