import 'package:facegallery/screens/photos_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 9, 15);

  test('recent days read naturally', () {
    expect(dayLabel(DateTime(2026, 12, 9), now), 'Today');
    expect(dayLabel(DateTime(2026, 12, 8), now), 'Yesterday');
    expect(dayLabel(DateTime(2026, 12, 7), now), 'Monday 7 December');
  });

  test('other years include the year', () {
    expect(dayLabel(DateTime(2025, 6, 1), now), 'Sunday 1 June 2025');
  });
}
