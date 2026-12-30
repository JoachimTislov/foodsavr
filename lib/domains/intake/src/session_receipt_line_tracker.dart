import 'package:domain/intake.dart' as domain;
import 'package:injectable/injectable.dart';

import '../api.dart';

/// The session-only [IntakeReceiptLineTracker] registered in Flutter DI.
@LazySingleton(as: IntakeReceiptLineTracker)
class SessionReceiptLineTracker extends domain.SessionReceiptLineTracker {}
