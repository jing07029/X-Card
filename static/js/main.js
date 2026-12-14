import {api,store,RoomSocket,invalidSession,el,button,renderAvatar} from './api.js';
import {TableView} from './table-view.js';
import {CardStudio} from './card-studio.js';
import {RuleEditor} from './rule-editor.js';
import {CommunityView} from './community-view.js';
import {ProfileView} from './profile-view.js';
class App extends EventTarget {
  constructor() {
    super(); this.profileAuth=store.getProfileAuth(); this.profileSeq=0; this.serverInfo=null; this.state = {tab:'table',profile:null,profileAuth:this.profileAuth,profileAuthError:null,serverInfo:null,room:null,session:null,packs:[],rules:[],kinds:[],nickname:store.getNickname(),packId:store.getPack(),connection:'disconnected',savedSession:store.getSession()};
    this.socket = null; this.busyRoom = false; this.roomRevision = 0;
  }
  patch(values) { Object.assign(this.state,values); this.dispatchEvent(new CustomEvent('change',{detail:Object.keys(values)})); this.header(); }
  toast(message, tone = 'info') {
    const tray=document.querySelector('#toasts');
    if(tone==='info')tray.querySelector('.toast.info')?.remove();
    const node=el('div',{class:'toast '+tone},el('span',{},message),button('×',()=>node.remove(),'icon-btn',{'aria-label':'关闭通知'}));
    tray.append(node);
    setTimeout(()=>node.remove(),tone==='info'?2700:6500);
  }
  async run(task, trigger) { if (trigger?.disabled) return; if (trigger) trigger.disabled = true; try { return await task(); } catch(error) { if(!error.profileReported)this.toast(error.message || '操作失败','error'); } finally { if (trigger?.isConnected) trigger.disabled = false; } }
  async loadPacks() { const {items} = await api.packs(); let packId = this.state.packId; if (!items.some(p=>p.id === packId)) { packId = 'base'; store.setPack(packId); } this.patch({packs:items,packId}); }
  async loadRules() {
    const [community,official] = await Promise.all([api.rules(),api.rules({official_only:true,limit:100})]);
    const presets = [...official.items];
    while (presets.length < official.total) {
      const page = await api.rules({official_only:true,limit:100,offset:presets.length});
      if (!page.items.length) break;
      presets.push(...page.items);
    }
    this.patch({rules:[...new Map([...presets,...community.items].map(rule=>[rule.id,rule])).values()]});
  }
  setProfileAuth(auth) {
    store.setProfileAuth(auth);this.profileAuth=store.getProfileAuth();
    this.patch({profileAuth:this.profileAuth,profileAuthError:null});
  }
  async profileAction(operation) {
    const auth=this.profileAuth||store.getProfileAuth();
    try {return await operation(auth);}
    catch(error) {
      if(auth && auth.profileToken===(this.profileAuth||store.getProfileAuth())?.profileToken &&
        [401,403].includes(error.status) && ['unauthorized','invalid_token','forbidden'].includes(error.code)) {
        const message='本机牌桌档案认证失效，请在个人主页重置并重建身份。当前房间凭证仍保留。';
        this.patch({profileAuthError:message});this.toast(message,'error');error.profileReported=true;
      }
      throw error;
    }
  }
  applyProfile(profile, {syncNickname=false, mutation=true} = {}) {
    if(mutation)this.profileSeq++;
    const previous=this.state.profile;
    const sync=syncNickname||!this.state.nickname||this.state.nickname===previous?.nickname;
    if(sync)store.setNickname(profile.nickname);
    const session=syncNickname&&this.state.session?{...this.state.session,nickname:profile.nickname}:null;
    if(session){store.setSession(session);if(this.socket)this.socket.session=session;}
    this.patch({profile,...(sync?{nickname:profile.nickname}:{}),...(session?{session}:{})});
  }
  async loadProfile() {
    const auth=this.profileAuth||store.getProfileAuth();if(!auth)return this.ensureProfile();
    const seq=++this.profileSeq;
    const {profile}=await api.getProfile(auth.profileId);
    if(seq!==this.profileSeq)return this.state.profile;
    this.applyProfile(profile,{mutation:false});return profile;
  }
  async createLocalProfile() {
    this.profileSeq++;
    const result=await api.createProfile({nickname:this.state.nickname||'玩家',favorite_pack_id:this.state.packId});
    this.setProfileAuth({profileId:result.profile.id,profileToken:result.profile_token});
    this.applyProfile(result.profile);return result.profile;
  }
  async resetProfile() {
    // Create first: a failed request leaves the previous identity and room session intact.
    const profile=await this.createLocalProfile();
    this.toast('已创建全新牌桌身份；旧档案战绩不会转移，当前房间凭证已保留。');
    return profile;
  }
  async ensureProfile() {
    if(this.profilePromise)return this.profilePromise;
    this.profilePromise=(async()=>{
      const auth=this.profileAuth||store.getProfileAuth();
      if(auth){try{return await this.loadProfile();}catch(error){if(error.status!==404)throw error;}}
      return this.createLocalProfile();
    })();
    try{return await this.profilePromise;}finally{this.profilePromise=null;}
  }
  async prepareProfile({syncNickname=false} = {}) {
    if(!this.state.profile)await this.ensureProfile();
    const auth=this.profileAuth||store.getProfileAuth();
    // The server takes a linked seat's name from its profile. Commit the Entry
    // nickname only when explicitly entering a room, not on unrelated refreshes.
    const nickname=this.state.nickname||'玩家';
    if(syncNickname&&this.state.profile.nickname!==nickname) {
      const {profile}=await this.profileAction(()=>api.updateProfile(auth.profileId,auth.profileToken,{nickname}));
      this.applyProfile(profile,{syncNickname:true});
    }
    return auth;
  }
  async publishRule(data) {
    const auth=await this.prepareProfile();
    const result=await this.profileAction(()=>api.publishRule({...data,author_profile_id:auth.profileId},auth.profileToken));
    try {await this.loadProfile();} catch { /* Publication already succeeded; refresh is best-effort. */ }
    return result;
  }
  async refreshServerInfo() {
    clearTimeout(this.serverInfoTimer);this.serverInfoTimer=null;
    try {
      this.serverInfo=await api.serverInfo();this.patch({serverInfo:this.serverInfo});
      return this.serverInfo;
    } finally {
      if(this.serverInfo?.tunnel?.status==='starting')this.serverInfoTimer=setTimeout(()=>this.run(()=>this.refreshServerInfo()),3000);
    }
  }
  setNickname(value) { this.state.nickname = value.trim(); store.setNickname(this.state.nickname); this.header(); }
  equip(packId) { if (this.state.room) this.send('set_card_face_pack',{pack_id:packId}); store.setPack(packId); this.patch({packId}); this.toast('已装备卡面套装'); }
  send(type,data) { if (!this.socket) throw new Error('请先加入房间'); this.socket.send(type,data); }
  async createRoom(options) { if (this.busyRoom) return; if (this.state.room) { this.route('table'); throw new Error('请先离开当前房间，再创建新房间'); } this.busyRoom = true; try { const nickname = this.state.nickname || '玩家'; this.setNickname(nickname); const auth=await this.prepareProfile({syncNickname:true}); const result = await this.profileAction(()=>api.createRoom({nickname,card_face_pack_id:this.state.packId,...options,profile_id:auth.profileId},auth.profileToken)); this.accept(result,nickname); } finally { this.busyRoom = false; } }
  async joinRoom(code) { if (this.busyRoom) return; code = code.trim().toUpperCase(); if (!/^[A-Z0-9]{4,8}$/.test(code)) throw new Error('房间号需为 4–8 位字母或数字'); if (this.state.room) { this.route('table'); if (this.state.room.room_code !== code) throw new Error('请先离开当前房间'); return; } const saved = store.getSession(); if (saved?.roomCode === code) return this.resume(saved); this.busyRoom = true; try { const nickname = this.state.nickname || '玩家'; this.setNickname(nickname); const auth=await this.prepareProfile({syncNickname:true}); const result = await this.profileAction(()=>api.joinRoom(code,{nickname,card_face_pack_id:this.state.packId,profile_id:auth.profileId},auth.profileToken)); this.accept(result,nickname); } finally { this.busyRoom = false; } }
  async resume(session = store.getSession()) {
    if (!session || this.busyRoom) return;
    const revision = this.roomRevision; this.busyRoom = true;
    try {
      const result = await api.joinRoom(session.roomCode,{nickname:session.nickname,player_id:session.playerId,player_token:session.playerToken,card_face_pack_id:this.state.packId});
      if (revision !== this.roomRevision) return;
      this.accept(result,session.nickname);
    } catch(error) {
      if (revision !== this.roomRevision) return;
      if (invalidSession(error)) { store.clearSession(); this.patch({savedSession:null}); }
      throw error;
    } finally { this.busyRoom = false; }
  }
  accept(result,nickname) {
    this.socket?.stop();
    const session = {roomCode:result.room_code,playerId:result.player_id,playerToken:result.player_token,nickname};
    const own = result.room.players.find(player=>player.player_id === session.playerId);
    if (own) { store.setPack(own.card_face_pack_id); this.state.packId = own.card_face_pack_id; }
    store.setSession(session); this.setNickname(nickname);
    this.patch({session,room:result.room,savedSession:session,packId:this.state.packId,connection:'connecting'});
    this.socket = new RoomSocket(session);
    this.socket.addEventListener('status',event=>this.patch({connection:event.detail}));
    this.socket.addEventListener('rejected',event=>{if (invalidSession(event.detail)) {store.clearSession(); this.patch({savedSession:null});} this.toast(event.detail.message,'error');});
    this.socket.addEventListener('protocol-error',event=>this.toast(event.detail,'error'));
    this.socket.addEventListener('message',event=>{
      const message = event.detail;
      if (message.type === 'room_state') {
        const values = {room:message.state};
        const own = message.state.players.find(p=>p.player_id === session.playerId);
        if (own && own.card_face_pack_id !== this.state.packId) {
          store.setPack(own.card_face_pack_id); values.packId = own.card_face_pack_id;
        }
        const finished=message.state.phase==='finished'&&this.state.room?.phase!=='finished';
        this.patch(values);
        if(finished)this.run(()=>this.loadProfile());
      }
      else if (message.type === 'error') this.toast(message.message + (message.code ? ' [' + message.code + ']' : ''),'error');
      else this.dispatchEvent(new CustomEvent('room-message',{detail:message}));
    });
    if(result.room.phase==='finished')this.run(()=>this.loadProfile());
    this.socket.connect(); this.route('table'); const url = new URL(location.href); url.searchParams.set('room',result.room_code); history.replaceState(null,'',url);
  }
  leave() {
    this.roomRevision++;
    const active = ['playing','bidding'].includes(this.state.room?.phase);
    const savedSession = active && this.state.session ? {...this.state.session,departed:true} : null;
    this.socket?.leave(); this.socket = null; store.setSession(savedSession);
    this.patch({room:null,session:null,savedSession,connection:'disconnected'});
    const url = new URL(location.href); url.searchParams.delete('room'); history.replaceState(null,'',url); this.toast('已离开房间');
  }
  route(tab) { if (!['table','studio','editor','community','profile'].includes(tab)) tab = 'table'; if (location.hash !== '#' + tab) { location.hash = tab; return; } this.patch({tab}); for (const key of ['table','studio','editor','community','profile']) {document.querySelector('#view-' + key).hidden = key !== tab; const link = document.querySelector('[data-tab="' + key + '"]'); link.classList.toggle('active',key === tab); if (key === tab) link.setAttribute('aria-current','page'); else link.removeAttribute('aria-current');} }
  header() { const pill = document.querySelector('#room-pill'); pill.hidden = !this.state.room; pill.textContent = this.state.room ? '● ' + this.state.room.room_code + ' · 返回牌桌' : ''; document.querySelector('#nickname-indicator').replaceChildren(renderAvatar(this.state.profile||{nickname:this.state.nickname},'xs'),el('span',{},this.state.nickname||'访客')); }
}
const app = new App();
const table = new TableView(document.querySelector('#view-table'),app);
const studio = new CardStudio(document.querySelector('#view-studio'),app);
const editor = new RuleEditor(document.querySelector('#view-editor'),app);
const profile = new ProfileView(document.querySelector('#view-profile'),app);
const community = new CommunityView(document.querySelector('#view-community'),app);
app.addEventListener('edit-rule',event=>{editor.load(event.detail,true); app.route('editor');});
window.addEventListener('hashchange',()=>app.route(location.hash.slice(1)));
document.querySelector('#room-pill').addEventListener('click',()=>app.route('table'));
window.addEventListener('online',()=>{if(app.state.room && app.state.connection !== 'connected') app.run(()=>app.resume(app.state.session));});
app.route(location.hash.slice(1));
async function initialize() {
  await Promise.allSettled([app.run(()=>app.loadPacks()),app.run(()=>app.loadRules()),app.run(async()=>{const data = await api.cardKinds(); app.patch({kinds:data.kinds});}),app.run(()=>table.loadEntryData())]);
  await app.run(()=>app.ensureProfile());
  const session = store.getSession();
  const invited = new URLSearchParams(location.search).get('room')?.toUpperCase();
  if (session && (!invited || invited === session.roomCode) && (!session.departed || invited === session.roomCode)) await app.run(()=>app.resume(session));
}
initialize();
