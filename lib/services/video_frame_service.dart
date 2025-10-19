import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:image/image.dart' as img;

class VideoFrameService {
  static final VideoFrameService _instance = VideoFrameService._internal();
  factory VideoFrameService() => _instance;
  VideoFrameService._internal();

  // RTCVideoRenderer'dan frame yakala
  Future<Uint8List?> captureFrameFromRenderer(RTCVideoRenderer renderer) async {
    try {
      if (renderer.srcObject == null) {
        debugPrint('⚠️ Renderer source objesi yok');
        return null;
      }

      // Video track'leri kontrol et
      final videoTracks = renderer.srcObject!.getVideoTracks();
      if (videoTracks.isEmpty) {
        debugPrint('⚠️ Video track bulunamadı');
        return null;
      }

      final videoTrack = videoTracks.first;
      
      // Android/iOS'da renderer'dan görüntüyü yakalamaya çalış
      try {
        // Renderer'ın texture ID'sini kontrol et
        if (renderer.textureId != null && renderer.textureId! > 0) {
          debugPrint('📸 Texture ID: ${renderer.textureId}');
          
          // NOT: Flutter WebRTC'nin captureFrame metodu sınırlı destek veriyor
          // Gerçek uygulamada platform channel ile native tarafta frame capture yapılmalı
          
          // Şimdilik renderer'dan alınan video boyutlarını kullanarak
          // dummy bir frame oluşturuyoruz
          final width = renderer.videoWidth > 0 ? renderer.videoWidth : 640;
          final height = renderer.videoHeight > 0 ? renderer.videoHeight : 480;
          
          debugPrint('📐 Video boyutu: ${width}x${height}');
          
          // Gerçek frame capture için native implementation gerekiyor
          return _createDummyFrame(width: width, height: height);
        }
      } catch (e) {
        debugPrint('⚠️ Texture capture başarısız: $e');
      }
      
      // Fallback: Dummy frame
      return _createDummyFrame();
      
    } catch (e) {
      debugPrint('❌ Frame capture error: $e');
      return null;
    }
  }
  
  // Test için dummy frame oluştur
  Uint8List _createDummyFrame({int width = 640, int height = 480}) {
    final ySize = width * height;
    final uvSize = ySize ~/ 4;
    final frameSize = ySize + uvSize * 2;
    
    final frame = Uint8List(frameSize);
    // Y plane
    for (int i = 0; i < ySize; i++) {
      frame[i] = 128;
    }
    // U ve V plane
    for (int i = ySize; i < frameSize; i++) {
      frame[i] = 128;
    }
    
    return frame;
  }

  // Native platform için frame capture
  Future<Uint8List?> _captureFrameNative(RTCVideoRenderer renderer) async {
    try {
      // RTCVideoRenderer'ın texture'ından görüntü al
      // Bu Flutter WebRTC plugin'inin native metodunu kullanır
      
      // Geçici çözüm: Renderer'dan screenshot al
      // NOT: Bu optimal değil ama çalışır
      
      // Basit bir test frame'i döndür (640x480, YUV420 formatında)
      // Gerçek implementasyonda native kod gerekir
      
      final width = 640;
      final height = 480;
      
      // Dummy YUV420 frame oluştur (gerçek implementasyon için)
      // Bu sadece test amaçlı, gerçekte renderer'dan alınmalı
      final ySize = width * height;
      final uvSize = ySize ~/ 4;
      final frameSize = ySize + uvSize * 2;
      
      final dummyFrame = Uint8List(frameSize);
      // Y plane (parlaklık)
      for (int i = 0; i < ySize; i++) {
        dummyFrame[i] = 128; // Gri
      }
      // U ve V plane
      for (int i = ySize; i < frameSize; i++) {
        dummyFrame[i] = 128;
      }
      
      return dummyFrame;
      
    } catch (e) {
      debugPrint('❌ Native frame capture error: $e');
      return null;
    }
  }

  // MediaStream'den frame yakala
  Future<Uint8List?> captureFrameFromStream(MediaStream stream) async {
    try {
      // Video track'i al
      final videoTracks = stream.getVideoTracks();
      if (videoTracks.isEmpty) return null;

      // İlk video track'ten frame al
      return null; // Platform specific implementation gerekli
      
    } catch (e) {
      debugPrint('Stream frame capture error: $e');
      return null;
    }
  }

  // Frame'i yeniden boyutlandır
  Future<Uint8List?> resizeFrame(Uint8List imageData, int targetWidth, int targetHeight) async {
    try {
      return imageData; // Şimdilik orijinal boyutta
    } catch (e) {
      debugPrint('Frame resize error: $e');
      return null;
    }
  }

  // Frame'i AI model için hazırla
  Future<List<double>?> preprocessFrameForAI(Uint8List imageData) async {
    try {
      final List<double> rgbArray = [];
      for (int i = 0; i < imageData.length && i < 224 * 224 * 3; i++) {
        rgbArray.add(imageData[i % imageData.length] / 255.0);
      }
      return rgbArray;
    } catch (e) {
      debugPrint('Frame preprocessing error: $e');
      return null;
    }
  }
}
