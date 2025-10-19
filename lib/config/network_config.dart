import 'dart:io';
import 'package:flutter/foundation.dart';

class NetworkConfig {
  // ⚠️ ÖNEMLI: Gerçek cihazda test ederken bu değeri bilgisayarınızın IP adresine değiştirin
  // Örnek: Windows'ta "ipconfig" veya Mac/Linux'ta "ifconfig" ile IP adresinizi öğrenin
  static const String _localNetworkIp = '192.168.1.100'; // Buraya kendi IP'nizi yazın
  
  // Debug: Gerçek cihaz için manuel IP kullanmak isterseniz true yapın
  static const bool _useRealDeviceIp = false;
  
  // Signaling sunucusu URL'sini platform ve çalışma ortamına göre otomatik seç
  static String get signalingUrl {
    // Manuel olarak gerçek cihaz IP'si kullanımı aktifse
    if (_useRealDeviceIp) {
      return 'ws://$_localNetworkIp:9090';
    }
    
    // Web platformunda
    if (kIsWeb) {
      return 'ws://localhost:9090';
    }
    
    // Android emülatör - 10.0.2.2 localhost'a işaret eder
    if (Platform.isAndroid) {
      return 'ws://10.0.2.2:9090';
    }
    
    // iOS simulator için localhost
    if (Platform.isIOS) {
      return 'ws://localhost:9090';
    }
    
    // Diğer platformlar (Windows, macOS, Linux desktop)
    return 'ws://localhost:9090';
  }
  
  // WebRTC STUN sunucuları
  static const List<Map<String, String>> iceServers = [
    {'urls': 'stun:stun.l.google.com:19302'},
    {'urls': 'stun:stun1.l.google.com:19302'},
    {'urls': 'stun:stun2.l.google.com:19302'},
  ];
  
  // TURN sunucuları (opsiyonel - NAT geçişi için)
  // static const List<Map<String, String>> turnServers = [
  //   {
  //     'urls': 'turn:your-turn-server.com:3478',
  //     'username': 'your-username',
  //     'credential': 'your-password',
  //   },
  // ];
  
  // Video ayarları
  static const Map<String, dynamic> videoConstraints = {
    'width': {'ideal': 640},
    'height': {'ideal': 480},
    'facingMode': 'environment', // Arka kamera
    'frameRate': {'ideal': 30},
  };
  
  // Audio ayarları (bebek izleme için genelde kapalı)
  static const Map<String, dynamic> audioConstraints = {
    'audio': false,
  };
  
  // Bağlantı timeout'ları
  static const Duration connectionTimeout = Duration(seconds: 10);
  static const Duration iceGatheringTimeout = Duration(seconds: 5);
  
  // Yeniden bağlanma ayarları
  static const Duration reconnectInterval = Duration(seconds: 3);
  static const int maxReconnectAttempts = 5;
}