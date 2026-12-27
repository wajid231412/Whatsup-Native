import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:audioplayers/audioplayers.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

const FirebaseOptions kFirebaseOptions = FirebaseOptions(
  apiKey: "AIzaSyDEEzZ2ezbEC_tLhTUFGF212Js4lCyY7kg",
  authDomain: "bono-95bd5.firebaseapp.com",
  databaseURL: "https://bono-95bd5-default-rtdb.firebaseio.com",
  projectId: "bono-95bd5",
  storageBucket: "bono-95bd5.firebasestorage.app",
  messagingSenderId: "702379260116",
  appId: "1:702379260116:web:d00770201e277e5befe341",
);

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
Map<String, dynamic>? pendingIncomingOffer;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: kFirebaseOptions);
  await initializeBackgroundCallListener();
  runApp(const WhatsupApp());
}

/// ================= BACKGROUND SERVICE FOR NATIVE FULLSCREEN CALLKIT =================
Future<void> initializeBackgroundCallListener() async {
  final service = FlutterBackgroundService();
  await service.configure(
    androidConfiguration: AndroidConfiguration(
      onStart: onBackgroundServiceStart,
      autoStart: true,
      isForegroundMode: true,
      initialNotificationTitle: 'Whatsup',
      initialNotificationContent: 'Ready for incoming calls & messages',
      foregroundServiceTypes: [AndroidForegroundType.phoneCall],
    ),
    iosConfiguration: IosConfiguration(autoStart: false),
  );
}

@pragma('vm:entry-point')
void onBackgroundServiceStart(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();
  await Firebase.initializeApp(options: kFirebaseOptions);

  final prefs = await SharedPreferences.getInstance();
  final myId = prefs.getString('whatsup_4id') ?? '';
  if (myId.isEmpty) return;

  final db = FirebaseDatabase.instance;
  final sigRef = db.ref('whatsup_signals/$myId');

  sigRef.onChildAdded.listen((event) async {
    final val = event.snapshot.value;
    if (val is! Map) return;
    final data = Map<String, dynamic>.from(val);
    if (data['type'] == 'offer') {
      final callUuid = const Uuid().v4();
      final callerName = (data['fromName'] ?? 'Friend').toString();
      final callerId = (data['from'] ?? '').toString();
      final isVideo = (data['callType'] ?? 'video') == 'video';

      await prefs.setString('pending_offer_json', jsonEncode(data));

      final params = CallKitParams(
        id: callUuid,
        nameCaller: '$callerName (ID: $callerId)',
        appName: 'Whatsup',
        handle: isVideo ? 'Whatsup Video Call' : 'Whatsup Audio Call',
        type: isVideo ? 1 : 0,
        duration: 35000,
        textAccept: 'Accept',
        textDecline: 'Decline',
        extra: <String, dynamic>{'offer': jsonEncode(data)},
        android: const AndroidParams(
          isCustomNotification: true,
          isShowLogo: false,
          ringtonePath: 'system_ringtone_default',
          backgroundColor: '#071216',
          actionColor: '#00D98B',
          textColor: '#FFFFFF',
          incomingCallNotificationChannelName: 'Whatsup Incoming Calls',
          isShowCallID: true,
        ),
      );
      await FlutterCallkitIncoming.showCallkitIncoming(params);
    } else if (data['type'] == 'hangup') {
      await FlutterCallkitIncoming.endAllCalls();
    }
  });
}

class WhatsupApp extends StatelessWidget {
  const WhatsupApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      title: 'Whatsup',
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF071216),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00D98B),
          secondary: Color(0xFF00A86B),
          surface: Color(0xFF0E1D24),
        ),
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
  String _myId = '';
  String _myName = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadIdentity();
  }

  Future<void> _loadIdentity() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _myId = prefs.getString('whatsup_4id') ?? '';
      _myName = prefs.getString('whatsup_name') ?? '';
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_myId.isEmpty) {
      return SignUpScreen(onSignedUp: (id, name) async {
        await FlutterBackgroundService().startService();
        setState(() {
          _myId = id;
          _myName = name;
        });
      });
    }
    return HomeMessengerScreen(myId: _myId, myName: _myName);
  }
}

/// ================= 1. SIGN UP SCREEN (4-DIGIT UNIQUE ID) =================
class SignUpScreen extends StatefulWidget {
  final Function(String id, String name) onSignedUp;
  const SignUpScreen({super.key, required this.onSignedUp});

  @override
  State<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends State<SignUpScreen> {
  final _nameCtrl = TextEditingController();
  bool _busy = false;

  Future<void> _createAccount() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    setState(() => _busy = true);

    await [
      Permission.camera,
      Permission.microphone,
      Permission.notification,
      Permission.systemAlertWindow,
      Permission.ignoreBatteryOptimizations,
    ].request();

    final db = FirebaseDatabase.instance;
    final rng = Random();
    String uniqueId = '';

    for (int i = 0; i < 20; i++) {
      final candidate = (1000 + rng.nextInt(9000)).toString();
      final snap = await db.ref('whatsup_users/$candidate').get();
      if (!snap.exists) {
        uniqueId = candidate;
        break;
      }
    }
    if (uniqueId.isEmpty) uniqueId = (1000 + rng.nextInt(9000)).toString();

    await db.ref('whatsup_users/$uniqueId').set({
      'id': uniqueId,
      'name': name,
      'online': true,
      'lastSeen': ServerValue.timestamp,
    });

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('whatsup_4id', uniqueId);
    await prefs.setString('whatsup_name', name);

    setState(() => _busy = false);
    widget.onSignedUp(uniqueId, name);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Container(
            padding: const EdgeInsets.all(26),
            decoration: BoxDecoration(
              color: const Color(0xFF0E1D24),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: Colors.white12),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: const Color(0xFF00D98B),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: const Icon(Icons.chat_bubble_rounded, size: 38, color: Color(0xFF032116)),
                ),
                const SizedBox(height: 16),
                const Text('Whatsup', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                const Text(
                  'Sign up to get your permanent 4-Digit Unique ID for private text, voice clips, audio & video calls.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
                const SizedBox(height: 22),
                TextField(
                  controller: _nameCtrl,
                  decoration: InputDecoration(
                    hintText: 'Enter your name',
                    filled: true,
                    fillColor: const Color(0xFF071216),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF00D98B),
                      foregroundColor: const Color(0xFF032116),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    onPressed: _busy ? null : _createAccount,
                    child: _busy
                        ? const CircularProgressIndicator(color: Color(0xFF032116))
                        : const Text('Get My 4-Digit ID', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// ================= 2. MAIN WORKSPACE (4-DIGIT ID + CHAT WITH FRIENDS + CALLS) =================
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
  final _audioRecorder = AudioRecorder();
  final _audioPlayer = AudioPlayer();

  Map<String, Map<String, String>> _friends = {};
  String _activeFriendId = '';
  bool _isRecording = false;
  StreamSubscription? _signalSub;
  StreamSubscription? _callKitSub;

  @override
  void initState() {
    super.initState();
    _requestAllPermissions();
    _loadSavedFriends();
    _listenForegroundSignals();
    _listenCallKitEvents();
  }

  Future<void> _requestAllPermissions() async {
    await [
      Permission.camera,
      Permission.microphone,
      Permission.notification,
      Permission.systemAlertWindow,
      Permission.ignoreBatteryOptimizations,
    ].request();
  }

  Future<void> _loadSavedFriends() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('whatsup_friends_map');
    if (raw != null) {
      final decoded = Map<String, dynamic>.from(jsonDecode(raw));
      setState(() {
        _friends = decoded.map((k, v) => MapEntry(k, Map<String, String>.from(v)));
      });
    }
  }

  Future<void> _saveFriend(String id, String name) async {
    _friends[id] = {'id': id, 'name': name};
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('whatsup_friends_map', jsonEncode(_friends));
    if (mounted) setState(() {});
  }

  void _listenCallKitEvents() {
    _callKitSub = FlutterCallkitIncoming.onEvent.listen((CallEvent? event) async {
      if (event == null) return;
      if (event.event == Event.actionCallAccept) {
        final prefs = await SharedPreferences.getInstance();
        final offerStr = prefs.getString('pending_offer_json');
        if (offerStr != null) {
          final offerData = Map<String, dynamic>.from(jsonDecode(offerStr));
          await prefs.remove('pending_offer_json');
          _openCallScreen(
            peerId: offerData['from'].toString(),
            peerName: (offerData['fromName'] ?? 'Friend').toString(),
            isVideo: (offerData['callType'] ?? 'video') == 'video',
            incomingOffer: offerData,
          );
        }
      } else if (event.event == Event.actionCallDecline) {
        final prefs = await SharedPreferences.getInstance();
        final offerStr = prefs.getString('pending_offer_json');
        if (offerStr != null) {
          final offerData = Map<String, dynamic>.from(jsonDecode(offerStr));
          await prefs.remove('pending_offer_json');
          await _db.ref('whatsup_signals/${offerData['from']}').push().set({
            'type': 'hangup',
            'from': widget.myId,
          });
        }
      }
    });
  }

  void _listenForegroundSignals() {
    _signalSub = _db.ref('whatsup_signals/${widget.myId}').onChildAdded.listen((event) async {
      final val = event.snapshot.value;
      if (val is! Map) return;
      final data = Map<String, dynamic>.from(val);

      if (data['type'] == 'offer') {
        await event.snapshot.ref.remove();
        final callerId = data['from'].toString();
        final callerName = (data['fromName'] ?? 'User $callerId').toString();
        await _saveFriend(callerId, callerName);

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('pending_offer_json', jsonEncode(data));

        final params = CallKitParams(
          id: const Uuid().v4(),
          nameCaller: '$callerName (ID: $callerId)',
          appName: 'Whatsup',
          handle: data['callType'] == 'audio' ? 'Whatsup Audio Call' : 'Whatsup Video Call',
          type: data['callType'] == 'audio' ? 0 : 1,
          duration: 35000,
          textAccept: 'Accept',
          textDecline: 'Decline',
          android: const AndroidParams(
            isCustomNotification: true,
            ringtonePath: 'system_ringtone_default',
            backgroundColor: '#071216',
            actionColor: '#00D98B',
            textColor: '#FFFFFF',
            incomingCallNotificationChannelName: 'Whatsup Incoming Calls',
          ),
        );
        await FlutterCallkitIncoming.showCallkitIncoming(params);
      }
    });
  }

  void _openAddFriendDialog() {
    final idCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0E1D24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Chat with Friends', style: TextStyle(fontWeight: FontWeight.w800)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Enter your friend\'s 4-Digit Unique ID:', style: TextStyle(color: Colors.white70, fontSize: 13)),
            const SizedBox(height: 14),
            TextField(
              controller: idCtrl,
              keyboardType: TextInputType.number,
              maxLength: 4,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 26, letterSpacing: 8, fontWeight: FontWeight.w800),
              decoration: InputDecoration(
                hintText: '4829',
                filled: true,
                fillColor: const Color(0xFF071216),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00D98B), foregroundColor: const Color(0xFF032116)),
            onPressed: () async {
              final targetId = idCtrl.text.trim();
              if (targetId.length != 4 || targetId == widget.myId) return;
              final snap = await _db.ref('whatsup_users/$targetId').get();
              if (!snap.exists()) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('ID $targetId not found. Ask friend to sign up first!')),
                  );
                }
                return;
              }
              final userMap = Map<String, dynamic>.from(snap.value as Map);
              final name = (userMap['name'] ?? 'User $targetId').toString();
              await _saveFriend(targetId, name);
              if (ctx.mounted) Navigator.pop(ctx);
              setState(() => _activeFriendId = targetId);
            },
            child: const Text('Connect', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  String _convId(String a, String b) {
    final list = [a, b]..sort();
    return '${list[0]}_${list[1]}';
  }

  Future<void> _sendTextMessage() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty || _activeFriendId.isEmpty) return;
    _msgCtrl.clear();
    setState(() {});
    final cid = _convId(widget.myId, _activeFriendId);
    await _db.ref('whatsup_chats/$cid').push().set({
      'from': widget.myId,
      'fromName': widget.myName,
      'type': 'text',
      'text': text,
      'time': TimeOfDay.now().format(context),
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
        final b64 = 'data:audio/mp4;base64,${base64Encode(bytes)}';
        final cid = _convId(widget.myId, _activeFriendId);
        await _db.ref('whatsup_chats/$cid').push().set({
          'from': widget.myId,
          'fromName': widget.myName,
          'type': 'voice',
          'audioUrl': b64,
          'time': TimeOfDay.now().format(context),
        });
      }
    }
  }

  Future<void> _playVoiceClip(String dataUrl) async {
    final cleanB64 = dataUrl.contains(',') ? dataUrl.split(',').last : dataUrl;
    final bytes = base64Decode(cleanB64);
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/play_${DateTime.now().millisecondsSinceEpoch}.audio');
    await f.writeAsBytes(bytes);
    await _audioPlayer.play(DeviceFileSource(f.path));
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
    final activeFriend = _friends[_activeFriendId];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF10222A),
        title: GestureDetector(
          onTap: () {
           
