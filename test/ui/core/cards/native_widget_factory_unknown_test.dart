import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memex/ui/core/cards/native_widget_factory.dart';

/// Local prototype: unknown or malformed payloads render nothing.
Widget? safeNativeWidget(String template, Map<String, dynamic> data) {
  try {
    return NativeWidgetFactory.build(template, data);
  } catch (_) {
    return null;
  }
}

void main() {
  test('unknown templates return null instead of throwing', () {
    expect(
      NativeWidgetFactory.build('not_a_real_card_v9', {'title': 'x'}),
      isNull,
    );
    expect(
      NativeWidgetFactory.buildDetail('not_a_real_card_v9', {'title': 'x'}),
      isNull,
    );
  });

  test('malformed known templates currently throw a type error', () {
    expect(
      () => NativeWidgetFactory.build('summary_card_v1', {'title': 12}),
      throwsA(isA<TypeError>()),
    );
  });

  test('safe wrapper hides a malformed payload', () {
    expect(safeNativeWidget('summary_card_v1', {'title': 12}), isNull);
    expect(safeNativeWidget('not_a_real_card_v9', {'title': 'x'}), isNull);
  });
}
