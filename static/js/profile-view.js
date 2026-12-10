import {api,store,el,button,badge,field,select,title,renderAvatar,PRESET_AVATARS} from './api.js';

export class ProfileView {
  constructor(root,app) {
    this.root=root;this.app=app;this.pending=false;this.draft=null;this.dirty=false;this.draftRevision=0;
    app.addEventListener('change',e=>{
      if(e.detail.includes('profile')&&!this.dirty)this.syncDraft();
      if(e.detail.some(k=>['profile','packs','profileAuthError'].includes(k)))this.render();
    });
    this.render();
  }
  syncDraft(profile=this.app.state.profile) {
    if(!profile)return;
    this.draft=Object.fromEntries(['nickname','title','bio','favorite_pack_id'].map(k=>[k,profile[k]||'']));this.dirty=false;
  }
  recoveryBanner() {
    const error=this.app.state.profileAuthError;
    return error&&el('section',{class:'panel profile-auth-error',role:'alert'},el('strong',{},error),
      el('p',{},'重置会在服务器创建一个全新身份，不继承旧档案的战绩和统计；当前房间及其有效凭证会保留。'),
      button('重置并重建本机牌桌档案',e=>this.app.run(()=>this.mutate(async()=>({profile:await this.app.resetProfile()}),{resetDraft:true}),e.currentTarget),'btn btn-danger',{disabled:this.pending}));
  }
  async mutate(operation, {saveForm=false,resetDraft=false} = {}) {
    if(this.pending)return;
    const submittedRevision=this.draftRevision;
    this.pending=true;this.render();
    try {const {profile}=await this.app.profileAction(operation);this.app.applyProfile(profile,{syncNickname:saveForm});if((saveForm||resetDraft)&&this.draftRevision===submittedRevision)this.syncDraft(profile);}
    finally {this.pending=false;this.render();}
  }
  async upload(file) {
    if(!file)return;
    if(!['image/png','image/jpeg','image/webp','image/gif'].includes(file.type))throw new Error('请选择 PNG / JPG / WebP / GIF 图片');
    if(file.size>5*1024*1024)throw new Error('头像不能超过 5 MB');
    const auth=this.app.profileAuth||store.getProfileAuth();
    // The backend crops the first frame to 256 × 256 WebP and bounds decoded pixels.
    return this.mutate(()=>api.uploadAvatar(auth.profileId,auth.profileToken,file));
  }
  render() {
    const p=this.app.state.profile;
    if(!p){this.root.replaceChildren(el('div',{class:'page'},title('PLAYER HOME','个人主页','正在同步你的牌桌身份…'),button('重试同步',e=>this.app.run(()=>this.app.ensureProfile(),e.currentTarget))));return;}
    if(!this.draft)this.syncDraft(p);
    const auth=this.app.profileAuth||store.getProfileAuth();
    const run=operation=>this.app.run(()=>this.mutate(operation));
    const input=el('input',{type:'file',class:'file-input',accept:'image/png,image/jpeg,image/webp,image/gif',disabled:this.pending,onchange:e=>{const file=e.target.files[0];e.target.value='';this.app.run(()=>this.upload(file));}});
    const draftInput=key=>e=>{this.draft[key]=e.target.value;this.dirty=true;this.draftRevision++;};
    const nickname=el('input',{name:'nickname',required:true,maxLength:24,value:this.draft.nickname,disabled:this.pending,oninput:draftInput('nickname')});
    const personalTitle=el('input',{name:'title',maxLength:24,value:this.draft.title,disabled:this.pending,oninput:draftInput('title')});
    const bio=el('textarea',{name:'bio',maxLength:160,rows:3,value:this.draft.bio,disabled:this.pending,oninput:draftInput('bio')});
    const pack=select(this.app.state.packs.map(pack=>[pack.id,pack.name]),this.draft.favorite_pack_id,draftInput('favorite_pack_id'),{name:'favorite_pack_id',disabled:this.pending});
    const form=el('form',{class:'panel profile-form',onsubmit:e=>{e.preventDefault();this.app.run(()=>this.mutate(()=>api.updateProfile(auth.profileId,auth.profileToken,{nickname:nickname.value.trim(),title:personalTitle.value.trim(),bio:bio.value.trim(),favorite_pack_id:pack.value}),{saveForm:true}),e.submitter);}},el('h2',{},'编辑个人主页'),field('昵称',nickname),field('个性称号',personalTitle,'最多 24 字'),field('个人简介',bio,'最多 160 字'),field('常用卡面套装',pack),el('button',{type:'submit',class:'btn btn-gold',disabled:this.pending},'保存个人主页'),button('还原修改',()=>{this.syncDraft();this.render();},'btn btn-ghost',{disabled:this.pending}));
    const personalPacks=new Set(store.getPersonalPacks());
    const count=this.app.state.packs.filter(pack=>personalPacks.has(pack.id)).length;
    const stats=[['总对局数',p.games_played],['胜场',p.games_won],['胜率',p.win_rate+'%'],['已发布规则',p.rules_published],['个人卡面包数量',count]];
    this.root.replaceChildren(el('div',{class:'page profile-page'},this.recoveryBanner(),title('PLAYER HOME','你的牌桌身份。','头像、牌风与每一场相聚，都留在这里。'),el('section',{class:'panel identity-hero'},renderAvatar(p,'hero'),el('div',{},el('h2',{},p.nickname),p.title&&badge(p.title,'gold'),el('p',{class:'muted'},p.bio||'写一句自我介绍，让牌友认识你。'),el('div',{class:'row wrap'},el('label',{class:'btn'},'上传自定义头像',input),button('恢复默认',()=>run(()=>api.deleteAvatar(auth.profileId,auth.profileToken)),'btn btn-ghost',{disabled:this.pending})),el('p',{class:'small muted'},'PNG / JPG / WebP / GIF · 最多 5 MB · 自动居中裁剪为 256×256 WebP'),el('div',{class:'avatar-presets row wrap'},Object.entries(PRESET_AVATARS).map(([key,symbol])=>button(symbol,()=>run(()=>api.updateProfile(auth.profileId,auth.profileToken,{avatar_url:'preset:'+key})),'avatar-preset'+(p.avatar_url==='preset:'+key?' active':''),{disabled:this.pending,'aria-label':'使用 '+key+' 头像','aria-pressed':String(p.avatar_url==='preset:'+key)}))))),el('div',{class:'profile-stats'},stats.map(([label,value])=>el('div',{class:'panel stat-card'},el('strong',{},value),el('span',{class:'muted'},label)))),el('p',{class:'small muted'},'个人卡面包数量统计本浏览器创建且仍存在的套装。'),form,el('section',{class:'panel recent-matches'},el('div',{class:'section-heading'},el('h2',{},'最近对局 · 最多 20 场'),button('刷新战绩',e=>this.app.run(()=>this.app.loadProfile(),e.currentTarget),'btn btn-small')),p.recent_matches.length?p.recent_matches.slice(0,20).map(m=>el('article',{class:'match-row'},el('div',{},el('strong',{},m.rule_name),el('p',{class:'small muted'},'房间 '+m.room_code+' · '+m.players.filter(x=>x.profile_id!==p.id).map(x=>x.nickname).join('、'))),el('div',{class:'row wrap'},badge(({landlord:'地主',peasant:'农民',player:'玩家'})[m.role]||m.role),badge(({win:'胜利',eliminated:'淘汰',loss:'惜败'})[m.result]||m.result,m.result==='win'?'gold':'danger'),el('time',{dateTime:m.finished_at,class:'small muted'},new Date(m.finished_at).toLocaleString('zh-CN'))))):el('p',{class:'muted'},'还没有战绩，邀请朋友开一桌吧。'))));
  }
}
