import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:flutter/foundation.dart';
import 'dart:convert';
import 'dart:async';
import 'dart:typed_data';
import '../config/network_config.dart';
import '../services/baby_analysis_service.dart';
import '../services/video_frame_service.dart';
import '../services/notification_service.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final TextEditingController _codeController = TextEditingController();
  bool _isConnecting = false;
  bool _isConnected = false;
  RTCPeerConnection? _peerConnection;
  MediaStream? _remoteStream;
  final RTCVideoRenderer _renderer = RTCVideoRenderer();
  WebSocketChannel? _channel;
  String _status = 'Hazır';
  Timer? _reconnectTimer;
  
  // Bebek analizi için
  final BabyAnalysisService _analysisService = BabyAnalysisService();
  final VideoFrameService _frameService = VideoFrameService();
  BabyAnalysisResult? _lastAnalysis;
  StreamSubscription<BabyAnalysisResult>? _analysisSubscription;
  Timer? _analysisTimer;
  
  // Face Detection için
  final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(
      enableLandmarks: true,
      enableContours: true,
      enableClassification: true,
    ),
  );
  bool _isProcessingFrame = false;
  
  // Bildirim debounce için
  String? _lastNotifiedEyeStatus;
  DateTime? _lastNotificationTime;

  @override
  void initState() {
    super.initState();
    _renderer.initialize();
    _initializeAnalysis();
  }

  Future<void> _initializeAnalysis() async {
    await _analysisService.initialize();
    _analysisSubscription = _analysisService.analysisStream?.listen((result) {
      if (mounted) {
        setState(() {
          _lastAnalysis = result;
        });
        
        // Yüksek risk durumunda kritik uyarı göster
        if (result.riskLevel == RiskLevel.high) {
          NotificationService.showCriticalAlert(context, result.message);
        } else if (result.riskLevel == RiskLevel.medium) {
          NotificationService.showWarningAlert(context, result.message);
        }
      }
    });
  }

  @override
  void dispose() {
    _disconnect();
    _isProcessingFrame = false;
    _faceDetector.close();
    _renderer.dispose();
    _analysisSubscription?.cancel();
    _analysisTimer?.cancel();
    _analysisService.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final code = _codeController.text.trim();
    if (code.isEmpty) {
      _showError('Bağlantı kodu girin');
      return;
    }

    if (code.length != 6) {
      _showError('Bağlantı kodu 6 haneli olmalıdır');
      return;
    }

    setState(() {
      _isConnecting = true;
      _status = 'Signaling sunucusuna bağlanılıyor...';
    });

    try {
      // Network bilgilerini debug et
      NetworkConfig.printNetworkInfo();
      
      // Eski bağlantıyı temizle
      await _channel?.sink.close();
      
      // WebSocket bağlantısını kur
      final url = NetworkConfig.signalingUrl;
      debugPrint('🔗 Viewer: Signaling sunucusuna bağlanılıyor: $url');
      _channel = WebSocketChannel.connect(Uri.parse(url));
      debugPrint('✅ Viewer: WebSocket bağlantısı oluşturuldu');
      
      _channel!.stream.listen(
        (message) {
          _handleSignalingMessage(message);
        },
        onError: (error) {
          debugPrint('❌ Viewer: Signaling hatası: $error');
          _handleConnectionError();
        },
        onDone: () {
          debugPrint('❌ Viewer: Signaling bağlantısı kesildi');
          _handleConnectionClosed();
        },
        cancelOnError: false,
      );

      // Bağlantının kurulmasını bekle
      await Future.delayed(const Duration(milliseconds: 1000));

      // Viewer olarak kaydol
      final registerMessage = jsonEncode({
        'type': 'register',
        'role': 'viewer',
        'code': code,
      });
      debugPrint('📤 Viewer: Kayıt mesajı gönderiliyor: $registerMessage');
      _channel!.sink.add(registerMessage);

    } catch (e) {
      debugPrint('❌ Viewer: Bağlantı hatası: $e');
      setState(() {
        _status = 'Bağlantı hatası: $e';
        _isConnecting = false;
      });
      _showError('Signaling sunucusuna bağlanılamadı: $e');
    }
  }

  void _handleConnectionError() {
    debugPrint('🔄 Viewer: Bağlantı hatası - yeniden bağlanmaya çalışılıyor...');
    if (_isConnecting && mounted) {
      Timer(const Duration(seconds: 3), () {
        if (_isConnecting && mounted) {
          _connect();
        }
      });
    }
  }

  void _handleConnectionClosed() {
    debugPrint('🔄 Viewer: Bağlantı kapandı - yeniden bağlanmaya çalışılıyor...');
    if (_isConnecting && mounted) {
      Timer(const Duration(seconds: 3), () {
        if (_isConnecting && mounted) {
          _connect();
        }
      });
    }
  }

  Timer? _ownerWaitTimer;

  void _waitForOwner() {
    // Owner'ın bağlanmasını bekle, periyodik olarak kontrol et
    _ownerWaitTimer?.cancel();
    _ownerWaitTimer = Timer.periodic(const Duration(seconds: 3), (timer) {
      if (!mounted || _isConnected || !_isConnecting) {
        timer.cancel();
        return;
      }
      
      if (mounted) {
        setState(() {
          _status = 'Owner bekleniyor... (Kod: ${_codeController.text})';
        });
      }
      
      // Periyodik olarak sunucuya ping gönder
      if (_channel?.sink != null) {
        try {
          _channel!.sink.add(jsonEncode({
            'type': 'ping',
            'role': 'viewer',
            'code': _codeController.text.trim(),
          }));
          debugPrint('📤 Viewer: Ping gönderildi');
        } catch (e) {
          debugPrint('❌ Viewer: Ping gönderme hatası: $e');
        }
      }
    });
  }

  void _handleSignalingMessage(dynamic message) async {
    if (!mounted) return;
    
    try {
      debugPrint('📨 Viewer: Mesaj alındı: $message');
      final data = jsonDecode(message);
      
      switch (data['type']) {
        case 'connected':
          debugPrint('📨 Viewer: Connected mesajı alındı - Client ID: ${data['clientId']}');
          break;
          
        case 'registered':
          debugPrint('📨 Viewer: Registered mesajı alındı - hasOwner: ${data['hasOwner']}');
          if (data['hasOwner'] == true) {
            if (mounted) {
              setState(() {
                _status = 'Owner bulundu, WebRTC kuruluyor...';
              });
              
              // Owner bulundu bildirimi
              NotificationService.showSuccessNotification(
                context, 
                'Bebek kamerası bulundu! Bağlantı kuruluyor...'
              );
            }
            // Owner varsa hemen WebRTC'yi başlat
            await _initiateWebRTC();
          } else {
            if (mounted) {
              setState(() {
                _status = 'Owner henüz bağlanmadı, bekleniyor...';
              });
            }
            // Owner'ın bağlanmasını bekle
            _waitForOwner();
          }
          break;
        case 'offer':
          debugPrint('📨 Viewer: Offer mesajı alındı');
          // Eğer PeerConnection henüz oluşturulmamışsa, önce oluştur
          if (_peerConnection == null) {
            debugPrint('⚠️ Viewer: PeerConnection yok, önce oluşturuluyor...');
            await _initiateWebRTC();
            // Kısa bir gecikme ekle (PeerConnection'ın hazır olması için)
            await Future.delayed(const Duration(milliseconds: 100));
          }
          _handleOffer(data['sdp']);
          break;
        case 'answer':
          _handleAnswer(data['sdp']);
          break;
        case 'ice-candidate':
          _handleIceCandidate(data['candidate']);
          break;
        case 'owner-connected':
          debugPrint('📨 Viewer: Owner-connected mesajı alındı');
          if (mounted) {
            setState(() {
              _status = 'Owner bağlandı, WebRTC kuruluyor...';
            });
            
            // Owner bağlandı bildirimi
            NotificationService.showSuccessNotification(
              context, 
              'Bebek kamerası bağlandı! İzleme başladı.'
            );
          }
          // Owner bağlandığında WebRTC'yi başlat
          await _initiateWebRTC();
          break;
        case 'owner-left':
          if (mounted) {
            setState(() {
              _status = 'Owner ayrıldı';
              _isConnected = false;
              _isConnecting = false;
            });
            
            // Owner ayrıldı bildirimi
            NotificationService.showWarningAlert(
              context, 
              'Bebek kamerası bağlantısı kesildi!'
            );
          }
          break;
        case 'analysis-result':
          _handleAnalysisResult(data);
          break;
        case 'risk-alert':
          _handleRiskAlert(data);
          break;
        case 'pong':
          debugPrint('📨 Viewer: Pong mesajı alındı - hasOwner: ${data['hasOwner']}');
          if (data['hasOwner'] == true) {
            // Owner bulundu, WebRTC'yi başlat
            if (mounted) {
              setState(() {
                _status = 'Owner bulundu! WebRTC kuruluyor...';
              });
            }
            await _initiateWebRTC();
          }
          break;
        case 'error':
          if (mounted) {
            setState(() {
              _status = 'Hata: ${data['message']}';
              _isConnecting = false;
            });
            _showError(data['message']);
          }
          break;
      }
    } catch (e) {
      print('Signaling mesaj hatası: $e');
    }
  }

  Future<void> _initiateWebRTC() async {
    if (!mounted) return;
    
    try {
      final config = {
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
        ]
      };

      _peerConnection = await createPeerConnection(config);

      // Remote track geldiğinde (onAddStream yerine onTrack)
      _peerConnection!.onTrack = (event) {
        if (event.streams.isNotEmpty && mounted) {
          setState(() {
            _remoteStream = event.streams[0];
            _renderer.srcObject = _remoteStream;
            _isConnected = true;
            _isConnecting = false;
            _status = 'Bağlantı kuruldu!';
          });
          
          // Video bağlantısı kuruldu bildirimi
          NotificationService.showSuccessNotification(
            context, 
            'Video bağlantısı kuruldu! Bebek izleme aktif.'
          );
          
          // Test bildirimi
          Future.delayed(const Duration(seconds: 3), () {
            if (mounted) {
              NotificationService.showInfoNotification(
                context, 
                'Ebeveyn izleme ekranı hazır! Face detection sonuçları burada görünecek.'
              );
            }
          });
          
          // Video stream bağlandığında bebek analizini başlat
          _startBabyAnalysis();
        }
      };

      // ICE candidate'ları gönder
      _peerConnection!.onIceCandidate = (candidate) {
        _channel?.sink.add(jsonEncode({
          'type': 'ice-candidate',
          'candidate': candidate.toMap(),
        }));
      };

      if (mounted) {
        setState(() {
          _status = 'WebRTC hazır, offer bekleniyor...';
        });
      }

    } catch (e) {
      if (mounted) {
        setState(() {
          _status = 'WebRTC hatası: $e';
          _isConnecting = false;
        });
        _showError('WebRTC başlatılamadı: $e');
      }
    }
  }

  Future<void> _handleOffer(String sdp) async {
    if (!mounted) return;
    
    debugPrint('🎯 Viewer: Offer alındı, işleniyor...');
    
    try {
      if (_peerConnection == null) {
        debugPrint('❌ Viewer: PeerConnection null!');
        return;
      }
      
      final offer = RTCSessionDescription(sdp, 'offer');
      debugPrint('📥 Viewer: Remote description ayarlanıyor...');
      await _peerConnection!.setRemoteDescription(offer);
      
      debugPrint('🔧 Viewer: Answer oluşturuluyor...');
      final answer = await _peerConnection!.createAnswer();
      await _peerConnection!.setLocalDescription(answer);

      debugPrint('📤 Viewer: Answer gönderiliyor...');
      _channel?.sink.add(jsonEncode({
        'type': 'answer',
        'sdp': answer.sdp,
      }));
      
      debugPrint('✅ Viewer: Answer başarıyla gönderildi!');

      if (mounted) {
        setState(() {
          _status = 'WebRTC yanıtı gönderildi';
        });
      }

    } catch (e) {
      debugPrint('❌ Viewer: Offer işleme hatası: $e');
      if (mounted) {
        setState(() {
          _status = 'Offer işleme hatası: $e';
        });
      }
    }
  }

  Future<void> _handleAnswer(String sdp) async {
    if (!mounted) return;
    
    try {
      final answer = RTCSessionDescription(sdp, 'answer');
      await _peerConnection!.setRemoteDescription(answer);
      
      if (mounted) {
        setState(() {
          _status = 'WebRTC bağlantısı kuruldu!';
        });
      }

    } catch (e) {
      if (mounted) {
        setState(() {
          _status = 'Answer işleme hatası: $e';
        });
      }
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


  void _disconnect() {
    // Timer'ları iptal et
    _reconnectTimer?.cancel();
    _ownerWaitTimer?.cancel();
    _analysisTimer?.cancel();
    
    // Kaynakları temizle
    _channel?.sink.close();
    _peerConnection?.close();
    _renderer.srcObject = null;
    _remoteStream = null;
    
    _peerConnection = null;
    _channel = null;

    // Sadece widget hala mount edilmişse setState çağır
    if (mounted) {
      setState(() {
        _isConnected = false;
        _isConnecting = false;
        _status = 'Bağlantı kesildi';
      });
    }
  }

  void _handleAnalysisResult(Map<String, dynamic> data) {
    if (!mounted) return;
    
    debugPrint('📊 Viewer: Analiz sonucu alındı: ${data['message']}');
    
    final message = data['message'] ?? 'Bilinmeyen durum';
    final riskLevelStr = data['riskLevel'] ?? 'RiskLevel.low';
    final confidence = (data['confidence'] ?? 0.0) as double;
    final positionStr = data['position'] ?? 'BabyPosition.unknown';
    final eyeStateStr = data['eyeState'] ?? 'EyeState.unknown';
    final faceDetected = data['faceDetected'] ?? false;
    
    // String'den RiskLevel enum'a dönüştür
    RiskLevel riskLevel;
    if (riskLevelStr.toString().contains('high')) {
      riskLevel = RiskLevel.high;
    } else if (riskLevelStr.toString().contains('medium')) {
      riskLevel = RiskLevel.medium;
    } else {
      riskLevel = RiskLevel.low;
    }
    
    // String'den BabyPosition enum'a dönüştür
    BabyPosition position;
    if (positionStr.toString().contains('faceDown')) {
      position = BabyPosition.faceDown;
    } else if (positionStr.toString().contains('sideways')) {
      position = BabyPosition.sideways;
    } else if (positionStr.toString().contains('eyesClosed')) {
      position = BabyPosition.eyesClosed;
    } else if (positionStr.toString().contains('safe')) {
      position = BabyPosition.safe;
    } else {
      position = BabyPosition.unknown;
    }
    
    // String'den EyeState enum'a dönüştür
    EyeState eyeState;
    if (eyeStateStr.toString().contains('open')) {
      eyeState = EyeState.open;
    } else if (eyeStateStr.toString().contains('closed')) {
      eyeState = EyeState.closed;
    } else {
      eyeState = EyeState.unknown;
    }
    
    // Analiz sonucunu güncelle
    if (mounted) {
      setState(() {
        _lastAnalysis = BabyAnalysisResult(
          position: position,
          riskLevel: riskLevel,
          eyeState: eyeState,
          confidence: confidence,
          message: message,
          faceDetected: faceDetected,
        );
      });
      
      // Risk seviyesine göre bildirim göster
      if (riskLevel == RiskLevel.high) {
        NotificationService.showCriticalAlert(context, message);
      } else if (riskLevel == RiskLevel.medium) {
        NotificationService.showWarningAlert(context, message);
      } else if (riskLevel == RiskLevel.low) {
        // Göz durumuna göre özel bildirimler (debounce ile)
        if (eyeState == EyeState.closed) {
          _showEyeStatusNotification('😴 GÖZLER KAPALI', 'Bebek uyuyor - Gözler kapalı');
        } else if (eyeState == EyeState.open) {
          _showEyeStatusNotification('👀 GÖZLER AÇIK', 'Bebek uyanık - Gözler açık');
        } else if (eyeState == EyeState.unknown) {
          _showEyeStatusNotification('😐 Yarı Açık', 'Göz durumu belirsiz - Yarı açık');
        }
      }
    }
  }

  void _handleRiskAlert(Map<String, dynamic> data) {
    if (!mounted) return;
    
    final message = data['message'] ?? 'Bilinmeyen risk';
    final riskLevelStr = data['riskLevel'] ?? 'low';
    final confidence = (data['confidence'] ?? 0.0) as double;
    final positionStr = data['position'] ?? 'unknown';
    
    // String'den RiskLevel enum'a dönüştür
    RiskLevel riskLevel;
    switch (riskLevelStr.toString().toLowerCase()) {
      case 'high':
      case 'risklevel.high':
        riskLevel = RiskLevel.high;
        break;
      case 'medium':
      case 'risklevel.medium':
        riskLevel = RiskLevel.medium;
        break;
      default:
        riskLevel = RiskLevel.low;
    }
    
    // String'den BabyPosition enum'a dönüştür
    BabyPosition position;
    switch (positionStr.toString().toLowerCase()) {
      case 'facedown':
      case 'babyposition.facedown':
        position = BabyPosition.faceDown;
        break;
      case 'safe':
      case 'babyposition.safe':
        position = BabyPosition.safe;
        break;
      case 'sideways':
      case 'babyposition.sideways':
        position = BabyPosition.sideways;
        break;
      case 'eyesclosed':
      case 'babyposition.eyesclosed':
        position = BabyPosition.eyesClosed;
        break;
      default:
        position = BabyPosition.unknown;
    }
    
    // Analiz sonucunu güncelle
    if (mounted) {
      setState(() {
        _lastAnalysis = BabyAnalysisResult(
          position: position,
          riskLevel: riskLevel,
          eyeState: EyeState.unknown,
          confidence: confidence,
          message: message,
          faceDetected: true,
          timestamp: DateTime.now(),
        );
      });
    }
    
    // Risk seviyesine göre farklı bildirimler
    if (riskLevel == RiskLevel.high) {
      NotificationService.showCriticalAlert(context, message);
    } else if (riskLevel == RiskLevel.medium) {
      NotificationService.showWarningAlert(context, message);
    }
  }

  void _startBabyAnalysis() {
    debugPrint('✅ Viewer: Face detection başlatılıyor...');
    
    // Eski analiz timer'ını iptal et
    _analysisTimer?.cancel();
    
    // Periyodik olarak video frame'lerini analiz et
    _analysisTimer = Timer.periodic(const Duration(milliseconds: 1000), (timer) {
      if (_isConnected && !_isProcessingFrame && mounted) {
        _processVideoFrame();
      }
    });
  }

  Future<void> _processVideoFrame() async {
    if (_isProcessingFrame || !_isConnected || !mounted) return;
    
    _isProcessingFrame = true;
    
    try {
      // Video frame'ini yakala
      final frameData = await _captureVideoFrame();
      if (frameData != null) {
        // Face detection yap
        await _performFaceDetection(frameData);
      }
    } catch (e) {
      debugPrint('❌ Frame processing hatası: $e');
    } finally {
      _isProcessingFrame = false;
    }
  }

  Future<Uint8List?> _captureVideoFrame() async {
    try {
      return await _frameService.captureFrameFromRenderer(_renderer);
    } catch (e) {
      debugPrint('Frame capture error: $e');
      return null;
    }
  }

  Future<void> _performFaceDetection(Uint8List frameData) async {
    try {
      // Frame data'yı InputImage'e çevir
      final inputImage = InputImage.fromBytes(
        bytes: frameData,
        metadata: InputImageMetadata(
          size: const Size(640, 480), // Varsayılan boyut
          rotation: InputImageRotation.rotation0deg,
          format: InputImageFormat.nv21,
          bytesPerRow: 640,
        ),
      );

      // Yüz tespiti yap
      final faces = await _faceDetector.processImage(inputImage);
      
      if (faces.isEmpty) {
        _handleNoFaceDetected();
        return;
      }

      final face = faces.first;
      _analyzeFace(face);
      
    } catch (e) {
      debugPrint('❌ Face detection hatası: $e');
    }
  }

  void _handleNoFaceDetected() {
    if (mounted) {
      setState(() {
        _lastAnalysis = BabyAnalysisResult(
          position: BabyPosition.unknown,
          riskLevel: RiskLevel.low,
          eyeState: EyeState.unknown,
          confidence: 0.0,
          message: '❌ YÜZ BULUNAMADI - Bebek kamera görüş alanında değil',
          faceDetected: false,
        );
      });
      
      _showFaceDetectionNotification(
        '❌ YÜZ BULUNAMADI',
        RiskLevel.low,
        false,
        EyeState.unknown,
      );
    }
  }

  void _analyzeFace(Face face) {
    // Göz durumunu kontrol et
    final leftEyeOpen = face.leftEyeOpenProbability;
    final rightEyeOpen = face.rightEyeOpenProbability;
    
    // Eğer göz verileri yoksa
    if (leftEyeOpen == null || rightEyeOpen == null) {
      _handleNoEyeData();
      return;
    }
    
    final avgEyeOpen = (leftEyeOpen + rightEyeOpen) / 2;
    
    EyeState eyeState;
    RiskLevel riskLevel;
    String message;
    
    // Daha hassas eşikler
    if (avgEyeOpen < 0.2) {
      // Gözler TAMAMEN kapalı
      eyeState = EyeState.closed;
      riskLevel = RiskLevel.low;
      message = '😴 GÖZLER KAPALI - Bebek uyuyor';
    } else if (avgEyeOpen > 0.5) {
      // Gözler açık
      eyeState = EyeState.open;
      riskLevel = RiskLevel.low;
      message = '👀 GÖZLER AÇIK - Bebek uyanık';
    } else {
      // Yarı açık (kırpma, belirsiz)
      eyeState = EyeState.unknown;
      riskLevel = RiskLevel.low;
      message = '😐 Gözler yarı açık';
    }
    
    // Baş dönüşünü kontrol et (yüzükoyun/yana dönük)
    final headEulerAngleY = face.headEulerAngleY ?? 0.0;
    final headEulerAngleZ = face.headEulerAngleZ ?? 0.0;
    
    if (headEulerAngleY.abs() > 50) {
      riskLevel = RiskLevel.medium;
      message = '⚠️ YANA DÖNÜK: Bebek yan yatıyor';
    } else if (headEulerAngleZ.abs() > 70) {
      riskLevel = RiskLevel.high;
      message = '🚨 TEHLİKE: Yüzükoyun!';
    }
    
    // Analiz sonucunu güncelle
    if (mounted) {
      setState(() {
        _lastAnalysis = BabyAnalysisResult(
          position: riskLevel == RiskLevel.high ? BabyPosition.faceDown : 
                   riskLevel == RiskLevel.medium ? BabyPosition.sideways : BabyPosition.safe,
          riskLevel: riskLevel,
          eyeState: eyeState,
          confidence: avgEyeOpen,
          message: message,
          faceDetected: true,
        );
      });
    }
    
    // Bildirimi göster
    _showFaceDetectionNotification(message, riskLevel, true, eyeState);
  }

  void _handleNoEyeData() {
    if (mounted) {
      setState(() {
        _lastAnalysis = BabyAnalysisResult(
          position: BabyPosition.unknown,
          riskLevel: RiskLevel.medium,
          eyeState: EyeState.unknown,
          confidence: 0.0,
          message: '⚠️ GÖZ VERİSİ YOK - Bebek pozisyonunu kontrol edin',
          faceDetected: true,
        );
      });
      
      _showFaceDetectionNotification(
        '⚠️ GÖZ VERİSİ YOK',
        RiskLevel.medium,
        true,
        EyeState.unknown,
      );
    }
  }


  Color _getRiskColor(RiskLevel riskLevel) {
    switch (riskLevel) {
      case RiskLevel.low:
        return Colors.green;
      case RiskLevel.medium:
        return Colors.orange;
      case RiskLevel.high:
        return Colors.red;
    }
  }

  IconData _getRiskIcon(RiskLevel riskLevel) {
    switch (riskLevel) {
      case RiskLevel.low:
        return Icons.check_circle;
      case RiskLevel.medium:
        return Icons.warning;
      case RiskLevel.high:
        return Icons.dangerous;
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.red,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  void _showFaceDetectionNotification(String message, RiskLevel riskLevel, bool faceDetected, EyeState eyeState) {
    if (!mounted) return;
    
    // Yüz bulunamadı durumu
    if (!faceDetected) {
      _showEyeStatusNotification('❌ YÜZ BULUNAMADI', 'Bebek kamera görüş alanında değil');
      return;
    }
    
    // Risk seviyesine göre bildirim göster
    if (riskLevel == RiskLevel.high) {
      NotificationService.showCriticalAlert(context, message);
    } else if (riskLevel == RiskLevel.medium) {
      NotificationService.showWarningAlert(context, message);
    } else if (riskLevel == RiskLevel.low) {
      // Göz durumuna göre özel bildirimler (debounce ile)
      if (eyeState == EyeState.closed) {
        _showEyeStatusNotification('😴 GÖZLER KAPALI', 'Bebek uyuyor - Gözler kapalı');
      } else if (eyeState == EyeState.open) {
        _showEyeStatusNotification('👀 GÖZLER AÇIK', 'Bebek uyanık - Gözler açık');
      } else if (eyeState == EyeState.unknown) {
        _showEyeStatusNotification('😐 Yarı Açık', 'Göz durumu belirsiz - Yarı açık');
      }
    }
    
    // Göz verisi yok durumu için özel bildirim
    if (message.contains('Göz verileri alınamadı') || message.contains('Göz durumu tespit edilemiyor')) {
      _showEyeStatusNotification('⚠️ GÖZ VERİSİ YOK', 'Bebek pozisyonunu kontrol edin');
    }
  }

  void _showEyeStatusNotification(String status, String message) {
    // Aynı durum için çok sık bildirim göndermeyi önle
    final now = DateTime.now();
    if (_lastNotifiedEyeStatus == status && 
        _lastNotificationTime != null && 
        now.difference(_lastNotificationTime!).inSeconds < 3) {
      return; // 3 saniye içinde aynı bildirimi tekrar gönderme
    }
    
    _lastNotifiedEyeStatus = status;
    _lastNotificationTime = now;
    
    // SnackBar bildirimi göster
    if (status.contains('KAPALI')) {
      NotificationService.showInfoNotification(context, message);
    } else if (status.contains('AÇIK')) {
      NotificationService.showSuccessNotification(context, message);
    } else {
      NotificationService.showInfoNotification(context, message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Evebeyn İzleme Ekranı'),
        centerTitle: true,
        elevation: 0,
        backgroundColor: Colors.transparent,
        foregroundColor: isDark ? Colors.white : const Color(0xFF10B981),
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
              mainAxisSize: MainAxisSize.min,
              children: [
                // BÜYÜK ANALİZ BİLDİRİMİ (EN ÜSTTE) - DAHA DA BÜYÜK VE DİKKAT ÇEKİCİ
                if (_lastAnalysis != null && _isConnected) ...[
                  Container(
                    padding: const EdgeInsets.all(40),
                    decoration: BoxDecoration(
                      color: _getRiskColor(_lastAnalysis!.riskLevel).withOpacity(0.2),
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                        color: _getRiskColor(_lastAnalysis!.riskLevel),
                        width: 4,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: _getRiskColor(_lastAnalysis!.riskLevel).withOpacity(0.5),
                          blurRadius: 40,
                          offset: const Offset(0, 20),
                        ),
                        BoxShadow(
                          color: _getRiskColor(_lastAnalysis!.riskLevel).withOpacity(0.3),
                          blurRadius: 20,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        // Risk seviyesi ikonu
                        Container(
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            color: _getRiskColor(_lastAnalysis!.riskLevel).withOpacity(0.2),
                            borderRadius: BorderRadius.circular(50),
                          ),
                          child: Icon(
                            _getRiskIcon(_lastAnalysis!.riskLevel),
                            size: 60,
                            color: _getRiskColor(_lastAnalysis!.riskLevel),
                          ),
                        ),
                        
                        const SizedBox(height: 24),
                        
                        // Ana mesaj - DAHA BÜYÜK
                        Text(
                          _lastAnalysis!.message,
                          style: TextStyle(
                            fontSize: 42,
                            fontWeight: FontWeight.bold,
                            color: _getRiskColor(_lastAnalysis!.riskLevel),
                            height: 1.2,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        
                        const SizedBox(height: 20),
                        
                        // Risk seviyesi etiketi
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                          decoration: BoxDecoration(
                            color: _getRiskColor(_lastAnalysis!.riskLevel),
                            borderRadius: BorderRadius.circular(25),
                          ),
                          child: Text(
                            _lastAnalysis!.riskLevel == RiskLevel.high ? 'YÜKSEK RİSK' :
                            _lastAnalysis!.riskLevel == RiskLevel.medium ? 'ORTA RİSK' : 'DÜŞÜK RİSK',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        
                        const SizedBox(height: 20),
                        
                        // Confidence bar - DAHA BÜYÜK
                        if (_lastAnalysis!.faceDetected) ...[
                          Text(
                            'Tespit Güveni: ${(_lastAnalysis!.confidence * 100).toInt()}%',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w600,
                              color: isDark ? Colors.white70 : const Color(0xFF6B7280),
                            ),
                          ),
                          const SizedBox(height: 16),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(15),
                            child: LinearProgressIndicator(
                              value: _lastAnalysis!.confidence,
                              minHeight: 16,
                              backgroundColor: isDark 
                                  ? Colors.white.withOpacity(0.1) 
                                  : Colors.black.withOpacity(0.1),
                              valueColor: AlwaysStoppedAnimation<Color>(
                                _getRiskColor(_lastAnalysis!.riskLevel),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  
                  const SizedBox(height: 32),
                ],

                // Video görüntüsü veya placeholder
                if (_isConnected && _remoteStream != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        width: double.infinity,
                        height: MediaQuery.of(context).size.height * 0.3, // Daha küçük yap
                        constraints: const BoxConstraints(
                          minHeight: 200,
                          maxHeight: 350,
                        ),
                        child: RTCVideoView(_renderer),
                      ),
                    )
                else
                  Container(
                    padding: const EdgeInsets.all(32),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withOpacity(0.1),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      _isConnected ? Icons.videocam : Icons.link_rounded,
                      size: 80,
                      color: const Color(0xFF10B981),
                    ),
                  ),
                
                const SizedBox(height: 32),

                // Başlık
                Text(
                  _isConnected ? 'Bebek Kamerası' : 'Bebek Kamerasına Bağlan',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : const Color(0xFF1F2937),
                  ),
                ),
                
                const SizedBox(height: 12),
                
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

                // Bebek analiz sonucu (bağlantı varsa)
                if (_isConnected && _lastAnalysis != null) ...[
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: _getRiskColor(_lastAnalysis!.riskLevel).withOpacity(0.1),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: _getRiskColor(_lastAnalysis!.riskLevel).withOpacity(0.3),
                        width: 2,
                      ),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Icon(
                              _getRiskIcon(_lastAnalysis!.riskLevel),
                              color: _getRiskColor(_lastAnalysis!.riskLevel),
                              size: 28,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Bebek Durumu',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: isDark ? Colors.white70 : const Color(0xFF6B7280),
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _lastAnalysis!.message,
                                    style: TextStyle(
                                      fontSize: 16,
                                      color: _getRiskColor(_lastAnalysis!.riskLevel),
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: _getRiskColor(_lastAnalysis!.riskLevel).withOpacity(0.2),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                '${(_lastAnalysis!.confidence * 100).toInt()}%',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: _getRiskColor(_lastAnalysis!.riskLevel),
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                ],

                // Test butonları (bağlantı varsa)
                if (_isConnected) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () {
                            NotificationService.showInfoNotification(
                              context, 
                              'Test: Gözler kapalı bildirimi'
                            );
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.blue,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text('Test: Gözler Kapalı'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () {
                            NotificationService.showSuccessNotification(
                              context, 
                              'Test: Gözler açık bildirimi'
                            );
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.green,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text('Test: Gözler Açık'),
                        ),
                      ),
                    ],
                  ),
                  
                  const SizedBox(height: 12),
                  
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () {
                        NotificationService.showCriticalAlert(
                          context, 
                          'Test: Kritik uyarı bildirimi'
                        );
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Test: Kritik Uyarı'),
                    ),
                  ),
                ],

                // Bağlantı kodu girişi (bağlantı yoksa)
                if (!_isConnected) ...[
                  TextField(
                    controller: _codeController,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    maxLength: 6,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w500,
                      color: isDark ? Colors.white : const Color(0xFF1F2937),
                    ),
                    decoration: InputDecoration(
                      hintText: 'Bağlantı Kodu',
                      hintStyle: TextStyle(
                        color: isDark ? Colors.white38 : Colors.grey,
                      ),
                      filled: true,
                      fillColor: isDark ? const Color(0xFF374151) : Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(
                          color: Color(0xFF10B981),
                          width: 2,
                        ),
                      ),
                      prefixIcon: const Icon(Icons.key, color: Color(0xFF10B981)),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () => _codeController.clear(),
                      ),
                      counterText: '', // Karakter sayacını gizle
                    ),
                  ),
                  const SizedBox(height: 24),
                ],

                // Bağlan/Bağlantıyı Kes butonu
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _isConnecting
                        ? null
                        : (_isConnected ? _disconnect : _connect),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _isConnected
                          ? const Color(0xFFEF4444)
                          : const Color(0xFF10B981),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFF10B981).withOpacity(0.6),
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      elevation: 0,
                    ),
                    child: _isConnecting
                        ? const SizedBox(
                            height: 24,
                            width: 24,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : Text(
                            _isConnected ? 'Bağlantıyı Kes' : 'Bağlan',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                ),

                const SizedBox(height: 16),

                // Bilgi metni
                if (!_isConnected)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      'Bebek kamerasının bağlantı kodunu girin. Kod 6 haneli sayısal bir koddur.',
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
