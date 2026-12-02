import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'pages/auth_page.dart';
import 'pages/call_page.dart';
import 'pages/chat_room_page.dart';
import 'pages/home_shell.dart';
import 'services/app_state.dart';
import 'services/notification_service.dart';
import 'theme.dart';
import 'widgets/common.dart';

final GlobalKey<NavigatorState> rootNavKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (AppConfig.configured) {
    await Supabase.initialize(url: AppConfig.supabaseUrl, anonKey: AppConfig.supabaseKey);
  }
  runApp(const UdvcApp());
}

class UdvcApp extends StatelessWidget {
  const UdvcApp({super.key});

  @override
  Widget build(BuildContext context) {
    if (!AppConfig.configured) {
      return MaterialApp(
        title: 'UDVC TW',
        theme: buildTheme(Brightness.light),
        home: const _SetupPage(),
      );
    }
    return ChangeNotifierProvider(
      create: (_) {
        final state = AppState()..init();
        NotificationService.onTapNotification = (payload) {
          if (payload == null) return;
          if (payload.startsWith('chat:')) {
            final cid = payload.substring(5);
            rootNavKey.currentState?.push(
              MaterialPageRoute(builder: (_) => ChatRoomPage(chatId: cid)),
            );
          }
        };
        return state;
      },
      child: Consumer<AppState>(
        builder: (context, s, _) => MaterialApp(
          navigatorKey: rootNavKey,
          title: 'UDVC TW',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          themeMode: s.themeMode,
          builder: (ctx, child) {
            final call = s.incomingCall;
            if (s.me == null || call == null) return child ?? const SizedBox.shrink();
            return Stack(
              children: [
                if (child != null) child,
                _IncomingCallOverlay(callData: call),
              ],
            );
          },
          home: s.booting
              ? const Scaffold(body: Center(child: CircularProgressIndicator()))
              : s.me == null
                  ? const AuthPage()
                  : const HomeShell(),
        ),
      ),
    );
  }
}

/// หน้าจอสายโทรเข้า / วิดีโอคอลเข้าสไตล์ Instagram (เด้งขึ้นทันทีเมื่ออีกฝ่ายโทรมา)
class _IncomingCallOverlay extends StatelessWidget {
  final Map<String, dynamic> callData;
  const _IncomingCallOverlay({required this.callData});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final caller = s.pf(callData['caller_id'] as String);
    final isVideo = (callData['is_video'] ?? false) as bool;
    final callId = callData['id'] as String;
    final chatId = callData['chat_id'] as String;

    return Material(
      color: const Color(0xEE140A05),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: kAccent.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: kAccent.withOpacity(0.5)),
                ),
                child: Text(
                  isVideo ? '📹 วิดีโอคอลเข้า...' : '📞 สายโทรเข้า...',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ),
              const Spacer(),
              Avatar(caller, radius: 58),
              const SizedBox(height: 18),
              Text(
                caller.name,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                '@${caller.username}',
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Column(
                    children: [
                      GestureDetector(
                        onTap: () => s.declineIncomingCall(callId),
                        child: Container(
                          width: 68,
                          height: 68,
                          decoration: const BoxDecoration(color: Colors.redAccent, shape: BoxShape.circle),
                          child: const Icon(Icons.call_end_rounded, color: Colors.white, size: 32),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text('ปฏิเสธ', style: TextStyle(color: Colors.white70, fontSize: 13)),
                    ],
                  ),
                  Column(
                    children: [
                      GestureDetector(
                        onTap: () {
                          final data = Map<String, dynamic>.from(callData);
                          s.clearIncomingCall();
                          rootNavKey.currentState?.push(
                            MaterialPageRoute(
                              builder: (_) => CallPage(
                                chatId: chatId,
                                other: caller,
                                isVideo: isVideo,
                                incomingCallData: data,
                              ),
                            ),
                          );
                        },
                        child: Container(
                          width: 68,
                          height: 68,
                          decoration: const BoxDecoration(color: Colors.green, shape: BoxShape.circle),
                          child: Icon(
                            isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                            color: Colors.white,
                            size: 32,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text('รับสาย', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}

class _SetupPage extends StatelessWidget {
  const _SetupPage();
  @override
  Widget build(BuildContext context) => const Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              '🛠️ ยังไม่ได้ตั้งค่า Supabase\n\nเปิดไฟล์ lib/config.dart แล้วใส่ supabaseUrl และ supabaseKey',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16),
            ),
          ),
        ),
      );
}
