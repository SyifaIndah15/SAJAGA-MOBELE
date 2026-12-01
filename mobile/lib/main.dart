import 'dart:async';

import 'package:alarm/alarm.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config/supabase_config.dart';
import 'routes/app_routes.dart';
import 'services/medication_service.dart';
import 'services/notification_service.dart';
import 'services/medication_refresh_notifier.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Alarm.init();

  await Supabase.initialize(
    url: SupabaseConfig.supabaseUrl,
    publishableKey: SupabaseConfig.supabasePublishableKey,
  );

  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  StreamSubscription<AuthState>? _authSubscription;

  static const MethodChannel _alarmBridge = MethodChannel(
    'com.example.mobile/alarm_bridge',
  );

  bool _isProcessingAlarmAction = false;
  bool _isSyncingReminders = false;

  Future<void> _syncMedicationReminders() async {
    if (_isSyncingReminders) return;

    _isSyncingReminders = true;

    try {
      await NotificationService.instance.syncMedicationReminders();
      debugPrint('Sinkronisasi notifikasi obat berhasil.');
    } catch (error, stackTrace) {
      debugPrint('Gagal sinkronisasi notifikasi: $error');
      debugPrintStack(stackTrace: stackTrace);
    } finally {
      _isSyncingReminders = false;
    }
  }

  Future<bool> _processPendingAlarmAction() async {
    if (_isProcessingAlarmAction) return false;

    if (Supabase.instance.client.auth.currentSession == null) {
      return false;
    }

    _isProcessingAlarmAction = true;
    MedicationRefreshNotifier.alarmActionProcessing.value = true;

    try {
      final pendingAction = await _alarmBridge.invokeMapMethod<String, dynamic>(
        'getPendingAlarmAction',
      );

      if (pendingAction == null) return false;

      final action = pendingAction['action'] as String?;
      final scheduleId = pendingAction['scheduleId'] as String?;
      final alarmId = pendingAction['alarmId'] as int?;

      if (action == null || scheduleId == null || scheduleId.isEmpty) {
        debugPrint('Data tindakan alarm tidak lengkap.');
        return false;
      }

      final medicationService = MedicationService();

      if (action == 'taken') {
        await medicationService.markMedicationAsTaken(scheduleId: scheduleId);
      } else if (action == 'skipped') {
        await medicationService.markMedicationAsSkipped(scheduleId: scheduleId);
      } else {
        debugPrint('Jenis tindakan alarm tidak dikenal: $action');
        return false;
      }

      if (alarmId != null && alarmId != -1) {
        await Alarm.stop(alarmId);

        await _alarmBridge.invokeMethod<bool>('removeMedicationAlarmMapping', {
          'alarmId': alarmId,
        });
      }

      await _alarmBridge.invokeMethod<bool>('clearPendingAlarmAction');

      MedicationRefreshNotifier.notifyChanged();

      debugPrint('Tindakan alarm berhasil diproses: $action');

      return true;
    } catch (error, stackTrace) {
      debugPrint('Gagal memproses tindakan alarm: $error');
      debugPrintStack(stackTrace: stackTrace);

      return false;
    } finally {
      _isProcessingAlarmAction = false;
      MedicationRefreshNotifier.alarmActionProcessing.value = false;
    }
  }

  Future<void> _handleAuthenticatedSession() async {
    if (Supabase.instance.client.auth.currentSession == null) return;

    await _processPendingAlarmAction();
    await _syncMedicationReminders();
  }

  Future<void> _checkPendingActionOnResume() async {
    if (Supabase.instance.client.auth.currentSession == null) return;

    final actionProcessed = await _processPendingAlarmAction();

    if (actionProcessed) {
      await _syncMedicationReminders();
    }
  }

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    _authSubscription = Supabase.instance.client.auth.onAuthStateChange.listen((
      data,
    ) async {
      if (data.event == AuthChangeEvent.passwordRecovery) {
        navigatorKey.currentState?.pushNamedAndRemoveUntil(
          AppRoutes.resetPassword,
          (route) => false,
        );
        return;
      }

      if (kIsWeb || data.session == null) return;

      if (data.event == AuthChangeEvent.initialSession) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;

          await _handleAuthenticatedSession();

          if (mounted && Supabase.instance.client.auth.currentSession != null) {
            navigatorKey.currentState?.pushNamedAndRemoveUntil(
              AppRoutes.home,
              (route) => false,
            );
          }
        });
      } else if (data.event == AuthChangeEvent.signedIn) {
        await _handleAuthenticatedSession();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !kIsWeb) {
      _checkPendingActionOnResume();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _authSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      title: 'SAJAGA',
      debugShowCheckedModeBanner: false,
      initialRoute: AppRoutes.login,
      routes: AppRoutes.routes,
    );
  }
}
