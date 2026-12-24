import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/utils/format.dart';

void main() {
  test('a release name drops its trailing .0', () {
    expect(shortVersion('3.0.0'), '3.0');
    expect(shortVersion('3.1.0'), '3.1');
    expect(shortVersion('3.10.0'), '3.10');
  });

  test('anything else is shown as it is', () {
    expect(shortVersion('2.0.3'), '2.0.3');
    expect(shortVersion('3.1'), '3.1');
  });
}
