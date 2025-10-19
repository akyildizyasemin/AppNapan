# WebRTC Kamera Paylaşım Uygulaması

Flutter ile geliştirilen, iki cihaz arasında canlı kamera görüntüsü paylaşımı sağlayan uygulama.

## Özellikler

- **Birinci Cihaz (Owner)**: Kameradan canlı görüntü alır ve WebRTC ile yayınlar
- **İkinci Cihaz (Viewer)**: 6 haneli kod ile bağlanıp canlı görüntüyü izler
- WebRTC tabanlı düşük gecikmeli video aktarımı
- Modern ve kullanıcı dostu arayüz

## Kurulum

### 1. Signaling Sunucusunu Başlatın

Signaling sunucusu, WebRTC bağlantılarının kurulması için gereklidir.

```bash
# Node.js paketlerini yükleyin
npm install

# Sunucuyu başlatın
npm start
```

Sunucu `ws://localhost:8080` adresinde çalışacaktır.

### 2. Flutter Uygulamasını Çalıştırın

```bash
# Bağımlılıkları yükleyin
flutter pub get

# Uygulamayı çalıştırın
flutter run
```

## Kullanım

### Paylaşım Yapan Cihaz (Owner)

1. "Görüntüyü Paylaş" sekmesine gidin
2. "Paylaşımı Başlat" butonuna tıklayın
3. Kamera izni verin
4. Oluşturulan 6 haneli kodu diğer cihaza iletin

### İzleyen Cihaz (Viewer)

1. "Bağlan" sekmesine gidin
2. 6 haneli kodu girin
3. "Bağlan" butonuna tıklayın
4. Canlı kamera görüntüsünü izleyin

## Yapılandırma

`lib/config/network_config.dart` dosyasından signaling sunucusu adresini değiştirebilirsiniz:

```dart
// Android Emulator için localhost
static const String relayUrl = 'ws://10.0.2.2:8080';

// Gerçek cihazlar için (bilgisayarınızın IP adresini yazın)
// static const String relayUrl = 'ws://192.168.1.100:8080';
```

## Teknik Detaylar

- **Flutter WebRTC**: `flutter_webrtc` paketi kullanılır
- **Signaling**: Node.js + WebSocket
- **STUN Sunucusu**: Google'ın ücretsiz STUN sunucuları kullanılır
- **Video Çözünürlük**: 640x480 (orta kalite)

## Sorun Giderme

### Kamera görüntüsü görünmüyor
- Kamera izninin verildiğinden emin olun
- Signaling sunucusunun çalıştığını kontrol edin
- Network bağlantınızı kontrol edin

### Bağlantı kurulamıyor
- Signaling sunucusu adresinin doğru olduğundan emin olun
- Firewall ayarlarını kontrol edin
- İki cihazın aynı ağda olduğundan emin olun (yerel test için)

## Lisans

MIT
