import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../utils/format.dart';
import '../widgets/common.dart';
import '../widgets/item_viewer.dart';
import 'user_profile_page.dart';

/// ห้องแชทแบบ IG:
/// - มุมบนขวา: โทรด้วยเสียง (📞) และ วิดีโอคอล (📹)
/// - แถบล่าง: ปุ่มกล้อง IG (ถ่ายรูป/วิดีโอ 15s + แก้ไขก่อนส่ง), อัดเสียง (🎙️), รูป/วิดีโอ, และปุ่มมือชูนิ้วโป้ง (👍)
/// - เลื่อนไปยังข้อความล่าสุดเสมอ และแตะโพสต์ที่แชร์เพื่อดูโพสต์ต้นฉบับ
class ChatRoomPage extends StatefulWidget {
  final String chatId;
  const ChatRoomPage({super.key, required this.chatId});
  @override
  State<ChatRoomPage> createState() => _ChatRoomPageState();
}

class _ChatRoomPageState extends State<ChatRoomPage> {
  final input = TextEditingController();
  final scroll = ScrollController();
  AppState? _appState;

  // สถานะการอัดเสียงข้อความเสียงแบบ IG
  bool _recordingVoice = false;
  int _voiceSeconds = 0;
  Timer? _voiceTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _appState = context.read<AppState>();
      _appState?.setActiveChat(widget.chatId);
    });
  }

  @override
  void dispose() {
    _voiceTimer?.cancel();
    if (_appState?.activeChatId == widget.chatId) {
      _appState?.activeChatId = null;
    }
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) {
        scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _send(AppState s) async {
    final t = input.text.trim();
    input.clear();
    // ช่องว่าง = ส่งสัญลักษณ์มือชูนิ้วโป้ง (👍) แทนหัวใจตามที่ผู้ใช้กำหนด
    await guard(context, () => s.sendMessage(widget.chatId, body: t.isEmpty ? '👍' : t));
    _toBottom();
  }

  Future<void> _openIgCameraForChat(AppState s) async {
    final media = await pickMediaWithIgCamera(
      context,
      allowVideo: true,
      showCaptionInput: true,
      sendLabel: 'ส่งในแชท',
    );
    if (media == null || !mounted) return;
    await guard(
      context,
      () => s.sendMessage(
        widget.chatId,
        body: media.caption ?? '',
        image: media.bytes,
        isVideo: media.isVideo,
      ),
    );
    _toBottom();
  }

  void _startVoiceRecord() {
    _voiceTimer?.cancel();
    setState(() {
      _recordingVoice = true;
      _voiceSeconds = 0;
    });
    _voiceTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() => _voiceSeconds++);
      if (_voiceSeconds >= 60) {
        _finishVoiceRecord(send: true);
      }
    });
  }

  Future<void> _finishVoiceRecord({required bool send}) async {
    _voiceTimer?.cancel();
    final sec = _voiceSeconds < 1 ? 1 : _voiceSeconds;
    setState(() {
      _recordingVoice = false;
      _voiceSeconds = 0;
    });
    if (!send || !mounted) return;
    final mm = (sec ~/ 60).toString();
    final ss = (sec % 60).toString().padLeft(2, '0');
    final s = context.read<AppState>();
    await guard(
      context,
      () => s.sendMessage(widget.chatId, body: '[[VOICE:$mm:$ss]]🎙️ ข้อความเสียง ($mm:$ss)'),
    );
    _toBottom();
  }

  Future<void> _startCall(AppState s, Profile other, {required bool video}) async {
    final durationSec = await Navigator.push<int>(
      context,
      MaterialPageRoute(
        builder: (_) => _IgCallScreen(other: other, isVideo: video),
      ),
    );
    if (!mounted || durationSec == null) return;
    final mm = (durationSec ~/ 60).toString();
    final ss = (durationSec % 60).toString().padLeft(2, '0');
    final label = video ? '📹 วิดีโอคอล' : '📞 โทรด้วยเสียง';
    await guard(
      context,
      () => s.sendMessage(
        widget.chatId,
        body: durationSec > 0 ? '$label · $mm:$ss' : '$label (ยกเลิกสาย)',
      ),
    );
    _toBottom();
  }

  void _menu(AppState s, Message m) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (m.body.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('คัดลอก'),
              onTap: () {
                Navigator.pop(ctx);
                copyText(context, m.body);
              },
            ),
          if (m.senderId == s.me!.id)
            ListTile(
              leading: const Icon(Icons.undo, color: Colors.red),
              title: const Text('ยกเลิกการส่ง (ลบไฟล์ออกจาก Storage ด้วย)',
                  style: TextStyle(color: Colors.red)),
              onTap: () {
                Navigator.pop(ctx);
                guard(context, () => s.unsend(m.id));
              },
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final chat = s.chatById(widget.chatId);
    if (chat == null) {
      return Scaffold(appBar: AppBar(), body: const EmptyState('ไม่พบแชท'));
    }
    final other = s.pf(chat.otherId);
    final msgs = chat.messages;
    if (chat.last != null && s.lastReadMsgId[chat.id] != chat.last!.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) s.markChatRead(chat.id);
      });
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          onTap: () => openProfile(context, other.id),
          child: Row(children: [
            Avatar(other, radius: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    other.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                  Text(
                    '@${other.username}',
                    style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor),
                  ),
                ],
              ),
            ),
          ]),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.call_outlined),
            tooltip: 'โทรด้วยเสียง',
            onPressed: () => _startCall(s, other, video: false),
          ),
          IconButton(
            icon: const Icon(Icons.videocam_outlined, size: 26),
            tooltip: 'วิดีโอคอล',
            onPressed: () => _startCall(s, other, video: true),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: msgs.isEmpty
              ? const EmptyState('ทักทายเพื่อนใหม่ได้เลย 👋')
              : ListView.builder(
                  controller: scroll,
                  reverse: true,
                  padding: const EdgeInsets.all(12),
                  itemCount: msgs.length,
                  itemBuilder: (_, revIdx) {
                    final i = msgs.length - 1 - revIdx;
                    final m = msgs[i];
                    final prev = i > 0 ? msgs[i - 1] : null;
                    final showSep = prev == null || m.createdAt.difference(prev.createdAt).inMinutes > 60;
                    final isLast = i == msgs.length - 1;
                    final sharedPost = m.postId != null ? s.postById(m.postId!) : null;
                    return Column(children: [
                      if (showSep)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(dayLabel(m.createdAt),
                              style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor)),
                        ),
                      _Bubble(
                        message: m,
                        mine: m.senderId == s.me!.id,
                        post: sharedPost,
                        postAuthor: sharedPost != null ? s.pf(sharedPost.authorId) : null,
                        onTapPost: m.postId != null
                            ? () {
                                if (sharedPost != null) {
                                  showItemViewer(context, post: sharedPost);
                                } else {
                                  snack(context, 'ไม่พบโพสต์ต้นฉบับ (อาจถูกลบไปแล้ว)');
                                }
                              }
                            : null,
                        onLike: () => s.toggleMessageLike(m),
                        onLongPress: () => _menu(s, m),
                      ),
                      if (isLast && m.senderId == s.me!.id)
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text('ส่งแล้ว', style: TextStyle(fontSize: 10, color: Theme.of(context).hintColor)),
                        ),
                    ]);
                  },
                ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
            child: _recordingVoice ? _buildVoiceRecordingBar() : _buildIgInputBar(s),
          ),
        ),
      ]),
    );
  }

  /// แถบกำลังอัดเสียงแบบ IG
  Widget _buildVoiceRecordingBar() {
    final mm = (_voiceSeconds ~/ 60).toString();
    final ss = (_voiceSeconds % 60).toString().padLeft(2, '0');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: kAccent.withOpacity(0.15),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: kAccent),
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
            tooltip: 'ยกเลิกการอัดเสียง',
            onPressed: () => _finishVoiceRecord(send: false),
          ),
          Container(
            width: 10,
            height: 10,
            decoration: const BoxDecoration(color: Colors.redAccent, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Text(
            'กำลังอัดเสียง $mm:$ss',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: List.generate(
                14,
                (idx) => AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  width: 3,
                  height: 8.0 + ((_voiceSeconds + idx) % 4) * 5.0,
                  decoration: BoxDecoration(
                    color: kAccent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: kAccent,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            ),
            onPressed: () => _finishVoiceRecord(send: true),
            icon: const Icon(Icons.send, size: 16),
            label: const Text('ส่ง'),
          ),
        ],
      ),
    );
  }

  /// แถบส่งข้อความสไตล์ Instagram Direct (ปุ่มกล้อง IG ด้านซ้าย + ช่องข้อความ + อัดเสียง / รูป-วิดีโอ / ปุ่มมือชูนิ้วโป้ง 👍)
  Widget _buildIgInputBar(AppState s) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.65),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      child: Row(
        children: [
          // ปุ่มกล้อง IG วงกลมสีส้มด้านซ้าย
          InkWell(
            customBorder: const CircleBorder(),
            onTap: () => _openIgCameraForChat(s),
            child: Container(
              width: 38,
              height: 38,
              decoration: const BoxDecoration(
                color: kAccent,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.camera_alt_rounded, color: Colors.white, size: 20),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: input,
              maxLength: 500,
              onSubmitted: (_) => _send(s),
              decoration: const InputDecoration(
                hintText: 'ข้อความ...',
                counterText: '',
                border: InputBorder.none,
                isDense: true,
              ),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: input,
            builder: (_, v, __) {
              final hasText = v.text.trim().isNotEmpty;
              if (hasText) {
                return TextButton(
                  onPressed: () => _send(s),
                  child: const Text(
                    'ส่ง',
                    style: TextStyle(color: kAccent, fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                );
              }
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.mic_none_rounded, size: 23),
                    tooltip: 'อัดเสียง',
                    visualDensity: VisualDensity.compact,
                    onPressed: _startVoiceRecord,
                  ),
                  IconButton(
                    icon: const Icon(Icons.photo_outlined, size: 22),
                    tooltip: 'ส่งรูปหรือวิดีโอ (ไม่เกิน 15s / 15MB)',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _openIgCameraForChat(s),
                  ),
                  IconButton(
                    // สัญลักษณ์มือชูนิ้วโป้ง (รูปเยี่ยม 👍) แทนหัวใจตามที่ผู้ใช้ระบุ
                    icon: const Icon(Icons.thumb_up_alt_rounded, color: kAccent, size: 22),
                    tooltip: 'ส่งเยี่ยม 👍',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _send(s),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Bubble extends StatefulWidget {
  final Message message;
  final bool mine;
  final Post? post;
  final Profile? postAuthor;
  final VoidCallback? onTapPost;
  final VoidCallback onLike, onLongPress;
  const _Bubble({
    required this.message,
    required this.mine,
    required this.post,
    required this.postAuthor,
    required this.onTapPost,
    required this.onLike,
    required this.onLongPress,
  });

  @override
  State<_Bubble> createState() => _BubbleState();
}

class _BubbleState extends State<_Bubble> {
  static final RegExp _voiceRe = RegExp(r'^\[\[VOICE:(\d+:\d+)\]\]');
  bool _playingVoice = false;
  Timer? _playTimer;

  @override
  void dispose() {
    _playTimer?.cancel();
    super.dispose();
  }

  void _toggleVoicePlay() {
    _playTimer?.cancel();
    if (_playingVoice) {
      setState(() => _playingVoice = false);
      return;
    }
    setState(() => _playingVoice = true);
    _playTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _playingVoice = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    final mine = widget.mine;
    final post = widget.post;
    final postAuthor = widget.postAuthor;
    final bigEmoji = m.body == '👍' || m.body == '❤️';
    final isSharedPost = m.postId != null;
    final voiceMatch = _voiceRe.firstMatch(m.body);
    final isVoice = voiceMatch != null;
    final voiceDur = voiceMatch?.group(1) ?? '0:05';
    final img = m.imageUrl ?? post?.imageUrl;
    final bare = !isSharedPost && !isVoice && (bigEmoji || (img != null && m.body.isEmpty));

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onTap: isVoice ? _toggleVoicePlay : widget.onTapPost,
        onDoubleTap: widget.onLike,
        onLongPress: widget.onLongPress,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
          child: Stack(clipBehavior: Clip.none, children: [
            if (isSharedPost)
              Container(
                width: 225,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: kAccent.withOpacity(0.35)),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (postAuthor != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        child: Row(
                          children: [
                            Avatar(postAuthor, radius: 12),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '@${postAuthor.username}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                              ),
                            ),
                            const Icon(Icons.chevron_right, size: 16),
                          ],
                        ),
                      ),
                    if (img != null)
                      NetImage(img, width: 225, height: 170, fit: BoxFit.cover),
                    Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            post != null && post.displayCaption.isNotEmpty
                                ? post.displayCaption
                                : m.body,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'แตะเพื่อดูโพสต์ต้นฉบับ',
                            style: TextStyle(fontSize: 11, color: kAccent, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              )
            else if (isVoice)
              // ฟองข้อความเสียงแบบ IG
              Container(
                width: 210,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  gradient: mine
                      ? const LinearGradient(colors: [kAccent, Color(0xFFE58A4D)])
                      : null,
                  color: mine ? null : Theme.of(context).colorScheme.surfaceContainerHighest,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: mine ? Colors.white : kAccent,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        _playingVoice ? Icons.pause_rounded : Icons.play_arrow_rounded,
                        color: mine ? kAccent : Colors.white,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: List.generate(
                          12,
                          (idx) => Container(
                            width: 3,
                            height: 8.0 + ((idx * 3) % 14),
                            decoration: BoxDecoration(
                              color: mine
                                  ? (_playingVoice ? Colors.white : Colors.white70)
                                  : (_playingVoice ? kAccent : Colors.grey),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      voiceDur,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: mine ? Colors.white : null,
                      ),
                    ),
                  ],
                ),
              )
            else
              Container(
                padding: bare ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: bare
                    ? null
                    : BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        gradient: mine
                            ? const LinearGradient(colors: [kAccent, Color(0xFFE58A4D)])
                            : null,
                        color: mine ? null : Theme.of(context).colorScheme.surfaceContainerHighest,
                      ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  if (img != null)
                    Padding(
                      padding: EdgeInsets.only(bottom: m.body.isNotEmpty ? 6 : 0),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: NetImage(img, width: 210),
                      ),
                    ),
                  if (m.body.isNotEmpty)
                    Text(
                      m.body,
                      style: TextStyle(
                        fontSize: bigEmoji ? 44 : 15,
                        color: bigEmoji ? null : (mine ? Colors.white : null),
                      ),
                    ),
                ]),
              ),
            if (m.liked)
              Positioned(
                right: mine ? 8 : null,
                left: mine ? null : 8,
                bottom: -12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    color: Theme.of(context).cardColor,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Theme.of(context).dividerColor),
                  ),
                  child: const Text('❤️', style: TextStyle(fontSize: 13)),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// หน้าจอโทรด้วยเสียงและวิดีโอคอลสไตล์ Instagram
class _IgCallScreen extends StatefulWidget {
  final Profile other;
  final bool isVideo;
  const _IgCallScreen({required this.other, required this.isVideo});

  @override
  State<_IgCallScreen> createState() => _IgCallScreenState();
}

class _IgCallScreenState extends State<_IgCallScreen> {
  bool _connected = false;
  bool _muted = false;
  bool _speaker = true;
  late bool _camOn = widget.isVideo;
  int _sec = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() {
        if (!_connected && t.tick >= 2) {
          _connected = true;
        } else if (_connected) {
          _sec++;
        }
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _fmtDur() {
    final mm = (_sec ~/ 60).toString().padLeft(2, '0');
    final ss = (_sec % 60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF120B07),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // พื้นหลังสายโทร / วิดีโอคอล
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: _camOn
                    ? const [Color(0xFF2C1D14), Color(0xFF151E29), Color(0xFF0E0906)]
                    : const [Color(0xFF281209), Color(0xFF120804)],
              ),
            ),
          ),

          // กรอบกล้องของตัวเองมุมขวาบนเมื่อเปิดกล้องวิดีโอคอล
          if (_camOn)
            Positioned(
              top: 64,
              right: 16,
              child: Container(
                width: 105,
                height: 155,
                decoration: BoxDecoration(
                  color: const Color(0xFF261710),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Colors.white30, width: 1.5),
                  boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 12)],
                ),
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.videocam_rounded, color: kAccent, size: 32),
                    SizedBox(height: 6),
                    Text('กล้องของคุณ', style: TextStyle(color: Colors.white70, fontSize: 11)),
                  ],
                ),
              ),
            ),

          SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 48),
                Avatar(widget.other, radius: 52),
                const SizedBox(height: 16),
                Text(
                  widget.other.name,
                  style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                Text(
                  _connected
                      ? '${_camOn ? 'วิดีโอคอล' : 'สายสนทนาเสียง'} · ${_fmtDur()}'
                      : 'กำลังเรียกสาย @${widget.other.username}...',
                  style: const TextStyle(color: Colors.white70, fontSize: 14),
                ),
                const Spacer(),
                // แถบปุ่มควบคุมสายด้านล่างแบบ IG
                Container(
                  margin: const EdgeInsets.fromLTRB(24, 0, 24, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: Colors.white12,
                    borderRadius: BorderRadius.circular(40),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _callBtn(
                        icon: _camOn ? Icons.videocam : Icons.videocam_off,
                        active: _camOn,
                        onTap: () => setState(() => _camOn = !_camOn),
                      ),
                      _callBtn(
                        icon: _muted ? Icons.mic_off : Icons.mic,
                        active: !_muted,
                        onTap: () => setState(() => _muted = !_muted),
                      ),
                      _callBtn(
                        icon: _speaker ? Icons.volume_up : Icons.volume_off,
                        active: _speaker,
                        onTap: () => setState(() => _speaker = !_speaker),
                      ),
                      GestureDetector(
                        onTap: () => Navigator.pop(context, _connected ? (_sec < 1 ? 1 : _sec) : 0),
                        child: Container(
                          width: 56,
                          height: 56,
                          decoration: const BoxDecoration(color: Colors.redAccent, shape: BoxShape.circle),
                          child: const Icon(Icons.call_end_rounded, color: Colors.white, size: 28),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _callBtn({required IconData icon, required bool active, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: active ? Colors.white24 : Colors.black45,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: Colors.white, size: 24),
      ),
    );
  }
}
