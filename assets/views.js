/* =========================================================================
   RENDERING
   ========================================================================= */
const COLDEF = {
  id:   {t:'',               w:40,  fixed:true},
  ind:  {t:'',               w:30,  label:'Indicators'},
  name: {t:'Task Name',      w:250, edit:'text', must:true},
  dur:  {t:'Duration',       w:80,  edit:'text'},
  start:{t:'Start',          w:104, edit:'date'},
  finish:{t:'Finish',        w:104, edit:'date'},
  preds:{t:'Predecessors',   w:100, edit:'text'},
  succs:{t:'Successors',     w:100, edit:'text'},
  slack:{t:'Total Slack',    w:90},
  tcal: {t:'Task Calendar',  w:130},
  pct:  {t:'% Complete',     w:80,  edit:'text'},
  res:  {t:'Resource Names', w:160, edit:'text'},
  wbs:  {t:'WBS',            w:64},
  mode: {t:'Task Mode',      w:110},
  ctype:{t:'Constraint Type',w:160},
  cdate:{t:'Constraint Date',w:104},
  notes:{t:'Notes',          w:220, edit:'text'},
  exp:  {t:'Expected %',     w:86},
  pstat:{t:'Progress status',w:126},
};
const DEFAULT_COLS = ['id','ind','pct','name','dur','start','finish','preds','succs','res'].map(k=>({k, w:COLDEF[k].w}))
  .concat(['exp','pstat','slack','tcal','wbs','mode','ctype','cdate','notes'].map(k=>({k, w:COLDEF[k].w, hidden:true})));
const COLS_LAYOUT_VERSION = 2;
let COLS = [];
function loadCols(){
  let c=null; try{ c=JSON.parse(localStorage.getItem('mppweb-cols')||'null'); }catch(e){}
  if(Array.isArray(c)){
    c=c.filter(x=>x && COLDEF[x.k]);
    for(const d of DEFAULT_COLS) if(!c.some(x=>x.k===d.k)) c.push({...d});
    c=[...c.filter(x=>x.k==='id'), ...c.filter(x=>x.k!=='id')];
    let v=0; try{ v=+localStorage.getItem('mppweb-cols-v')||0; }catch(e){}
    if(v<2){   // layout v2: % Complete before Task Name, Successors after Predecessors
      const take=k=>{ const i=c.findIndex(x=>x.k===k); return i<0?null:c.splice(i,1)[0]; };
      const pct=take('pct'); if(pct){ pct.hidden=false; c.splice(c.findIndex(x=>x.k==='name'),0,pct); }
      const su=take('succs'); if(su){ su.hidden=false; c.splice(c.findIndex(x=>x.k==='preds')+1,0,su); }
    }
    S.cols=c;
  } else S.cols=structuredClone(DEFAULT_COLS);
  try{ localStorage.setItem('mppweb-cols-v', String(COLS_LAYOUT_VERSION)); }catch(e){}
  applyCols(!!c);
}
/** Columns shown when an .mpp is opened, kept in the file's order and widths; the rest stay available but hidden. */
const IMPORT_COLS = ['id','ind','pct','name','dur','start','finish','preds','succs','res','notes'];
/** Show the columns a file asks for, in its order and widths; every other column stays available but hidden.
 *  imported: the list came from an .mpp, so only IMPORT_COLS are shown (missing ones are added in that order). */
function useFileCols(list, imported){
  const cols=[], seen=new Set();
  for(const c of list){
    if(!c || !COLDEF[c.k] || seen.has(c.k)) continue; seen.add(c.k);
    let w=+c.w>0?+c.w:COLDEF[c.k].w; if(imported) w=Math.max(w, Math.round(COLDEF[c.k].w*0.75));   // Project's narrow widths would squash headers
    cols.push({k:c.k, w, hidden: imported ? !IMPORT_COLS.includes(c.k) : !!c.hidden});
  }
  if(imported) IMPORT_COLS.forEach((k,i)=>{ if(seen.has(k)) return; seen.add(k);
    const after=IMPORT_COLS.slice(0,i).reverse().find(x=>cols.some(c=>c.k===x));                    // keep the wanted order
    cols.splice(after ? cols.findIndex(c=>c.k===after)+1 : 0, 0, {k, w:COLDEF[k].w}); });
  if(!cols.length) return;
  for(const d of DEFAULT_COLS) if(!seen.has(d.k)) cols.push({k:d.k, w:d.w, hidden:true});
  S.cols=[...cols.filter(x=>x.k==='id'), ...cols.filter(x=>x.k!=='id')];
  applyCols();
}
function applyCols(save=true){
  for(const c of S.cols) if(COLDEF[c.k].must||COLDEF[c.k].fixed) c.hidden=false;
  COLS = S.cols.filter(c=>!c.hidden).map(c=>({...COLDEF[c.k], k:c.k, w:Math.max(28,Math.round(c.w))}));
  document.documentElement.style.setProperty('--cols', COLS.map(c=>c.w+'px').join(' '));
  if(save) try{ localStorage.setItem('mppweb-cols', JSON.stringify(S.cols)); }catch(e){}
}
const RH = 28;
let visible = [];   // tasks currently shown (respecting collapsed summaries)

function computeVisible(){
  visible=[]; let hideBelow=Infinity;
  for(const t of S.tasks){
    if(t.level>hideBelow) continue;
    hideBelow=Infinity;
    visible.push(t);
    if(t.collapsed && isSum(t)) hideBelow=t.level;
  }
}
function fmtDur(t){
  const v=Math.round(t.dur*100)/100;
  return `${v} ${t.elapsed && !isSum(t) ? 'eday' : 'day'}${v===1?'':'s'}`;
}
function predText(t){
  return t.preds.map(p=>{
    const P=IX.byUid.get(p.uid); if(!P) return null;
    const id=IX.idx.get(p.uid)+1; const lt=lagText(p);
    return `${id}${(p.type!==1||lt)?LINK[p.type]:''}${lt}`;
  }).filter(Boolean).join(',');
}
const resName = uid => (S.resources.find(r=>r.uid===uid)||{}).name || '';
const ICONS = {
  note:'<svg viewBox="0 0 24 24"><path d="M5 4h14v12l-4 4H5z"/><path d="M15 20v-4h4M8 9h8M8 13h5"/></svg>',
  cons:'<svg viewBox="0 0 24 24"><rect x="4" y="5" width="16" height="15" rx="2"/><path d="M4 10h16M9 3v4M15 3v4"/></svg>',
  ext:'<svg viewBox="0 0 24 24"><path d="M14 4h6v6M20 4l-9 9M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5"/></svg>',
  pin:'<svg viewBox="0 0 24 24"><path d="M9 4h6l-1 6 3 3H7l3-3zM12 13v8"/></svg>',
  done:'<svg viewBox="0 0 24 24"><path d="m5 12 4 4 10-10"/></svg>',
};
function fmtStyle(t,k){
  if(!t.fmt) return '';
  const m={...(t.fmt.row||{}), ...((t.fmt.cells||{})[k]||{})};
  // a light fill keeps black text in dark mode too (the theme's light text is unreadable on pastel fills);
  // a text colour set on the cell/row, or a dark fill, is left alone
  const lum=h=>{ const x=/^#?([0-9a-f]{6})$/i.exec(h||''); if(!x) return 0; const n=parseInt(x[1],16); return (0.299*(n>>16)+0.587*((n>>8)&255)+0.114*(n&255))/255; };
  const auto = !m.c && m.bg && lum(m.bg)>0.55 ? 'color:#1f2933;' : '';
  return auto + (m.c?`color:${m.c};`:'') + (m.bg?`background:${m.bg};`:'') + (m.b?'font-weight:700;':'') + (m.i?'font-style:italic;':'');
}
function cellHTML(t,c,i){
  const k=c.k; let cls='c', inner='';
  switch(k){
    case 'id': return `<div class="c id">${i+1}</div>`;
    case 'ind': {
      const xl=t.preds.filter(p=>p.ext || !IX.byUid.has(p.uid));
      if(t.external) inner+=`<span class="ico" title="External task (from another project) — read-only" style="color:#7d5cc4">${ICONS.ext}</span>`;
      else if(xl.length) inner+=`<span class="ico" title="Linked to another project: ${esc(xl.map(p=>p.extName||'external task').join('; '))}" style="color:#7d5cc4">${ICONS.ext}</span>`;
      if(t.pct>=100) inner+=`<span class="ico" title="Complete" style="color:#3aa66a">${ICONS.done}</span>`;
      if(t.notes) inner+=`<span class="ico" title="${esc(t.notes)}">${ICONS.note}</span>`;
      else if(t.ctype>1) inner+=`<span class="ico" title="${esc(CTYPE[t.ctype])} ${t.cdate!=null?fmtD(t.cdate):''}">${ICONS.cons}</span>`;
      else if(t.manual) inner+=`<span class="ico" title="Manually scheduled">${ICONS.pin}</span>`;
      cls='c ind'; break;
    }
    case 'name': { const sum=isSum(t); cls='c name';
      inner=`<span class="tog ${sum?'':'blank'}" data-tog="${t.uid}">${sum?(t.collapsed?'▶':'▼'):''}</span><span class="t">${esc(t.name)}</span>`; break; }
    case 'dur': cls='c num'; inner=fmtDur(t); break;
    case 'start': inner=fmtD(t.s); break;
    case 'finish': inner=fmtD(t.f); break;
    case 'preds': inner=`<span class="t">${esc(predText(t))}</span>`; break;
    case 'succs': inner=`<span class="t">${esc(succText(t))}</span>`; break;
    case 'tcal': inner = hasCal(t.cal) ? esc(calName(t.cal)) : ''; break;
    case 'slack': { const sl=IX.slack&&IX.slack.get(t.uid); cls='c num'; inner = sl==null ? '' : `${sl} day${sl===1?'':'s'}`; break; }
    case 'pct': cls='c num'; inner=Math.round(t.pct)+'%'; break;
    case 'res': inner=`<span class="t">${esc(t.res.map(resName).filter(Boolean).join(', '))}</span>`; break;
    case 'wbs': inner=esc(IX.wbs.get(t.uid)||''); break;
    case 'mode': inner=t.manual?'Manually Scheduled':'Auto Scheduled'; break;
    case 'ctype': inner=esc(CTYPE[t.ctype]||''); break;
    case 'cdate': inner=t.cdate!=null && t.ctype>1 ? fmtD(t.cdate) : ''; break;
    case 'exp': { const e=expectedPct(t); cls='c num'; inner = e==null ? '' : e+'%'; break; }
    case 'pstat': { const st=progStatus(t); inner = st ? `<span class="pst" title="${esc(st[2]||'')}"><i style="background:${st[1]}"></i>${st[0]}</span>` : ''; break; }
    case 'notes': inner=`<span class="t" title="${esc(t.notes||'')}">${esc((t.notes||'').split('\n')[0])}</span>`; break;
  }
  const pad = k==='name' ? `padding-left:${7+(t.level-1)*16}px;` : '';
  return `<div class="${cls}" data-k="${k}" style="${pad}${fmtStyle(t,k)}">${inner}</div>`;
}
function renderGrid(){
  $('#gridHead').innerHTML = `<div class="rowg">${COLS.map(c=>`<div class="hc" data-k="${c.k}" ${c.fixed?'':'draggable="true"'} title="${c.fixed?'':'Drag to move · drag the edge to resize · right-click to show or hide columns'}"><span class="hl">${c.t}</span><span class="resz" data-resz="${c.k}"></span></div>`).join('')}</div>`;
  const rows = visible.map(t=>{
    const i=IX.idx.get(t.uid);
    const cls=['rowg']; if(S.sel.has(t.uid)) cls.push('sel'); if(isSum(t)) cls.push('sum'); if(t.manual) cls.push('manual'); if(t.external) cls.push('ext'); if(t.pct>=100) cls.push('done');
    return `<div class="${cls.join(' ')}" data-uid="${t.uid}">${COLS.map(c=>cellHTML(t,c,i)).join('')}</div>`;
  });
  rows.push(`<div class="rowg addrow" data-add="1">${COLS.map(c=>`<div class="c ${c.k==='name'?'name':''}">${c.k==='name'?'+ Add a task':''}</div>`).join('')}</div>`);
  rows.push(`<div style="height:40px"></div>`);
  $('#gridBody').innerHTML = rows.join('');
}

/* ---------- Gantt ---------- */
const ZLEVELS=[
  {t:'Days (wide)',px:48},{t:'Days',px:30},{t:'Days (compact)',px:20},
  {t:'Weeks (wide)',px:16},{t:'Weeks',px:11},{t:'Weeks (compact)',px:7},
  {t:'Months',px:4.2},{t:'Months (compact)',px:2.6},
  {t:'Quarters',px:1.5},{t:'Half years',px:0.85},{t:'Years',px:0.45},{t:'Years (compact)',px:0.22}];
S.px = 11;
let G = { start:0, end:0, px:11 };
function ganttRange(){
  let lo=Infinity, hi=-Infinity;
  for(const t of S.tasks){ lo=Math.min(lo,t.s); hi=Math.max(hi,t.f); }
  if(!isFinite(lo)){ lo=S.projStart; hi=lo+30; }
  const px=S.px;
  let start = lo - Math.ceil(90/px) - 2;
  if(px>=9){ start -= (dowOf(start)+6)%7; }
  else { const d=toDate(start); start = px>=1.2 ? dn(d.getUTCFullYear(), d.getUTCMonth(), 1) : dn(d.getUTCFullYear(), 0, 1); }
  const pdfGantt = document.body.classList.contains('pdf-gantt');
  const end = hi + Math.ceil((pdfGantt ? 180 : Math.max(900, ($('#ganttBody').clientWidth||900)*1.2))/px);
  G={start, end, px};
}
function updateZoomUI(){
  const z=$('#zoom'); const i=ZLEVELS.findIndex(l=>Math.abs(l.px-S.px)<0.001);
  z.innerHTML = ZLEVELS.map((l,k)=>`<option value="${k}">${l.t}</option>`).join('') + (i<0?`<option value="c" selected>Custom zoom</option>`:'');
  if(i>=0) z.value=String(i);
}
function setZoom(px, anchorClientX){
  px=Math.max(0.15, Math.min(80, px));
  const b=$('#ganttBody'), rect=b.getBoundingClientRect();
  const ax = anchorClientX!=null ? anchorClientX-rect.left : b.clientWidth/2;
  const day = (b.scrollLeft + ax)/G.px + G.start;
  S.px=px; renderGantt(); paintSel(); updateZoomUI();
  b.scrollLeft = Math.max(0, (day-G.start)*G.px - ax);
  $('#ganttHead').scrollLeft=b.scrollLeft;
}
function zoomStep(dir){
  const i=ZLEVELS.findIndex(l=>l.px<=S.px+0.001);   // nearest level at or below current
  let k = dir>0 ? (i<0?ZLEVELS.length-1:i)-1 : (i<0?ZLEVELS.length-1:(Math.abs(ZLEVELS[i].px-S.px)<0.001? i+1 : i));
  k=Math.max(0, Math.min(ZLEVELS.length-1, k)); setZoom(ZLEVELS[k].px);
}
function zoomFit(){
  let lo=Infinity, hi=-Infinity; for(const t of S.tasks){ lo=Math.min(lo,t.s); hi=Math.max(hi,t.f); }
  if(!isFinite(lo)) return;
  const w=$('#ganttBody').clientWidth-140;
  S.px=Math.max(0.15, Math.min(80, w/(hi-lo+1))); renderGantt(); paintSel(); updateZoomUI();
  $('#ganttBody').scrollLeft=Math.max(0,gx(lo)-20);
}
const gx = n => (n - G.start) * G.px;
/** Calendar day coordinate where a task's progress fill ends inside [a, b], accounting for working days & holidays. */
function progressDay(t, a, b, frac){
  if(frac<=0) return a;
  if(frac>=1) return b+1;
  if(t.elapsed || isSum(t)) return a + (b+1-a)*frac;
  const C=calOf(t), total=Math.max(1, C.between(a, b)), done=total*frac;
  const whole=Math.floor(done), rem=done-whole, w0=C.wCeil(a), pctInt=Math.round(frac*100);
  // Integer % rounding (e.g. 10/15 -> 67% -> 10.05d) shouldn't jump across a weekend/holiday into Monday
  if(rem<=1e-6 || (whole>0 && Math.round(whole/total*100)===pctInt)) return whole>0 ? C.wDate(w0+whole-1)+1 : a;
  if(whole+1<=total && Math.round((whole+1)/total*100)===pctInt && (1-rem)<=0.005*total+1e-6) return C.wDate(w0+whole)+1;
  return C.wDate(w0+whole) + rem;
}
/** Exact calendar day coordinate where a task's progress ends, respecting split-task pause gaps. */
function taskProgressDay(t, pct){
  const p=Math.max(0, Math.min(100, pct||0));
  if(p<=0) return t.s;
  if(p>=100) return t.f+1;
  if(!t.splits || !t.splits.length) return progressDay(t, t.s, t.f, p/100);
  const C=calOf(t), segs=splitSegments(t);
  const lens=segs.map(([a,b])=>Math.max(1, C.between(a, b)));
  const total=lens.reduce((s,v)=>s+v, 0);
  let left=total*p/100;
  for(let k=0;k<segs.length;k++){
    const [a,b]=segs[k];
    if(left<=lens[k]+1e-6) return progressDay(t, a, b, Math.min(1, left/lens[k]));
    left -= lens[k];
  }
  return t.f+1;
}
function renderGantt(){
  const P=pal(false);
  ganttRange();
  const W = Math.ceil((G.end-G.start)*G.px), H = Math.max(visible.length+2, 1)*RH + 40;
  // ---- header (two tiers, chosen from the zoom level) ----
  let top='', bot='', major=[];
  const px=G.px;
  const line = (x,y1,y2,c=P.line) => `<line x1="${x}" y1="${y1}" x2="${x}" y2="${y2}" stroke="${c}"/>`;
  const label = (x,y,t,w) => w>Math.min(60, t.length*6.5+6) ? `<text x="${x+4}" y="${y}" font-size="11" fill="${P.text2}">${esc(t)}</text>` : '';
  const months = []; { const d=toDate(G.start); let m=dn(d.getUTCFullYear(), d.getUTCMonth(), 1); while(m<G.end){ const x=toDate(m); const nx=dn(x.getUTCFullYear(), x.getUTCMonth()+1, 1); months.push([m,nx]); m=nx; } }
  const years = []; { let y=toDate(G.start).getUTCFullYear(); while(dn(y,0,1)<G.end){ years.push([dn(y,0,1),dn(y+1,0,1),y]); y++; } }
  const topSpans = (spans, fmt) => { for(const [a,b,...r] of spans){ const x=gx(Math.max(a,G.start)); top+=line(gx(a),0,23)+label(x,16,fmt(a,...r),(b-Math.max(a,G.start))*px); major.push(a); } };
  if(px>=20){
    for(let d=G.start; d<G.end; d+=7){ const x=gx(d); top+=line(x,0,23)+label(x,16, px>=30?`w/c ${fmtD(d)}`:fmtShort(d)+' '+toDate(d).getUTCFullYear(),7*px); major.push(d); }
    for(let d=G.start; d<G.end; d++){ const x=gx(d); const dt=toDate(d); bot+=line(x,23,46)+`<text x="${x+px/2}" y="39" font-size="10.5" text-anchor="middle" fill="${isWork(d)?P.text2:P.muted}">${px>=40?DOW[dt.getUTCDay()]+' ':px>=26?DOW[dt.getUTCDay()][0]+' ':''}${dt.getUTCDate()}</text>`; }
  } else if(px>=6.5){
    topSpans(months, a=>{ const d=toDate(a); return px>=9?`${['January','February','March','April','May','June','July','August','September','October','November','December'][d.getUTCMonth()]} ${d.getUTCFullYear()}`:`${MON[d.getUTCMonth()]} ${d.getUTCFullYear()}`; });
    for(let d=G.start; d<G.end; d+=7){ const x=gx(d); bot+=line(x,23,46)+label(x,39, px>=13?fmtShort(d):String(toDate(d).getUTCDate()).padStart(2,'0'), 7*px); }
  } else if(px>=2){
    topSpans(years, (a,y)=>String(y));
    for(const [a,b] of months){ const m=toDate(a).getUTCMonth(); bot+=line(gx(a),23,46)+label(gx(a),39,(b-a)*px>=26?MON[m]:MON[m][0],(b-a)*px); }
  } else if(px>=0.7){
    topSpans(years, (a,y)=>String(y));
    for(const [a,,y] of years) for(let q=0;q<4;q++){ const qa=dn(y,q*3,1); if(qa>=G.start && qa<G.end) bot+=line(gx(qa),23,46)+label(gx(qa),39,'Q'+(q+1),90*px); }
  } else {
    const dec=[]; for(const [a,b,y] of years) if(y%5===0 || a===years[0][0]) dec.push([a,y]);
    for(let i=0;i<dec.length;i++){ const a=dec[i][0], b=dec[i+1]?dec[i+1][0]:G.end; top+=line(gx(a),0,23)+label(gx(Math.max(a,G.start)),16,`${dec[i][1]}${b-a>400?'–'+(toDate(b-1).getUTCFullYear()):''}`,(b-Math.max(a,G.start))*px); }
    for(const [a,b,y] of years){ bot+=line(gx(a),23,46)+label(gx(a),39,(b-a)*px>=30?String(y):"'"+String(y).slice(2),(b-a)*px); major.push(a); }
  }
  let stag=''; if(S.statusDate!=null && S.statusDate>=G.start && S.statusDate<G.end){ const sx=gx(S.statusDate+1); stag=`<rect x="${sx-24}" y="${30}" width="48" height="14" rx="3" fill="#2563eb"/><text x="${sx}" y="${40.5}" text-anchor="middle" font-size="9" font-weight="700" fill="#fff">STATUS</text>`; }
  $('#ganttHead').innerHTML = `<svg width="${W}" height="46">${line(0,23,23).replace('x1="0" y1="23" x2="0" y2="23"',`x1="0" y1="23" x2="${W}" y2="23"`)}${top}${bot}${stag}</svg>`;

  // ---- body ----
  let bg='', grid='', bars='', links='', labels='';
  // non-working shading
  if(px>=5){
    let d=G.start; while(d<G.end){ if(!isWork(d)){ let e=d; while(e<G.end && !isWork(e)) e++; bg+=`<rect x="${gx(d)}" y="0" width="${(e-d)*G.px}" height="${H}" fill="${P.nonwork}"/>`; d=e; } else d++; }
  }
  // vertical gridlines on major ticks
  for(const a of major) grid+=line(gx(a),0,H,P.grid);
  // selected rows
  // today
  const td=todayDn(); if(td>=G.start && td<G.end){ grid+=`<line x1="${gx(td)+G.px/2}" y1="0" x2="${gx(td)+G.px/2}" y2="${H}" stroke="#e8833a" stroke-width="1.5" stroke-dasharray="4 3"/>`; }

  const rowOf = new Map(visible.map((t,r)=>[t.uid,r]));
  const geo = new Map();
  visible.forEach((t,r)=>{
    const y=r*RH, cy=y+RH/2;
    if(isSum(t)){
      const x1=gx(t.s), x2=gx(t.f+1);
      const sc=(t.fmt&&t.fmt.bar)||P.sum;
      bars+=`<g data-uid="${t.uid}" class="gsum"><rect x="${x1}" y="${cy-5}" width="${Math.max(2,x2-x1)}" height="6" fill="${sc}"/>
        <path d="M${x1} ${cy-5}h7v6l-3.5 5-3.5-5z M${x2} ${cy-5}h-7v6l3.5 5 3.5-5z" fill="${sc}"/>
        ${t.pct>0?`<rect x="${x1}" y="${cy-3}" width="${(x2-x1)*t.pct/100}" height="2" fill="${P.sumProg}"/>`:''}</g>`;
      geo.set(t.uid,{x1,x2,cy});
      labels+=`<text x="${x2+8}" y="${cy+4}" font-size="11" fill="${P.text}" font-weight="600">${esc(t.name)}</text>`;
    } else if(isMs(t) || (t.milestone && t.dur>0)){
      const x = isMs(t) ? (t.atEnd ? gx(t.s+1) : gx(t.s)) : gx(t.s);
      bars+=`<g data-uid="${t.uid}" class="gbar" data-part="bar"><path d="M${x} ${cy-7}l7 7-7 7-7-7z" fill="${(S.showCrit&&IX.crit&&IX.crit.has(t.uid))?'#d64545':(t.fmt&&t.fmt.bar)||P.ms}"/></g>`;
      bars+=`<circle class="glink" data-uid="${t.uid}" data-part="link" cx="${x+13}" cy="${cy}" r="3.5" fill="${P.paper}" stroke="#3f7fbf" opacity="0"/>`;
      geo.set(t.uid,{x1:x,x2:x,cy,ms:true});
      labels+=`<text x="${x+12}" y="${cy+4}" font-size="11" fill="${P.text}">${fmtShort(isMs(t)?t.s:t.s)}</text>`;
    } else {
      const segs=splitSegments(t);                                   // one part normally; several for a split task
      const x1=gx(segs[0][0]), x2=gx(segs[segs.length-1][1]+1), w=Math.max(3,x2-x1);
      const isCrit=S.showCrit && IX.crit && IX.crit.has(t.uid);
      const bc=isCrit ? '#e05a5a' : (t.fmt&&t.fmt.bar);
      const fill=bc?bc:t.external?'#dfe3e8':t.manual?'#a7dccf':'#8bb8e6', stroke=bc?shade(bc,-0.3):t.external?'#9aa5b1':t.manual?'#3a9c86':'#4a86c5';
      const progCol=bc?shade(bc,-0.5):'#1e4f86';
      // work days in each part, to share the % complete across the parts in order
      const lens=segs.map((_,k)=>{ const at0=k?t.splits[k-1].at:0, at1=k<segs.length-1?t.splits[k].at:Math.ceil(t.dur-1e-9); return Math.max(1,at1-at0); });
      let doneLeft=Math.ceil(t.dur-1e-9)*Math.min(100,t.pct)/100, partsSvg='', dotted='';
      segs.forEach(([a,b],k)=>{
        const sx=gx(a), sw=Math.max(3,gx(b+1)-sx), frac=t.pct>0?Math.max(0,Math.min(1,doneLeft/lens[k])):0; doneLeft-=lens[k];
        const pw=frac>0?Math.max(0,Math.min(sw, gx(progressDay(t,a,b,frac))-sx)):0;
        const body=`<rect x="${sx}" y="${cy-7}" width="${sw}" height="14" rx="2.5" fill="${fill}" stroke="${stroke}"/>${pw>0?`<rect x="${sx}" y="${cy-2}" width="${pw}" height="4" fill="${progCol}" pointer-events="none"/>`:''}`;
        partsSvg += k===0 ? body : `<g data-uid="${t.uid}" data-part="seg" data-seg="${k}" style="cursor:ew-resize"><title>Drag to change when work resumes</title>${body}</g>`;
        if(k) dotted+=`<line x1="${gx(segs[k-1][1]+1)}" y1="${cy}" x2="${sx}" y2="${cy}" stroke="${stroke}" stroke-width="1.6" stroke-dasharray="2 3" pointer-events="none"/>`;
      });
      bars+=`<g data-uid="${t.uid}" class="gbar" data-part="bar">${dotted}${partsSvg}
        <rect class="ghandle" data-uid="${t.uid}" data-part="resize" x="${x1+w-5}" y="${cy-7}" width="7" height="14" fill="transparent"/></g>`;
      bars+=`<circle class="glink" data-uid="${t.uid}" data-part="link" cx="${x1+w+9}" cy="${cy}" r="3.5" fill="${P.paper}" stroke="#3f7fbf" opacity="0"/>`;
      geo.set(t.uid,{x1,x2:x1+w,cy});
      const rn=t.res.map(resName).filter(Boolean).join(', ');
      if(rn) labels+=`<text x="${x1+w+16}" y="${cy+4}" font-size="11" fill="${P.text2}">${esc(rn)}</text>`;
    }
  });
  // dependency arrows
  for(const t of visible){
    const b=geo.get(t.uid); if(!b) continue;
    for(const p of t.preds){
      const a=geo.get(p.uid); if(!a) continue;
      const fromEnd = p.type===1 || p.type===0, toEnd = p.type===0 || p.type===2;
      const lc = (S.showCrit && IX.crit && IX.crit.has(t.uid) && IX.crit.has(p.uid)) ? '#d64545' : P.link;
      const x1 = fromEnd ? a.x2 : a.x1, y1=a.cy, x2 = toEnd ? b.x2 : b.x1, y2=b.cy;
      const dir = y2>y1 ? 1 : -1;
      let d;
      if(!toEnd && x2 >= x1+8 && fromEnd){
        d=`M${x1} ${y1}H${x2+4}V${y2-dir*8}`;
        links+=`<path d="${d}" fill="none" stroke="${lc}" stroke-width="1"/><path d="M${x2+4} ${y2-dir*7}l-3.5 ${-dir*5}h7z" fill="${lc}"/>`;
        continue;
      }
      const ox = fromEnd ? x1+8 : x1-8, ix = toEnd ? x2+8 : x2-8, my = y1 + dir*RH/2;
      d=`M${x1} ${y1}H${ox}V${my}H${ix}V${y2}H${toEnd?x2+4:x2-4}`;
      const ah = toEnd ? `M${x2} ${y2}l6 -4v8z` : `M${x2} ${y2}l-6 -4v8z`;
      links+=`<path d="${d}" fill="none" stroke="${lc}" stroke-width="1"/><path d="${ah}" fill="${lc}"/>`;
    }
  }
  let pl='';
  if(S.statusDate!=null && S.statusDate>=G.start && S.statusDate<G.end){
    const sx=gx(S.statusDate+1);
    grid+=`<line x1="${sx}" y1="0" x2="${sx}" y2="${H}" stroke="#2563eb" stroke-width="1.5"/>`;
    if(S.showPLine){
      // Project-style progress line: bends to each in-progress task's actual progress point
      let d=`M${sx} 0`, dots='';
      visible.forEach((t,r)=>{
        const top=r*RH, cy=top+RH/2, g=geo.get(t.uid); let px=sx;
        if(g && !isSum(t) && !isMs(t) && !t.external){
          const started=t.s<=S.statusDate;
          if((started && t.pct<100) || (!started && t.pct>0)) px = gx(taskProgressDay(t, t.pct));
        }
        d+=`L${sx} ${top+3}L${px} ${cy}L${sx} ${top+RH-3}`;
        if(px!==sx) dots+=`<circle cx="${px}" cy="${cy}" r="3" fill="#d32f2f"/>`;
      });
      pl=`<g pointer-events="none"><path d="${d}L${sx} ${H}" fill="none" stroke="#d32f2f" stroke-width="1.5" stroke-linejoin="round"/>${dots}</g>`;
    }
  }
  $('#ganttBody').innerHTML = `<svg id="gsvg" width="${W}" height="${H}">${bg}<g id="gSel"></g>${grid}${links}${bars}${labels}${pl}<g id="gOverlay"></g></svg>`;
}

/* ---------- appearance: light / dark / system ---------- */
const PAL_LIGHT={paper:'#ffffff', text:'#1f2933', text2:'#52606d', text3:'#6b7785', muted:'#aab4bf', line:'#dde3ea', grid:'#e9edf2', nonwork:'#f3f5f8',
  selRow:'#eef4fd', sum:'#3d4852', ms:'#2b3640', link:'#5b6b7b', sumProg:'#9fb3c8', band:'#f2f5f9', bandLine:'#d5dde6', tick:'#dfe5ec',
  activeBg:'#f7fbf8', activeLine:'#7fb898', activeTitle:'#21613b'};
const PAL_DARK={paper:'#1a1f25', text:'#e4e9ee', text2:'#a7b2be', text3:'#8d99a5', muted:'#58626d', line:'#323b45', grid:'#29313a', nonwork:'#1f252c',
  selRow:'#1d2f45', sum:'#c9d2dc', ms:'#e4e9ee', link:'#8593a1', sumProg:'#6b7d90', band:'#222930', bandLine:'#3a444f', tick:'#2f3740',
  activeBg:'#18261e', activeLine:'#3f9a65', activeTitle:'#7fd1a0'};
const isDark = () => document.documentElement.dataset.theme==='dark';
const pal = forExport => (!forExport && isDark()) ? PAL_DARK : PAL_LIGHT;   // exported images always use the light look
let themePref='system';
try{ themePref=localStorage.getItem('mppweb-theme')||'system'; }catch(e){}
const darkMQ=window.matchMedia('(prefers-color-scheme: dark)');
function applyTheme(){
  const dark = themePref==='dark' || (themePref==='system' && darkMQ.matches);
  document.documentElement.dataset.theme = dark ? 'dark' : 'light';
}
function setTheme(t){ themePref=t; try{ localStorage.setItem('mppweb-theme',t); }catch(e){} applyTheme(); if(S.loaded) render(); }
darkMQ.addEventListener('change',()=>{ if(themePref==='system'){ applyTheme(); if(S.loaded) render(); } });
applyTheme();

/* ---------- Timeline (Microsoft Project style) — one or more named bars ---------- */
const TL_PAL = ['#cfe1f7','#cdebd9','#f8e0bd','#e2d8f5','#f6d0d0','#c8eaef','#efe5bf','#e3e7ec','#fff1a8','#ffd6e7',
                '#8bb8e6','#7ccaa0','#f0b866','#b9a3e6','#e89a9a','#7fd0dc','#d9c46e','#aab4bf','#f4d35e','#f29cc2'];
const TL_COLORS = [['#cfe1f7','#4a86c5'],['#cdebd9','#3a9b64'],['#f8e0bd','#d38a24'],['#e2d8f5','#7d5cc4'],['#f6d0d0','#c55252'],['#c8eaef','#2e9aab'],['#efe5bf','#a88a1f']];
function phaseIndex(t){ const anc=ancestors(t); const top = anc.length ? anc[anc.length-1] : t; let k=0; for(const x of S.tasks){ if(x===top) break; if(x.level===1) k++; } return k % TL_COLORS.length; }
const activeBox = () => S.tl.boxes.find(b=>b.id===S.tl.active) || S.tl.boxes[0];
const onBox = (box,uid) => box && box.items.find(i=>i.uid===uid);
const onAnyBox = uid => S.tl.boxes.some(b=>onBox(b,uid));
function ensureBox(){ if(!S.tl.boxes.length){ const b={id:newBoxId(), name:'Timeline', from:null, to:null, items:[]}; S.tl.boxes.push(b); S.tl.active=b.id; } if(!activeBox()) S.tl.active=S.tl.boxes[0].id; }
function projectSpan(){ let lo=Infinity, hi=-Infinity; for(const t of S.tasks){ lo=Math.min(lo,t.s); hi=Math.max(hi,t.f); } if(!isFinite(lo)){ lo=S.projStart; hi=lo+30; } return [Math.min(lo,S.projStart), hi]; }
function boxRange(box){ const [lo,hi]=projectSpan(); let a=box.from??lo, b=box.to??hi; if(b<a) b=a; return [a,b]; }
let TLW = 900;
const TLVIEW = new Map();   // temporary pinch-zoom ranges per timeline bar (not saved in the file; the exported image does use it)
const viewRange = box => TLVIEW.get(box.id) || boxRange(box);
const TLGEO = new Map();   // per timeline bar: row geometry, used when dragging items up/down
function renderTimeline(){
  S.showTL = S.view!=='gantt';
  const app=$('#app'); app.classList.toggle('v-gantt', S.view==='gantt'); app.classList.toggle('v-timeline', S.view==='timeline');
  $('#viewLbl').textContent = {split:'Split view', timeline:'Timeline only', gantt:'Gantt only'}[S.view];
  updateTlTarget();
  if(!S.showTL) return;
  TLW = Math.max(500, $('#tlSvgWrap').clientWidth || 900);
  $('#tlSvgWrap').innerHTML = timelineSVG(TLW, false);
  paintTlSel();
  $('#bTlReset').style.display = TLVIEW.size ? '' : 'none';
}
function timelineSVG(W, forExport){
  const FONT = '-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif';
  if(!S.tasks.length || !S.tl.boxes.length) return `<svg width="${W}" height="60" viewBox="0 0 ${W} 60"><text x="${W/2}" y="34" text-anchor="middle" font-size="12" fill="#8a96a3" font-family="${FONT}">Add tasks to see the timeline</text></svg>`;
  let y=2, body='';
  for(const box of S.tl.boxes){ const r=boxSVG(box, W, y, forExport); body+=r.svg; y+=r.h+8; }
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${y}" viewBox="0 0 ${W} ${y}" font-family="${FONT}"><rect x="0" y="0" width="${W}" height="${y}" fill="${pal(forExport).paper}"/>${body}</svg>`;
}
function boxSVG(box, W, y0, forExport){
  const P=pal(forExport);
  const [lo,hi]=viewRange(box);   // the exported image shows the current (zoomed) range
  const GUT=92, L=GUT, R=W-GUT;
  const span=Math.max(1, hi+1-lo);
  const X = n => L + (Math.max(lo, Math.min(hi+1, n))-lo)/span*(R-L);
  const isActive = !forExport && S.tl.boxes.length>1 && box.id===S.tl.active;
  const items = box.items.map(i=>({t:IX.byUid.get(i.uid), callout:i.callout})).filter(i=>i.t);
  const isMsT = t => isMs(t)||(t.milestone&&!isSum(t));
  const msItems = items.filter(i=>isMsT(i.t) && i.t.s>=lo && i.t.s<=hi).map(i=>i.t);
  const inRange = t => t.f>=lo && t.s<=hi;
  const bars  = items.filter(i=>!isMsT(i.t) && !i.callout && inRange(i.t)).map(i=>i.t).sort((a,b)=>a.s-b.s || b.f-a.f);
  const calls = items.filter(i=>!isMsT(i.t) &&  i.callout && inRange(i.t)).map(i=>i.t).sort((a,b)=>a.s-b.s);
  const hidden = items.length - msItems.length - bars.length - calls.length;
  const tw = s => s.length*6.3 + 10;
  const itemOf = new Map(box.items.map(i=>[i.uid,i]));
  const laneOf = t => { const it=itemOf.get(t.uid); return it && it.lane!=null ? Math.max(0,Math.min(30,it.lane)) : null; };
  // rows: items the user has moved keep their row; the rest fill the first row where they fit
  const pack = (arr, x1f, x2f) => {
    const lanes=[], out=[];
    const fits=(li,a,b)=>!(lanes[li]||[]).some(([c,d])=>a<d+4 && c<b+4);
    for(const t of arr){ const li=laneOf(t); if(li==null) continue; while(lanes.length<=li) lanes.push([]); lanes[li].push([x1f(t),x2f(t)]); out.push([t,li]); }
    for(const t of arr){ if(laneOf(t)!=null) continue; const a=x1f(t), b=x2f(t); let li=0; while(li<lanes.length && !fits(li,a,b)) li++; if(li===lanes.length) lanes.push([]); lanes[li].push([a,b]); out.push([t,li]); }
    // close up rows left empty (e.g. items moved down leave a gap at the top); moved items keep the new row number
    const map=[]; let n=0; lanes.forEach((l,i)=>{ if(l.length) map[i]=n++; });
    for(const p of out){ p[1]=map[p[1]]; const it=itemOf.get(p[0].uid); if(it && it.lane!=null) it.lane=p[1]; }
    return [out, n];
  };
  const msX = t => isMs(t) ? (t.atEnd ? X(t.s+1) : X(t.s)) : X(t.s);
  const flip = t => msX(t)+12+tw(t.name) > W-4;
  const [msP, msL] = pack(msItems.sort((a,b)=>msX(a)-msX(b)), t=>flip(t)? msX(t)-12-tw(t.name) : msX(t)-6, t=>flip(t)? msX(t)+6 : msX(t)+12+tw(t.name));
  const [cP, cL] = pack(calls, t=>Math.min(X(t.s), (X(t.s)+X(t.f+1))/2 - tw(t.name)/2), t=>Math.max(X(t.f+1), (X(t.s)+X(t.f+1))/2 + tw(t.name)/2));
  const [bP, bL] = pack(bars, t=>X(t.s), t=>X(t.f+1));
  const TITLE = S.tl.boxes.length>1 || box.name!=='Timeline' || box.from!=null || box.to!=null ? 20 : 0;
  const CALL_H=36, MS_H=30, SCALE=22, LANE=34;
  const yTitle=y0, yCall=y0+TITLE+4, yMs=yCall+cL*CALL_H, yBand=yMs+msL*MS_H+(msL?6:0);
  const bandH = SCALE + Math.max(1,bL)*LANE + 6;
  const H = yBand + bandH + 14 - y0;
  const colorsFor = t => { const ic=(itemOf.get(t.uid)||{}).color; if(ic) return [ic, shade(ic,-0.45)]; const bc=t.fmt&&t.fmt.bar; return bc ? [shade(bc,0.72), bc] : TL_COLORS[phaseIndex(t)]; };
  if(!forExport) TLGEO.set(box.id, { bar:{top:yBand+SCALE, h:LANE, n:bL}, ms:{top:yMs, h:MS_H, n:msL}, call:{top:yCall, h:CALL_H, n:cL} });
  let o = `<g data-box="${box.id}"><rect data-box="${box.id}" x="0" y="${y0}" width="${W}" height="${H}" fill="${isActive?P.activeBg:'transparent'}" rx="8"/>`;
  if(TITLE){
    const fixed = box.from!=null || box.to!=null;
    o += `<text data-box="${box.id}" data-boxname="1" x="${L}" y="${yTitle+14}" font-size="12.5" font-weight="700" fill="${isActive?P.activeTitle:P.text}">${esc(box.name)}</text>`;
    o += `<text x="${L + tw(box.name)*1.05 + 8}" y="${yTitle+14}" font-size="10.5" fill="#8a96a3">${fixed?`${esc(fmtD(lo))} – ${esc(fmtD(hi))}`:''}${hidden>0?`${fixed?' · ':''}${hidden} item${hidden>1?'s':''} outside these dates`:''}</text>`;
  }
  o += `<rect data-box="${box.id}" x="${L}" y="${yBand}" width="${R-L}" height="${bandH}" rx="6" fill="${P.band}" stroke="${isActive?P.activeLine:P.bandLine}" stroke-width="${isActive?1.5:1}"/>`;
  // scale ticks
  let ticks=[];
  if(span>540){ for(let y=toDate(lo).getUTCFullYear(); dn(y,0,1)<=hi+1; y++) for(let q=0;q<4;q++){ const d=dn(y,q*3,1); if(d>lo&&d<=hi) ticks.push([d,`Q${q+1} ${y}`]); } }
  else if(span>75){ const d0=toDate(lo); let y=d0.getUTCFullYear(), m=d0.getUTCMonth()+1; for(;;){ const d=dn(y,m,1); if(d>hi) break; const dd=toDate(d); ticks.push([d, dd.getUTCMonth()===0 ? `${MON[0]} ${dd.getUTCFullYear()}` : MON[dd.getUTCMonth()]]); m++; } }
  else if(span>18){ let d=lo+((8-dowOf(lo))%7||7); for(;d<=hi;d+=7) ticks.push([d, fmtShort(d)]); }
  else { for(let d=lo+1; d<=hi; d++) ticks.push([d, String(toDate(d).getUTCDate())]); }
  let lastX=-1e9;
  for(const [d,lab] of ticks){ const x=X(d); o+=`<line x1="${x}" y1="${yBand+4}" x2="${x}" y2="${yBand+bandH-4}" stroke="${P.tick}"/>`; if(x-lastX>46 && x<R-30){ o+=`<text x="${x+4}" y="${yBand+15}" font-size="10.5" fill="${P.text3}">${esc(lab)}</text>`; lastX=x; } }
  o += `<text x="${L-10}" y="${yBand+bandH/2-3}" text-anchor="end" font-size="11" font-weight="600" fill="${P.text}">Start</text><text x="${L-10}" y="${yBand+bandH/2+12}" text-anchor="end" font-size="10.5" fill="${P.text3}">${esc(fmtD(lo))}</text>`;
  o += `<text x="${R+10}" y="${yBand+bandH/2-3}" font-size="11" font-weight="600" fill="${P.text}">Finish</text><text x="${R+10}" y="${yBand+bandH/2+12}" font-size="10.5" fill="${P.text3}">${esc(fmtD(hi))}</text>`;
  for(const [t,li] of bP){
    const x1=X(t.s), x2=X(t.f+1), w=Math.max(4,x2-x1), y=yBand+SCALE+li*LANE+2, h=LANE-6;
    const [fill,str]=colorsFor(t);
    const cutL=t.s<lo, cutR=t.f>hi;
    const pc=Math.max(0,Math.min(100,t.pct||0)), cid=`tlc_${box.id}_${t.uid}`;
    // progress: completed share of the task's worked segments (skipping split pause gaps)
    let progSvg='', gapSvg='';
    if(t.splits && t.splits.length){
      const C=calOf(t), segs=splitSegments(t);
      const lens=segs.map(([a,b])=>Math.max(1, C.between(a,b)));
      const total=lens.reduce((s,v)=>s+v, 0);
      let left=total*pc/100;
      segs.forEach(([a,b],k)=>{
        const sa=Math.max(x1, X(a)), sb=Math.min(x1+w, X(b+1));
        if(left>0 && sb>sa){
          const frac=Math.min(1, left/lens[k]);
          const pe=Math.min(sb, X(progressDay(t, a, b, frac)));
          if(pe>sa) progSvg+=`<rect x="${sa}" y="${y}" width="${pe-sa}" height="${h}" fill="${shade(fill,-0.24)}" clip-path="url(#${cid})"/>`;
        }
        left-=lens[k];
        if(k>0){
          const g1=Math.max(x1, X(segs[k-1][1]+1)), g2=Math.min(x1+w, X(a));
          if(g2>g1+1) gapSvg+=`<rect x="${g1}" y="${y}" width="${g2-g1}" height="${h}" fill="${P.band}" opacity="0.72" clip-path="url(#${cid})"/><line x1="${g1}" y1="${y+h/2}" x2="${g2}" y2="${y+h/2}" stroke="${str}" stroke-width="1.2" stroke-dasharray="3 2" clip-path="url(#${cid})"/>`;
        }
      });
    } else if(pc>0){
      const pdone = Math.max(0, Math.min(x1+w, X(progressDay(t, t.s, t.f, pc/100))) - x1);
      if(pdone>0) progSvg=`<rect x="${x1}" y="${y}" width="${pdone}" height="${h}" fill="${shade(fill,-0.24)}" clip-path="url(#${cid})"/>`;
    }
    o+=`<g data-uid="${t.uid}" data-box="${box.id}" data-kind="bar" data-lane="${li}"><clipPath id="${cid}"><rect x="${x1}" y="${y}" width="${w}" height="${h}" rx="4"/></clipPath>
      <rect x="${x1}" y="${y}" width="${w}" height="${h}" rx="4" fill="${fill}"/>${progSvg}${gapSvg}
      <rect x="${x1}" y="${y}" width="${w}" height="${h}" rx="4" fill="none" stroke="${str}"/>${cutL?'':`<rect x="${x1}" y="${y}" width="3.5" height="${h}" rx="1.5" fill="${str}"/>`}`;
    if(cutL) o+=`<path d="M${x1+7} ${y+h/2-4}l-4 4 4 4" fill="none" stroke="${str}" stroke-width="1.5"/>`;
    if(cutR) o+=`<path d="M${x1+w-7} ${y+h/2-4}l4 4-4 4" fill="none" stroke="${str}" stroke-width="1.5"/>`;
    const tx=x1+(cutL?12:8), maxc=Math.floor((w-(cutL?16:12)-(cutR?10:0))/6.2);
    if(maxc>=3){
      const nm = t.name.length>maxc ? t.name.slice(0,maxc-1)+'…' : t.name;
      const dt = `${fmtShort(t.s)} – ${fmtShort(t.f)}`;
      o+=`<text x="${tx}" y="${y+12.5}" font-size="11" font-weight="600" fill="#1f2933">${esc(nm)}</text>`;
      if(maxc>=dt.length*0.95) o+=`<text x="${tx}" y="${y+24.5}" font-size="10" fill="#3d4852">${esc(dt)}${pc>0&&maxc>=dt.length+6?` · ${Math.round(pc)}%`:''}</text>`;
    }
    o+=`</g>`;
  }
  if(!bP.length && !msP.length && !cP.length) o+=`<text data-box="${box.id}" x="${(L+R)/2}" y="${yBand+SCALE+LANE/2+3}" text-anchor="middle" font-size="11.5" fill="#8a96a3">${forExport?'':(items.length?'No items fall within these dates':'Select tasks and choose “Add to Timeline”')}</text>`;
  if(S.statusDate!=null && S.statusDate>=lo && S.statusDate<=hi){ const x=X(S.statusDate+1); o+=`<g pointer-events="none"><line x1="${x}" y1="${yBand}" x2="${x}" y2="${yBand+bandH}" stroke="#2563eb" stroke-width="1.6"/><rect x="${x-21}" y="${yBand-12}" width="42" height="12" rx="3" fill="#2563eb"/><text x="${x}" y="${yBand-3}" text-anchor="middle" font-size="8.5" font-weight="700" fill="#fff">STATUS</text></g>`; }
  const td=todayDn(); if(td>=lo && td<=hi){ const x=X(td)+(X(td+1)-X(td))/2; o+=`<g pointer-events="none"><line x1="${x}" y1="${yBand}" x2="${x}" y2="${yBand+bandH}" stroke="#e8833a" stroke-width="1.6" stroke-dasharray="3 2"/><rect x="${x-17}" y="${yBand+bandH-1}" width="34" height="13" rx="3" fill="#e8833a"/><text x="${x}" y="${yBand+bandH+9}" text-anchor="middle" font-size="9" font-weight="700" fill="#fff">TODAY</text></g>`; }
  for(const [t,li] of msP){
    const x=msX(t), ly=yMs+li*MS_H+12, dy=yBand+SCALE/2+2;
    const ic=(itemOf.get(t.uid)||{}).color;
    const mc=ic?shade(ic,-0.45):(t.fmt&&t.fmt.bar)||P.ms;
    o+=`<g data-uid="${t.uid}" data-box="${box.id}" data-kind="ms" data-lane="${li}"><line x1="${x}" y1="${ly+4}" x2="${x}" y2="${dy}" stroke="#8a96a3"/><path d="M${x} ${dy-7}l7 7-7 7-7-7z" fill="${mc}" stroke="${P.paper}"/>`;
    const fl=flip(t), tx=fl? x-8 : x+8, an=fl?'end':'start';
    o+=`<text x="${tx}" y="${ly}" text-anchor="${an}" font-size="11" font-weight="600" fill="${P.text}">${esc(t.name)}</text><text x="${tx}" y="${ly+12}" text-anchor="${an}" font-size="10" fill="${P.text3}">${esc(fmtShort(t.s))}</text>`;
    o+=`<path d="M${x} ${ly-4}l4 4-4 4-4-4z" fill="${mc}"/></g>`;
  }
  for(const [t,li] of cP){
    const x1=X(t.s), x2=X(t.f+1), y=yCall+li*CALL_H, by=y+24, mid=(x1+x2)/2;
    const [,str]=colorsFor(t);
    o+=`<g data-uid="${t.uid}" data-box="${box.id}" data-kind="call" data-lane="${li}"><path d="M${x1} ${by+6}V${by}H${x2}V${by+6}" fill="none" stroke="${str}" stroke-width="1.6"/><line x1="${mid}" y1="${by+6}" x2="${mid}" y2="${yBand}" stroke="${str}" stroke-dasharray="2 2" opacity=".55"/>`;
    o+=`<text x="${mid}" y="${y+9}" text-anchor="middle" font-size="11" font-weight="600" fill="${P.text}">${esc(t.name)}</text><text x="${mid}" y="${y+20}" text-anchor="middle" font-size="10" fill="${P.text3}">${esc(fmtShort(t.s))} – ${esc(fmtShort(t.f))}</text></g>`;
  }
  return { svg:o+'</g>', h:H };
}
function updateTlTarget(){
  const sel=$('#tlTarget'); if(!sel) return;
  sel.style.display = S.tl.boxes.length>1 ? '' : 'none';
  sel.innerHTML = S.tl.boxes.map(b=>`<option value="${b.id}" ${b.id===S.tl.active?'selected':''}>${esc(b.name)}</option>`).join('');
}
function render(){
  if(!IX) rebuildIndex();
  if(S.showCrit || COLS.some(c=>c.k==='slack')) computeCritical(); else { IX.slack=null; IX.crit=null; }
  computeVisible();
  renderGrid(); renderGantt(); renderTimeline(); paintSel(); updateStatus(); updateButtons();
  syncScroll();
}
function updateButtons(){
  const has=S.sel.size>0;
  ['#bDel','#bIn','#bOut','#bInfo','#bFmt','#bFill','#bFillMenu','#bTlAdd','#bUnlink','#bScrollTask'].forEach(s=>$(s).disabled=!has);
  $('#bLink').disabled = S.sel.size<2;
  $('#bUndo').disabled=!undoStack.length; $('#bRedo').disabled=!redoStack.length;
  $('#bSave').disabled=!S.loaded;
  const sdi=$('#statusDate'); const sv=S.statusDate!=null?isoDate(S.statusDate):''; if(sdi.value!==sv && document.activeElement!==sdi) sdi.value=sv; sdi.classList.toggle('set', S.statusDate!=null); sdi.disabled=!S.loaded;
  $('#bCrit').classList.toggle('on', !!S.showCrit); $('#themeLbl').textContent={system:'System',light:'Light',dark:'Dark'}[themePref];
  $('#bProg').disabled=!S.loaded || !S.sel.size; $('#bProgMenu').disabled=!S.loaded; $('#bPLine').classList.toggle('on', S.showPLine && S.statusDate!=null);
  const sel=[...S.sel].map(u=>IX.byUid.get(u)).filter(Boolean);
  $('#bTlAdd').querySelector('.lbl').textContent = sel.length && activeBox() && sel.every(t=>onBox(activeBox(),t.uid)) ? 'Remove from Timeline' : 'Add to Timeline';
}
/** Edit the project's stored Title property (the header shows the file name; double-click it, or File > Project Title…). */
function openTitleDlg(){
  if(!S.loaded){ toast('Open a project first.'); return; }
  $('#ptTitle').value=S.title||''; $('#titleDlg').showModal(); $('#ptTitle').select();
}
$('#titleDlg').addEventListener('close',()=>{
  if($('#titleDlg').returnValue!=='ok') return;
  const v=$('#ptTitle').value.trim(); if(v===S.title) return;
  pushUndo(); S.title=v; markDirty(); render(); toast('Project title updated');
});
$('#projTitle').addEventListener('dblclick',openTitleDlg);
function updateStatus(){
  // the header, window title and status bar show the actual file name; the project's internal Title property
  // (which can be out of date after Save As) is kept in the file but only shown as a tooltip
  const shown = S.fileName || S.title || 'Untitled project';
  document.title = S.loaded ? `${shown}${S.dirty?' — Edited':''} · WebMPP` : 'WebMPP';
  const pt=$('#projTitle'); pt.value = S.loaded ? shown : ''; pt.readOnly=true;
  pt.title = S.loaded ? `File: ${shown}\nProject title stored in the file: ${S.title||'(none)'}\nDouble-click to edit the title` : '';
  $('#stFile').textContent = S.loaded ? (S.fileName || 'Untitled project') : 'No project';
  $('#dirtyFlag').textContent = S.dirty ? '● Unsaved changes' : '';
  if(S.loaded && S.tasks.length){
    let lo=Infinity,hi=-Infinity; for(const t of S.tasks){lo=Math.min(lo,t.s);hi=Math.max(hi,t.f);}
    $('#stInfo').textContent = `${S.tasks.length} tasks · ${fmtD(lo)} → ${fmtD(hi)} · ${workDaysBetween(lo,hi)} working days`;
  } else $('#stInfo').textContent='';
}

/* =========================================================================
   SCROLL SYNC + SPLITTER
   ========================================================================= */
let syncing=false;
function syncScroll(){ $('#gridHead').scrollLeft=$('#gridBody').scrollLeft; $('#ganttHead').scrollLeft=$('#ganttBody').scrollLeft; }
$('#gridBody').addEventListener('scroll',()=>{ if(syncing) return; syncing=true; $('#ganttBody').scrollTop=$('#gridBody').scrollTop; $('#gridHead').scrollLeft=$('#gridBody').scrollLeft; syncing=false; });
$('#ganttBody').addEventListener('scroll',()=>{ if(syncing) return; syncing=true; $('#gridBody').scrollTop=$('#ganttBody').scrollTop; $('#ganttHead').scrollLeft=$('#ganttBody').scrollLeft; syncing=false; });
$('#gridBody').addEventListener('wheel',e=>{ if(Math.abs(e.deltaY)>Math.abs(e.deltaX)){ $('#ganttBody').scrollTop+=e.deltaY; e.preventDefault(); } },{passive:false});
(function(){
  const sp=$('#splitter'); let sx=0, sw=0;
  sp.addEventListener('pointerdown',e=>{ sx=e.clientX; sw=$('#gridPane').getBoundingClientRect().width; sp.setPointerCapture(e.pointerId); });
  sp.addEventListener('pointermove',e=>{ if(!sp.hasPointerCapture(e.pointerId)) return; const w=Math.max(160, Math.min(window.innerWidth-200, sw+e.clientX-sx)); document.documentElement.style.setProperty('--gridw', w+'px'); });
  sp.addEventListener('pointerup',()=>{ renderTimeline(); });
})();
/** Open with the task list showing the columns up to Finish, and the Gantt chart in the rest of the window. */
function fitGridToFinish(){
  const i=COLS.findIndex(c=>c.k==='finish'); if(i<0) return;
  const w=COLS.slice(0,i+1).reduce((a,c)=>a+c.w,0) + 2;
  const max=Math.max(320, window.innerWidth-280);           // always leave room for the Gantt chart
  document.documentElement.style.setProperty('--gridw', Math.min(w,max)+'px');
  const gb=$('#gridBody'); if(gb){ gb.scrollLeft=0; $('#gridHead').scrollLeft=0; }
}
function scrollToDay(n){ const b=$('#ganttBody'); b.scrollLeft = Math.max(0, gx(n) - 60); }
function scrollToTask(t){
  if(!t) return; const r=visible.indexOf(t);
  if(r>=0){ const b=$('#ganttBody'); if(r*RH < b.scrollTop || r*RH > b.scrollTop+b.clientHeight-RH*2) b.scrollTop = Math.max(0, r*RH - b.clientHeight/3); }
  scrollToDay(t.s);
}

