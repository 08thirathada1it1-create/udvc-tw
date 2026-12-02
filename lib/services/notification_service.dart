import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// จัดการการแจ้งเตือนบนหน้าจอมือถือ (ข้อความใหม่ & สายโทรเข้า/วิดีโอคอล)
class NotificationService {
  static final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  static bool _initialized = false;
  static void Function(String? payload)? onTapNotification;

  static Future<void> init() async {
    if (kIsWeb || _initialized) return;
    _initialized = true;
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosInit = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );
    await _plugin.initialize(
      const InitializationSettings(android: androidInit, iOS: iosInit),
      onDidReceiveNotificationResponse: (resp) {
        onTapNotification?.call(resp.payload);
      },
    );
    await _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
  }

  static Future<void> showChatMessage({
    required String chatId,
    required String senderName,
    required String body,
  }) async {
    if (kIsWeb) return;
    await init();
    const android = AndroidNotificationDetails(
      'udvc_chat_channel',
      'ข้อความแชท UDVC TW',
      channelDescription: 'แจ้งเตือนเมื่อมีข้อความใหม่เข้ามาในแชท',
      importance: Importance.max,
      priority: Priority.high,
      playSound: true,
      enableVibration: true,
    );
    const ios = DarwinNotificationDetails(presentAlert: true, presentSound: true, presentBadge: true);
    await _plugin.show(
      chatId.hashCode & 0x7fffffff,
      senderName,
      body,
      const NotificationDetails(android: android, iOS: ios),
      payload: 'chat:$chatId',
    );
  }

  static Future<void> showIncomingCall({
    required String callId,
    required String callerName,
    required bool isVideo,
  }) async {
    if (kIsWeb) return;
    await init();
    const android = AndroidNotificationDetails(
      'udvc_call_channel',
      'สายโทรเข้า UDVC TW',
      channelDescription: 'แจ้งเตือนเมื่อมีเพื่อนโทรหรือวิดีโอคอลเข้ามา',
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.call,
      fullScreenIntent: true,
      playSound: true,
      enableVibration: true,
      ongoing: true,
    );
    const ios = DarwinNotificationDetails(presentAlert: true, presentSound: true);
    await _plugin.show(
      999001,
      isVideo ? '📹 วิดีโอคอลเข้าจาก $callerName' : '📞 สายโทรเข้าจาก $callerName',
      'แตะเพื่อรับสายหรือวางสาย',
      const NotificationDetails(android: android, iOS: ios),
      payload: 'call:$callId',
    );
  }

  static Future<void> cancelCallNotification() async {
    if (kIsWeb) return;
    await _plugin.cancel(999001);
  }
}
