import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/services.dart';
import 'package:alarm/alarm.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'medication_service.dart';

class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();

  static const MethodChannel _alarmBridge = MethodChannel(
    'com.example.mobile/alarm_bridge',
  );

  final MedicationService _medicationService = MedicationService();

  static const String channelIdWithSound = 'medication_reminders_with_sound';

  static const String channelIdSilent = 'medication_reminders_silent';

  static const String channelNameWithSound = 'Pengingat Obat (Suara & Getar)';

  static const String channelNameSilent = 'Pengingat Obat (Tanpa Suara)';

  static const String channelDescription =
      'Notifikasi pengingat jadwal minum obat';

  static const String _payloadPrefix = 'medication_reminder|';
  static const int _testNotificationId = 999999;
  static const int _maxScheduledNotifications = 450;

  bool _isInitialized = false;
  bool _isTimezoneInitialized = false;

  Future<void> initialize() async {
    if (_isInitialized) return;

    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    const InitializationSettings settings = InitializationSettings(
      android: androidSettings,
    );

    final initialized = await _notifications.initialize(settings: settings);

    if (initialized == false) {
      throw Exception('Gagal menginisialisasi layanan notifikasi.');
    }

    const AndroidNotificationChannel soundChannel = AndroidNotificationChannel(
      channelIdWithSound,
      channelNameWithSound,
      description: channelDescription,
      importance: Importance.max,
      playSound: true,
      enableVibration: true,
    );

    const AndroidNotificationChannel silentChannel = AndroidNotificationChannel(
      channelIdSilent,
      channelNameSilent,
      description: channelDescription,
      importance: Importance.max,
      playSound: false,
      enableVibration: false,
    );

    final androidImplementation = _notifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();

    await androidImplementation?.createNotificationChannel(soundChannel);
    await androidImplementation?.createNotificationChannel(silentChannel);

    await _initializeTimezone();

    _isInitialized = true;

    debugPrint('NotificationService berhasil diinisialisasi.');
  }

  // =====================================================
  // INISIALISASI NOTIFIKASI
  // =====================================================
  NotificationDetails _buildNotificationDetails({
    required bool soundVibrationEnabled,
  }) {
    final selectedChannelId = soundVibrationEnabled
        ? channelIdWithSound
        : channelIdSilent;

    final selectedChannelName = soundVibrationEnabled
        ? channelNameWithSound
        : channelNameSilent;

    return NotificationDetails(
      android: AndroidNotificationDetails(
        selectedChannelId,
        selectedChannelName,
        channelDescription: channelDescription,
        importance: Importance.max,
        priority: Priority.high,
        playSound: soundVibrationEnabled,
        enableVibration: soundVibrationEnabled,
        icon: '@mipmap/ic_launcher',
      ),
    );
  }
  // =====================================================
  // INISIALISASI TIMEZONE
  // =====================================================

  Future<void> _initializeTimezone() async {
    if (_isTimezoneInitialized) return;

    tz_data.initializeTimeZones();

    final timezoneInfo = await FlutterTimezone.getLocalTimezone();

    final location = tz.getLocation(timezoneInfo.identifier);

    tz.setLocalLocation(location);

    _isTimezoneInitialized = true;

    debugPrint('Timezone perangkat: ${timezoneInfo.identifier}');
  }

  // =====================================================
  // IZIN NOTIFIKASI
  // =====================================================

  Future<bool?> requestNotificationPermission() async {
    await initialize();

    final androidImplementation = _notifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();

    return androidImplementation?.requestNotificationsPermission();
  }

  Future<bool?> requestExactAlarmPermission() async {
    await initialize();

    final androidImplementation = _notifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();

    return androidImplementation?.requestExactAlarmsPermission();
  }

  // =====================================================
  // SINKRONISASI NOTIFIKASI OBAT
  // =====================================================

  Future<void> syncMedicationReminders() async {
    await initialize();

    final user = Supabase.instance.client.auth.currentUser;

    if (user == null) {
      debugPrint('Pengguna belum login. Sinkronisasi dibatalkan.');
      return;
    }

    final settings = await Supabase.instance.client
        .from('notification_settings')
        .select('medication_reminder, sound_vibration')
        .eq('user_id', user.id)
        .maybeSingle();

    final medicationReminderEnabled =
        settings?['medication_reminder'] as bool? ?? true;

    final soundVibrationEnabled = settings?['sound_vibration'] as bool? ?? true;

    if (!medicationReminderEnabled) {
      debugPrint('Pengingat obat dinonaktifkan oleh pengguna.');
      await disableMedicationReminders();
      return;
    }

    // Lanjutkan kode lama mulai dari pemeriksaan izin notifikasi.

    // Pastikan aplikasi memiliki izin menampilkan notifikasi.
    final notificationPermission = await requestNotificationPermission();

    if (notificationPermission == false) {
      debugPrint('Izin notifikasi ditolak. Sinkronisasi tidak dilanjutkan.');
      return;
    }

    // Jika izin exact alarm tidak tersedia, gunakan alarm inexact.
    final exactAlarmPermission = await requestExactAlarmPermission();

    final AndroidScheduleMode scheduleMode = exactAlarmPermission == true
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;

    // Ambil seluruh jadwal obat yang masih aktif.
    final schedules = await _medicationService.getSchedulesForNotifications();

    // Ambil status dan waktu efektif jadwal untuk hari ini.
    final todaySchedules = await _medicationService.getTodaySchedules();

    final todayScheduleMap = <String, Map<String, dynamic>>{};

    for (final schedule in todaySchedules) {
      final id = schedule['id']?.toString();

      if (id != null && id.isNotEmpty) {
        todayScheduleMap[id] = schedule;
      }
    }

    final now = DateTime.now();

    final today = DateTime(now.year, now.month, now.day);

    final List<_MedicationNotification> notificationPlans = [];

    for (final schedule in schedules) {
      final scheduleId = schedule['id']?.toString();

      if (scheduleId == null || scheduleId.isEmpty) {
        continue;
      }

      final medicationName = schedule['medication_name']?.toString() ?? 'Obat';

      final dose = schedule['medication_dose']?.toString() ?? '';

      final mealInstruction = schedule['meal_instruction']?.toString() ?? '';

      final rawCreatedAt = schedule['medication_created_at']?.toString();

      final days = (schedule['medication_days'] as num?)?.toInt() ?? 0;

      if (rawCreatedAt == null || days <= 0) {
        continue;
      }

      final createdAt = DateTime.parse(rawCreatedAt);

      final startDate = DateTime(
        createdAt.year,
        createdAt.month,
        createdAt.day,
      );

      final endDate = startDate.add(Duration(days: days));

      // Jadwal hari ini dapat memiliki perubahan waktu (override).
      final todaySchedule = todayScheduleMap[scheduleId];

      // Jangan kirim notifikasi hari ini jika sudah diminum
      // atau dilewati.
      final alreadyCompletedToday =
          todaySchedule?['is_taken'] == true ||
          todaySchedule?['is_skipped'] == true;

      // Jadwalkan setiap tanggal selama masa aktif obat.
      DateTime notificationDate = today.isBefore(startDate) ? startDate : today;

      while (notificationDate.isBefore(endDate)) {
        if (notificationDate == today && alreadyCompletedToday) {
          notificationDate = notificationDate.add(const Duration(days: 1));
          continue;
        }

        // Untuk hari ini gunakan waktu efektif dari override.
        // Untuk hari berikutnya gunakan waktu jadwal asli.
        final rawTime = notificationDate == today
            ? (todaySchedule?['schedule_time']?.toString() ??
                  schedule['schedule_time']?.toString() ??
                  '')
            : (schedule['schedule_time']?.toString() ?? '');

        final timeParts = rawTime.split(':');

        if (timeParts.length < 2) {
          notificationDate = notificationDate.add(const Duration(days: 1));
          continue;
        }

        final hour = int.tryParse(timeParts[0]);
        final minute = int.tryParse(timeParts[1]);

        if (hour == null ||
            minute == null ||
            hour < 0 ||
            hour > 23 ||
            minute < 0 ||
            minute > 59) {
          notificationDate = notificationDate.add(const Duration(days: 1));
          continue;
        }

        final scheduledDate = tz.TZDateTime(
          tz.local,
          notificationDate.year,
          notificationDate.month,
          notificationDate.day,
          hour,
          minute,
        );

        // Jangan jadwalkan waktu yang sudah lewat.
        if (scheduledDate.isAfter(tz.TZDateTime.now(tz.local))) {
          final dateKey =
              '${notificationDate.year}-'
              '${notificationDate.month.toString().padLeft(2, '0')}-'
              '${notificationDate.day.toString().padLeft(2, '0')}';

          final payload = '$_payloadPrefix$scheduleId|$dateKey';

          final notificationId = _generateNotificationId(payload);

          final bodyParts = <String>[
            if (dose.isNotEmpty) dose,
            if (mealInstruction.isNotEmpty) mealInstruction,
          ];

          notificationPlans.add(
            _MedicationNotification(
              id: notificationId,
              scheduleId: scheduleId,
              title: 'Waktunya Minum Obat!',
              body: bodyParts.isEmpty
                  ? 'Jangan lupa minum $medicationName sesuai jadwal.'
                  : '$medicationName • ${bodyParts.join(' • ')}',
              scheduledDate: scheduledDate,
              payload: payload,
            ),
          );
        }

        notificationDate = notificationDate.add(const Duration(days: 1));
      }
    }

    // Batas aman agar jumlah alarm Android tidak berlebihan.
    if (notificationPlans.length > _maxScheduledNotifications) {
      throw Exception(
        'Jumlah jadwal notifikasi melebihi batas aman '
        '($_maxScheduledNotifications).',
      );
    }

    // Batalkan notifikasi obat lama saja.
    // Notifikasi lain milik aplikasi tidak ikut dibatalkan.
    final pendingNotifications = await _notifications
        .pendingNotificationRequests();

    for (final notification in pendingNotifications) {
      if (notification.payload?.startsWith(_payloadPrefix) == true) {
        await _notifications.cancel(id: notification.id);
      }
    }

    // Ambil ID alarm SAJAGA yang tersimpan di Android.
    final existingMedicationAlarmIds =
        await _alarmBridge.invokeListMethod<int>('getMedicationAlarmIds') ??
        <int>[];

    // Hentikan hanya alarm milik SAJAGA.
    for (final alarmId in existingMedicationAlarmIds) {
      await Alarm.stop(alarmId);
    }

    // Bersihkan pemetaan alarm lama.
    await _alarmBridge.invokeMethod<bool>('clearMedicationAlarmMappings');

    // Buat ulang seluruh jadwal notifikasi obat.
    for (final plan in notificationPlans) {
      await _notifications.zonedSchedule(
        id: plan.id,
        title: plan.title,
        body: plan.body,
        scheduledDate: plan.scheduledDate,
        notificationDetails: _buildNotificationDetails(
          soundVibrationEnabled: soundVibrationEnabled,
        ),
        androidScheduleMode: scheduleMode,
        payload: plan.payload,
      );

      // Jadwalkan alarm suara selama 60 detik.
      // Simpan hubungan ID alarm dengan ID jadwal obat.
      await _alarmBridge.invokeMethod<bool>('saveAlarmMapping', {
        'alarmId': plan.id,
        'scheduleId': plan.scheduleId,
        'dateKey': plan.payload.split('|').last,
      });

      // Jadwalkan alarm suara.
      await Alarm.set(
        alarmSettings: AlarmSettings(
          id: plan.id,
          dateTime: plan.scheduledDate.toLocal(),

          assetAudioPath: soundVibrationEnabled
              ? 'assets/sounds/sajaga_alarm.wav'
              : null,

          loopAudio: true,
          vibrate: soundVibrationEnabled,
          androidFullScreenIntent: true,

          volumeSettings: VolumeSettings.fixed(
            volume: soundVibrationEnabled ? 1.0 : 0.0,
          ),

          notificationSettings: NotificationSettings(
            title: plan.title,
            body: plan.body,
            stopButton: 'STOP',
          ),
        ),
      );
    }

    debugPrint(
      'Sinkronisasi notifikasi obat selesai: '
      '${notificationPlans.length} jadwal dibuat.',
    );
  }

  // =====================================================
  // MENONAKTIFKAN SELURUH PENGINGAT OBAT
  // =====================================================

  Future<void> disableMedicationReminders() async {
    await initialize();

    // Ambil seluruh notifikasi obat yang masih terjadwal.
    final pendingNotifications = await _notifications
        .pendingNotificationRequests();

    // Batalkan hanya notifikasi milik pengingat obat.
    for (final notification in pendingNotifications) {
      if (notification.payload?.startsWith(_payloadPrefix) == true) {
        await _notifications.cancel(id: notification.id);
      }
    }

    // Ambil ID alarm SAJAGA yang tersimpan di Android.
    final existingMedicationAlarmIds =
        await _alarmBridge.invokeListMethod<int>('getMedicationAlarmIds') ??
        <int>[];

    // Hentikan hanya alarm milik SAJAGA.
    for (final alarmId in existingMedicationAlarmIds) {
      await Alarm.stop(alarmId);
    }

    // Bersihkan pemetaan alarm lama.
    await _alarmBridge.invokeMethod<bool>('clearMedicationAlarmMappings');

    debugPrint('Seluruh pengingat obat berhasil dinonaktifkan.');
  }

  // =====================================================
  // MEMBUAT ID NOTIFIKASI UNIK DAN KONSISTEN
  // =====================================================

  int _generateNotificationId(String value) {
    // Hash FNV-1a agar ID tetap konsisten setiap aplikasi dibuka.
    int hash = 0x811C9DC5;

    for (final codeUnit in value.codeUnits) {
      hash ^= codeUnit;
      hash = (hash * 0x01000193) & 0x7FFFFFFF;
    }

    // Hindari ID 0 dan ID khusus tes.
    if (hash == 0 || hash == _testNotificationId) {
      hash = 1;
    }

    return hash;
  }

  // =====================================================
  // MENGHENTIKAN ALARM OBAT
  // =====================================================

  Future<void> stopMedicationAlarm(String scheduleId) async {
    final now = DateTime.now();

    final dateKey =
        '${now.year}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';

    final alarmId = await _alarmBridge.invokeMethod<int>(
      'getMedicationAlarmId',
      {'scheduleId': scheduleId, 'dateKey': dateKey},
    );

    if (alarmId != null) {
      await Alarm.stop(alarmId);

      await _alarmBridge.invokeMethod<bool>('removeMedicationAlarmMapping', {
        'alarmId': alarmId,
      });
    }

    debugPrint('Alarm obat berhasil dihentikan: $scheduleId');
  }

  // =====================================================
  // TES NOTIFIKASI TERJADWAL
  // =====================================================

  Future<void> testScheduledNotification() async {
    await initialize();

    final notificationPermission = await requestNotificationPermission();

    if (notificationPermission == false) {
      throw Exception('Izin notifikasi belum diberikan.');
    }

    final exactAlarmPermission = await requestExactAlarmPermission();

    final AndroidScheduleMode scheduleMode = exactAlarmPermission == true
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;

    final scheduledDate = tz.TZDateTime.now(tz.local)
        .add(const Duration(seconds: 10));

    // Ambil pengaturan suara dan getar dari Supabase.
    final user = Supabase.instance.client.auth.currentUser;

    final settings = user == null
        ? null
        : await Supabase.instance.client
              .from('notification_settings')
              .select('sound_vibration')
              .eq('user_id', user.id)
              .maybeSingle();

    final soundVibrationEnabled = settings?['sound_vibration'] as bool? ?? true;

    await _notifications.zonedSchedule(
      id: _testNotificationId,
      title: 'Tes Alarm SAJAGA',
      body: 'Notifikasi terjadwal berhasil dijalankan!',
      scheduledDate: scheduledDate,
      notificationDetails: _buildNotificationDetails(
        soundVibrationEnabled: soundVibrationEnabled,
      ),
      androidScheduleMode: scheduleMode,
      payload: 'sajaga_test_notification',
    );

    debugPrint('Tes alarm dijadwalkan pada: $scheduledDate');
  }
}

// =======================================================
// MODEL INTERNAL NOTIFIKASI
// =======================================================

class _MedicationNotification {
  const _MedicationNotification({
    required this.id,
    required this.scheduleId,
    required this.title,
    required this.body,
    required this.scheduledDate,
    required this.payload,
  });

  final int id;
  final String scheduleId;
  final String title;
  final String body;
  final tz.TZDateTime scheduledDate;
  final String payload;
}
