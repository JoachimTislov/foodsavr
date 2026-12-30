import 'dart:io';

import 'package:foodsavr_cli/foodsavr_cli.dart';

Future<void> main(List<String> args) async {
  final runner = FoodSavrCliRunner();
  exitCode = await runner.run(args);
}
