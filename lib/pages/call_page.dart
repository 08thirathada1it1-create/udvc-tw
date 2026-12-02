import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/models.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// หน้าจอโทรด้วยเสียงและวิดีโอคอลแบบ Real-Time (WebRTC ผ่าน Supabase Realtime Signaling)
/// - โทรออก: callData == null
/// - รับสาย: callData != null
class CallPage extends StatefulWidget {
  final String chatId;
  final Profile other;
  final bool isVideo;
  final Map<String, dynamic>? incomingCallData;

  const CallPage({
    super.key,
    required this.chatId,
    required this.other,
    required this.isVideo,
    this.incomingCallData,
  });

  @override
  State<CallPage> createState() => _CallPageState();
}

class _CallPageState extends State<CallPage> {
  final RTCVideoRenderer _localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer _remoteRenderer = RTCVideoRenderer();

  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  RealtimeChannel? _callChannel;
  Timer? _durTimer;
  Timer? _pollTimer;

  String? _callId;
  bool _connected = false;
  bool _remoteVideoReady = false;
  bool _muted = false;
  bool _speaker = true;
  late bool _camOn = widget.isVideo;
  bool _frontCam = true;
  bool _closing = false;
  int _sec = 0;
  String _statusText = 'กำลังเชื่อมต่อ...';

  final List<Map<String, dynamic>> _localCandidates = [];
  int _appliedRemoteCandidateCount = 0;
  bool _remoteDescSet = false;

  bool get _isCallee => widget.incomingCallData != null;

  @override
  void initState() {
    super.initState();
    _statusText = _isCallee ? 'กำลังรับสาย...' : 'กำลังเรียกสาย...';
    _initWebRtc();
  }

  Future<void> _initWebRtc() async {
    try {
      await _localRenderer.initialize();
      await _remoteRenderer.initialize();

      final mediaConstraints = <String, dynamic>{
        'audio': true,
        'video': widget.isVideo
            ? {
                'facingMode': 'user',
                'width': {'ideal': 640},
                'height': {'ideal': 480},
              }
            : false,
      };

      _localStream = await navigator.mediaDevices.getUserMedia(mediaConstraints);
      _localRenderer.srcObject = _localStream;
      await Helper.setSpeakerphoneOn(widget.isVideo);
      if (mounted) {
        setState(() => _speaker = widget.isVideo);
      }

      final config = <String, dynamic>{
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
          {'urls': 'stun:stun1.l.google.com:19302'},
        ],
      };

      _pc = await createPeerConnection(config);

      for (final track in _localStream!.getTracks()) {
        await _pc!.addTrack(track, _localStream!);
      }

      _pc!.onTrack = (RTCTrackEvent event) {
        if (event.streams.isNotEmpty) {
          _remoteRenderer.srcObject = event.streams.first;
          if (mounted) {
            setState(() {
              _remoteVideoReady = widget.isVideo && event.streams.first.getVideoTracks().isNotEmpty;
              _markConnected();
            });
          }
        }
      };

      _pc!.onConnectionState = (RTCPeerConnectionState state) {
        if (!mounted) return;
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          setState(() => _markConnected());
        } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
          _hangUp(remoteEnded: true);
        }
      };

      _pc!.onIceCandidate = (RTCIceCandidate cand) {
        if (cand.candidate == null) return;
        _localCandidates.add({
          'candidate': cand.candidate,
          'sdpMid': cand.sdpMid,
          'sdpMLineIndex': cand.sdpMLineIndex,
        });
        _flushCandidates();
      };

      if (_isCallee) {
        await _acceptAsCallee();
      } else {
        await _startAsCaller();
      }
    } catch (e) {
      if (mounted) {
        snack(context, 'ไม่สามารถเริ่มสายสนทนาได้: $e');
        Navigator.pop(context, 0);
      }
    }
  }

  void _markConnected() {
    if (_connected) return;
    _connected = true;
    _statusText = 'เชื่อมต่อแล้ว';
    _durTimer?.cancel();
    _durTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _sec++);
    });
  }

  Future<void> _startAsCaller() async {
    final s = context.read<AppState>();
    final offer = await _pc!.createOffer();
    await _pc!.setLocalDescription(offer);

    final row = await s.sb.from('calls').insert({
      'chat_id': widget.chatId,
      'caller_id': s.me!.id,
      'callee_id': widget.other.id,
      'is_video': widget.isVideo,
      'status': 'ringing',
      'offer': {'sdp': offer.sdp, 'type': offer.type},
      'caller_candidates': _localCandidates,
    }).select().single();

    _callId = row['id'] as String;
    s.activeCallId = _callId;
    _subscribeCallRow(_callId!);
    _flushCandidates();
  }

  Future<void> _acceptAsCallee() async {
    final s = context.read<AppState>();
    final data = widget.incomingCallData!;
    _callId = data['id'] as String;
    s.activeCallId = _callId;
    s.clearIncomingCall();

    final offerMap = data['offer'] as Map<String, dynamic>?;
    if (offerMap != null) {
      await _pc!.setRemoteDescription(
        RTCSessionDescription(offerMap['sdp'] as String, offerMap['type'] as String),
      );
      _remoteDescSet = true;
    }

    final answer = await _pc!.createAnswer();
    await _pc!.setLocalDescription(answer);

    await s.sb.from('calls').update({
      'status': 'accepted',
      'answer': {'sdp': answer.sdp, 'type': answer.type},
      'callee_candidates': _localCandidates,
    }).eq('id', _callId!);

    _applyRemoteCandidates(data['caller_candidates']);
    _subscribeCallRow(_callId!);
    _flushCandidates();
    if (mounted) setState(() => _markConnected());
  }

  Future<void> _flushCandidates() async {
    if (_callId == null || _localCandidates.isEmpty) return;
    try {
      final s = context.read<AppState>();
      final col = _isCallee ? 'callee_candidates' : 'caller_candidates';
      await s.sb.from('calls').update({col: List<Map<String, dynamic>>.from(_localCandidates)}).eq('id', _callId!);
    } catch (_) {}
  }

  void _subscribeCallRow(String callId) {
    final s = context.read<AppState>();
    final ch = s.sb.channel('call_$callId');
    ch.onPostgresChanges(
      event: PostgresChangeEvent.update,
      schema: 'public',
      table: 'calls',
      callback: (payload) {
        final row = payload.newRecord;
        if (row['id'] == callId) {
          _handleCallRowUpdate(row);
        }
      },
    );
    ch.subscribe();
    _callChannel = ch;

    // สำรองตรวจสอบสถานะทุก 2 วินาที เผื่อสัญญาณ Realtime ตกหล่น
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (_closing || !mounted) return;
      try {
        final row = await s.sb.from('calls').select().eq('id', callId).maybeSingle();
        if (row != null) _handleCallRowUpdate(row);
      } catch (_) {}
    });
  }

  Future<void> _handleCallRowUpdate(Map<String, dynamic> row) async {
    if (_closing || !mounted) return;
    final st = (row['status'] ?? '') as String;
    if (st == 'declined' || st == 'ended') {
      _hangUp(remoteEnded: true, declined: st == 'declined');
      return;
    }
    if (!_isCallee && st == 'accepted' && !_remoteDescSet) {
      final ans = row['answer'] as Map<String, dynamic>?;
      if (ans != null) {
        await _pc?.setRemoteDescription(
          RTCSessionDescription(ans['sdp'] as String, ans['type'] as String),
        );
        _remoteDescSet = true;
        if (mounted) setState(() => _markConnected());
      }
    }
    final candCol = _isCallee ? 'caller_candidates' : 'callee_candidates';
    _applyRemoteCandidates(row[candCol]);
  }

  Future<void> _applyRemoteCandidates(dynamic rawList) async {
    if (!_remoteDescSet || rawList is! List) return;
    for (int idx = _appliedRemoteCandidateCount; idx < rawList.length; idx++) {
      final c = rawList[idx] as Map<String, dynamic>;
      try {
        await _pc?.addCandidate(
          RTCIceCandidate(
            c['candidate'] as String?,
            c['sdpMid'] as String?,
            (c['sdpMLineIndex'] as num?)?.toInt(),
          ),
        );
      } catch (_) {}
      _appliedRemoteCandidateCount = idx + 1;
    }
  }

  Future<void> _toggleMute() async {
    final next = !_muted;
    setState(() => _muted = next);
    _localStream?.getAudioTracks().forEach((t) => t.enabled = !next);
  }

  Future<void> _toggleCamera() async {
    if (!widget.isVideo) return;
    final next = !_camOn;
    setState(() => _camOn = next);
    _localStream?.getVideoTracks().forEach((t) => t.enabled = next);
  }

  Future<void> _toggleSpeaker() async {
    final next = !_speaker;
    setState(() => _speaker = next);
    await Helper.setSpeakerphoneOn(next);
  }

  Future<void> _switchCamera() async {
    final tracks = _localStream?.getVideoTracks() ?? [];
    if (tracks.isEmpty) return;
    await Helper.switchCamera(tracks.first);
    if (mounted) setState(() => _frontCam = !_frontCam);
  }

  Future<void> _hangUp({bool remoteEnded = false, bool declined = false}) async {
    if (_closing) return;
    _closing = true;
    _durTimer?.cancel();
    _pollTimer?.cancel();
    if (_callChannel != null) {
      context.read<AppState>().sb.removeChannel(_callChannel!);
      _callChannel = null;
    }
    if (!remoteEnded && _callId != null) {
      try {
        await context.read<AppState>().sb.from('calls').update({'status': 'ended'}).eq('id', _callId!);
      } catch (_) {}
    }
    if (mounted) {
      context.read<AppState>().activeCallId = null;
      if (declined) {
        snack(context, 'อีกฝ่ายปฏิเสธสาย');
      }
      Navigator.pop(context, _connected ? (_sec < 1 ? 1 : _sec) : 0);
    }
  }

  @override
  void dispose() {
    _durTimer?.cancel();
    _pollTimer?.cancel();
    _localStream?.getTracks().forEach((t) => t.stop());
    _localStream?.dispose();
    _pc?.close();
    _localRenderer.dispose();
    _remoteRenderer.dispose();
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
          // วิดีโอของอีกฝ่าย (เต็มจอเมื่อเชื่อมต่อวิดีโอคอลสำเร็จ)
          if (widget.isVideo && _remoteVideoReady)
            RTCVideoView(
              _remoteRenderer,
              objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
            )
          else
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF281209), Color(0xFF120804)],
                ),
              ),
            ),

          // กรอบกล้องของตัวเองมุมขวาบนเมื่อเปิดกล้องวิดีโอคอล
          if (widget.isVideo && _camOn)
            Positioned(
              top: 56,
              right: 16,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Container(
                  width: 112,
                  height: 162,
                  decoration: BoxDecoration(
                    color: Colors.black,
                    border: Border.all(color: Colors.white30, width: 1.5),
                  ),
                  child: RTCVideoView(
                    _localRenderer,
                    mirror: _frontCam,
                    objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                  ),
                ),
              ),
            ),

          SafeArea(
            child: Column(
              children: [
                if (!widget.isVideo || !_remoteVideoReady) ...[
                  const SizedBox(height: 52),
                  Avatar(widget.other, radius: 54),
                  const SizedBox(height: 16),
                  Text(
                    widget.other.name,
                    style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _connected
                        ? '${widget.isVideo ? 'วิดีโอคอล' : 'สายสนทนาเสียง'} · ${_fmtDur()}'
                        : '$_statusText @${widget.other.username}',
                    style: const TextStyle(color: Colors.white70, fontSize: 14),
                  ),
                ] else
                  Padding(
                    padding: const EdgeInsets.only(top: 16, left: 16),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          '${widget.other.name} · ${_fmtDur()}',
                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ),
                const Spacer(),
                Container(
                  margin: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(40),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      if (widget.isVideo) ...[
                        _callBtn(
                          icon: _camOn ? Icons.videocam : Icons.videocam_off,
                          active: _camOn,
                          onTap: _toggleCamera,
                        ),
                        _callBtn(
                          icon: Icons.cameraswitch_rounded,
                          active: true,
                          onTap: _switchCamera,
                        ),
                      ],
                      _callBtn(
                        icon: _muted ? Icons.mic_off : Icons.mic,
                        active: !_muted,
                        onTap: _toggleMute,
                      ),
                      _callBtn(
                        icon: _speaker ? Icons.volume_up : Icons.volume_off,
                        active: _speaker,
                        onTap: _toggleSpeaker,
                      ),
                      GestureDetector(
                        onTap: () => _hangUp(),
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
