import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:greeter/gen/greeting/v1/greeting.pb.dart';
import 'package:greeter/greeting.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final names = await rootBundle.loadString('assets/names.txt');
  runApp(Greetings(names.trim().split('\n')));
}

class Greetings extends StatelessWidget {
  const Greetings(this.names, {super.key});

  final List<String> names;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [for (final name in names) Text(hello(Greeting(name: name)))],
    ),
  );
}
