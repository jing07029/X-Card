import {renderCardBack} from './card-renderer.js';

/** Animate only changes between two consecutive snapshots. Never delay input. */
const rect = node => node?.getBoundingClientRect();
const center = r => [r.left+r.width/2,r.top+r.height/2];
const offset = (from,to) => {
  const [x,y]=center(from), [u,v]=center(to);
  return 'translate('+(x-u)+'px,'+(y-v)+'px)';
};
function travel(node,origin) {
  const target=rect(node);
  if(!target?.width||!origin?.width)return;
  node.animate([
    {transform:offset(origin,target)+' scale(.68) rotate(-9deg)',opacity:0},
    {transform:'translateY(-4px) scale(1.04)',opacity:1,offset:.78},
    {transform:'none',opacity:1}
  ],{duration:260,easing:'ease-out'});
}
// Body-level flights survive replacement of the table subtree.
const flights=new Map();
export function cancel() {
  for(const [animation,node] of flights) {
    animation.cancel();
    node.remove();
  }
  flights.clear();
}
function flyOut(node,from,keyframes,duration,delay=0) {
  node.setAttribute('aria-hidden','true');
  Object.assign(node.style,{position:'fixed',left:from.left+'px',top:from.top+'px',width:from.width+'px',pointerEvents:'none',zIndex:9});
  document.body.append(node);
  const animation=node.animate(keyframes,{duration,delay,fill:'backwards',easing:'ease-in'});
  flights.set(animation,node);
  animation.onfinish=animation.oncancel=()=>{
    if(flights.delete(animation)) node.remove();
  };
}
function deal(node,target,source,delay) {
  // A temporary back travels outside the scroll clip. The real card flips in place.
  flyOut(renderCardBack(),target,[
    {transform:offset(source,target)+' scale(.58) rotate(-14deg)',opacity:0},
    {transform:offset(source,target)+' scale(.64)',opacity:1,offset:.18},
    {transform:'perspective(480px) rotateY(-90deg)',opacity:1}
  ],150,delay);
  node.animate([{transform:'perspective(480px) rotateY(90deg)'},{transform:'none'}],
    {duration:115,delay:delay+145,fill:'backwards',easing:'ease-out'});
}

export function captureTable(root,previous,state,redeal) {
  if(!previous || !state || state.phase==='lobby' || previous.room_code!==state.room_code ||
     document.hidden || !root.offsetWidth || !root.animate || window.matchMedia('(prefers-reduced-motion: reduce)').matches)return;
  const changed=previous!==state;
  const oldHand=new Map([...root.querySelectorAll('.hand-cards .xcard')].map(n=>[n.dataset.cardId,rect(n)]));
  const collected=changed && !redeal && previous.table_plays.length && !state.table_plays.length;
  const zones=collected ? [...root.querySelectorAll('.play-zone')].map(n=>[n,rect(n)]) : [];
  const events=changed ? state.action_log.slice(previous.action_log.length) : [];
  return ()=>{
    const table=rect(root.querySelector('.game-table'));
    if(!table?.width)return;
    const source=rect(root.querySelector('.stock, .bottom-cards'))||table;
    const hand=[...root.querySelectorAll('.hand-cards .xcard')];
    const moved=hand.map(node=>[node,rect(node),oldHand.get(node.dataset.cardId)]);
    for(const [i,[node,target,old]] of moved.entries()){
      if(target.right<0||target.left>window.innerWidth)continue;
      if(redeal||!old)deal(node,target,source,redeal?Math.min(84,i*5):0);
      else if(Math.abs(target.left-old.left)>3)node.animate([{translate:(old.left-target.left)+'px'},{translate:'0px'}],{duration:200,easing:'ease-out'});
    }
    if(!changed)return;
    const seats=new Map([...root.querySelectorAll('.opponent')].map(n=>[n.dataset.player,n]));
    for(const [id,seat] of seats){
      const before=previous.players.find(p=>p.player_id===id);
      const after=state.players.find(p=>p.player_id===id);
      const fan=seat.querySelector('.opponent-fan');
      if(redeal||after.hand_count>before?.hand_count)travel(fan,source);
      else if(after.hand && !before?.hand)fan.animate([{transform:'perspective(500px) rotateY(-90deg)'},{transform:'none'}],{duration:270});
    }
    if(!previous.bottom_cards.length && state.bottom_cards.length){
      root.querySelectorAll('.bottom-cards .xcard').forEach((card,i)=>{
        if(i<12)card.animate([{transform:'perspective(320px) rotateY(90deg)'},{transform:'none'}],{duration:260,delay:i*7,fill:'backwards'});
      });
    }
    if(events.some(e=>e.action==='play')){
      const zone=root.querySelector('.current-play');
      const origin=rect(seats.get(zone?.dataset.player))||rect(root.querySelector('.hand-scroll'));
      travel(zone?.querySelector('.played-cards'),origin);
    }
    const dest=rect(root.querySelector('.history-button'));
    for(const [node,from] of zones){
      // The old DOM has already been detached. Retain its public plays only for the exit tween.
      node.style.setProperty('--play-width',getComputedStyle(root.querySelector('.game-table')).getPropertyValue('--play-width'));
      flyOut(node,from,[{transform:'none',opacity:.68},{transform:offset(dest,from)+' scale(.2)',opacity:0}],240);
    }
  };
}
