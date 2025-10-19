import 'dart:typed_data';
import 'dart:async';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

enum BabyPosition {
  safe,      // Yüz görünüyor, gözler açık - güvenli
  eyesClosed, // Gözler kapalı - uyku
  faceDown,  // Yüz aşağı - yüksek risk
  sideways,  // Yana dönük
  unknown    // Yüz tespit edilemedi
}

enum RiskLevel {
  low,       // Güvenli durum
  medium,    // Orta risk
  high       // Yüksek risk
}

enum EyeState {
  open,      // Gözler açık
  closed,    // Gözler kapalı
  unknown    // Belirsiz
}

class BabyAnalysisResult {
  final BabyPosition position;
  final RiskLevel riskLevel;
  final EyeState eyeState;
  final double confidence;
  final String message;
  final DateTime timestamp;
  final bool faceDetected;

  BabyAnalysisResult({
    required this.position,
    required this.riskLevel,
    required this.eyeState,
    required this.confidence,
    required this.message,
    required this.faceDetected,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();
}

class BabyAnalysisService {
  bool _isInitialized = false;
  FaceDetector? _faceDetector;
  final StreamController<BabyAnalysisResult> _analysisController = 
      StreamController<BabyAnalysisResult>.broadcast();
  
  // Son durum takibi (bildirim spam'ini önlemek için)
  EyeState? _lastEyeState;
  BabyPosition? _lastPosition;
  
  Stream<BabyAnalysisResult>? get analysisStream => 
      _isInitialized ? _analysisController.stream : null;

  Future<void> initialize() async {
    try {
      // Face Detector'ı yapılandır
      final options = FaceDetectorOptions(
        enableContours: true,
        enableClassification: true, // Göz açık/kapalı tespiti için
        enableLandmarks: true,
        enableTracking: false,
        minFaceSize: 0.1,
        performanceMode: FaceDetectorMode.fast,
      );
      
      _faceDetector = FaceDetector(options: options);
      _isInitialized = true;
      debugPrint('✅ BabyAnalysisService initialized with ML Kit');
    } catch (e) {
      debugPrint('❌ BabyAnalysisService initialization failed: $e');
    }
  }

  Future<void> analyzeFrame(Uint8List imageData) async {
    if (!_isInitialized || _faceDetector == null) return;

    try {
      // Image preprocessing için InputImage oluştur
      final inputImage = InputImage.fromBytes(
        bytes: imageData,
        metadata: InputImageMetadata(
          size: const Size(640, 480), // Video çözünürlüğü
          rotation: InputImageRotation.rotation0deg,
          format: InputImageFormat.yuv420,
          bytesPerRow: 640,
        ),
      );

      // Yüz tespiti yap
      final faces = await _faceDetector!.processImage(inputImage);
      
      if (faces.isEmpty) {
        // Yüz bulunamadı
        _analysisController.add(BabyAnalysisResult(
          position: BabyPosition.unknown,
          riskLevel: RiskLevel.medium,
          eyeState: EyeState.unknown,
          confidence: 0.0,
          message: '⚠️ Yüz tespit edilemedi',
          faceDetected: false,
        ));
        return;
      }

      // İlk yüzü analiz et (en büyük yüz olmalı - bebek)
      final face = faces.first;
      final result = _analyzeFace(face);
      
      // Durum değişikliklerini bildir
      if (_hasSignificantChange(result)) {
        _analysisController.add(result);
        _lastEyeState = result.eyeState;
        _lastPosition = result.position;
      }

    } catch (e) {
      debugPrint('❌ Frame analysis error: $e');
    }
  }

  BabyAnalysisResult _analyzeFace(Face face) {
    // Göz durumunu kontrol et
    final leftEyeOpen = face.leftEyeOpenProbability ?? 0.0;
    final rightEyeOpen = face.rightEyeOpenProbability ?? 0.0;
    final avgEyeOpen = (leftEyeOpen + rightEyeOpen) / 2;

    EyeState eyeState;
    if (avgEyeOpen > 0.6) {
      eyeState = EyeState.open;
    } else if (avgEyeOpen < 0.3) {
      eyeState = EyeState.closed;
    } else {
      eyeState = EyeState.unknown;
    }

    // Kafa pozisyonunu kontrol et
    final headEulerAngleY = face.headEulerAngleY ?? 0.0; // Sağa-sola dönme
    final headEulerAngleZ = face.headEulerAngleZ ?? 0.0; // Yan yatma
    final headEulerAngleX = face.headEulerAngleX ?? 0.0; // Yukarı-aşağı

    BabyPosition position;
    RiskLevel riskLevel;
    String message;

    // Pozisyon analizi
    if (headEulerAngleX < -45) {
      // Yüz aşağı bakıyor - YUKSEK RISK!
      position = BabyPosition.faceDown;
      riskLevel = RiskLevel.high;
      message = '🚨 YÜKSEK RİSK: Bebek yüzükoyun!';
    } else if (headEulerAngleY.abs() > 45 || headEulerAngleZ.abs() > 45) {
      // Yana dönük
      position = BabyPosition.sideways;
      riskLevel = RiskLevel.medium;
      message = '⚠️ Dikkat: Bebek yana dönük';
    } else if (eyeState == EyeState.closed) {
      // Gözler kapalı - uyuyor
      position = BabyPosition.eyesClosed;
      riskLevel = RiskLevel.low;
      message = '😴 Gözler kapalı - Bebek uyuyor';
    } else if (eyeState == EyeState.open) {
      // Gözler açık - güvenli
      position = BabyPosition.safe;
      riskLevel = RiskLevel.low;
      message = '👀 Gözler açık - Bebek uyanık';
    } else {
      // Normal pozisyon
      position = BabyPosition.safe;
      riskLevel = RiskLevel.low;
      message = '✅ Güvenli pozisyon';
    }

    return BabyAnalysisResult(
      position: position,
      riskLevel: riskLevel,
      eyeState: eyeState,
      confidence: face.smilingProbability ?? 0.8,
      message: message,
      faceDetected: true,
    );
  }

  bool _hasSignificantChange(BabyAnalysisResult result) {
    // İlk analiz
    if (_lastEyeState == null || _lastPosition == null) {
      return true;
    }

    // Göz durumu değişti mi?
    if (result.eyeState != _lastEyeState) {
      return true;
    }

    // Pozisyon değişti mi?
    if (result.position != _lastPosition) {
      return true;
    }

    // Yüksek risk varsa her zaman bildir
    if (result.riskLevel == RiskLevel.high) {
      return true;
    }

    return false;
  }

  void dispose() {
    _faceDetector?.close();
    _analysisController.close();
    _isInitialized = false;
  }
}
