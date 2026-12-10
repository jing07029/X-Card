/** Exact backend multiset semantics. Pure ES module, no DOM or dependencies. */
export const PATTERN_LABELS = {single:'单张',pair:'对子',triple:'三张',triple_single:'三带一',triple_pair:'三带二',straight:'顺子',double_straight:'连对',airplane:'飞机',airplane_single:'飞机带单',airplane_pair:'飞机带对',four_two_single:'四带二单',four_two_pair:'四带两对',bomb:'炸弹',rocket:'王炸',any:'自由出牌'};
const consecutive = ranks => ranks.length > 0 && ranks.every((r,i)=>r === ranks[0]+i);
export function evaluatePlay(cards, rule, ranks = new Map(rule.rank_order.map((k,i)=>[k,i]))) {
  if (!cards.length || new Set(cards.map(c=>c.id)).size !== cards.length) return null;
  if (cards.some(c=>!ranks.has(c.kind))) return null;
  const counts = new Map();
  for (const c of cards) { const r=ranks.get(c.kind); counts.set(r,(counts.get(r)||0)+1); }
  const ordered=[...counts.keys()].sort((a,b)=>a-b), values=[...counts.values()], n=cards.length;
  const j=rule.judging, maximum=ranks.get(j.straight_max_kind), matches=[];
  const match=(pattern,rank)=>matches.push([pattern,rank]);
  if(n===2 && new Set(cards.map(c=>c.kind)).size===2 && cards.every(c=>['SJ','BJ'].includes(c.kind))) match('rocket',Math.max(...ordered));
  if(n===4 && counts.size===1) match('bomb',ordered[0]);
  for(const [size,p] of [[1,'single'],[2,'pair'],[3,'triple']]) if(n===size&&counts.size===1) match(p,ordered[0]);
  for(const [size,p,wing] of [[4,'triple_single',1],[5,'triple_pair',2]]) if(n===size&&counts.size===2&&values.includes(3)&&values.includes(wing)) match(p,[...counts].find(([,v])=>v===3)[0]);
  for(const [copies,min,p] of [[1,j.straight_min_length,'straight'],[2,j.double_straight_min_pairs,'double_straight'],[3,2,'airplane']]) if(counts.size>=min&&values.every(v=>v===copies)&&Math.max(...ordered)<=maximum&&consecutive(ordered)) match(p,Math.max(...ordered));
  for(const [unit,p] of [[4,'airplane_single'],[5,'airplane_pair']]) {
    const k=n/unit; if(!Number.isInteger(k)||k<2) continue;
    for(let top=maximum;top>=k-1;top--) {
      const core=Array.from({length:k},(_,i)=>top-k+1+i);
      if(!core.every(r=>counts.get(r)===3)) continue;
      const wings=[...counts].filter(([r])=>!core.includes(r)).map(([,v])=>v);
      if(unit===4 ? wings.reduce((a,b)=>a+b,0)===k : wings.length===k&&wings.every(v=>v===2)) {match(p,top);break;}
    }
  }
  for(const core of [...ordered].reverse()) {
    if(counts.get(core)!==4) continue;
    const wings=[...counts].filter(([r])=>r!==core).map(([,v])=>v);
    if(n===6&&wings.reduce((a,b)=>a+b,0)===2) match('four_two_single',core);
    if(n===8&&wings.length===2&&wings.every(v=>v===2)) match('four_two_pair',core);
  }
  const found=matches.find(([p])=>j.allowed_patterns.includes(p));
  if(found) return {pattern_type:found[0],main_rank:found[1],length:n,card_ids:cards.map(c=>c.id)};
  return j.allowed_patterns.includes('any')||j.mode==='manual_judge' ? {pattern_type:'any',main_rank:Math.max(...ordered),length:n,card_ids:cards.map(c=>c.id)} : null;
}
export function canBeat(candidate, previous, rule) {
  const c=candidate.pattern_type,p=previous.pattern_type,j=rule.judging;
  if(p==='rocket'&&j.rocket_beats_all) return false;
  if(c==='rocket'&&j.rocket_beats_all) return true;
  if(c==='bomb'&&p!=='bomb'&&j.bomb_beats_non_bomb) return true;
  if(p==='bomb'&&c!=='bomb'&&j.bomb_beats_non_bomb) return false;
  return c===p&&candidate.length===previous.length&&candidate.main_rank>previous.main_rank;
}
function* combinations(items,k,start=0,chosen=[]) {
  if(k===0) {yield chosen;return;}
  for(let i=start;i<=items.length-k;i++) yield* combinations(items,k-1,i+1,[...chosen,items[i]]);
}
function* candidates(cards,rule,previous,rankIndex) {
  const groups=new Map();
  for(const card of cards) {const r=rankIndex.get(card.kind);if(r===undefined)continue;if(!groups.has(r))groups.set(r,[]);groups.get(r).push(card);}
  const keys=[...groups.keys()].sort((a,b)=>a-b), allowed=new Set(rule.judging.allowed_patterns);
  const group=r=>groups.get(r)||[];
  if(previous) for(const p of allowed) if(p!==previous.pattern_type&&!(p==='bomb'&&rule.judging.bomb_beats_non_bomb)&&!(p==='rocket'&&rule.judging.rocket_beats_all)) allowed.delete(p);
  function* winged(core,copies,count,paired) {
    const base=core.flatMap(r=>group(r).slice(0,copies)),options=keys.filter(r=>!core.includes(r));
    if(paired ? options.filter(r=>group(r).length>=2).length<count : options.reduce((n,r)=>n+group(r).length,0)<count)return;
    if(paired) {for(const wings of combinations(options.filter(r=>group(r).length>=2),count))yield [...base,...wings.flatMap(r=>group(r).slice(0,2))];}
    else {
      function* select(i,left,chosen) {
        if(!left){yield [...base,...chosen];return;}
        if(i===options.length || options.slice(i).reduce((n,r)=>n+group(r).length,0)<left) return;
        const g=group(options[i]);
        for(let take=Math.min(left,g.length);take>=0;take--) yield* select(i+1,left-take,[...chosen,...g.slice(0,take)]);
      }
      yield* select(0,count,[]);
    }
  }
  for(const r of keys) {
    for(const [n,p] of [[1,'single'],[2,'pair'],[3,'triple'],[4,'bomb']]) if(allowed.has(p)&&group(r).length>=n&&(!previous||p!==previous.pattern_type||r>previous.main_rank)) yield group(r).slice(0,n);
    for(const [copies,wings,paired,p] of [[3,1,false,'triple_single'],[3,1,true,'triple_pair'],[4,2,false,'four_two_single'],[4,2,true,'four_two_pair']]) if(allowed.has(p)&&group(r).length>=copies&&(!previous||p!==previous.pattern_type||r>previous.main_rank)&&(!previous||previous.length===copies+wings*(paired?2:1))) yield* winged([r],copies,wings,paired);
  }
  if(allowed.has('rocket')&&group(rankIndex.get('SJ')).length&&group(rankIndex.get('BJ')).length) yield [group(rankIndex.get('SJ'))[0],group(rankIndex.get('BJ'))[0]];
  const max=rankIndex.get(rule.judging.straight_max_kind);
  for(const [copies,min,p,unit] of [[1,rule.judging.straight_min_length,'straight',1],[2,rule.judging.double_straight_min_pairs,'double_straight',2],[3,2,'airplane',3],[3,2,'airplane_single',4],[3,2,'airplane_pair',5]]) {
    if(!allowed.has(p))continue;
    for(let k=min;k<=max+1;k++) {
      if(previous&&previous.length!==k*unit)continue;
      for(let start=0;start+k-1<=max;start++){
        if(previous&&p===previous.pattern_type&&start+k-1<=previous.main_rank)continue;
        const core=Array.from({length:k},(_,i)=>start+i);
        if(!core.every(r=>group(r).length>=copies))continue;
        if(unit===4||unit===5)yield* winged(core,copies,k,unit===5);
        else yield core.flatMap(r=>group(r).slice(0,copies));
      }
    }
  }
  // Keep free-play alternatives bounded; every yield also shares the caller's time/candidate budget.
  if(previous?.pattern_type==='any'&&allowed.has('any')&&cards.length>=previous.length) {
    const rank=keys.find(r=>r>previous.main_rank);
    if(rank!==undefined) {
      const top=group(rank)[0],chosen=[top];
      for(const r of keys)for(const c of group(r))if(c!==top&&chosen.length<previous.length)chosen.push(c);
      if(chosen.length===previous.length) {
        yield chosen;
        // Spread duplicates across ranks while retaining a card above the previous main rank.
        const balanced=[top],counts=new Map([[rank,1]]);
        while(balanced.length<previous.length) {
          for(const r of keys) {
            const used=counts.get(r)||0;
            if(used<group(r).length) {balanced.push(group(r)[used]);counts.set(r,used+1);}
            if(balanced.length===previous.length)break;
          }
        }
        yield balanced;
        // A balanced subset can itself be a specific pattern. Change one rank count at a time.
        let alternatives=1;
        for(const seed of [chosen,balanced]) {
          const used=new Map();for(const c of seed){const r=rankIndex.get(c.kind);used.set(r,(used.get(r)||0)+1);}
          for(const [r,count] of used) {
            if(count<2)continue;
            for(const other of keys) {
              if(other===r||(used.get(other)||0)>=group(other).length)continue;
              if(alternatives++>=64)return;
              const swapped=[...seed],index=swapped.findIndex(c=>rankIndex.get(c.kind)===r);
              swapped[index]=group(other)[used.get(other)||0];
              yield swapped;
            }
          }
        }
      }
    }
  }
}
export function smartSelectFromSweep(sweptCards, previousPlay, rule) {
  const previous=previousPlay?.evaluated||previousPlay;
  const rankIndex=new Map(rule.rank_order.map((kind,i)=>[kind,i]));
  const evaluated=evaluatePlay(sweptCards,rule,rankIndex);
  const plain={cardIds:sweptCards.map(c=>c.id),evaluated,smartMatched:false,label:evaluated?PATTERN_LABELS[evaluated.pattern_type]:''};
  if(rule.judging.mode==='manual_judge'||sweptCards.length<=1) return plain;
  if(evaluated&&(!previous||canBeat(evaluated,previous,rule)))return plain;
  const held=new Map();for(const c of sweptCards)held.set(c.kind,(held.get(c.kind)||0)+1);
  const breaks=cards=>{
    const used=new Map();for(const c of cards)used.set(c.kind,(used.get(c.kind)||0)+1);
    for(const [k,n] of held)if(Math.floor((n-(used.get(k)||0))/4)+Math.floor((used.get(k)||0)/4)<Math.floor(n/4))return 1;
    const count=(map,k)=>map.get(k)||0;
    return +(Math.min(count(used,'SJ'),count(used,'BJ'))+Math.min(count(held,'SJ')-count(used,'SJ'),count(held,'BJ')-count(used,'BJ'))<Math.min(count(held,'SJ'),count(held,'BJ')));
  };
  const natural=new Set(['straight','double_straight','airplane','airplane_single','airplane_pair']);
  let best=null,bestKey=null;
  const less=(a,b)=>{for(let i=0;i<a.length;i++){if(a[i]!==b[i])return a[i]<b[i];}return false;};
  const now=()=>typeof performance==='undefined'?Date.now():performance.now();
  const deadline=now()+8;let evaluatedCount=0;
  for(const cards of candidates(sweptCards,rule,previous,rankIndex)){
    if(evaluatedCount++>=1500||now()>=deadline)break;
    const result=evaluatePlay(cards,rule,rankIndex);
    if(!result||previous&&!canBeat(result,previous,rule)||!previous&&(cards.length<2||result.pattern_type==='any'))continue;
    const key=previous ? [+(result.pattern_type!==previous.pattern_type),breaks(cards),result.pattern_type==='rocket'?2:result.pattern_type==='bomb'?1:0,result.main_rank,result.length] : [-cards.length,+!natural.has(result.pattern_type),-result.main_rank];
    if(!best||less(key,bestKey)){best={cardIds:cards.map(c=>c.id),evaluated:result,smartMatched:true,label:PATTERN_LABELS[result.pattern_type]};bestKey=key;}
  }
  return best||plain;
}
