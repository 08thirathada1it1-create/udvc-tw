import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image_picker/image_picker.dart';

import '../theme.dart';
import 'common.dart';

/// หน้ากล้องสไตล์ Instagram (ตรงตามภาพตัวอย่าง) + หน้าแก้ไขรูป/วิดีโอก่อนส่งหรือโพสต์
class IgCameraPage extends StatefulWidget {
  final bool allowVideo;
  final bool showCaptionInput;
  final String sendLabel;

  const IgCameraPage({
    super.key,
    this.allowVideo = true,
    this.showCaptionInput = false,
    this.sendLabel = 'ส่ง',
  });

  @override
  State<IgCameraPage> createState() => _IgCameraPageState();
}

class _OverlayItem {
  String text;
  Color color;
  bool hasBg;
  Offset pos;
  double scale;
  _OverlayItem({
    required this.text,
    this.color = Colors.white,
    this.hasBg = true,
    this.pos = const Offset(110, 180),
    this.scale = 1.0,
  });
}

class _DrawStroke {
  final List<Offset> points;
  final Color color;
  _DrawStroke(this.points, this.color);
}

class _IgCameraPageState extends State<IgCameraPage> with WidgetsBindingObserver {
  // กล้องสด (Live Camera) แบบ Instagram
  List<CameraDescription> _cameras = [];
  CameraController? _camCtrl;
  int _camIdx = 0;
  bool _camInitializing = true;
  String? _camError;
  bool _isRecording = false;
  int _recordSec = 0;
  Timer? _recordTimer;

  // โหมดด้านซ้าย: 'normal', 'aa', 'boomerang', 'layout'
  String _camTool = 'normal';
  bool _videoMode = false;
  bool _moreToolsOpen = false;
  bool _flashOn = false;
  int _aaBgIdx = 0;

  // ข้อมูลไฟล์หลังถ่ายหรือเลือกจากแกลเลอรี (เมื่อมีค่า จะเข้าสู่หน้าแก้ไขก่อนส่ง)
  Uint8List? _capturedBytes;
  bool _isVideo = false;
  bool _editingAaCanvas = false;

  // เครื่องมือในหน้าแก้ไขรูป/วิดีโอก่อนส่ง
  final GlobalKey _repaintKey = GlobalKey();
  final TextEditingController _captionCtrl = TextEditingController();
  int _filterIdx = 0;
  bool _drawingMode = false;
  Color _drawColor = Colors.white;
  final List<_DrawStroke> _strokes = [];
  final List<_OverlayItem> _overlays = [];
  bool _saving = false;

  static const List<List<Color>> _aaGradients = [
    [Color(0xFFD85A32), Color(0xFF4A1C0B)],
    [Color(0xFF833AB4), Color(0xFFFD1D1D), Color(0xFFFCB045)],
    [Color(0xFF0F2027), Color(0xFF203A43), Color(0xFF2C5364)],
    [Color(0xFF1D4350), Color(0xFFA43931)],
  ];

  static const List<String> _filterNames = ['ปกติ', 'Warm', 'Cool', 'Vintage', 'B&W', 'Vivid'];

  static const List<Color> _palette = [
    Colors.white,
    Color(0xFFD85A32),
    Colors.amber,
    Colors.greenAccent,
    Colors.lightBlueAccent,
    Colors.pinkAccent,
    Colors.black,
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initLiveCamera();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _camCtrl;
    if (c == null || !c.value.isInitialized) return;
    if (state == AppLifecycleState.inactive) {
      c.dispose();
    } else if (state == AppLifecycleState.resumed) {
      _startCameraController(_cameras[_camIdx]);
    }
  }

  Future<void> _initLiveCamera() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _camInitializing = false;
            _camError = 'ไม่พบกล้องในอุปกรณ์นี้';
          });
        }
        return;
      }
      await _startCameraController(_cameras[_camIdx]);
    } catch (e) {
      if (mounted) {
        setState(() {
          _camInitializing = false;
          _camError = 'กรุณาอนุญาตการใช้งานกล้องและไมโครโฟน';
        });
      }
    }
  }

  Future<void> _startCameraController(CameraDescription desc) async {
    final old = _camCtrl;
    _camCtrl = null;
    await old?.dispose();
    final ctrl = CameraController(
      desc,
      ResolutionPreset.high,
      enableAudio: widget.allowVideo,
    );
    _camCtrl = ctrl;
    try {
      await ctrl.initialize();
      await ctrl.setFlashMode(_flashOn ? FlashMode.torch : FlashMode.off);
      if (mounted) {
        setState(() {
          _camInitializing = false;
          _camError = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _camInitializing = false;
          _camError = 'ไม่สามารถเปิดกล้องได้: $e';
        });
      }
    }
  }

  Future<void> _switchLiveCamera() async {
    if (_cameras.length < 2) {
      snack(context, 'อุปกรณ์นี้มีกล้องเพียงตัวเดียว');
      return;
    }
    _camIdx = (_camIdx + 1) % _cameras.length;
    setState(() => _camInitializing = true);
    await _startCameraController(_cameras[_camIdx]);
  }

  Future<void> _toggleFlash() async {
    final next = !_flashOn;
    setState(() => _flashOn = next);
    try {
      await _camCtrl?.setFlashMode(next ? FlashMode.torch : FlashMode.off);
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _recordTimer?.cancel();
    _camCtrl?.dispose();
    _captionCtrl.dispose();
    super.dispose();
  }

  ColorFilter? _currentFilter() {
    switch (_filterIdx % _filterNames.length) {
      case 1: // Warm
        return const ColorFilter.matrix([
          1.15, 0, 0, 0, 10,
          0, 1.02, 0, 0, 5,
          0, 0, 0.85, 0, 0,
          0, 0, 0, 1, 0,
        ]);
      case 2: // Cool
        return const ColorFilter.matrix([
          0.9, 0, 0, 0, 0,
          0, 1.0, 0, 0, 5,
          0, 0, 1.2, 0, 15,
          0, 0, 0, 1, 0,
        ]);
      case 3: // Vintage
        return const ColorFilter.matrix([
          0.393, 0.769, 0.189, 0, 0,
          0.349, 0.686, 0.168, 0, 0,
          0.272, 0.534, 0.131, 0, 0,
          0, 0, 0, 1, 0,
        ]);
      case 4: // B&W
        return const ColorFilter.matrix([
          0.33, 0.59, 0.11, 0, 0,
          0.33, 0.59, 0.11, 0, 0,
          0.33, 0.59, 0.11, 0, 0,
          0, 0, 0, 1, 0,
        ]);
      case 5: // Vivid
        return const ColorFilter.matrix([
          1.25, -0.1, -0.1, 0, 0,
          -0.1, 1.25, -0.1, 0, 0,
          -0.1, -0.1, 1.25, 0, 0,
          0, 0, 0, 1, 0,
        ]);
      default:
        return null;
    }
  }

  Future<void> _takePhoto({ImageSource source = ImageSource.camera}) async {
    try {
      if (source == ImageSource.camera && _camCtrl != null && _camCtrl!.value.isInitialized) {
        final f = await _camCtrl!.takePicture();
        final b = await f.readAsBytes();
        if (!mounted) return;
        setState(() {
          _capturedBytes = b;
          _isVideo = false;
          _editingAaCanvas = false;
          _strokes.clear();
          _overlays.clear();
          _filterIdx = 0;
        });
        return;
      }
      final f = await ImagePicker().pickImage(source: source, maxWidth: 1200, imageQuality: 85);
      if (f == null || !mounted) return;
      final b = await f.readAsBytes();
      if (!mounted) return;
      setState(() {
        _capturedBytes = b;
        _isVideo = false;
        _editingAaCanvas = false;
        _strokes.clear();
        _overlays.clear();
        _filterIdx = 0;
      });
    } catch (e) {
      if (mounted) snack(context, 'ไม่สามารถถ่ายรูปได้: $e');
    }
  }

  Future<void> _startHoldVideoRecording() async {
    if (!widget.allowVideo || _isRecording) return;
    final c = _camCtrl;
    if (c == null || !c.value.isInitialized) {
      await _recordOrPickVideo(source: ImageSource.camera);
      return;
    }
    try {
      await c.startVideoRecording();
      _recordTimer?.cancel();
      setState(() {
        _isRecording = true;
        _recordSec = 0;
      });
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) return;
        setState(() => _recordSec++);
        if (_recordSec >= 15) {
          _stopHoldVideoRecording();
        }
      });
    } catch (e) {
      if (mounted) snack(context, 'ไม่สามารถเริ่มอัดวิดีโอได้: $e');
    }
  }

  Future<void> _stopHoldVideoRecording() async {
    if (!_isRecording) return;
    _recordTimer?.cancel();
    setState(() {
      _isRecording = false;
      _recordSec = 0;
    });
    final c = _camCtrl;
    if (c == null || !c.value.isRecordingVideo) return;
    try {
      final f = await c.stopVideoRecording();
      final b = await f.readAsBytes();
      if (!mounted) return;
      if (b.length > kMaxVideoBytes) {
        snack(context, 'ไฟล์วิดีโอมีขนาด ${(b.length / (1024 * 1024)).toStringAsFixed(1)} MB (เกิน 15 MB)');
        return;
      }
      setState(() {
        _capturedBytes = b;
        _isVideo = true;
        _editingAaCanvas = false;
        _strokes.clear();
        _overlays.clear();
      });
    } catch (e) {
      if (mounted) snack(context, 'ไม่สามารถบันทึกวิดีโอได้: $e');
    }
  }

  Future<void> _recordOrPickVideo({ImageSource source = ImageSource.camera}) async {
    if (!widget.allowVideo) {
      await _takePhoto(source: source);
      return;
    }
    try {
      final f = await ImagePicker().pickVideo(
        source: source,
        maxDuration: kMaxVideoDuration,
      );
      if (f == null || !mounted) return;
      final b = await f.readAsBytes();
      if (!mounted) return;
      if (b.length > kMaxVideoBytes) {
        snack(context, 'ไฟล์วิดีโอมีขนาด ${(b.length / (1024 * 1024)).toStringAsFixed(1)} MB (เกิน 15 MB กรุณาเลือกคลิปสั้นไม่เกิน 15 วินาที)');
        return;
      }
      setState(() {
        _capturedBytes = b;
        _isVideo = true;
        _editingAaCanvas = false;
        _strokes.clear();
        _overlays.clear();
      });
    } catch (e) {
      if (mounted) snack(context, 'ไม่สามารถถ่าย/เลือกวิดีโอได้: $e');
    }
  }

  void _startAaCanvasEditor() {
    setState(() {
      _capturedBytes = null;
      _isVideo = false;
      _editingAaCanvas = true;
      _strokes.clear();
      _overlays.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _promptAddText());
  }

  Future<void> _openGallerySheet() async {
    if (!widget.allowVideo) {
      await _takePhoto(source: ImageSource.gallery);
      return;
    }
    final mode = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 8),
              decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4)),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined, color: Colors.white),
              title: const Text('เลือกรูปภาพจากแกลเลอรี', style: TextStyle(color: Colors.white)),
              subtitle: const Text('ปรับแต่งฟิลเตอร์ ข้อความ และวาดเส้นก่อนส่ง', style: TextStyle(color: Colors.white54, fontSize: 12)),
              onTap: () => Navigator.pop(ctx, 'photo'),
            ),
            ListTile(
              leading: const Icon(Icons.video_library_outlined, color: kAccent),
              title: const Text('เลือกวิดีโอจากแกลเลอรี (ไม่เกิน 15 วินาที)', style: TextStyle(color: Colors.white)),
              subtitle: const Text('ขนาดไฟล์สูงสุดไม่เกิน 15 MB', style: TextStyle(color: Colors.white54, fontSize: 12)),
              onTap: () => Navigator.pop(ctx, 'video'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (mode == 'photo') {
      await _takePhoto(source: ImageSource.gallery);
    } else if (mode == 'video') {
      await _recordOrPickVideo(source: ImageSource.gallery);
    }
  }

  Future<void> _promptAddText() async {
    final ctrl = TextEditingController();
    Color chosenColor = Colors.white;
    bool bgPill = true;

    final item = await showDialog<_OverlayItem>(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('ยกเลิก', style: TextStyle(color: Colors.white70)),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: Icon(bgPill ? Icons.text_fields : Icons.title, color: Colors.white),
                        tooltip: 'พื้นหลังข้อความ',
                        onPressed: () => setD(() => bgPill = !bgPill),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: kAccent),
                        onPressed: () {
                          if (ctrl.text.trim().isEmpty) {
                            Navigator.pop(ctx);
                            return;
                          }
                          Navigator.pop(
                            ctx,
                            _OverlayItem(text: ctrl.text.trim(), color: chosenColor, hasBg: bgPill),
                          );
                        },
                        child: const Text('เสร็จ'),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: TextField(
                        controller: ctrl,
                        autofocus: true,
                        textAlign: TextAlign.center,
                        maxLines: 3,
                        style: TextStyle(
                          color: chosenColor,
                          fontSize: 26,
                          fontWeight: FontWeight.bold,
                        ),
                        decoration: const InputDecoration(
                          hintText: 'พิมพ์ข้อความ...',
                          hintStyle: TextStyle(color: Colors.white38, fontSize: 26),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  height: 52,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      for (final c in _palette)
                        GestureDetector(
                          onTap: () => setD(() => chosenColor = c),
                          child: Container(
                            width: 34,
                            height: 34,
                            margin: const EdgeInsets.symmetric(horizontal: 6),
                            decoration: BoxDecoration(
                              color: c,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: chosenColor == c ? kAccent : Colors.white54,
                                width: chosenColor == c ? 3 : 1.5,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
    if (item != null && mounted) {
      setState(() => _overlays.add(item));
    }
  }

  Future<void> _promptAddSticker() async {
    const emojis = ['🔥', '❤️', '✨', '👍', '🎉', '📚', '🧋', '😎', '💯', '🚀', '💬', '🌟'];
    final chosen = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('เลือกสติกเกอร์ (ลากวางบนภาพได้)',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 16,
                runSpacing: 12,
                children: [
                  for (final e in emojis)
                    InkWell(
                      onTap: () => Navigator.pop(ctx, e),
                      child: Text(e, style: const TextStyle(fontSize: 34)),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (chosen != null && mounted) {
      setState(() {
        _overlays.add(_OverlayItem(text: chosen, hasBg: false, scale: 1.5, pos: const Offset(140, 200)));
      });
    }
  }

  Future<void> _finishEditingAndReturn() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      Uint8List outBytes;
      if (_isVideo && _capturedBytes != null) {
        outBytes = _capturedBytes!;
      } else {
        // รวมภาพ + ฟิลเตอร์ + ข้อความ Aa + เส้นวาด ออกมาเป็นไฟล์รูปภาพจริง
        final boundary = _repaintKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
        if (boundary != null) {
          final ui.Image img = await boundary.toImage(pixelRatio: 2.0);
          final ByteData? byteData = await img.toByteData(format: ui.ImageByteFormat.png);
          outBytes = byteData != null ? byteData.buffer.asUint8List() : (_capturedBytes ?? Uint8List(0));
        } else {
          outBytes = _capturedBytes ?? Uint8List(0);
        }
      }
      if (!mounted) return;
      String cap = _captionCtrl.text.trim();
      if (_isVideo && _overlays.isNotEmpty) {
        final overlayTxt = _overlays.map((o) => o.text).join(' ');
        cap = cap.isEmpty ? overlayTxt : '$cap ($overlayTxt)';
      }
      Navigator.pop(
        context,
        PickedMedia(
          bytes: outBytes,
          isVideo: _isVideo,
          ext: _isVideo ? 'mp4' : 'jpg',
          caption: cap,
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        snack(context, 'เกิดข้อผิดพลาดในการบันทึกรูป: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final inEditor = _capturedBytes != null || _editingAaCanvas;
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: inEditor ? _buildEditorView() : _buildCameraViewfinder(),
      ),
    );
  }

  // ============================================================
  // 1. หน้ากล้อง IG (ตรงตามรูปที่ผู้ใช้ส่งมา: X มุมบนซ้าย, Aa / ∞ / ⊞ / ⌄ ด้านซ้าย, ปุ่มชัตเตอร์วงกลมขาวด้านล่าง, ไอคอนแกลเลอรีมุมซ้ายล่าง)
  // ============================================================
  Widget _buildCameraViewfinder() {
    final isBoomerangOrVideo = _videoMode || _camTool == 'boomerang' || _isRecording;
    final camReady = _camCtrl != null && _camCtrl!.value.isInitialized;
    return Stack(
      fit: StackFit.expand,
      children: [
        // ภาพกล้องสดเต็มจอทันทีเมื่อเข้าหน้ากล้อง (หรือโหมด Aa / Layout)
        GestureDetector(
          onTap: () {
            if (_camTool == 'aa') {
              setState(() => _aaBgIdx = (_aaBgIdx + 1) % _aaGradients.length);
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            decoration: BoxDecoration(
              color: Colors.black,
              gradient: _camTool == 'aa'
                  ? LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: _aaGradients[_aaBgIdx % _aaGradients.length],
                    )
                  : null,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_camTool != 'aa' && camReady)
                  FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: _camCtrl!.value.previewSize?.height ?? 720,
                      height: _camCtrl!.value.previewSize?.width ?? 1280,
                      child: CameraPreview(_camCtrl!),
                    ),
                  )
                else if (_camTool != 'aa' && _camInitializing)
                  const Center(child: CircularProgressIndicator(color: kAccent))
                else if (_camTool != 'aa' && _camError != null)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.videocam_off_outlined, color: Colors.white54, size: 48),
                          const SizedBox(height: 10),
                          Text(
                            _camError!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70, fontSize: 13),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton(
                            onPressed: _initLiveCamera,
                            child: const Text('ลองเปิดกล้องอีกครั้ง', style: TextStyle(color: Colors.white)),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_camTool == 'layout')
                  // เส้นแบ่งช่องโหมด Layout เหมือน IG
                  Column(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: Colors.white24, width: 0.8)))),
                            Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: Colors.white24, width: 0.8)))),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Row(
                          children: [
                            Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: Colors.white24, width: 0.8)))),
                            Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: Colors.white24, width: 0.8)))),
                          ],
                        ),
                      ),
                    ],
                  ),
                if (_camTool == 'aa')
                  const Center(
                    child: Text(
                      'แตะปุ่มชัตเตอร์เพื่อพิมพ์ข้อความ\n(แตะพื้นหลังเพื่อเปลี่ยนสี)',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white70, fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                  ),
                if (_isRecording)
                  Positioned(
                    top: 18,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.redAccent,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          '● กำลังอัดวิดีโอ ${_recordSec}s / 15s',
                          style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  )
                else if (isBoomerangOrVideo)
                  Positioned(
                    top: 18,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Text(
                          '🎬 โหมดวิดีโอ (สูงสุด 15 วินาที / 15 MB)',
                          style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),

        // มุมบนซ้าย: ปุ่มกากบาท X
        Positioned(
          top: 10,
          left: 10,
          child: IconButton(
            icon: const Icon(Icons.close, color: Colors.white, size: 32),
            onPressed: () => Navigator.pop(context),
          ),
        ),

        // มุมบนขวา: ปุ่มแฟลช / สลับโหมดรูป-วิดีโอ
        if (widget.allowVideo)
          Positioned(
            top: 14,
            right: 14,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: Icon(_flashOn ? Icons.flash_on : Icons.flash_off, color: Colors.white, size: 24),
                  onPressed: _toggleFlash,
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => setState(() => _videoMode = !_videoMode),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: isBoomerangOrVideo ? kAccent : Colors.white12,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.white30),
                    ),
                    child: Text(
                      isBoomerangOrVideo ? '🎥 วิดีโอ 15s' : '📷 รูปภาพ',
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          ),

        // แถบเครื่องมือแนวตั้งด้านซ้าย (Aa, ∞, ⊞ Layout, ⌄) ตามรูปที่ส่งมาเป๊ะ
        Positioned(
          left: 16,
          top: 0,
          bottom: 80,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 1. Aa
                _leftToolButton(
                  active: _camTool == 'aa',
                  onTap: () => setState(() => _camTool = _camTool == 'aa' ? 'normal' : 'aa'),
                  child: const Text(
                    'Aa',
                    style: TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 22),
                // 2. ∞ (Boomerang / Video 15s)
                if (widget.allowVideo) ...[
                  _leftToolButton(
                    active: _camTool == 'boomerang',
                    onTap: () => setState(() {
                      _camTool = _camTool == 'boomerang' ? 'normal' : 'boomerang';
                      _videoMode = _camTool == 'boomerang';
                    }),
                    child: const Icon(Icons.all_inclusive, color: Colors.white, size: 28),
                  ),
                  const SizedBox(height: 22),
                ],
                // 3. ⊞ (Layout icon ตรงตามรูป)
                _leftToolButton(
                  active: _camTool == 'layout',
                  onTap: () => setState(() => _camTool = _camTool == 'layout' ? 'normal' : 'layout'),
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.white, width: 2),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Container(
                            decoration: const BoxDecoration(
                              border: Border(right: BorderSide(color: Colors.white, width: 1.8)),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Column(
                            children: [
                              Expanded(
                                child: Container(
                                  decoration: const BoxDecoration(
                                    border: Border(bottom: BorderSide(color: Colors.white, width: 1.8)),
                                  ),
                                ),
                              ),
                              const Expanded(child: SizedBox()),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                // 4. ⌄ (Expand arrow)
                _leftToolButton(
                  active: _moreToolsOpen,
                  onTap: () => setState(() => _moreToolsOpen = !_moreToolsOpen),
                  child: Icon(
                    _moreToolsOpen ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                    color: Colors.white,
                    size: 30,
                  ),
                ),
                if (_moreToolsOpen && widget.allowVideo) ...[
                  const SizedBox(height: 16),
                  _leftToolButton(
                    active: _videoMode,
                    onTap: () => setState(() => _videoMode = !_videoMode),
                    child: const Icon(Icons.videocam_outlined, color: Colors.white, size: 26),
                  ),
                ],
              ],
            ),
          ),
        ),

        // ปุ่มชัตเตอร์วงกลมสีขาวตรงกลางล่าง (แตะ = ถ่ายรูป / กดค้างหรือโหมดวิดีโอ = ถ่ายวิดีโอ 15s)
        Positioned(
          left: 0,
          right: 0,
          bottom: 72,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                onTap: () {
                  if (_camTool == 'aa') {
                    _startAaCanvasEditor();
                  } else if (_isRecording) {
                    _stopHoldVideoRecording();
                  } else if (isBoomerangOrVideo) {
                    _startHoldVideoRecording();
                  } else {
                    _takePhoto(source: ImageSource.camera);
                  }
                },
                onLongPressStart: widget.allowVideo ? (_) => _startHoldVideoRecording() : null,
                onLongPressEnd: widget.allowVideo ? (_) => _stopHoldVideoRecording() : null,
                child: Container(
                  width: 82,
                  height: 82,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _isRecording ? Colors.redAccent : (isBoomerangOrVideo ? kAccent : Colors.white),
                      width: _isRecording ? 6 : 4.5,
                    ),
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      color: _isRecording ? Colors.redAccent : (isBoomerangOrVideo ? Colors.redAccent : Colors.white),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        // แถบล่างสุด: ไอคอนแกลเลอรีมุมซ้ายล่าง (ตรงตามภาพตัวอย่าง)
        Positioned(
          left: 22,
          right: 22,
          bottom: 16,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              GestureDetector(
                onTap: _openGallerySheet,
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.photo_size_select_actual_rounded, color: Colors.black, size: 24),
                ),
              ),
              if (widget.allowVideo)
                Text(
                  isBoomerangOrVideo ? 'แตะชัตเตอร์เพื่อถ่ายวิดีโอ (15s)' : 'แตะ = ถ่ายรูป · กดค้าง = วิดีโอ 15s',
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
              IconButton(
                icon: const Icon(Icons.cameraswitch_outlined, color: Colors.white70, size: 24),
                onPressed: _switchLiveCamera,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _leftToolButton({required Widget child, required VoidCallback onTap, bool active = false}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: active ? Colors.white24 : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: child,
      ),
    );
  }

  // ============================================================
  // 2. หน้าแก้ไขรูป/วิดีโอก่อนส่ง (เหมือน IG: Aa ใส่ข้อความ, ฟิลเตอร์สี, สติกเกอร์, วาดเส้น, แคปชั่น แล้วค่อยกดส่ง/โพสต์)
  // ============================================================
  Widget _buildEditorView() {
    final filter = _currentFilter();
    return Column(
      children: [
        // แถบเครื่องมือด้านบนของหน้าแก้ไขรูป/วิดีโอ
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back_ios_new, color: Colors.white, size: 22),
                tooltip: 'กลับไปหน้ากล้อง',
                onPressed: () => setState(() {
                  _capturedBytes = null;
                  _editingAaCanvas = false;
                  _drawingMode = false;
                }),
              ),
              const Spacer(),
              // ปุ่ม Aa เพิ่มข้อความบนภาพ
              _editorTopIcon(
                label: 'Aa',
                active: false,
                onTap: _promptAddText,
              ),
              // ปุ่มสลับฟิลเตอร์สี
              if (!_isVideo)
                _editorTopIcon(
                  icon: Icons.auto_awesome,
                  tooltip: 'ฟิลเตอร์: ${_filterNames[_filterIdx % _filterNames.length]}',
                  active: _filterIdx % _filterNames.length != 0,
                  onTap: () => setState(() => _filterIdx = (_filterIdx + 1) % _filterNames.length),
                ),
              // ปุ่มเพิ่มสติกเกอร์
              _editorTopIcon(
                icon: Icons.emoji_emotions_outlined,
                tooltip: 'สติกเกอร์',
                active: false,
                onTap: _promptAddSticker,
              ),
              // ปุ่มวาดเส้น
              if (!_isVideo)
                _editorTopIcon(
                  icon: Icons.brush_outlined,
                  tooltip: 'วาดเส้น',
                  active: _drawingMode,
                  onTap: () => setState(() => _drawingMode = !_drawingMode),
                ),
              if (_strokes.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.undo, color: Colors.white),
                  tooltip: 'ย้อนกลับเส้นที่วาด',
                  onPressed: () => setState(() => _strokes.removeLast()),
                ),
            ],
          ),
        ),

        // แถบเลือกสีปากกาวาดเส้นเมื่อเปิดโหมดวาด
        if (_drawingMode)
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final c in _palette)
                  GestureDetector(
                    onTap: () => setState(() => _drawColor = c),
                    child: Container(
                      width: 28,
                      height: 28,
                      margin: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _drawColor == c ? kAccent : Colors.white54,
                          width: _drawColor == c ? 2.5 : 1,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

        // พื้นที่แสดงรูปภาพหรือวิดีโอที่กำลังแก้ไข
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: RepaintBoundary(
                key: _repaintKey,
                child: GestureDetector(
                  onPanStart: _drawingMode
                      ? (d) => setState(() => _strokes.add(_DrawStroke([d.localPosition], _drawColor)))
                      : null,
                  onPanUpdate: _drawingMode
                      ? (d) => setState(() => _strokes.last.points.add(d.localPosition))
                      : null,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (_isVideo && _capturedBytes != null)
                        Container(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFF2C1910), Color(0xFF121820)],
                            ),
                          ),
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(18),
                                  decoration: const BoxDecoration(color: kAccent, shape: BoxShape.circle),
                                  child: const Icon(Icons.videocam_rounded, color: Colors.white, size: 42),
                                ),
                                const SizedBox(height: 12),
                                const Text(
                                  'คลิปวิดีโอพร้อมส่ง (ไม่เกิน 15 วินาที)',
                                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'ขนาดไฟล์: ${(_capturedBytes!.length / (1024 * 1024)).toStringAsFixed(2)} MB / 15 MB',
                                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                        )
                      else if (_capturedBytes != null)
                        filter != null
                            ? ColorFiltered(
                                colorFilter: filter,
                                child: Image.memory(_capturedBytes!, fit: BoxFit.cover),
                              )
                            : Image.memory(_capturedBytes!, fit: BoxFit.cover)
                      else
                        Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: _aaGradients[_aaBgIdx % _aaGradients.length],
                            ),
                          ),
                        ),

                      // เส้นที่วาดบนภาพ
                      if (_strokes.isNotEmpty)
                        CustomPaint(
                          painter: _StrokePainter(_strokes),
                          size: Size.infinite,
                        ),

                      // ข้อความ Aa และสติกเกอร์ที่ลากย้ายตำแหน่งได้
                      for (int idx = 0; idx < _overlays.length; idx++)
                        Positioned(
                          left: _overlays[idx].pos.dx,
                          top: _overlays[idx].pos.dy,
                          child: GestureDetector(
                            onPanUpdate: (d) {
                              setState(() {
                                _overlays[idx].pos += d.delta;
                              });
                            },
                            onLongPress: () {
                              setState(() => _overlays.removeAt(idx));
                              snack(context, 'ลบข้อความ/สติกเกอร์แล้ว');
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              decoration: _overlays[idx].hasBg
                                  ? BoxDecoration(
                                      color: Colors.black54,
                                      borderRadius: BorderRadius.circular(12),
                                    )
                                  : null,
                              child: Text(
                                _overlays[idx].text,
                                style: TextStyle(
                                  color: _overlays[idx].color,
                                  fontSize: 22 * _overlays[idx].scale,
                                  fontWeight: FontWeight.bold,
                                  shadows: _overlays[idx].hasBg
                                      ? null
                                      : const [Shadow(blurRadius: 8, color: Colors.black87)],
                                ),
                              ),
                            ),
                          ),
                        ),

                      // ป้ายบอกฟิลเตอร์ปัจจุบัน
                      if (!_isVideo && _filterIdx % _filterNames.length != 0)
                        Positioned(
                          bottom: 12,
                          left: 12,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                              'ฟิลเตอร์: ${_filterNames[_filterIdx % _filterNames.length]}',
                              style: const TextStyle(color: Colors.white, fontSize: 11),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),

        // แถบล่างของหน้าแก้ไข: ช่องพิมพ์แคปชั่น (ถ้ามี) + ปุ่มส่ง/แชร์
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
          child: Row(
            children: [
              if (widget.showCaptionInput)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: TextField(
                      controller: _captionCtrl,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: InputDecoration(
                        hintText: 'เพิ่มแคปชั่น...',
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
                )
              else
                const Expanded(
                  child: Text(
                    'แต่งรูป/วิดีโอเสร็จแล้วกดปุ่มด้านขวาเพื่อดำเนินการต่อ',
                    style: TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                ),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: kAccent,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                ),
                onPressed: _saving ? null : _finishEditingAndReturn,
                icon: const Icon(Icons.check_circle_outline, size: 18),
                label: Text(_saving ? 'กำลังประมวลผล...' : widget.sendLabel),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _editorTopIcon({
    String? label,
    IconData? icon,
    IconData? fallbackIcon,
    String? tooltip,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? kAccent : Colors.white12,
            shape: BoxShape.circle,
          ),
          child: label != null
              ? Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16))
              : Icon(fallbackIcon ?? icon, color: Colors.white, size: 20),
        ),
      ),
    );
  }
}

class _StrokePainter extends CustomPainter {
  final List<_DrawStroke> strokes;
  _StrokePainter(this.strokes);

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      final paint = Paint()
        ..color = s.color
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 4.5
        ..style = PaintingStyle.stroke;
      for (int i = 0; i < s.points.length - 1; i++) {
        canvas.drawLine(s.points[i], s.points[i + 1], paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _StrokePainter oldDelegate) => true;
}
