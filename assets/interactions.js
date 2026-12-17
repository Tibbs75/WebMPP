/* =========================================================================
   SELECTION + GRID INTERACTION
   ========================================================================= */
/* Cell selection (like a spreadsheet): S.cells holds "uid|column" keys. Clicking a data cell selects cells
   (Shift = rectangle, ⌘ = add/remove one cell, drag = rectangle); clicking the ID number selects whole rows.
   S.sel always holds the rows involved, so task commands (indent, delete…) still act on those tasks. */
const DATA_COLS = () => COLS.map(c=>c.k).filter(k=>!['id','ind'].includes(k));
function colsBetween(a,b){ const ks=DATA_COLS(), i=ks.indexOf(a), j=ks.indexOf(b); if(i<0||j<0) return b?[b]:[]; return ks.slice(Math.min(i,j), Math.max(i,j)+1); }
const cellMode = () => !!(S.cells && S.cells.size);
function rectCells(a, b){
  const T=visible.map(t=>t.uid), i=T.indexOf(a.uid), j=T.indexOf(b.uid), out=new Set();
  if(i<0||j<0) return out;
  for(const u of T.slice(Math.min(i,j), Math.max(i,j)+1)) for(const k of colsBetween(a.k,b.k)) out.add(u+'|'+k);
  return out;
}
function rowsOfCells(){ return new Set([...S.cells].map(x=>+x.split('|')[0])); }
/** the cells formatting acts on: the selected cells, or (row selection) the current column of each selected row */
function selCells(){
  const ks=DATA_COLS();
  if(cellMode()) return [...S.cells].map(x=>{ const [u,k]=x.split('|'); return {t:IX.byUid.get(+u), k}; }).filter(c=>c.t && ks.includes(c.k));
  return S.curCol && ks.includes(S.curCol) ? selectedTasks().map(t=>({t, k:S.curCol})) : [];
}
function select(uid, e){
  S.cells=new Set();   // keyboard and row clicks select whole rows
  const T=visible.map(t=>t.uid);
  if(e && e.shiftKey && S.anchor!=null && T.includes(S.anchor)){
    const a=T.indexOf(S.anchor), b=T.indexOf(uid); S.sel=new Set(T.slice(Math.min(a,b), Math.max(a,b)+1));
  } else if(e && (e.metaKey||e.ctrlKey)){
    S.sel.has(uid) ? S.sel.delete(uid) : S.sel.add(uid); S.anchor=uid;
  } else { S.sel=new Set([uid]); S.anchor=uid; }
  paintSel();
}
function paintSel(){
  for(const row of document.querySelectorAll('#gridBody .rowg[data-uid]')) row.classList.toggle('sel', S.sel.has(+row.dataset.uid));
  document.querySelectorAll('#gridBody .c.cur').forEach(c=>c.classList.remove('cur'));
  document.querySelectorAll('#gridBody .c.cellsel').forEach(c=>c.classList.remove('cellsel'));
  if(S.cells && S.cells.size) for(const x of [...S.cells]) if(!S.sel.has(+x.split('|')[0])) S.cells.delete(x);   // selection changed elsewhere
  $('#gridBody').classList.toggle('cellmode', cellMode());
  if(cellMode()) for(const x of S.cells){ const [u,k]=x.split('|'); const c=document.querySelector(`#gridBody .rowg[data-uid="${u}"] [data-k="${k}"]`); if(c) c.classList.add('cellsel'); }
  if(S.sel.size===1 && S.curCol){ const c=document.querySelector(`#gridBody .rowg[data-uid="${[...S.sel][0]}"] [data-k="${S.curCol}"]`); if(c) c.classList.add('cur'); }
  const g=$('#gSel'); if(g){ const W=$('#gsvg').getAttribute('width'); g.innerHTML=visible.map((t,r)=>S.sel.has(t.uid)?`<rect x="0" y="${r*RH}" width="${W}" height="${RH}" fill="${pal(false).selRow}"/>`:'').join(''); }
  updateButtons();  if($('#fmtPop').style.display==='block'){ if(S.sel.size) openFmt(true); else $('#fmtPop').style.display='none'; }
}
let rowDrag=null;
$('#gridBody').addEventListener('mousedown',e=>{
  if(e.button!==0 || !e.target.closest('.c.id')) return;
  const row=e.target.closest('.rowg[data-uid]'); if(row) rowDrag={y0:e.clientY, moved:false, target:undefined};
});
document.addEventListener('mousemove',e=>{
  const d=rowDrag; if(!d) return;
  if(!d.moved && Math.abs(e.clientY-d.y0)<5) return;
  d.moved=true; document.body.style.cursor='grabbing';
  document.querySelectorAll('#gridBody .dropabove,#gridBody .dropbelow').forEach(r=>r.classList.remove('dropabove','dropbelow'));
  const rows=[...document.querySelectorAll('#gridBody .rowg[data-uid]')];
  const over=rows.find(r=>{ const b=r.getBoundingClientRect(); return e.clientY < b.top+b.height/2; });
  if(over){ over.classList.add('dropabove'); d.target=IX.byUid.get(+over.dataset.uid); }
  else if(rows.length){ rows[rows.length-1].classList.add('dropbelow'); d.target=null; }
  const gb=$('#gridBody'), r=gb.getBoundingClientRect();   // scroll when dragging near the top or bottom edge
  if(e.clientY<r.top+20) $('#ganttBody').scrollTop-=RH; else if(e.clientY>r.bottom-20) $('#ganttBody').scrollTop+=RH;
});
document.addEventListener('mouseup',()=>{
  const d=rowDrag; if(!d) return; rowDrag=null; document.body.style.cursor='';
  document.querySelectorAll('#gridBody .dropabove,#gridBody .dropbelow').forEach(r=>r.classList.remove('dropabove','dropbelow'));
  if(d.moved && d.target!==undefined) moveRowsTo(d.target);
});
$('#gridBody').addEventListener('mousedown',e=>{
  if(e.target.closest('input')) return;
  const tog=e.target.closest('[data-tog]');
  if(tog && !tog.classList.contains('blank')){ const t=IX.byUid.get(+tog.dataset.tog); t.collapsed=!t.collapsed; render(); return; }
  if(e.target.closest('[data-add]')){ addTask({atEnd:true, edit:true}); return; }
  const row=e.target.closest('.rowg[data-uid]'); if(!row) return;
  const uid=+row.dataset.uid;
  const cellK=e.target.closest('[data-k]'), k=cellK && cellK.dataset.k;
  if(e.button===2 && S.sel.has(uid)) { paintSel(); return; }
  if(!k || ['id','ind'].includes(k)){ fmtScope='row'; select(uid,e); if(paintMode && e.button===0) paintPending=true; return; }   // ID number: whole rows
  const key=uid+'|'+k;
  if(e.metaKey||e.ctrlKey){ if(!cellMode()) S.cells=new Set(); S.cells.has(key)?S.cells.delete(key):S.cells.add(key); S.cellAnchor={uid,k}; }
  else if(e.shiftKey && S.cellAnchor && cellMode()) S.cells=rectCells(S.cellAnchor, {uid,k});
  else { S.cells=new Set([key]); S.cellAnchor={uid,k}; if(e.button===0) cellDrag={uid,k}; }
  S.curCol=k; S.anchor=uid; S.sel=rowsOfCells(); fmtScope='cell';
  if(paintMode && e.button===0) paintPending=true;
  paintSel();
});
// drag across cells to select a range of rows and columns
let cellDrag=null, paintPending=false;
$('#gridBody').addEventListener('mousemove',e=>{
  if(!cellDrag || !(e.buttons&1)) { cellDrag=null; return; }
  const cell=e.target.closest('[data-k]'), row=e.target.closest('.rowg[data-uid]'); if(!cell||!row) return;
  const k=cell.dataset.k, uid=+row.dataset.uid; if(['id','ind'].includes(k)) return;
  if(k===cellDrag.lastK && uid===cellDrag.lastUid) return; cellDrag.lastK=k; cellDrag.lastUid=uid;
  window.getSelection().removeAllRanges();
  S.cells=rectCells(cellDrag, {uid,k}); S.curCol=k; S.sel=rowsOfCells(); fmtScope='cell';
  paintSel();
});
document.addEventListener('mouseup',()=>{
  cellDrag=null;
  if(paintPending){ paintPending=false; if(paintMode){ pasteFormat(); setPaintMode(false); } }
});
$('#gridBody').addEventListener('dblclick',e=>{
  const row=e.target.closest('.rowg[data-uid]'); if(!row) return;
  const uid=+row.dataset.uid;
  const cell=e.target.closest('.c'); if(!cell) return;
  if(cell.classList.contains('id') || cell.classList.contains('ind')){ openInfo(IX.byUid.get(uid)); return; }
  const k=cell.dataset.k; if(k==='tcal'){ openInfo(IX.byUid.get(uid)); return; } if(k) startEdit(uid,k);
});
/** the cell keyboard editing should open: the selected cell, else the current column, else the task name */
function editCell(t){
  let k=S.curCol;
  if(cellMode() && S.cells.size===1){ const [u,ck]=[...S.cells][0].split('|'); t=IX.byUid.get(+u)||t; k=ck; }
  const col=COLS.find(c=>c.k===k);
  if(!col || !col.edit) return {t, k:'name', editable:!!COLS.find(c=>c.k==='name')};
  return {t, k, editable:true};
}
function startEdit(uid,k,typed){
  const t=IX.byUid.get(uid); if(!t) return;
  const row=$(`#gridBody .rowg[data-uid="${uid}"]`); if(!row) return;
  const cell=row.querySelector(`[data-k="${k}"]`); if(!cell) return;
  if(t.external){ toast('This is an external task from another project — edit it in that project.'); return; }
  if(isSum(t) && ['dur','start','finish','pct'].includes(k)){ toast('Summary task dates and % complete roll up from their subtasks.'); return; }
  const col=COLS.find(c=>c.k===k); if(!col || !col.edit) return;
  let val='';
  switch(k){ case 'notes': val=t.notes||''; break; case 'name': val=t.name; break; case 'dur': val=fmtDur(t); break; case 'start': val=isoDate(t.s); break; case 'finish': val=isoDate(t.f); break;
    case 'preds': val=predText(t); break; case 'succs': val=succText(t); break; case 'pct': val=String(Math.round(t.pct)); break; case 'res': val=t.res.map(resName).join(', '); break; }
  const inp=document.createElement('input');
  inp.type = col.edit==='date' ? 'date' : 'text'; inp.value=val;
  if(k==='res') inp.setAttribute('list','resList');
  cell.innerHTML=''; cell.style.paddingLeft = k==='name' ? cell.style.paddingLeft : '';
  cell.appendChild(inp);
  if(k==='dur'||k==='pct'){ attachStepper(inp, k); cell.classList.add('stepping'); }
  inp.focus();
  if(typed!=null && inp.type==='text'){ inp.value=typed; inp.setSelectionRange(typed.length, typed.length); }   // typing replaces, like a spreadsheet
  else if(inp.select) inp.select();
  let done=false;
  const finish=(commit, move)=>{ if(done) return; done=true; if(commit && inp.value!==val) commitEdit(t,k,inp.value); else render();
    if(move){ const i=visible.indexOf(IX.byUid.get(uid)); if(move==='down' && visible[i+1]){ S.sel=new Set([visible[i+1].uid]); S.anchor=visible[i+1].uid; render(); }
      if(move==='right'){ const ks=COLS.filter(c=>c.edit).map(c=>c.k); const nk=ks[(ks.indexOf(k)+1)%ks.length]; startEdit(uid,nk); } }
    $('#gridBody').focus({preventScroll:true}); };
  inp.addEventListener('keydown',e=>{ e.stopPropagation(); if(e.key==='Enter'){ e.preventDefault(); finish(true,'down'); } else if(e.key==='Escape'){ finish(false); } else if(e.key==='Tab'){ e.preventDefault(); finish(true,'right'); } });
  inp.addEventListener('blur',()=>finish(true));
}
/** "5d", "2w", "4h" -> working days;  "60ed", "60 edays", "2ew", "12eh" -> elapsed (calendar) days. Returns {d, e} */
function parseDur(v){
  const m=String(v).trim().toLowerCase().match(/^(-?\d+(?:\.\d+)?)\s*([a-z]*)\??$/);
  if(!m) return null;
  const n=+m[1], u=m[2]||'d';
  const E={ed:1,eday:1,edays:1,ew:7,ewk:7,ewks:7,eweek:7,eweeks:7,eh:1/24,ehr:1/24,ehrs:1/24,ehour:1/24,ehours:1/24,emo:30,emon:30,emons:30,emonth:30,emonths:30,emin:1/1440,emins:1/1440};
  if(E[u]!=null) return { d:Math.max(0, Math.round(n*E[u]*1000)/1000), e:true };
  const w=parseDurInput(n+' '+u); return w==null ? null : { d:w, e:false };
}
function parseDurInput(v){
  const m=String(v).trim().toLowerCase().match(/^(-?\d+(?:\.\d+)?)\s*(d|dy|day|days|w|wk|wks|week|weeks|h|hr|hrs|hour|hours|mo|mon|mons|month|months|min|mins|minute|minutes|m)?\??$/);
  if(!m) return null;
  let n=+m[1]; const u=m[2]||'d';
  if(/^(w|wk|wks|week|weeks)$/.test(u)) n*=S.mpw/S.mpd;
  else if(/^(h|hr|hrs|hour|hours)$/.test(u)) n=n*60/S.mpd;
  else if(/^(mo|mon|mons|month|months)$/.test(u)) n*=S.dpm;
  else if(/^(m|min|mins|minute|minutes)$/.test(u)) n=n/S.mpd;
  return Math.max(0, Math.round(n*1000)/1000);
}
function parseLinkList(v, self, word='predecessor'){
  const out=[]; const parts=String(v).split(/[,;]/).map(s=>s.trim()).filter(Boolean);
  for(const p of parts){
    const m=p.toUpperCase().match(new RegExp('^(\\d+)\\s*(FS|SS|FF|SF)?\\s*'+LAG_RE+'$'));
    if(!m){ toast(`Couldn't read ${word} “${p}”. Use e.g. 3, 4FS+2d, 5SS+2ed, 6FS+50%`); return null; }
    const t=S.tasks[+m[1]-1]; if(!t){ toast(`There is no task with ID ${m[1]}.`); return null; }
    if(t.uid===self.uid){ toast(`A task cannot be its own ${word}.`); return null; }
    const {lag,unit} = m[4] ? parseLag(m[3],m[4],m[5]) : {lag:0,unit:'d'};
    const type = {FS:1,SS:3,FF:0,SF:2}[m[2]||'FS'];
    out.push({uid:t.uid, type, lag, unit});
  }
  return out;
}
function parsePreds(v, self){
  const out=parseLinkList(v, self, 'predecessor'); if(!out) return null;
  // external (cross-project) links aren't typed in this column — keep them
  const kept = self.preds.filter(p=>!IX.byUid.has(p.uid));
  return carryLinks(out, self.preds).concat(kept);
}
/** Successors column: rewrite the links in which this task is the predecessor */
function applySuccessors(t, v){
  const L=parseLinkList(v, t, 'successor'); if(!L) return false;
  const want=new Map(L.map(x=>[x.uid,x]));
  for(const x of L){ const X=IX.byUid.get(x.uid);
    if(createsCycle(X, [...X.preds.filter(p=>p.uid!==t.uid), {uid:t.uid,type:x.type,lag:x.lag,unit:x.unit}])){ toast(`Linking to “${X.name}” would create a circular dependency.`); return false; } }
  const touched=[];
  for(const X of S.tasks){
    const old=X.preds.find(p=>p.uid===t.uid), w=want.get(X.uid);
    if(old && !w){ X.preds=X.preds.filter(p=>p.uid!==t.uid); touched.push(X.uid); }
    else if(w){ const nl={uid:t.uid, type:w.type, lag:w.lag, unit:w.unit}; carryLinks([nl], old?[old]:[]); X.preds=[...X.preds.filter(p=>p.uid!==t.uid), nl]; touched.push(X.uid); }
  }
  reschedule(touched); return true;
}
function succText(t){
  return (IX.succ.get(t.uid)||[]).map(u=>{ const X=IX.byUid.get(u); if(!X) return null; const p=X.preds.find(p=>p.uid===t.uid); if(!p) return null;
    const lt=lagText(p); return `${IX.idx.get(u)+1}${(p.type!==1||lt)?LINK[p.type]:''}${lt}`; }).filter(Boolean)
    .sort((a,b)=>parseInt(a)-parseInt(b)).join(',');
}
function createsCycle(t, preds){
  // would t (or its descendants) become an ancestor-in-time of one of its own predecessors?
  for(const p of preds){ const P=IX.byUid.get(p.uid); if(P && (isAncestor(P,t)||isAncestor(t,P))) return true; }
  const target=new Set([t.uid, ...descendants(t).map(d=>d.uid)]);
  const seen=new Set(); const stack=preds.map(p=>p.uid);
  while(stack.length){ const u=stack.pop(); if(target.has(u)) return true; if(seen.has(u)) continue; seen.add(u);
    const x=IX.byUid.get(u); if(!x) continue; for(const p of x.preds) stack.push(p.uid); const par=IX.parent.get(u); if(par!=null) stack.push(par); }
  return false;
}
function resolveResources(text){
  const names=String(text).split(/[,;]/).map(s=>s.trim().replace(/\[.*\]$/,'').trim()).filter(Boolean);
  return [...new Set(names.map(n=>{
    let r=S.resources.find(r=>r.name.toLowerCase()===n.toLowerCase());
    if(!r){ r={uid:S.nextResUid++, name:n, isNew:true}; S.resources.push(r); }
    return r.uid;
  }))];
}
function commitEdit(t,k,v){
  pushUndo();
  switch(k){
    case 'name': t.name=v.trim()||t.name; break;
    case 'dur': { const r=parseDur(v); if(r==null){ toast('Enter a duration like 5d, 2w, 4h — or 60ed for elapsed days.'); undoStack.pop(); break; }
      t.dur=r.d; t.elapsed=r.e && r.d>0; t.milestone = r.d===0; reschedule([t.uid]); break; }
    case 'start': { const d=fromInput(v); if(d==null) break; setStart(t,d); break; }
    case 'finish': { const d=fromInput(v); if(d==null) break; setFinish(t,d); break; }
    case 'succs': { if(!applySuccessors(t,v)) undoStack.pop(); break; }
    case 'preds': { const p=parsePreds(v,t); if(!p){ undoStack.pop(); break; } if(createsCycle(t,p)){ toast('That link would create a circular dependency.'); undoStack.pop(); break; } t.preds=p; reschedule([t.uid]); break; }
    case 'pct': { const n=parseFloat(v); if(isNaN(n)) break; t.pct=Math.max(0,Math.min(100,n)); rebuildIndex(); rollupAll(); break; }
    case 'res': t.res=resolveResources(v); refreshResList(); break;
    case 'notes': t.notes=v; break;
  }
  markDirty(); render();
}
function setStart(t,d){
  place(t, d, false);
  if(!t.manual){ t.ctype=4; t.cdate=t.s; }
  reschedule([t.uid]);
}
function setFinish(t,d){
  if(isMs(t)){ setStart(t,d); return; }
  const C=calOf(t);
  if(t.elapsed){ if(d<t.s){ toast('Finish can’t be before start.'); return; } t.dur=Math.max(1, d-t.s+1); }
  else { const f=C.wDate(C.wFloor(d)); if(f<t.s){ toast('Finish can’t be before start.'); return; }
    const total=C.between(t.s,f); normSplits(t);
    while(t.splits && total-gapTotal(t) <= t.splits[t.splits.length-1].at){ t.splits.pop(); if(!t.splits.length) delete t.splits; }   // a finish before the last restart drops that pause
    t.dur = Math.max(1, total-gapTotal(t)); }
  reschedule([t.uid]);
}
/* ---------- critical path (backward pass over the current schedule) ---------- */
function computeCritical(){
  const T=S.tasks, leaves=T.filter(t=>!isSum(t));
  const n=t=>Math.max(0, endPt(t)-startPt(t));
  const leafOf=t=>isSum(t)?leafDescendants(t):[t];
  const lagDays=(L,P)=> L.unit==='%' ? Math.round(Math.max(0,P.dur)*(L.lag||0)/100) : L.unit==='ed' ? Math.round((L.lag||0)*5/7) : Math.round(L.lag||0);
  const edges=[];
  for(const t of T){ for(const L of t.preds){ const P=IX.byUid.get(L.uid); if(!P || !linkAllowed(P,t)) continue;
    for(const a of leafOf(P)) for(const b of leafOf(t)) edges.push([a,b,L.type,lagDays(L,P)]); } }
  let PF=-Infinity; for(const t of leaves) PF=Math.max(PF,endPt(t));
  const LF=new Map(leaves.map(t=>[t.uid,PF]));
  for(let it=0; it<300; it++){
    let ch=false;
    for(const [a,b,type,lag] of edges){
      const lfb=LF.get(b.uid), lsb=lfb-n(b); let lim;
      if(type===1) lim=lsb-lag; else if(type===3) lim=lsb-lag+n(a); else if(type===0) lim=lfb-lag; else lim=lfb-lag+n(a);
      if(lim<LF.get(a.uid)){ LF.set(a.uid,lim); ch=true; }
    }
    if(!ch) break;
  }
  const slack=new Map(), crit=new Set();
  for(const t of leaves){ const sl=LF.get(t.uid)-endPt(t); slack.set(t.uid, sl); if(sl<=0 && t.pct<100 && !t.external) crit.add(t.uid); }
  for(const t of T) if(isSum(t)){ const L=leafDescendants(t); if(L.length){ slack.set(t.uid, Math.min(...L.map(x=>slack.get(x.uid)))); if(L.some(x=>crit.has(x.uid))) crit.add(t.uid); } }
  IX.slack=slack; IX.crit=crit;
}

/* ---------- Calendars dialog ---------- */
let CD=null;   // working copy while the dialog is open: {cals, proj, sel}
const DAYNAMES=['Sun','Mon','Tue','Wed','Thu','Fri','Sat'];
function cdCal(){ return CD.cals.find(c=>c.uid===CD.sel); }
function cdEffectiveWeek(c){ const byU=new Map(CD.cals.map(x=>[x.uid,x])); const chain=[]; let x=c,g=0; while(x&&g++<8){ chain.unshift(x); x=byU.get(x.base); }
  const w=DEFAULT_WEEK.slice(); for(const y of chain) y.weekDays.forEach((v,i)=>{ if(v!=null) w[i]=v; }); return w; }
function openCalDlg(){
  if(!S.loaded) return;
  CD={ cals:structuredClone(S.cals), proj:S.projCal, sel:null };
  if(!CD.cals.some(c=>c.isBase)){ const c=newCalObj('Standard'); CD.cals.push(c); CD.proj=c.uid; }
  CD.sel = (CD.cals.find(c=>c.uid===CD.proj && c.isBase) || CD.cals.find(c=>c.isBase)).uid;
  let lo=Infinity,hi=-Infinity; for(const t of S.tasks){lo=Math.min(lo,t.s);hi=Math.max(hi,t.f);} if(!isFinite(lo)){ lo=hi=todayDn(); }
  $('#calY1').value=toDate(Math.min(lo,todayDn())).getUTCFullYear(); $('#calY2').value=Math.max(toDate(hi).getUTCFullYear(), toDate(lo).getUTCFullYear()+1);
  $('#calRegion').innerHTML=Object.entries(HOL_REGIONS).map(([k,v])=>`<option value="${k}">${esc(v)}</option>`).join('');
  try{ const r=localStorage.getItem('mppweb-holregion'); if(r && HOL_REGIONS[r]) $('#calRegion').value=r; }catch(e){}
  renderCalDlg(); $('#calDlg').showModal();
}
function newCalObj(name, from){
  const uid=Math.max(0,...CD.cals.map(c=>c.uid), ...S.cals.map(c=>c.uid))+1;
  return from ? {...structuredClone(from), uid, name, isBase:true, base:-1, weekDays:cdEffectiveWeek(from), exc:structuredClone(from.exc).filter(e=>!e.raw||true), edited:true, isNew:true}
              : {uid, name, isBase:true, base:-1, weekDays:DEFAULT_WEEK.slice(), wt:{}, exc:[], edited:true, isNew:true};
}
function renderCalDlg(){
  const used=uid=>S.tasks.filter(t=>t.cal===uid).length;
  $('#calList').innerHTML=CD.cals.filter(c=>c.isBase).map(c=>`<div class="calitem ${c.uid===CD.sel?'on':''}" data-cal="${c.uid}"><span>${esc(c.name)}</span><small>${c.uid===CD.proj?'Project':used(c.uid)?used(c.uid)+' task'+(used(c.uid)>1?'s':''):''}</small></div>`).join('');
  const c=cdCal(); if(!c) return;
  $('#calName').value=c.name; $('#calIsProj').checked = c.uid===CD.proj; $('#calIsProj').disabled = c.uid===CD.proj;
  const w=cdEffectiveWeek(c);
  $('#calDays').innerHTML=[1,2,3,4,5,6,0].map(i=>`<label><input type="checkbox" data-dow="${i}" ${w[i]?'checked':''}> ${DAYNAMES[i]}</label>`).join('');
  const ex=c.exc.map((e,i)=>[e,i]).sort((a,b)=>a[0].from-b[0].from);
  $('#calExc').innerHTML = ex.length ? ex.map(([e,i])=> e.raw
     ? `<tr class="rec" data-i="${i}"><td>${esc(e.name||'Recurring exception')} (repeats — set in Microsoft Project)</td><td>${fmtD(e.from)}</td><td>${fmtD(e.to)}</td><td>${e.working?'Working':'Non-working'}</td><td><button type="button" class="btn link" data-del="${i}" title="Remove">✕</button></td></tr>`
     : `<tr data-i="${i}"><td><input data-f="name" value="${esc(e.name||'')}" placeholder="e.g. Christmas Day"></td><td><input type="date" data-f="from" value="${isoDate(e.from)}"></td><td><input type="date" data-f="to" value="${isoDate(e.to)}"></td><td><select data-f="working"><option value="0" ${e.working?'':'selected'}>Non-working</option><option value="1" ${e.working?'selected':''}>Working</option></select></td><td><button type="button" class="btn link" data-del="${i}" title="Remove">✕</button></td></tr>`).join('')
     : `<tr><td colspan="5" style="color:var(--ink3);padding:10px 8px">No holidays or exceptions — every ${w.map((v,i)=>v?DAYNAMES[i]:null).filter(Boolean).join(', ')} is a working day.</td></tr>`;
  $('#calCount').textContent = c.exc.length ? `${c.exc.length} exception${c.exc.length>1?'s':''}` : '';
}
$('#calList').addEventListener('click',e=>{ const it=e.target.closest('[data-cal]'); if(!it) return; CD.sel=+it.dataset.cal; renderCalDlg(); });
$('#calName').addEventListener('input',e=>{ const c=cdCal(); c.name=e.target.value||c.name; c.edited=true; const it=$(`#calList [data-cal="${c.uid}"] span`); if(it) it.textContent=c.name; });
$('#calIsProj').addEventListener('change',e=>{ if(e.target.checked){ CD.proj=CD.sel; renderCalDlg(); } });
$('#calDays').addEventListener('change',e=>{ const i=e.target.dataset.dow; if(i==null) return; const c=cdCal(); const w=cdEffectiveWeek(c); w[+i]=e.target.checked;
  if(!w.some(Boolean)){ e.target.checked=true; toast('A calendar needs at least one working day.'); return; } c.weekDays=w; c.edited=true; renderCalDlg(); });
$('#calExc').addEventListener('change',e=>{ const tr=e.target.closest('tr[data-i]'); const f=e.target.dataset.f; if(!tr||!f) return; const c=cdCal(), x=c.exc[+tr.dataset.i];
  if(f==='name') x.name=e.target.value; else if(f==='working') x.working=e.target.value==='1';
  else { const d=fromInput(e.target.value); if(d==null) return; x[f]=d; if(x.to<x.from){ if(f==='from') x.to=x.from; else x.from=x.to; } renderCalDlg(); }
  c.edited=true; });
$('#calExc').addEventListener('click',e=>{ const b=e.target.closest('[data-del]'); if(!b) return; const c=cdCal(); c.exc.splice(+b.dataset.del,1); c.edited=true; renderCalDlg(); });
$('#calAddExc').onclick=()=>{ const c=cdCal(); const d=todayDn(); c.exc.push({name:'', from:d, to:d, working:false, type:1}); c.edited=true; renderCalDlg();
  const rows=$('#calExc').querySelectorAll('tr[data-i]'); const last=[...rows].find(r=>+r.dataset.i===c.exc.length-1); if(last){ const box=last.closest('.exscroll'); box.scrollTop=Math.max(0, last.offsetTop-8); last.querySelector('input').focus({preventScroll:true}); } };
$('#calClear').onclick=()=>{ const c=cdCal(); if(!c.exc.length) return; if(!confirm(`Remove all ${c.exc.length} holidays and exceptions from “${c.name}”?`)) return; c.exc=[]; c.edited=true; renderCalDlg(); };
$('#calAddHol').onclick=()=>{
  const c=cdCal(), region=$('#calRegion').value, y1=+$('#calY1').value, y2=+$('#calY2').value;
  if(!(y1>1900 && y2>=y1 && y2-y1<=30)){ toast('Choose a range of years (up to 30).'); return; }
  try{ localStorage.setItem('mppweb-holregion', region); }catch(e){}
  const w=cdEffectiveWeek(c); let n=0;
  for(let y=y1; y<=y2; y++) for(const [d,name] of holidays(region,y)){
    if(!w[dowOf(d)]) continue;                                   // already a day off
    if(c.exc.some(x=>!x.raw && d>=x.from && d<=x.to)) continue;   // already listed
    c.exc.push({name, from:d, to:d, working:false, type:1}); n++;
  }
  c.edited=true; renderCalDlg(); toast(n ? `Added ${n} public holiday${n>1?'s':''} (${HOL_REGIONS[region]}, ${y1}–${y2}).` : 'Those holidays are already in this calendar.', 4500);
};
$('#calNew').onclick=()=>{ const c=newCalObj(`Calendar ${CD.cals.filter(c=>c.isBase).length+1}`); CD.cals.push(c); CD.sel=c.uid; renderCalDlg(); $('#calName').select(); };
$('#calCopy').onclick=()=>{ const src=cdCal(); const c=newCalObj(`Copy of ${src.name}`, src); CD.cals.push(c); CD.sel=c.uid; renderCalDlg(); $('#calName').select(); };
$('#calDel').onclick=()=>{
  const c=cdCal();
  if(c.uid===CD.proj){ toast('This is the project calendar — make another calendar the project calendar first.'); return; }
  if(CD.cals.some(x=>x.base===c.uid)){ toast('Another calendar (e.g. a resource calendar) is based on this one, so it can’t be deleted.'); return; }
  const n=S.tasks.filter(t=>t.cal===c.uid).length;
  if(!confirm(`Delete the calendar “${c.name}”?${n?` ${n} task${n>1?'s':''} using it will go back to the project calendar.`:''}`)) return;
  CD.cals=CD.cals.filter(x=>x!==c); CD.sel=CD.proj; renderCalDlg();
};
$('#calDlg').addEventListener('close',()=>{
  if($('#calDlg').returnValue!=='ok' || !CD) { CD=null; return; }
  pushUndo();
  const live=new Set(CD.cals.map(c=>c.uid));
  for(const t of S.tasks) if(t.cal!=null && !live.has(t.cal)) t.cal=null;
  if(CD.proj!==S.projCal) for(const c of CD.cals) if(c.uid===CD.proj) c.edited=true;
  S.cals=CD.cals; S.projCal=installCals(S.cals, CD.proj, S.projStart); CD=null;
  reschedule(S.tasks.filter(t=>!isSum(t)).map(t=>t.uid));
  markDirty(); render(); toast('Calendars updated — the schedule has been recalculated.');
});
$('#bCal').onclick=openCalDlg;

/* ---------- progress against the status date ---------- */
function leafDescendants(t){ return isSum(t) ? descendants(t).filter(d=>!isSum(d)) : [t]; }
/** % complete each task should have reached by the status date, if it runs to plan */
function expectedPct(t, sd=S.statusDate){
  if(sd==null) return null;
  if(isSum(t)){
    const L=leafDescendants(t); let w=0, e=0;
    for(const x of L){ const d=Math.max(x.dur, isMs(x)?0:0.0001); w+=d; e+=d*expectedPct(x,sd); }
    if(!w) return L.length && L.every(x=>expectedPct(x,sd)>=100) ? 100 : 0;
    const v=e/w; return v>=99.5 && !L.every(x=>expectedPct(x,sd)>=100) ? 99 : Math.round(v);
  }
  if(isMs(t)) return sd >= t.s ? 100 : 0;
  if(sd < t.s) return 0;
  if(sd >= t.f) return 100;
  if(t.elapsed) return Math.max(0, Math.min(100, Math.round((sd-t.s+1)/Math.max(1,t.f-t.s+1)*100)));
  const C=calOf(t);
  if(t.splits && t.splits.length){
    let total=0, done=0;
    for(const [a,b] of splitSegments(t)){
      const seg=Math.max(1, C.between(a, b));
      total += seg;
      if(sd >= b) done += seg;
      else if(sd >= a) done += C.between(a, sd);
    }
    return Math.max(0, Math.min(100, Math.round(done / Math.max(1, total) * 100)));
  }
  return Math.max(0, Math.min(100, Math.round(C.between(t.s, sd) / Math.max(1, C.between(t.s, t.f)) * 100)));
}
/** [label, colour, tooltip] comparing actual % complete with the plan */
function progStatus(t){
  const e=expectedPct(t); if(e==null) return null;
  const a=Math.round(t.pct);
  if(a>=100) return ['Complete','#3aa66a','Finished'];
  if(e>=100) return ['Late','#c0392b',`Should have finished by ${fmtD(t.f)} — ${a}% done`];
  if(a < e) return [ e-a>=25 ? 'Behind' : 'Slightly behind', e-a>=25?'#d9534f':'#e0a33a', `${a}% done, ${e}% expected by ${fmtD(S.statusDate)}`];
  if(a > e) return ['Ahead','#2e7dbf', `${a}% done, ${e}% expected`];
  if(e===0) return ['Not started','#aab4bf','Not due to start yet'];
  return ['On track','#3aa66a', `${a}% done as planned`];
}
function setStatusDate(d, {silent=false}={}){
  if(d===S.statusDate) return;
  if(!silent) pushUndo();
  S.statusDate=d;
  // first time a status date is used, show the comparison columns next to % Complete
  if(d!=null){ let shown=false; try{ shown=localStorage.getItem('mppweb-statuscols')==='1'; }catch(e){}
    if(!shown){ for(const k of ['pstat','exp']){ const c=S.cols.find(c=>c.k===k); if(c){ c.hidden=false; S.cols.splice(S.cols.indexOf(c),1); S.cols.splice(S.cols.findIndex(c=>c.k==='finish')+1,0,c); } }
      applyCols(); try{ localStorage.setItem('mppweb-statuscols','1'); }catch(e){} } }
  if(!silent) markDirty();
  render();
}
function updateProgress({mode, scope, keep}){
  const sd=S.statusDate; if(sd==null) return;
  const base = scope==='sel' ? selectedTasks() : S.tasks;
  const set=new Set(); for(const t of base) for(const x of leafDescendants(t)) if(!x.external) set.add(x);
  if(mode==='none'){ render(); return; }
  pushUndo(); let n=0;
  for(const t of set){
    const e=expectedPct(t,sd); let v = mode==='binary' ? (e>=100?100:0) : e;
    if(keep) v=Math.max(v, t.pct);
    if(v!==t.pct){ t.pct=v; n++; }
  }
  rebuildIndex(); rollupAll(); markDirty(); render();
  if(set.size===1){ const t=[...set][0]; const e=expectedPct(t,sd);
    toast(n ? `“${t.name}” set to ${Math.round(t.pct)}% — where it should be by ${fmtD(sd)}.` : (t.pct>e ? `“${t.name}” is already ahead (${Math.round(t.pct)}% vs ${e}% expected) — left as it is.` : `“${t.name}” is already at ${Math.round(t.pct)}% — nothing to change.`), 5000);
  } else toast(n ? `Updated % complete on ${n} task${n>1?'s':''} as of ${fmtD(sd)}.` : 'Nothing needed changing — progress already matches the status date.');
}
function markOnTrack(){
  const sel=selectedTasks(); if(!sel.length) return;
  if(S.statusDate==null) setStatusDate(todayDn(), {silent:true});
  pushUndo(); const sd=S.statusDate;
  for(const t of sel) for(const x of leafDescendants(t)) if(!x.external) x.pct=expectedPct(x,sd);
  rebuildIndex(); rollupAll(); markDirty(); render();
}
$('#statusDate').addEventListener('change',e=>{ if(!S.loaded) return; setStatusDate(fromInput(e.target.value)); });
function ensureStatusDate(){ if(S.statusDate==null){ setStatusDate(todayDn(), {silent:true}); toast('Status date set to today — change it in the toolbar.'); } }
$('#bProg').onclick=()=>{
  if(!S.loaded) return;
  if(!S.sel.size){ toast('Select the task (row) to update first — or use ▾ to update the entire project.'); return; }
  ensureStatusDate();
  updateProgress({mode:'full', scope:'sel', keep:false});
};
$('#bProgMenu').onclick=()=>{
  if(!S.loaded) return;
  const r=$('#bProgMenu').getBoundingClientRect(); const ev={clientX:r.left-120, clientY:r.bottom+4};
  showCtx(ev,[
    ['Update entire project', ()=>{ ensureStatusDate(); updateProgress({mode:'full', scope:'all', keep:false}); }],
  ]);
};
$('#bPLine').onclick=()=>{
  if(S.statusDate==null && S.loaded){ setStatusDate(todayDn()); toast('Status date set to today — change it in the toolbar.'); }
  S.showPLine=!S.showPLine; try{ localStorage.setItem('mppweb-pline', S.showPLine?'1':''); }catch(e){} renderGantt(); paintSel(); updateButtons();
};
try{ S.showPLine = localStorage.getItem('mppweb-pline')==='1'; }catch(e){}

/* ---------- number steppers (▲▼ and arrow keys) for duration and % complete ---------- */
function stepValue(inp, kind, dir, big){
  if(kind==='pct'){
    const v=parseFloat(inp.value)||0, st=big?25:5;
    const n = dir>0 ? Math.floor(v/st+1e-9)*st+st : Math.ceil(v/st-1e-9)*st-st;
    inp.value=String(Math.max(0,Math.min(100,n)));
  } else {
    const r=parseDur(inp.value) || {d:0,e:false}, v=r.d, st=big?5:1;
    let n = dir>0 ? Math.floor(v+1e-9)+st : Math.ceil(v-1e-9)-st; n=Math.max(0,n);
    inp.value=`${n} ${r.e?'eday':'day'}${n===1?'':'s'}`;
  }
  inp.dispatchEvent(new Event('input',{bubbles:true}));
  inp.focus(); inp.select();
}
function attachStepper(inp, kind){
  const st=document.createElement('span'); st.className='stepper';
  st.innerHTML='<button type="button" tabindex="-1" data-d="1" title="Increase (Shift: bigger step)">▲</button><button type="button" tabindex="-1" data-d="-1" title="Decrease (Shift: bigger step)">▼</button>';
  st.addEventListener('mousedown',e=>{ e.preventDefault(); const b=e.target.closest('button'); if(b) stepValue(inp, kind, +b.dataset.d, e.shiftKey); });
  inp.addEventListener('keydown',e=>{ if(e.key==='ArrowUp'||e.key==='ArrowDown'){ e.preventDefault(); stepValue(inp, kind, e.key==='ArrowUp'?1:-1, e.shiftKey); } });
  inp.insertAdjacentElement('afterend', st);
}
attachStepper($('#fDur'),'dur'); attachStepper($('#fPct'),'pct');

/* ---------- column resize / reorder / show-hide ---------- */
(function(){
  const head=$('#gridHead'); let rz=null, dragK=null;
  head.addEventListener('pointerdown',e=>{
    const h=e.target.closest('[data-resz]'); if(!h) return;
    e.preventDefault(); e.stopPropagation();
    const k=h.dataset.resz, col=S.cols.find(c=>c.k===k);
    const hc=h.parentElement; hc.draggable=false;
    rz={k, col, x0:e.clientX, w0:col.w, hc}; head.setPointerCapture(e.pointerId);
  });
  head.addEventListener('pointermove',e=>{ if(!rz) return; rz.col.w=Math.max(28, rz.w0+e.clientX-rz.x0); applyCols(false); });
  head.addEventListener('pointerup',()=>{ if(!rz) return; rz=null; applyCols(); render(); });
  head.addEventListener('mousedown',e=>{ if(e.target.closest('[data-resz]')) e.preventDefault(); });
  head.addEventListener('dragstart',e=>{ if(rz || (e.target.closest && e.target.closest('[data-resz]'))){ e.preventDefault(); return; } const hc=e.target.closest('.hc[draggable="true"]'); if(!hc){ e.preventDefault(); return; } dragK=hc.dataset.k; hc.classList.add('dragging'); e.dataTransfer.effectAllowed='move'; e.dataTransfer.setData('text/plain','col:'+dragK); });
  const clear=()=>head.querySelectorAll('.dropL,.dropR,.dragging').forEach(x=>x.classList.remove('dropL','dropR','dragging'));
  head.addEventListener('dragover',e=>{ if(!dragK) return; const hc=e.target.closest('.hc'); if(!hc) return; e.preventDefault();
    head.querySelectorAll('.dropL,.dropR').forEach(x=>x.classList.remove('dropL','dropR'));
    const r=hc.getBoundingClientRect(); const left = e.clientX < r.left+r.width/2 && hc.dataset.k!=='id';
    if(hc.dataset.k!==dragK) hc.classList.add(left?'dropL':'dropR'); });
  head.addEventListener('drop',e=>{ if(!dragK) return; e.preventDefault(); e.stopPropagation();
    const hc=e.target.closest('.hc'); const tk=hc&&hc.dataset.k;
    if(tk && tk!==dragK){
      const r=hc.getBoundingClientRect(); const after = !(e.clientX < r.left+r.width/2) || tk==='id';
      const moving=S.cols.splice(S.cols.findIndex(c=>c.k===dragK),1)[0];
      let at=S.cols.findIndex(c=>c.k===tk)+(after?1:0); S.cols.splice(Math.max(1,at),0,moving);
      applyCols(); render();
    }
    dragK=null; clear(); });
  head.addEventListener('dragend',()=>{ dragK=null; clear(); });
  head.addEventListener('contextmenu',e=>{ e.preventDefault();
    showCtx(e,[...S.cols.filter(c=>!COLDEF[c.k].fixed && !COLDEF[c.k].must).map(c=>[(c.hidden?'      ':'✓  ')+(COLDEF[c.k].t||COLDEF[c.k].label), ()=>{ c.hidden=!c.hidden; applyCols(); render(); }]),
      '-', ['Reset columns to default', ()=>{ S.cols=structuredClone(DEFAULT_COLS); applyCols(); render(); }]]);
  });
})();

/* ---------- formatting (text / fill / bar colours) ---------- */
const PAL_TEXT=['#1f2933','#c0392b','#d35400','#b7950b','#1e8449','#117a65','#1f618d','#6c3483','#8a96a3','#ffffff'];
const PAL_FILL=['#fde2e1','#fde9d7','#fdf3c4','#e3f5dc','#d9f2ee','#dbe9fb','#ebe1f7','#eceff1','#fff59d','#ffcdd2'];
const PAL_BAR =['#4a86c5','#3a9b64','#d38a24','#c55252','#7d5cc4','#2e9aab','#a88a1f','#5b6b7b','#e07bb5','#1f2933'];
function shade(hex, amt){ const m=/^#?([0-9a-f]{6})$/i.exec(hex||''); if(!m) return hex; const n=parseInt(m[1],16); let r=n>>16,g=(n>>8)&255,b=n&255;
  const f=v=>Math.max(0,Math.min(255,Math.round(amt<0? v*(1+amt) : v+(255-v)*amt))); return '#'+[f(r),f(g),f(b)].map(v=>v.toString(16).padStart(2,'0')).join(''); }
let fmtScope='row';
function fmtTarget(t, scope, k=S.curCol){ t.fmt=t.fmt||{}; if(scope==='cell'){ t.fmt.cells=t.fmt.cells||{}; return t.fmt.cells[k]=t.fmt.cells[k]||{}; } return t.fmt.row=t.fmt.row||{}; }
function tidyFmt(t){ if(!t.fmt) return; if(t.fmt.cells){ for(const k in t.fmt.cells) if(!Object.keys(t.fmt.cells[k]).length) delete t.fmt.cells[k]; if(!Object.keys(t.fmt.cells).length) delete t.fmt.cells; }
  if(t.fmt.row && !Object.keys(t.fmt.row).length) delete t.fmt.row; if(!t.fmt.bar) delete t.fmt.bar; if(!Object.keys(t.fmt).length) delete t.fmt; }
function applyFmt(prop, val){
  const sel=selectedTasks(); if(!sel.length) return; pushUndo();
  if(fmtScope==='cell' && prop!=='bar'){
    for(const {t,k} of selCells()){
      if(prop==='clear'){ if(t.fmt && t.fmt.cells) delete t.fmt.cells[k]; }
      else { const o=fmtTarget(t,'cell',k); if(val===null || val===false) delete o[prop]; else o[prop]=val; }
      t.fmtDirty=true; tidyFmt(t);
    }
  } else for(const t of sel){
    if(prop==='bar'){ t.fmt=t.fmt||{}; if(val) t.fmt.bar=val; else delete t.fmt.bar; }
    else if(prop==='clear') delete t.fmt;
    else {
      const o=fmtTarget(t,'row');
      if(val===null || val===false) delete o[prop]; else o[prop]=val;
      // Whole-row fill / No fill also clears any per-cell fill overrides on that row (e.g. from MS Project)
      if(prop==='bg' && t.fmt && t.fmt.cells) for(const c of Object.values(t.fmt.cells)) delete c.bg;
    }
    t.fmtDirty=true; tidyFmt(t);
  }
  markDirty(); render(); if($('#fmtPop').style.display==='block') openFmt(true);
}
/* ---------- Format Painter (Copy Format / Paste Format) ---------- */
let copiedFmt=null, paintMode=false;
function setPaintMode(on){
  paintMode=!!on && !!copiedFmt;
  document.body.classList.toggle('paintmode', paintMode);
  const b=$('#bPaint'); if(b) b.classList.toggle('on', paintMode);
}
function copyFormat(enterPaintMode=false){
  const sel=selectedTasks();
  if(!sel.length){ toast('Select a cell or row to copy formatting from.'); return false; }
  if(cellMode() && selCells().length){
    const {t,k}=selCells()[0];
    const merged={ ...(t.fmt&&t.fmt.row||{}), ...(t.fmt&&t.fmt.cells&&t.fmt.cells[k]||{}) };
    copiedFmt={ scope:'cell', style:merged, bar:(t.fmt&&t.fmt.bar)||null };
  } else {
    const t=sel[0];
    copiedFmt={ scope:'row', style:{ ...(t.fmt&&t.fmt.row||{}) }, bar:(t.fmt&&t.fmt.bar)||null };
  }
  if(enterPaintMode){
    setPaintMode(true);
    toast('Format Painter: click a cell or row to apply formatting (drag to paint a range, Esc to cancel).', 5000);
  } else {
    toast('Format copied — select target cell(s) or row(s) and press Ctrl+Alt+V or right-click → Paste Format.');
  }
  return true;
}
function pasteFormat(){
  if(!copiedFmt){ toast('Copy formatting from a cell or row first.'); return false; }
  const sel=selectedTasks(); if(!sel.length) return false;
  pushUndo();
  const hasStyle=Object.keys(copiedFmt.style).length>0;
  if(cellMode() && selCells().length){
    for(const {t,k} of selCells()){
      t.fmt=t.fmt||{}; t.fmt.cells=t.fmt.cells||{};
      if(hasStyle) t.fmt.cells[k]={ ...copiedFmt.style };
      else delete t.fmt.cells[k];
      t.fmtDirty=true; tidyFmt(t);
    }
  } else {
    for(const t of sel){
      t.fmt=t.fmt||{};
      if(hasStyle) t.fmt.row={ ...copiedFmt.style };
      else delete t.fmt.row;
      delete t.fmt.cells;
      if(copiedFmt.scope==='row'){
        if(copiedFmt.bar) t.fmt.bar=copiedFmt.bar;
        else delete t.fmt.bar;
      }
      t.fmtDirty=true; tidyFmt(t);
    }
  }
  markDirty(); render();
  return true;
}
/* ---------- quick fill button (next to Format): click = fill with the current colour, ▾ = choose ---------- */
const FILL_DEFAULT='#ffff00';
const PAL_QUICKFILL=['#ffff00', ...PAL_FILL.filter(c=>c!=='#ffff00')];
let fillColour=(()=>{ try{ return localStorage.getItem('mppweb-fill')||FILL_DEFAULT; }catch(e){ return FILL_DEFAULT; } })();
function setFillColour(c){ fillColour=c; $('#fillSw').style.background=c; try{ localStorage.setItem('mppweb-fill',c); }catch(e){} }
/** "Task Name cell" for one column, "6 selected cells" for a range */
function cellChoiceLabel(){ const c=selCells(); if(!c.length) return 'Single cell';
  return c.length>1 ? `${c.length} selected cells` : esc(COLDEF[c[0].k].t||'Cell')+' cell'; }
function quickFill(c){
  if(!selectedTasks().length){ toast('Select one or more tasks first.'); return; }
  const canCell = selCells().length>0;
  if(fmtScope==='cell' && !canCell) fmtScope='row';
  applyFmt('bg', c);
}
function openFillMenu(){
  const pop=$('#fillPop');
  if(pop.style.display==='block'){ pop.style.display='none'; return; }
  const canCell = selCells().length>0;
  pop.innerHTML=`<h4>Fill colour</h4><div class="sw"><button class="txt" data-fill="">No fill</button>${PAL_QUICKFILL.map(c=>`<button style="background:${c}" class="${fillColour===c?'on':''}" data-fill="${c}" title="${c}"></button>`).join('')}<input type="color" value="${fillColour}" title="Custom colour"></div>
    <h4>Apply to</h4><div class="seg"><button data-scope="row" class="${fmtScope==='row'?'on':''}">Whole row</button><button data-scope="cell" class="${fmtScope==='cell'&&canCell?'on':''}" ${canCell?'':'disabled title="Click a cell first"'}>${canCell?cellChoiceLabel():'Single cell'}</button></div>`;
  const r=$('#fillSplit').getBoundingClientRect(); pop.style.left=Math.min(window.innerWidth-252, r.left)+'px'; pop.style.top=(r.bottom+6)+'px';
  pop.style.display='block';
}
$('#fillPop').addEventListener('click',e=>{
  const b=e.target.closest('button'); if(!b) return;
  if(b.dataset.scope){ fmtScope=b.dataset.scope; $('#fillPop').style.display='none'; openFillMenu(); return; }
  if(b.dataset.fill===undefined) return;
  const c=b.dataset.fill; $('#fillPop').style.display='none';
  if(c) setFillColour(c);
  quickFill(c||null);
});
$('#fillPop').addEventListener('change',e=>{ if(e.target.type==='color'){ setFillColour(e.target.value); $('#fillPop').style.display='none'; quickFill(e.target.value); } });
document.addEventListener('mousedown',e=>{ if(!e.target.closest('#fillPop') && !e.target.closest('#fillSplit')) $('#fillPop').style.display='none'; });
function openFmt(refresh){
  const pop=$('#fmtPop');
  if(!refresh && pop.style.display==='block'){ pop.style.display='none'; return; }
  const sel=selectedTasks(); if(!sel.length){ toast('Select one or more tasks first.'); return; }
  const canCell = sel.length>=1 && selCells().length>0;
  if(!canCell) fmtScope='row';
  const c0=selCells()[0], t=(fmtScope==='cell'&&c0)?c0.t:sel[0];
  const cur = fmtScope==='cell'&&c0 ? ((t.fmt&&t.fmt.cells&&t.fmt.cells[c0.k])||{}) : ((t.fmt&&t.fmt.row)||{});
  const bar=(t.fmt&&t.fmt.bar)||'';
  const sw=(pal,prop,curv,noneLbl)=>`<div class="sw"><button class="txt ${!curv?'on':''}" data-p="${prop}" data-v="">${noneLbl}</button>${pal.map(c=>`<button style="background:${c}" class="${curv===c?'on':''}" data-p="${prop}" data-v="${c}" title="${c}"></button>`).join('')}<input type="color" data-p="${prop}" value="${curv||'#4a86c5'}" title="Custom colour"></div>`;
  pop.innerHTML=`<h4>Apply to</h4><div class="seg"><button data-scope="row" class="${fmtScope==='row'?'on':''}">Whole row${sel.length>1?'s':''}</button><button data-scope="cell" class="${fmtScope==='cell'?'on':''}" ${canCell?'':'disabled title="Click a cell first"'}>${canCell?cellChoiceLabel():'Single cell'}</button></div>
    <h4>Text colour</h4>${sw(PAL_TEXT,'c',cur.c,'Auto')}
    <h4>Fill colour</h4>${sw(PAL_FILL,'bg',cur.bg,'None')}
    <h4>Style</h4><div class="fmtrow"><button class="tb ${cur.b?'on':''}" data-p="b" data-v="${cur.b?'':'1'}"><b>B</b>&nbsp;Bold</button><button class="tb ${cur.i?'on':''}" data-p="i" data-v="${cur.i?'':'1'}"><i>I</i>&nbsp;Italic</button></div>
    <h4>Gantt bar colour</h4>${sw(PAL_BAR,'bar',bar,'Default')}
    <div style="display:flex;justify-content:space-between;margin-top:12px"><button class="btn" data-p="clear">Clear formatting</button><button class="btn primary" data-close="1">Done</button></div>`;
  if(!refresh){ const r=$('#bFmt').getBoundingClientRect(); pop.style.left=Math.min(window.innerWidth-316, r.left)+'px'; pop.style.top=(r.bottom+6)+'px'; }
  pop.style.display='block';
}
$('#fmtPop').addEventListener('click',e=>{
  const b=e.target.closest('button'); if(!b) return;
  if(b.dataset.close){ $('#fmtPop').style.display='none'; return; }
  if(b.dataset.scope){ fmtScope=b.dataset.scope; openFmt(true); return; }
  const p=b.dataset.p; if(!p) return;
  if(p==='clear') return applyFmt('clear');
  if(p==='b'||p==='i') return applyFmt(p, b.dataset.v?true:false);
  applyFmt(p, b.dataset.v||null);
});
$('#fmtPop').addEventListener('change',e=>{ const i=e.target; if(i.type==='color') applyFmt(i.dataset.p, i.value); });
document.addEventListener('mousedown',e=>{ if(!e.target.closest('#fmtPop') && !e.target.closest('#bFmt') && !e.target.closest('#gridBody')) $('#fmtPop').style.display='none'; });

/* ---------- Gantt interaction: drag, resize, link ---------- */
let drag=null;
const dayAtEvent = e => { const r=$('#gsvg').getBoundingClientRect(); return Math.floor((e.clientX-r.left)/G.px)+G.start; };
let splitMode=false;
function setSplitMode(on){
  splitMode=!!on; document.body.classList.toggle('splitmode',splitMode); $('#bSplit').classList.toggle('on',splitMode);
  if(splitMode) toast('Split Task: click a task bar where the work pauses, or drag to the date it resumes. Esc cancels.', 6000);
}
/** Pause a task from `day` (null = the middle) for `gap` working days. Returns true if it was split. */
function splitTask(t, day, gap=1){
  if(!t || isSum(t) || t.external){ toast('Select a single task (not a summary) to split.'); return false; }
  const C=calOf(t), n=Math.ceil(t.dur-1e-9);
  if(isMs(t) || t.elapsed || n<2){ toast(t.elapsed?'Tasks with elapsed durations can’t be split.':'A task needs a duration of at least 2 days to be split.'); return false; }
  normSplits(t);
  let at=null;
  if(day==null){ at=Math.floor(n/2); }
  else { let done=0; for(const [a,b] of splitSegments(t)){ if(day>=a && day<=b){ at=done+(C.wCeil(day)-C.wCeil(a)); break; } done+=C.wFloor(b)-C.wCeil(a)+1; } }
  if(at==null){ toast('Click on a part of the task bar where the work should pause.'); return false; }
  at=Math.max(1,Math.min(n-1,at));
  if((t.splits||[]).some(p=>p.at===at)){ toast('The task is already split there.'); return false; }
  pushUndo(); t.splits=[...(t.splits||[]),{at,gap:Math.max(1,Math.round(gap))}]; normSplits(t);
  reschedule([t.uid]); markDirty(); render(); return true;
}
function removeSplits(tasks){
  const ts=tasks.filter(t=>t.splits); if(!ts.length) return;
  pushUndo(); for(const t of ts) delete t.splits; reschedule(ts.map(t=>t.uid)); markDirty(); render();
}
$('#bSplit').onclick=()=>{ if(!S.loaded){ toast('Open a project first.'); return; } setSplitMode(!splitMode); };
document.addEventListener('keydown',e=>{ if(e.key==='Escape'){ if(splitMode) setSplitMode(false); if(paintMode) setPaintMode(false); } });
const tip=$('#tip');
function showTip(e,html){ tip.innerHTML=html; tip.style.display='block'; const x=Math.min(window.innerWidth-290, e.clientX+14); tip.style.left=x+'px'; tip.style.top=(e.clientY+16)+'px'; }
function hideTip(){ tip.style.display='none'; }
function taskTip(t){ return `<b>${esc(t.name)}</b><br>${isMs(t)?`Milestone · ${fmtD(t.s)}`:`${fmtD(t.s)} → ${fmtD(t.f)}<br>${fmtDur(t)} · ${Math.round(t.pct)}% complete`}${t.res.length?`<br>${esc(t.res.map(resName).join(', '))}`:''}`; }
$('#ganttBody').addEventListener('pointerdown',e=>{
  const el=e.target.closest('[data-part]');
  if(!el){ return; }
  const uid=+el.dataset.uid, part=el.dataset.part, t=IX.byUid.get(uid);
  if(!t) return;
  if(!S.sel.has(uid)) { S.sel=new Set([uid]); S.anchor=uid; paintSel(); }
  if(e.button!==0) return;
  if(t.external && part!=='link'){ toast('External tasks are read-only.'); return; }
  e.preventDefault();
  if(splitMode && (part==='bar' || part==='seg' || part==='resize')){ drag={uid, part:'split', x0:e.clientX, y0:e.clientY, moved:false, t, day0:dayAtEvent(e)}; $('#ganttBody').setPointerCapture(e.pointerId); return; }
  drag={uid, part, x0:e.clientX, y0:e.clientY, moved:false, t, seg:+el.dataset.seg||0};
  $('#ganttBody').setPointerCapture(e.pointerId);
});
$('#ganttBody').addEventListener('pointermove',e=>{
  if(!drag){
    const el=e.target.closest('[data-uid]');
    document.querySelectorAll('#gsvg .glink').forEach(c=>c.setAttribute('opacity', el && c.dataset.uid===el.dataset.uid ? '1':'0'));
    if(el){ const t=IX.byUid.get(+el.dataset.uid); if(t) showTip(e, taskTip(t)); } else hideTip();
    return;
  }
  const dx=e.clientX-drag.x0; if(Math.abs(dx)>3 || Math.abs(e.clientY-drag.y0)>3) drag.moved=true;
  if(!drag.moved) return;
  const t=drag.t, days=Math.round(dx/G.px);
  const ov=$('#gOverlay'); const r=visible.indexOf(t); const cy=r*RH+RH/2;
  if(drag.part==='bar'){
    if(isSum(t)) return;
    const C=calOf(t), n=Math.max(1,Math.ceil(t.dur))+gapTotal(t);
    const ns = t.elapsed ? t.s+days : C.wDate(C.wCeil(t.s+days));
    const nf = isMs(t)? ns : t.elapsed ? ns+n-1 : C.wDate(C.wCeil(ns)+n-1);
    drag.ns=ns;
    ov.innerHTML = isMs(t) ? `<path d="M${gx(ns)} ${cy-7}l7 7-7 7-7-7z" fill="none" stroke="#1e4f86" stroke-dasharray="3 2"/>`
      : `<rect x="${gx(ns)}" y="${cy-8}" width="${gx(nf+1)-gx(ns)}" height="16" rx="3" fill="rgba(63,127,191,.15)" stroke="#1e4f86" stroke-dasharray="3 2"/>`;
    showTip(e, `<b>Move</b><br>Start ${fmtD(ns)}<br>Finish ${fmtD(nf)}`);
  } else if(drag.part==='split'){
    const C=calOf(t), d1=dayAtEvent(e), d0=drag.day0, r=Math.max(d1,d0+1);
    drag.gap=Math.max(1, C.wCeil(r)-C.wCeil(d0)); drag.moved=true;
    ov.innerHTML=`<line x1="${gx(d0)}" y1="${cy}" x2="${gx(r)}" y2="${cy}" stroke="#1e4f86" stroke-width="2" stroke-dasharray="3 3"/><path d="M${gx(d0)} ${cy-9}v18M${gx(r)} ${cy-9}v18" stroke="#1e4f86" stroke-width="1.5"/>`;
    showTip(e, `<b>Split</b><br>Pause ${fmtD(d0)}<br>Resume ${fmtD(C.wDate(C.wCeil(d0)+drag.gap))}`);
  } else if(drag.part==='seg'){
    const C=calOf(t), segs=splitSegments(t), k=drag.seg; if(!t.splits || !segs[k]) return;
    const [a,b]=segs[k], wa=C.wCeil(a), len=C.wFloor(b)-wa+1, prevEnd=C.wFloor(segs[k-1][1]);
    const nwa=Math.max(prevEnd+1, C.wCeil(a+days)), newGap=t.splits[k-1].gap+(nwa-wa);
    drag.newGap=newGap;
    const ns=C.wDate(nwa), ne=C.wDate(nwa+len-1);
    ov.innerHTML=`<rect x="${gx(ns)}" y="${cy-8}" width="${gx(ne+1)-gx(ns)}" height="16" rx="3" fill="rgba(63,127,191,.15)" stroke="#1e4f86" stroke-dasharray="3 2"/>`;
    const fin=C.wDate(C.wCeil(t.s)+Math.ceil(t.dur-1e-9)-1+gapTotal(t)+(newGap-t.splits[k-1].gap));
    showTip(e, newGap<=0 ? '<b>Rejoin the parts</b><br>Work resumes straight away' : `<b>Work resumes</b> ${fmtD(ns)}<br>Task finishes ${fmtD(fin)}`);
  } else if(drag.part==='resize'){
    const C=calOf(t); const nf=Math.max(t.s, t.elapsed ? t.f+days : C.wDate(C.wFloor(t.f+days))); drag.nf=nf;
    ov.innerHTML = `<rect x="${gx(t.s)}" y="${cy-8}" width="${gx(nf+1)-gx(t.s)}" height="16" rx="3" fill="rgba(63,127,191,.15)" stroke="#1e4f86" stroke-dasharray="3 2"/>`;
    showTip(e, `<b>Duration</b> ${t.elapsed ? (nf-t.s+1)+' edays' : Math.max(1,C.between(t.s,nf)-gapTotal(t))+' days'}<br>Finish ${fmtD(nf)}`);
  } else if(drag.part==='link'){
    const box=$('#gsvg').getBoundingClientRect(); const x=e.clientX-box.left, y=e.clientY-box.top;
    const b=e.target.closest && document.elementFromPoint(e.clientX,e.clientY)?.closest('[data-uid]');
    const tgt=b ? IX.byUid.get(+b.dataset.uid) : null;
    drag.target = tgt && tgt!==t ? tgt : null;
    const sx = isMs(t) ? gx(t.s)+7 : gx(t.f+1);
    ov.innerHTML = `<line x1="${sx}" y1="${cy}" x2="${x}" y2="${y}" stroke="#1e4f86" stroke-width="1.5" stroke-dasharray="4 3"/>`;
    showTip(e, drag.target ? `Link <b>${esc(t.name)}</b> → <b>${esc(drag.target.name)}</b><br>Finish-to-Start` : 'Drag onto another task to link');
  }
});
$('#ganttBody').addEventListener('pointerup',e=>{
  if(!drag) return;
  const d=drag; drag=null; $('#gOverlay') && ($('#gOverlay').innerHTML=''); hideTip();
  if(d.part==='split'){ setSplitMode(false); splitTask(d.t, d.day0, d.moved ? d.gap||1 : 1); return; }
  if(!d.moved) return;
  const t=d.t;
  if(d.part==='seg'){
    if(d.newGap!=null && t.splits && t.splits[d.seg-1] && d.newGap!==t.splits[d.seg-1].gap){
      pushUndo(); if(d.newGap<=0) t.splits.splice(d.seg-1,1); else t.splits[d.seg-1].gap=d.newGap;
      if(!t.splits.length) delete t.splits; reschedule([t.uid]); markDirty();
    }
    render(); return;
  }
  if(d.part==='bar' && d.ns!=null && d.ns!==t.s){ pushUndo(); setStart(t,d.ns); markDirty(); }
  else if(d.part==='resize' && d.nf!=null && d.nf!==t.f){ pushUndo(); setFinish(t,d.nf); markDirty(); }
  else if(d.part==='link' && d.target){
    const tg=d.target;
    if(tg.preds.some(p=>p.uid===t.uid)){ toast('Those tasks are already linked.'); }
    else if(createsCycle(tg,[...tg.preds,{uid:t.uid,type:1,lag:0,unit:'d'}])){ toast('That link would create a circular dependency.'); }
    else { pushUndo(); tg.preds.push({uid:t.uid,type:1,lag:0,unit:'d'}); reschedule([tg.uid]); markDirty(); }
  }
  render();
});
$('#ganttBody').addEventListener('pointerleave',()=>{ if(!drag) hideTip(); });
$('#ganttBody').addEventListener('dblclick',e=>{ const el=e.target.closest('[data-uid]'); if(el) openInfo(IX.byUid.get(+el.dataset.uid)); });
$('#ganttBody').addEventListener('mousedown',e=>{ if(!e.target.closest('[data-uid]') && e.target.closest('svg')){ const r=Math.floor((e.clientY-$('#gsvg').getBoundingClientRect().top)/RH); if(visible[r]) select(visible[r].uid,e); } });

/* ---------- Timeline interaction ---------- */
// Timeline selection is per bar ("boxId|uid"), since one task can be on several bars. While the timeline has
// focus, Backspace/Delete removes the selected items from the timeline (never the task) and ⌘A selects the bar.
const TLSEL = new Set(); let tlFocus=false;
const tlKey = (boxId, uid) => boxId+'|'+uid;
function paintTlSel(){
  document.querySelectorAll('#tlSvgWrap .tlselbox').forEach(r=>r.remove());
  for(const g of document.querySelectorAll('#tlSvgWrap g[data-uid][data-box]')){
    if(!TLSEL.has(tlKey(g.dataset.box, g.dataset.uid))) continue;
    const bb=g.getBBox();
    const r=document.createElementNS('http://www.w3.org/2000/svg','rect');
    r.setAttribute('class','tlselbox'); r.setAttribute('x',bb.x-3); r.setAttribute('y',bb.y-3);
    r.setAttribute('width',bb.width+6); r.setAttribute('height',bb.height+6); r.setAttribute('rx',5);
    r.setAttribute('fill','none'); r.setAttribute('stroke','#1a73e8'); r.setAttribute('stroke-width',2.5); r.setAttribute('pointer-events','none');
    g.appendChild(r);   // inside the item's group, so it moves with it while dragging
  }
}
function tlSyncTaskSel(){ S.sel=new Set([...TLSEL].map(k=>+k.split('|')[1])); paintSel(); }
function tlBlur(){ if(!tlFocus && !TLSEL.size) return; tlFocus=false; TLSEL.clear(); paintTlSel(); }
function tlSelectAll(){
  const box=activeBox(); if(!box) return;
  TLSEL.clear();
  for(const g of document.querySelectorAll(`#tlSvgWrap g[data-uid][data-box="${box.id}"]`)) TLSEL.add(tlKey(box.id, g.dataset.uid));
  paintTlSel(); tlSyncTaskSel();
}
function tlRemoveSelected(){
  if(!TLSEL.size) return;
  pushUndo();
  let n=0;
  for(const b of S.tl.boxes){ const before=b.items.length; b.items=b.items.filter(i=>!TLSEL.has(tlKey(b.id,i.uid))); n+=before-b.items.length; }
  TLSEL.clear(); S.sel=new Set();
  markDirty(); render();
  toast(`Removed ${n} item${n===1?'':'s'} from the timeline — Ctrl+Z to undo`);
}
['#gridBody','#ganttBody','#ganttHead'].forEach(sel=>$(sel).addEventListener('mousedown',tlBlur));
function setActiveBox(id){ if(S.tl.active!==id){ S.tl.active=id; renderTimeline(); updateButtons(); } }
let tlDrag=null, tlSuppressClick=false;
function svgY(svg, clientY){ const pt=svg.createSVGPoint(); pt.x=0; pt.y=clientY; return pt.matrixTransform(svg.getScreenCTM().inverse()).y; }
// drag a whole timeline bar by its name to reorder the bars
let boxDrag=null;
function boxGroups(svg){ return [...svg.querySelectorAll(':scope > g[data-box]')]; }
$('#tlSvgWrap').addEventListener('pointerdown',e=>{
  if(e.button!==0) return;
  const nm=e.target.closest('[data-boxname]'); if(!nm || S.tl.boxes.length<2) return;
  const svg=nm.ownerSVGElement;
  boxDrag={id:nm.dataset.box, svg, y0:svgY(svg,e.clientY), moved:false, pointerId:e.pointerId, from:S.tl.boxes.findIndex(b=>b.id===nm.dataset.box)};
  e.preventDefault();
});
$('#tlSvgWrap').addEventListener('pointermove',e=>{
  const d=boxDrag; if(!d) return;
  const y=svgY(d.svg,e.clientY), dy=y-d.y0;
  if(!d.moved && Math.abs(dy)<5) return;
  if(!d.moved){ $('#tlSvgWrap').setPointerCapture(d.pointerId); d.moved=true; }
  const groups=boxGroups(d.svg), me=groups.find(g=>g.dataset.box===d.id);
  if(me){ me.setAttribute('transform',`translate(0 ${dy})`); me.style.opacity='.7'; }
  // new position = number of other bars whose middle is above the pointer
  d.to=groups.filter(g=>g!==me).filter(g=>{ const b=g.getBBox(); return b.y+b.height/2 < y; }).length;
  showTip(e, `Move “${esc(S.tl.boxes[d.from].name)}” to position ${d.to+1} of ${S.tl.boxes.length}`);
});
$('#tlSvgWrap').addEventListener('pointerup',()=>{
  const d=boxDrag; if(!d) return; boxDrag=null; hideTip();
  if(!d.moved) return;
  tlSuppressClick=true; setTimeout(()=>tlSuppressClick=false, 50);
  if(d.to==null || d.to===d.from){ renderTimeline(); return; }
  pushUndo(); const [b]=S.tl.boxes.splice(d.from,1); S.tl.boxes.splice(d.to,0,b);
  markDirty(); render();
});
$('#tlSvgWrap').addEventListener('pointerdown',e=>{
  if(e.button!==0) return;
  const g=e.target.closest('g[data-uid][data-kind]'); if(!g) return;
  const geo=TLGEO.get(g.dataset.box); if(!geo) return;
  e.preventDefault();
  const svg=g.ownerSVGElement;
  tlDrag={g, svg, uid:+g.dataset.uid, boxId:g.dataset.box, kind:g.dataset.kind, lane0:+g.dataset.lane, y0:svgY(svg,e.clientY), moved:false, geo:geo[g.dataset.kind], pointerId:e.pointerId};
});
$('#tlSvgWrap').addEventListener('pointermove',e=>{
  if(!tlDrag) return;
  const d=tlDrag, dy=svgY(d.svg,e.clientY)-d.y0;
  if(!d.moved && Math.abs(dy)<5) return;
  if(!d.moved) $('#tlSvgWrap').setPointerCapture(d.pointerId);   // only now: capturing earlier would hide clicks from the item
  d.moved=true; d.g.setAttribute('transform',`translate(0 ${dy})`); d.g.style.opacity='.75'; d.g.style.cursor='ns-resize';
  d.target=Math.max(0, Math.min(d.geo.n, d.lane0+Math.round(dy/d.geo.h)));
  showTip(e, `Move to row ${d.target+1}${d.target===d.geo.n?' (new row)':''}`);
});
$('#tlSvgWrap').addEventListener('pointerup',()=>{
  if(!tlDrag) return; const d=tlDrag; tlDrag=null; hideTip();
  if(!d.moved) return;
  tlSuppressClick=true; setTimeout(()=>tlSuppressClick=false, 50);
  const box=S.tl.boxes.find(b=>b.id===d.boxId); const it=box&&onBox(box,d.uid);
  if(!it || d.target==null || d.target===d.lane0){ renderTimeline(); return; }
  pushUndo();
  // free the target row if another moved item already sits there and overlaps? keep it simple: just pin this one
  it.lane=d.target;
  // compact: keep pinned rows contiguous within this kind
  markDirty(); render();
});
$('#tlSvgWrap').addEventListener('click',e=>{
  if(tlSuppressClick){ tlSuppressClick=false; return; }
  tlFocus=true;
  const g=e.target.closest('[data-uid]');
  const bx=e.target.closest('[data-box]'); if(bx) setActiveBox(bx.dataset.box);
  if(!g){ if(!(e.shiftKey||e.metaKey||e.ctrlKey)){ TLSEL.clear(); paintTlSel(); } return; }
  const key=tlKey(g.dataset.box, g.dataset.uid);
  if(e.shiftKey||e.metaKey||e.ctrlKey){ TLSEL.has(key)?TLSEL.delete(key):TLSEL.add(key); paintTlSel(); tlSyncTaskSel(); return; }
  TLSEL.clear(); TLSEL.add(key); paintTlSel();
  const t=IX.byUid.get(+g.dataset.uid); S.sel=new Set([t.uid]); S.anchor=t.uid;
  const anc=ancestors(t); if(anc.some(a=>a.collapsed)){ anc.forEach(a=>a.collapsed=false); render(); } else paintSel(); scrollToTask(t); });
$('#tlSvgWrap').addEventListener('dblclick',e=>{ const g=e.target.closest('[data-uid]'); if(g){ openInfo(IX.byUid.get(+g.dataset.uid)); return; } const bx=e.target.closest('[data-box]'); if(bx) openBoxDlg(bx.dataset.box); });
$('#tlSvgWrap').addEventListener('contextmenu',e=>{
  const bx=e.target.closest('[data-box]'); if(!bx) return; e.preventDefault();
  const box=S.tl.boxes.find(b=>b.id===bx.dataset.box); setActiveBox(box.id);
  const g=e.target.closest('[data-uid]');
  const boxItems=[
    ['Timeline bar settings…', ()=>openBoxDlg(box.id)],
    ['Add another timeline bar', ()=>addBox()],
    ...(S.tl.boxes.indexOf(box)>0?[['Move bar up', ()=>moveBox(box,-1)], ['Move bar to top', ()=>moveBox(box,-S.tl.boxes.indexOf(box))]]:[]),
    ...(S.tl.boxes.indexOf(box)<S.tl.boxes.length-1?[['Move bar down', ()=>moveBox(box,1)], ['Move bar to bottom', ()=>moveBox(box,S.tl.boxes.length-1-S.tl.boxes.indexOf(box))]]:[]),
    ...(S.tl.boxes.length>1?[['Delete this timeline bar', ()=>delBox(box)]]:[]),
  ];
  if(!g){ showCtx(e, boxItems); return; }
  const t=IX.byUid.get(+g.dataset.uid); tlFocus=true;
  if(!TLSEL.has(tlKey(box.id,t.uid))){ TLSEL.clear(); TLSEL.add(tlKey(box.id,t.uid)); paintTlSel(); S.sel=new Set([t.uid]); paintSel(); }
  const it=onBox(box,t.uid); const ms=isMs(t)||t.milestone;
  const others=S.tl.boxes.filter(b=>b!==box);
  // the items this menu acts on: the whole timeline selection if the clicked item is in it, else just the clicked item
  const picked=[...TLSEL].map(k=>{ const [bid,u]=k.split('|'); const b=S.tl.boxes.find(x=>x.id===bid); const i=b&&onBox(b,+u); return i?{box:b,it:i}:null; }).filter(Boolean);
  if(!picked.some(p=>p.box===box && p.it.uid===t.uid)) picked.splice(0, picked.length, ...(it?[{box,it}]:[]));
  const many=picked.length>1;
  showCtx(e,[
    ...(it?[{ label:'Colour on this timeline bar', swatches:TL_PAL, current:it.color||'',
      extra:{label:"This file's colours", colours:S.tl.colours||[]},
      pick:(c,custom)=>{ pushUndo(); if(c) it.color=c; else delete it.color; if(custom) addTlColour(c); markDirty(); render(); } }, '-']:[]),
    ...(!ms&&it?[[it.callout?'Display as Bar':'Display as Callout', ()=>{ pushUndo(); it.callout=!it.callout; delete it.lane; markDirty(); render(); }]]:[]),
    ...(it&&it.lane!=null?[['Reset position (automatic row)', ()=>{ pushUndo(); delete it.lane; markDirty(); render(); }]]:[]),
    ...(TLSEL.size>1 && TLSEL.has(tlKey(box.id,t.uid))
      ? [[`Remove ${TLSEL.size} selected items from the timeline`, ()=>tlRemoveSelected()]]
      : [['Remove from this timeline bar', ()=>{ pushUndo(); box.items=box.items.filter(i=>i.uid!==t.uid); TLSEL.delete(tlKey(box.id,t.uid)); markDirty(); render(); }]]),
    ...others.map(b=>{
      // acts on every selected item (when the clicked one is part of the selection); copies keep their colour and bar/callout look
      const add=picked.filter(p=>!onBox(b,p.it.uid)), allOn=!add.length;
      const label = allOn ? `Remove ${many?picked.length+' selected ':''}from “${b.name}”` : `Also show ${many?add.length+' selected ':''}on “${b.name}”`;
      return [label, ()=>{ pushUndo();
        if(allOn){ const gone=new Set(picked.map(p=>p.it.uid)); b.items=b.items.filter(i=>!gone.has(i.uid)); }
        else for(const p of add) b.items.push(copyTlItem(p.it));
        markDirty(); render(); }];
    }),
    ...others.map(b=>[`Move ${many?picked.length+' selected ':''}to “${b.name}”`, ()=>{ pushUndo();
      for(const p of picked){ p.box.items=p.box.items.filter(i=>i.uid!==p.it.uid); if(!onBox(b,p.it.uid)) b.items.push(copyTlItem(p.it)); }
      TLSEL.clear(); markDirty(); render(); }]),
    '-',
    ['Task Information…', ()=>openInfo(t)],
    ['Go to Task', ()=>scrollToTask(t)],
    '-', ...boxItems,
  ]);
});
/** Add a colour picked with the custom picker to this file's timeline colours (kept to the 24 most recent). */
function addTlColour(c){ if(!c) return; c=c.toLowerCase(); const l=(S.tl.colours||[]).filter(x=>x!==c); l.push(c); S.tl.colours=l.slice(-24); }
/** A timeline item for another bar: same task, colour and bar/callout look; its row is chosen afresh on that bar. */
function copyTlItem(i){ const o={uid:i.uid, callout:!!i.callout}; if(i.color) o.color=i.color; return o; }
function addBox(){
  pushUndo(); ensureBox();
  // start with the same dates as the existing timeline: the active bar, else the first bar with fixed dates
  const like=[activeBox(), ...S.tl.boxes].find(x=>x && (x.from!=null || x.to!=null));
  const b={id:newBoxId(), name:`Timeline ${S.tl.boxes.length+1}`, from:like?like.from:null, to:like?like.to:null, items:[]};
  S.tl.boxes.push(b); S.tl.active=b.id; if(S.view==='gantt') setView('split',false); markDirty(); render(); openBoxDlg(b.id, true);
}
function moveBox(box,d){ pushUndo(); const i=S.tl.boxes.indexOf(box); S.tl.boxes.splice(i,1); S.tl.boxes.splice(i+d,0,box); markDirty(); render(); }
function delBox(box){
  if(S.tl.boxes.length<2) return;
  if(box.items.length && !confirm(`Delete the timeline bar “${box.name}”? Its ${box.items.length} item(s) will be removed from the timeline (the tasks themselves are kept).`)) return;
  pushUndo(); S.tl.boxes=S.tl.boxes.filter(b=>b!==box); if(S.tl.active===box.id) S.tl.active=S.tl.boxes[0].id; markDirty(); render();
}
let dlgBox=null, dlgBoxNew=false;
function openBoxDlg(id, isNew=false){
  ensureBox(); const box=S.tl.boxes.find(b=>b.id===id)||activeBox(); dlgBox=box; dlgBoxNew=isNew;
  const [lo,hi]=projectSpan();
  $('#tbName').value=box.name; $('#tbFrom').value=box.from!=null?isoDate(box.from):''; $('#tbTo').value=box.to!=null?isoDate(box.to):'';
  $('#tbFrom').placeholder=isoDate(lo); $('#tbTo').placeholder=isoDate(hi);
  $('#tbDel').style.visibility = S.tl.boxes.length>1 ? 'visible':'hidden';
  $('#tlDlg').showModal(); $('#tbName').select();
}
$('#tlDlg').addEventListener('close',()=>{
  const box=dlgBox; dlgBox=null; const rv=$('#tlDlg').returnValue;
  if(!box) return;
  if(rv==='delete'){ delBox(box); return; }
  if(rv!=='ok') return;
  const from=fromInput($('#tbFrom').value), to=fromInput($('#tbTo').value);
  if(from!=null && to!=null && to<from){ toast('The finish date must be after the start date.'); return; }
  if(!dlgBoxNew) pushUndo();
  box.name=$('#tbName').value.trim()||box.name; box.from=from; box.to=to;
  markDirty(); render();
});
$('#bTlNew').onclick=addBox;
/* ---------- divider between timeline and Gantt ---------- */
(function(){
  const sp=$('#tlSplit'), root=document.documentElement; let y0=0, h0=0;
  const setH=h=>{ if(h==null){ root.style.removeProperty('--tlh'); root.style.removeProperty('--tlmax'); } else { root.style.setProperty('--tlh', h+'px'); root.style.setProperty('--tlmax', 'none'); } };
  try{ const h=+localStorage.getItem('mppweb-tlh'); if(h>0) setH(h); }catch(e){}
  sp.addEventListener('pointerdown',e=>{ y0=e.clientY; h0=$('#tlPane').getBoundingClientRect().height; sp.setPointerCapture(e.pointerId); e.preventDefault(); });
  sp.addEventListener('pointermove',e=>{ if(!sp.hasPointerCapture(e.pointerId)) return;
    const h=Math.max(50, Math.min(window.innerHeight-200, h0+e.clientY-y0)); setH(Math.round(h)); });
  sp.addEventListener('pointerup',()=>{ try{ localStorage.setItem('mppweb-tlh', parseInt(getComputedStyle(root).getPropertyValue('--tlh'))||''); }catch(e){} renderTimeline(); });
  sp.addEventListener('dblclick',()=>{ setH(null); try{ localStorage.removeItem('mppweb-tlh'); }catch(e){} renderTimeline(); });
})();
/* ---------- instant hover label on timeline items ---------- */
$('#tlSvgWrap').addEventListener('pointermove',e=>{
  if(tlDrag) return;
  const g=e.target.closest('g[data-uid]'); if(!g){ hideTip(); return; }
  const t=IX.byUid.get(+g.dataset.uid); if(!t) return;
  const ms=isMs(t)||t.milestone;
  showTip(e, `<b>${esc(t.name)}</b><br>${ms?`Milestone · ${fmtD(t.s)}`:`${fmtD(t.s)} → ${fmtD(t.f)} · ${fmtDur(t)}<br>${Math.round(t.pct)}% complete`}`);
});
$('#tlSvgWrap').addEventListener('pointerleave',()=>{ if(!tlDrag) hideTip(); });
$('#bTlReset').onclick=()=>{ TLVIEW.clear(); renderTimeline(); };
$('#bTlSet').onclick=()=>openBoxDlg(activeBox()&&activeBox().id);
$('#tlTarget').onchange=e=>setActiveBox(e.target.value);
window.addEventListener('resize',()=>{ clearTimeout(window._rt); window._rt=setTimeout(renderTimeline,80); });

/* ---------- context menu ---------- */
function showCtx(e, items){
  const m=$('#ctx'); m.innerHTML='';
  for(const it of items){
    if(it==='-'){ m.appendChild(document.createElement('hr')); continue; }
    if(it && it.swatches){
      const d=document.createElement('div'); d.className='ctxsw';
      const ex=it.extra && it.extra.colours && it.extra.colours.length ? it.extra : null;
      d.innerHTML=`<div class="ctxlbl">${esc(it.label)}</div><div class="sw">${['',...it.swatches].map(c=>c?`<button style="background:${c}" class="${it.current===c?'on':''}" data-c="${c}" title="${c}"></button>`:`<button class="txt ${!it.current?'on':''}" data-c="">Auto</button>`).join('')}<input type="color" value="${it.current||'#cfe1f7'}" title="Pick any colour — it's added to this file's colours"></div>`
        + (ex?`<div class="ctxlbl2">${esc(ex.label)}</div><div class="sw">${ex.colours.map(c=>`<button style="background:${c}" class="${it.current===c?'on':''}" data-c="${c}" title="${c}"></button>`).join('')}</div>`:'');
      d.querySelectorAll('button').forEach(b=>b.onclick=()=>{ hideCtx(); it.pick(b.dataset.c||null, false); });
      d.querySelector('input').addEventListener('change',e=>{ hideCtx(); it.pick(e.target.value, true); });
      m.appendChild(d); continue;
    }
    const b=document.createElement('button'); b.innerHTML=`<span>${esc(it[0])}</span>${it[2]?`<kbd>${it[2]}</kbd>`:''}`;
    b.onclick=()=>{ hideCtx(); it[1](); }; m.appendChild(b);
  }
  m.style.display='block';
  const r=m.getBoundingClientRect();
  m.style.left=Math.min(e.clientX, window.innerWidth-r.width-8)+'px';
  m.style.top=Math.min(e.clientY, window.innerHeight-r.height-8)+'px';
}
function hideCtx(){ $('#ctx').style.display='none'; }
document.addEventListener('mousedown',e=>{ if(!e.target.closest('#ctx')) hideCtx(); });
function rowMenu(e){
  const row=e.target.closest('[data-uid]'); if(!row || !S.loaded) return;
  e.preventDefault();
  const uid=+row.dataset.uid; if(!S.sel.has(uid)){ S.sel=new Set([uid]); S.anchor=uid; paintSel(); }
  const sel=selectedTasks(); const t=sel[0];
  const clickDay = e.target.closest('#ganttBody') ? dayAtEvent(e) : null;   // right-clicked on the chart: split where you clicked
  const allTl = sel.every(x=>onBox(activeBox(),x.uid)); const tlName = S.tl.boxes.length>1 ? ` (“${activeBox().name}”)` : '';
  showCtx(e,[
    ['Task Information…', ()=>openInfo(t), 'Shift+F2'],
    ['Insert Task', ()=>addTask({}), 'Ctrl+Enter'],
    ['Insert Milestone', ()=>addTask({milestone:true})],
    ...(sel.length===1 && !isSum(t) && !isMs(t) ? [[t.splits?'Split Task Again…':'Split Task', ()=>splitTask(t, clickDay)]] : []),
    ...(sel.some(x=>x.splits) ? [[sel.length>1?'Remove Splits':'Remove Split', ()=>removeSplits(sel)]] : []),
    ['Delete Task', delTasks, 'Del'],
    '-',
    [cellMode()?'Copy Cells':'Copy', ()=>copyTasks(), 'Ctrl+C'],
    ['Copy with Column Headers', ()=>copyTasks(true)],
    ...(cellMode()?[['Copy Tasks', ()=>copyTasks(false,true)]]:[]),
    ...(CLIP&&CLIP.length?[[`Paste ${CLIP.length} Task${CLIP.length>1?'s':''}`, ()=>pasteTasks(), 'Ctrl+V']]:[]),
    ['Duplicate', duplicateTasks],
    '-',
    ['Indent', indent, 'Alt+Shift+→'], ['Outdent', outdent, 'Alt+Shift+←'],
    ['Move Up', ()=>moveRows(-1), 'Alt+Shift+↑'], ['Move Down', ()=>moveRows(1), 'Alt+Shift+↓'],
    ...(sel.length>1?[['Link Tasks', linkTasks]]:[]),
    ['Unlink Tasks', unlinkTasks],
    '-',
    [(allTl?'Remove from Timeline':'Add to Timeline')+tlName, toggleTimeline],
    ['Format…', ()=>openFmt(false)],
    ['Copy Format', ()=>copyFormat(false), 'Ctrl+Alt+C'],
    ...(copiedFmt ? [['Paste Format', ()=>pasteFormat(), 'Ctrl+Alt+V']] : []),
    ['Mark on Track (as of status date)', markOnTrack],
    [t.manual?'Auto Schedule':'Manually Schedule', ()=>{ pushUndo(); for(const x of sel) x.manual=!t.manual; reschedule(sel.map(x=>x.uid)); markDirty(); render(); }],
    [isMs(t)?'Convert to 1-day Task':'Mark as Milestone', toggleMilestone],
  ]);
}
$('#gridBody').addEventListener('contextmenu',rowMenu);
$('#ganttBody').addEventListener('contextmenu',rowMenu);

/* =========================================================================
   COMMANDS
   ========================================================================= */
const selectedTasks = () => S.tasks.filter(t=>S.sel.has(t.uid));
function addTask({atEnd=false, milestone=false, edit=true}={}){
  if(!S.loaded) newProject('Untitled project');
  pushUndo();
  const sel=selectedTasks(); const ref=sel[0];
  let pos=S.tasks.length, level=1, start=S.projStart;
  if(ref && !atEnd){
    pos=IX.idx.get(ref.uid); level=ref.level; start=ref.s;   // above the selected row, as in Microsoft Project
  } else if(S.tasks.length){ const last=S.tasks[S.tasks.length-1]; level=last.level; start=last.s; }
  const t={uid:S.nextUid++, name:milestone?'New milestone':'New task', level, s:wDate(wCeil(start)), f:wDate(wCeil(start)), atEnd:false, dur:milestone?0:1,
    pct:0, manual:false, milestone, ctype:0, cdate:null, notes:'', preds:[], res:[], collapsed:false, isNew:true};
  if(milestone){ ensureBox(); activeBox().items.push({uid:t.uid, callout:false}); }
  S.tasks.splice(pos,0,t);
  reschedule([t.uid]);
  S.sel=new Set([t.uid]); S.anchor=t.uid; markDirty(); render();
  const r=visible.indexOf(t); const b=$('#ganttBody'); if(r*RH > b.scrollTop+b.clientHeight-RH*2) b.scrollTop=r*RH-b.clientHeight/2;
  if(edit) setTimeout(()=>startEdit(t.uid,'name'),0);
}
function delTasks(){
  const sel=selectedTasks(); if(!sel.length) return;
  pushUndo();
  const kill=new Set(); for(const t of sel){ kill.add(t.uid); descendants(t).forEach(d=>kill.add(d.uid)); }
  const affected=new Set();
  for(const t of S.tasks){ const before=t.preds.length; t.preds=t.preds.filter(p=>!kill.has(p.uid)); if(t.preds.length!==before) affected.add(t.uid); }
  const firstIdx=Math.min(...[...kill].map(u=>IX.idx.get(u)));
  S.tasks=S.tasks.filter(t=>!kill.has(t.uid));
  S.sel.clear(); const nx=S.tasks[Math.min(firstIdx,S.tasks.length-1)]; if(nx){ S.sel.add(nx.uid); S.anchor=nx.uid; }
  reschedule([...affected].filter(u=>!kill.has(u)));
  markDirty(); render();
}
/* ---------- copy / paste tasks ----------
   ⌘C copies the selected tasks (with any subtasks of selected summaries) twice over: as tasks for ⌘V here,
   and as tab-separated rows of the visible columns for Excel, email, etc. ⌘V pastes copies as NEW tasks
   above the selected row (as Microsoft Project does); links between the copied tasks are kept. */
let CLIP=null;
function copyBlock(){
  const sel=selectedTasks(); if(!sel.length) return [];
  const keep=new Set(); for(const t of sel){ keep.add(t.uid); descendants(t).forEach(d=>keep.add(d.uid)); }
  return S.tasks.filter(t=>keep.has(t.uid) && !t.external);
}
function rowsText(tasks, headers){
  const cols=COLS.filter(c=>c.k!=='ind'), div=document.createElement('div'), lines=[];
  if(headers) lines.push(cols.map(c=>c.k==='id'?'ID':(COLDEF[c.k].t||COLDEF[c.k].label||c.k)).join('\t'));
  for(const t of tasks){ const i=IX.idx.get(t.uid);
    lines.push(cols.map(c=>{ div.innerHTML=cellHTML(t,c,i); return div.textContent.replace(/\s+/g,' ').trim(); }).join('\t')); }
  return lines.join('\n');
}
function copyText(text){
  const ta=document.createElement('textarea'); ta.value=text; ta.style.cssText='position:fixed;left:-9999px;top:0;opacity:0';
  document.body.appendChild(ta); ta.select(); let ok=false; try{ ok=document.execCommand('copy'); }catch(e){} ta.remove();
  if(!ok && navigator.clipboard) navigator.clipboard.writeText(text).catch(()=>{});
}
function copyTasks(headers=false, asTasks=false){
  if(cellMode() && !asTasks){   // just the selected cells, as text (for Excel etc.)
    const cells=selCells(), keys=new Set(cells.map(c=>c.t.uid+'|'+c.k));
    const ks=DATA_COLS().filter(k=>cells.some(c=>c.k===k)), rows=selectedTasks(), lines=[], div=document.createElement('div');
    if(headers) lines.push(ks.map(k=>COLDEF[k].t||k).join('\t'));
    for(const t of rows){ const i=IX.idx.get(t.uid);
      lines.push(ks.map(k=>{ if(!keys.has(t.uid+'|'+k)) return ''; div.innerHTML=cellHTML(t,{...COLDEF[k],k},i); return div.textContent.replace(/\s+/g,' ').trim(); }).join('\t')); }
    copyText(lines.join('\n'));
    toast(`Copied ${cells.length} cell${cells.length>1?'s':''} — use Copy Tasks (right-click) to copy the tasks themselves`); return;
  }
  const tasks=copyBlock(); if(!tasks.length){ toast('Select one or more tasks first.'); return; }
  CLIP=structuredClone(tasks);
  copyText(rowsText(tasks, headers));
  toast(`Copied ${tasks.length} task${tasks.length>1?'s':''} — Ctrl+V pastes them as new tasks; the rows also paste into Excel or an email`, 5000);
}
function pasteTasks(where='above'){
  if(!CLIP || !CLIP.length){ toast('Copy some tasks first (Ctrl+C).'); return; }
  pushUndo();
  const sel=selectedTasks(); let pos=S.tasks.length, level=1;
  if(sel.length && where==='below'){ const last=sel[sel.length-1], ds=descendants(last), end=ds.length?ds[ds.length-1]:last; pos=IX.idx.get(end.uid)+1; level=sel[0].level; }
  else if(sel.length){ pos=IX.idx.get(sel[0].uid); level=sel[0].level; }
  const minL=Math.min(...CLIP.map(t=>t.level)), map=new Map();
  const copies=CLIP.map(t=>{ const c=structuredClone(t); map.set(t.uid, S.nextUid); c.uid=S.nextUid++; return c; });
  for(const c of copies){
    c.level=c.level-minL+level; c.isNew=true; c.collapsed=false; delete c.orig;
    // keep only links between the copied tasks, pointed at the copies
    c.preds=c.preds.filter(p=>map.has(p.uid) && !p.ext).map(p=>{ const q={...p, uid:map.get(p.uid)}; delete q.rawKey; return q; });
  }
  S.tasks.splice(pos,0,...copies); rebuildIndex();
  reschedule(copies.map(c=>c.uid));
  S.sel=new Set(copies.map(c=>c.uid)); S.anchor=copies[0].uid; markDirty(); render();
  toast(`Pasted ${copies.length} new task${copies.length>1?'s':''} — Ctrl+Z to undo`);
}
function duplicateTasks(){ copyTasks(); if(CLIP) pasteTasks('below'); }
/* ---------- move rows (change the task order) ----------
   A summary always moves with its subtasks. Up/down swaps with the neighbouring task or group in the same parent;
   dragging by the ID number can drop anywhere, taking the level of the row it's dropped in front of. */
function selectedBlocks(){
  const sel=new Set(S.sel), out=[];
  for(const t of S.tasks){ if(!sel.has(t.uid) || ancestors(t).some(a=>sel.has(a.uid))) continue; out.push([t, ...descendants(t)]); }
  return out;
}
function moveRows(dir){
  const blocks=selectedBlocks(); if(!blocks.length) return;
  pushUndo(); let moved=0;
  for(const block of dir<0 ? blocks : blocks.slice().reverse()){
    rebuildIndex();
    const head=block[0], lvl=head.level, i=IX.idx.get(head.uid), end=i+block.length-1;
    if(dir<0){
      // previous sibling: nearest earlier task at the same level, with no parent boundary in between
      let j=i-1; while(j>=0 && S.tasks[j].level>lvl) j--;
      if(j<0 || S.tasks[j].level<lvl) continue;
      S.tasks.splice(i, block.length); S.tasks.splice(j, 0, ...block); moved++;
    } else {
      const n=S.tasks[end+1]; if(!n || n.level<lvl) continue;   // last in its parent
      const nb=[n, ...descendants(n)];
      S.tasks.splice(i, block.length); S.tasks.splice(i+nb.length, 0, ...block); moved++;
    }
  }
  if(!moved){ undoStack.pop(); toast(dir<0?'Already at the top of its group — outdent it to move it further.':'Already at the bottom of its group — outdent it to move it further.'); return; }
  rebuildIndex(); markDirty(); render();
}
function moveRowsTo(target){   // target: task to drop in front of, or null for the end
  const blocks=selectedBlocks(); if(!blocks.length) return;
  const moving=new Set(blocks.flat().map(t=>t.uid));
  if(target && moving.has(target.uid)) return;
  pushUndo();
  const rest=S.tasks.filter(t=>!moving.has(t.uid));
  const pos=target ? rest.indexOf(target) : rest.length;
  const lvl=target ? target.level : (rest.length ? rest[rest.length-1].level : 1);
  const ins=[]; for(const b of blocks){ const d=lvl-b[0].level; for(const t of b) ins.push(t); for(const t of b) t.level+=d; }
  rest.splice(pos, 0, ...ins); S.tasks=rest;
  rebuildIndex(); dropInvalidLinks(); reschedule(ins.map(t=>t.uid)); markDirty(); render();
}
function dropInvalidLinks(){ rebuildIndex(); let n=0; for(const t of S.tasks){ const b=t.preds.length; t.preds=t.preds.filter(p=>linkAllowed(IX.byUid.get(p.uid),t)); n+=b-t.preds.length; } if(n) toast(`Removed ${n} link${n>1?'s':''} between a summary task and its own subtask.`); }
function indent(){
  const sel=selectedTasks(); if(!sel.length) return; pushUndo();
  const moved=new Set();
  for(const t of sel){
    if(moved.has(t.uid)) continue;
    const i=IX.idx.get(t.uid); if(i===0) continue;
    const prev=S.tasks[i-1]; if(t.level>prev.level) continue;
    const ds=descendants(t); t.level++; moved.add(t.uid); for(const d of ds){ d.level++; moved.add(d.uid); }
    rebuildIndex();
  }
  dropInvalidLinks(); reschedule(sel.map(t=>t.uid)); markDirty(); render();
}
function outdent(){
  const sel=selectedTasks(); if(!sel.length) return; pushUndo();
  const moved=new Set();
  for(const t of sel){
    if(moved.has(t.uid) || t.level<=1) continue;
    const ds=descendants(t); t.level--; moved.add(t.uid); for(const d of ds){ d.level--; moved.add(d.uid); }
    rebuildIndex();
  }
  dropInvalidLinks(); reschedule(sel.map(t=>t.uid)); markDirty(); render();
}
function linkTasks(){
  const sel=selectedTasks(); if(sel.length<2) return; pushUndo();
  for(let i=1;i<sel.length;i++){ const a=sel[i-1], b=sel[i];
    if(!b.preds.some(p=>p.uid===a.uid) && !createsCycle(b,[...b.preds,{uid:a.uid,type:1,lag:0,unit:'d'}])) b.preds.push({uid:a.uid,type:1,lag:0,unit:'d'}); rebuildIndex(); }
  reschedule(sel.map(t=>t.uid)); markDirty(); render();
}
function unlinkTasks(){
  const sel=selectedTasks(); if(!sel.length) return; pushUndo();
  const ids=new Set(sel.map(t=>t.uid)); const touched=new Set();
  if(sel.length===1){ const t=sel[0]; if(t.preds.length) touched.add(t.uid); t.preds=[];
    for(const x of S.tasks){ const n=x.preds.length; x.preds=x.preds.filter(p=>p.uid!==t.uid); if(x.preds.length!==n) touched.add(x.uid); } }
  else for(const x of sel){ const n=x.preds.length; x.preds=x.preds.filter(p=>!ids.has(p.uid)); if(x.preds.length!==n) touched.add(x.uid); }
  reschedule([...touched]); markDirty(); render();
}
function toggleMilestone(){
  const sel=selectedTasks().filter(t=>!isSum(t)); if(!sel.length){ addTask({milestone:true}); return; }
  pushUndo(); const make=!isMs(sel[0]);
  for(const t of sel){ t.dur = make?0:1; t.milestone=make; }
  reschedule(sel.map(t=>t.uid)); markDirty(); render();
}
function toggleTimeline(){
  const sel=selectedTasks(); if(!sel.length) return; ensureBox(); pushUndo();
  const box=activeBox(); const on=!sel.every(t=>onBox(box,t.uid));
  for(const t of sel){ if(on){ if(!onBox(box,t.uid)) box.items.push({uid:t.uid, callout:false}); } else box.items=box.items.filter(i=>i.uid!==t.uid); }
  if(S.view==='gantt') setView('split',false); markDirty(); render();
}
function appMeta(){
  const live=new Set(S.tasks.map(t=>t.uid)); const fmt={};
  for(const t of S.tasks) if(t.fmt) fmt[t.uid]=t.fmt;
  return { v:2, active:Math.max(0,S.tl.boxes.findIndex(b=>b.id===S.tl.active)),
    boxes:S.tl.boxes.map(b=>({name:b.name, from:b.from!=null?isoDate(b.from):null, to:b.to!=null?isoDate(b.to):null, items:b.items.filter(i=>live.has(i.uid)).map(i=>{ const a=[i.uid, i.callout?1:0]; if(i.lane!=null||i.color) a.push(i.lane??null, i.color||null); return a; })})), fmt,
    cols:S.cols.map(c=>{ const o={k:c.k, w:Math.round(c.w)}; if(c.hidden) o.hidden=1; return o; }),
    mspView:S.mspView||null,
    splits:Object.fromEntries(S.tasks.filter(t=>t.splits&&t.splits.length).map(t=>[t.uid, t.splits.map(p=>[p.at,p.gap])])),
    tlColours:(S.tl.colours||[]),
    ui: viewState() };
}
/** how the file was being looked at: collapsed summaries, view, zoom, scroll, overlays */
function viewState(){
  const gb=$('#ganttBody');
  return { collapsed:S.tasks.filter(t=>t.collapsed).map(t=>t.uid), view:S.view, px:Math.round(S.px*1000)/1000,
           left: gb && G.px ? isoDate(Math.round(gb.scrollLeft/G.px + G.start)) : null,
           crit:!!S.showCrit, pline:!!S.showPLine };
}
function saveTimelinePrefs(){
  if(!S.title) return;
  try{ localStorage.setItem('mppweb-meta:'+S.title, JSON.stringify(appMeta())); }catch(e){}
}

/* ---------- Task Information dialog ---------- */
let dlgTask=null;
function openInfo(t){
  if(!t) return;
  if(t.external){ toast('This is an external task from another project — it’s read-only here.'); return; }
  dlgTask=t;
  const sum=isSum(t);
  $('#fName').value=t.name; $('#fDur').value=fmtDur(t); $('#fPct').value=Math.round(t.pct);
  $('#fStart').value=isoDate(t.s); $('#fFinish').value=isoDate(t.f);
  ['#fDur','#fPct','#fStart','#fFinish','#fMs'].forEach(s=>$(s).disabled=sum);
  $('#fMode').value=t.manual?'manual':'auto'; $('#fCType').value=String(t.ctype); $('#fCDate').value=t.cdate!=null?isoDate(t.cdate):'';
  $('#fRes').value=t.res.map(resName).join(', '); $('#fMs').checked=isMs(t)||t.milestone;
  $('#fCal').innerHTML=`<option value="">Project calendar (${esc(calName(PROJCAL)||'Standard')})</option>`+CALS.filter(c=>c.isBase).map(c=>`<option value="${c.uid}">${esc(c.name)}</option>`).join('');
  $('#fCal').value = hasCal(t.cal) ? String(t.cal) : '';
  ensureBox(); const it=onBox(activeBox(),t.uid); $('#fTl').checked=!!it; $('#fCall').checked=!!(it&&it.callout); $('#fTlName').textContent='“'+activeBox().name+'”';
  $('#fNotes').value=t.notes||'';
  const tb=$('#fPreds'); tb.innerHTML='';
  for(const p of t.preds) addPredRow(p);
  $('#dlg').showModal(); $('#fName').focus();
}
function addPredRow(p={uid:null,type:1,lag:0,unit:'d'}){
  const tr=document.createElement('tr');
  const P=p.uid!=null?IX.byUid.get(p.uid):null;
  tr._orig=p;
  if(p.uid!=null && !P){   // cross-project link with no local copy of the task: show read-only, keep as-is
    tr.className='extrow';
    tr.innerHTML=`<td style="color:#7d5cc4">ext.</td><td style="color:var(--ink2)">${esc(p.extName||'Task in another project')}</td><td style="color:var(--ink2)">${LINKNAME[p.type]||''}</td><td style="color:var(--ink2)">${esc(lagText(p)||'0d')}</td><td><button type="button" class="btn link" title="Remove link">✕</button></td>`;
    tr.querySelector('button').onclick=()=>tr.remove(); $('#fPreds').appendChild(tr); return;
  }
  tr.innerHTML=`<td><input class="pid" type="number" min="1" value="${P?IX.idx.get(P.uid)+1:''}"></td><td class="pname" style="color:var(--ink2)">${P?esc(P.name):''}</td>
    <td><select class="ptype">${[1,3,0,2].map(k=>`<option value="${k}" ${k===p.type?'selected':''}>${LINKNAME[k]}</option>`).join('')}</select></td>
    <td><input class="plag" value="${esc((lagText(p)||'0d').replace(/^\+/,''))}" title="e.g. 2d, -1d, 3ed (elapsed), 50%"></td><td><button type="button" class="btn link" title="Remove">✕</button></td>`;
  tr.querySelector('.pid').addEventListener('input',e=>{ const x=S.tasks[+e.target.value-1]; tr.querySelector('.pname').textContent=x?x.name:'—'; });
  tr.querySelector('button').onclick=()=>tr.remove();
  $('#fPreds').appendChild(tr);
}
$('#fAddPred').onclick=()=>addPredRow();
$('#dlg').addEventListener('close',()=>{
  const t=dlgTask; dlgTask=null;
  if($('#dlg').returnValue!=='ok' || !t) return;
  let preds=[];
  for(const tr of $('#fPreds').querySelectorAll('tr')){
    if(tr.classList.contains('extrow')){ preds.push(tr._orig); continue; }
    const x=S.tasks[+tr.querySelector('.pid').value-1]; if(!x || x.uid===t.uid) continue;
    const lm=tr.querySelector('.plag').value.trim().toUpperCase().match(/^([+-])?\s*(\d+(?:\.\d+)?)\s*([A-Z%]*)$/);
    const {lag,unit} = lm ? parseLag(lm[1]||'+', lm[2], lm[3]) : {lag:0,unit:'d'};
    preds.push({uid:x.uid, type:+tr.querySelector('.ptype').value, lag, unit});
  }
  preds=carryLinks(preds.filter(p=>!p.rawKey || IX.byUid.has(p.uid)), t.preds).concat(preds.filter(p=>p.rawKey && !IX.byUid.has(p.uid)));
  if(createsCycle(t,preds)){ toast('Those predecessors would create a circular dependency — links not changed.'); preds.length=0; preds.push(...t.preds); }
  pushUndo();
  const sum=isSum(t);
  t.name=$('#fName').value.trim()||t.name;
  t.notes=$('#fNotes').value;
  { const box=activeBox(); box.items=box.items.filter(i=>i.uid!==t.uid); if($('#fTl').checked) box.items.push({uid:t.uid, callout:$('#fCall').checked}); }
  t.manual=$('#fMode').value==='manual';
  t.cal = $('#fCal').value==='' ? null : +$('#fCal').value;
  t.res=resolveResources($('#fRes').value); refreshResList();
  t.preds=preds;
  t.ctype=+$('#fCType').value; t.cdate=fromInput($('#fCDate').value);
  if(t.ctype>1 && t.cdate==null) t.cdate=t.s;
  if(t.ctype<=1) t.cdate=null;
  if(!sum){
    const wantMs=$('#fMs').checked;
    const r=parseDur($('#fDur').value); if(r!=null){ t.dur=r.d; t.elapsed=r.e && r.d>0; }
    if(wantMs){ t.dur=0; t.milestone=true; } else if(t.dur===0){ t.dur=1; t.milestone=false; }
    t.pct=Math.max(0,Math.min(100,parseFloat($('#fPct').value)||0));
    const ns=fromInput($('#fStart').value), nf=fromInput($('#fFinish').value);
    if(ns!=null && ns!==t.s){ place(t, ns, false); if(!t.manual && t.ctype<=1){ t.ctype=4; t.cdate=t.s; } }
    else if(nf!=null && nf!==t.f && !isMs(t)){ t.dur = t.elapsed ? Math.max(1, nf-t.s+1) : Math.max(1, calOf(t).between(t.s,nf)); }
  }
  reschedule([t.uid]); markDirty(); render();
});
function refreshResList(){ $('#resList').innerHTML=S.resources.map(r=>`<option value="${esc(r.name)}">`).join(''); }

