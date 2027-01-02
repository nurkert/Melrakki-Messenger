// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:html/dom.dart';
import 'package:meta/meta.dart';

import '../content/body_reader.dart';
import '../content/mail_content.dart';
import '../content/run_apart.dart';
import '../view/html_reader.dart' show parseBounded;
import 'order_limits.dart';

/// Whether a mail can have such data at all. Most have none, and are not read a
/// second time.
bool namesData(String html) => _schema.hasMatch(html);

final _schema = RegExp(r'schema\.org', caseSensitive: false);

/// What the mail [raw] says about orders in data for programs, on an isolate of
/// its own and with a limit in time. Empty if that is too much, or wrong.
Future<List<OrderFacts>> readOrders(
  Uint8List raw, {
  Duration limit = OrderLimits.time,
  @visibleForTesting List<OrderFacts> Function(Uint8List) read = ordersInMail,
}) async => (await runApart(raw, read, limit)).answer ?? const [];

/// The same without another isolate.
@visibleForTesting
List<OrderFacts> ordersInMail(Uint8List raw) => switch (readContent(raw)) {
  MailContent(:final body) => combined([
    for (final part in body)
      if (part case HtmlPart(:final html)) ...ordersInHtml(html),
  ]),
  SourceOnly() => const [],
};

/// What stands in the JSON-LD and in the microdata of a page of a stranger.
@visibleForTesting
List<OrderFacts> ordersInHtml(String html) {
  if (html.length > OrderLimits.html || !namesData(html)) return const [];
  try {
    final found = _pieces(parseBounded(html).document);
    final reader = _DataReader();
    for (final script in found.scripts) {
      final text = script.text;
      final data = text.length > OrderLimits.json ? null : _json(text);
      // Nobody knows what it would say against the rest.
      if (data == null && namesData(text)) return const [];
      reader.look(data, 0);
    }
    // No program of a shop says it in both ways and means two things. Text that
    // somebody else has written into the mail can hold marks, but no script.
    if (reader.found.isNotEmpty) return reader.found;
    reader.voice = OrderVoice.marks;
    for (final element in found.items) {
      reader.look(reader.itemOf(element, 0), 0);
    }
    return reader.found;
  } on _TooMuch {
    return const [];
  } on Exception {
    // Markup beyond what anybody writes.
    return const [];
  }
}

/// What marks the beginning of an older mail, in the names that programs give
/// it. With the first ones everything behind it belongs to that.
const _olderFollows = {'divrplyfwdmsg', 'appendonsend', 'outlookmessageheader'};
const _older = {
  'gmail_quote', 'gmail_quote_container', 'gmail_extra', 'yahoo_quoted', //
  'moz-cite-prefix', 'moz-forward-container', 'protonmail_quote',
  'tutanota_quote', 'zmail_extra', 'mail-quote',
};
const _quotes = {'blockquote', 'q', 'cite'};

Set<String> _namesOf(Element element) => {
  for (final name in ['class', 'id'])
    ...(element.attributes[name] ?? '').toLowerCase().split(RegExp(r'\s+')),
};

bool _isQuote(Element element) =>
    _quotes.contains(element.localName) ||
    _namesOf(element).any(_older.contains);

/// The JSON-LD and the outermost items of microdata, without those in what the
/// mail only quotes.
({List<Element> scripts, List<Element> items}) _pieces(Document document) {
  final scripts = <Element>[], items = <Element>[];
  var isOver = false;
  void go(Element element, {required bool isInItem}) {
    if (isOver || _isQuote(element)) return;
    if (_namesOf(element).any(_olderFollows.contains)) {
      isOver = true;
      return;
    }
    if (element.localName == 'script') {
      final type = (element.attributes['type'] ?? '').trim().toLowerCase();
      if (type.startsWith('application/ld+json') &&
          scripts.length < OrderLimits.pieces) {
        scripts.add(element);
      }
      return;
    }
    final isItem = element.attributes.containsKey('itemscope');
    if (isItem && !isInItem) items.add(element);
    for (final child in element.children) {
      go(child, isInItem: isInItem || isItem);
    }
  }

  if (document.documentElement case final root?) go(root, isInItem: false);
  return (scripts: scripts, items: items);
}

/// Some programs wrap it as if old browsers could read it. Nothing else that is
/// wrong in it is repaired.
Object? _json(String text) {
  final bare = text
      .trim()
      .replaceFirst(RegExp(r'^(?:<!--|//\s*<!\[CDATA\[|<!\[CDATA\[)'), '')
      .replaceFirst(RegExp(r'(?:-->|(?://\s*)?\]\]>)$'), '');
  try {
    return jsonDecode(bare);
  } on FormatException {
    return null;
  }
}

/// One entry for each number. What speaks of the whole order counts before what
/// speaks of a parcel or a bill. Where two of the same kind say different things
/// about one order, nobody knows which is right, and neither counts. Marks in the
/// text count only if no script of the mail speaks.
List<OrderFacts> combined(List<OrderFacts> all) {
  final byNumber = <String, List<OrderFacts>>{};
  final hasScript = all.any((one) => one.voice == OrderVoice.script);
  for (final one in all) {
    if (hasScript && one.voice == OrderVoice.marks) continue;
    (byNumber[one.key] ??= []).add(one);
  }
  T? said<T extends Object>(List<OrderFacts> some, T? Function(OrderFacts) of) {
    for (final isWhole in [true, false]) {
      final values = {
        for (final one in some)
          if (one.isWhole == isWhole) ?of(one),
      };
      if (values.isNotEmpty) return values.length == 1 ? values.single : null;
    }
    return null;
  }

  return [
    for (final some in byNumber.values.take(OrderLimits.orders))
      () {
        OrderFacts? withItems(bool isWhole) => some
            .where((one) => one.isWhole == isWhole && one.items.isNotEmpty)
            .firstOrNull;
        final items = withItems(true) ?? withItems(false);
        final price = said(some, (one) => one.price);
        final isPartOnly = price == null
            ? false
            : !some.any((one) => one.isWhole && one.price != null);
        return OrderFacts(
          some.first.number,
          status: said(some, (one) => one.status),
          price: price,
          items: items?.items ?? const [],
          moreItems: items?.moreItems ?? 0,
          isWhole: (items?.isWhole ?? true) && !isPartOnly,
          voice: some.first.voice,
        );
      }(),
  ];
}

final _number = RegExp(r'^#? ?[A-Za-z0-9][A-Za-z0-9 ._/#-]*$');

/// A number of an order as it can be shown, or null. Only letters and signs that
/// everybody can tell apart, and one digit that is not a zero: what programs put
/// in for a number they do not have has none.
String? orderNumberOf(String? said) {
  final text = said?.trim();
  return text == null ||
          text.length > OrderLimits.number ||
          !_number.hasMatch(text) ||
          !text.contains(RegExp('[1-9]'))
      ? null
      : text.replaceFirst(_sign, '');
}

final _sign = RegExp('^# ?');

final class _TooMuch implements Exception {
  const _TooMuch();
}

/// Goes through values that came from JSON or from microdata. Whatever has
/// another type than it should have is as if it were not there.
final class _DataReader {
  final found = <OrderFacts>[];

  /// Of what is looked at now.
  OrderVoice voice = OrderVoice.script;
  var _nodes = 0;

  void _count(int depth) {
    if (depth > OrderLimits.depth || ++_nodes > OrderLimits.nodes) {
      throw const _TooMuch();
    }
  }

  void look(Object? value, int depth) {
    if (value is! Map && value is! List) return;
    _count(depth);
    if (value is List) {
      for (final one in value) {
        look(one, depth + 1);
      }
    } else if (value is Map) {
      if (found.length < OrderLimits.orders * 10) _take(value);
      for (final one in value.values) {
        look(one, depth + 1);
      }
    }
  }

  void _take(Map<Object?, Object?> data) {
    final types = _typesOf(data);
    if (types.contains('Order')) {
      _add(
        data,
        status: data['orderStatus'],
        price: _total(data),
        items: _itemsOf([
          ..._all(data['orderedItem']),
          ..._all(data['acceptedOffer']),
        ]),
        isWhole: true,
      );
    } else if (types.contains('ParcelDelivery')) {
      final items = _itemsOf(_all(data['itemShipped']));
      for (final order in _all(data['partOfOrder'])) {
        if (order is! Map) continue;
        _add(order, status: order['orderStatus'], items: items, isWhole: false);
      }
    } else if (types.contains('Invoice')) {
      final orders = _all(data['referencesOrder'])
          .whereType<Map<Object?, Object?>>()
          .toList();
      for (final order in orders) {
        _add(
          order,
          // The bill for several says nothing about each.
          price: orders.length == 1 ? _total(data) : null,
          isWhole: false,
        );
      }
    }
  }

  void _add(
    Map<Object?, Object?> order, {
    Object? status,
    OrderPrice? price,
    (List<OrderItem>, int) items = (const [], 0),
    required bool isWhole,
  }) {
    final number = orderNumberOf(_text(_only(order['orderNumber'])));
    if (number == null) return;
    found.add(
      OrderFacts(
        number,
        status: _statusOf(status),
        price: price,
        items: items.$1,
        moreItems: items.$2,
        isWhole: isWhole,
        voice: voice,
      ),
    );
  }

  static Set<String> _typesOf(Map<Object?, Object?> data) => {
    for (final type in _all(data['@type']).take(10))
      if (type is String && type.length < 200) _lastPart(type),
  };

  static String _lastPart(String name) =>
      name.trim().split(RegExp('[/#:]')).last;

  static List<Object?> _all(Object? value) => switch (value) {
    null => const [],
    final List<Object?> many => many,
    _ => [value],
  };

  static Object? _first(Object? value) =>
      value is List ? value.firstOrNull : value;

  /// Null where it is said twice and not the same: somebody else may have added
  /// the second one.
  static Object? _only(Object? value) => switch (value) {
    final List<Object?> many when many.any((one) => one != many.first) => null,
    _ => _first(value),
  };

  static String? _text(Object? value) => switch (_first(value)) {
    final String text when text.length <= 10000 => text,
    final int number => '$number',
    final double number
        when number == number.truncateToDouble() && number.abs() < 1e15 =>
      '${number.toInt()}',
    _ => null,
  };

  static OrderStatus? _statusOf(Object? said) {
    final text = _text(_only(said));
    if (text == null || text.length > 200) return null;
    final name = _lastPart(text);
    return OrderStatus.values
        .where((one) => one.schemaName == name)
        .firstOrNull;
  }

  static OrderPrice? _total(Map<Object?, Object?> data) {
    OrderPrice? within(Object? value) => switch (_only(value)) {
      final Map<Object?, Object?> one => OrderPrice.parse(
        _first(one['price'] ?? one['value']),
        _first(
          one['priceCurrency'] ?? one['currency'] ?? data['priceCurrency'],
        ),
      ),
      final plain => OrderPrice.parse(plain, _only(data['priceCurrency'])),
    };
    return within(data['price']) ??
        within(data['priceSpecification']) ??
        within(data['totalPaymentDue']) ??
        within(data['totalPrice']);
  }

  (List<OrderItem>, int) _itemsOf(List<Object?> all) {
    final items = <OrderItem>[];
    var more = 0;
    for (final one in all) {
      if (one is! Map) continue;
      // The thing itself, or an offer or a line of the order around it.
      final inner = _first(one['itemOffered'] ?? one['orderedItem']);
      final thing = inner is Map ? inner : one;
      final name = cleanName(
        _text(thing['name']) ?? _text(one['name']) ?? '',
        longest: OrderLimits.name,
      );
      if (name.isEmpty) continue;
      if (items.length == OrderLimits.items) {
        more++;
        continue;
      }
      items.add(
        OrderItem(
          name,
          count: _countOf(
            one['orderQuantity'] ?? one['eligibleQuantity'] ?? one['quantity'],
          ),
          // Only the first one is ever shown.
          picture: items.any((item) => item.picture != null)
              ? null
              : _pictureOf(thing['image'] ?? one['image']),
        ),
      );
    }
    return (items, more);
  }

  static int _countOf(Object? said) {
    final value = _first(said);
    final text = _text(value is Map ? value['value'] : value);
    final count = int.tryParse(text?.trim() ?? '') ?? 1;
    return count < 1 || count > OrderLimits.itemCount ? 1 : count;
  }

  static Uri? _pictureOf(Object? said) {
    final value = _first(said);
    final text = _text(
      value is Map ? value['contentUrl'] ?? value['url'] : value,
    )?.trim();
    if (text == null || text.length > OrderLimits.address) return null;
    final address = Uri.tryParse(text);
    if (address == null ||
        address.host.isEmpty ||
        address.userInfo.isNotEmpty) {
      return null;
    }
    if (address.isScheme('https')) return address;
    // Nothing is ever asked for without encryption.
    return address.isScheme('http') && !address.hasPort
        ? address.replace(scheme: 'https')
        : null;
  }

  /// An item of microdata in the form that JSON-LD has.
  Map<String, Object?> itemOf(Element element, int depth) {
    _count(depth);
    final data = <String, Object?>{
      '@type': (element.attributes['itemtype'] ?? '')
          .split(RegExp(r'\s+'))
          .take(10)
          .toList(),
    };
    void go(Element parent, int level) {
      for (final child in parent.children) {
        final name = child.attributes['itemprop'];
        final isItem = child.attributes.containsKey('itemscope');
        if (_isQuote(child)) continue;
        if (name != null && name.length < 200) {
          final value = isItem ? itemOf(child, depth + 1) : _valueOf(child);
          for (final one in name.split(RegExp(r'\s+')).take(5)) {
            if (one.isEmpty || one.startsWith('@')) continue;
            (data.putIfAbsent(one, () => <Object?>[])! as List<Object?>).add(
              value,
            );
          }
        }
        if (!isItem) go(child, level + 1);
      }
    }

    go(element, 0);
    return data;
  }

  /// As HTML says it for each element.
  String _valueOf(Element element) {
    _count(0);
    final attributes = element.attributes;
    final value = switch (element.localName) {
      'meta' => attributes['content'],
      'a' || 'area' || 'link' => attributes['href'],
      'img' || 'source' => attributes['src'],
      'time' => attributes['datetime'] ?? _wordsOf(element),
      'data' || 'meter' => attributes['value'],
      // Mails have no script that could tell, and some say it like this.
      _ => attributes['content'] ?? _wordsOf(element),
    };
    return _short(value ?? '').replaceAll(_gaps, ' ').trim();
  }

  static const _longest = 2 * OrderLimits.address;

  static String _short(String text) =>
      text.length > _longest ? text.substring(0, _longest) : text;

  /// Never more than is needed: of many within each other each would read the
  /// whole text again.
  static String _wordsOf(Element element) {
    final words = StringBuffer();
    void go(Node parent) {
      for (final node in parent.nodes) {
        if (words.length > _longest) return;
        if (node is Text) words.write(_short(node.data));
        if (node is Element) go(node);
      }
    }

    go(element);
    return '$words';
  }

  static final _gaps = RegExp(r'\s+');
}
