import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../config/app_constant.dart';
import '../widgets/profile_section.dart';
import '../widgets/profile_menu_tile.dart';
import '../widgets/reminder_tile.dart';
import '../widgets/history_item_card.dart';
import '../history/medication_history_screen.dart';
import '../history/meal_history_screen.dart';
import '../../routes/app_routes.dart';
import '../../services/notification_service.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  static const Color pinkLogout = Color(0xFFFFD6D6);
  static const Color logoutRed = Color(0xFFFF5252);

  // Data profil dari Supabase.
  String _userName = 'Memuat profil...';
  bool _isLoadingProfile = true;

  String get _userEmail =>
      Supabase.instance.client.auth.currentUser?.email ?? '';

  bool _obatReminder = true;
  bool _makanReminder = true;
  bool _suaraGetar = true;

  bool _isLoadingSettings = true;
  final Set<String> _savingSettings = {};

  int _selectedHistoryTab = 0;
  bool _isLoadingHistory = true;

  List<Map<String, dynamic>> _medicationHistory = [];
  List<Map<String, dynamic>> _mealHistory = [];

  @override
  void initState() {
    super.initState();
    _loadProfile();
    _loadPreviewHistory();
    _loadNotificationSettings();
  }

  // Mengambil nama pengguna dari tabel users.
  Future<void> _loadProfile() async {
    final supabase = Supabase.instance.client;
    final user = supabase.auth.currentUser;

    if (user == null) {
      if (!mounted) return;

      setState(() {
        _userName = 'Pengguna';
        _isLoadingProfile = false;
      });
      return;
    }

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
        _isLoadingProfile = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _userName = user.email?.split('@').first ?? 'Pengguna';
        _isLoadingProfile = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profil gagal dimuat dari database.')),
      );

      debugPrint('Gagal memuat profil: $e');
    }
  }

  // Mengambil pengaturan notifikasi dari Supabase.
  Future<void> _loadNotificationSettings() async {
    final supabase = Supabase.instance.client;
    final user = supabase.auth.currentUser;

    if (user == null) {
      if (!mounted) return;
      setState(() => _isLoadingSettings = false);
      return;
    }

    try {
      final result = await supabase
          .from('notification_settings')
          .select()
          .eq('user_id', user.id)
          .maybeSingle();

      if (result == null) {
        // Membuat pengaturan awal jika belum tersedia.
        final newSettings = await supabase
            .from('notification_settings')
            .insert({
              'user_id': user.id,
              'medication_reminder': true,
              'meal_reminder': true,
              'sound_vibration': true,
            })
            .select()
            .single();

        if (!mounted) return;

        setState(() {
          _obatReminder = newSettings['medication_reminder'] as bool;
          _makanReminder = newSettings['meal_reminder'] as bool;
          _suaraGetar = newSettings['sound_vibration'] as bool;
          _isLoadingSettings = false;
        });
      } else {
        if (!mounted) return;

        setState(() {
          _obatReminder = result['medication_reminder'] as bool;
          _makanReminder = result['meal_reminder'] as bool;
          _suaraGetar = result['sound_vibration'] as bool;
          _isLoadingSettings = false;
        });
      }
    } catch (e) {
      debugPrint('Gagal memuat pengaturan notifikasi: $e');

      if (!mounted) return;

      setState(() => _isLoadingSettings = false);

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pengaturan notifikasi gagal dimuat.')),
      );
    }
  }

  // Menyimpan perubahan pengaturan notifikasi ke Supabase.
  Future<void> _updateNotificationSetting({
    required String column,
    required bool value,
  }) async {
    if (_isLoadingSettings || _savingSettings.contains(column)) {
      return;
    }

    final supabase = Supabase.instance.client;
    final user = supabase.auth.currentUser;

    if (user == null) return;

    bool previousValue;

    switch (column) {
      case 'medication_reminder':
        previousValue = _obatReminder;
        break;
      case 'meal_reminder':
        previousValue = _makanReminder;
        break;
      case 'sound_vibration':
        previousValue = _suaraGetar;
        break;
      default:
        return;
    }

    setState(() {
      _savingSettings.add(column);

      if (column == 'medication_reminder') {
        _obatReminder = value;
      } else if (column == 'meal_reminder') {
        _makanReminder = value;
      } else if (column == 'sound_vibration') {
        _suaraGetar = value;
      }
    });

    try {
      await supabase
          .from('notification_settings')
          .update({
            column: value,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('user_id', user.id);

      if (column == 'medication_reminder') {
        if (value) {
          await NotificationService.instance.syncMedicationReminders();
        } else {
          await NotificationService.instance.disableMedicationReminders();
        }
      }

      if (column == 'sound_vibration') {
        await NotificationService.instance.syncMedicationReminders();
      }

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pengaturan berhasil diperbarui.'),
          duration: Duration(seconds: 1),
        ),
      );
    } catch (e) {
      debugPrint('Gagal menyimpan pengaturan: $e');

      if (!mounted) return;

      setState(() {
        if (column == 'medication_reminder') {
          _obatReminder = previousValue;
        } else if (column == 'meal_reminder') {
          _makanReminder = previousValue;
        } else if (column == 'sound_vibration') {
          _suaraGetar = previousValue;
        }
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gagal menyimpan pengaturan.')),
      );
    } finally {
      if (mounted) {
        setState(() => _savingSettings.remove(column));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        titleSpacing: 16,
        title: _buildHeader(),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildProfileCard(),
              const SizedBox(height: 14),
              _buildReminderSection(),
              const SizedBox(height: 14),
              _buildHistorySection(),
              const SizedBox(height: 14),
              _buildHelpSection(),
              const SizedBox(height: 16),
              _buildLogoutButton(),
              const SizedBox(height: 18),
              _buildFooter(),
            ],
          ),
        ),
      ),
      bottomNavigationBar: _buildBottomNav(),
    );
  }

  // Header aplikasi.
  Widget _buildHeader() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: const BoxDecoration(
            color: AppColors.primary,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: AppColors.primary,
                blurRadius: 8,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: const Icon(
            Icons.medical_services,
            color: AppColors.white,
            size: 20,
          ),
        ),
        const SizedBox(width: 10),
        const Text(
          'SAJAGA',
          style: TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontWeight: FontWeight.w800,
            color: AppColors.primary,
            fontSize: 20,
            letterSpacing: 0.5,
          ),
        ),
      ],
    );
  }

  // Kartu profil pengguna.
  Widget _buildProfileCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          Stack(
            children: [
              CircleAvatar(
                radius: 35,
                backgroundColor: AppColors.lightBlue,
                child: Text(
                  _getInitials(_userName),
                  style: const TextStyle(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w700,
                    fontSize: 20,
                  ),
                ),
              ),
              Positioned(
                bottom: 0,
                right: 0,
                child: GestureDetector(
                  onTap: _isLoadingProfile ? null : _showEditProfileDialog,
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.white, width: 2),
                    ),
                    child: const Icon(
                      Icons.edit,
                      color: AppColors.white,
                      size: 14,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _userName,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 16,
              color: AppColors.navy,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _userEmail.isNotEmpty ? _userEmail : 'Email tidak tersedia',
            style: const TextStyle(
              fontWeight: FontWeight.w400,
              fontSize: 12,
              color: AppColors.grey,
            ),
          ),
        ],
      ),
    );
  }

  // Pengaturan pengingat.
  Widget _buildReminderSection() {
    return ProfileSection(
      title: 'Pengaturan Pengingat',
      icon: Icons.notifications_active_outlined,
      child: Column(
        children: [
          ReminderTile(
            title: 'Pengingat Jadwal Obat',
            subtitle: 'Alarm tepat waktu sebelum & sesudah makan',
            value: _obatReminder,
            onChanged: (val) {
              _updateNotificationSetting(
                column: 'medication_reminder',
                value: val,
              );
            },
          ),
          const SizedBox(height: 8),
          ReminderTile(
            title: 'Pengingat Jadwal Makan',
            subtitle: 'Pemberitahuan pola makan ramah lambung',
            value: _makanReminder,
            onChanged: (val) {
              _updateNotificationSetting(column: 'meal_reminder', value: val);
            },
          ),
          const SizedBox(height: 8),
          ReminderTile(
            title: 'Suara Keras & Getar',
            subtitle: 'Memastikan alarm terdengar jelas di saku',
            value: _suaraGetar,
            onChanged: (val) {
              _updateNotificationSetting(column: 'sound_vibration', value: val);
            },
          ),
        ],
      ),
    );
  }

  Future<void> _loadPreviewHistory() async {
    final supabase = Supabase.instance.client;
    final user = supabase.auth.currentUser;

    if (user == null) {
      if (!mounted) return;
      setState(() => _isLoadingHistory = false);
      return;
    }

    try {
      // Mengambil 2 riwayat obat terbaru.
      final medicationResult = await supabase
          .from('activity_histories')
          .select('''
          id,
          medication_schedule_id,
          status,
          activity_time,
          medication_schedules!inner(
            id,
            schedule_time,
            meal_instruction,
            medications!inner(
              id,
              name,
              dose
            )
          )
        ''')
          .eq('medication_schedules.medications.user_id', user.id)
          .not('medication_schedule_id', 'is', null)
          .order('activity_time', ascending: false)
          .limit(2);

      // Mengambil 2 riwayat makan terbaru.
      final mealResult = await supabase
          .from('activity_histories')
          .select('''
          id,
          meal_schedule_id,
          status,
          activity_time,
          meal_schedules!inner(
            id,
            user_id,
            meal_type,
            schedule_time
          )
        ''')
          .eq('meal_schedules.user_id', user.id)
          .not('meal_schedule_id', 'is', null)
          .order('activity_time', ascending: false)
          .limit(2);

      if (!mounted) return;

      setState(() {
        _medicationHistory = List<Map<String, dynamic>>.from(medicationResult);

        _mealHistory = List<Map<String, dynamic>>.from(mealResult);

        _isLoadingHistory = false;
      });
    } catch (e) {
      debugPrint('Gagal memuat preview riwayat: $e');

      if (!mounted) return;

      setState(() {
        _isLoadingHistory = false;
      });
    }
  }

  // Bagian riwayat.
  Widget _buildHistorySection() {
    return ProfileSection(
      title: 'Riwayat Terpadu',
      icon: Icons.history,
      actionText: 'Lihat Semua',

      // Navigasi mengikuti tab yang sedang aktif.
      onActionTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => _selectedHistoryTab == 0
                ? const MedicationHistoryScreen()
                : const MealHistoryScreen(),
          ),
        );
      },

      child: Column(
        children: [
          _buildHistoryTab(),
          const SizedBox(height: 12),
          ..._getHistoryItems(),
        ],
      ),
    );
  }

  Widget _buildHistoryTab() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.lightBlue,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          _buildTabItem(title: 'Riwayat Obat', index: 0),
          _buildTabItem(title: 'Riwayat Makan', index: 1),
        ],
      ),
    );
  }

  Widget _buildTabItem({required String title, required int index}) {
    final bool isSelected = _selectedHistoryTab == index;

    return Expanded(
      child: GestureDetector(
        onTap: () {
          setState(() {
            _selectedHistoryTab = index;
          });
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? AppColors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: AppColors.grey.withValues(alpha: 0.1),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Center(
            child: Text(
              title,
              style: TextStyle(
                color: isSelected ? AppColors.primary : AppColors.grey,
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Data riwayat sementara untuk ringkasan Profil.

  List<Widget> _getHistoryItems() {
    if (_isLoadingHistory) {
      return const [
        Padding(
          padding: EdgeInsets.all(20),
          child: Center(
            child: CircularProgressIndicator(color: AppColors.primary),
          ),
        ),
      ];
    }

    final history = _selectedHistoryTab == 0
        ? _medicationHistory
        : _mealHistory;

    if (history.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: Text(
              _selectedHistoryTab == 0
                  ? 'Belum ada riwayat obat.'
                  : 'Belum ada riwayat makan.',
              style: const TextStyle(fontSize: 12, color: AppColors.grey),
            ),
          ),
        ),
      ];
    }

    return history.map((item) {
      final activityTime = DateTime.tryParse(
        item['activity_time']?.toString() ?? '',
      )?.toLocal();

      final time = activityTime == null
          ? '-'
          : '${activityTime.hour.toString().padLeft(2, '0')}:'
                '${activityTime.minute.toString().padLeft(2, '0')} WIB';

      String dateLabel = '';

      if (activityTime != null) {
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final activityDate = DateTime(
          activityTime.year,
          activityTime.month,
          activityTime.day,
        );

        final difference = today.difference(activityDate).inDays;

        dateLabel = difference == 0
            ? 'Hari ini'
            : difference == 1
            ? 'Kemarin'
            : '${activityTime.day}/${activityTime.month}/${activityTime.year}';
      }

      final status = item['status']?.toString().toLowerCase().trim() ?? '';

      String statusLabel;
      bool isSuccess;

      if (_selectedHistoryTab == 0) {
        statusLabel = status == 'taken'
            ? 'Diminum'
            : status == 'skipped'
            ? 'Dilewati'
            : 'Terlewat';

        isSuccess = status == 'taken';
      } else {
        statusLabel =
            status == 'taken' || status == 'completed' || status == 'done'
            ? 'Selesai'
            : status == 'skipped'
            ? 'Dilewati'
            : 'Terlewat';

        isSuccess =
            status == 'taken' || status == 'completed' || status == 'done';
      }

      String title;

      if (_selectedHistoryTab == 0) {
        final schedule = item['medication_schedules'] as Map<String, dynamic>?;

        final medication = schedule?['medications'] as Map<String, dynamic>?;

        title = medication?['name']?.toString() ?? 'Obat';
      } else {
        final schedule = item['meal_schedules'] as Map<String, dynamic>?;

        final mealType = schedule?['meal_type']?.toString() ?? 'Makan';

        title = mealType;
      }

      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: HistoryItemCard(
          icon: _selectedHistoryTab == 0 ? Icons.medication : Icons.wb_sunny,
          title: title,
          subtitle: '$dateLabel • $time',
          status: statusLabel,
          isSuccess: isSuccess,
          isMissed: status == 'missed',
        ),
      );
    }).toList();
  }

  // Bantuan dan dukungan.
  Widget _buildHelpSection() {
    return ProfileSection(
      title: 'Bantuan & Dukungan',
      child: Column(
        children: [
          ProfileMenuTile(
            icon: Icons.help_outline,
            title: 'Pusat Bantuan & FAQ',
            subtitle: 'Panduan penggunaan & pertanyaan',
          ),
          const SizedBox(height: 8),
          ProfileMenuTile(
            icon: Icons.phone_outlined,
            title: 'Hubungi Layanan Pengguna',
            subtitle: 'Kontak bantuan & tanggapan respon',
          ),
        ],
      ),
    );
  }

  // Tombol logout.
  Widget _buildLogoutButton() {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: pinkLogout,
          foregroundColor: logoutRed,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          padding: const EdgeInsets.symmetric(vertical: 12),
        ),
        onPressed: () {
          showDialog(
            context: context,
            builder: (dialogContext) => AlertDialog(
              backgroundColor: AppColors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: const Text(
                'Keluar Akun',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: AppColors.navy,
                ),
              ),
              content: const Text(
                'Apakah Anda yakin ingin keluar dari aplikasi?',
                style: TextStyle(
                  fontWeight: FontWeight.w400,
                  color: AppColors.grey,
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text(
                    'Batal',
                    style: TextStyle(
                      fontWeight: FontWeight.w500,
                      color: AppColors.grey,
                    ),
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: logoutRed,
                    foregroundColor: AppColors.white,
                  ),
                  onPressed: () async {
                    Navigator.pop(dialogContext);

                    try {
                      await Supabase.instance.client.auth.signOut();

                      if (!mounted) return;

                      Navigator.pushNamedAndRemoveUntil(
                        context,
                        AppRoutes.login,
                        (route) => false,
                      );
                    } catch (e) {
                      if (!mounted) return;

                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Gagal logout: $e')),
                      );
                    }
                  },
                  child: const Text(
                    'Keluar',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          );
        },
        icon: const Icon(Icons.logout, size: 16),
        label: const Text(
          'Keluar Akun',
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  // Footer.
  Widget _buildFooter() {
    return const Center(
      child: Column(
        children: [
          Text(
            'SAJAGA App v1.2.0',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w400,
              color: AppColors.grey,
            ),
          ),
          SizedBox(height: 2),
          Text(
            'Waktunya Dijaga, Sehatnya Dijaga',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w400,
              color: AppColors.grey,
            ),
          ),
        ],
      ),
    );
  }

  // Navigasi bawah.
  Widget _buildBottomNav() {
    return BottomNavigationBar(
      currentIndex: 1,
      backgroundColor: AppColors.white,
      selectedItemColor: AppColors.primary,
      unselectedItemColor: AppColors.grey,
      type: BottomNavigationBarType.fixed,
      selectedLabelStyle: const TextStyle(
        fontWeight: FontWeight.w600,
        fontSize: 12,
      ),
      unselectedLabelStyle: const TextStyle(
        fontWeight: FontWeight.w400,
        fontSize: 12,
      ),
      onTap: (index) {
        if (index == 0) {
          Navigator.pushReplacementNamed(context, AppRoutes.home);
        }
      },
      items: const [
        BottomNavigationBarItem(
          icon: Icon(Icons.home_outlined),
          activeIcon: Icon(Icons.home),
          label: 'Beranda',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.person_outline),
          activeIcon: Icon(Icons.person),
          label: 'Profil',
        ),
      ],
    );
  }

  // Inisial avatar.
  String _getInitials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));

    if (parts.isEmpty || parts.first.isEmpty) {
      return '?';
    }

    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }

    return parts[0][0].toUpperCase();
  }

  // Dialog edit profil dan penyimpanan nama ke Supabase.
  void _showEditProfileDialog() {
    final nameController = TextEditingController(text: _userName);

    bool saving = false;

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: AppColors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: const Text(
            'Edit Profil',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: AppColors.navy,
            ),
          ),
          content: TextField(
            controller: nameController,
            autofocus: true,
            maxLength: 100,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Nama Lengkap',
              hintText: 'Contoh: Mas Bayu',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(dialogContext),
              child: const Text('Batal'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: saving
                  ? null
                  : () async {
                      final newName = nameController.text.trim();

                      if (newName.isEmpty) {
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          const SnackBar(
                            content: Text('Nama tidak boleh kosong.'),
                          ),
                        );
                        return;
                      }

                      final supabase = Supabase.instance.client;
                      final user = supabase.auth.currentUser;

                      if (user == null) {
                        ScaffoldMessenger.of(this.context).showSnackBar(
                          const SnackBar(
                            content: Text('Silakan login kembali.'),
                          ),
                        );
                        return;
                      }

                      setDialogState(() {
                        saving = true;
                      });

                      try {
                        final result = await supabase
                            .from('users')
                            .update({
                              'name': newName,
                              'updated_at': DateTime.now()
                                  .toUtc()
                                  .toIso8601String(),
                            })
                            .eq('id', user.id)
                            .select('id, name')
                            .maybeSingle();

                        if (result == null) {
                          throw Exception(
                            'Profil tidak ditemukan atau akses update ditolak. '
                            'Pastikan baris users sudah ada untuk akun ini.',
                          );
                        }

                        if (!mounted) return;

                        setState(() {
                          _userName = result['name'] as String? ?? newName;
                        });

                        if (dialogContext.mounted) {
                          Navigator.pop(dialogContext);
                        }

                        ScaffoldMessenger.of(this.context).showSnackBar(
                          const SnackBar(
                            content: Text('Nama profil berhasil diperbarui!'),
                          ),
                        );
                      } catch (e) {
                        setDialogState(() {
                          saving = false;
                        });

                        if (!mounted) return;

                        ScaffoldMessenger.of(this.context).showSnackBar(
                          SnackBar(content: Text('Gagal menyimpan nama: $e')),
                        );
                      }
                    },
              child: saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.white,
                      ),
                    )
                  : const Text(
                      'Simpan',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      nameController.dispose();
    });
  }
}
