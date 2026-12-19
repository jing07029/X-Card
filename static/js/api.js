/** Exact /api/v1 contract. No dependency, build step, or credential-bearing logs. */
const PREFIX = '/api/v1';
export class ApiError extends Error {
  constructor(data, status) { super(data.error || data.message || '请求失败'); this.name = 'ApiError'; this.status = status; this.code = data.code; this.errors = data.errors || []; }
}
export async function request(path, {method = 'GET', body, signal, headers = {}} = {}) {
  const multipart = body instanceof FormData;
  const response = await fetch(PREFIX + path, {method, signal, cache: 'no-store', headers: {...(body && !multipart ? {'Content-Type':'application/json'} : {}),...headers}, body: body === undefined ? undefined : multipart ? body : JSON.stringify(body)});
  const data = await response.json().catch(() => ({error: '服务器响应格式错误', code: 'invalid_response'}));
  if (!response.ok) throw new ApiError(data, response.status);
  return data;
}
const id = encodeURIComponent;
const post = (path, body) => request(path, {method:'POST', body});
const del = path => request(path, {method:'DELETE'});
const profileHeaders = token => token ? {'X-Profile-Token':token} : {};
const profilePost = (path, body, token) => request(path,{method:'POST',body,headers:profileHeaders(token)});
export const api = {
  createProfile: data => post('/profiles',data),
  getProfile: profileId => request('/profiles/'+id(profileId)),
  updateProfile: (profileId,token,data) => request('/profiles/'+id(profileId),{method:'PUT',body:data,headers:profileHeaders(token)}),
  uploadAvatar: (profileId,token,file) => {const body=new FormData();body.append('file',file);return profilePost('/profiles/'+id(profileId)+'/avatar',body,token);},
  deleteAvatar: (profileId,token) => request('/profiles/'+id(profileId)+'/avatar',{method:'DELETE',headers:profileHeaders(token)}),
  health: () => request('/health'), serverInfo: () => request('/server-info'), cardKinds: () => request('/cards/kinds'),
  packs: () => request('/card-faces'), pack: packId => request('/card-faces/' + id(packId)),
  createPack: data => post('/card-faces', data), deletePack: packId => del('/card-faces/' + id(packId)),
  uploadFace: (packId, kind, file) => { const body = new FormData(); body.append('file', file); return post('/card-faces/' + id(packId) + '/faces/' + id(kind), body); },
  deleteFace: (packId, kind) => del('/card-faces/' + id(packId) + '/faces/' + id(kind)),
  validateRule: rule => post('/rules/validate', rule),
  rules: (filters = {}, signal) => { const query = new URLSearchParams(); for (const key of ['q','dealing_mode','judging_mode','players','tag','sort','limit','offset','official_only']) if (filters[key] !== undefined && filters[key] !== '') query.set(key, filters[key]); return request('/community/rules?' + query, {signal}); },
  rule: ruleId => request('/community/rules/' + id(ruleId)), publishRule: (data,profileToken) => profilePost('/community/rules', data,profileToken),
  likeRule: ruleId => post('/community/rules/' + id(ruleId) + '/like'), downloadRule: ruleId => post('/community/rules/' + id(ruleId) + '/download'),
  rooms: () => request('/rooms'), room: code => request('/rooms/' + id(code)),
  createRoom: (data,profileToken) => profilePost('/rooms', data,profileToken),
  async joinRoom(code, data, profileToken) {
    const path = '/rooms/' + id(code) + '/join';
    try { return await profilePost(path,data,profileToken); } catch (error) {
      if (error.code !== 'pack_not_found' || data.card_face_pack_id === 'base') throw error;
      store.setPack('base');
      return profilePost(path,{...data,card_face_pack_id:'base'},profileToken);
    }
  },
};
const storage = {
  get(key, fallback) { try { return JSON.parse(localStorage.getItem('xcard.' + key)) ?? fallback; } catch { return fallback; } },
  set(key, value) { try { if (value === null) localStorage.removeItem('xcard.' + key); else localStorage.setItem('xcard.' + key, JSON.stringify(value)); } catch { /* Private browsing must still allow play. */ } },
};
// Persistence is optional; the active identity must survive blocked browser storage.
let profileAuth;
export const store = {
  getPersonalPacks: () => storage.get('personalPacks',[]),
  addPersonalPack: id => storage.set('personalPacks',[...new Set([...store.getPersonalPacks(),id])]),
  getProfileAuth() {
    if(profileAuth !== undefined)return profileAuth;
    const a=storage.get('profileAuth',null);
    profileAuth=a && typeof a.profileId==='string' && a.profileId && typeof a.profileToken==='string' && a.profileToken ? a : null;
    return profileAuth;
  },
  setProfileAuth(auth) {profileAuth=auth?{...auth}:null;storage.set('profileAuth',profileAuth);},
  getSession() { const s = storage.get('session', null); return s && ['roomCode','playerId','playerToken','nickname'].every(k => typeof s[k] === 'string' && s[k]) ? s : null; },
  setSession: s => storage.set('session', s), clearSession: () => storage.set('session', null),
  getPack: () => storage.get('cardFacePackId', 'base'), setPack: value => storage.set('cardFacePackId', value),
  getNickname: () => storage.get('nickname', ''), setNickname: value => storage.set('nickname', value),
  getDraft: () => storage.get('ruleDraft', null), setDraft: value => storage.set('ruleDraft', value),
};
export const invalidSession = error => ['room_not_found','unauthorized','invalid_token'].includes(error.code);
export class RoomSocket extends EventTarget {
  constructor(session) { super(); this.session = session; this.attempt = 0; this.stopped = false; this.ws = null; }
  emit(type, detail) { this.dispatchEvent(new CustomEvent(type, {detail})); }
  async connect(rejoin = false) {
    if (this.stopped) return;
    this.emit('status', rejoin ? 'reconnecting' : 'connecting');
    if (rejoin) {
      try {
        const s = this.session;
        const result = await api.joinRoom(s.roomCode, {nickname:s.nickname, player_id:s.playerId, player_token:s.playerToken, card_face_pack_id:store.getPack()});
        if (this.stopped) return;
        this.emit('message', {type:'room_state', state:result.room});
      } catch (error) {
        if (invalidSession(error)) { this.reject(error); return; }
        this.retry(); return;
      }
    }
    if (this.stopped) return;
    const s = this.session;
    const query = new URLSearchParams({player_id:s.playerId, token:s.playerToken});
    const ws = new WebSocket((location.protocol === 'https:' ? 'wss:' : 'ws:') + '//' + location.host + '/ws/rooms/' + id(s.roomCode) + '?' + query);
    this.ws = ws;
    ws.onopen = () => {
      if (this.stopped) { ws.close(); return; }
      this.attempt = 0; this.emit('status','connected');
      clearInterval(this.heartbeat);
      this.lastPong = Date.now();
      this.heartbeat = setInterval(() => { if (Date.now() - this.lastPong > 65000) ws.close(4000, 'heartbeat timeout'); else this.send('ping'); }, 20000);
    };
    ws.onmessage = event => {
      if (this.stopped) return;
      try { const message = JSON.parse(event.data); this.lastPong = Date.now(); this.emit('message',message); } catch { this.emit('protocol-error','无法读取服务器消息'); }
    };
    ws.onclose = event => {
      clearInterval(this.heartbeat);
      if (this.stopped) return;
      if ([4401,4403,4404].includes(event.code)) { const error = new Error('房间已关闭或会话已失效，请重新加入'); error.code = event.code === 4404 ? 'room_not_found' : 'unauthorized'; this.reject(error); return; }
      // Replacement sockets close normally. Avoid two tabs stealing the same seat forever.
      if (event.code === 1000 || event.code === 4409) { this.stop(); this.emit('status','disconnected'); return; }
      this.retry();
    };
    ws.onerror = () => {}; // onclose handles both failed handshakes and network failures.
  }
  retry() { if (this.stopped) return; this.emit('status','reconnecting'); clearTimeout(this.retryTimer); const delay = Math.min(30000, 1000 * 2 ** Math.min(this.attempt++,5)) + Math.random()*400; this.retryTimer = setTimeout(() => this.connect(true),delay); }
  reject(error) { this.stop(); this.emit('status','rejected'); this.emit('rejected',error); }
  send(type, data = {}) { if (this.stopped || this.ws?.readyState !== WebSocket.OPEN) throw new Error('连接尚未恢复，请稍候再操作'); this.ws.send(JSON.stringify({...data,type})); }
  leave() {
    const ws = this.ws; let sent = false;
    if (!this.stopped && ws?.readyState === WebSocket.OPEN) {
      try { ws.send(JSON.stringify({type:'leave_room'})); sent = true; } catch { /* The connection may close between checking and sending. */ }
    }
    this.stopped = true; clearTimeout(this.retryTimer); clearInterval(this.heartbeat);
    if (sent) setTimeout(() => ws.close(1000),1500);
    else ws?.close(1000);
  }
  stop() { this.stopped = true; clearTimeout(this.retryTimer); clearInterval(this.heartbeat); this.ws?.close(1000); }
}
/** Shared safe DOM helpers: user content is always a text node or property. */
export function el(tag, attrs = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key,value] of Object.entries(attrs)) {
    if (value === undefined || value === null) continue;
    if (key === 'class') node.className = value;
    else if (key.startsWith('on') && typeof value === 'function') node.addEventListener(key.slice(2),value);
    else if (key === 'dataset') Object.assign(node.dataset,value);
    else if (key in node && !key.startsWith('aria')) node[key] = value;
    else node.setAttribute(key,String(value));
  }
  for (const child of children.flat(Infinity)) if (child !== null && child !== undefined && child !== false) node.append(child instanceof Node ? child : document.createTextNode(String(child)));
  return node;
}
export const button = (text, handler, className = 'btn', attrs = {}) => el('button',{type:'button',class:className,onclick:handler,...attrs},text);
export const badge = (text, className = '') => el('span',{class:'badge ' + className},text);
export const PRESET_AVATARS = {spade:'♠',heart:'♥',diamond:'♦',club:'♣',crown:'♛',joker:'★'};
export function validateAvatarURL(source) {
  if(typeof source!=='string')return null;
  if(source.startsWith('preset:') && Object.hasOwn(PRESET_AVATARS,source.slice(7)))return source;
  // Accept only the exact same-origin upload route, without query, escapes or traversal.
  if(/^\/uploads\/avatars\/[A-Za-z0-9_-]+\.webp$/.test(source))return source;
  return null;
}
export function renderAvatar(subject = {}, size = 'md') {
  const node=el('span',{class:'avatar avatar-'+(['xs','sm','md','lg','hero'].includes(size)?size:'md'),'aria-label':subject.nickname||'玩家'});
  const initial=Array.from(subject.nickname||'玩')[0];const url=validateAvatarURL(subject.avatar_url);
  node.textContent=initial;
  if(url?.startsWith('preset:')) {node.classList.add('avatar-emblem','avatar-'+url.slice(7));node.textContent=PRESET_AVATARS[url.slice(7)];}
  else if(url){const image=el('img',{src:url,alt:'',draggable:false});image.addEventListener('error',()=>node.replaceChildren(initial),{once:true});node.replaceChildren(image);}
  return node;
}
export const timerLabel = rule => rule?.timing?.enabled ? '⏱ '+(rule.timing.locked?'官方固定 ':'')+rule.timing.turn_seconds+'s' : '⏱ 不限时';
export const field = (label, input, hint) => el('label',{class:'field'},el('span',{},label),input,hint && el('small',{},hint));
export function select(options, value, onchange, attrs = {}) {
  const node = el('select',{...attrs,onchange},options.map(item => {const [v,t] = Array.isArray(item) ? item : [item,item]; return el('option',{value:v,selected:String(v) === String(value)},t);}));
  if (options.some(item => String(Array.isArray(item) ? item[0] : item) === String(value))) node.value = String(value);
  else if (options.length) node.value = String(Array.isArray(options[0]) ? options[0][0] : options[0]);
  return node;
}
export const title = (eyebrow, heading, description) => el('div',{class:'page-heading'},el('div',{class:'eyebrow'},eyebrow),el('h1',{},heading),el('p',{},description));
export function downloadJSON(data, name) { const url = URL.createObjectURL(new Blob([JSON.stringify(data,null,2)],{type:'application/json'})); const a = el('a',{href:url,download:name}); document.body.append(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(url),1000); }
export async function copy(text) { if (navigator.clipboard && window.isSecureContext) return navigator.clipboard.writeText(text); const input = el('textarea',{value:text,class:'copy-buffer'}); document.body.append(input); input.select(); const ok = document.execCommand('copy'); input.remove(); if (!ok) throw new Error('复制失败，请手动选择并复制'); }
export function modal(heading, ...content) { const dialog = el('dialog',{class:'modal','aria-label':heading},el('div',{class:'modal-heading'},el('h2',{},heading),button('×',()=>dialog.close(),'icon-btn',{'aria-label':'关闭弹窗'})),...content); dialog.addEventListener('close',()=>dialog.remove()); dialog.addEventListener('click',e=>{if(e.target === dialog && (e.clientX < dialog.getBoundingClientRect().left || e.clientX > dialog.getBoundingClientRect().right || e.clientY < dialog.getBoundingClientRect().top || e.clientY > dialog.getBoundingClientRect().bottom)) dialog.close();}); document.body.append(dialog); dialog.showModal(); return dialog; }
