import {api,store,el,button,badge,field,select,title,modal} from './api.js';
import {KINDS,renderCard,previewCard} from './card-renderer.js';
export class CardStudio {
  constructor(root,app) {this.root=root;this.app=app;this.packId=app.state.packId;this.kind='A';this.guides=false;this.pending=0;this.uploadQueue=Promise.resolve();app.addEventListener('change',e=>{if(e.detail.some(k=>['packs','kinds','packId'].includes(k))) {if(!app.state.packs.some(p=>p.id===this.packId)) this.packId='base';this.render();}});this.render();}
  get pack() {return this.app.state.packs.find(p=>p.id===this.packId) || {id:'base',name:'经典皇家牌面',is_builtin:true,faces:{}};}
  newPack() {
    return new Promise(resolve=>{
      const name=el('input',{required:true,maxLength:80,placeholder:'例如：我的森林牌组',value:'我的自定义卡面包'});
      const author=el('input',{required:true,maxLength:80,value:this.app.state.nickname||'Anonymous'});
      let result=null;
      const dialog=modal('新建我的自定义卡面包',el('p',{class:'muted'},'可以只替换喜欢的牌面，其余自动使用经典皇家牌面。'),el('form',{onsubmit:e=>{e.preventDefault();this.app.run(async()=>{const pack=await api.createPack({name:name.value.trim(),author:author.value.trim()});store.addPersonalPack(pack.id);this.packId=pack.id;await this.app.loadPacks();result=pack;dialog.close();this.app.toast('卡面包已创建，开始你的创作。');},e.submitter);}},field('卡面包名称',name),field('作者',author),el('button',{type:'submit',class:'btn btn-gold btn-wide'},'创建卡面包')));
      dialog.addEventListener('close',()=>resolve(result));name.select();
    });
  }
  async upload(kind,file,requestedPackId=this.packId) {
    if(!file) return;
    if(file.size > 5*1024*1024) throw new Error('图片不能超过 5 MB');
    const pack=this.app.state.packs.find(p=>p.id===requestedPackId);
    if(!pack || pack.is_builtin) return;
    const packId=pack.id;
    return this.mutate(async()=>{await api.uploadFace(packId,kind,file);await this.app.loadPacks();this.kind=kind;this.app.toast(kind+' 牌面已更新');});
  }
  async mutate(operation) {
    this.pending++;this.render();
    // Uploads, face resets, and pack deletions commit in the order requested.
    const task=this.uploadQueue.then(operation);
    this.uploadQueue=task.catch(()=>{});
    try {return await task;} finally {this.pending--;this.render();}
  }
  deleteFace(packId,kind) {
    if(this.app.state.packs.find(p=>p.id===packId)?.is_builtin) return;
    return this.mutate(async()=>{await api.deleteFace(packId,kind);await this.app.loadPacks();this.app.toast(kind+' 已恢复基础牌面');});
  }
  render() {
    const pack=this.pack;
    const equipped=this.app.state.packId===pack.id;
    const packBar=el('section',{class:'panel studio-toolbar'},field('当前卡面包',select(this.app.state.packs.map(p=>[p.id,p.name+(p.is_builtin?' · 内置':'')]),pack.id,e=>{this.packId=e.target.value;this.render();})),button('+ 新建卡面包',()=>this.newPack(),'btn'),button(equipped?'✓ 已装备':'装备此套装',e=>this.app.run(()=>this.app.equip(pack.id),e.currentTarget),equipped?'btn':'btn btn-gold',{disabled:equipped}),!pack.is_builtin && button('删除卡面包',e=>{if(confirm('永久删除「'+pack.name+'」及所有自定义图片？使用它的玩家将恢复基础牌面。'))this.app.run(()=>this.mutate(async()=>{await api.deletePack(pack.id);this.packId='base';await this.app.loadPacks();this.app.toast('已删除卡面包');}),e.currentTarget);},'btn btn-danger',{disabled:this.pending>0}),badge(pack.is_builtin?'内置 · 只读':'自定义 · '+Object.keys(pack.faces).length+'/15 已定制'),this.pending>0&&badge('正在处理 '+this.pending+' 项…','gold'));
    const inspected=['SJ','BJ'].includes(this.kind)?['SJ','BJ'].map(k=>previewCard(k)):['spades','hearts','clubs','diamonds'].map(s=>previewCard(this.kind,s));
    const inspector=el('section',{class:'panel inspector'},el('div',{class:'section-heading'},el('div',{},el('div',{class:'eyebrow'},'CORNER CLARITY'),el('h2',{},'牌面预览'),el('p',{class:'muted'},'选择牌种，检查不同花色的角标效果。')),el('div',{class:'inspector-tools'},field('检查牌种',select(KINDS,this.kind,e=>{this.kind=e.target.value;this.render();})),field('显示角标淡化区',el('input',{type:'checkbox',checked:this.guides,onchange:e=>{this.guides=e.target.checked;this.render();}})))),el('div',{class:'inspector-cards felt'},inspected.map(card=>el('div',{class:'inspector-item'},renderCard(card,{size:'xl',facesMap:pack.faces,guides:this.guides}),el('span',{class:'small muted'},card.kind==='BJ'?'大王':card.kind==='SJ'?'小王':{spades:'黑桃 ♠',hearts:'红桃 ♥',clubs:'梅花 ♣',diamonds:'方块 ♦'}[card.suit])))),el('div',{class:'guide-legend'},this.guides ? '蓝色弧线标出左上、右下角标的淡化区。' : '图片铺满卡面，左上和右下角自动淡化。'));
    const kinds=this.app.state.kinds.length?this.app.state.kinds:KINDS.map(kind=>({kind,zh_label:kind}));
    const tiles=kinds.map(meta=>{
      const kind=meta.kind;const custom=!pack.is_builtin&&!!pack.faces[kind];
      const file=!pack.is_builtin && el('input',{type:'file',accept:'image/png,image/jpeg,image/webp',class:'file-input',disabled:this.pending>0,'aria-label':'上传 '+kind+' 牌面',onchange:e=>{const image=e.target.files[0];e.target.value='';this.app.run(()=>this.upload(kind,image,pack.id));}});
      const tile=el('article',{class:'card-tile panel'+(this.kind===kind?' inspecting':''),ondragover:e=>{e.preventDefault();if(!pack.is_builtin) tile.classList.add('dragging');},ondragleave:()=>tile.classList.remove('dragging'),ondrop:e=>{e.preventDefault();tile.classList.remove('dragging');if(!pack.is_builtin) this.app.run(()=>this.upload(kind,e.dataTransfer.files[0],pack.id));}},el('div',{class:'tile-heading'},el('strong',{},kind),badge(pack.is_builtin?'官方立绘':custom?'已定制':'基础')),button('查看 '+kind,()=>{this.kind=kind;this.render();},'tile-preview',{'aria-label':'检查 '+kind+' 四花色'}),!pack.is_builtin && el('p',{class:'small muted'},'拖入图片，换一种表达'),!pack.is_builtin && el('div',{class:'tile-actions'},el('label',{class:'btn btn-small upload-button'},'↑ 上传图片',file),custom&&button('恢复基础',e=>this.app.run(()=>this.deleteFace(pack.id,kind),e.currentTarget),'btn btn-ghost btn-small',{disabled:this.pending>0})));
      tile.querySelector('.tile-preview').replaceChildren(renderCard(previewCard(kind),{size:'lg',facesMap:pack.faces}));return tile;
    });
    this.root.replaceChildren(el('div',{class:'page studio-page'},title('THE CARD ATELIER','卡面工坊','全幅立绘卡面，牌角柔光淡化。'),packBar,pack.is_builtin&&el('div',{class:'notice row wrap'},el('span',{},'官方套装为只读。新建自定义卡面包，即可上传或替换单张牌面。'),button('新建我的自定义卡面包',()=>this.newPack(),'btn btn-gold btn-small')),inspector,el('div',{class:'section-heading'},el('h2',{},'全套牌面 · 15 种'),el('span',{class:'small muted'},pack.is_builtin?'官方套装 · 15/15':'PNG / JPEG / WebP · 每张最多 5 MB · 未定制牌种自动回退基础')),el('div',{class:'card-studio-grid'},tiles)));
  }
}
