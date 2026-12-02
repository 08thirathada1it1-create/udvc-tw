import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// หน้าสร้างโพสต์/สตอรี่ รองรับทั้งรูปภาพและวิดีโอ (ไม่เกิน 15 วินาที / 15 MB)
/// กดถ่ายหรือเลือกไฟล์ผ่านหน้ากล้อง IG พร้อมแก้ไขก่อนโพสต์
class CreatePostPage extends StatefulWidget {
  final bool initialStory;
  const CreatePostPage({super.key, this.initialStory = false});
  @override
  State<CreatePostPage> createState() => _CreatePostPageState();
}

class _CreatePostPageState extends State<CreatePostPage> {
  final caption = TextEditingController();
  Uint8List? _mediaBytes;
  bool _isVideo = false;
  late bool story = widget.initialStory;
  bool busy = false;
  bool _autoOpenedStoryCam = false;

  @override
  void initState() {
    super.initState();
    // เปิดเข้าหน้าสร้างโพสต์/สตอรี่ ให้โชว์หน้ากล้อง IG สดทันทีเหมือนไอจี (กด X เพื่อกลับมาพิมพ์ข้อความอย่างเดียวได้)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_autoOpenedStoryCam) {
        _autoOpenedStoryCam = true;
        _openIgCamera();
      }
    });
  }

  @override
  void dispose() {
    caption.dispose();
    super.dispose();
  }

  Future<void> _openIgCamera() async {
    final res = await pickMediaWithIgCamera(
      context,
      allowVideo: true,
      showCaptionInput: true,
      sendLabel: story ? 'ใช้ลงสตอรี่' : 'ใช้ไฟล์นี้',
    );
    if (res == null || !mounted) return;
    setState(() {
      _mediaBytes = res.bytes;
      _isVideo = res.isVideo;
      if (res.caption != null && res.caption!.isNotEmpty && caption.text.trim().isEmpty) {
        caption.text = res.caption!;
      }
    });
  }

  Future<void> _publish() async {
    final text = caption.text.trim();
    if (text.isEmpty && _mediaBytes == null) {
      snack(context, 'ใส่แคปชั่นหรือรูปภาพ/วิดีโออย่างน้อยหนึ่งอย่าง');
      return;
    }
    if (story && _mediaBytes == null) {
      snack(context, 'สตอรี่ต้องมีรูปภาพหรือวิดีโอ');
      return;
    }
    final s = context.read<AppState>();
    final nav = Navigator.of(context);
    setState(() => busy = true);
    final ok = await guard(
      context,
      () => s.createPost(
        caption: text,
        image: _mediaBytes,
        isVideo: _isVideo,
        story: story,
      ),
      ok: story
          ? 'ลงสตอรี่แล้ว (ครบ 24 ชม. จะลบไฟล์ออกจากระบบอัตโนมัติ)'
          : (_isVideo ? 'โพสต์วิดีโอแล้ว' : 'โพสต์แล้ว'),
    );
    if (ok) {
      nav.pop();
    } else if (mounted) {
      setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) < -500) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('สร้างใหม่'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                onPressed: busy ? null : _publish,
                child: Text(busy ? 'กำลังโพสต์…' : 'แชร์'),
              ),
            ),
          ],
        ),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Center(
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('โพสต์')),
                ButtonSegment(value: true, label: Text('สตอรี่ (24 ชม.)')),
              ],
              selected: {story},
              onSelectionChanged: (v) => setState(() => story = v.first),
            ),
          ),
          const SizedBox(height: 16),
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: _openIgCamera,
            child: AspectRatio(
              aspectRatio: 1,
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).dividerColor, width: 2),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: _mediaBytes == null
                    ? const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.camera_alt_outlined, size: 42, color: kAccent),
                            SizedBox(height: 8),
                            Text(
                              'แตะเพื่อเปิดกล้อง IG หรือเลือกจากแกลเลอรี\n(รองรับรูปภาพ และวิดีโอไม่เกิน 15 วินาที / 15 MB)',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 13),
                            ),
                          ],
                        ),
                      )
                    : _isVideo
                        ? Container(
                            color: Colors.black87,
                            alignment: Alignment.center,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(16),
                                  decoration: const BoxDecoration(color: kAccent, shape: BoxShape.circle),
                                  child: const Icon(Icons.videocam_rounded, color: Colors.white, size: 38),
                                ),
                                const SizedBox(height: 10),
                                const Text(
                                  '🎬 เลือกคลิปวิดีโอแล้ว (ไม่เกิน 15 วินาที)',
                                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'ขนาดไฟล์: ${(_mediaBytes!.length / (1024 * 1024)).toStringAsFixed(2)} MB / 15 MB\n(แตะเพื่อถ่ายใหม่หรือแก้ไข)',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                                ),
                              ],
                            ),
                          )
                        : Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.memory(_mediaBytes!, fit: BoxFit.cover),
                              Positioned(
                                right: 10,
                                bottom: 10,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: Colors.black54,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: const Text(
                                    '✨ แตะเพื่อแก้ไข/ถ่ายใหม่',
                                    style: TextStyle(color: Colors.white, fontSize: 11),
                                  ),
                                ),
                              ),
                            ],
                          ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          textField('แคปชั่น', caption, lines: 4, maxLength: 600, hint: 'เล่าเรื่องราววันนี้ หรือใส่ #UDVCTW'),
          Center(
            child: Text('ปัดซ้ายเพื่อกลับหน้า Feed',
                style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
          ),
        ]),
      ),
    );
  }
}
