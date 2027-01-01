/* Accounts and syncing. Does nothing until config.js is filled in. */
(() => {
  const cfg = window.PLANNER || {};
  if (!cfg.url || !cfg.key || !window.supabase) return;
  const sb = window.supabase.createClient(cfg.url, cfg.key, { auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true } });
  /* someone's link: keep the code until they have signed in */
  const inv = location.hash.match(/^#link-([A-Za-z0-9]{12})$/);
  if (inv) { try { localStorage.setItem('planner-link', inv[1]); } catch {} history.replaceState(null, '', location.pathname); }
  const el = document.createElement('div');
  el.id = 'auth'; el.hidden = true;
  let user = null, letIn, mode = 'in', recovering = false;
  const ready = new Promise(r => (letIn = r));
  const css = document.createElement('style');
  css.textContent = `#auth{position:fixed;inset:0;z-index:50;overflow:auto;display:grid;place-items:center;padding:24px 16px;background:linear-gradient(var(--s1),var(--s2) 55%,var(--ground))}#auth[hidden]{display:none}
#auth .box{background:#fff;border-radius:26px;padding:26px 24px;width:min(420px,100%);box-shadow:0 30px 60px -30px #22335a90}#auth img{width:72px;height:72px;border-radius:18px;display:block;margin-bottom:14px}#auth h1{font-size:32px;margin-bottom:6px}
#auth form{display:grid;gap:12px;margin-top:18px}#auth .lnk{padding:0;min-height:44px;color:var(--acc);font-weight:600;text-align:left}#auth .msg{min-height:22px;font-weight:600}`;
  document.head.append(css);
  const T = {
    in: ['Welcome back', 'Sign in to see your planner on any phone or computer.', 'Sign in'],
    up: ['Make your account', 'Your planner saves to your account, and only you can open it.', 'Create my account'],
    forgot: ['Reset your password', 'We’ll email you a link to choose a new one.', 'Email me a link'],
    name: ['Pick your names', 'Friends use your username to find you, and it can’t be changed later.', 'Start my planner'],
    fresh: ['Choose a new password', 'Use at least 8 characters.', 'Save my password']
  };
  const draw = m => {
    mode = m; const t = T[m], pw = m === 'in' || m === 'up' || m === 'fresh';
    el.innerHTML = `<div class="box"><img src="icon-192.png" alt=""><h1>${t[0]}</h1><p class="mut">${t[1]}</p><form id="af" novalidate>
${m === 'name' ? '<label class="f">Username<input id="a-user" name="username" autocomplete="off" autocapitalize="none" spellcheck="false" maxlength="21"></label><p class="mut">3 to 20 letters, numbers or _</p><label class="f">Your name<input id="a-call" name="name" autocomplete="given-name" maxlength="60"></label><p class="mut">This is what your planner calls you and what friends see. Change it any time.</p>' : m === 'fresh' ? '' : '<label class="f">Email<input id="a-mail" name="email" type="email" autocomplete="email" autocapitalize="none" spellcheck="false"></label>'}
${pw ? `<label class="f">Password<input id="a-pass" name="password" type="password" autocomplete="${m === 'in' ? 'current-password' : 'new-password'}"></label>` : ''}
${m === 'up' ? '<p class="mut">Use at least 8 characters. Save it in your phone’s passwords so you don’t lose it.</p>' : ''}
<p class="msg" id="a-msg" role="status"></p><button class="pri" id="a-go">${t[2]}</button></form>
${m === 'in' ? '<button class="lnk" data-m="up">New here? Make an account</button><br><button class="lnk" data-m="forgot">I forgot my password</button>' : m === 'name' ? '<button type="button" class="lnk" data-out="1">Sign out</button>' : m === 'fresh' ? '' : '<button class="lnk" data-m="in">I already have an account</button>'}</div>`;
  };
  const say = t => { const m = el.querySelector('#a-msg'); if (m) m.textContent = t; };
  const nice = e => {
    const c = e.code || '', m = e.message || '';
    if (c === 'invalid_credentials' || /invalid login/i.test(m)) return 'That email and password don’t match.';
    if (c === 'user_already_exists' || /already registered/i.test(m)) return 'You already have an account. Sign in instead.';
    if (c === 'email_not_confirmed') return 'Check your email and tap the link to finish making your account.';
    if (c === 'weak_password') return 'Pick a stronger password, at least 8 characters.';
    if (c === 'email_address_invalid' || c === 'validation_failed') return 'That email doesn’t look right.';
    if (e.status === 429 || /rate limit/i.test(m)) return 'Too many tries. Wait a few minutes and try again.';
    return 'That didn’t work. Check your internet and try again.';
  };
  let uname = '', wanted = '';
  const open = () => { el.hidden = true; el.innerHTML = ''; letIn(user); };
  const uk = () => 'planner-user-' + user.id;
  const enter = async s => {
    if (!s || user) return; user = s.user;
    try { uname = localStorage.getItem(uk()) || ''; } catch {}
    if (uname) return open();
    for (let n = 0; n < 3; n++) {
      const r = await sb.from('profiles').select('username').maybeSingle();
      if (!r.error) { if (r.data) { uname = r.data.username; try { localStorage.setItem(uk(), uname); } catch {} return open(); } el.hidden = false; return draw('name'); }
      await new Promise(f => setTimeout(f, 1500));
    }
    open();
  };
  const pickName = async v => {
    const r = await sb.rpc('set_username', { p_name: v }); if (r.error) throw r.error;
    if (r.data === 'bad') return say('Use 3 to 20 letters, numbers or _, with no spaces.');
    if (r.data === 'taken') return say('That one’s taken. Try another.');
    const g = await sb.from('profiles').select('username').maybeSingle(); if (g.error || !g.data) throw g.error || new Error();
    uname = g.data.username; try { localStorage.setItem(uk(), uname); } catch {} open();
  };
  el.addEventListener('click', e => { if (e.target.closest('[data-out]')) { sb.auth.signOut({ scope: 'local' }).finally(() => location.reload()); return; } const b = e.target.closest('[data-m]'); if (b) { const v = el.querySelector('#a-mail')?.value; draw(b.dataset.m); const i = el.querySelector('#a-mail'); if (i && v) i.value = v; } });
  el.addEventListener('submit', async e => {
    e.preventDefault(); e.stopPropagation();
    const email = (el.querySelector('#a-mail')?.value || '').trim().toLowerCase(), password = el.querySelector('#a-pass')?.value || '', go = el.querySelector('#a-go'), m = mode;
    if (m === 'name') { go.disabled = true; say('One moment…'); try { wanted = el.querySelector('#a-call').value.trim(); await pickName(el.querySelector('#a-user').value); } catch (x) { say(nice(x)); } go.disabled = false; return; }
    if (m !== 'fresh' && !/^\S+@\S+\.\S+$/.test(email)) return say('Type your email.');
    if (m !== 'forgot' && !password) return say('Type your password.');
    if ((m === 'up' || m === 'fresh') && password.length < 8) return say('Use at least 8 characters.');
    go.disabled = true; say('One moment…');
    try {
      const here = location.origin + location.pathname;
      const r = m === 'in' ? await sb.auth.signInWithPassword({ email, password }) : m === 'up' ? await sb.auth.signUp({ email, password, options: { emailRedirectTo: here } }) : m === 'forgot' ? await sb.auth.resetPasswordForEmail(email, { redirectTo: here }) : await sb.auth.updateUser({ password });
      if (r.error) throw r.error;
      if (m === 'forgot') say('If that email has an account, a link is on its way.');
      else if (m === 'fresh') { recovering = false; enter((await sb.auth.getSession()).data.session); }
      else if (r.data.session) enter(r.data.session);
      else say('Check your email and tap the link to finish, then sign in here.');
    } catch (x) { say(nice(x)); }
    go.disabled = false;
  });
  sb.auth.onAuthStateChange((ev) => {
    if (ev === 'PASSWORD_RECOVERY') { recovering = true; el.hidden = false; draw('fresh'); }
    else if (ev === 'SIGNED_OUT' && user) location.reload();
  });
  const start = async () => {
    document.body.append(el);
    const { data } = await sb.auth.getSession();
    setTimeout(() => { if (recovering || user) return; if (data.session) enter(data.session); else { el.hidden = false; draw(localStorage.getItem('planner-had') ? 'in' : 'up'); } }, 0);
  };
  document.body ? start() : addEventListener('DOMContentLoaded', start);

  /* the same small database the planner already knows how to use */
  const fail = e => { const c = e?.code === '53100' ? 'quota_exceeded' : 'unavailable'; throw { code: c, message: e?.message || '' }; };
  let rows = new Map(), cb = null, mark = '', writes = 0, loading = null;
  const ck = () => 'planner-cache-' + user.id;
  const snap = (id, cache) => ({ id, exists: rows.has(id), data: () => rows.get(id), metadata: { fromCache: !!cache, hasPendingWrites: false } });
  const tell = cache => { if (!cache) try { localStorage.setItem(ck(), JSON.stringify([...rows])); } catch {} cb && cb({ docs: [...rows.keys()].map(i => snap(i, cache)), empty: !rows.size, size: rows.size, metadata: { fromCache: !!cache, hasPendingWrites: false } }); };
  const getMark = async () => { const [r, s, n] = await Promise.all([sb.rpc('entries_mark'), sb.rpc('share_mark'), sb.rpc('names_mark')]); if (r.error || s.error) fail(r.error || s.error); return r.data + '|' + s.data + '|' + (n.data || ''); };
  /* things linked people shared live under their own id: s_<owner>_<id>. Budget, savings, packing, section and check-offs stay in my own row. */
  const MINE = ['bud', 'sav', 'pack', 'area', 'done'], isS = id => /^s_[0-9a-f]{32}_/.test(id);
  const own = id => { const h = id.slice(2, 34); return [[h.slice(0, 8), h.slice(8, 12), h.slice(12, 16), h.slice(16, 20), h.slice(20)].join('-'), id.slice(35)]; };
  let links = [], shares = [], asks = [], names = {};
  const loadShared = async all => {
    const [L, W, G, R, N] = await Promise.all([sb.from('links').select('friend,name').order('made'), sb.from('shares').select('id,member'), sb.rpc('shared_with_me'), sb.rpc('my_requests'), sb.rpc('my_names')]);
    if (L.error || W.error || G.error || R.error) fail(L.error || W.error || G.error || R.error);
    asks = R.data || [];
    if (!N.error) names = Object.fromEntries((N.data || []).map(x => [x.username, x.display]));
    links = L.data.map(x => ({ id: x.friend, name: x.name })); shares = W.data;
    const got = new Map();
    for (const x of G.data || []) { if (!/^[\w.:-]+$/.test(x.id) || !x.data) continue; const id = 's_' + x.owner.replace(/-/g, '') + '_' + x.id, m = all.get(id) || {}, p = {}; for (const k of MINE) if (k in m) p[k] = m[k]; got.set(id, { t: 'Shared', ...x.data, ...p, by: x.name, people: x.people || [] }); }
    for (const id of [...all.keys()]) if (isS(id)) all.delete(id);
    got.forEach((v, id) => all.set(id, v));
  };
  const setShared = async (id, p) => {
    const mine = {}, both = {}, [o, i] = own(id); for (const k in p) if (MINE.includes(k)) mine[k] = p[k]; else if (k !== 'by' && k !== 'people' && k !== 'k' && k !== 'c') both[k] = p[k];
    if (Object.keys(both).length) { const r = await sb.rpc('merge_shared', { p_owner: o, p_id: i, p_patch: both }); if (r.error) fail(r.error); if (!r.data) throw { code: 'invalid_argument', message: 'gone' }; }
    if (Object.keys(mine).length) { const r = await sb.rpc('merge_entry', { p_id: id, p_patch: mine }); if (r.error) fail(r.error); if (!r.data) { const q = await sb.from('entries').upsert({ id, user_id: user.id, data: { k: 'mine', ...mine } }); if (q.error) fail(q.error); } }
  };
  const load = () => loading || (loading = (async () => {
    for (let n = 0; n < 5; n++) {
      const w = writes, m = await getMark(), all = new Map();
      for (let i = 0; ; i += 1000) { const r = await sb.from('entries').select('id,data').order('id').range(i, i + 999); if (r.error) fail(r.error); for (const x of r.data) all.set(x.id, x.data); if (r.data.length < 1000) break; }
      await loadShared(all);
      if (w !== writes) continue;
      rows = all; mark = m; tell(); return;
    }
  })().finally(() => (loading = null)));
  const check = async () => { if (document.hidden || !user || !cb) return; try { const w = writes, m = await getMark(); if (m !== mark && w === writes) await load(); } catch {} };
  const merge = (a, b) => { const o = { ...a }; for (const k in b) o[k] = b[k] && typeof b[k] === 'object' && !Array.isArray(b[k]) && o[k] && typeof o[k] === 'object' && !Array.isArray(o[k]) ? merge(o[k], b[k]) : b[k]; return o; };
  const wrote = f => { writes++; f(); tell(); };
  const db = { collection: () => ({
    onSnapshot(f) { cb = f; try { const c = JSON.parse(localStorage.getItem(ck())); if (c?.length) { rows = new Map(c); tell(true); } } catch {} const go = () => load().catch(() => setTimeout(go, 5000)); go(); setInterval(check, 8000); addEventListener('focus', check); document.addEventListener('visibilitychange', check); addEventListener('online', check); },
    doc: id => ({
      async get() { if (isS(id)) return snap(id); const r = await sb.from('entries').select('data').eq('id', id).maybeSingle(); if (r.error) fail(r.error); return { id, exists: !!r.data, data: () => r.data?.data }; },
      async set(v) { writes++; if (isS(id)) { try { await setShared(id, v); } catch (x) { if (x.code !== 'invalid_argument') throw x; return wrote(() => rows.delete(id)); } return wrote(() => rows.set(id, v)); } const r = await sb.from('entries').upsert({ id, user_id: user.id, data: v }); if (r.error) fail(r.error); wrote(() => rows.set(id, v)); },
      async update(p) { writes++; if (isS(id)) { await setShared(id, p); return wrote(() => rows.set(id, merge(rows.get(id) || {}, p))); } const r = await sb.rpc('merge_entry', { p_id: id, p_patch: p }); if (r.error) fail(r.error); if (!r.data) throw { code: 'invalid_argument', message: 'gone' }; wrote(() => rows.set(id, merge(rows.get(id) || {}, p))); },
      async delete() { writes++; if (isS(id)) { const [o, i] = own(id), l = await sb.rpc('leave_shared', { p_owner: o, p_id: i }); if (l.error) fail(l.error); } const r = await sb.from('entries').delete().eq('id', id); if (r.error) fail(r.error); wrote(() => rows.delete(id)); }
    }) }) };
  const box = () => sb.storage.from('photos');
  const assets = { async upload(blob) { const id = user.id + '/' + crypto.randomUUID() + '.jpg', r = await box().upload(id, blob, { contentType: 'image/jpeg' }); if (r.error) throw r.error; return { id }; } };
  window.claude = { use: async n => { await ready; try { localStorage.setItem('planner-had', '1'); } catch {} return n === 'db' ? db : n === 'user' ? { id: async () => user.id, can: async () => true } : n === 'assets' ? assets : null; } };
  window.cloud = {
    email: () => user?.email || '',
    wanted: () => wanted, username: () => uname, name: u => (Object.hasOwn(names, u) && names[u]) || u, ready: () => uname in names,
    async setName(n) { const old = names[uname]; names[uname] = n || null; const r = await sb.rpc('set_display', { p_name: n }); if (r.error) { names[uname] = old; fail(r.error); } },
    shown: () => names[uname] || '', asks: () => asks,
    async addFriend(n) { const r = await sb.rpc('add_friend', { p_name: n }); if (r.error) fail(r.error); await load(); return r.data; },
    async answer(id, yes) { const r = await sb.rpc('answer_friend', { p_from: id, p_yes: yes }); if (r.error) fail(r.error); await load(); return r.data; },
    links: () => links, isShared: isS, with: id => shares.filter(x => x.id === id).map(x => x.member),
    async makeLink(name) { const r = await sb.rpc('make_link', { p_name: name || '' }); if (r.error) fail(r.error); return r.data; },
    async peek(code) { const r = await sb.rpc('peek_link', { p_code: code }); if (r.error) fail(r.error); return r.data; },
    async join(code, name) { const r = await sb.rpc('use_link', { p_code: code, p_name: name || '' }); if (r.error) fail(r.error); if (r.data) await load(); return r.data; },
    async unlink(id) { const r = await sb.rpc('unlink', { p_friend: id }); if (r.error) fail(r.error); await load(); },
    async share(id, who, on) { const r = await sb.rpc('share_entry', { p_id: id, p_member: who, p_on: on }); if (r.error) fail(r.error); if (!r.data) throw new Error('not shared'); shares = shares.filter(x => !(x.id === id && x.member === who)); if (on) shares.push({ id, member: who }); },
    photo: async id => { const r = await box().download(id); if (r.error) throw r.error; return r.data; },
    async logout() { try { localStorage.removeItem(ck()); } catch {} await sb.auth.signOut({ scope: 'local' }); location.reload(); },
    async remove() { const f = await box().list(user.id, { limit: 1000 }); if (f.data?.length) { const r = await box().remove(f.data.map(x => user.id + '/' + x.name)); if (r.error) fail(r.error); } const r = await sb.rpc('delete_me'); if (r.error) fail(r.error); try { localStorage.removeItem(ck()); localStorage.removeItem('planner-had'); } catch {} await sb.auth.signOut({ scope: 'local' }).catch(() => {}); location.reload(); }
  };
})();
