/** Dependency-free frontend regressions: node scripts/test-frontend.mjs */
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
import {performance} from 'node:perf_hooks';
import {fileURLToPath} from 'node:url';

export async function runFrontendRegressions(root) {
  class Element {
    constructor(tag = 'div') {
      this.tagName = tag.toUpperCase(); this.children = []; this.dataset = {};
      this.value = ''; this.disabled = false; this.selected = false; this.className = '';
      this.events = {}; this.scrollLeft = 0; this.selectionStart = null;
      this.style = {}; this.clientWidth = 300; this.scrollWidth = 600;
      const tokens = () => new Set(this.className.split(' ').filter(Boolean));
      const toggle = (key, force) => {
        const set = tokens(), on = force ?? !set.has(key);
        if (on) set.add(key); else set.delete(key);
        this.className = [...set].join(' '); return on;
      };
      this.classList = {add:(...keys) => keys.forEach(k => toggle(k,true)),
        remove:(...keys) => keys.forEach(k => toggle(k,false)), toggle, contains:key => tokens().has(key)};
    }
    prepend(...nodes) { this.children.unshift(...nodes); }
    append(...nodes) { this.children.push(...nodes); }
    replaceChildren(...nodes) { this.children = nodes.map(n => n instanceof Element ? n : String(n)); }
    setAttribute(key, value) { this[key] = value; }
    removeAttribute(key) { delete this[key]; }
    addEventListener(key, listener) { this.events[key] = listener; }
    get textContent() { return this.children.map(n => n instanceof Element ? n.textContent : String(n)).join(''); }
    set textContent(value) { this.children = [String(value)]; }
    contains(node) { return this === node || this.children.some(n => n instanceof Element && n.contains(node)); }
    getBoundingClientRect() { return {left:0,right:300,top:0,bottom:150,width:300,height:150}; }
    scrollBy({left,behavior}) { this.scrollLeft += left; this.scrollBehavior = behavior; }
    setPointerCapture(id) { this.captured = id; }
    hasPointerCapture(id) { return this.captured === id; }
    releasePointerCapture() { this.captured = null; }
    querySelectorAll(selector) {
      if (selector.includes(' ')) {
        const [parent,...rest] = selector.split(' ');
        return this.querySelectorAll(parent).flatMap(n => n.querySelectorAll(rest.join(' ')));
      }
      const matches = node => selector === '[data-focus]' ? !!node.dataset.focus :
        selector.startsWith('.') ? node.className.split(' ').includes(selector.slice(1)) :
        selector.startsWith('#') ? node.id === selector.slice(1) : node.tagName.toLowerCase() === selector;
      return this.children.filter(n => n instanceof Element).flatMap(n => [
        ...(matches(n) ? [n] : []), ...n.querySelectorAll(selector),
      ]);
    }
    querySelector(selector) { return this.querySelectorAll(selector)[0] || null; }
    focus() { document.activeElement = this; }
    setSelectionRange(start, end) { this.selectionStart = start; this.selectionEnd = end; }
  }
  class Events {
    constructor() { this.listeners = {}; }
    addEventListener(type, listener) { (this.listeners[type] ||= []).push(listener); }
    dispatchEvent(event) { for (const listener of this.listeners[event.type] || []) listener(event); }
  }
  class Event {
    constructor(type, options = {}) { this.type = type; this.detail = options.detail; }
  }
  const document = {activeElement:null, hidden:false, createElement:tag => new Element(tag),
    createElementNS:(namespace,tag) => new Element(tag), createTextNode:text => text};
  const storage = new Map();
  const location = {origin:'http://localhost:8000', protocol:'http:', host:'localhost:8000', href:'http://localhost:8000/', search:'', hash:''};
  let nextTimer = 0; const intervals = new Map(), timeouts = new Map();
  const context = vm.createContext({
    performance,
    document, window:{location}, location, history:{replaceState() {}},
    URL, URLSearchParams, FormData:class { append() {} }, AbortController, Node:Element, EventTarget:Events, CustomEvent:Event, Event,
    localStorage:{getItem:key => storage.get(key), setItem:(key,value) => storage.set(key,value), removeItem:key => storage.delete(key)},
    setTimeout:(callback,ms) => { const id = ++nextTimer; timeouts.set(id,{callback,ms}); return id; },
    clearTimeout:id => timeouts.delete(id),
    setInterval:(callback,ms) => { const id = ++nextTimer; intervals.set(id,{callback,ms}); return id; },
    clearInterval:id => intervals.delete(id),
    confirm:() => true, WebSocket:class { static OPEN = 1; close() {} },
  });
  const load = async (name, names) => {
    const source = (await readFile(`${root}/static/js/${name}.js`, 'utf8')).replace(/^import .*;\r?\n/gm, '').replace(/export /g, '');
    return vm.runInContext(`(() => {${source}\nreturn {${names}};})()`, context);
  };
  const apiModule = await load('api', 'api,store,RoomSocket,invalidSession,el,button,badge,field,select,title,copy,modal,downloadJSON,renderAvatar,validateAvatarURL,PRESET_AVATARS,timerLabel');
  Object.assign(context, apiModule);
  const {api, store, RoomSocket, el} = apiModule;
  Object.assign(context, await load('card-renderer', 'KINDS,renderCard,renderCardBack,previewCard,resolveFaceURL'));
  Object.assign(context, await load('pattern-matcher', 'evaluatePlay,canBeat,smartSelectFromSweep,PATTERN_LABELS'));
  Object.assign(context, await load('profile-view', 'ProfileView'));
  Object.assign(context, await load('table-motion', 'captureTable,cancel,flyOut'));
  Object.assign(context, await load('table-view', 'TableView,PATTERNS'));
  Object.assign(context, await load('rule-editor', 'RuleEditor,DEFAULT_RULE'));
  Object.assign(context, await load('card-studio', 'CardStudio'));
  Object.assign(context, await load('community-view', 'CommunityView'));
  const main = (await readFile(`${root}/static/js/main.js`, 'utf8')).replace(/^import .*;\r?\n/gm, '').split('const app = new App();')[0];
  const App = vm.runInContext(`(() => {${main}\nreturn App;})()`, context);
  const notices = [];
  App.prototype.header = () => {};
  App.prototype.toast = message => notices.push(message);
  App.prototype.route = () => {};
  const app = new App();
  const session = {roomCode:'ABCD', playerId:'seat', playerToken:'secret', nickname:'Player'};

  // Active departures retain the exact credentials; lobby/finished departures clear them.
  for (const phase of ['playing','bidding','lobby','finished']) {
    app.state.room = {phase}; app.state.session = session; app.socket = {leave() {}};
    app.leave(); assert.equal(app.state.room, null);
    assert.equal(store.getSession()?.playerToken, ['playing','bidding'].includes(phase) ? 'secret' : undefined);
  }
  store.setSession({...session, departed:true});
  let resumed;
  app.resume = async saved => { resumed = saved; };
  await app.joinRoom('abcd'); assert.equal(resumed.playerId, 'seat');
  delete app.resume;
  let finishRejoin;
  api.joinRoom = () => new Promise(resolve => { finishRejoin = resolve; });
  app.state.room = {phase:'playing'}; app.state.session = session; app.socket = {leave() {}};
  const reconnecting = app.resume(session);
  app.leave(); finishRejoin({}); await reconnecting;
  assert.equal(app.state.room, null); assert.equal(store.getSession().departed, true);
  for (const code of ['pack_not_found','invalid_request','room_not_found','unauthorized','invalid_token']) {
    store.setSession(session); api.joinRoom = async () => { throw Object.assign(new Error(code), {code, status:404}); };
    await assert.rejects(app.resume(session));
    assert.equal(store.getSession() === null, ['room_not_found','unauthorized','invalid_token'].includes(code));
  }

  // Disconnected/connecting leave never sends or throws; open sockets send one leave.
  for (const readyState of [0,1,2,3]) {
    const socket = new RoomSocket(session); const sent = []; let closed = false;
    socket.ws = {readyState, send:value => sent.push(JSON.parse(value)), close:() => { closed = true; }};
    socket.leave(); assert.equal(socket.stopped, true);
    assert.equal(sent.length, readyState === 1 ? 1 : 0);
    if (readyState !== 1) assert.equal(closed, true);
  }
  for (const code of [1000, 4409, 1011]) {
    const socket = new RoomSocket(session);
    let retries = 0;
    socket.retry = () => retries++;
    await socket.connect();
    socket.ws.onclose({code});
    assert.equal(socket.stopped, code !== 1011);
    assert.equal(retries, code === 1011 ? 1 : 0);
  }
  const failedSocket = new RoomSocket(session);
  failedSocket.ws = {readyState:1, send() { throw new Error('offline'); }, close() {}};
  failedSocket.leave();

  // The API retries a missing pack with base, while preserving saved credentials.
  const originalApi = (await load('api', 'api')).api;
  const requests = [];
  context.fetch = async (url, options) => {
    requests.push(JSON.parse(options.body));
    return requests.length === 1 ? {ok:false,status:404,json:async () => ({code:'pack_not_found'})} : {ok:true,json:async () => ({ok:true})};
  };
  store.setSession(session); store.setPack('deleted');
  await originalApi.joinRoom('ABCD', {card_face_pack_id:'deleted', player_token:'secret'});
  assert.equal(requests[1].card_face_pack_id, 'base'); assert.equal(store.getSession().playerToken, 'secret');

  // Only approved local image directories are accepted, after normalization.
  for (const source of ['https://elsewhere.test/uploads/card_faces/a.webp','//localhost:8000/assets/base_deck/K.svg',
    'blob:http://localhost:8000/id','data:image/png;base64,a','/api/v1/rooms',
    '/uploads/card_faces/../../api/v1/rooms','/uploads/card_faces/%252e%252e/api']) {
    assert.equal(context.resolveFaceURL({kind:'K'}, {K:source}), '/assets/base_deck/K.svg');
  }
  assert.equal(context.resolveFaceURL({kind:'K'}, {K:'/static/assets/base_deck/K.svg'}), '/assets/base_deck/K.svg');
  assert.equal(context.resolveFaceURL({kind:'K'}, {K:'/uploads/card_faces/pack/K.webp?v=2'}), '/uploads/card_faces/pack/K.webp?v=2');

  const officialId = 'gemini_starry_catgirl';
  const faces = Object.fromEntries(context.KINDS.map(k=>[k, '/assets/'+officialId+'/'+k+'.webp']));
  assert.equal(context.resolveFaceURL({kind:'A'}, faces), '/assets/gemini_starry_catgirl/A.webp');
  for (const A of ['/assets/other/A.webp','/assets/other/../gemini_starry_catgirl/A.webp',
    '/assets/gemini_starry_catgirl%2fA.webp','/assets/gemini_starry_catgirl/%2e%2e/gemini_starry_catgirl/A.webp',
    '/assets/gemini_starry_catgirl/sub/.\t./A.webp']) {
    assert.equal(context.resolveFaceURL({kind:'A'}, {A}), '/assets/base_deck/A.svg');
  }
  const officialApp = new App();
  officialApp.state.packs = [{id:officialId,name:'Gemini 星空猫娘',is_builtin:true,faces}];
  officialApp.state.packId = 'base';
  const official = new context.CardStudio(new Element(),officialApp);
  official.packId = officialId;
  official.render();
  const tiles = official.root.querySelectorAll('.card-tile');
  assert.equal(tiles.length,15);
  assert.ok(tiles.every(tile=>tile.textContent.includes('官方立绘')));
  assert.equal(official.root.querySelectorAll('.inspector-item').length,4);
  assert.equal(official.root.querySelector('.file-input'),null);
  assert.doesNotMatch(official.root.textContent,/删除卡面包|恢复基础|上传图片/);
  official.mutate = () => assert.fail('Official pack mutation');
  await official.upload('A',{size:10});
  await official.deleteFace(officialId,'A');
  const equip = official.root.querySelectorAll('button').find(b=>b.textContent==='装备此套装');
  await equip.events.click({currentTarget:equip});
  assert.equal(officialApp.state.packId,officialId);
  store.setPack('base');

  // Stale explicit validation must not overwrite edits or trigger publishing/creation.
  for (const operation of ['✓ 校验规则','上传发布到社区','直接用此规则创建房间 →']) {
    const rootNode = new Element(); const editor = new context.RuleEditor(rootNode, app);
    assert.equal(editor.adjustment, ''); assert.equal(rootNode.textContent.includes('undefined'), false);
    let resolve; let published = 0; let created = 0;
    api.validateRule = () => new Promise(done => { resolve = done; });
    api.publishRule = async () => { published++; }; app.createRoom = async () => { created++; };
    const trigger = rootNode.querySelectorAll('button').find(node => node.textContent === operation);
    const pending = trigger.events.click({currentTarget:trigger});
    editor.update('name', 'Newer draft'); resolve({normalized:{name:'Stale draft'}}); await pending;
    assert.equal(editor.rule.name, 'Newer draft'); assert.equal(published, 0); assert.equal(created, 0);
    assert.match(notices.at(-1), /草稿已更新/);
  }

  // A reset queued behind an upload always executes last; a failed mutation releases the queue.
  const studio = Object.create(context.CardStudio.prototype);
  Object.assign(studio, {app, packId:'custom', pending:0, uploadQueue:Promise.resolve(), render() {}});
  app.state.packs = [{id:'custom'}]; app.loadPacks = async () => {};
  let release; const mutations = [];
  api.uploadFace = async () => { mutations.push('upload'); await new Promise(done => { release = done; }); };
  api.deleteFace = async () => { mutations.push('delete'); };
  const upload = studio.upload('A', {size:10}); const reset = studio.deleteFace('custom','A');
  await Promise.resolve(); assert.deepEqual(mutations, ['upload']); release();
  await Promise.all([upload,reset]); assert.deepEqual(mutations, ['upload','delete']); assert.equal(studio.pending, 0);
  await assert.rejects(studio.mutate(async () => { throw new Error('failed'); }));
  await studio.deleteFace('custom','A'); assert.equal(mutations.at(-1), 'delete');

  // Table rerenders retain the uniquely keyed focused input and normal mid-round selection.
  const tableRoot = new Element(); const table = Object.create(context.TableView.prototype);
  Object.assign(table, {root:tableRoot, app, selected:new Set(), chat:new Map(), events:[],
    renderRoom(s) { return el('div',{},this.chatBox(s,'chat-lobby-main'),this.chatBox(s),el('input',{dataset:{focus:'action-input'}})); }});
  app.state.session = session; app.state.connection = 'connected';
  const snapshot = {room_code:'ABCD',phase:'playing',players:[{player_id:'seat',hand:[{id:'one'}]}],chat_history:[],action_log:[{action:'deal'}]};
  app.state.room = snapshot; table.render(); table.selected.add('one');
  const drawer = tableRoot.querySelectorAll('input').find(input => input.dataset.focus === 'chat-drawer');
  drawer.focus(); drawer.setSelectionRange(2,3); table.render();
  assert.equal(document.activeElement.dataset.focus, 'chat-drawer'); assert.equal(document.activeElement.selectionStart, 2);
  assert.equal(table.selected.has('one'), true);
  tableRoot.querySelectorAll('input').find(input => input.dataset.focus === 'action-input').focus();
  snapshot.action_log.push({action:'draw'}); table.render();
  assert.equal(document.activeElement.dataset.focus, 'action-input'); assert.equal(table.selected.has('one'), true);
  table.smartNotice='old'; snapshot.match_id='next'; table.render();
  assert.equal(table.selected.size,0); assert.equal(table.smartNotice,'');
  table.selected.add('one');
  snapshot.action_log.push({action:'deal'}); table.render(); assert.equal(table.selected.size, 0);
  table.selected.add('one'); snapshot.phase = 'finished'; table.render(); snapshot.phase = 'playing'; table.render();
  assert.equal(table.selected.size, 0);
  for (let id = 0; id < 80; id++) table.chat.set(id, {id});
  table.trimChat(); assert.equal(table.chat.size, 50); assert.equal(table.chat.keys().next().value, 30);
  app.state.rules = [{id:'official', name:'Preset',is_official:true}];
  const custom = table.rulesSelect(null, () => {}, {name:'Inline'});
  assert.equal(custom.children[0].selected, true); assert.match(custom.children[0].textContent, /Inline/);

  // Official selectors include presets even when the community page excludes them.
  delete app.loadRules;
  api.rules = async filters => filters?.official_only ? {items:[{id:'official',is_official:true}], total:1} : {items:[{id:'community'}]};
  await app.loadRules(); assert.deepEqual(Array.from(app.state.rules, rule => rule.id), ['official','community']);
  const pagination = new Element(); const community = Object.create(context.CommunityView.prototype);
  Object.assign(community, {pagination, filters:{offset:0}, refresh() {}});
  community.renderPagination({total:101,limit:50,offset:0});
  const controls = pagination.querySelectorAll('button'); assert.equal(controls[0].disabled, true);
  controls[1].events.click(); assert.equal(community.filters.offset, 50);

  // Equipping a pack rerenders the studio immediately.
  const originalRender = context.CardStudio.prototype.render; let renders = 0;
  context.CardStudio.prototype.render = () => { renders++; };
  new context.CardStudio(new Element(),app); const initial = renders;
  app.patch({packId:'custom'}); assert.equal(renders, initial+1);
  context.CardStudio.prototype.render = originalRender;

  // All fourteen automatic patterns share the server's exact multiset semantics.
  const rule = JSON.parse(JSON.stringify(context.DEFAULT_RULE));
  let cardSerial = 0;
  const cards = kinds => (Array.isArray(kinds) ? kinds : kinds.split(' ')).map(kind => ({kind,id:'card-'+cardSerial++}));
  const {evaluatePlay,canBeat,smartSelectFromSweep:smart} = context;
  const fixtures = {
    single:'3', pair:'3 3', triple:'3 3 3', triple_single:'3 3 3 4', triple_pair:'3 3 3 4 4',
    straight:'3 4 5 6 7', double_straight:'3 3 4 4 5 5', airplane:'3 3 3 4 4 4',
    airplane_single:'3 3 3 4 4 4 5 6', airplane_pair:'3 3 3 4 4 4 5 5 6 6',
    four_two_single:'3 3 3 3 4 5', four_two_pair:'3 3 3 3 4 4 5 5', bomb:'3 3 3 3', rocket:'SJ BJ',
  };
  assert.equal(Object.keys(fixtures).length,14);
  for (const [pattern,kinds] of Object.entries(fixtures)) {
    const hand = cards(kinds), result = evaluatePlay(hand,rule);
    assert.equal(result?.pattern_type,pattern,kinds); assert.equal(result.length,hand.length);
    assert.equal(canBeat(result,result,rule),false,'equal play cannot win: '+pattern);
    if (pattern !== 'rocket') {
      const higher = evaluatePlay(cards(kinds.split(' ').map(k => rule.rank_order[rule.rank_order.indexOf(k)+1])),rule);
      assert.equal(canBeat(higher,result,rule),true,'higher rank wins: '+pattern);
      assert.equal(canBeat(result,higher,rule),false);
    }
  }
  for (const kinds of ['', '3 4','J Q K A 2','3 3 3 3 3','3 3 3 4 4 4 4 5']) {
    assert.equal(evaluatePlay(kinds ? cards(kinds) : [],rule),null,kinds);
  }
  const duplicate = cards('3')[0]; assert.equal(evaluatePlay([duplicate,duplicate],rule),null);
  const evaluated = kinds => evaluatePlay(cards(kinds),rule);
  assert.equal(canBeat(evaluated('3 3'),evaluated('3'),rule),false);
  assert.equal(canBeat(evaluated('3 3 3 3'),evaluated('2'),rule),true);
  assert.equal(canBeat(evaluated('SJ BJ'),evaluated('2 2 2 2'),rule),true);
  assert.equal(canBeat(evaluated('2 2 2 2'),evaluated('SJ BJ'),rule),false);
  const noOverrides = {...rule,judging:{...rule.judging,bomb_beats_non_bomb:false,rocket_beats_all:false}};
  assert.equal(canBeat(evaluated('3 3 3 3'),evaluated('2'),noOverrides),false);
  assert.equal(canBeat(evaluated('SJ BJ'),evaluated('2 2 2 2'),noOverrides),false);
  const chosenKinds = (hand,result) => Array.from(result.cardIds,id => hand.find(c => c.id === id).kind);
  for (const [kinds,expected] of [['3 3 4 5 6 7','3 4 5 6 7'],['3 3 4 4 4 5 5','3 3 4 4 5 5']]) {
    const hand = cards(kinds), result = smart(hand,null,rule);
    assert.equal(result.smartMatched,true); assert.deepEqual(chosenKinds(hand,result),expected.split(' '));
  }
  const responseHand = cards('3 4 4 5 5 6'), previousPair = evaluated('3 3');
  const response = smart(responseHand,previousPair,rule);
  assert.equal(response.evaluated.pattern_type,'pair'); assert.equal(response.evaluated.main_rank,1);
  assert.equal(canBeat(response.evaluated,previousPair,rule),true);
  const manualRule = {...rule,judging:{...rule.judging,mode:'manual_judge',allowed_patterns:['any']}};
  const manualCards = cards('3 3 4 5 6 7'), manual = smart(manualCards,null,manualRule);
  assert.deepEqual(Array.from(manual.cardIds),manualCards.map(c => c.id)); assert.equal(manual.smartMatched,false);
  const anyRule = {...rule,judging:{...rule.judging,allowed_patterns:['any']}};
  assert.equal(evaluatePlay(cards('3 4'),anyRule).pattern_type,'any');
  // A greedy free-play response may classify as triple_single; try another rank multiset.
  const mixedAnyRule = {...rule,judging:{...rule.judging,allowed_patterns:[...rule.judging.allowed_patterns,'any']}};
  const previousAny = evaluatePlay(cards('3 3 4 4'),mixedAnyRule);
  assert.equal(previousAny.pattern_type,'any');
  const anyResponseHand = cards('5 5 5 6 6 6');
  assert.equal(evaluatePlay(cards('5 5 5 6'),mixedAnyRule).pattern_type,'triple_single');
  for (const hand of [anyResponseHand,[...anyResponseHand].reverse()]) {
    const result=smart(hand,{evaluated:previousAny},mixedAnyRule);
    assert.equal(result.smartMatched,true);assert.equal(result.evaluated.pattern_type,'any');
    assert.equal(result.cardIds.length,4);assert.equal(new Set(result.cardIds).size,4);
    assert.deepEqual(chosenKinds(hand,result).sort(),['5','5','6','6']);
    assert.equal(canBeat(result.evaluated,previousAny,mixedAnyRule),true);
  }
  // Warm up, then time actual calls (not a source-code assertion). Exercise full two-deck sweeps.
  const deck = copies => cards(rule.rank_order.flatMap(k => Array(['SJ','BJ'].includes(k) ? copies : copies*4).fill(k)));
  const cases = [[cards('3 3 3 3 4 4 4 5 5 5 6 6 7 8 9 10 J Q K A'),null,rule],
    [deck(1),null,rule],[deck(2),null,rule],
    [deck(2),{pattern_type:'airplane_pair',main_rank:5,length:20},rule],
    [deck(2),{pattern_type:'any',main_rank:10,length:54},anyRule],
    [deck(2),{pattern_type:'any',main_rank:14,length:54},anyRule],
    [anyResponseHand,previousAny,mixedAnyRule],
    [deck(2),previousAny,mixedAnyRule],
    [deck(2),{pattern_type:'any',main_rank:10,length:54},mixedAnyRule]];
  for (const args of cases) smart(...args);
  let slowest = 0;
  for (let repeat = 0; repeat < 5; repeat++) for (const args of cases) {
    const start = performance.now(), result = smart(...args), elapsed = performance.now()-start;
    slowest = Math.max(slowest,elapsed); assert.ok(elapsed < 20,'smart selection took '+elapsed.toFixed(2)+'ms');
    assert.equal(new Set(result.cardIds).size,result.cardIds.length);
    if (args[1]?.pattern_type === 'any' && args[1].main_rank === 10) {
      assert.equal(result.cardIds.length,54); assert.equal(result.evaluated.main_rank,11);
      assert.equal(canBeat(result.evaluated,args[1],args[2]),true);
    }
  }

  // Avatar sources are a strict same-origin allowlist; opponents use interactive profile avatars.
  for (const source of ['/uploads/avatars/profile_123.webp',...Object.keys(context.PRESET_AVATARS).map(k => 'preset:'+k)]) {
    assert.equal(context.validateAvatarURL(source),source);
  }
  for (const source of [null,'preset:unknown','javascript:alert(1)','https://evil.test/a.webp','//evil.test/a.webp',
    '/uploads/avatars/../secret.webp','/uploads/avatars/%2e%2e.webp','/uploads/avatars/a.webp?x=1']) {
    assert.equal(context.validateAvatarURL(source),null);
  }
  const opponentTable = Object.create(context.TableView.prototype); let avatarCall;
  Object.assign(opponentTable,{app,freePlay:() => false,activePlayer:() => null,
    avatarLink:(player,size) => {avatarCall=[player,size];return el('button',{},'custom avatar');}});
  const opponentPlayer = {nickname:'Other',player_id:'other',hand_count:0,role:'player'};
  assert.match(opponentTable.opponent({},opponentPlayer,'left').textContent,/custom avatar/);
  assert.deepEqual(avatarCall,[opponentPlayer,'sm']);

  // Raw typing keeps exact whitespace and the caret, while the editable timing state unlocks.
  const rawEditor = new context.RuleEditor(new Element(),app);
  const rawText = ' { "name" : "Typing", "timing" : {"enabled":true,"turn_seconds":42,"bid_seconds":17,"locked":true} }\n';
  rawEditor.raw.value=rawText; rawEditor.raw.setSelectionRange(19,22);rawEditor.fromJSON();
  assert.equal(rawEditor.raw.value,rawText); assert.equal(rawEditor.raw.selectionStart,19);assert.equal(rawEditor.raw.selectionEnd,22);
  assert.equal(rawEditor.rule.timing.locked,false);assert.equal(rawEditor.read().timing.locked,false);
  assert.equal(rawEditor.rule.timing.turn_seconds,42);
  rawEditor.update('timing.bid_seconds',23);
  assert.equal(JSON.parse(rawEditor.raw.value).timing.bid_seconds,23);
  rawEditor.raw.value='{ invalid';rawEditor.fromJSON();assert.equal(rawEditor.raw.value,'{ invalid');
  rawEditor.load({...rule,timing:{...rule.timing,locked:true}});
  assert.equal(JSON.parse(rawEditor.raw.value).timing.locked,false);
  const format = rawEditor.root.querySelectorAll('button').find(n => n.textContent === '格式化 JSON');
  rawEditor.raw.value=rawText;await format.events.click();assert.notEqual(rawEditor.raw.value,rawText);

  // Browser persistence may be entirely blocked. Every authenticated operation still uses memory.
  Object.assign(api,originalApi);
  const profileData = {id:'profile-1',nickname:'Saved',title:'Title',bio:'Bio',favorite_pack_id:'base',
    avatar_url:'preset:spade',games_played:0,games_won:0,win_rate:0,rules_published:0,recent_matches:[]};
  let identityNumber = 0, activeProfile = {...profileData}; const profileRequests = [];
  context.fetch = async (url,options) => {
    profileRequests.push({url,...options});
    if (url.endsWith('/profiles') && options.method === 'POST') {
      activeProfile={...profileData,id:'profile-'+(++identityNumber)};
      return {ok:true,json:async () => ({profile:activeProfile,profile_token:'token-'+identityNumber})};
    }
    if (url.includes('/profiles/') && options.method === 'PUT') activeProfile={...activeProfile,...JSON.parse(options.body)};
    return {ok:true,json:async () => url.includes('/profiles/') ? {profile:activeProfile} : {published:true}};
  };
  const persistentStorage = context.localStorage;
  context.localStorage = {getItem() {throw new Error('blocked');},setItem() {throw new Error('blocked');},removeItem() {throw new Error('blocked');}};
  store.setProfileAuth(null);
  const identityApp = new App();identityApp.state.packs=[{id:'base',name:'Base'}];
  await identityApp.ensureProfile();
  assert.equal(identityApp.state.profileAuth.profileToken,'token-1');assert.equal(identityApp.profileAuth.profileId,'profile-1');
  assert.equal(store.getProfileAuth().profileToken,'token-1');
  const profileRoot = new Element(), profileView = new context.ProfileView(profileRoot,identityApp);
  const auth = identityApp.profileAuth;
  await profileView.mutate(() => api.updateProfile(auth.profileId,auth.profileToken,{title:'Changed'}));
  await profileView.upload({type:'image/png',size:10});
  await profileView.mutate(() => api.deleteAvatar(auth.profileId,auth.profileToken));
  identityApp.accept = (result,nickname) => {assert.equal(nickname,'Entry custom');};
  identityApp.setNickname('Entry custom');
  assert.equal(profileView.dirty,false);
  assert.equal(profileView.draft.nickname,'Saved');
  await identityApp.createRoom({rule_id:'doudizhu'});
  assert.equal(profileView.draft.nickname,'Entry custom','room creation must refresh the untouched Profile draft');
  assert.equal(profileRoot.querySelectorAll('input').find(n => n.name === 'nickname').value,'Entry custom');
  assert.equal(profileView.dirty,false);
  await identityApp.joinRoom('ZYXW');await identityApp.publishRule({name:'Rule'});
  for (const request of profileRequests.filter(r => r.method !== 'GET' && !r.url.endsWith('/profiles'))) {
    assert.equal(request.headers['X-Profile-Token'],'token-1',request.url);
  }
  for (const request of profileRequests.filter(r => /\/rooms(?:\/ZYXW\/join)?$/.test(r.url))) {
    assert.equal(JSON.parse(request.body).nickname,'Entry custom');
  }
  assert.equal(identityApp.state.nickname,'Entry custom');
  assert.equal(activeProfile.nickname,'Entry custom','linked room seat must receive the customized nickname');

  // Both auth statuses surface a recovery banner, without invalidating independent room tokens.
  context.localStorage=persistentStorage;store.setSession(session);identityApp.state.session=session;
  const authenticatedActions = {
    updateProfile:() => profileView.mutate(() => api.updateProfile(auth.profileId,auth.profileToken,{title:'x'})),
    uploadAvatar:() => profileView.upload({type:'image/webp',size:10}),
    deleteAvatar:() => profileView.mutate(() => api.deleteAvatar(auth.profileId,auth.profileToken)),
    createRoom:() => identityApp.createRoom({rule_id:'doudizhu'}),
    joinRoom:() => identityApp.joinRoom('ZYXW'), publishRule:() => identityApp.publishRule({name:'x'}),
  };
  for (const [status,code] of [[401,'unauthorized'],[403,'invalid_token'],[403,'forbidden']]) for (const [name,operation] of Object.entries(authenticatedActions)) {
    identityApp.patch({profileAuthError:null});
    context.fetch=async () => ({ok:false,status,json:async () => ({code,error:'Rejected profile'})});
    await assert.rejects(operation(),error => error.status === status,name);
    assert.match(identityApp.state.profileAuthError,/档案认证失效/);assert.match(profileRoot.textContent,/重置并重建本机牌桌档案/);
    assert.match(profileRoot.textContent,/全新身份.*不继承旧档案/);assert.match(notices.at(-1),/当前房间凭证仍保留/);
    assert.equal(store.getSession().playerToken,'secret');assert.equal(identityApp.state.session.playerToken,'secret');
    assert.equal(identityApp.profileAuth.profileToken,'token-1');assert.equal(profileView.pending,false);
  }
  // An unrelated authorization error must never mark the profile token invalid.
  identityApp.patch({profileAuthError:null});
  await assert.rejects(identityApp.profileAction(() => Promise.reject(Object.assign(new Error('forbidden'),{status:403,code:'not_host'}))));
  assert.equal(identityApp.state.profileAuthError,null);
  api.createProfile=async () => ({profile:{...profileData,id:'new-identity'},profile_token:'fresh-token'});
  identityApp.patch({profileAuthError:'Expired'});
  const resetIdentity=profileRoot.querySelectorAll('button').find(n => n.textContent === '重置并重建本机牌桌档案');
  await resetIdentity.events.click({currentTarget:resetIdentity});
  assert.equal(identityApp.profileAuth.profileToken,'fresh-token');assert.equal(identityApp.state.profileAuthError,null);
  assert.equal(identityApp.state.profile.id,'new-identity');assert.equal(identityApp.state.profile.games_played,0);
  assert.equal(store.getSession().playerToken,'secret');assert.equal(identityApp.state.session.playerToken,'secret');
  api.createProfile=async () => {throw new Error('reset temporarily unavailable');};
  await assert.rejects(identityApp.resetProfile());
  assert.equal(identityApp.profileAuth.profileToken,'fresh-token');assert.equal(store.getSession().playerToken,'secret');
  let finishReset,finishDuringReset;
  api.createProfile=() => new Promise(resolve => {finishReset=resolve;});
  const pendingReset=identityApp.resetProfile();
  api.getProfile=() => new Promise(resolve => {finishDuringReset=resolve;});
  const duringResetLoad=identityApp.loadProfile();
  finishReset({profile:{...profileData,id:'latest-identity'},profile_token:'latest-token'});await pendingReset;
  finishDuringReset({profile:{...profileData,id:'new-identity'}});await duringResetLoad;
  assert.equal(identityApp.state.profile.id,'latest-identity');assert.equal(identityApp.profileAuth.profileToken,'latest-token');

  // Refreshes and avatar changes preserve all four unsaved Profile fields, including after failure.
  const editField = (name,value) => {
    const input=[...profileRoot.querySelectorAll('input'),...profileRoot.querySelectorAll('textarea'),...profileRoot.querySelectorAll('select')].find(n => n.name === name);
    input.value=value;(input.events.input||input.events.change)({target:input});
  };
  editField('nickname','Unsaved');editField('title','Draft title');editField('bio','Draft bio');editField('favorite_pack_id','custom');
  const expectedDraft={...profileView.draft}; assert.equal(profileView.dirty,true);
  assert.equal(profileView.draftRevision,4,'all four Profile fields must advance the draft revision');
  identityApp.applyProfile({...identityApp.state.profile,nickname:'Entry changed while dirty',avatar_url:'preset:heart'});
  assert.deepEqual({...profileView.draft},expectedDraft,'profile changes must preserve a dirty draft');
  identityApp.patch({packs:[{id:'base',name:'Base'},{id:'custom',name:'Custom'}]});
  api.getProfile=async () => ({profile:{...identityApp.state.profile,games_played:10}});await identityApp.loadProfile();
  await profileView.mutate(async () => ({profile:{...identityApp.state.profile,avatar_url:'preset:joker'}}));
  await assert.rejects(profileView.mutate(async () => {throw new Error('save failed');},{saveForm:true}));
  assert.deepEqual({...profileView.draft},expectedDraft);assert.equal(profileView.dirty,true);
  assert.equal(profileRoot.querySelectorAll('input').find(n => n.name === 'nickname').value,'Unsaved');
  await profileView.mutate(async () => ({profile:{...identityApp.state.profile,...expectedDraft}}),{saveForm:true});
  assert.equal(profileView.dirty,false);assert.equal(identityApp.state.nickname,'Unsaved');
  editField('bio','Abandoned');profileRoot.querySelectorAll('button').find(n => n.textContent === '还原修改').events.click();
  assert.equal(profileView.draft.bio,'Draft bio');assert.equal(profileView.dirty,false);

  // A late input event during an in-flight save must survive its successful response.
  for (const [fieldName,newValue] of Object.entries({nickname:'Newer nickname',title:'Newer title',bio:'Newer bio',favorite_pack_id:'base'})) {
    editField('bio','Submitted bio');
    const submittedDraft={...profileView.draft}, submittedRevision=profileView.draftRevision;
    let finishSave;
    const saving=profileView.mutate(() => new Promise(resolve => {finishSave=resolve;}),{saveForm:true});
    assert.equal(profileView.pending,true);
    const fields=[...profileRoot.querySelectorAll('input'),...profileRoot.querySelectorAll('textarea'),...profileRoot.querySelectorAll('select')]
      .filter(n => ['nickname','title','bio','favorite_pack_id'].includes(n.name));
    assert.equal(fields.length,4);assert.ok(fields.every(n => n.disabled),'Profile fields must be disabled while saving');
    // Dispatch explicitly to cover queued input events despite disabled browser controls.
    editField(fieldName,newValue);
    const newerDraft={...profileView.draft};
    assert.equal(profileView.draftRevision,submittedRevision+1);
    finishSave({profile:{...identityApp.state.profile,...submittedDraft}});await saving;
    assert.deepEqual({...profileView.draft},newerDraft,'save response must preserve the newer '+fieldName);
    assert.equal(profileView.dirty,true);assert.equal(profileView.pending,false);
    const refreshedFields=[...profileRoot.querySelectorAll('input'),...profileRoot.querySelectorAll('textarea'),...profileRoot.querySelectorAll('select')]
      .filter(n => ['nickname','title','bio','favorite_pack_id'].includes(n.name));
    assert.ok(refreshedFields.every(n => !n.disabled));
    assert.equal(refreshedFields.find(n => n.name === fieldName).value,newValue);
    await profileView.mutate(async () => ({profile:{...identityApp.state.profile,...newerDraft}}),{saveForm:true});
    assert.equal(profileView.dirty,false);assert.deepEqual({...profileView.draft},newerDraft);
  }

  // Entry nickname drafts survive refreshes; an explicit Profile save synchronizes them.
  identityApp.setNickname('Entry draft');identityApp.applyProfile({...identityApp.state.profile,nickname:'Remote saved'});
  assert.equal(identityApp.state.nickname,'Entry draft');
  identityApp.applyProfile({...identityApp.state.profile,nickname:'Explicit save'},{syncNickname:true});
  assert.equal(identityApp.state.nickname,'Explicit save');assert.equal(identityApp.state.session.nickname,'Explicit save');
  identityApp.applyProfile({...identityApp.state.profile,nickname:'Refresh matching previous'});
  assert.equal(identityApp.state.nickname,'Refresh matching previous');
  identityApp.setNickname('');identityApp.applyProfile({...identityApp.state.profile,nickname:'Fill empty'});
  assert.equal(identityApp.state.nickname,'Fill empty');

  // GET responses lose authority as soon as a later load, avatar update, or PUT occurs.
  let resolveOld,resolveNew;
  api.getProfile=() => new Promise(resolve => {resolveOld=resolve;});
  const staleLoad=identityApp.loadProfile();
  identityApp.applyProfile({...identityApp.state.profile,title:'New mutation'});
  resolveOld({profile:{...profileData,title:'Stale GET'}});await staleLoad;
  assert.equal(identityApp.state.profile.title,'New mutation');
  api.getProfile=() => new Promise(resolve => {resolveOld=resolve;});const firstLoad=identityApp.loadProfile();
  api.getProfile=() => new Promise(resolve => {resolveNew=resolve;});const secondLoad=identityApp.loadProfile();
  resolveNew({profile:{...profileData,title:'Latest GET'}});await secondLoad;
  resolveOld({profile:{...profileData,title:'Older GET'}});await firstLoad;
  assert.equal(identityApp.state.profile.title,'Latest GET');
  let publishCount=0;api.publishRule=async () => {publishCount++;return {id:'published-once'};};
  api.getProfile=async () => {throw new Error('transient GET failure');};
  assert.equal((await identityApp.publishRule({name:'Published'})).id,'published-once');assert.equal(publishCount,1);

  // Fast pointer release beyond either edge incorporates the entire crossed segment, even without move events.
  const dragApp=new App(), dragRoot=new Element(), dragTable=new context.TableView(dragRoot,dragApp);
  const sweepCards=cards('3 4 5 6 7');
  const sweepState={room_code:'SWEEP',phase:'playing',rule:manualRule,current_turn_player_id:'seat',
    players:[{player_id:'seat',nickname:'Player',hand:sweepCards}],action_log:[{action:'deal'}],chat_history:[]};
  dragApp.state.session=session;dragApp.state.room=sweepState;dragApp.state.connection='connected';
  const strip=el('div',{class:'hand-cards'}), scroll=el('div',{class:'hand-scroll'},strip);
  scroll.clientWidth=160;scroll.scrollWidth=260;
  scroll.getBoundingClientRect=() => ({left:0,right:160,width:160,top:0,bottom:150});
  const cardNodes=sweepCards.map((c,i) => {
    const node=el('button',{class:'xcard',dataset:{cardId:c.id}});
    node.getBoundingClientRect=() => ({left:i*40-scroll.scrollLeft,right:i*40+60-scroll.scrollLeft,top:0,bottom:120});
    strip.append(node);return node;
  });
  dragRoot.replaceChildren(el('div',{class:'hand-scroll-controls'}),scroll);dragTable.bindSweep();
  assert.equal(dragRoot.querySelector('.hand-scroll-controls').classList.contains('overflow'),true);
  scroll.scrollWidth=160;dragTable.updateHandScrollControls();
  assert.equal(dragRoot.querySelector('.hand-scroll-controls').classList.contains('overflow'),false);
  scroll.scrollWidth=260;dragTable.updateHandScrollControls();
  const pointer=(x,y=50) => ({clientX:x,clientY:y,button:0,pointerId:1,isPrimary:true,preventDefault() {}});
  strip.events.pointerdown(pointer(10));strip.events.pointerup(pointer(500));
  assert.deepEqual([...dragTable.selected],sweepCards.map(c => c.id));
  let clickPrevented=false,clickStopped=false;
  strip.events.click({detail:1,preventDefault:() => {clickPrevented=true;},stopImmediatePropagation:() => {clickStopped=true;}});
  assert.equal(clickPrevented,true);assert.equal(clickStopped,true);
  assert.ok(cardNodes.every(n => !n.classList.contains('drag-preview')));
  dragTable.selected.clear();strip.events.pointerdown(pointer(210));strip.events.pointermove(pointer(-80));
  assert.ok(cardNodes.every(n => n.classList.contains('drag-preview')));
  strip.events.pointerup(pointer(-80));assert.equal(dragTable.selected.size,5);
  for (const end of ['pointercancel','lostpointercapture']) {
    strip.events.pointerdown(pointer(10));strip.events.pointermove(pointer(140));
    assert.ok(cardNodes.some(n => n.classList.contains('drag-preview')));
    const edgeId=[...intervals].find(([,t]) => t.ms === 16)[0];
    strip.events[end](pointer(140));assert.equal(intervals.has(edgeId),false);
    assert.ok(cardNodes.every(n => !n.classList.contains('drag-preview')));
  }
  dragTable.selected.clear();strip.events.pointerdown(pointer(10));strip.events.pointermove(pointer(155));
  const [edgeId,edge]=[...intervals].find(([,t]) => t.ms === 16);
  for (let i=0;i<12;i++) edge.callback();
  assert.ok(scroll.scrollLeft>0);strip.events.pointerup(pointer(155));
  assert.equal(dragTable.selected.size,5);assert.equal(intervals.has(edgeId),false);
  const beforeScroll=scroll.scrollLeft;dragTable.scrollHand(-1);assert.ok(scroll.scrollLeft<beforeScroll);assert.equal(scroll.scrollBehavior,'smooth');
  scroll.scrollLeft=0;dragTable.selected.clear();dragTable.dragSelect=false;
  strip.events.pointerdown(pointer(10));strip.events.pointerup(pointer(500));assert.equal(dragTable.selected.size,0);
  dragTable.dragSelect=true;

  // Each selection context change removes the previous smart-recognition message.
  dragTable.smartNotice='old';dragApp.dispatchEvent(new Event('room-message',{detail:{type:'hint',card_ids:[sweepCards[0].id]}}));
  assert.equal(dragTable.smartNotice,'');
  dragTable.smartNotice='old';dragTable.toggleCard(sweepCards[0].id);assert.equal(dragTable.smartNotice,'');
  dragApp.send=() => {};
  for (const type of ['play_cards','pass_turn','request_hint','restart_game']) {
    dragTable.smartNotice='old';await dragTable.action(type);assert.equal(dragTable.smartNotice,'');
  }
  // Use the real hand controls; rendering cards is not needed for a control/layout assertion.
  const handState={...sweepState,draw_pile_count:0,discard_pile_count:0};
  const me={...sweepState.players[0],hand:[],hand_count:0,role:'player',draws_this_turn:0};
  let handNode=dragTable.hand(handState,me,true,false);
  assert.ok(handNode.textContent.includes('‹ 向左滑动手牌'));assert.ok(handNode.textContent.includes('向右滑动手牌 ›'));
  dragTable.render=() => {};
  handNode.querySelectorAll('button').find(n => n.textContent === '滑选牌').events.click();assert.equal(dragTable.dragSelect,false);
  handNode=dragTable.hand(handState,me,true,false);
  handNode.querySelectorAll('button').find(n => n.textContent === '滚动手牌').events.click();assert.equal(dragTable.dragSelect,true);
  dragTable.smartNotice='old';handNode.querySelectorAll('button').find(n => n.textContent === '重选').events.click();
  assert.equal(dragTable.smartNotice,'');assert.equal(dragTable.selected.size,0);
  delete dragTable.render;dragTable.renderRoom=() => new Element();
  dragTable.render();dragTable.smartNotice='old';sweepState.action_log.push({action:'deal'});dragTable.render();assert.equal(dragTable.smartNotice,'');
  dragTable.smartNotice='old';sweepState.room_code='OTHER';dragTable.render();assert.equal(dragTable.smartNotice,'');

  // Countdown uses server clock offset and clears the previous ticker on finish, disconnect and leave.
  const clockRoot=el('div',{},el('span',{class:'countdown-text'}),el('span',{class:'ring-progress'}),el('span',{class:'countdown-bar'}));
  const clockTable=Object.create(context.TableView.prototype);
  Object.assign(clockTable,{app:dragApp,root:clockRoot,clockOffset:120});
  const nowSeconds=vm.runInContext('Date.now()/1000',context);
  dragApp.state.room={phase:'playing',turn_deadline_at:nowSeconds+120+9.4,turn_duration_seconds:25};
  clockTable.syncCountdown();assert.equal(clockRoot.querySelector('.countdown-text').textContent,'10s');
  assert.equal(clockRoot.querySelector('.countdown-bar').style.width,'40%');
  assert.ok(Math.abs(Number(clockRoot.querySelector('.ring-progress').style.strokeDashoffset)-113.097*.6)<.00001);
  let ticker=clockTable.countdownTimer;assert.equal(intervals.get(ticker).ms,250);
  dragApp.state.room.phase='finished';clockTable.syncCountdown();assert.equal(intervals.has(ticker),false);assert.equal(clockTable.countdownTimer,null);
  dragApp.state.room.phase='bidding';clockTable.syncCountdown();ticker=clockTable.countdownTimer;
  dragApp.state.connection='disconnected';clockTable.syncCountdown();assert.equal(intervals.has(ticker),false);
  dragApp.state.connection='connected';clockTable.syncCountdown();ticker=clockTable.countdownTimer;
  dragApp.state.room=null;clockTable.syncCountdown();assert.equal(intervals.has(ticker),false);

  // Live tunnel details are retained, polled while starting, stopped in terminal states, and refreshed before copy.
  const networkApp=new App(), networkTable=Object.create(context.TableView.prototype);
  Object.assign(networkTable,{app:networkApp,root:new Element()});
  for (const [status,text] of [['starting','正在启动公网隧道…'],['running','公网隧道运行中'],['error','公网隧道启动失败'],['off','公网隧道未开启']]) {
    api.serverInfo=async () => ({urls:['http://192.168.1.2:8000'],public_url:status === 'running' ? 'https://public.example' : null,
      tunnel:{status,provider:'cloudflared',error:status === 'error' ? 'Connection refused' : null}});
    await networkApp.refreshServerInfo();
    const panel=networkTable.networkPanel();assert.ok(panel.textContent.includes(text));assert.match(panel.textContent,/cloudflared/);
    assert.equal(networkApp.state.serverInfo,networkApp.serverInfo);
    if (status === 'starting') assert.equal(timeouts.get(networkApp.serverInfoTimer).ms,3000);
    else assert.equal(networkApp.serverInfoTimer,null);
    if (status === 'error') assert.match(panel.textContent,/Connection refused.*--public-url/);
  }
  let copied;
  context.navigator={clipboard:{writeText:async text => {copied=text;}}};context.window.isSecureContext=true;
  api.serverInfo=async () => ({public_url:'https://fresh.example',tunnel:{status:'running',provider:'localhost.run'}});
  await networkTable.copyInvite('ABCD');assert.equal(copied,'https://fresh.example/?room=ABCD');
  networkApp.serverInfo={public_url:null};assert.equal(networkTable.inviteURL('ABCD'),'http://localhost:8000/?room=ABCD');
  const css=await readFile(`${root}/static/css/styles.css`,'utf8');
  assert.match(css,/\.opponent\.eliminated \.opponent-info\s*\{[^}]*border-style:dashed/);
  assert.doesNotMatch(css,/\.opponent\.eliminated\s*\{[^}]*opacity:/);
  const materials=await readFile(`${root}/static/css/atelier.css`,'utf8');
  const layout=await readFile(`${root}/static/css/table.css`,'utf8');
  assert.match(layout,/\.played-cards\s*\{[^}]*overflow-x:auto[^}]*padding:/);
  assert.match(materials,/\.xcard-art-window\s*\{[^}]*position:absolute[^}]*inset:0;[^}]*overflow:hidden/);
  assert.match(materials,/\.xcard-art-img[^{]*\{[^}]*width:100%[^}]*height:100%[^}]*object-fit:cover/);
  assert.match(materials,/\.xcard-art-window::after\s*\{[^}]*at 0% 0%[^}]*at 100% 100%/);
  assert.match(materials,/\.xcard\s*\{\s*--fade-size:\s*56% 52%/);
  assert.match(materials,/\.xcard\.joker\s*\{\s*--fade-size:\s*56% 64%/);
  const fade = materials.match(/\.xcard-art-window::after\s*\{[^}]+/)[0];
  const ramp = ['0.92) 0%', '0.78) 24%', '0.48) 50%', '0.18) 76%', '0) 100%'];
  assert.deepEqual([...fade.matchAll(/rgba\(255,\s*255,\s*255,\s*([\d.]+\) \d+%)/g)].map(m=>m[1]), [...ramp,...ramp]);
  assert.doesNotMatch(css+materials,/#ffffffed\s+80%/i);
  assert.match(materials,/\.xcard-corner-br\s*\{[^}]*rotate\(180deg\)/);
  assert.doesNotMatch(css+materials+layout,/\.xcard-corner-(tr|bl)\b/);
  for(const kind of context.KINDS){
    const card=context.renderCard(context.previewCard(kind),{facesMap:{[kind]:'/uploads/card_faces/pack/test.webp'}});
    const art=card.querySelector('.xcard-art-window');
    assert.equal(art.querySelector('img').src,'/uploads/card_faces/pack/test.webp');
    assert.equal(card.querySelectorAll('.xcard-corner').length,2);
    assert.equal(card.querySelector('.xcard-corner-tr'),null);
    assert.equal(card.querySelector('.xcard-corner-bl'),null);
    for(const corner of ['tl','br']){
      const index=card.querySelector('.xcard-corner-'+corner);
      assert.ok(index && !art.contains(index));
      assert.equal(index.textContent,kind==='SJ'?'小王★':kind==='BJ'?'大王★':kind+'♠');
    }
  }
  // History outlives the player and their custom face pack.
  let historyBody;
  context.modal=(_, ...content)=>{historyBody=el('div',{},...content);};
  dragTable.lastTrick=[{player_id:'gone',cards:[sweepCards[0]],evaluated:{pattern_type:'single'}}];
  dragTable.historyModal({...handState,table_plays:[]});
  assert.match(historyBody.querySelector('.record-row').textContent,/玩家 · /);
  assert.equal(historyBody.querySelector('img').src,'/assets/base_deck/3.svg');
  context.modal=apiModule.modal;

  const drawState={...handState,bottom_cards:[],draw_pile_count:2,
    rule:{...manualRule,dealing:{...manualRule.dealing,allow_manual_draw:true}}};
  const stock=dragTable.piles(drawState,me).querySelector('.draw-stack');
  const draw=dragTable.hand(drawState,me,true,false).querySelectorAll('button').find(b=>b.textContent==='摸牌');
  assert.equal(stock.dataset.focus,'action-draw_card-stock');
  assert.equal(draw.dataset.focus,'action-draw_card-hand');

  // Log events preserve body-level flights until the next full render.
  document.body=new Element('body');
  let cancelled=0;
  const back=context.renderCardBack();
  back.animate=()=>({cancel:()=>cancelled++});
  back.remove=()=>{document.body.children=document.body.children.filter(n=>n!==back);};
  context.flyOut(back,back.getBoundingClientRect(),[],150);
  dragApp.state.room=sweepState;
  dragTable.drawerOpen=true;
  dragTable.drawerTab='log';
  dragRoot.replaceChildren(dragTable.drawer(sweepState));
  const log=dragRoot.querySelector('.action-log');
  dragApp.dispatchEvent(new Event('room-message',{detail:{type:'event',event:{kind:'player_left',message:'Player left'}}}));
  assert.equal(dragRoot.querySelector('.action-log'),log);
  assert.match(log.textContent,/Player left/);
  assert.ok(document.body.contains(back));
  dragTable.render();
  assert.equal(cancelled,1);
  assert.ok(!document.body.contains(back));
  context.cancel();
  assert.equal(cancelled,1);

  // Hidden hands only render backs. Check the clockwise mapping from a non-host seat.
  for(const n of [2,3,4]){
    const players=Array.from({length:n},(_,i)=>({...me,seat_index:i,player_id:'s'+i,
      hand_count:5,hand:i===1?sweepCards:undefined,nickname:'Seat '+i}));
    const plays=players.map((p,i)=>({player_id:p.player_id,cards:[sweepCards[i]],evaluated:{pattern_type:'single'}}));
    const state={...handState,players,rule:{...manualRule,bidding:{enabled:false}},bottom_cards:[],bottom_cards_count:0,
      table_plays:[plays[0],...plays],current_turn_player_id:'s1'};
    const game=dragTable.game(state,players[1],false);
    assert.equal(game.querySelectorAll('.play-zone').length,n);
    assert.equal(game.querySelectorAll('.opponent-fan .xcard-back').length,5*(n-1));
    assert.equal(game.querySelector('.play-bottom').dataset.player,'s1');
    assert.equal(game.querySelector('.current-play').dataset.player,'s'+(n-1));
    const positions=n===2?['top']:n===3?['right','left']:['right','top','left'];
    positions.forEach((pos,i)=>{
      const id='s'+((i+2)%n);
      assert.equal(game.querySelector('.seat-'+pos).dataset.player,id);
      assert.equal(game.querySelector('.play-'+pos).dataset.player,id);
    });
  }
  assert.match(css,/\.hand-scroll\.scroll-mode[^}]*touch-action:pan-x pan-y/);
  console.log('Milestone B: patterns, drag, identity, drafts, timing and tunnels passed; slowest sweep '+slowest.toFixed(2)+'ms');
  return 'Frontend regressions passed';
}

if (import.meta.url.startsWith('file:')) {
  console.log(await runFrontendRegressions(fileURLToPath(new URL('..', import.meta.url))));
}
