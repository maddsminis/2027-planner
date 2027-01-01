const C='planner-2',F=['./','index.html','manifest.webmanifest','icon-192.png','icon-180.png','config.js','cloud.js','lib/supabase.js'];
addEventListener('install',e=>{skipWaiting();e.waitUntil(caches.open(C).then(c=>c.addAll(F)))});
addEventListener('activate',e=>e.waitUntil(clients.claim()));
addEventListener('fetch',e=>{const u=new URL(e.request.url);if(e.request.method!='GET'||u.pathname.includes('/remind/'))return;if(u.origin!=location.origin&&!/fonts\.(googleapis|gstatic)\.com$/.test(u.hostname))return;
e.respondWith(fetch(e.request).then(r=>{const k=r.clone();caches.open(C).then(c=>c.put(e.request,k));return r}).catch(()=>caches.match(e.request,{ignoreSearch:true}).then(r=>r||caches.match('./'))))});
