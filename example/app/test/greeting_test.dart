import 'package:flutter_test/flutter_test.dart';
import 'package:greeter/gen/greeting/v1/greeting.pb.dart';
import 'package:greeter/greeting.dart';
import 'package:greeter/main.dart';

void main() {
  test('greets by name', () {
    expect(hello(Greeting(name: 'Ann')), endsWith(', Ann!'));
  });

  testWidgets('greets everybody', (tester) async {
    await tester.pumpWidget(const Greetings(['Ann', 'Ben']));
    expect(find.textContaining('Ben!'), findsOneWidget);
  });
}
