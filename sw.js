// Работа без интернета: показываем сохранённое сразу, новую версию качаем на следующий запуск.
const NAME = 'moi-dengi-1';
const FILES = ['./', 'manifest.webmanifest', 'icon-180.png', 'icon-192.png', 'icon-512.png'];
self.addEventListener('install', e => e.waitUntil(caches.open(NAME).then(c => c.addAll(FILES)).then(() => self.skipWaiting())));
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(k => Promise.all(k.filter(x => x.startsWith('moi-dengi-') && x !== NAME && x !== 'moi-dengi-ocr-7').map(x => caches.delete(x)))).then(() => self.clients.claim())));
self.addEventListener('fetch', e => {
  if (e.request.method !== 'GET' || new URL(e.request.url).origin !== location.origin) return;
  if (new URL(e.request.url).searchParams.has('u')) return; // проверка новой версии идёт мимо сохранённого
  const key = e.request.mode === 'navigate' ? './' : e.request;
  // чтение чеков не меняется: один раз скачали и больше не трогаем
  if (e.request.url.includes('/ocr/')) { e.respondWith(caches.open('moi-dengi-ocr-7').then(async c => (await c.match(e.request)) || fetch(e.request).then(async r => { if (r.ok) await c.put(e.request, r.clone()); return r; }))); return; }
  // саму страницу берём свежую; если интернета нет или он медленный, показываем сохранённую
  if (e.request.mode === 'navigate') {
    e.respondWith(caches.open(NAME).then(async c => {
      const net = fetch(e.request.url, { cache: 'no-cache' }).then(async r => { if (r.ok) await c.put('./', r.clone()); return r; });
      e.waitUntil(net.catch(() => {}));
      const old = await c.match('./');
      if (!old) return net;
      return Promise.race([net.then(r => r.ok ? r : old, () => old), new Promise(r => setTimeout(() => r(old), 3000))]);
    }));
    return;
  }
  e.respondWith(caches.open(NAME).then(async c => {
    const old = await c.match(key);
    const net = fetch(e.request.url, { cache: 'no-cache' }).then(async r => { if (r.ok) await c.put(key, r.clone()); return r; });
    if (!old) return net;
    e.waitUntil(net.catch(() => {}));
    return old;
  }));
});