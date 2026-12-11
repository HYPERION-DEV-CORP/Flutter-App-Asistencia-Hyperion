// lib/screens/main_tab_screen.dart
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../config/api_config.dart';
import '../services/user_profile_service.dart';
import 'attendance_screen.dart';
import 'create_permission_screen.dart';
import 'monthly_tareo_sign_screen.dart';
import 'profile_screen.dart';

class MainTabScreen extends StatefulWidget {
  final String userId;
  final String userName;

  const MainTabScreen({
    super.key,
    required this.userId,
    required this.userName,
  });

  @override
  State<MainTabScreen> createState() => _MainTabScreenState();
}

class _MainTabScreenState extends State<MainTabScreen> {
  final _storage = const FlutterSecureStorage();
  int _currentIndex = 0;
  String? _avatarUrl;
  int _attendanceRefreshSeed = 0;
  int _permissionsRefreshSeed = 0;

  @override
  void initState() {
    super.initState();
    _loadAvatarForTabIcon();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkPendingMonthlySignOff();
    });
  }

  Future<void> _loadAvatarForTabIcon() async {
    final cached = await _storage.read(key: 'user_avatar_url');
    if (mounted && cached != null && cached.isNotEmpty) {
      setState(() => _avatarUrl = cached);
    }
    try {
      final fresh = await UserProfileService.getProfileAvatar(widget.userId);
      if (fresh != null && fresh.isNotEmpty) {
        await _storage.write(key: 'user_avatar_url', value: fresh);
        if (mounted) setState(() => _avatarUrl = fresh);
      }
    } catch (_) {}
  }

  String? _resolveAvatarFullUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.isEmpty) return null;
    if (rawUrl.startsWith('http') || rawUrl.startsWith('data:image')) {
      return rawUrl;
    }
    final hostBase = ApiConfig.baseUrl.replaceAll(RegExp(r'/api/v1/?$'), '');
    return '$hostBase$rawUrl';
  }

  ImageProvider? _buildAvatarProvider(String? rawUrl) {
    final resolved = _resolveAvatarFullUrl(rawUrl);
    if (resolved == null) return null;
    if (resolved.startsWith('data:image')) {
      final commaIndex = resolved.indexOf(',');
      if (commaIndex != -1) {
        try {
          return MemoryImage(base64Decode(resolved.substring(commaIndex + 1)));
        } catch (_) {
          return null;
        }
      }
    }
    return NetworkImage(resolved);
  }

  Future<void> _checkPendingMonthlySignOff() async {
    final now = DateTime.now();
    if (now.day < 28) return;

    try {
      final res = await UserProfileService.getMonthlyTareo(
        userId: widget.userId,
        year: now.year,
        month: now.month,
      );
      final closingSig = res['closingSignOff']?['closingSignature'];
      if ((closingSig == null || closingSig.toString().isEmpty) && mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Firma Mensual de Tareo SUNAFIL'),
            content: const Text(
              'Estamos en cierre de mes. Por favor revise su Registro de Asistencia SUNAFIL y ejecute nuevamente su firma digital de conformidad.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Más tarde'),
              ),
              ElevatedButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => MonthlyTareoSignScreen(
                        userId: widget.userId,
                        year: now.year,
                        month: now.month,
                      ),
                    ),
                  );
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.indigo.shade800,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Revisar y Firmar'),
              ),
            ],
          ),
        );
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final avatarProvider = _buildAvatarProvider(_avatarUrl);

    final pages = [
      AttendanceScreen(
        key: ValueKey('attendance_$_attendanceRefreshSeed'),
        userId: widget.userId,
        userName: widget.userName,
      ),
      CreatePermissionScreen(
        key: ValueKey('permissions_$_permissionsRefreshSeed'),
        userId: widget.userId,
      ),
      ProfileScreen(userId: widget.userId, userName: widget.userName),
    ];

    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: pages,
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        onTap: (index) async {
          setState(() => _currentIndex = index);
          if (index == 0) {
            await _loadAvatarForTabIcon();
            if (mounted) {
              setState(() => _attendanceRefreshSeed++);
            }
          } else if (index == 1) {
            if (mounted) {
              setState(() => _permissionsRefreshSeed++);
            }
          }
        },
        selectedItemColor: Colors.indigo.shade800,
        unselectedItemColor: Colors.grey.shade600,
        type: BottomNavigationBarType.fixed,
        items: [
          const BottomNavigationBarItem(
            icon: Icon(Icons.touch_app),
            label: 'Asistencia',
          ),
          const BottomNavigationBarItem(
            icon: Icon(Icons.assignment_add),
            label: 'Permisos',
          ),
          BottomNavigationBarItem(
            icon: avatarProvider != null
                ? CircleAvatar(
              radius: 12,
              backgroundImage: avatarProvider,
            )
                : const Icon(Icons.person),
            label: 'Mi Perfil',
          ),
        ],
      ),
    );
  }
}