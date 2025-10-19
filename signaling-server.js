const WebSocket = require('ws');

// Tüm network interface'lerde dinle (0.0.0.0)
const wss = new WebSocket.Server({ 
  host: '0.0.0.0', 
  port: 9090,
  perMessageDeflate: false // Performans için
});

// Aktif bağlantıları sakla
const rooms = new Map(); // code -> { owner: WebSocket, viewers: Set<WebSocket> }

// Bağlantı sayacı
let connectionCount = 0;

console.log('🚀 WebRTC Signaling Sunucusu başlatılıyor...');
console.log('📡 Port: 9090');
console.log('🌐 Host: 0.0.0.0 (Tüm network interface\'ler)');
console.log('🔗 WebSocket URL: ws://localhost:9090');
console.log('📱 Android Emulator URL: ws://10.0.2.2:9090');

wss.on('connection', (ws) => {
  connectionCount++;
  const clientId = connectionCount;
  console.log(`✅ Yeni bağlantı kuruldu (ID: ${clientId})`);
  let currentCode = null;
  let currentRole = null;
  
  // Client'a hoş geldin mesajı gönder
  ws.send(JSON.stringify({
    type: 'connected',
    clientId: clientId,
    message: 'Signaling sunucusuna başarıyla bağlandınız'
  }));

  ws.on('message', (message) => {
    try {
      const data = JSON.parse(message);
      console.log(`📨 Mesaj alındı: ${data.type} (Kod: ${data.code})`);

      switch (data.type) {
        case 'register':
          currentCode = data.code;
          currentRole = data.role;

          if (data.role === 'owner') {
            // Owner kaydı
            if (!rooms.has(currentCode)) {
              rooms.set(currentCode, { owner: ws, viewers: new Set() });
              console.log(`👑 Owner kayıt oldu: ${currentCode} (ID: ${clientId})`);
            } else {
              rooms.get(currentCode).owner = ws;
              console.log(`👑 Owner yeniden bağlandı: ${currentCode} (ID: ${clientId})`);
            }
            
            // Owner'a başarılı kayıt mesajı gönder
            ws.send(JSON.stringify({ 
              type: 'registered', 
              hasOwner: true,
              message: 'Owner kaydı başarılı - Kamera aktif'
            }));

            // Bekleyen viewer'ları bilgilendir
            const room = rooms.get(currentCode);
            if (room.viewers.size > 0) {
              console.log(`📢 Owner bağlandı, ${room.viewers.size} viewer'a bildiriliyor...`);
              room.viewers.forEach((viewer) => {
                if (viewer.readyState === WebSocket.OPEN) {
                  viewer.send(JSON.stringify({ 
                    type: 'owner-connected',
                    message: 'Owner bağlandı - Video akışı başlıyor'
                  }));
                }
              });
            }

          } else if (data.role === 'viewer') {
            // Viewer kaydı
            if (!rooms.has(currentCode)) {
              rooms.set(currentCode, { owner: null, viewers: new Set() });
              console.log(`👀 Viewer kayıt oldu (Owner yok): ${currentCode} (ID: ${clientId})`);
            } else {
              console.log(`👀 Viewer kayıt oldu: ${currentCode} (ID: ${clientId})`);
            }
            
            rooms.get(currentCode).viewers.add(ws);
            const hasOwner = rooms.get(currentCode).owner !== null && rooms.get(currentCode).owner.readyState === WebSocket.OPEN;
            
            ws.send(JSON.stringify({ 
              type: 'registered', 
              hasOwner,
              message: hasOwner ? 'Owner mevcut - Bağlantı kuruluyor' : 'Owner bekleniyor - Kamera bağlantısı bekleniyor'
            }));

            // Owner varsa bilgilendir
            if (hasOwner) {
              const owner = rooms.get(currentCode).owner;
              if (owner && owner.readyState === WebSocket.OPEN) {
                owner.send(JSON.stringify({ 
                  type: 'viewer-connected',
                  message: 'Yeni viewer bağlandı - WebRTC başlatılıyor'
                }));
              }
            }
          }
          break;

        case 'offer':
          // Offer'ı tüm viewer'lara gönder
          if (currentRole === 'owner' && rooms.has(currentCode)) {
            const room = rooms.get(currentCode);
            room.viewers.forEach((viewer) => {
              if (viewer.readyState === WebSocket.OPEN) {
                viewer.send(JSON.stringify({
                  type: 'offer',
                  sdp: data.sdp
                }));
              }
            });
            console.log(`📤 Offer gönderildi: ${currentCode}`);
          }
          break;

        case 'answer':
          // Answer'ı owner'a gönder
          if (currentRole === 'viewer' && rooms.has(currentCode)) {
            const room = rooms.get(currentCode);
            if (room.owner && room.owner.readyState === WebSocket.OPEN) {
              room.owner.send(JSON.stringify({
                type: 'answer',
                sdp: data.sdp
              }));
              console.log(`📤 Answer gönderildi: ${currentCode}`);
            }
          }
          break;

        case 'ice-candidate':
          // ICE candidate'ı karşı tarafa gönder
          if (rooms.has(currentCode)) {
            const room = rooms.get(currentCode);
            
            if (currentRole === 'owner') {
              // Owner'dan viewer'lara
              room.viewers.forEach((viewer) => {
                if (viewer.readyState === WebSocket.OPEN) {
                  viewer.send(JSON.stringify({
                    type: 'ice-candidate',
                    candidate: data.candidate
                  }));
                }
              });
            } else if (currentRole === 'viewer') {
              // Viewer'dan owner'a
              if (room.owner && room.owner.readyState === WebSocket.OPEN) {
                room.owner.send(JSON.stringify({
                  type: 'ice-candidate',
                  candidate: data.candidate
                }));
              }
            }
            console.log(`🧊 ICE candidate gönderildi: ${currentCode}`);
          }
          break;

        case 'analysis-result':
          // Owner'dan gelen analiz sonucunu viewer'lara ilet
          if (currentRole === 'owner' && rooms.has(currentCode)) {
            const room = rooms.get(currentCode);
            room.viewers.forEach((viewer) => {
              if (viewer.readyState === WebSocket.OPEN) {
                viewer.send(JSON.stringify({
                  type: 'analysis-result',
                  position: data.position,
                  riskLevel: data.riskLevel,
                  eyeState: data.eyeState,
                  confidence: data.confidence,
                  message: data.message,
                  faceDetected: data.faceDetected,
                  timestamp: data.timestamp
                }));
              }
            });
            console.log(`📊 Analiz sonucu iletildi: ${currentCode}`);
          }
          break;

        case 'ping':
          // Ping mesajını işle - bağlantı durumunu kontrol et
          if (rooms.has(currentCode)) {
            const room = rooms.get(currentCode);
            const hasOwner = room.owner !== null && room.owner.readyState === WebSocket.OPEN;
            
            ws.send(JSON.stringify({
              type: 'pong',
              hasOwner,
              message: hasOwner ? 'Owner mevcut - Bağlantı kuruluyor' : 'Owner bekleniyor - Kamera bağlantısı bekleniyor'
            }));
            console.log(`🏓 Ping yanıtlandı: ${currentCode} (Owner: ${hasOwner}, ID: ${clientId})`);
            
            // Owner varsa viewer'a hemen bildir
            if (hasOwner && currentRole === 'viewer') {
              ws.send(JSON.stringify({
                type: 'owner-connected',
                message: 'Owner bulundu - WebRTC başlatılıyor'
              }));
            }
          } else {
            ws.send(JSON.stringify({
              type: 'pong',
              hasOwner: false,
              message: 'Oda bulunamadı'
            }));
            console.log(`🏓 Ping yanıtlandı: ${currentCode} (Oda yok, ID: ${clientId})`);
          }
          break;

        default:
          console.log(`❓ Bilinmeyen mesaj tipi: ${data.type}`);
      }
    } catch (e) {
      console.error('❌ Mesaj işleme hatası:', e);
      ws.send(JSON.stringify({ 
        type: 'error', 
        message: 'Geçersiz mesaj formatı' 
      }));
    }
  });

  ws.on('close', () => {
    console.log(`❌ Bağlantı kapandı (ID: ${clientId})`);
    
    if (currentCode && rooms.has(currentCode)) {
      const room = rooms.get(currentCode);
      
      if (currentRole === 'owner' && room.owner === ws) {
        room.owner = null;
        console.log(`👑 Owner ayrıldı: ${currentCode} (ID: ${clientId})`);
        
        // Viewer'lara owner'ın ayrıldığını bildir
        room.viewers.forEach((viewer) => {
          if (viewer.readyState === WebSocket.OPEN) {
            viewer.send(JSON.stringify({ 
              type: 'owner-left',
              message: 'Owner ayrıldı - Kamera bağlantısı kesildi'
            }));
          }
        });
      } else if (currentRole === 'viewer') {
        room.viewers.delete(ws);
        console.log(`👀 Viewer ayrıldı: ${currentCode} (ID: ${clientId})`);
      }

      // Oda boşsa sil
      if (!room.owner && room.viewers.size === 0) {
        rooms.delete(currentCode);
        console.log(`🗑️ Oda silindi: ${currentCode}`);
      }
    }
  });

  ws.on('error', (error) => {
    console.error('❌ WebSocket hatası:', error);
  });
});

// Sunucu durumu
wss.on('listening', () => {
  console.log('🎉 Signaling sunucusu hazır!');
  console.log('📊 Aktif odalar:', rooms.size);
});

// Graceful shutdown
process.on('SIGINT', () => {
  console.log('\n🛑 Sunucu kapatılıyor...');
  wss.close(() => {
    console.log('✅ Sunucu kapatıldı');
    process.exit(0);
  });
});

// Periyodik durum raporu
setInterval(() => {
  console.log(`📊 Durum - Aktif odalar: ${rooms.size}, Toplam bağlantı: ${wss.clients.size}`);
  
  // Oda detaylarını göster
  rooms.forEach((room, code) => {
    const ownerStatus = room.owner ? 'Aktif' : 'Yok';
    const viewerCount = room.viewers.size;
    console.log(`  📋 Oda ${code}: Owner(${ownerStatus}), Viewer(${viewerCount})`);
  });
}, 30000); // 30 saniyede bir