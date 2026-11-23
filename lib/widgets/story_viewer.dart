import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../utils/format.dart';
import 'common.dart';
import 'item_viewer.dart';

/// การ์ดโพสต์ที่แชร์ลงสตอรี่ รองรับ 3 รูปแบบเหมือน Instagram
/// รูปแบบที่ 0 (รูปแบบที่ 1 ตามภาพตัวอย่าง): รูปขอบมน + ไอคอนมุมขวาบน + @username ด้านล่างซ้าย
/// รูปแบบที่ 1 (รูปแบบที่ 2): การ์ดโพสต์พร้อมแถบโปรไฟล์ด้านบน + รูป + แคปชันด้านล่าง
/// รูปแบบที่ 2 (รูปแบบที่ 3): กรอบใหญ่เต็มตาพร้อมป้าย @username และแคปชันซ้อนด้านล่างภาพ
class SharedPostStoryCard extends StatelessWidget {
  final Post storyOrOriginal;
  final Post? originalPost;
  final Profile originalAuthor;
  final int style;
  final VoidCallback? onTapCard;

  const SharedPostStoryCard({
    super.key,
    required this.storyOrOriginal,
    required this.originalPost,
    required this.originalAuthor,
    required this.style,
    this.onTapCard,
  });

  @override
  Widget build(BuildContext context) {
    final imgUrl = originalPost?.imageUrl ?? storyOrOriginal.imageUrl;
    final caption = originalPost?.displayCaption ?? storyOrOriginal.displayCaption;
    final uname = originalAuthor.username;

    Widget card;
    if (style % 3 == 0) {
      // รูปแบบที่ 1 (ตามภาพตัวอย่างที่ส่งมา): รูปมุมมน + ไอคอนมุมขวาบน + @username ล่างซ้าย
      card = SizedBox(
        width: 285,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Stack(
                children: [
                  if (imgUrl != null)
                    NetImage(imgUrl, width: 285, height: 350, fit: BoxFit.cover)
                  else
                    Container(
                      width: 285,
                      height: 280,
                      padding: const EdgeInsets.all(24),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF3A1C0E), Color(0xFF1F120B)],
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        caption,
                        textAlign: TextAlign.center,
                        maxLines: 6,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                    ),
                  Positioned(
                    top: 12,
                    right: 12,
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.black38,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.filter_none_rounded, color: Colors.white, size: 18),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text(
                '@$uname',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  shadows: [Shadow(blurRadius: 8, color: Colors.black87)],
                ),
              ),
            ),
          ],
        ),
      );
    } else if (style % 3 == 1) {
      // รูปแบบที่ 2: การ์ดโพสต์ไอจี มีหัวโปรไฟล์ + รูป + แคปชันในการ์ด
      card = Container(
        width: 290,
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E24),
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 20, offset: Offset(0, 8))],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Avatar(originalAuthor, radius: 14),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          originalAuthor.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                        Text('@$uname', style: const TextStyle(color: Colors.white70, fontSize: 11)),
                      ],
                    ),
                  ),
                  const Icon(Icons.filter_none_rounded, color: Colors.white70, size: 16),
                ],
              ),
            ),
            if (imgUrl != null)
              NetImage(imgUrl, width: 290, height: 270, fit: BoxFit.cover),
            if (caption.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(12),
                child: RichText(
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  text: TextSpan(
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    children: [
                      TextSpan(text: '$uname ', style: const TextStyle(fontWeight: FontWeight.bold)),
                      TextSpan(text: caption, style: const TextStyle(color: Colors.white70)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    } else {
      // รูปแบบที่ 3: การ์ดกรอบใหญ่สไตล์โพลารอยด์/มินิมอล พร้อมป้าย @username ทับมุมล่าง
      card = Container(
        width: 300,
        height: 400,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white24, width: 1.5),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 24, offset: Offset(0, 10))],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (imgUrl != null)
              NetImage(imgUrl, fit: BoxFit.cover)
            else
              Container(
                color: const Color(0xFF2B150B),
                alignment: Alignment.center,
                padding: const EdgeInsets.all(24),
                child: Text(
                  caption,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black87],
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Avatar(originalAuthor, radius: 10),
                          const SizedBox(width: 6),
                          Text(
                            '@$uname',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    if (caption.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        caption,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTapCard,
      child: card,
    );
  }
}

/// หน้าแก้ไขสตอรี่ก่อนแชร์โพสต์ (แบบ IG: แตะที่การ์ดเพื่อสลับรูปแบบ 1-3, พิมพ์ข้อความเพิ่ม, แล้วกดแชร์ลงสตอรี่)
class StoryShareEditorPage extends StatefulWidget {
  final Post post;
  const StoryShareEditorPage({super.key, required this.post});
  @override
  State<StoryShareEditorPage> createState() => _StoryShareEditorPageState();
}

class _StoryShareEditorPageState extends State<StoryShareEditorPage> {
  int style = 0;
  final textCtrl = TextEditingController();
  bool busy = false;

  @override
  void dispose() {
    textCtrl.dispose();
    super.dispose();
  }

  Future<void> _publish(AppState s) async {
    if (busy) return;
    setState(() => busy = true);
    final ok = await guard(
      context,
      () => s.shareToStory(widget.post, style: style, extraText: textCtrl.text.trim()),
      ok: 'แชร์ลงสตอรี่ของคุณแล้ว',
    );
    if (!mounted) return;
    setState(() => busy = false);
    if (ok) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final author = s.pf(widget.post.authorId);

    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: true,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF2B221E), Color(0xFF11151C), Color(0xFF1E130C)],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              // แถบบน: ปุ่มปิด + ปุ่มสลับรูปแบบ
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white, size: 28),
                      onPressed: () => Navigator.pop(context),
                    ),
                    const Spacer(),
                    InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => setState(() => style = (style + 1) % 3),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.white12,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.auto_awesome_mosaic_outlined, color: Colors.white, size: 16),
                            const SizedBox(width: 6),
                            Text(
                              'รูปแบบที่ ${style + 1}/3 (แตะที่รูปเพื่อเปลี่ยน)',
                              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // พื้นที่แสดงการ์ดโพสต์ตรงกลาง แตะเพื่อเปลี่ยนรูปแบบ
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SharedPostStoryCard(
                          storyOrOriginal: widget.post,
                          originalPost: widget.post,
                          originalAuthor: author,
                          style: style,
                          onTapCard: () => setState(() => style = (style + 1) % 3),
                        ),
                        if (textCtrl.text.trim().isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Text(
                            textCtrl.text.trim(),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              shadows: [Shadow(blurRadius: 8, color: Colors.black)],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              // แถบล่าง: ช่องพิมพ์ข้อความ "เขียนอะไรสักหน่อย..." + ปุ่มแชร์ลงสตอรี่
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: textCtrl,
                        onChanged: (_) => setState(() {}),
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                        decoration: InputDecoration(
                          hintText: 'เขียนอะไรสักหน่อย...',
                          hintStyle: const TextStyle(color: Colors.white54),
                          filled: true,
                          fillColor: Colors.white12,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: kAccent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                      ),
                      onPressed: busy ? null : () => _publish(s),
                      icon: Avatar(s.me!, radius: 11),
                      label: Text(busy ? 'กำลังแชร์...' : 'สตอรี่ของคุณ'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// ดูสตอรี่เต็มจอแบบ IG: แตะขวา = ถัดไป, แตะซ้าย = ย้อนกลับ, กดค้าง = หยุดชั่วคราว
/// ถ้าเป็นสตอรี่ที่แชร์โพสต์มา แตะที่โพสต์จะขึ้นปุ่ม "ดูโพสต์" เพื่อเปิดไปยังโพสต์ต้นฉบับ
class StoryViewerPage extends StatefulWidget {
  final List<List<Post>> groups; // หนึ่งกลุ่มต่อหนึ่งบัญชี
  final int start;
  const StoryViewerPage({super.key, required this.groups, this.start = 0});
  @override
  State<StoryViewerPage> createState() => _StoryViewerPageState();
}

class _StoryViewerPageState extends State<StoryViewerPage> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  late int g;
  int i = 0;
  bool _showViewPostTooltip = false;

  @override
  void initState() {
    super.initState();
    g = widget.start < 0 ? 0 : widget.start;
    _c = AnimationController(vsync: this, duration: const Duration(seconds: 15))
      ..addStatusListener((st) {
        if (st == AnimationStatus.completed) _next();
      })
      ..forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _restart() {
    _showViewPostTooltip = false;
    _c
      ..reset()
      ..forward();
  }

  void _next() {
    if (i + 1 < widget.groups[g].length) {
      setState(() => i++);
    } else if (g + 1 < widget.groups.length) {
      setState(() {
        g++;
        i = 0;
      });
    } else {
      Navigator.pop(context);
      return;
    }
    _restart();
  }

  void _prev() {
    if (i > 0) {
      setState(() => i--);
    } else if (g > 0) {
      setState(() {
        g--;
        i = widget.groups[g].length - 1;
      });
    }
    _restart();
  }

  Future<void> _deleteCurrent(AppState s, Post post) async {
    _c.stop();
    final ok = await confirmDelete(context, title: 'ลบสตอรี่นี้?');
    if (!mounted) return;
    if (!ok) {
      _c.forward();
      return;
    }
    final deleted = await guard(context, () => s.deletePost(post.id), ok: 'ลบสตอรี่แล้ว');
    if (!mounted) return;
    if (deleted) {
      widget.groups[g].removeAt(i);
      if (widget.groups[g].isEmpty) {
        widget.groups.removeAt(g);
        if (widget.groups.isEmpty) {
          Navigator.pop(context);
          return;
        }
        if (g >= widget.groups.length) g = widget.groups.length - 1;
        i = 0;
      } else if (i >= widget.groups[g].length) {
        i = widget.groups[g].length - 1;
      }
      setState(() {});
      _restart();
    } else {
      _c.forward();
    }
  }

  void _onTapSharedCard() {
    _c.stop();
    setState(() => _showViewPostTooltip = true);
  }

  Future<void> _openOriginalPost(AppState s, Post storyPost) async {
    _c.stop();
    setState(() => _showViewPostTooltip = false);
    final origId = storyPost.sharedPostId;
    final orig = origId != null ? s.postById(origId) : null;
    if (orig == null) {
      snack(context, 'ไม่พบโพสต์ต้นฉบับ (อาจถูกลบไปแล้ว)');
      _c.forward();
      return;
    }
    await showItemViewer(context, post: orig);
    if (mounted) _c.forward();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final list = widget.groups[g];
    final post = list[i];
    final user = s.pf(post.authorId);
    final canDelete = post.authorId == s.me!.id || s.isAdmin;

    // บันทึกว่าดูสตอรี่นี้แล้ว เพื่อให้ขอบโปรไฟล์ในหน้า Feed เปลี่ยนเป็นสีเทาแบบ IG
    if (!s.isStorySeen(post.id)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) s.markStorySeen(post.id);
      });
    }

    final isShared = post.isSharedPostStory;
    final origPost = isShared && post.sharedPostId != null ? s.postById(post.sharedPostId!) : null;
    final origAuthor = origPost != null ? s.pf(origPost.authorId) : user;
    final extraCaption = post.displayCaption;

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTapUp: (d) {
          if (_showViewPostTooltip) {
            setState(() => _showViewPostTooltip = false);
            _c.forward();
            return;
          }
          final w = MediaQuery.of(context).size.width;
          d.globalPosition.dx < w * .35 ? _prev() : _next();
        },
        onLongPressStart: (_) => _c.stop(),
        onLongPressEnd: (_) {
          if (!_showViewPostTooltip) _c.forward();
        },
        child: Stack(fit: StackFit.expand, children: [
          if (isShared)
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF2B221E), Color(0xFF11151C), Color(0xFF1E130C)],
                ),
              ),
              child: Center(
                child: Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.none,
                  children: [
                    SharedPostStoryCard(
                      storyOrOriginal: post,
                      originalPost: origPost,
                      originalAuthor: origAuthor,
                      style: post.sharedPostStyle,
                      onTapCard: _onTapSharedCard,
                    ),
                    if (_showViewPostTooltip)
                      Positioned(
                        child: GestureDetector(
                          onTap: () => _openOriginalPost(s, post),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                            decoration: BoxDecoration(
                              color: Colors.black87,
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(color: Colors.white38),
                              boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 12)],
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'ดูโพสต์',
                                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                                ),
                                SizedBox(width: 4),
                                Icon(Icons.chevron_right, color: Colors.white, size: 18),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            )
          else if (post.imageUrl != null)
            NetImage(post.imageUrl!, fit: BoxFit.contain)
          else
            const SizedBox.shrink(),
          SafeArea(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                child: AnimatedBuilder(
                  animation: _c,
                  builder: (_, __) => Row(children: [
                    for (int k = 0; k < list.length; k++)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: LinearProgressIndicator(
                            value: k < i ? 1 : (k == i ? _c.value : 0),
                            minHeight: 3,
                            backgroundColor: Colors.white24,
                            valueColor: const AlwaysStoppedAnimation(Colors.white),
                          ),
                        ),
                      ),
                  ]),
                ),
              ),
              ListTile(
                leading: Avatar(user),
                title: Text(user.username, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                subtitle: Text(ago(post.createdAt), style: const TextStyle(color: Colors.white70)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (canDelete)
                      IconButton(
                        icon: const Icon(Icons.delete_outline, color: Colors.white),
                        tooltip: 'ลบสตอรี่',
                        onPressed: () => _deleteCurrent(s, post),
                      ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              if (extraCaption.isNotEmpty)
                Container(
                  width: double.infinity,
                  color: Colors.black45,
                  padding: const EdgeInsets.all(16),
                  child: Text(extraCaption, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}
