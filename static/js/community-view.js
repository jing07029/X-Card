import {api,timerLabel,el,button,badge,field,select,title,modal,downloadJSON} from './api.js';
export class CommunityView {
  constructor(root,app) {
    this.root=root;this.app=app;this.filters={q:'',dealing_mode:'',judging_mode:'',players:'',tag:'',sort:'newest',limit:50,offset:0};this.sequence=0;
    this.pagination=el('nav',{class:'row wrap community-pagination','aria-label':'社区规则分页'});this.grid=el('div',{class:'community-grid'});this.count=el('span',{class:'small muted'},'正在获取规则…');
    const update=(key,value)=>{this.filters[key]=value;this.filters.offset=0;this.sequence++;this.controller?.abort();clearTimeout(this.timer);this.timer=setTimeout(()=>this.refresh(),key==='q'||key==='tag'?300:0);};
    const search=el('input',{type:'search',class:'community-search',placeholder:'搜索玩法、作者或灵感…','aria-label':'搜索社区规则',oninput:e=>update('q',e.target.value)});
    this.root.append(el('div',{class:'page community-page'},title('THE RULES EXCHANGE','好玩法，值得一起玩。','探索经典，发现新鲜灵感。带走一套规则，或把它改编成自己的版本。'),el('div',{class:'community-feature felt'},el('div',{},el('span',{class:'eyebrow'},'BUILT TO BE SHARED'),el('h2',{},'从经典斗地主，到下一种可能。'),el('p',{class:'muted'},'每一套规则都可查看、下载、改编。找到心仪玩法，直接开桌。')),el('div',{class:'feature-suits','aria-hidden':'true'},'♠ ♥ ♣ ♦')),el('section',{class:'panel community-filters'},search,el('div',{class:'filter-row'},field('发牌方式',select([['','全部发牌'],['auto_deal','自动发牌'],['manual_draw','人工摸牌']],'',e=>update('dealing_mode',e.target.value))),field('判定方式',select([['','全部判定'],['auto_judge','自动判定'],['manual_judge','人工判定']],'',e=>update('judging_mode',e.target.value))),field('玩家人数',select([['','不限人数'],['2','2 人'],['3','3 人'],['4','4 人']],'',e=>update('players',e.target.value))),field('排序',select([['newest','最新发布'],['popular','最多点赞'],['downloads','最多下载']],'newest',e=>update('sort',e.target.value))),field('精确标签',el('input',{placeholder:'例如：沙盒','aria-label':'按标签筛选',oninput:e=>update('tag',e.target.value)})),button('↻ 刷新',()=>this.refresh(),'btn'))),el('div',{class:'section-heading'},el('h2',{},'发现规则'),this.count),this.grid,this.pagination));
    app.addEventListener('community-refresh',()=>this.refresh());app.addEventListener('change',e=>{if(e.detail.includes('tab')&&app.state.tab==='community')this.refresh();});this.refresh();
  }
  async refresh() {
    const seq=++this.sequence;this.controller?.abort();this.controller=new AbortController();this.grid.setAttribute('aria-busy','true');for(const control of this.pagination.querySelectorAll('button'))control.disabled=true;
    try {const data=await api.rules(this.filters,this.controller.signal);if(seq!==this.sequence)return;this.count.textContent='共 '+data.total+' 套规则';this.renderPagination(data);this.grid.replaceChildren(...(data.items.length?data.items.map(r=>this.card(r)):[el('div',{class:'empty-state panel'},el('h3',{},'这里还没有这样的玩法'),el('p',{class:'muted'},'试试其他关键词，或到规则工坊创造你的第一套。'),button('去规则工坊 →',()=>this.app.route('editor'),'btn btn-gold'))]));}
    catch(error){if(error.name!=='AbortError'&&seq===this.sequence){this.count.textContent='获取失败';this.pagination.replaceChildren();this.grid.replaceChildren(el('div',{class:'empty-state panel'},el('p',{},error.message),button('重新加载',()=>this.refresh(),'btn')));}}
    finally {if(seq===this.sequence)this.grid.removeAttribute('aria-busy');}
  }
  renderPagination({total,limit,offset}) {
    const page = next => {this.filters.offset=next;this.refresh();};
    this.pagination.replaceChildren(...(total>limit ? [
      button('上一页',()=>page(Math.max(0,offset-limit)),'btn',{disabled:offset===0}),
      el('span',{class:'small muted'},'第 '+(Math.floor(offset/limit)+1)+' / '+Math.ceil(total/limit)+' 页'),
      button('下一页',()=>page(offset+limit),'btn',{disabled:offset+limit>=total}),
    ] : []));
  }
  async details(entry) {const r=await api.rule(entry.id);modal(r.name,el('div',{class:'row wrap'},badge(r.is_official?'官方预设':'社区原创','gold'),badge(r.min_players+'–'+r.max_players+' 人')),el('p',{},r.description),el('p',{class:'small muted'},'作者：'+r.author),el('textarea',{class:'json-editor detail-json',readOnly:true,value:JSON.stringify(r.rule_definition,null,2),'aria-label':'规则详情 JSON'}),button('改编这套规则 →',()=>{document.querySelector('dialog[open]')?.close();this.app.dispatchEvent(new CustomEvent('edit-rule',{detail:r.rule_definition}));},'btn btn-gold'));}
  card(r) {
    const artwork=r.id==='doudizhu'?'♛':r.dealing_mode==='manual_draw'?'✦':'♠';
    const likes=el('span',{},'♡ '+r.likes);const downloads=el('span',{},'↓ '+r.downloads);
    return el('article',{class:'community-card panel'},el('div',{class:'rule-card-art '+(r.is_official?'official-art':'')},el('span',{'aria-hidden':'true'},artwork),badge(r.is_official?'官方预设':'社区原创',r.is_official?'gold':''),badge(r.min_players===r.max_players?r.min_players+' 人':r.min_players+'–'+r.max_players+' 人')),el('div',{class:'rule-card-body'},el('h2',{},r.name),el('div',{class:'row tight wrap'},badge(timerLabel(r.rule_definition)),badge(r.dealing_mode==='auto_deal'?'自动发牌':'人工摸牌'),badge(r.judging_mode==='auto_judge'?'自动判定':'人工判定')),el('p',{class:'rule-description'},r.description||'作者还没有留下玩法说明。'),el('div',{class:'rule-tags row tight wrap'},r.tags.map(tag=>el('span',{},'#'+tag))),el('div',{class:'rule-meta'},el('span',{},'by '+r.author),likes,downloads),el('div',{class:'rule-card-actions'},button('点赞',e=>this.app.run(async()=>{const result=await api.likeRule(r.id);r.likes=result.likes;likes.textContent='♡ '+result.likes;},e.currentTarget),'btn btn-small'),button('详情 / JSON',e=>this.app.run(()=>this.details(r),e.currentTarget),'btn btn-small'),button('改编',()=>this.app.dispatchEvent(new CustomEvent('edit-rule',{detail:r.rule_definition})),'btn btn-small'),button('下载 JSON',e=>this.app.run(async()=>{const rule=await api.downloadRule(r.id);downloadJSON(rule,r.id+'.json');r.downloads++;downloads.textContent='↓ '+r.downloads;},e.currentTarget),'btn btn-small')),button('一键开房 →',e=>this.app.run(()=>this.app.createRoom({rule_id:r.id}),e.currentTarget),'btn btn-gold btn-wide')));
  }
}
