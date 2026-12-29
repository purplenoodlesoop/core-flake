import 'package:greeter/gen/greeting/v1/greeting.pb.dart';

const _word = String.fromEnvironment('GREETING');

/// What is said to somebody.
String hello(Greeting greeting) => '$_word, ${greeting.name}!';
