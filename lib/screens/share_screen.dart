import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:camera/camera.dart';
import 'dart:math';
import 'dart:async';
import 'dart:convert';
import '../config/network_config.dart';
import '../services/baby_analysis_service.dart';

class ShareScreen extends StatefulWidget {
  const ShareScreen({super.key});

  @override
  State<ShareScreen> createState() => _ShareScreenState();
}

class _ShareScreenState extends State<ShareScreen> {
  bool _isSharing = false;
  String _connectionCode = '';
  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;
  final RTCVideoRenderer _localRenderer = RTCVideoRenderer();
  WebSocketChannel? _channel;
  String _status = 'Hazır';
  Timer? _reconnectTimer;
  
  // Bebek analizi için
  final BabyAnalysisService _analysisService = BabyAnalysisService();
  StreamSubscription<BabyAnalysisResult>? _analysisSubscription;
  Timer? _analysisTimer;
  
  // Kamera kontrolü için
  CameraController? _cameraController;
  List<CameraDescription>? _cameras;
  
  

  @override
  void initState() {
    super.initState();
    _initializeRenderer();
    _initializeAnalysis();
  }
  
  Future<void> _initializeRenderer() async {
    await _localRenderer.initialize();
  }

  Future<void> _initializeAnalysis() async {
    await _analysisService.initialize();
  }

  Future<void> _initializeCamera() async {
    try {
      // Kamera listesini al
      _cameras = await availableCameras();
      if (_cameras == null || _cameras!.isEmpty) {
        throw Exception('Kamera bulunamadı');
      }

      // Ön kamerayı seç (bebek için)
      final camera = _cameras!.firstWhere(
        (cam) => cam.lensDirection == CameraLensDirection.front,
        orElse: () => _cameras!.first,
      );

      // Kamera controller oluştur
      _cameraController = CameraController(
        camera,
        ResolutionPreset.high,
        enableAudio: false,
      );

      await _cameraController!.initialize();

      // WebRTC stream oluştur - mobil için getUserMedia kullan
      _localStream = await navigator.mediaDevices.getUserMedia({
        'video': {
          'width': {'ideal': 1280},
          'height': {'ideal': 720},
          'facingMode': 'user', // Ön kamera için
          'frameRate': {'ideal': 30},
        },
        'audio': false,
      });
      _localRenderer.srcObject = _localStream;

      debugPrint('✅ Kamera başarıyla başlatıldı');
    } catch (e) {
      debugPrint('❌ Kamera başlatma hatası: $e');
      rethrow;
    }
  }

  @override
  void dispose() {
    _analysisTimer?.cancel();
    _analysisSubscription?.cancel();
    _stopSharing();
    _cameraController?.dispose();
    _localRenderer.dispose();
    _analysisService.dispose();
    super.dispose();
  }

  Future<void> _startSharing() async {
    if (_isSharing) return;

    setState(() {
      _status = 'Kamera izni kontrol ediliyor...';
    });

    // Kamera izni kontrolü
    final status = await Permission.camera.request();
    if (!status.isGranted) {
      setState(() {
        _status = 'Kamera izni gerekli';
      });
      _showError('Kamera izni gerekli');
      return;
    }

    setState(() {
      _status = 'Kamera başlatılıyor...';
    });

    try {
      // Mobil cihazlarda kamera başlat
      if (!kIsWeb) {
        await _initializeCamera();
      } else {
        // Web için
        _localStream = await navigator.mediaDevices.getUserMedia({
          'video': {
            'width': {'ideal': 1280},
            'height': {'ideal': 720},
            'facingMode': 'user', // Ön kamera için
            'frameRate': {'ideal': 30},
          },
          'audio': false,
        });
        _localRenderer.srcObject = _localStream;
      }

      // Bağlantı kodunu oluştur
      _connectionCode = (Random().nextInt(900000) + 100000).toString();

      setState(() {
        _status = 'Kamera hazır - Signaling sunucusuna bağlanılıyor...';
      });

      // WebSocket bağlantısını kur
      await _connectToSignalingServer();

    } catch (e) {
      setState(() {
        _status = 'Hata: $e';
      });
      _showError('Kamera başlatılamadı: $e');
    }
  }

  Future<void> _connectToSignalingServer() async {
    try {
      final url = NetworkConfig.signalingUrl;
      debugPrint('🔗 Owner: Signaling sunucusuna bağlanılıyor: $url');
      
      // Network bilgilerini debug et
      NetworkConfig.printNetworkInfo();
      
      // Eski bağlantıyı kapat
      await _channel?.sink.close();
      
      // Yeni WebSocket bağlantısı oluştur
      _channel = WebSocketChannel.connect(Uri.parse(url));
      
      // Bağlantı kurulduğunda mesaj dinleyicisini başlat
      _channel!.stream.listen(
        (message) {
          debugPrint('📨 Owner: Sunucudan mesaj alındı: $message');
          _handleSignalingMessage(message);
        },
        onError: (error) {
          debugPrint('❌ Owner: WebSocket hatası: $error');
          _handleConnectionError();
        },
        onDone: () {
          debugPrint('❌ Owner: WebSocket bağlantısı kapandı');
          _handleConnectionClosed();
        },
        cancelOnError: false,
      );

      // Bağlantının kurulmasını bekle
      await Future.delayed(const Duration(milliseconds: 1000));
      
      // Owner olarak kaydol
      final registerMessage = jsonEncode({
        'type': 'register',
        'role': 'owner',
        'code': _connectionCode,
      });
      
      debugPrint('📤 Owner: Kayıt mesajı gönderiliyor: $registerMessage');
      
      // Mesajı gönder
      _channel!.sink.add(registerMessage);
      
      // Gönderim sonrası kısa bekleme
      await Future.delayed(const Duration(milliseconds: 100));

      setState(() {
        _isSharing = true;
        _status = 'Paylaşım aktif - Kod: $_connectionCode';
      });
      
      debugPrint('✅ Owner: Kayıt mesajı gönderildi - Kod: $_connectionCode');
      
    } catch (e) {
      debugPrint('❌ Owner: Signaling bağlantı hatası: $e');
      setState(() {
        _status = 'Bağlantı hatası: $e';
      });
      _showError('Signaling sunucusuna bağlanılamadı: $e');
    }
  }

  void _handleConnectionError() {
    debugPrint('🔄 Owner: Bağlantı hatası - yeniden bağlanmaya çalışılıyor...');
    if (_isSharing) {
      Timer(const Duration(seconds: 3), () {
        if (_isSharing && mounted) {
          _connectToSignalingServer();
        }
      });
    }
  }

  void _handleConnectionClosed() {
    debugPrint('🔄 Owner: Bağlantı kapandı - yeniden bağlanmaya çalışılıyor...');
    if (_isSharing) {
      Timer(const Duration(seconds: 3), () {
        if (_isSharing && mounted) {
          _connectToSignalingServer();
        }
      });
    }
  }

  void _handleSignalingMessage(dynamic message) async {
    if (!mounted) return;
    
    try {
      debugPrint('📨 Owner: Mesaj işleniyor: $message');
      final data = jsonDecode(message);
      
      switch (data['type']) {
        case 'connected':
          debugPrint('📨 Owner: Connected mesajı alındı - Client ID: ${data['clientId']}');
          break;
          
        case 'registered':
          if (mounted) {
            setState(() {
              _status = 'Kayıt başarılı - Kod: $_connectionCode - Owner aktif';
            });
          }
          debugPrint('✅ Owner: Kayıt başarılı - Kod: $_connectionCode');
          break;
        case 'viewer-connected':
          if (mounted) {
            setState(() {
              _status = 'İzleyici bağlandı - WebRTC kuruluyor...';
            });
          }
          debugPrint('✅ Owner: Viewer bağlandı, WebRTC başlatılıyor...');
          
          // Viewer bağlandığında WebRTC'yi başlat
          await _initiateWebRTC();
          
          // Viewer'a owner-connected mesajı gönder
          _channel?.sink.add(jsonEncode({
            'type': 'owner-connected',
            'message': 'Owner hazır'
          }));
          debugPrint('📤 Owner: owner-connected mesajı gönderildi');
          break;
        case 'offer':
          _handleOffer(data['sdp']);
          break;
        case 'answer':
          _handleAnswer(data['sdp']);
          break;
        case 'ice-candidate':
          _handleIceCandidate(data['candidate']);
          break;
        case 'error':
          if (mounted) {
            setState(() {
              _status = 'Hata: ${data['message']}';
            });
          }
          break;
      }
    } catch (e) {
      print('Signaling mesaj hatası: $e');
    }
  }

  Future<void> _initiateWebRTC() async {
    try {
      final config = {
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
        ]
      };

      _peerConnection = await createPeerConnection(config);
      
      // Local stream'deki track'leri ekle (AddStream yerine AddTrack)
      for (var track in _localStream!.getTracks()) {
        await _peerConnection!.addTrack(track, _localStream!);
      }

      // ICE candidate'ları gönder
      _peerConnection!.onIceCandidate = (candidate) {
        _channel?.sink.add(jsonEncode({
          'type': 'ice-candidate',
          'candidate': candidate.toMap(),
        }));
      };

      // Offer oluştur
      final offer = await _peerConnection!.createOffer();
      await _peerConnection!.setLocalDescription(offer);

      // Offer'ı gönder
      _channel?.sink.add(jsonEncode({
        'type': 'offer',
        'sdp': offer.sdp,
      }));

      setState(() {
        _status = 'WebRTC teklifi gönderildi';
      });

    } catch (e) {
      setState(() {
        _status = 'WebRTC hatası: $e';
      });
      _showError('WebRTC başlatılamadı: $e');
    }
  }

  Future<void> _handleOffer(String sdp) async {
    try {
      final offer = RTCSessionDescription(sdp, 'offer');
      await _peerConnection!.setRemoteDescription(offer);
      
      final answer = await _peerConnection!.createAnswer();
      await _peerConnection!.setLocalDescription(answer);

      _channel?.sink.add(jsonEncode({
        'type': 'answer',
        'sdp': answer.sdp,
      }));

      setState(() {
        _status = 'WebRTC yanıtı gönderildi';
      });

    } catch (e) {
      setState(() {
        _status = 'Offer işleme hatası: $e';
      });
    }
  }

  Future<void> _handleAnswer(String sdp) async {
    try {
      final answer = RTCSessionDescription(sdp, 'answer');
      await _peerConnection!.setRemoteDescription(answer);
      
      setState(() {
        _status = 'WebRTC bağlantısı kuruldu!';
      });

    } catch (e) {
      setState(() {
        _status = 'Answer işleme hatası: $e';
      });
    }
  }

  Future<void> _handleIceCandidate(Map<String, dynamic> candidate) async {
    try {
      await _peerConnection!.addCandidate(RTCIceCandidate(
        candidate['candidate'],
        candidate['sdpMid'],
        candidate['sdpMLineIndex'],
      ));
    } catch (e) {
      print('ICE candidate hatası: $e');
    }
  }


  void _stopSharing() {
    _reconnectTimer?.cancel();
    _analysisTimer?.cancel();
    
    // Kamera ve stream'leri temizle
    _cameraController?.dispose();
    _cameraController = null;
    
    _channel?.sink.close();
    _peerConnection?.close();
    _localStream?.dispose();
    _localRenderer.srcObject = null;
    
    _peerConnection = null;
    _localStream = null;
    _channel = null;

    if (mounted) {
      setState(() {
        _isSharing = false;
        _connectionCode = '';
        _status = 'Paylaşım durduruldu';
      });
    }
  }

  void _copyCode() {
    Clipboard.setData(ClipboardData(text: _connectionCode));
    _showSuccess('Kod kopyalandı');
  }


  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.red,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  // ML Kit face detection kaldırıldı - ConnectScreen'de yapılacak
  
  // ML Kit metodları kaldırıldı - ConnectScreen'de yapılacak


  // _sendAnalysisResult kaldırıldı - ConnectScreen'de face detection yapılacak
  

  void _showSuccess(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.green,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Bebek Kamerası'),
        centerTitle: true,
        elevation: 0,
        backgroundColor: Colors.transparent,
        foregroundColor: isDark ? Colors.white : const Color(0xFF6366F1),
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: isDark
                ? [
                    const Color(0xFF1E1E2E),
                    const Color(0xFF2D2D44),
                  ]
                : [
                    Colors.white,
                    const Color(0xFFF3F4F6),
                  ],
          ),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Kamera görüntüsü veya placeholder (responsive)
                if (_isSharing && _localStream != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      width: double.infinity,
                      height: MediaQuery.of(context).size.height * 0.4, // Ekran yüksekliğinin %40'ı
                      constraints: const BoxConstraints(
                        minHeight: 300,
                        maxHeight: 500,
                      ),
                      child: RTCVideoView(
                        _localRenderer,
                        objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                        mirror: true, // Ön kamera için ayna efekti
                      ),
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.all(32),
                    decoration: BoxDecoration(
                      color: const Color(0xFF3B82F6).withOpacity(0.1),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.camera_alt_rounded,
                      size: 80,
                      color: Color(0xFF3B82F6),
                    ),
                  ),
                
                const SizedBox(height: 24),

                // Başlık
                Text(
                  _isSharing ? 'Bebek Kamerası Aktif' : 'Bebek Kamerası',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : const Color(0xFF1F2937),
                  ),
                ),

                const SizedBox(height: 8),

                // Durum
                Text(
                  _status,
                  style: TextStyle(
                    fontSize: 16,
                    color: isDark ? Colors.white70 : const Color(0xFF6B7280),
                  ),
                  textAlign: TextAlign.center,
                ),

                const SizedBox(height: 24),


                // Bağlantı kodu (paylaşım aktifse)
                if (_isSharing) ...[
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF374151) : Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.1),
                          blurRadius: 16,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        Text(
                          'Bağlantı Kodu',
                          style: TextStyle(
                            fontSize: 14,
                            color: isDark ? Colors.white70 : const Color(0xFF6B7280),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Wrap(
                          alignment: WrapAlignment.center,
                          children: _connectionCode.split('').map((digit) {
                            return Container(
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF3B82F6).withOpacity(0.1),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                digit,
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF3B82F6),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 16),
                        OutlinedButton.icon(
                          onPressed: _copyCode,
                          icon: const Icon(Icons.copy, size: 18),
                          label: const Text('Kodu Kopyala'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF3B82F6),
                            side: const BorderSide(color: Color(0xFF3B82F6)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  
                  const SizedBox(height: 24),
                ],

                // Ana buton
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _isSharing ? _stopSharing : _startSharing,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _isSharing
                          ? const Color(0xFFEF4444)
                          : const Color(0xFF3B82F6),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      elevation: 0,
                    ),
                    child: Text(
                      _isSharing ? 'Paylaşımı Durdur' : 'Paylaşımı Başlat',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 16),


                const SizedBox(height: 16),

                // Bilgi metni
                if (!_isSharing)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      'Paylaşım başlatıldığında size bir bağlantı kodu verilecektir. Bu kodu ebeveynlerin cihazlarına girmeleri gerekecek.',
                      style: TextStyle(
                        fontSize: 13,
                        color: isDark ? Colors.white60 : const Color(0xFF9CA3AF),
                      ),
                      textAlign: TextAlign.center,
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