import '../meal/meal_schedule_screen.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/services.dart';

import '../food/food_recommendation_screen.dart';
import '../../config/app_constant.dart';
import '../../routes/app_routes.dart';
import '../medication/add_medication_screen.dart';
import '../medication/edit_medication_screen.dart';
import '../../services/medication_service.dart';
import '../../services/notification_service.dart';
import '../../services/meal_service.dart';
import '../../services/medication_refresh_notifier.dart';
import '../widgets/medication_card.dart';

const Color _pageBackground = Color(0xFFF4FAFD);
const Color _borderColor = Color(0xFFE5EEF5);
const Color _mutedText = Color(0xFF718096);
const Color _orange = Color(0xFFF59E0B);
const Color _orangeBackground = Color(0xFFFFF7ED);
const Color _iconGrey = Color(0xFF94A3B8);

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _userName = 'Pengguna';

  final MedicationService _medicationService = MedicationService();
  final MealService _mealService = MealService();
  List<Map<String, dynamic>> _medicationSchedules = [];
  List<Map<String, dynamic>> _mealSchedules = [];
  bool _isLoadingMeals = true;
  String? _mealError;
  bool _isLoadingMedications = true;
  String? _medicationError;
  Timer? _statusRefreshTimer;
  Timer? _missedSyncTimer;
  final Set<String> _recordedMealIds = {};
  final Set<String> _savingMealIds = {};
  final Map<String, DateTime> _mealSnoozedUntil = {};
  final Map<String, int> _mealReminderCounts = {};
  bool _isMealReminderDialogOpen = false;
  bool _mealReminderEnabled = false;
  bool _isLoadingMealReminderSetting = true;
  bool _soundVibrationEnabled = true;
  final Map<String, DateTime> _medicationSnoozedUntil = {};
  bool _isMedicationReminderDialogOpen = false;
  bool _isRefreshingMedicationSchedules = false;

  @override
  void initState() {
    super.initState();

    MedicationRefreshNotifier.revision.addListener(
      _onMedicationSchedulesChanged,
    );

    _loadUserName();
    _loadTodayMedications();
    _loadMealSchedules();
    _loadMealReminderSetting();

    // Perbarui status waktu secara berkala tanpa mengambil ulang data Supabase.
    _statusRefreshTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;

      if (_medicationSchedules.isNotEmpty || _mealSchedules.isNotEmpty) {
        setState(() {});
      }

      _showMedicationReminderIfDue();
      _showMealReminderIfDue();
    });

    // Periksa dan catat jadwal obat yang terlewat setiap 1 menit.
    _missedSyncTimer = Timer.periodic(const Duration(minutes: 1), (_) async {
      if (!mounted) return;

      try {
        await _medicationService.syncMissedMedicationActivities();
      } catch (e) {
        debugPrint('Gagal sinkronisasi jadwal terlewat: $e');
      }
    });
  }

  @override
  void dispose() {
    MedicationRefreshNotifier.revision.removeListener(
      _onMedicationSchedulesChanged,
    );

    _statusRefreshTimer?.cancel();
    _missedSyncTimer?.cancel();

    super.dispose();
  }

  Future<void> _loadMealReminderSetting() async {
    final supabase = Supabase.instance.client;
    final user = supabase.auth.currentUser;

    if (user == null) {
      if (!mounted) return;

      setState(() {
        _mealReminderEnabled = false;
        _isLoadingMealReminderSetting = false;
      });

      return;
    }

    try {
      final result = await supabase
          .from('notification_settings')
          .select('meal_reminder, sound_vibration')
          .eq('user_id', user.id)
          .maybeSingle();

      if (!mounted) return;

      setState(() {
        _mealReminderEnabled = result?['meal_reminder'] as bool? ?? true;

        _soundVibrationEnabled = result?['sound_vibration'] as bool? ?? true;

        _isLoadingMealReminderSetting = false;
      });
    } catch (e) {
      debugPrint('Gagal memuat pengaturan pengingat makan: $e');

      if (!mounted) return;

      setState(() {
        _mealReminderEnabled = false;
        _isLoadingMealReminderSetting = false;
      });
    }
  }

  Future<void> _loadMealSchedules() async {
    if (mounted) {
      setState(() {
        _isLoadingMeals = true;
        _mealError = null;
      });
    }

    try {
      final schedules = await _mealService.getMealSchedules();

      final recordedIds = await _mealService.getTodayRecordedMealScheduleIds();

      if (!mounted) return;

      setState(() {
        _mealSchedules = schedules
            .where((item) => item['is_active'] != false)
            .toList();

        _recordedMealIds
          ..clear()
          ..addAll(recordedIds);

        _isLoadingMeals = false;
      });
    } catch (e) {
      debugPrint('Gagal mengambil jadwal makan: $e');
      if (!mounted) return;

      setState(() {
        _mealError = e.toString();
        _isLoadingMeals = false;
      });
    }
  }

  Map<String, dynamic>? _getDueMealReminder() {
    final now = DateTime.now();

    final dueSchedules = _mealSchedules.where((schedule) {
      final id = schedule['id']?.toString();

      if (id == null || id.isEmpty) return false;

      if (_recordedMealIds.contains(id)) return false;

      // Maksimal dua kali pengingat.
      final reminderCount = _mealReminderCounts[id] ?? 0;

      if (reminderCount >= 2) return false;

      // Periksa waktu penundaan.
      final snoozedUntil = _mealSnoozedUntil[id];

      if (snoozedUntil != null && now.isBefore(snoozedUntil)) {
        return false;
      }

      final rawTime = schedule['schedule_time']?.toString() ?? '';
      final parts = rawTime.split(':');

      if (parts.length < 2) return false;

      final hour = int.tryParse(parts[0]);
      final minute = int.tryParse(parts[1]);

      if (hour == null || minute == null) return false;

      final scheduledTime = DateTime(
        now.year,
        now.month,
        now.day,
        hour,
        minute,
      );

      return !now.isBefore(scheduledTime);
    }).toList();

    if (dueSchedules.isEmpty) return null;

    dueSchedules.sort((a, b) {
      return (a['schedule_time'] ?? '').toString().compareTo(
        (b['schedule_time'] ?? '').toString(),
      );
    });

    return dueSchedules.first;
  }

  void _snoozeMealReminder(Map<String, dynamic> schedule) {
    final id = schedule['id']?.toString();

    if (id == null || id.isEmpty) return;

    final reminderCount = _mealReminderCounts[id] ?? 0;

    if (reminderCount >= 2) return;

    setState(() {
      _mealSnoozedUntil[id] = DateTime.now().add(const Duration(minutes: 10));
    });
  }

  void _showMealReminderIfDue() {
    if (!mounted ||
        _isLoadingMealReminderSetting ||
        !_mealReminderEnabled ||
        _isMealReminderDialogOpen ||
        _isMedicationReminderDialogOpen) {
      return;
    }

    final schedule = _getDueMealReminder();

    if (schedule == null) return;

    final scheduleId = schedule['id']?.toString() ?? '';

    if (scheduleId.isEmpty) return;

    // Tandai kemunculan pertama atau kedua.
    _mealReminderCounts[scheduleId] =
        (_mealReminderCounts[scheduleId] ?? 0) + 1;

    _isMealReminderDialogOpen = true;

    // Memberikan getaran dan suara jika pengaturan diaktifkan.
    if (_soundVibrationEnabled) {
      HapticFeedback.vibrate();
      SystemSound.play(SystemSoundType.alert);
    }

    showGeneralDialog(
      context: context,
      barrierDismissible: false,
      barrierLabel: 'Pengingat makan',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 350),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return _buildMealReminderDialog(schedule);
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curvedAnimation = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutBack,
          reverseCurve: Curves.easeIn,
        );

        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: curvedAnimation, child: child),
        );
      },
    ).whenComplete(() {
      _isMealReminderDialogOpen = false;
    });
  }

  Map<String, dynamic>? _getDueMedicationReminder() {
    if (_isLoadingMedications) return null;

    final now = DateTime.now();

    final dueSchedules = _medicationSchedules.where((schedule) {
      final id = schedule['id']?.toString();

      if (id == null || id.isEmpty) return false;

      if (schedule['is_taken'] == true || schedule['is_skipped'] == true) {
        return false;
      }

      final snoozedUntil = _medicationSnoozedUntil[id];

      if (snoozedUntil != null && now.isBefore(snoozedUntil)) {
        return false;
      }

      final rawTime = schedule['schedule_time']?.toString() ?? '';
      final parts = rawTime.split(':');

      if (parts.length < 2) return false;

      final hour = int.tryParse(parts[0]);
      final minute = int.tryParse(parts[1]);

      if (hour == null || minute == null) return false;

      final scheduledTime = DateTime(
        now.year,
        now.month,
        now.day,
        hour,
        minute,
      );

      return !now.isBefore(scheduledTime);
    }).toList();

    if (dueSchedules.isEmpty) return null;

    dueSchedules.sort((a, b) {
      return (a['schedule_time'] ?? '').toString().compareTo(
        (b['schedule_time'] ?? '').toString(),
      );
    });

    return dueSchedules.first;
  }

  void _snoozeMedicationReminder(Map<String, dynamic> schedule) {
    final id = schedule['id']?.toString();

    if (id == null || id.isEmpty) return;

    setState(() {
      _medicationSnoozedUntil[id] = DateTime.now().add(
        const Duration(minutes: 10),
      );
    });
  }

  void _showMedicationReminderIfDue() {
    if (!mounted ||
        _isMedicationReminderDialogOpen ||
        _isMealReminderDialogOpen ||
        _isRefreshingMedicationSchedules ||
        MedicationRefreshNotifier.isProcessingAlarmAction) {
      return;
    }

    final schedule = _getDueMedicationReminder();

    if (schedule == null) return;

    final scheduleId = schedule['id']?.toString() ?? '';

    if (scheduleId.isEmpty) return;

    _isMedicationReminderDialogOpen = true;

    // Memberikan getaran dan suara jika pengaturan diaktifkan.
    if (_soundVibrationEnabled) {
      HapticFeedback.vibrate();
      SystemSound.play(SystemSoundType.alert);
    }

    showGeneralDialog(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      barrierLabel: 'Pengingat obat',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 350),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return _buildMedicationReminderDialog(schedule);
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curvedAnimation = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutBack,
          reverseCurve: Curves.easeIn,
        );

        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: curvedAnimation, child: child),
        );
      },
    ).whenComplete(() {
      _isMedicationReminderDialogOpen = false;
    });
  }

  Widget _buildMedicationReminderDialog(Map<String, dynamic> schedule) {
    final medicationName = schedule['medication_name']?.toString() ?? 'Obat';

    final dose = schedule['medication_dose']?.toString() ?? '';

    final rawTime = schedule['schedule_time']?.toString() ?? '';
    final parts = rawTime.split(':');

    final timeLabel = parts.length >= 2
        ? '${parts[0].padLeft(2, '0')}:${parts[1].padLeft(2, '0')}'
        : rawTime;

    final scheduleId = schedule['id']?.toString() ?? '';

    final isSaving = _savingMedicationIds.contains(scheduleId);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      child: Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: const Color(0xFFEFF6FF),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: const Color(0xFFBFDBFE)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 25,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: const BoxDecoration(
                color: Color(0xFFDBEAFE),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.medication_rounded,
                color: Color(0xFF2563EB),
                size: 36,
              ),
            ),
            const SizedBox(height: 17),
            const Text(
              'Waktunya Minum Obat!',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFF1E40AF),
                fontSize: 21,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 9),
            const Text(
              'Jadwal minum obat kamu sudah tiba.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFF1E3A8A), fontSize: 13),
            ),
            const SizedBox(height: 18),
            Text(
              medicationName,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFF1D4ED8),
                fontSize: 19,
                fontWeight: FontWeight.w800,
              ),
            ),
            if (dose.isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                dose,
                style: const TextStyle(color: Color(0xFF475569), fontSize: 13),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              timeLabel,
              style: const TextStyle(
                color: Color(0xFF2563EB),
                fontSize: 30,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: isSaving
                        ? null
                        : () {
                            _snoozeMedicationReminder(schedule);
                            Navigator.of(context, rootNavigator: true).pop();
                          },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF1D4ED8),
                      side: const BorderSide(color: Color(0xFF93C5FD)),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                    ),
                    child: const Text(
                      'Ingatkan 10 Menit Lagi',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: isSaving
                        ? null
                        : () async {
                            final success = await _markMedicationTaken(
                              schedule,
                            );

                            if (!mounted) return;

                            if (success) {
                              _medicationSnoozedUntil.remove(scheduleId);
                              Navigator.of(context, rootNavigator: true).pop();
                            }
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                    ),
                    child: isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text(
                            'Minum Sekarang',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openMealSchedule() async {
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (context) => const MealScheduleScreen()),
    );

    if (result == true && mounted) {
      await _loadMealSchedules();
    }
  }

  Future<void> _markMealTaken(Map<String, dynamic> schedule) async {
    final scheduleId = schedule['id']?.toString();

    if (scheduleId == null || scheduleId.isEmpty) {
      _showPrototypeMessage('ID jadwal makan tidak ditemukan.');
      return;
    }

    if (_recordedMealIds.contains(scheduleId) ||
        _savingMealIds.contains(scheduleId)) {
      return;
    }

    setState(() {
      _savingMealIds.add(scheduleId);
    });

    try {
      final success = await _mealService.recordMealActivity(
        mealScheduleId: scheduleId,
      );

      if (!mounted) return;

      if (success) {
        setState(() {
          _recordedMealIds.add(scheduleId);
        });

        _showPrototypeMessage('Aktivitas makan berhasil dicatat.');
      } else {
        await _loadMealSchedules();

        _showPrototypeMessage('Jadwal makan sudah tercatat hari ini.');
      }
    } catch (e) {
      debugPrint('Gagal mencatat aktivitas makan: $e');

      if (mounted) {
        _showPrototypeMessage('Gagal mencatat aktivitas makan: $e');
      }
    } finally {
      if (mounted) {
        setState(() {
          _savingMealIds.remove(scheduleId);
        });
      }
    }
  }

  void _onMedicationSchedulesChanged() {
    if (!mounted || _isRefreshingMedicationSchedules) return;

    debugPrint('Perubahan status obat terdeteksi.');

    // Tahan popup selama jadwal sedang dimuat ulang.
    _isRefreshingMedicationSchedules = true;

    // Tutup popup lama jika masih terbuka.
    if (_isMedicationReminderDialogOpen) {
      Navigator.of(context, rootNavigator: true).pop();
    }

    unawaited(_refreshMedicationSchedules());
  }

  Future<void> _refreshMedicationSchedules() async {
    try {
      await _loadTodayMedications();
    } finally {
      if (mounted) {
        _isRefreshingMedicationSchedules = false;
      }
    }
  }

  Future<void> _loadTodayMedications() async {
    if (mounted) {
      setState(() {
        _isLoadingMedications = true;
        _medicationError = null;
      });
    }

    try {
      await _medicationService.syncMissedMedicationActivities();

      final schedules = await _medicationService.getTodaySchedules();

      debugPrint('===== STATUS JADWAL OBAT HARI INI =====');

      for (final schedule in schedules) {
        debugPrint(
          'Obat: ${schedule['medication_name']} | '
          'ID: ${schedule['id']} | '
          'Status: ${schedule['activity_status']} | '
          'is_taken: ${schedule['is_taken']} | '
          'is_skipped: ${schedule['is_skipped']}',
        );
      }

      debugPrint('======================================');

      if (!mounted) return;

      setState(() {
        _medicationSchedules = schedules;

        _isLoadingMedications = false;
      });
    } catch (e) {
      debugPrint('Gagal mengambil jadwal obat: $e');

      if (!mounted) return;

      setState(() {
        _medicationError = e.toString();
        _isLoadingMedications = false;
      });
    }
  }

  final Set<String> _savingMedicationIds = {};

  Future<bool> _markMedicationTaken(Map<String, dynamic> schedule) async {
    final scheduleId = schedule['id']?.toString();

    if (scheduleId == null || scheduleId.isEmpty) {
      _showPrototypeMessage('ID jadwal obat tidak ditemukan.');
      return false;
    }

    if (_savingMedicationIds.contains(scheduleId)) return false;

    setState(() {
      _savingMedicationIds.add(scheduleId);
    });

    try {
      await _medicationService.markMedicationAsTaken(scheduleId: scheduleId);

      // Hentikan alarm yang sedang berbunyi.
      await NotificationService.instance.stopMedicationAlarm(scheduleId);

      await NotificationService.instance.syncMedicationReminders();

      if (!mounted) return false;

      await _loadTodayMedications();

      if (!mounted) return false;

      final isTaken = _medicationSchedules.any(
        (item) =>
            item['id']?.toString() == scheduleId && item['is_taken'] == true,
      );

      if (isTaken) {
        _showPrototypeMessage('Obat berhasil dicatat sebagai diminum.');
      }

      return isTaken;
    } catch (e) {
      debugPrint('Gagal mencatat konsumsi obat: $e');

      if (mounted) {
        _showPrototypeMessage('Gagal mencatat konsumsi obat: $e');
      }

      return false;
    } finally {
      if (mounted) {
        setState(() {
          _savingMedicationIds.remove(scheduleId);
        });
      }
    }
  }

  Future<void> _markMedicationSkipped(Map<String, dynamic> schedule) async {
    final scheduleId = schedule['id']?.toString();

    if (scheduleId == null || scheduleId.isEmpty) {
      _showPrototypeMessage('ID jadwal obat tidak ditemukan.');
      return;
    }

    if (_savingMedicationIds.contains(scheduleId)) return;

    // Konfirmasi sebelum melewati jadwal.
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Lewati Jadwal Obat?'),
        content: const Text(
          'Jadwal ini akan ditandai sebagai dilewati dan '
          'tidak lagi muncul sebagai pengingat hari ini. '
          'Jadwal ini tidak akan dicatat sebagai obat yang diminum.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Lewati Jadwal'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _savingMedicationIds.add(scheduleId);
    });

    try {
      await _medicationService.markMedicationAsSkipped(scheduleId: scheduleId);

      // Hentikan alarm yang sedang berbunyi.
      await NotificationService.instance.stopMedicationAlarm(scheduleId);

      await NotificationService.instance.syncMedicationReminders();

      if (!mounted) return;

      _showPrototypeMessage('Jadwal obat berhasil dilewati.');

      await _loadTodayMedications();
    } catch (e) {
      debugPrint('Gagal melewati jadwal obat: $e');

      if (mounted) {
        _showPrototypeMessage('Gagal melewati jadwal obat: $e');
      }
    } finally {
      if (mounted) {
        setState(() {
          _savingMedicationIds.remove(scheduleId);
        });
      }
    }
  }

  Future<void> _loadUserName() async {
    final supabase = Supabase.instance.client;
    final user = supabase.auth.currentUser;

    if (user == null) return;

    try {
      final profile = await supabase
          .from('users')
          .select('name')
          .eq('id', user.id)
          .maybeSingle();

      if (!mounted) return;

      final databaseName = profile?['name'] as String?;
      final fallbackName = user.email?.split('@').first ?? 'Pengguna';

      setState(() {
        _userName = databaseName != null && databaseName.trim().isNotEmpty
            ? databaseName.trim()
            : fallbackName;
      });
    } catch (e) {
      debugPrint('Gagal mengambil nama pengguna: $e');
    }
  }

  void _showPrototypeMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(milliseconds: 1500),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
  }

  Future<void> _openEditCurrentSchedule(Map<String, dynamic> schedule) async {
    final medicationId = schedule['medication_id']?.toString();
    final scheduleId = schedule['id']?.toString();

    if (medicationId == null ||
        medicationId.isEmpty ||
        scheduleId == null ||
        scheduleId.isEmpty) {
      _showPrototypeMessage('Data jadwal obat tidak lengkap.');
      return;
    }

    final rawTime = schedule['schedule_time']?.toString() ?? '';
    final parts = rawTime.split(':');

    if (parts.length < 2) {
      _showPrototypeMessage('Format waktu jadwal tidak valid.');
      return;
    }

    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);

    if (hour == null ||
        minute == null ||
        hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59) {
      _showPrototypeMessage('Waktu jadwal tidak valid.');
      return;
    }

    final timeLabel = hour < 11
        ? 'Pagi'
        : hour < 15
        ? 'Siang'
        : hour < 18
        ? 'Sore'
        : 'Malam';

    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => EditMedicationScreen(
          medicationId: medicationId,
          medicationName: schedule['medication_name']?.toString() ?? 'Obat',
          dosage: schedule['medication_dose']?.toString() ?? '',
          frequency: '1x Sehari',
          mealInstruction: schedule['meal_instruction']?.toString() ?? '',
          initialSchedules: [
            EditableSchedule(
              id: scheduleId,
              label: timeLabel,
              time:
                  '${hour.toString().padLeft(2, '0')}.${minute.toString().padLeft(2, '0')}',
              tag: 'Hari Ini',
            ),
          ],
        ),
      ),
    );

    if (result == true && mounted) {
      await _loadTodayMedications();
    }
  }

  Future<void> _openRescheduleForNextDose(
    Map<String, dynamic> missedSchedule,
  ) async {
    await _openEditCurrentSchedule(missedSchedule);
  }

  Widget _buildMealReminderDialog(Map<String, dynamic> schedule) {
    final type = (schedule['meal_type'] ?? '').toString().toLowerCase();

    final mealLabel = switch (type) {
      'breakfast' || 'sarapan' => 'Sarapan',
      'lunch' || 'makan siang' => 'Makan Siang',
      'dinner' || 'makan malam' => 'Makan Malam',
      _ => 'Jadwal Makan',
    };

    final rawTime = (schedule['schedule_time'] ?? '').toString();
    final parts = rawTime.split(':');

    final timeLabel = parts.length >= 2
        ? '${parts[0].padLeft(2, '0')}:${parts[1].padLeft(2, '0')}'
        : rawTime;

    final scheduleId = schedule['id']?.toString() ?? '';

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      child: Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF7ED),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: const Color(0xFFFED7AA)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 25,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: const BoxDecoration(
                color: Color(0xFFFFEDD5),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.restaurant,
                color: Color(0xFFEA580C),
                size: 34,
              ),
            ),
            const SizedBox(height: 17),
            const Text(
              'Waktunya Makan!',
              style: TextStyle(
                color: Color(0xFF9A3412),
                fontSize: 21,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 9),
            Text(
              'Jadwal $mealLabel kamu sudah tiba.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF7C2D12), fontSize: 13),
            ),
            const SizedBox(height: 12),
            Text(
              timeLabel,
              style: const TextStyle(
                color: Color(0xFFEA580C),
                fontSize: 30,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 5),
            const Text(
              'Jangan lupa jaga pola makanmu, ya!',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFF9A3412), fontSize: 12),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      _snoozeMealReminder(schedule);
                      Navigator.of(context, rootNavigator: true).pop();
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF9A3412),
                      side: const BorderSide(color: Color(0xFFFDBA74)),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                    ),
                    child: const Text('Nanti'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: () async {
                      await _markMealTaken(schedule);

                      if (mounted && _recordedMealIds.contains(scheduleId)) {
                        Navigator.of(context, rootNavigator: true).pop();
                      }
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFEA580C),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                    ),
                    child: const Text(
                      'Sudah Makan',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMealReminderBanner() {
    final schedule = _getDueMealReminder();

    if (schedule == null) {
      return const SizedBox.shrink();
    }

    final scheduleId = schedule['id']?.toString() ?? '';

    final type = (schedule['meal_type'] ?? '').toString().toLowerCase();

    final mealLabel = switch (type) {
      'breakfast' || 'sarapan' => 'Sarapan',
      'lunch' || 'makan siang' => 'Makan Siang',
      'dinner' || 'makan malam' => 'Makan Malam',
      _ => 'Jadwal Makan',
    };

    final rawTime = (schedule['schedule_time'] ?? '').toString();
    final parts = rawTime.split(':');

    final timeLabel = parts.length >= 2
        ? '${parts[0].padLeft(2, '0')}:${parts[1].padLeft(2, '0')}'
        : rawTime;

    final isSaving = _savingMealIds.contains(scheduleId);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7ED),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFED7AA)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.restaurant, color: Color(0xFFEA580C), size: 21),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Waktunya Makan!',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF9A3412),
                  ),
                ),
              ),
              Text(
                timeLabel,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFEA580C),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Jadwal $mealLabel sudah tiba. Jangan lupa makan, ya!',
            style: const TextStyle(
              fontSize: 12,
              color: Color(0xFF7C2D12),
              height: 1.4,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: isSaving
                      ? null
                      : () => _snoozeMealReminder(schedule),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF9A3412),
                    side: const BorderSide(color: Color(0xFFFDBA74)),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                  child: const Text('Nanti'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: isSaving ? null : () => _markMealTaken(schedule),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFEA580C),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                  child: isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Sudah Makan'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _pageBackground,
      body: SafeArea(
        child: Column(
          children: [
            _buildPinnedHeader(),
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(14, 16, 14, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildGreeting(),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: _QuickActionCard(
                            icon: Icons.medication_outlined,
                            title: 'Tambah Obat',
                            subtitle: 'Jadwal baru',
                            iconColor: AppColors.primary,
                            iconBackground: AppColors.lightBlue,
                            onTap: () async {
                              final result = await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) =>
                                      const AddMedicationScreen(),
                                ),
                              );

                              if (result == true && mounted) {
                                await _loadTodayMedications();
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _QuickActionCard(
                            icon: Icons.restaurant,
                            title: 'Jadwal Makan',
                            subtitle: 'Atur menu',
                            iconColor: _orange,
                            iconBackground: _orangeBackground,
                            onTap: _openMealSchedule,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    _SectionHeading(
                      title: 'Obat Hari Ini',
                      trailing: _isLoadingMedications
                          ? 'Memuat...'
                          : '${_medicationSchedules.length} Terjadwal',
                    ),
                    const SizedBox(height: 8),
                    _buildTodayMedicationContent(),
                    const SizedBox(height: 18),
                    _RecommendationCard(
                      onRecommendationTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) =>
                                const FoodRecommendationScreen(),
                          ),
                        );
                      },
                      onAllergyTap: () => _showPrototypeMessage(
                        'Pemeriksaan alergi belum terhubung.',
                      ),
                      onRestrictionTap: () => _showPrototypeMessage(
                        'Pemeriksaan pantangan belum terhubung.',
                      ),
                    ),
                    const SizedBox(height: 18),
                    const _SectionHeading(
                      title: 'Aktivitas Hari Ini',
                      trailing: 'Hari ini',
                    ),
                    const SizedBox(height: 8),
                    _buildMealScheduleContent(),

                    const SizedBox(height: 20),

                    const SizedBox(height: 30),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _PrototypeBottomNavigation(
        selectedIndex: 0,
        onItemTap: (index) {
          if (index == 1) {
            Navigator.pushNamed(context, AppRoutes.profile);
          }
        },
      ),
    );
  }

  Widget _buildMealScheduleContent() {
    if (_isLoadingMeals) {
      return _mealStateContainer(
        child: const CircularProgressIndicator(strokeWidth: 2),
      );
    }

    if (_mealError != null) {
      return _mealStateContainer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Jadwal makan belum dapat dimuat.'),
            TextButton.icon(
              onPressed: _loadMealSchedules,
              icon: const Icon(Icons.refresh, size: 17),
              label: const Text('Coba lagi'),
            ),
          ],
        ),
      );
    }

    if (_mealSchedules.isEmpty) {
      return _mealStateContainer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.event_note_outlined, size: 22, color: _iconGrey),
            const SizedBox(height: 7),
            const Text(
              'Belum Ada Rutinitas Makan',
              style: TextStyle(fontSize: 12, color: Color(0xFF334155)),
            ),
            TextButton(
              onPressed: _openMealSchedule,
              child: const Text('Atur jadwal makan'),
            ),
          ],
        ),
      );
    }

    final schedules = [..._mealSchedules]
      ..sort((a, b) {
        return (a['schedule_time'] ?? '').toString().compareTo(
          (b['schedule_time'] ?? '').toString(),
        );
      });

    return Column(
      children: schedules.map((schedule) {
        final scheduleId = schedule['id']?.toString() ?? '';

        final type = (schedule['meal_type'] ?? '').toString().toLowerCase();

        final label = switch (type) {
          'breakfast' || 'sarapan' => 'Sarapan',
          'lunch' || 'makan siang' => 'Makan Siang',
          'dinner' || 'makan malam' => 'Makan Malam',
          _ => type.isEmpty ? 'Jadwal Makan' : type,
        };

        final rawTime = (schedule['schedule_time'] ?? '').toString();

        final parts = rawTime.split(':');

        final time = parts.length >= 2
            ? '${parts[0].padLeft(2, '0')}:${parts[1].padLeft(2, '0')}'
            : rawTime;

        final isRecorded = _recordedMealIds.contains(scheduleId);
        final isSaving = _savingMealIds.contains(scheduleId);

        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _borderColor),
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(
                  color: Color(0xFFFFF7ED),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.restaurant_outlined,
                  color: _orange,
                  size: 19,
                ),
              ),
              const SizedBox(width: 11),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.navy,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      time,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                  ],
                ),
              ),

              if (isRecorded)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDCFCE7),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.check_circle,
                        size: 14,
                        color: Color(0xFF16A34A),
                      ),
                      SizedBox(width: 4),
                      Text(
                        'Tercatat',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF15803D),
                        ),
                      ),
                    ],
                  ),
                )
              else
                FilledButton(
                  onPressed: isSaving ? null : () => _markMealTaken(schedule),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    disabledBackgroundColor: AppColors.primary.withValues(
                      alpha: 0.5,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    minimumSize: const Size(0, 36),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                  child: isSaving
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Sudah Makan',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _mealStateContainer({required Widget child}) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 112),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderColor),
      ),
      child: Center(child: child),
    );
  }

  Widget _buildTodayMedicationContent() {
    if (_isLoadingMedications) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 24),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _borderColor),
        ),
        child: const Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }

    if (_medicationError != null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _borderColor),
        ),
        child: Column(
          children: [
            const Text(
              'Jadwal obat belum dapat dimuat.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Color(0xFF334155)),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _loadTodayMedications,
              icon: const Icon(Icons.refresh, size: 17),
              label: const Text('Coba lagi'),
            ),
          ],
        ),
      );
    }

    if (_medicationSchedules.isEmpty) {
      return Container(
        width: double.infinity,
        height: 68,
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _borderColor),
        ),
        alignment: Alignment.center,
        child: const Text(
          'Belum Ada Jadwal Obat Hari Ini',
          style: TextStyle(fontSize: 13, color: Color(0xFF334155)),
        ),
      );
    }

    return Column(
      children: _medicationSchedules.map((schedule) {
        return _buildMedicationCard(schedule);
      }).toList(),
    );
  }

  // Mengubah data jadwal dari MedicationService menjadi MedicationCard.
  Widget _buildMedicationCard(Map<String, dynamic> schedule) {
    final rawTime = schedule['schedule_time']?.toString() ?? '';
    final timeParts = rawTime.split(':');

    final hour = timeParts.isNotEmpty ? int.tryParse(timeParts[0]) ?? 0 : 0;
    final minute = timeParts.length > 1 ? int.tryParse(timeParts[1]) ?? 0 : 0;

    final now = DateTime.now();
    final scheduledTime = DateTime(now.year, now.month, now.day, hour, minute);

    final elapsedSinceSchedule = now.difference(scheduledTime);

    // Aturan waktu:
    // - Sebelum jadwal: upcoming.
    // - 00:00 sampai sebelum 05:00 setelah jadwal: ready.
    // - 05:00 sampai sebelum 60:00 setelah jadwal: late.
    // - 60:00 atau lebih setelah jadwal: missed.
    final bool isTaken = schedule['is_taken'] == true;
    final bool isSkipped = schedule['is_skipped'] == true;

    final MedicationStatus status;

    if (isSkipped) {
      status = MedicationStatus.skipped;
    } else if (isTaken) {
      status = MedicationStatus.taken;
    } else if (elapsedSinceSchedule.isNegative) {
      status = MedicationStatus.upcoming;
    } else if (elapsedSinceSchedule < const Duration(minutes: 5)) {
      status = MedicationStatus.ready;
    } else if (elapsedSinceSchedule < const Duration(hours: 1)) {
      status = MedicationStatus.late;
    } else {
      status = MedicationStatus.missed;
    }

    final lateMinutes = elapsedSinceSchedule.isNegative
        ? 0
        : elapsedSinceSchedule.inMinutes;

    final String timeLabel;
    if (hour >= 5 && hour < 12) {
      timeLabel = 'Pagi';
    } else if (hour >= 12 && hour < 15) {
      timeLabel = 'Siang';
    } else if (hour >= 15 && hour < 18) {
      timeLabel = 'Sore';
    } else {
      timeLabel = 'Malam';
    }

    final medicationName = schedule['medication_name']?.toString() ?? 'Obat';
    final medicationDose = schedule['medication_dose']?.toString() ?? '';
    final mealInstruction = schedule['meal_instruction']?.toString() ?? '';

    final dosage = [
      medicationDose,
      if (mealInstruction.isNotEmpty) mealInstruction,
    ].where((value) => value.trim().isNotEmpty).join(' • ');

    return MedicationCard(
      time:
          '${hour.toString().padLeft(2, '0')}:'
          '${minute.toString().padLeft(2, '0')}',
      timeLabel: timeLabel,
      medicationName: medicationName,
      dosage: dosage,
      status: status,
      lateMinutes: status == MedicationStatus.late ? lateMinutes : null,
      onTapCheck: () {
        _markMedicationTaken(schedule);
      },
      onTapMinumSekarang: () {
        _markMedicationTaken(schedule);
      },
      onTapAturJadwal: () {
        _openEditCurrentSchedule(schedule);
      },
      onTapAturUlang: () {
        _openRescheduleForNextDose(schedule);
      },
      onTapSkip: () {
        _markMedicationSkipped(schedule);
      },
    );
  }

  Widget _buildPinnedHeader() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFEAF3F8), width: 1)),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppColors.secondary, AppColors.primary],
              ),
            ),
            alignment: Alignment.center,
            child: const Icon(
              Icons.medical_services_outlined,
              color: Colors.white,
              size: 22,
            ),
          ),
          const SizedBox(width: 10),
          const Text(
            'SAJAGA',
            style: TextStyle(
              color: AppColors.primary,
              fontSize: 21,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.35,
            ),
          ),
          const Spacer(),
          Material(
            color: AppColors.lightBlue,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => Navigator.pushNamed(context, AppRoutes.profile),
              child: const SizedBox(
                width: 38,
                height: 38,
                child: Icon(
                  Icons.person_outline,
                  color: AppColors.primary,
                  size: 21,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGreeting() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Halo, $_userName 👋',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppColors.navy,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Waktunya diingat, sehatnya dijaga!',
                style: TextStyle(fontSize: 10, color: _mutedText),
              ),
            ],
          ),
        ),
        Container(
          width: 38,
          height: 38,
          decoration: const BoxDecoration(
            color: AppColors.lightBlue,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: const Icon(
            Icons.health_and_safety_outlined,
            color: AppColors.primary,
            size: 22,
          ),
        ),
      ],
    );
  }
}

class _QuickActionCard extends StatefulWidget {
  const _QuickActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.iconColor,
    required this.iconBackground,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color iconColor;
  final Color iconBackground;
  final VoidCallback onTap;

  @override
  State<_QuickActionCard> createState() => _QuickActionCardState();
}

class _QuickActionCardState extends State<_QuickActionCard> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: AnimatedScale(
        scale: _pressed ? 0.975 : (_hovered ? 1.015 : 1),
        duration: const Duration(milliseconds: 130),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(15),
          child: InkWell(
            onTap: widget.onTap,
            onHighlightChanged: (value) => setState(() => _pressed = value),
            onHover: (value) => setState(() => _hovered = value),
            splashColor: AppColors.primary.withValues(alpha: 0.10),
            highlightColor: AppColors.primary.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(15),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 130),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              decoration: BoxDecoration(
                color: _hovered ? const Color(0xFFFCFEFF) : Colors.white,
                borderRadius: BorderRadius.circular(15),
                border: Border.all(
                  color: _hovered ? const Color(0xFFB8DDF0) : _borderColor,
                ),
                boxShadow: _hovered
                    ? const [
                        BoxShadow(
                          color: Color(0x120284C7),
                          blurRadius: 9,
                          offset: Offset(0, 3),
                        ),
                      ]
                    : const [],
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: widget.iconBackground,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Icon(widget.icon, color: widget.iconColor, size: 17),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.navy,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10,
                            color: _mutedText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, required this.trailing});

  final String title;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppColors.navy,
            ),
          ),
        ),
        Text(trailing, style: const TextStyle(fontSize: 10, color: _mutedText)),
      ],
    );
  }
}

class _RecommendationCard extends StatelessWidget {
  const _RecommendationCard({
    required this.onRecommendationTap,
    required this.onAllergyTap,
    required this.onRestrictionTap,
  });

  final VoidCallback onRecommendationTap;
  final VoidCallback onAllergyTap;
  final VoidCallback onRestrictionTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(23, 22, 22, 22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0284C7), Color(0xFF38BDF8)],
        ),
        borderRadius: BorderRadius.circular(25),
        boxShadow: const [
          BoxShadow(
            color: Color(0x240284C7),
            blurRadius: 12,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Expanded(
                child: Text(
                  'Rekomendasi\nMakanan Sehat',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    height: 1.28,
                    letterSpacing: -0.25,
                  ),
                ),
              ),
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(17),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.28),
                  ),
                ),
                alignment: Alignment.center,
                child: const Icon(
                  Icons.eco_outlined,
                  color: Colors.white,
                  size: 26,
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          const Text(
            'Temukan santapan yang ramah\n'
            'lambung dan aman dari alergi\n'
            'tubuhmu.',
            style: TextStyle(color: Colors.white, fontSize: 13, height: 1.55),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _RecommendationTag(
                icon: Icons.shield_outlined,
                label: 'Cek Alergi',
                onTap: onAllergyTap,
              ),
              _RecommendationTag(
                icon: Icons.do_not_disturb_alt_outlined,
                label: 'Cek Pantangan',
                onTap: onRestrictionTap,
              ),
            ],
          ),
          const SizedBox(height: 22),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Flexible(
                child: _RecommendationButton(onTap: onRecommendationTap),
              ),
              const SizedBox(width: 12),
              const Flexible(
                child: Text(
                  '8 Menu Tersedia',
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RecommendationTag extends StatefulWidget {
  const _RecommendationTag({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  State<_RecommendationTag> createState() => _RecommendationTagState();
}

class _RecommendationTagState extends State<_RecommendationTag> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: _hovered
            ? Colors.white.withValues(alpha: 0.30)
            : Colors.white.withValues(alpha: 0.19),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: widget.onTap,
          onHover: (value) => setState(() => _hovered = value),
          borderRadius: BorderRadius.circular(20),
          splashColor: Colors.white.withValues(alpha: 0.22),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.icon, size: 14, color: Colors.white),
                const SizedBox(width: 5),
                Text(
                  widget.label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecommendationButton extends StatefulWidget {
  const _RecommendationButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_RecommendationButton> createState() => _RecommendationButtonState();
}

class _RecommendationButtonState extends State<_RecommendationButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1,
        duration: const Duration(milliseconds: 120),
        child: Material(
          color: _hovered ? const Color(0xFFF0F9FF) : Colors.white,
          borderRadius: BorderRadius.circular(30),
          child: InkWell(
            onTap: widget.onTap,
            onHighlightChanged: (value) => setState(() => _pressed = value),
            onHover: (value) => setState(() => _hovered = value),
            borderRadius: BorderRadius.circular(30),
            splashColor: AppColors.primary.withValues(alpha: 0.12),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 17, vertical: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      'Lihat Rekomendasi',
                      maxLines: 1,
                      overflow: TextOverflow.visible,
                      style: TextStyle(
                        color: Color(0xFF0369A1),
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  SizedBox(width: 5),
                  Icon(Icons.arrow_forward, color: Color(0xFF0369A1), size: 17),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PrototypeBottomNavigation extends StatelessWidget {
  const _PrototypeBottomNavigation({
    required this.selectedIndex,
    required this.onItemTap,
  });

  final int selectedIndex;
  final ValueChanged<int> onItemTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 66,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFEAF0F5), width: 1)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _PrototypeNavItem(
              label: 'Beranda',
              icon: Icons.home_outlined,
              activeIcon: Icons.home,
              selected: selectedIndex == 0,
              onTap: () => onItemTap(0),
            ),
          ),
          Expanded(
            child: _PrototypeNavItem(
              label: 'Profil',
              icon: Icons.person_outline,
              activeIcon: Icons.person,
              selected: selectedIndex == 1,
              onTap: () => onItemTap(1),
            ),
          ),
        ],
      ),
    );
  }
}

class _PrototypeNavItem extends StatefulWidget {
  const _PrototypeNavItem({
    required this.label,
    required this.icon,
    required this.activeIcon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_PrototypeNavItem> createState() => _PrototypeNavItemState();
}

class _PrototypeNavItemState extends State<_PrototypeNavItem> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final Color itemColor = widget.selected
        ? AppColors.primary
        : const Color(0xFF94A3B8);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 380),
            curve: Curves.easeOutCubic,
            width: _hovered ? 104 : 0,
            height: _hovered ? 60 : 0,
            decoration: BoxDecoration(
              color: const Color(0xFFE9EAEC)
                  .withValues(alpha: _hovered ? 1 : 0),
              borderRadius: BorderRadius.circular(40),
            ),
          ),
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.onTap,
              onHighlightChanged: (value) => setState(() => _pressed = value),
              borderRadius: BorderRadius.circular(40),
              child: SizedBox(
                width: double.infinity,
                height: 66,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AnimatedScale(
                      scale: _pressed ? 0.88 : (_hovered ? 1.08 : 1),
                      duration: const Duration(milliseconds: 150),
                      child: Icon(
                        widget.selected ? widget.activeIcon : widget.icon,
                        color: itemColor,
                        size: 21,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      widget.label,
                      style: TextStyle(
                        color: itemColor,
                        fontSize: 11,
                        fontWeight: widget.selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
