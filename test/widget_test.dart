import 'package:flutter_test/flutter_test.dart';
import 'package:void_space/main.dart';

void main() {
  testWidgets('Void Space launches cleanly', (WidgetTester tester) async {
    await tester.pumpWidget(const VoidSpaceApp(showSplash: false));
    await tester.pump();
    expect(find.text('VOID SPACE'), findsOneWidget);
  });
}
