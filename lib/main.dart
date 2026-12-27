import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

const FirebaseOptions _firebaseOptions = FirebaseOptions(
  apiKey: 'AIzaSyDummyKeyReplaceIfNeeded123456',
  appId: '1:123456789000:android:whatsupnative01',
  messagingSenderId: '123456789000',
  projectId: 'whatsup-c0a9f',
  databaseURL: 'https://whatsup-c0a9f-default-rtdb.firebaseio.com',
);

const Map<String, dynamic> _rtcConfig = {
  'iceServers': [
    {'urls': 'stun:stun.l.google.com:19302'},
    {'urls': 'stun:stun1.l.google.com:19302'},
  ]
};

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: _firebaseOptions);
  runApp(const WhatsupApp());
}

class WhatsupApp extends StatelessWidget {
  const WhatsupApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Whatsup',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF008069),
          primary: const Color(0xFF008069),
        ),
        useMaterial3: true,
      ),
      home: const RootGate(),
    );
  }
}

class RootGate extends StatefulWidget {
  const RootGate({super.key});

  @override
  State<RootGate> createState() => _RootGateState();
}

class _RootGateState extends State<RootGate> {
  String? _myId;
  String? _myName;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _initSession();
  }

  Future<void> _initSession() async {
    await [
      Permission.camera,
      Permission.microphone,
      Permission.notification,
    ].request();

    final prefs = await SharedPreferences.getInstance();
    final savedId = prefs.getString('whatsup_id');
    final savedName = prefs.getString('whatsup_name');

    if (savedId != null && savedName != null) {
      await FirebaseDatabase.instance.ref('users/$savedId').update({
        'name': savedName,
        'online': true,
        'lastSeen': ServerValue.timestamp,
      });
      setState(() {
        _myId = savedId;
        _myName = savedName;
        _loading = false;
      });
    } else {
      setState(() => _loading = false);
    }
  }

  Future<void> _register(String name, String phone) async {
    final cleanId = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (cleanId.isEmpty || name.trim().isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('whatsup_id', cleanId);
    await prefs.setString('whatsup_name', name.trim());

    await FirebaseDatabase.instance.ref('users/$cleanId').set({
      'id': cleanId,
      'name': name.trim(),
      'online': true,
      'lastSeen': ServerValue.timestamp,
    });

    setState(() {
      _myId = cleanId;
      _myName = name.trim();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: Color(0xFF008069))),
      );
    }
    if (_myId == null) {
      return SetupScreen(onComplete: _register);
    }
    return HomeMessengerScreen(myId: _myId!, myName: _myName!);
  }
}

class SetupScreen extends StatefulWidget {
  final Future<void> Function(String name, String phone) onComplete;
  const SetupScreen({super.key, required this.onComplete});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFECE5DD),
      appBar: AppBar(
        title: const Text('Whatsup Setup', style: TextStyle(color: Colors.white)),
        backgroundColor: const Color(0xFF008069),
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.chat_rounded, size: 72, color: Color(0xFF008069)),
            const SizedBox(height: 16),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Apna Naam',
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _phoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Apna Number / ID (e.g. 03001234567)',
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF008069),
                  foregroundColor: Colors.white,
                ),
                onPressed: _saving
                    ? null
                    : () async {
                        setState(() => _saving = true);
                        await widget.onComplete(_nameCtrl.text, _phoneCtrl.text);
                        if (mounted) setState(() => _saving = false);
                      },
                child: Text(_saving ? 'Saving...' : 'Shuru Karein'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class HomeMessengerScreen extends StatefulWidget {
  final String myId;
  final String myName;
  const HomeMessengerScreen({super.key, required this.myId, required this.myName});

  @override
  State<HomeMessengerScreen> createState() => _HomeMessengerScreenState();
}

class _HomeMessengerScreenState extends State<HomeMessengerScreen> {
  final _db = FirebaseDatabase.instance;
  final _msgCtrl = TextEditingController();
  final _addFriendCtrl = TextEditingController();
  final AudioRecorder _audioRecorder = AudioRecorder();
  final AudioPlayer _audioPlayer = AudioPlayer();

  Map<String, dynamic> _friends = {};
  String _activeFriendId = '';
  bool _isRecording = false;
  StreamSubscription? _signalSub;
  StreamSubscription? _callKitSub;
  Map<String, dynamic>? _pendingIncomingOffer;

  @override
  void initState() {
    super.initState();
    _listenUsers();
    _listenIncomingSignals();
    _listenCallKitEvents();
  }

  void _listenUsers() {
    _db.ref('users').onValue.listen((event) {
      final val = event.snapshot.value;
      if (val is Map && mounted) {
        final mapped = <String, dynamic>{};
        val.forEach((k, v) {
          if (k.toString() != widget.myId && v is Map) {
            mapped[k.toString()] = Map<String, dynamic>.from(v);
          }
        });
        setState(() {
          _friends = mapped;
        });
      }
    });
  }

  void _listenIncomingSignals() {
    _db.ref('signals/${widget.myId}').onChildAdded.listen((event) async {
      final data = event.snapshot.value;
      if (data is! Map) return;
      final sig = Map<String, dynamic>.from(data);
      final type = sig['type']?.toString() ?? '';

      if (type == 'offer') {
        _pendingIncomingOffer = sig;
        final callUuid = sig['callId']?.toString() ?? const Uuid().v4();
        final callerName = sig['fromName']?.toString() ?? sig['from']?.toString() ?? 'Unknown';
        final isVideo = sig['isVideo'] == true;

        final params = CallKitParams(
          id: callUuid,
          nameCaller: callerName,
          appName: 'Whatsup',
          handle: sig['from']?.toString() ?? '',
          type: isVideo ? 1 : 0,
          duration: 35000,
          textAccept: 'Accept',
          textDecline: 'Decline',
          extra: <String, dynamic>{
            'peerId': sig['from'],
            'peerName': callerName,
            'isVideo': isVideo,
          },
          android: const AndroidParams(
            isCustomNotification: true,
            isShowLogo: false,
            ringtonePath: 'system_ringtone_default',
            backgroundColor: '#008069',
            actionColor: '#25D366',
            incomingCallNotificationChannelName: 'Whatsup Incoming Calls',
            missedCallNotificationChannelName: 'Whatsup Missed Calls',
          ),
        );
        await FlutterCallkitIncoming.showCallkitIncoming(params);
      } else if (type == 'end' || type == 'reject') {
        await FlutterCallkitIncoming.endAllCalls();
      }
    });
  }

  void _listenCallKitEvents() {
    _callKitSub = FlutterCallkitIncoming.onEvent.listen((CallEvent? event) async {
      if (event == null) return;
      if (event.event == Event.actionCallAccept) {
        final offer = _pendingIncomingOffer;
        if (offer != null && mounted) {
          final peerId = offer['from']?.toString() ?? '';
          final peerName = offer['fromName']?.toString() ?? peerId;
          final isVideo = offer['isVideo'] == true;
          _openCallScreen(
            peerId: peerId,
            peerName: peerName,
            isVideo: isVideo,
            incomingOffer: offer,
          );
        }
      } else if (event.event == Event.actionCallDecline) {
        final offer = _pendingIncomingOffer;
        if (offer != null) {
          final peerId = offer['from']?.toString() ?? '';
          await _db.ref('signals/$peerId').push().set({
            'type': 'reject',
            'from': widget.myId,
            'time': ServerValue.timestamp,
          });
          await _db.ref('signals/${widget.myId}').remove();
          _pendingIncomingOffer = null;
        }
      }
    });
  }

  String _chatRoomId(String peerId) {
    final ids = [widget.myId, peerId]..sort();
    return '${ids[0]}_${ids[1]}';
  }

  Future<void> _sendText() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty || _activeFriendId.isEmpty) return;
    _msgCtrl.clear();
    final room = _chatRoomId(_activeFriendId);
    await _db.ref('chats/$room').push().set({
      'from': widget.myId,
      'fromName': widget.myName,
      'type': 'text',
      'text': text,
      'time': ServerValue.timestamp,
    });
  }

  Future<void> _toggleVoiceRecord() async {
    if (_activeFriendId.isEmpty) return;
    if (!_isRecording) {
      if (await _audioRecorder.hasPermission()) {
        final dir = await getTemporaryDirectory();
        final path = '${dir.path}/clip_${DateTime.now().millisecondsSinceEpoch}.m4a';
        await _audioRecorder.start(const RecordConfig(encoder: AudioEncoder.aacLc), path: path);
        setState(() => _isRecording = true);
      }
    } else {
      final path = await _audioRecorder.stop();
      setState(() => _isRecording = false);
      if (path != null) {
        final bytes = await File(path).readAsBytes();
        final b64 = base64Encode(bytes);
        final room = _chatRoomId(_activeFriendId);
        await _db.ref('chats/$room').push().set({
          'from': widget.myId,
          'fromName': widget.myName,
          'type': 'voice',
          'audioB64': b64,
          'time': ServerValue.timestamp,
        });
      }
    }
  }

  Future<void> _playVoice(String b64) async {
    final bytes = base64Decode(b64);
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/play_${DateTime.now().millisecondsSinceEpoch}.m4a');
    await f.writeAsBytes(bytes);
    await _audioPlayer.play(DeviceFileSource(f.path));
  }

  Future<void> _addFriendDialog() async {
    _addFriendCtrl.clear();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Contact Add Karein'),
        content: TextField(
          controller: _addFriendCtrl,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(hintText: 'Friend ka Number / ID likhein'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final fid = _addFriendCtrl.text.replaceAll(RegExp(r'[^0-9+]'), '');
              if (fid.isNotEmpty) {
                final snap = await _db.ref('users/$fid').get();
                if (!snap.exists) {
                  await _db.ref('users/$fid').set({
                    'id': fid,
                    'name': fid,
                    'online': false,
                  });
                }
                if (mounted) {
                  setState(() => _activeFriendId = fid);
                }
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Open Chat'),
          ),
        ],
      ),
    );
  }

  void _openCallScreen({
    required String peerId,
    required String peerName,
    required bool isVideo,
    Map<String, dynamic>? incomingOffer,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ActiveCallScreen(
          myId: widget.myId,
          myName: widget.myName,
          peerId: peerId,
          peerName: peerName,
          isVideo: isVideo,
          incomingOffer: incomingOffer,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _signalSub?.cancel();
    _callKitSub?.cancel();
    _audioRecorder.dispose();
    _audioPlayer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_activeFriendId.isEmpty) {
      final friendList = _friends.values.toList();
      return Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF008069),
          title: Text('Whatsup (${widget.myName})', style: const TextStyle(color: Colors.white)),
          actions: [
            IconButton(
              icon: const Icon(Icons.person_add, color: Colors.white),
              onPressed: _addFriendDialog,
            ),
          ],
        ),
        body: friendList.isEmpty
            ? Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text('Koi contact nahi mila. Upar + se number add karein.'),
                    const SizedBox(height: 12),
                    ElevatedButton.icon(
                      onPressed: _addFriendDialog,
                      icon: const Icon(Icons.add),
                      label: const Text('Number Add Karein'),
                    ),
                  ],
                ),
              )
            : ListView.separated(
                itemCount: friendList.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (ctx, i) {
                  final f = Map<String, dynamic>.from(friendList[i] as Map);
                  final fid = f['id']?.toString() ?? '';
                  final fname = f['name']?.toString() ?? fid;
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor: const Color(0xFF008069),
                      child: Text(
                        fname.isNotEmpty ? fname[0].toUpperCase() : '?',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                    title: Text(fname, style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text(fid),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.call, color: Color(0xFF008069)),
                          onPressed: () => _openCallScreen(
                            peerId: fid,
                            peerName: fname,
                            isVideo: false,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.videocam, color: Color(0xFF008069)),
                          onPressed: () => _openCallScreen(
                            peerId: fid,
                            peerName: fname,
                            isVideo: true,
                          ),
                        ),
                      ],
                    ),
                    onTap: () => setState(() => _activeFriendId = fid),
                  );
                },
              ),
      );
    }

    final peerMap = _friends[_activeFriendId];
    final peerName = (peerMap is Map && peerMap['name'] != null)
        ? peerMap['name'].toString()
        : _activeFriendId;
    final room = _chatRoomId(_activeFriendId);

    return Scaffold(
      backgroundColor: const Color(0xFFECE5DD),
      appBar: AppBar(
        backgroundColor: const Color(0xFF008069),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => setState(() => _activeFriendId = ''),
        ),
        title: Text(peerName, style: const TextStyle(color: Colors.white)),
        actions: [
          IconButton(
            icon: const Icon(Icons.call, color: Colors.white),
            onPressed: () => _openCallScreen(
              peerId: _activeFriendId,
              peerName: peerName,
              isVideo: false,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.videocam, color: Colors.white),
            onPressed: () => _openCallScreen(
              peerId: _activeFriendId,
              peerName: peerName,
              isVideo: true,
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: StreamBuilder<DatabaseEvent>(
              stream: _db.ref('chats/$room').orderByChild('time').onValue,
              builder: (context, snapshot) {
                final raw = snapshot.data?.snapshot.value;
                if (raw is! Map) {
                  return const Center(child: Text('Koi message nahi hai. Salam bhejein!'));
                }
                final items = raw.values
                    .whereType()
                    .map((e) => Map<String, dynamic>.from(e))
                    .toList()
                  ..sort((a, b) => ((a['time'] ?? 0) as num).compareTo((b['time'] ?? 0) as num));

                return ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: items.length,
                  itemBuilder: (ctx, idx) {
                    final m = items[idx];
                    final isMe = m['from']?.toString() == widget.myId;
                    final mType = m['type']?.toString() ?? 'text';
                    return Align(
                      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: isMe ? const Color(0xFFD9FDD3) : Colors.white,
                          borderRadius: BorderRadius.circular(12),
                        ),
            
