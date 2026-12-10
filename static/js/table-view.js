import {api,store,el,button,badge,field,select,title,copy,modal} from './api.js';
import {renderCard,renderCardBack,previewCard} from './card-renderer.js';
export const PATTERNS = {single:'单张',pair:'对子',triple:'三张',triple_single:'三带一',triple_pair:'三带二',straight:'顺子',double_straight:'连对',airplane:'飞机',airplane_single:'飞机带单',airplane_pair:'飞机带对',four_two_single:'四带二单',four_two_pair:'四带两对',bomb:'炸弹',rocket:'王炸',any:'自由出牌'};
const ROLES = {landlord:'地主',peasant:'农民',player:'玩家'};
const PHASES = {lobby:'等待开局',bidding:'叫分中',playing:'对局中',finished:'已结束'};
const CONNECTIONS = {connected:'已连接',connecting:'正在连接',reconnecting:'网络断开 · 正在重连',disconnected:'连接已断开',rejected:'会话已失效'};
export class TableView {
  constructor(root,app) {
    this.root = root; this.app = app; this.selected = new Set(); this.rooms = []; this.urls = []; this.chat = new Map(); this.chatDraft = ''; this.events = []; this.showOtherFaces = true; this.drawerOpen = false; this.drawerTab = 'chat'; this.entry = {joinCode:new URLSearchParams(location.search).get('room')?.toUpperCase() || '',createCode:'',ruleId:'doudizhu'};
    app.addEventListener('change',event=>{if(event.detail.some(k=>['room','packs','packId','rules','session','connection','savedSession'].includes(k))) this.render();});
    app.addEventListener('room-message',event=>{
      const m = event.detail;
      if(m.type === 'hint') { this.selected = new Set(m.card_ids); this.updateSelection(); app.toast(m.card_ids.length ? '已选中推荐出牌，可直接打出' : '暂无可压过的牌，请选择过牌'); }
      if(m.type === 'chat_message') {this.chat.set(m.message.id,m.message); this.trimChat(); this.render();}
      if(m.type === 'event') {this.events.push(m.event); this.events = this.events.slice(-60); if(this.drawerOpen && this.drawerTab === 'log') this.render();}
    });
    this.refreshTimer = setInterval(()=>{if(!app.state.room && app.state.tab === 'table' && !document.hidden) app.run(()=>this.loadRooms());},15000);
    this.render();
  }
  async loadEntryData() { await Promise.all([this.loadRooms(),api.serverInfo().then(data=>{this.urls=data.urls; this.render();})]); }
  async loadRooms() { this.rooms = (await api.rooms()).items; const list = this.root.querySelector('#active-rooms'); if(list) list.replaceChildren(...this.roomRows()); }
  action(type,data = {},trigger) { return this.app.run(()=>this.app.send(type,type === 'play_cards' ? {card_ids:[...this.selected]} : data),trigger); }
  act(text,type,data = {},style = 'btn',disabled = false) {return button(text,event=>this.action(type,data,event.currentTarget),style,{dataset:{focus:'action-'+type+'-'+JSON.stringify(data)},disabled:disabled || this.app.state.connection !== 'connected'});}
  copy(text) { return this.app.run(async()=>{await copy(text); this.app.toast('已复制');}); }
  packSelect(value,onchange) { return select(this.app.state.packs.map(p=>[p.id,p.name]),value,onchange,{'aria-label':'卡面套装',dataset:{focus:'pack-select'}}); }
  rulesSelect(value,onchange,currentRule) {
    const options = this.app.state.rules.map(r=>[r.id,(r.is_official ? '官方 · ' : '')+r.name]);
    const custom = currentRule && (value == null || !options.some(([id])=>id === value));
    if (custom) options.unshift(['','当前自定义规则: '+currentRule.name]);
    return select(options,custom ? '' : value,onchange,{'aria-label':'游戏规则',dataset:{focus:'rule-select'}});
  }
  trimChat() { while (this.chat.size > 50) this.chat.delete(this.chat.keys().next().value); }
  render() {
    const active = document.activeElement; const focusKey = this.root.contains(active) ? active.dataset.focus : null; const selection = focusKey && typeof active.selectionStart === 'number' ? [active.selectionStart,active.selectionEnd] : null;
    const oldHandScroll = this.root.querySelector('.hand-scroll')?.scrollLeft || 0;
    const state = this.app.state.room;
    const prevScrollY = typeof window !== 'undefined' ? window.scrollY : 0;
    const sameRoomAndPhase = this.roomCode === state?.room_code && this.prevPhase === state?.phase;
    if(this.roomCode !== state?.room_code) {this.selected.clear(); this.chat.clear(); this.events = []; this.chatDraft = ''; this.roomCode = state?.room_code; this.round = null;}
    if(state) {
      const round = {phase:state.phase,deals:state.action_log.filter(action=>action.action === 'deal').length,actions:state.action_log.length};
      if (this.round && (round.deals !== this.round.deals || round.actions < this.round.actions || ['bidding','playing'].includes(round.phase) && !['bidding','playing'].includes(this.round.phase))) this.selected.clear();
      this.round = round;
      for(const m of state.chat_history) this.chat.set(m.id,m); this.trimChat(); const mine = state.players.find(p=>p.player_id === this.app.state.session?.playerId); const ids = new Set(mine?.hand?.map(c=>c.id)); this.selected = new Set([...this.selected].filter(id=>ids.has(id))); }
    this.root.replaceChildren(state ? this.renderRoom(state) : this.renderEntry());
    if(sameRoomAndPhase && typeof window !== 'undefined' && typeof window.scrollTo === 'function') window.scrollTo({top:prevScrollY,behavior:'instant'});
    this.prevPhase = state?.phase;
    if(focusKey) {const target = [...this.root.querySelectorAll('[data-focus]')].find(n=>n.dataset.focus === focusKey); if(target) {target.focus({preventScroll:true}); if(selection) target.setSelectionRange?.(...selection);} }
    const hand = this.root.querySelector('.hand-scroll'); if(hand) hand.scrollLeft = oldHandScroll;
    const chat = this.root.querySelector('.chat-messages'); if(chat) chat.scrollTop = chat.scrollHeight;
  }
  roomRows() {
    if(!this.rooms.length) return [el('div',{class:'empty-state compact'},'还没有开放的牌桌，成为第一位房主。')];
    return this.rooms.map(r=>el('div',{class:'room-row'},el('div',{},el('strong',{class:'room-code-small'},r.room_code),el('span',{class:'muted'},r.rule_name)),el('div',{class:'row wrap'},badge(PHASES[r.phase]),badge(r.player_count + '/' + r.max_players + ' 人'),button('加入 →',event=>this.app.run(()=>this.app.joinRoom(r.room_code),event.currentTarget),'btn btn-small',{disabled:r.phase !== 'lobby' || r.player_count >= r.max_players}))));
  }
  renderEntry() {
    const app = this.app;
    const pack = app.state.packs.find(p=>p.id === app.state.packId);
    const nickname = el('input',{value:app.state.nickname,placeholder:'给牌友一个好记的名字',maxLength:24,required:true,autocomplete:'nickname',dataset:{focus:'nickname'},oninput:e=>app.setNickname(e.target.value)});
    const preview = el('div',{class:'mini-pack-preview'},renderCard(previewCard('A'),{size:'xs',facesMap:pack?.faces}),renderCard(previewCard('K','hearts'),{size:'xs',facesMap:pack?.faces}));
    const profile = el('div',{class:'profile-bar panel'},el('div',{class:'avatar'},'你'),field('玩家昵称',nickname),field('本局的卡面',this.packSelect(app.state.packId,e=>{store.setPack(e.target.value); app.patch({packId:e.target.value}); this.render();})),preview,el('span',{class:'muted profile-tip'},'带上自己的牌面入座'));
    const createCode = el('input',{value:this.entry.createCode,placeholder:'自动生成 / 自定义 4–8 位',maxLength:8,pattern:'[A-Za-z0-9]{4,8}',dataset:{focus:'create-code'},oninput:e=>{this.entry.createCode=e.target.value=e.target.value.toUpperCase();}});
    const create = el('form',{class:'panel entry-panel',onsubmit:e=>{e.preventDefault(); app.run(()=>app.createRoom({rule_id:this.entry.ruleId,...(this.entry.createCode ? {room_code:this.entry.createCode} : {})}),e.submitter);}},el('div',{class:'panel-number'},'01 / HOST'),el('h2',{},'开一桌，等朋友'),el('p',{class:'muted'},'选一种玩法，邀请熟悉的人。'),field('游戏规则',this.rulesSelect(this.entry.ruleId,e=>this.entry.ruleId=e.target.value)),field('房间号（可选）',createCode),el('button',{class:'btn btn-gold btn-wide',type:'submit'},'创建房间',el('span',{},'↗')));
    const joinCode = el('input',{class:'room-code-input',value:this.entry.joinCode,placeholder:'例如 XC2026',maxLength:8,minLength:4,pattern:'[A-Za-z0-9]{4,8}',required:true,autocomplete:'off',dataset:{focus:'join-code'},oninput:e=>{this.entry.joinCode=e.target.value=e.target.value.toUpperCase();}});
    const join = el('form',{class:'panel entry-panel join-panel',onsubmit:e=>{e.preventDefault(); app.run(()=>app.joinRoom(this.entry.joinCode),e.submitter);}},el('div',{class:'panel-number'},'02 / JOIN'),el('h2',{},'朋友在等你'),el('p',{class:'muted'},'输入同一房间号，加入同一张牌桌。'),field('房间号',joinCode),el('p',{class:'small muted'},'同一 Wi-Fi，无需账号，即刻开玩。'),el('button',{class:'btn btn-outline btn-wide',type:'submit'},'加入房间',el('span',{},'→')));
    const saved = app.state.savedSession;
    const resume = saved && el('div',{class:'resume-banner'},el('span',{},'↻  上次的座位仍为你保留 · ' + saved.roomCode),button('回到原座位 / 重连房间 ' + saved.roomCode,e=>app.run(()=>app.resume(saved),e.currentTarget),'btn btn-small'),button('忽略 / 清除',()=>{store.clearSession(); app.patch({savedSession:null});},'btn btn-ghost btn-small'));
    return el('div',{class:'page entry-page'},el('div',{class:'entry-hero'},title('YOUR TABLE. YOUR RULES.','好朋友，来一局。','经典玩法，自由规则，或是独一无二的卡面。一张牌桌，装下所有灵感。'),el('div',{class:'hero-cards','aria-hidden':'true'},renderCard(previewCard('K'),{size:'lg'}),renderCard(previewCard('A','hearts'),{size:'lg'}),el('span',{class:'hero-spark'},'✦'))),resume,profile,el('div',{class:'entry-grid'},create,join),el('section',{class:'lan-bar'},el('div',{},el('strong',{},'⌁  同网相聚'),el('p',{class:'small muted'},'朋友连接同一 Wi-Fi 后，打开以下地址；分享房间链接即可入座。')),el('div',{class:'lan-links'},this.urls.length ? this.urls.map(url=>el('div',{class:'row'},el('a',{href:url,target:'_blank',rel:'noopener'},url),button('复制',()=>this.copy(url),'btn btn-ghost btn-small'))) : el('span',{class:'muted'},'正在获取本机地址…'))),el('section',{class:'panel'},el('div',{class:'section-heading'},el('div',{},el('div',{class:'eyebrow'},'OPEN TABLES'),el('h2',{},'正在等人的牌桌')),button('↻ 刷新',e=>app.run(()=>this.loadRooms(),e.currentTarget),'btn btn-small')),el('div',{id:'active-rooms'},this.roomRows())));
  }
  renderRoom(s) {
    const session = this.app.state.session;
    const me = s.players.find(p=>p.player_id === session?.playerId);
    const host = s.host_player_id === me?.player_id;
    const status = el('div',{class:'connection-bar ' + this.app.state.connection},el('span',{},'● ' + CONNECTIONS[this.app.state.connection]),this.app.state.connection === 'disconnected' && button('重新连接',e=>this.app.run(()=>this.app.resume(session),e.currentTarget),'btn btn-small'),this.app.state.connection === 'rejected' && button('返回入口',()=>{this.app.socket?.stop(); this.app.socket=null; this.app.patch({room:null,session:null});},'btn btn-small'));
    return el('div',{class:'page room-page'},status,s.phase === 'lobby' ? this.waiting(s,me,host) : this.game(s,me,host),this.drawer(s));
  }
  leaveButton() {return button('离开房间',()=>{if(confirm('确定离开房间？进行中的座位会保留到本局结束。')) this.app.run(()=>this.app.leave());},'btn btn-ghost');}
  waiting(s,me,host) {
    const need = Math.max(0,s.min_players-s.players.length);
    const unready = s.players.filter(p=>p.player_id !== s.host_player_id && !p.ready).length;
    const hint = need ? '还需要至少 ' + need + ' 名玩家' : unready ? '等待其他 ' + unready + ' 位玩家准备' : '所有人已就绪，随时开局';
    const invite = new URL('/',location.origin); invite.searchParams.set('room',s.room_code);
    return el('div',{},el('div',{class:'waiting-header'},title('THE GATHERING','把朋友请上桌。',s.rule.name),el('div',{class:'invite-code'},el('span',{class:'eyebrow'},'ROOM CODE'),el('strong',{},s.room_code),el('div',{class:'row wrap'},button('复制房间号',()=>this.copy(s.room_code),'btn btn-small'),button('复制邀请链接',()=>this.copy(invite.href),'btn btn-small')))),el('div',{class:'waiting-layout'},el('section',{class:'waiting-seats felt'},Array.from({length:s.max_players},(_,i)=>{const p=s.players.find(p=>p.seat_index === i); const pack=this.app.state.packs.find(pack=>pack.id === p?.card_face_pack_id); return p ? el('article',{class:'waiting-seat panel'},el('div',{class:'row'},el('div',{class:'avatar'},p.nickname.slice(0,1)),el('div',{},el('h3',{},p.nickname,p.player_id === me?.player_id ? ' · 你' : ''),el('span',{class:'online-dot '+(p.connected?'online':'')},p.connected?'在线':'离线')),p.player_id === s.host_player_id && badge('房主','gold')),el('div',{class:'seat-pack'},renderCard(previewCard('A'),{size:'xs',facesMap:p.card_face_faces}),el('div',{},badge(p.ready?'已准备':'未准备',p.ready?'success':''),el('p',{class:'small muted'},pack?.name || (p.card_face_pack_id === 'base' ? '经典皇家牌面' : '自定义卡面包'))))) : el('article',{class:'waiting-seat empty-seat'},el('span',{class:'empty-plus'},'+'),el('p',{},'等待朋友入座'),el('small',{class:'muted'},'席位 0'+(i+1)));})),el('aside',{class:'panel waiting-controls'},el('div',{class:'eyebrow'},'TABLE SETTINGS'),el('h2',{},'开局之前'),host ? field('切换玩法',this.rulesSelect(s.rule_id,e=>{if(e.target.value) this.action('update_rule',{rule_id:e.target.value});},s.rule)) : el('p',{},s.rule.description),field('切换卡面套装',this.packSelect(me?.card_face_pack_id,e=>this.app.run(()=>this.app.equip(e.target.value)))),el('div',{class:'divider'}),el('p',{class:'status-hint'},hint),host ? this.act('开始游戏 →','start_game',{},'btn btn-gold btn-wide',!!need || !!unready) : this.act(me?.ready?'取消准备':'准备，入座 ✓','set_ready',{ready:!me?.ready},me?.ready?'btn btn-wide':'btn btn-gold btn-wide'),this.leaveButton())),el('section',{class:'panel lobby-chat'},el('h2',{},'桌边聊聊'),this.chatBox(s,'chat-lobby-main')));
  }
  faces(player) {return this.showOtherFaces || player?.player_id === this.app.state.session?.playerId ? player?.card_face_faces || {} : {};}
  playerName(s,id) {return s.players.find(p=>p.player_id === id)?.nickname || '玩家';}
  game(s,me,host) {
    const manual = s.rule.judging.mode === 'manual_judge';
    const cards = s.bottom_cards.length ? s.bottom_cards.map(c=>renderCard(c,{size:'xs'})) : Array.from({length:s.bottom_cards_count},()=>renderCardBack({size:'xs'}));
    const hud = el('section',{class:'table-hud panel'},el('div',{},el('div',{class:'row wrap'},el('strong',{class:'room-code-small'},s.room_code),badge(PHASES[s.phase],'gold'),el('strong',{},s.rule.name)),el('div',{class:'row wrap small'},badge(s.rule.dealing.mode === 'auto_deal'?'自动发牌':'人工摸牌'),badge(manual?'人工判定':'自动判定'),el('span',{},'牌堆: '+s.draw_pile_count),el('span',{},'弃牌: '+s.discard_pile_count),s.rule.bidding.enabled && badge('底分 '+s.base_score+' × '+s.multiplier,'gold'))),el('div',{class:'bottom-tray'},el('span',{class:'small muted'},'底牌'),el('div',{class:'row tight'},cards.length ? cards : '—')),el('div',{class:'hud-actions'},field('显示他人自定义卡面',el('input',{type:'checkbox',checked:this.showOtherFaces,onchange:e=>{this.showOtherFaces=e.target.checked; this.render();}})),el('div',{class:'row wrap'},host && button('重置回大厅',()=>{if(confirm('结束当前对局并返回大厅？')) this.action('restart_game',{mode:'lobby'});},'btn btn-small'),this.leaveButton())));
    const opponents = s.players.filter(p=>p.player_id !== me?.player_id).sort((a,b)=>((a.seat_index-(me?.seat_index||0)+s.players.length)%s.players.length)-((b.seat_index-(me?.seat_index||0)+s.players.length)%s.players.length));
    const positions = s.players.length === 2 ? ['top'] : s.players.length === 3 ? ['right','left'] : ['right','top','left'];
    const current = s.current_trick_play || s.table_plays.at(-1);
    const center = el('div',{class:'table-center'},el('div',{class:'felt-brand'},'X · CARD',el('small',{},'THE OPEN TABLE')),s.phase === 'bidding' ? this.bidding(s,me) : current ? this.playDisplay(s,current) : el('div',{class:'empty-trick'},el('span',{},'♠'),el('p',{},manual?'自由桌面 · 随心出牌':'等待 '+this.playerName(s,s.current_turn_player_id)+' 出牌')),s.table_plays.length > 1 && el('div',{class:'play-history'},s.table_plays.slice(-4,-1).map(p=>el('div',{class:'history-play'},el('span',{},this.playerName(s,p.player_id)+' · '+(PATTERNS[p.evaluated.pattern_type] || p.evaluated.pattern_type)),el('div',{class:'mini-fan'},p.cards.map(c=>renderCard(c,{size:'xs',facesMap:this.faces(s.players.find(x=>x.player_id===p.player_id))})))))));
    const table = el('section',{class:'game-table felt'},opponents.map((p,i)=>this.opponent(s,p,positions[i])),center);
    return el('div',{},hud,table,s.active_vote && this.activeVote(s,me,host),s.phase === 'finished' && this.finished(s,host),this.hand(s,me,manual,host));
  }
  opponent(s,p,position) {
    const turn = s.current_turn_player_id === p.player_id;
    return el('article',{class:'opponent seat-'+position+(turn?' current-turn':'')+(p.eliminated?' eliminated':'')},el('div',{class:'opponent-info'},el('div',{class:'avatar'},p.nickname.slice(0,1)),el('div',{},el('strong',{},p.nickname),el('div',{class:'row tight wrap'},el('span',{class:'online-dot '+(p.connected?'online':''),'aria-label':p.connected?'在线':'离线'}),badge(ROLES[p.role],p.role==='landlord'?'gold':''),badge('余 '+p.hand_count+' 张')))),el('div',{class:'row wrap tight'},turn && badge('当前回合','turn-badge'),p.passed && badge('已过'),p.eliminated && badge('已淘汰','danger'),p.won && badge('获胜','gold')),el('div',{class:'opponent-fan '+(p.hand?'revealed':'')},p.hand ? p.hand.map(c=>renderCard(c,{size:'sm',facesMap:this.faces(p)})) : Array.from({length:Math.min(p.hand_count,8)},()=>renderCardBack({size:'xs'}))));
  }
  playDisplay(s,p) {return el('div',{class:'current-play'},el('div',{class:'play-caption'},el('strong',{},this.playerName(s,p.player_id)),badge(PATTERNS[p.evaluated.pattern_type] || p.evaluated.pattern_type,'gold')),el('div',{class:'played-cards'},p.cards.map(c=>renderCard(c,{size:'sm',facesMap:this.faces(s.players.find(x=>x.player_id===p.player_id))}))));}
  bidding(s,me) {
    const b = s.bidding_state;
    if(!b) return null;
    const myTurn = b.current_bidder_id === me?.player_id;
    return el('div',{class:'bidding-panel'},el('div',{class:'eyebrow'},'LANDLORD BIDDING'),el('h2',{},myTurn?'轮到你叫分':this.playerName(s,b.current_bidder_id)+' 正在叫分'),el('p',{},'当前最高 '+b.highest_score+' 分'),el('div',{class:'row wrap bid-list'},s.players.map(p=>badge(p.nickname+'：'+(b.bids[p.player_id] === undefined ? '待叫分' : b.bids[p.player_id] === 0 ? '不叫' : b.bids[p.player_id]+' 分')))),el('div',{class:'row wrap bid-buttons'},[0,1,2,3].map(score=>this.act(score?score+'分':'不叫','bid',{score},score?'btn btn-gold':'btn',!myTurn || score > s.rule.bidding.max_score || (score !== 0 && score <= b.highest_score)))));
  }
  hand(s,me,manual,host) {
    if(!me) return el('p',{},'未找到当前座位，请重新连接。');
    const playing = s.phase === 'playing';
    const myTurn = s.current_turn_player_id === me.player_id;
    const enforce = !manual || s.rule.judging.turn_enforced || !s.rule.judging.manual_turn_free_play;
    const canAct = playing && !me.eliminated && (!enforce || myTurn);
    const d = s.rule.dealing;
    const drawable = playing && !me.eliminated && (d.allow_draw_anytime || myTurn) && (d.mode !== 'auto_deal' || !enforce || myTurn) && (d.draw_limit_per_turn === null || me.draws_this_turn < d.draw_limit_per_turn) && (s.draw_pile_count > 0 || d.reshuffle_discard_when_empty && s.discard_pile_count > 0);
    return el('section',{class:'hand-panel panel'},el('div',{class:'hand-heading'},el('div',{class:'row wrap'},el('div',{class:'avatar small-avatar'},me.nickname.slice(0,1)),el('strong',{},me.nickname+' · 你'),badge(ROLES[me.role],me.role==='landlord'?'gold':''),badge(me.hand_count+' 张'),me.eliminated && badge('已淘汰','danger'),myTurn && playing && badge('当前轮到你出牌','turn-badge')),el('span',{class:'small muted selection-count'},'已选 '+this.selected.size+' 张')),el('div',{class:'hand-scroll',tabIndex:0,'aria-label':'你的手牌，可横向滚动'},el('div',{class:'hand-cards'},me.hand?.length ? me.hand.map(c=>renderCard(c,{size:'md',facesMap:this.faces(me),interactive:playing && !me.eliminated,selected:this.selected.has(c.id),onSelect:(card)=>{if(this.selected.has(card.id)) this.selected.delete(card.id); else this.selected.add(card.id); this.updateSelection();}})) : el('div',{class:'empty-hand muted'},playing && d.allow_manual_draw?'手中还没有牌，摸一张开启这局。':'手中没有牌'))),el('div',{class:'action-bar'},el('div',{class:'row wrap'},this.act(manual?'打出选中牌':'出牌','play_cards',{card_ids:[...this.selected]},'btn btn-gold play-button',!canAct || !this.selected.size),!manual && this.act('提示','request_hint',{},'btn',!canAct),this.act(manual?'过 / 跳过':'不出 / 过','pass_turn',{},'btn',!canAct || !manual && !s.current_trick_play && !s.rule.judging.allow_pass_when_leading),button('重选',()=>{this.selected.clear(); this.updateSelection();},'btn btn-ghost')),el('div',{class:'row wrap'},d.allow_manual_draw && this.act('摸牌 (余'+s.draw_pile_count+'张)','draw_card',{count:1},'btn',!drawable),host && d.mode === 'manual_draw' && this.act('全员发1张','deal_round',{},'btn',!playing),manual && this.act('清空桌面','clear_table',{},'btn',!playing || me.eliminated),manual && this.act(me.hand_revealed?'藏牌':'亮牌','toggle_reveal_hand',{revealed:!me.hand_revealed},'btn',!playing),manual && button('✦ 表决键',()=>this.voteModal(s),'btn btn-vote',{disabled:!playing || !!s.active_vote || !s.rule.judging.manual_vote_verdicts.length || this.app.state.connection !== 'connected'}))));
  }
  updateSelection() {
    for(const card of this.root.querySelectorAll('.hand-cards .xcard')) {const selected=this.selected.has(card.dataset.cardId); card.classList.toggle('selected',selected); if(card.tagName === 'BUTTON') card.setAttribute('aria-pressed',String(selected));}
    const count = this.root.querySelector('.selection-count'); if(count) count.textContent = '已选 '+this.selected.size+' 张';
    // Rebind action payloads from current selection, never a stale render-time array.
    const play = this.root.querySelector('.play-button'); if(play) {const s=this.app.state.room; const me=s.players.find(p=>p.player_id===this.app.state.session.playerId); const j=s.rule.judging; play.disabled=!this.selected.size || s.phase!=='playing' || me.eliminated || this.app.state.connection!=='connected' || (j.mode==='auto_judge'||j.turn_enforced||!j.manual_turn_free_play)&&s.current_turn_player_id!==me.player_id;}
  }
  voteModal(s) {
    const verdicts = s.rule.judging.manual_vote_verdicts; let verdict = verdicts[0];
    const target = select(s.players.map(p=>[p.player_id,p.nickname+(p.eliminated?'（已淘汰）':'')]),this.app.state.session.playerId,null,{'aria-label':'表决目标'});
    const update = ()=>{for(const opt of target.options) opt.disabled = verdict === 'eliminate' && s.players.find(p=>p.player_id===opt.value)?.eliminated; if(target.selectedOptions[0]?.disabled) target.value=[...target.options].find(o=>!o.disabled)?.value||'';};
    const reason = el('input',{maxLength:300,placeholder:'例如：已完成约定的获胜目标'});
    const radios = el('div',{class:'radio-pills'},verdicts.map(v=>field(v==='win'?'判定获胜':'判定淘汰',el('input',{type:'radio',name:'verdict',value:v,checked:v===verdict,onchange:()=>{verdict=v;update();}}))));
    let dialog;
    const form = el('form',{onsubmit:e=>{e.preventDefault(); this.app.run(()=>{this.app.send('propose_vote',{target_player_id:target.value,verdict,reason:reason.value.trim()});dialog.close();},e.submitter);}},field('选择目标玩家',target),field('表决结果',radios),field('理由（可选）',reason),el('div',{class:'notice'},'除目标玩家外，所有在座玩家（含已淘汰玩家）必须一致同意。一人反对即否决。发起人若不是目标，自动计为同意。'),el('button',{class:'btn btn-gold btn-wide',type:'submit'},'发起表决'));
    dialog=modal('发起表决',form);update();
  }
  activeVote(s,me,host) {
    const v=s.active_vote; const agreed=Object.values(v.votes).filter(x=>x==='agree').length; const eligible=v.eligible_voters.includes(me?.player_id); const pending=eligible && !v.votes[me.player_id];
    return el('section',{class:'active-vote panel',role:'region','aria-label':'进行中的表决'},el('div',{class:'row wrap'},badge('表决进行中','gold'),el('strong',{},this.playerName(s,v.target_player_id)+' · 判定'+(v.verdict==='win'?'获胜':'淘汰')),badge('同意 '+agreed+' / '+v.eligible_voters.length)),el('p',{class:'small muted'},'由 '+this.playerName(s,v.proposer_id)+' 发起'+(v.reason?' · '+v.reason:'')),el('div',{class:'vote-progress'},el('span',{style:'width:'+(agreed/v.eligible_voters.length*100)+'%'})),el('div',{class:'row wrap'},v.eligible_voters.map(id=>badge(this.playerName(s,id)+' · '+({agree:'已同意',disagree:'反对'}[v.votes[id]]||'待表态'),v.votes[id]==='agree'?'success':''))),el('div',{class:'row wrap'},pending && this.act('同意','cast_vote',{vote_id:v.id,decision:'agree'},'btn btn-gold'),pending && this.act('反对','cast_vote',{vote_id:v.id,decision:'disagree'},'btn btn-danger'),me?.player_id===v.target_player_id && el('span',{class:'small'},'你是本次表决目标，无需投票，等待其他玩家表态。'),(host||v.proposer_id===me?.player_id) && this.act('取消表决','cancel_vote',{vote_id:v.id},'btn btn-ghost')));
  }
  finished(s,host) {return el('section',{class:'finished-banner panel',role:'region','aria-label':'本局结果'},el('div',{class:'eyebrow'},'ROUND COMPLETE'),el('h2',{},'✦ '+s.winners.map(id=>this.playerName(s,id)).join('、')+' 获胜'),el('p',{},s.win_summary),s.rule.bidding.enabled && el('p',{class:'gold'},'底分 '+s.base_score+' × 倍率 '+s.multiplier+' = '+s.base_score*s.multiplier),el('div',{class:'row wrap'},host ? [this.act('再来一局','restart_game',{mode:'rematch'},'btn btn-gold'),this.act('返回大厅','restart_game',{mode:'lobby'},'btn')] : el('span',{class:'muted'},'等待房主开启下一局')));}
  chatBox(s,focusKey = 'chat-drawer') {
    const messages=[...this.chat.values()].slice(-50);
    const input=el('input',{placeholder:'和牌友说点什么…',value:this.chatDraft,maxLength:300,required:true,dataset:{focus:focusKey},'aria-label':'聊天内容',oninput:e=>this.chatDraft=e.target.value});
    return el('div',{class:'chat-box'},el('div',{class:'chat-messages',role:'log','aria-live':'polite'},messages.length?messages.map(m=>el('div',{class:'chat-message'},el('span',{class:'chat-author'},m.nickname),el('time',{class:'muted'},new Date(m.timestamp).toLocaleTimeString('zh-CN',{hour:'2-digit',minute:'2-digit'})),el('p',{},m.text))):el('p',{class:'muted'},'说声你好，好局从这里开始。')),el('form',{class:'chat-form',onsubmit:e=>{e.preventDefault(); const text=input.value.trim(); if(!text) return; this.app.run(()=>{this.app.send('chat',{text});this.chatDraft='';input.value='';},e.submitter);}},input,el('button',{class:'btn btn-gold',type:'submit',disabled:this.app.state.connection!=='connected'},'发送')));
  }
  logText(s,l) {
    const name=this.playerName(s,l.player_id||l.voter_id); const v=l.vote;
    const descriptions={deal:'洗牌发牌'+(l.redeal_count?' · 第 '+l.redeal_count+' 次重新发牌':''),bid:name+' · '+(l.score?l.score+' 分':'不叫'),landlord:name+' 成为地主 · 底分 '+l.score,play:name+' 打出 '+(PATTERNS[l.pattern]||l.pattern)+' · '+(l.card_ids?.length||0)+' 张',pass:name+' 过牌',draw:name+' 摸了 '+l.count+' 张牌',deal_round:'房主向全员各发 1 张牌',clear_table:name+' 清空桌面',reveal_hand:name+(l.revealed?' 公开手牌':' 隐藏手牌'),finish:'本局结束 · '+(l.summary||''),cast_vote:name+' 投票'+(l.decision==='agree'?'同意':'反对'),propose_vote:v?this.playerName(s,v.proposer_id)+' 发起对 '+this.playerName(s,v.target_player_id)+' 的'+(v.verdict==='win'?'获胜':'淘汰')+'表决':'发起表决',vote_resolved:v?'表决'+({passed:'通过',rejected:'被否决',cancelled:'已取消'}[v.status]||v.status):'表决结束'};
    return descriptions[l.action] || l.action;
  }
  drawer(s) {return el('details',{class:'table-drawer panel',open:this.drawerOpen,ontoggle:e=>this.drawerOpen=e.target.open},el('summary',{},'☷  聊天与行动记录',el('span',{class:'muted small'},'展开 / 收起')),el('div',{class:'drawer-tabs row'},button('聊天 ('+this.chat.size+')',()=>{this.drawerTab='chat';this.render();},this.drawerTab==='chat'?'btn btn-gold btn-small':'btn btn-small'),button('行动记录',()=>{this.drawerTab='log';this.render();},this.drawerTab==='log'?'btn btn-gold btn-small':'btn btn-small')),this.drawerTab==='chat'?this.chatBox(s):el('ol',{class:'action-log'},s.action_log.length?s.action_log.slice(-150).map(l=>el('li',{},this.logText(s,l))):el('li',{class:'muted'},'对局开始后，行动会记录在这里。'),this.events.filter(e=>e.kind==='player_left').map(e=>el('li',{},e.message))));}
}
