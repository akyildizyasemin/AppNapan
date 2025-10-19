# AppNapan - Flutter Mobil Uygulama

Modern Flutter UI kullanılarak geliştirilmiş, iki farklı kullanıcı senaryosu için tasarlanmış mobil uygulama.

## Özellikler

### 🎨 Modern Arayüz
- Material Design 3 kullanımı
- Gradient arka planlar
- Animasyonlu geçişler
- Dark/Light tema desteği
- Responsive tasarım

### 📱 İki Kullanıcı Senaryosu

#### 1. Görüntüyü Paylaş
- Ekran paylaşımı başlatma
- 6 haneli bağlantı kodu oluşturma
- Kod kopyalama özelliği
- Paylaşımı durdurma

#### 2. Bağlan
- Bağlantı kodu girişi
- 6 haneli kod doğrulama
- Otomatik fokus geçişi
- Bağlantı durumu gösterimi

## Kurulum

### Gereksinimler
- Flutter SDK (3.0.0 veya üzeri)
- Dart SDK
- Android Studio / VS Code
- Android SDK veya iOS Simulator

### Adımlar

1. Flutter SDK'nın yüklü olduğundan emin olun:
```bash
flutter --version
```

2. Bağımlılıkları yükleyin:
```bash
flutter pub get
```

3. Uygulamayı çalıştırın:
```bash
flutter run
```

## Proje Yapısı

```
lib/
├── main.dart              # Uygulama giriş noktası
└── screens/
    ├── home_screen.dart   # Ana ekran (Giriş sayfası)
    ├── share_screen.dart  # Görüntü paylaşım ekranı
    └── connect_screen.dart # Bağlantı ekranı
```

## Kullanım

### Ana Ekran
- Uygulama açıldığında iki seçenek sunulur
- **Görüntüyü Paylaş**: Ekranınızı paylaşmak için
- **Bağlan**: Başka birinin ekranına bağlanmak için

### Görüntü Paylaşma
1. Ana ekrandan "Görüntüyü Paylaş" butonuna tıklayın
2. "Paylaşımı Başlat" butonuna basın
3. Oluşturulan 6 haneli kodu kopyalayın
4. Kodu bağlanacak kişiyle paylaşın
5. Paylaşımı durdurmak için "Paylaşımı Durdur" butonuna basın

### Bağlanma
1. Ana ekrandan "Bağlan" butonuna tıklayın
2. Size verilen 6 haneli kodu girin
3. "Bağlan" butonuna basın
4. Bağlantı başarılı olduğunda bildirim alırsınız

## Teknolojiler

- **Flutter**: UI Framework
- **Material Design 3**: Tasarım sistemi
- **Dart**: Programlama dili

## Özelleştirme

### Renk Şeması
Renkleri değiştirmek için `main.dart` dosyasındaki `ColorScheme` ayarlarını düzenleyin.

### Animasyonlar
Animasyon sürelerini `home_screen.dart` dosyasındaki `AnimationController` değerlerinden ayarlayabilirsiniz.

## Geliştirme

Uygulamayı geliştirirken hot reload özelliğini kullanabilirsiniz:
- `r` tuşuna basın: Hot reload
- `R` tuşuna basın: Hot restart

## Lisans

Bu proje eğitim amaçlı geliştirilmiştir.
