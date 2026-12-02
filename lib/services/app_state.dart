import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import '../models/models.dart';
import 'notification_service.dart';

/// แปลงข้อผิดพลาดเป็นข้อความที่อ่านง่าย
String errText(Object e) {
  if (e is AuthException) return e.message;
  if (e is PostgrestException) return e.message;
  if (e is StorageException) return e.message;
  if (e is String) return e;
  return e.toString();
}

/// ศูนย์กลางข้อมูลและการเชื่อมต่อ Supabase ของทั้งแอป
class AppState extends ChangeNotifier {
  final SupabaseClient sb = Supabase.instance.client;

  Profile? me;
  Map<String, Profile> profiles = {};
  List<Post> posts = [];
  List<Product> products = [];
  List<Buddy> buddies = [];
  List<EventItem> events = [];
  List<Report> reports = [];
  List<Chat> chats = [];

  ThemeMode themeMode = ThemeMode.system;
  Set<String> passed = {};
  Set<String> seenStories = {};
  Set<String> mutedChatIds = {};
  Map<String, Set<String>> followsByUser = {};
  Map<String, String> lastReadMsgId = {};
  final Set<String> _notifiedMsgIds = {};
  String? activeChatId;
  String? incomingBannerChatId;
  Message? incomingBannerMessage;
  Timer? _bannerTimer;
  bool _initialChatsLoaded = false;
  Map<String, dynamic>? incomingCall;
  String? activeCallId;
  bool booting = true;

  SharedPreferences? _prefs;
  RealtimeChannel? _channel;
  Timer? _debounce;
  final Set<String> _pending = {};
  StreamSubscription<AuthState>? _authSub;

  bool get isAdmin => me?.isAdmin ?? false;
  Profile pf(String id) => profiles[id] ?? Profile.unknown(id);
  Post? postById(String id) {
    for (final p in posts) {
      if (p.id == id) return p;
    }
    return null;
  }

  Chat? chatById(String id) {
    for (final c in chats) {
      if (c.id == id) return c;
    }
    return null;
  }

  // ---------------------------------------------------------------- ระบบติดตาม (Follow)
  Set<String> followingIdsOf(String userId) => followsByUser[userId] ?? const <String>{};
  bool isFollowing(String targetId) => me != null && followingIdsOf(me!.id).contains(targetId);

  Future<void> toggleFollow(String targetId) async {
    if (me == null || targetId == me!.id) return;
    final mySet = Set<String>.from(followsByUser[me!.id] ?? const <String>{});
    final wasFollowing = mySet.contains(targetId);
    if (wasFollowing) {
      mySet.remove(targetId);
    } else {
      mySet.add(targetId);
    }
    followsByUser[me!.id] = mySet;
    await _prefs?.setStringList('following_${me!.id}', mySet.toList());
    notifyListeners();
    try {
      if (wasFollowing) {
        await sb.from('follows').delete().match({'follower_id': me!.id, 'following_id': targetId});
      } else {
        await sb.from('follows').insert({'follower_id': me!.id, 'following_id': targetId});
      }
    } catch (_) {
      // หากฐานข้อมูลยังไม่ได้รันตาราง follows จะเก็บในเครื่องและทำงานต่อได้ทันที
    }
  }

  // ---------------------------------------------------------------- สถานะดูสตอรี่ (ขอบสีเทาแบบ IG)
  bool isStorySeen(String storyId) => seenStories.contains(storyId);

  bool areAllStoriesSeen(List<Post> group) =>
      group.isNotEmpty && group.every((p) => seenStories.contains(p.id));

  Future<void> markStorySeen(String storyId) async {
    if (me == null || seenStories.contains(storyId)) return;
    seenStories.add(storyId);
    await _prefs?.setStringList('seen_stories_${me!.id}', seenStories.toList());
    notifyListeners();
  }

  // ---------------------------------------------------------------- แจ้งเตือนแชทแบบ IG
  bool isChatUnread(Chat c) {
    final l = c.last;
    if (l == null || me == null) return false;
    if (l.senderId == me!.id) return false;
    if (activeChatId == c.id) return false;
    return lastReadMsgId[c.id] != l.id;
  }

  int get unreadChatCount => chats.where(isChatUnread).length;

  Future<void> markChatRead(String chatId) async {
    if (me == null) return;
    final c = chatById(chatId);
    final lastId = c?.last?.id;
    if (lastId != null && lastReadMsgId[chatId] != lastId) {
      lastReadMsgId[chatId] = lastId;
      await _prefs?.setString('chat_read_${me!.id}_$chatId', lastId);
      if (incomingBannerChatId == chatId) {
        incomingBannerChatId = null;
        incomingBannerMessage = null;
      }
      notifyListeners();
    }
  }

  void setActiveChat(String? chatId) {
    activeChatId = chatId;
    if (chatId != null) {
      markChatRead(chatId);
    }
  }

  void dismissIncomingBanner() {
    _bannerTimer?.cancel();
    incomingBannerChatId = null;
    incomingBannerMessage = null;
    notifyListeners();
  }

  // ---------------------------------------------------------------- เปิด/ปิดการแจ้งเตือนรายแชท
  bool isChatMuted(String chatId) => mutedChatIds.contains(chatId);

  Future<void> toggleMuteChat(String chatId) async {
    if (me == null) return;
    if (mutedChatIds.contains(chatId)) {
      mutedChatIds.remove(chatId);
    } else {
      mutedChatIds.add(chatId);
    }
    await _prefs?.setStringList('muted_chats_${me!.id}', mutedChatIds.toList());
    notifyListeners();
  }

  // ---------------------------------------------------------------- สายโทรเข้า / วิดีโอคอล
  Future<void> _checkIncomingCalls() async {
    if (me == null) return;
    try {
      final data = await sb
          .from('calls')
          .select()
          .eq('callee_id', me!.id)
          .eq('status', 'ringing')
          .order('created_at', ascending: false)
          .limit(1);
      if (data.isEmpty) {
        if (incomingCall != null) {
          incomingCall = null;
          await NotificationService.cancelCallNotification();
          notifyListeners();
        }
        return;
      }
      final row = data.first;
      final created = DateTime.tryParse((row['created_at'] ?? '') as String)?.toLocal();
      if (created != null && DateTime.now().difference(created).inSeconds > 60) {
        return;
      }
      final cid = row['id'] as String;
      if (activeCallId == cid) return;
      final isNew = incomingCall?['id'] != cid;
      incomingCall = row;
      if (isNew) {
        final caller = pf(row['caller_id'] as String);
        final isVideo = (row['is_video'] ?? false) as bool;
        await NotificationService.showIncomingCall(
          callId: cid,
          callerName: caller.name,
          isVideo: isVideo,
        );
      }
      notifyListeners();
    } catch (_) {}
  }

  void clearIncomingCall() {
    incomingCall = null;
    NotificationService.cancelCallNotification();
    notifyListeners();
  }

  Future<void> declineIncomingCall(String callId) async {
    incomingCall = null;
    await NotificationService.cancelCallNotification();
    notifyListeners();
    try {
      await sb.from('calls').update({'status': 'declined'}).eq('id', callId);
    } catch (_) {}
  }

  // ---------------------------------------------------------------- เริ่มต้น
  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    passed = (_prefs!.getStringList('passed') ?? []).toSet();
    final t = _prefs!.getInt('theme') ?? 0;
    themeMode = ThemeMode.values[t.clamp(0, 2).toInt()];
    _authSub = sb.auth.onAuthStateChange.listen((data) {
      if (data.event == AuthChangeEvent.signedOut && me != null) boot();
    });
    await boot();
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _debounce?.cancel();
    _bannerTimer?.cancel();
    _unsubscribe();
    super.dispose();
  }

  late final Map<String, Future<void> Function()> _loaders = {
    'profiles': _loadProfiles,
    'posts': _loadPosts,
    'products': _loadProducts,
    'buddies': _loadBuddies,
    'events': _loadEvents,
    'reports': _loadReports,
    'chats': _loadChats,
    'follows': _loadFollows,
  };

  Future<void> boot() async {
    final session = sb.auth.currentSession;
    if (session == null) {
      me = null;
      posts = []; products = []; buddies = []; events = []; reports = []; chats = [];
      followsByUser = {};
      _initialChatsLoaded = false;
      _unsubscribe();
      booting = false;
      notifyListeners();
      return;
    }
    try {
      await _loadProfiles();
      me = profiles[session.user.id];
      if (me == null) {
        await sb.auth.signOut();
        booting = false;
        notifyListeners();
        return;
      }
      seenStories = (_prefs?.getStringList('seen_stories_${me!.id}') ?? []).toSet();
      mutedChatIds = (_prefs?.getStringList('muted_chats_${me!.id}') ?? []).toSet();
      followsByUser[me!.id] = (_prefs?.getStringList('following_${me!.id}') ?? []).toSet();
      _initialChatsLoaded = false;
      await NotificationService.init();
      await Future.wait(['posts', 'products', 'buddies', 'events', 'reports', 'chats', 'follows']
          .map((n) => _loaders[n]!().catchError((Object e) {})));
      await _checkIncomingCalls();
      _subscribe();
    } catch (e) {
      debugPrint('boot error: $e');
    }
    booting = false;
    notifyListeners();
  }

  Future<void> reload(List<String> names) async {
    await Future.wait(names.map((n) => _loaders[n]!().catchError((Object e) {
          debugPrint('load $n: $e');
        })));
    if (me != null) me = profiles[me!.id] ?? me;
    notifyListeners();
  }

  // ----------------------------------------------------------------- realtime
  void _subscribe() {
    _unsubscribe();
    final ch = sb.channel('db');
    const map = {
      'profiles': 'profiles', 'posts': 'posts', 'post_likes': 'posts', 'comments': 'posts',
      'comment_likes': 'posts', 'products': 'products', 'buddies': 'buddies', 'events': 'events',
      'event_rsvps': 'events', 'reports': 'reports', 'messages': 'chats', 'chats': 'chats',
    };
    map.forEach((table, name) {
      ch.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        callback: (payload) => _sched(name),
      );
    });
    ch.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'calls',
      callback: (_) => _checkIncomingCalls(),
    );
    ch.subscribe();
    _channel = ch;
  }

  void _unsubscribe() {
    if (_channel != null) {
      sb.removeChannel(_channel!);
      _channel = null;
    }
  }

  void _sched(String name) {
    _pending.add(name);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () {
      final l = _pending.toList();
      _pending.clear();
      reload(l);
    });
  }

  // -------------------------------------------------------------- โหลดข้อมูล
  Future<void> _loadProfiles() async {
    final data = await sb.from('profiles').select();
    profiles = {
      for (final j in data) (j['id'] as String): Profile.fromJson(j),
    };
  }

  Future<void> _loadPosts() async {
    final data = await sb
        .from('posts')
        .select('id,author_id,caption,image_url,is_story,created_at,post_likes(user_id),'
            'comments(id,parent_id,author_id,body,created_at,comment_likes(user_id))')
        .order('created_at', ascending: false)
        .limit(150);
    final all = data.map((j) => Post.fromJson(j)).toList();
    final now = DateTime.now();
    // สตอรี่ที่ครบ 24 ชั่วโมงแล้ว (เฉพาะสตอรี่เท่านั้น โพสต์ปกติและแชทไม่ลบอัตโนมัติ)
    final expiredStories = all.where((p) => p.isStory && now.difference(p.createdAt).inHours >= 24).toList();
    posts = all.where((p) => !(p.isStory && now.difference(p.createdAt).inHours >= 24)).toList();
    for (final st in expiredStories) {
      if (me != null && (st.authorId == me!.id || isAdmin)) {
        _cleanupExpiredStory(st);
      }
    }
  }

  Future<void> _cleanupExpiredStory(Post st) async {
    try {
      await sb.from('posts').delete().eq('id', st.id);
      if (!st.isSharedPostStory) {
        await _safeDeleteStorageUrl(st.imageUrl, excludingPostId: st.id);
      }
    } catch (_) {}
  }

  Future<void> _loadProducts() async {
    final data = await sb.from('products').select().order('created_at', ascending: false).limit(200);
    products = data.map((j) => Product.fromJson(j)).toList();
  }

  Future<void> _loadBuddies() async {
    final data = await sb.from('buddies').select().order('created_at', ascending: false).limit(200);
    final all = data.map((j) => Buddy.fromJson(j)).toList();
    final expired = all.where((b) => b.isExpired).toList();
    buddies = all.where((b) => !b.isExpired).toList();
    // ลบการ์ดที่ครบ 24 ชั่วโมงแล้วออกจากฐานข้อมูลและ Storage อัตโนมัติ
    for (final b in expired) {
      if (me != null && (b.ownerId == me!.id || isAdmin)) {
        sb.from('buddies').delete().eq('id', b.id).then((_) {
          deleteStorageUrl(b.imageUrl);
        }, onError: (_) {});
      }
    }
  }

  Future<void> _loadFollows() async {
    if (me == null) return;
    final localSet = (_prefs?.getStringList('following_${me!.id}') ?? []).toSet();
    followsByUser[me!.id] = localSet;
    try {
      final data = await sb.from('follows').select('follower_id,following_id');
      final map = <String, Set<String>>{};
      for (final row in data) {
        final f = row['follower_id'] as String;
        final t = row['following_id'] as String;
        map.putIfAbsent(f, () => <String>{}).add(t);
      }
      map.putIfAbsent(me!.id, () => <String>{}).addAll(localSet);
      followsByUser = map;
      await _prefs?.setStringList('following_${me!.id}', followsByUser[me!.id]!.toList());
    } catch (_) {
      // ใช้ข้อมูลในเครื่องหากยังไม่ได้สร้างตาราง follows
    }
  }

  Future<void> _loadEvents() async {
    final data = await sb
        .from('events')
        .select('*,event_rsvps(user_id)')
        .order('event_date', ascending: true)
        .limit(200);
    events = data.map((j) => EventItem.fromJson(j)).toList();
  }

  Future<void> _loadReports() async {
    final data = await sb.from('reports').select().order('created_at', ascending: false).limit(200);
    reports = data.map((j) => Report.fromJson(j)).toList();
  }

  Future<void> _loadChats() async {
    final data = await sb
        .from('chats')
        .select('id,user_a,user_b,created_at,'
            'messages(id,sender_id,body,image_url,post_id,liked,created_at)')
        .order('created_at', referencedTable: 'messages', ascending: false)
        .limit(200, referencedTable: 'messages');
    final loaded = data.map((j) => Chat.fromJson(j, me!.id)).toList();
    for (final c in loaded) {
      final savedRead = _prefs?.getString('chat_read_${me!.id}_${c.id}');
      if (savedRead != null) {
        lastReadMsgId[c.id] = savedRead;
      }
      final l = c.last;
      if (l != null) {
        if (!_initialChatsLoaded) {
          _notifiedMsgIds.add(l.id);
        } else if (!_notifiedMsgIds.contains(l.id)) {
          _notifiedMsgIds.add(l.id);
          if (l.senderId != me!.id && activeChatId != c.id && !isChatMuted(c.id)) {
            incomingBannerChatId = c.id;
            incomingBannerMessage = l;
            _bannerTimer?.cancel();
            _bannerTimer = Timer(const Duration(seconds: 4), () {
              incomingBannerChatId = null;
              incomingBannerMessage = null;
              notifyListeners();
            });
            final sender = pf(l.senderId);
            final previewText = l.postId != null
                ? '📎 แชร์โพสต์ให้คุณ'
                : (l.imageUrl != null && l.body.isEmpty
                    ? '📷 ส่งรูป/วิดีโอ'
                    : l.body
                        .replaceFirst(RegExp(r'^\[\[VOICE_URL:[^|\]]+\|\d+:\d+\]\]'), '')
                        .replaceFirst(RegExp(r'^\[\[VOICE:\d+:\d+\]\]'), ''));
            NotificationService.showChatMessage(
              chatId: c.id,
              senderName: sender.name,
              body: previewText,
            );
          } else if (activeChatId == c.id) {
            lastReadMsgId[c.id] = l.id;
            _prefs?.setString('chat_read_${me!.id}_${c.id}', l.id);
          }
        }
      }
    }
    _initialChatsLoaded = true;
    chats = loaded;
  }

  // ---------------------------------------------------------- สมัคร / เข้าระบบ
  String _email(String username) => '$username@${AppConfig.emailDomain}';

  Future<void> signIn(String username, String password) async {
    try {
      await sb.auth.signInWithPassword(email: _email(username), password: password);
    } on AuthException {
      throw 'ชื่อผู้ใช้หรือรหัสผ่านไม่ถูกต้อง';
    }
    await boot();
  }

  Future<void> signUp({
    required String username,
    required String password,
    required String name,
    required String level,
    required String major,
  }) async {
    final ok = await sb.rpc('username_available', params: {'u': username});
    if (ok == false) throw 'ชื่อผู้ใช้นี้ถูกใช้แล้ว';
    final res = await sb.auth.signUp(
      email: _email(username),
      password: password,
      data: {'username': username, 'name': name, 'level': level, 'major': major},
    );
    if (res.session == null) {
      throw 'สมัครแล้ว แต่ต้องปิด "Confirm email" ใน Supabase ก่อน (Authentication > Providers > Email)';
    }
    await boot();
  }

  Future<void> signOut() async {
    await sb.auth.signOut();
    await boot();
  }

  // -------------------------------------------------------------- ตั้งค่า
  Future<void> cycleTheme() async {
    themeMode = ThemeMode.values[(themeMode.index + 1) % 3];
    await _prefs?.setInt('theme', themeMode.index);
    notifyListeners();
  }

  Future<void> updateProfile({
    required String name,
    required String? level,
    required String? major,
    required String bio,
    Uint8List? newAvatar,
  }) async {
    final oldAvatar = me?.avatarUrl;
    final url = newAvatar != null ? await upload(newAvatar) : oldAvatar;
    await sb.from('profiles').update({
      'name': name, 'level': level, 'major': major, 'bio': bio, 'avatar_url': url,
    }).eq('id', me!.id);
    if (newAvatar != null && oldAvatar != null && oldAvatar != url) {
      await deleteStorageUrl(oldAvatar);
    }
    await reload(['profiles']);
  }

  // ----------------------------------------------------------------- รูปภาพ / วิดีโอ & Storage Cleanup
  static const int maxVideoBytes = 15 * 1024 * 1024; // 15 MB

  Future<String?> upload(Uint8List? bytes, {bool isVideo = false, String? ext}) async {
    if (bytes == null) return null;
    if (isVideo && bytes.length > maxVideoBytes) {
      throw 'ขนาดไฟล์วิดีโอต้องไม่เกิน 15 MB (และไม่เกิน 15 วินาที)';
    }
    final extension = ext ?? (isVideo ? 'mp4' : 'jpg');
    final contentType = isVideo ? 'video/mp4' : 'image/jpeg';
    final path = '${me!.id}/${DateTime.now().millisecondsSinceEpoch}.$extension';
    await sb.storage
        .from('images')
        .uploadBinary(path, bytes, fileOptions: FileOptions(contentType: contentType));
    return sb.storage.from('images').getPublicUrl(path);
  }

  /// อัปโหลดไฟล์เสียง (ข้อความเสียงในแชท)
  Future<String> uploadAudio(Uint8List bytes) async {
    final path = '${me!.id}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await sb.storage
        .from('images')
        .uploadBinary(path, bytes, fileOptions: const FileOptions(contentType: 'audio/mp4'));
    return sb.storage.from('images').getPublicUrl(path);
  }

  /// แยก path ใน bucket 'images' จาก public URL ของ Supabase Storage
  String? _storagePathFromUrl(String? url) {
    if (url == null || url.isEmpty) return null;
    const marker = '/storage/v1/object/public/images/';
    final idx = url.indexOf(marker);
    if (idx == -1) return null;
    final raw = url.substring(idx + marker.length).split('?').first;
    return Uri.decodeFull(raw);
  }

  /// ลบไฟล์ออกจาก Supabase Storage ทันที
  Future<void> deleteStorageUrl(String? url) async {
    final path = _storagePathFromUrl(url);
    if (path == null || path.isEmpty) return;
    try {
      await sb.storage.from('images').remove([path]);
    } catch (e) {
      debugPrint('deleteStorageUrl error ($path): $e');
    }
  }

  /// ลบไฟล์จาก Storage โดยตรวจไม่ให้ลบไฟล์ที่โพสต์ต้นฉบับอื่นยังใช้งานอยู่ (เช่น กรณีแชร์โพสต์ลงสตอรี่)
  Future<void> _safeDeleteStorageUrl(String? url, {String? excludingPostId}) async {
    if (url == null || url.isEmpty) return;
    final stillUsedByPost = posts.any((p) => p.id != excludingPostId && p.imageUrl == url);
    if (stillUsedByPost) return;
    await deleteStorageUrl(url);
  }

  // ------------------------------------------------------------ โพสต์ / สตอรี่
  Future<void> createPost({
    required String caption,
    Uint8List? image,
    bool isVideo = false,
    required bool story,
  }) async {
    final url = await upload(image, isVideo: isVideo);
    await sb.from('posts').insert({'caption': caption, 'image_url': url, 'is_story': story});
    await reload(['posts']);
  }

  Future<void> deletePost(String id) async {
    Post? target = postById(id);
    if (target == null) {
      try {
        final rows = await sb.from('posts').select('id,author_id,caption,image_url,is_story,created_at').eq('id', id);
        if (rows.isNotEmpty) target = Post.fromJson(rows.first);
      } catch (_) {}
    }
    await sb.from('posts').delete().eq('id', id);
    if (target != null && !target.isSharedPostStory) {
      await _safeDeleteStorageUrl(target.imageUrl, excludingPostId: id);
    }
    await reload(['posts']);
  }

  Future<void> toggleLike(Post p, {bool? force}) async {
    final liked = p.likes.contains(me!.id);
    final want = force ?? !liked;
    if (want == liked) return;
    if (want) {
      p.likes.add(me!.id);
    } else {
      p.likes.remove(me!.id);
    }
    notifyListeners();
    try {
      if (want) {
        await sb.from('post_likes').insert({'post_id': p.id});
      } else {
        await sb.from('post_likes').delete().match({'post_id': p.id, 'user_id': me!.id});
      }
    } catch (e) {
      await reload(['posts']);
    }
  }

  Future<void> addComment(String postId, String body, {String? parentId}) async {
    await sb.from('comments').insert({'post_id': postId, 'parent_id': parentId, 'body': body});
    await reload(['posts']);
  }

  Future<void> deleteComment(String id) async {
    await sb.from('comments').delete().eq('id', id);
    await reload(['posts']);
  }

  Future<void> toggleCommentLike(Comment c) async {
    final liked = c.likes.contains(me!.id);
    if (liked) {
      c.likes.remove(me!.id);
    } else {
      c.likes.add(me!.id);
    }
    notifyListeners();
    try {
      if (liked) {
        await sb.from('comment_likes').delete().match({'comment_id': c.id, 'user_id': me!.id});
      } else {
        await sb.from('comment_likes').insert({'comment_id': c.id});
      }
    } catch (e) {
      await reload(['posts']);
    }
  }

  Future<void> shareToStory(Post p, {int style = 0, String extraText = ''}) async {
    final encodedCaption = Post.encodeSharedStoryCaption(
      postId: p.id,
      style: style,
      extraText: extraText,
    );
    await sb.from('posts').insert({'caption': encodedCaption, 'image_url': p.imageUrl, 'is_story': true});
    await reload(['posts']);
  }

  Future<void> sendPostToChat(String chatId, Post p) async {
    final raw = p.displayCaption;
    final text = raw.length > 60 ? raw.substring(0, 60) : raw;
    await sb.from('messages').insert({'chat_id': chatId, 'body': '📎 โพสต์: $text', 'post_id': p.id});
    await reload(['chats']);
  }

  // ------------------------------------------------------------------ สินค้า
  Future<void> addProduct({
    required String title,
    required double price,
    required String category,
    required String condition,
    required String contact,
    Uint8List? image,
  }) async {
    final url = await upload(image);
    await sb.from('products').insert({
      'title': title, 'price': price, 'category': category,
      'condition': condition, 'contact': contact, 'image_url': url,
    });
    await reload(['products']);
  }

  Future<void> deleteProduct(String id) async {
    String? imgUrl;
    for (final m in products) {
      if (m.id == id) {
        imgUrl = m.imageUrl;
        break;
      }
    }
    await sb.from('products').delete().eq('id', id);
    await deleteStorageUrl(imgUrl);
    await reload(['products']);
  }

  Future<void> sendProductToChat(String chatId, Product m) async {
    final p = m.price % 1 == 0 ? m.price.toInt() : m.price;
    await sb.from('messages').insert({
      'chat_id': chatId,
      'body': '🛍️ สนใจสินค้า: ${m.title} (฿$p)',
      'image_url': m.imageUrl,
    });
    await reload(['chats']);
  }

  // ------------------------------------------------------------------ เพื่อน
  Future<void> addBuddy({
    required String type,
    required String title,
    required String bio,
    required Uint8List image,
  }) async {
    final url = await upload(image);
    await sb.from('buddies').insert({'type': type, 'title': title, 'bio': bio, 'image_url': url});
    await reload(['buddies']);
  }

  Future<void> deleteBuddy(String id) async {
    String? imgUrl;
    for (final b in buddies) {
      if (b.id == id) {
        imgUrl = b.imageUrl;
        break;
      }
    }
    await sb.from('buddies').delete().eq('id', id);
    await deleteStorageUrl(imgUrl);
    await reload(['buddies']);
  }

  Future<void> pass(String id) async {
    passed.add(id);
    await _prefs?.setStringList('passed', passed.toList());
    notifyListeners();
  }

  Future<void> resetPassed() async {
    passed.clear();
    await _prefs?.setStringList('passed', []);
    notifyListeners();
  }

  /// เริ่มแชทกับผู้ใช้ (ถ้ามีห้องอยู่แล้วจะคืนห้องเดิม) คืนค่า id ของห้อง
  Future<String> startChat(String otherUserId) async {
    final id = await sb.rpc('start_chat', params: {'other': otherUserId});
    await reload(['chats']);
    return id as String;
  }

  // -------------------------------------------------------------------- แชท
  Future<void> sendMessage(
    String chatId, {
    String? body,
    Uint8List? image,
    bool isVideo = false,
  }) async {
    final url = await upload(image, isVideo: isVideo);
    await sb.from('messages').insert({'chat_id': chatId, 'body': body ?? '', 'image_url': url});
    await reload(['chats']);
  }

  Future<void> unsend(String messageId) async {
    String? mediaUrl;
    String? postId;
    String? msgBody;
    for (final c in chats) {
      for (final m in c.messages) {
        if (m.id == messageId) {
          mediaUrl = m.imageUrl;
          postId = m.postId;
          msgBody = m.body;
          break;
        }
      }
    }
    await sb.from('messages').delete().eq('id', messageId);
    if (mediaUrl != null && postId == null) {
      // ตรวจว่าไม่ใช่รูปสินค้าที่ยังอยู่ใน Shop
      final usedByProduct = products.any((p) => p.imageUrl == mediaUrl);
      if (!usedByProduct) {
        await deleteStorageUrl(mediaUrl);
      }
    }
    if (msgBody != null) {
      final vm = RegExp(r'^\[\[VOICE_URL:([^|\]]+)\|\d+:\d+\]\]').firstMatch(msgBody);
      if (vm != null) {
        await deleteStorageUrl(vm.group(1));
      }
    }
    await reload(['chats']);
  }

  Future<void> toggleMessageLike(Message m) async {
    m.liked = !m.liked;
    notifyListeners();
    try {
      await sb.rpc('toggle_message_like', params: {'msg': m.id});
    } catch (e) {
      await reload(['chats']);
    }
  }

  // ---------------------------------------------------------------- กิจกรรม
  Future<void> addEvent({
    required String title,
    required DateTime date,
    required TimeOfDay time,
    required String place,
    required String note,
    Uint8List? image,
  }) async {
    final url = await upload(image);
    final d = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    final t = '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    await sb.from('events').insert({
      'title': title, 'event_date': d, 'event_time': t, 'place': place, 'note': note, 'image_url': url,
    });
    await reload(['events']);
  }

  Future<void> deleteEvent(String id) async {
    String? imgUrl;
    for (final e in events) {
      if (e.id == id) {
        imgUrl = e.imageUrl;
        break;
      }
    }
    await sb.from('events').delete().eq('id', id);
    await deleteStorageUrl(imgUrl);
    await reload(['events']);
  }

  Future<void> toggleRsvp(EventItem e) async {
    final joined = e.rsvps.contains(me!.id);
    if (joined) {
      e.rsvps.remove(me!.id);
    } else {
      e.rsvps.add(me!.id);
    }
    notifyListeners();
    try {
      if (joined) {
        await sb.from('event_rsvps').delete().match({'event_id': e.id, 'user_id': me!.id});
      } else {
        await sb.from('event_rsvps').insert({'event_id': e.id});
      }
    } catch (_) {
      await reload(['events']);
    }
  }

  // ------------------------------------------------------------- แจ้งปัญหา
  Future<void> addReport({
    required String title,
    required String location,
    required String detail,
    Uint8List? image,
  }) async {
    final url = await upload(image);
    await sb.from('reports').insert({
      'title': title, 'location': location, 'detail': detail, 'image_url': url,
    });
    await reload(['reports']);
  }

  Future<void> deleteReport(String id) async {
    String? imgUrl;
    for (final r in reports) {
      if (r.id == id) {
        imgUrl = r.imageUrl;
        break;
      }
    }
    await sb.from('reports').delete().eq('id', id);
    await deleteStorageUrl(imgUrl);
    await reload(['reports']);
  }

  Future<void> cycleReportStatus(Report r) async {
    await sb.from('reports').update({'status': (r.status + 1) % 3}).eq('id', r.id);
    await reload(['reports']);
  }

  // ------------------------------------------------------- ส่งออกข้อมูล (admin)
  String exportJson() {
    final data = {
      'exportedAt': DateTime.now().toIso8601String(),
      'users': profiles.values
          .map((u) => {
                'id': u.id, 'username': u.username, 'name': u.name, 'level': u.level,
                'major': u.major, 'role': u.role, 'created_at': u.createdAt.toIso8601String(),
              })
          .toList(),
      'posts': posts
          .map((p) => {
                'id': p.id, 'author': pf(p.authorId).username, 'story': p.isStory,
                'caption': p.caption, 'likes': p.likes.length, 'comments': p.commentCount,
                'created_at': p.createdAt.toIso8601String(),
              })
          .toList(),
      'products': products
          .map((m) => {
                'id': m.id, 'seller': pf(m.sellerId).username, 'title': m.title, 'price': m.price,
                'category': m.category, 'contact': m.contact,
                'created_at': m.createdAt.toIso8601String(),
              })
          .toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(data);
  }
}
