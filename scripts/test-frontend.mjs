/** Dependency-free frontend regressions: node scripts/test-frontend.mjs */
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
import {fileURLToPath} from 'node:url';

export async function runFrontendRegressions(root) {
  class Element {
    constructor(tag = 'div') {
      this.tagName = tag.toUpperCase(); this.children = []; this.dataset = {};
      this.value = ''; this.disabled = false; this.selected = false; this.className = '';
      this.events = {}; this.scrollLeft = 0; this.selectionStart = null;
      this.classList = {add() {}, remove() {}, toggle() {}};
    }
    append(...nodes) { this.children.push(...nodes); }
    replaceChildren(...nodes) { this.children = nodes.map(n => n instanceof Element ? n : String(n)); }
    setAttribute(key, value) { this[key] = value; }
    removeAttribute(key) { delete this[key]; }
    addEventListener(key, listener) { this.events[key] = listener; }
    get textContent() { return this.children.map(n => n instanceof Element ? n.textContent : String(n)).join(''); }
    set textContent(value) { this.children = [String(value)]; }
    contains(node) { return this === node || this.children.some(n => n instanceof Element && n.contains(node)); }
    querySelectorAll(selector) {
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
  const document = {activeElement:null, hidden:false, createElement:tag => new Element(tag), createTextNode:text => text};
  const storage = new Map();
  const location = {origin:'http://localhost:8000', protocol:'http:', host:'localhost:8000', href:'http://localhost:8000/', search:'', hash:''};
  const context = vm.createContext({
    document, window:{location}, location, history:{replaceState() {}},
    URL, URLSearchParams, FormData:class { append() {} }, AbortController, Node:Element, EventTarget:Events, CustomEvent:Event, Event,
    localStorage:{getItem:key => storage.get(key), setItem:(key,value) => storage.set(key,value), removeItem:key => storage.delete(key)},
    setTimeout:() => 1, clearTimeout() {}, setInterval:() => 1, clearInterval() {},
    confirm:() => true, WebSocket:class { static OPEN = 1; close() {} },
  });
  const load = async (name, names) => {
    const source = (await readFile(`${root}/static/js/${name}.js`, 'utf8')).replace(/^import .*;\r?\n/gm, '').replace(/export /g, '');
    return vm.runInContext(`(() => {${source}\nreturn {${names}};})()`, context);
  };
  const apiModule = await load('api', 'api,store,RoomSocket,invalidSession,el,button,badge,field,select,title,copy,modal,downloadJSON');
  Object.assign(context, apiModule);
  const {api, store, RoomSocket, el} = apiModule;
  Object.assign(context, await load('card-renderer', 'KINDS,renderCard,renderCardBack,previewCard,resolveFaceURL'));
  Object.assign(context, await load('table-view', 'TableView,PATTERNS'));
  Object.assign(context, await load('rule-editor', 'RuleEditor'));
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

  // Only the two local image directories are accepted, after normalization.
  for (const source of ['https://elsewhere.test/uploads/card_faces/a.webp','//localhost:8000/assets/base_deck/K.svg',
    'blob:http://localhost:8000/id','data:image/png;base64,a','/api/v1/rooms',
    '/uploads/card_faces/../../api/v1/rooms','/uploads/card_faces/%252e%252e/api']) {
    assert.equal(context.resolveFaceURL({kind:'K'}, {K:source}), '/assets/base_deck/K.svg');
  }
  assert.equal(context.resolveFaceURL({kind:'K'}, {K:'/static/assets/base_deck/K.svg'}), '/assets/base_deck/K.svg');
  assert.equal(context.resolveFaceURL({kind:'K'}, {K:'/uploads/card_faces/pack/K.webp?v=2'}), '/uploads/card_faces/pack/K.webp?v=2');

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
  return 'Frontend regressions passed';
}

if (import.meta.url.startsWith('file:')) {
  console.log(await runFrontendRegressions(fileURLToPath(new URL('..', import.meta.url))));
}
