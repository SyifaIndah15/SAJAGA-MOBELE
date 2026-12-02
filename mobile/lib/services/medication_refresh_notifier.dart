import 'package:flutter/foundation.dart';

class MedicationRefreshNotifier {
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  // Menandakan bahwa aksi alarm sedang diproses.
  static final ValueNotifier<bool> alarmActionProcessing = ValueNotifier<bool>(
    false,
  );

  static bool get isProcessingAlarmAction => alarmActionProcessing.value;

  static void notifyChanged() {
    revision.value++;
  }
}
