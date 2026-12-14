import {el} from './api.js';
export const KINDS = ['A','2','3','4','5','6','7','8','9','10','J','Q','K','SJ','BJ'];
export const SUITS = {spades:'♠',hearts:'♥',clubs:'♣',diamonds:'♦',joker:'★'};
export function resolveFaceURL(card, facesMap = {}) {
  const kind = KINDS.includes(card.kind) ? card.kind : 'A';
  const fallback = '/assets/base_deck/' + kind + '.svg';
  try {
    const source = facesMap[kind] || fallback;
    if (typeof source !== 'string' || /^[\\/]{2}/.test(source.trim())) return fallback;
    const rawPath = source.split(/[?#]/,1)[0];
    if (/[\x00-\x1f\x7f]/.test(rawPath) || /%2f|%5c/i.test(rawPath) || rawPath.includes('\\') ||
        decodeURIComponent(rawPath).split('/').some(part=>part === '.' || part === '..')) return fallback;
    const url = new URL(source,window.location.origin);
    if (url.origin !== window.location.origin || !['http:','https:'].includes(url.protocol) || url.username || url.password) return fallback;
    // Decode before checking so encoded traversal or separators cannot escape the allowlist.
    const path = decodeURIComponent(url.pathname);
    if (path.includes('\\') || path.split('/').some(part=>part === '.' || part === '..') || /%[0-9a-f]{2}/i.test(path)) return fallback;
    url.pathname = path.startsWith('/static/assets/base_deck/') ? path.slice('/static'.length) : path;
    if (!url.pathname.startsWith('/uploads/card_faces/') && !url.pathname.startsWith('/assets/base_deck/') &&
        !url.pathname.startsWith('/assets/gemini_starry_catgirl/')) return fallback;
    return url.pathname + url.search;
  } catch { return fallback; }
}
export function renderCard(card, options = {}) {
  const {size = 'md', facesMap = {}, interactive = false, selected = false, onSelect, guides = false} = options;
  const joker = ['SJ','BJ'].includes(card.kind);
  const color = card.kind === 'BJ' || ['hearts','diamonds'].includes(card.suit) ? 'red' : card.kind === 'SJ' ? 'indigo' : 'ink';
  const name = joker ? (card.kind === 'BJ' ? '大王' : '小王') : (SUITS[card.suit] || '♠') + card.kind;
  const node = el(interactive ? 'button' : 'div',{class:'xcard xcard-' + size + ' ' + color + (joker ? ' joker' : '') + (selected ? ' selected' : '') + (guides ? ' show-guides' : ''),'aria-label':name,draggable:false,dataset:{cardId:card.id || '',kind:card.kind}});
  if (interactive) { node.type = 'button'; node.dataset.focus='card-'+card.id; node.setAttribute('aria-pressed',String(selected)); node.addEventListener('click',event=>onSelect?.(card,node,event)); }
  else node.setAttribute('role','img');
  const corner = position => el('div',{class:'xcard-corner xcard-corner-' + position,'aria-hidden':'true'},joker ? [...(card.kind === 'BJ' ? '大王' : '小王')].map(c=>el('span',{class:'joker-letter'},c)).concat(el('span',{class:'suit joker-star'},'★')) : [el('span',{class:'rank' + (card.kind === '10' ? ' rank-ten' : '')},card.kind),el('span',{class:'suit'},SUITS[card.suit] || '♠')]);
  const image = el('img',{class:'xcard-art-img',src:resolveFaceURL(card,facesMap),alt:'',draggable:false,decoding:'async'});
  image.addEventListener('error',()=>{ if (!image.dataset.fallback) { image.dataset.fallback = '1'; image.src = '/assets/base_deck/' + (KINDS.includes(card.kind) ? card.kind : 'A') + '.svg'; } else { image.hidden = true; } });
  node.append(el('div',{class:'xcard-art-window','aria-hidden':'true'},image),corner('tl'),corner('br'));
  return node;
}
export function renderCardBack({size = 'sm'} = {}) { return el('div',{class:'xcard xcard-' + size + ' xcard-back',role:'img','aria-label':'未公开的牌'},el('img',{src:'/assets/base_deck/back.svg',alt:'',draggable:false})); }
export const previewCard = (kind = 'A', suit = 'spades') => ({id:'preview-' + suit + '-' + kind,kind,suit:['SJ','BJ'].includes(kind) ? 'joker' : suit});
