/* =========================================================================
   PARSE PROJECT XML (MSPDI)/* =========================================================================
   PARSE PROJECT XML (MSPDI)
   ========================================================================= */
const kids = (el,name) => el ? [...el.children].filter(c => c.localName===name) : [];
const kid  = (el,name) => el ? [...el.children].find(c => c.localName===name) || null : null;
const txt  = (el,name) => { const k=kid(el,name); return k ? k.textContent.trim() : ''; };

function parseMSPDI(text, fileName){
  const xml = new DOMParser().parseFromString(text, 'application/xml');
  if(xml.querySelector('parsererror') || !xml.documentElement || xml.documentElement.localName!=='Project')
    throw new Error('This XML file is not a Microsoft Project XML file.');
  const root = xml.documentElement;
  const st = {};
  st.xml = xml; st.fileName = fileName;
  st.title = txt(root,'Title') || txt(root,'Name').replace(/\.(xml|mpp)$/i,'') || fileName.replace(/\.[^.]+$/,'');
  st.mpd = +txt(root,'MinutesPerDay') || 480;
  st.mpw = +txt(root,'MinutesPerWeek') || st.mpd*5;
  st.dpm = +txt(root,'DaysPerMonth') || 20;
  const tm = s => { const m=/^(\d{2}):(\d{2})/.exec(s||''); return m ? (+m[1])*60 + (+m[2]) : null; };
  st.dayStart = tm(txt(root,'DefaultStartTime')) ?? 480;
  st.dayFinish = tm(txt(root,'DefaultFinishTime')) ?? 1020;
  const ps = parseDT(txt(root,'StartDate'));

  // ---- calendars ----
  st.cals = kids(kid(root,'Calendars'),'Calendar').map(parseCalendar);
  st.projCal = txt(root,'CalendarUID')==='' ? -1 : +txt(root,'CalendarUID');

  // ---- resources ----
  st.resources = kids(kid(root,'Resources'),'Resource')
    .filter(r => +txt(r,'UID')>0 && txt(r,'Name') && txt(r,'IsNull')!=='1')
    .map(r => ({uid:+txt(r,'UID'), name:txt(r,'Name')}));

  // ---- assignments ----
  st.origAsg = new Map();
  for(const a of kids(kid(root,'Assignments'),'Assignment')){
    const tu=+txt(a,'TaskUID'), ru=+txt(a,'ResourceUID');
    if(!(ru>0)) continue;
    if(!st.origAsg.has(tu)) st.origAsg.set(tu,[]);
    st.origAsg.get(tu).push({res:ru, units:txt(a,'Units')||'1'});
  }

  // ---- tasks ----
  const tEls = kids(kid(root,'Tasks'),'Task');
  const mpd = st.mpd;
  const durDays = s => { const d=parseIsoDur(s); if(!d) return 0; return d.days + d.minutes/mpd + d.mo*st.dpm + d.y*st.dpm*12; };
  let minS = Infinity;
  const raw = [];
  for(const el of tEls){
    const uid = +txt(el,'UID');
    if(uid===0 || txt(el,'IsNull')==='1') continue;
    const s = parseDT(txt(el,'Start')), f = parseDT(txt(el,'Finish'));
    if(!s || !f) continue;
    let dfmt=+txt(el,'DurationFormat')||7; if(dfmt>=35) dfmt-=32;
    const elapsed=[4,6,8,10,12].includes(dfmt);
    const dur = Math.round((elapsed ? (d=>d?d.days+d.minutes/1440+d.mo*30+d.y*365:0)(parseIsoDur(txt(el,'Duration'))) : durDays(txt(el,'Duration')))*1000)/1000;
    const tcal = txt(el,'CalendarUID')==='' ? null : +txt(el,'CalendarUID');
    const t = {
      uid, name: txt(el,'Name'), level: Math.max(1, +txt(el,'OutlineLevel') || 1),
      _s:s, _f:f, dur,
      pct: +txt(el,'PercentComplete') || 0,
      manual: txt(el,'Manual')==='1',
      milestone: txt(el,'Milestone')==='1' || dur===0,
      ctype: +txt(el,'ConstraintType') || 0,
      cdate: (parseDT(txt(el,'ConstraintDate'))||{}).d ?? null,
      notes: txt(el,'Notes'),
      preds: kids(el,'PredecessorLink').map(p => linkFromXml(p, mpd)).filter(p => p.uid!==uid && (p.uid>0 || p.ext)),
      external: txt(el,'ExternalTask')==='1',
      elapsed: elapsed && dur>0, cal: tcal!=null && tcal>=0 ? tcal : null,
      res: (st.origAsg.get(uid)||[]).map(a=>a.res),
      collapsed:false, isNew:false,
    };
    if(t.milestone && dur>0 && txt(el,'Milestone')==='1') t.milestone = true;
    minS = Math.min(minS, s.d);
    raw.push(t);
  }
  st.projStart = ps ? ps.d : (isFinite(minS) ? minS : todayDn());
  st.statusDate = (parseDT(txt(root,'StatusDate'))||{}).d ?? null;
  st.origStatusDate = st.statusDate;
  st.projCal = installCals(st.cals, st.projCal, st.projStart);

  // convert start/finish (date + time) into working-day positions
  for(const t of raw){
    const s=t._s, f=t._f, C=calOf(t);
    if(t.dur===0 || (t.milestone && s.d===f.d && s.min===f.min)){
      t.atEnd = s.min >= 720;
      t.s = t.f = t.atEnd ? C.wDate(C.wFloor(s.d)) : C.wDate(C.wCeil(s.d));
      if(t.dur===0) t.milestone = true;
    } else if(t.elapsed){
      t.atEnd = s.min >= st.dayFinish;
      t.s = s.d;
      t.f = (f.min <= st.dayStart && f.d > s.d) ? f.d - 1 : f.d; if(t.f < t.s) t.f = t.s;
    } else {
      t.atEnd = false;
      let sd = s.d; if(s.min >= st.dayFinish) sd = sd + 1;
      let fd = f.d; if(f.min <= st.dayStart && f.d > s.d) fd = fd - 1;
      t.s = C.wDate(C.wCeil(sd)); t.f = C.wDate(C.wFloor(fd)); if(t.f < t.s) t.f = t.s;
    }
    delete t._s; delete t._f;
    t.orig = snapOrig(t);
  }
  // a cross-project link only points at a local task when that task is the external (ghost) copy
  { const byU=new Map(raw.map(t=>[t.uid,t])); let xn=0;
    for(const t of raw) for(const p of t.preds) if(p.ext){ const L=byU.get(p.uid); if(!L || !L.external) p.uid=-(1000000 + (++xn)); } }
  st.tasks = raw;
  st.nextUid = Math.max(0, ...tEls.map(e=>+txt(e,'UID')||0)) + 1;
  st.nextResUid = Math.max(0, ...kids(kid(root,'Resources'),'Resource').map(e=>+txt(e,'UID')||0)) + 1;

  // ---- app metadata (timeline bars, formatting): XML comment written by this app, else localStorage, else defaults ----
  let meta=null, src=null;
  for(const n of root.childNodes){
    if(n.nodeType!==8) continue; const d=n.data.trim();
    if(d.startsWith('mppweb:')){ try{ meta=JSON.parse(d.slice(7)); }catch(e){} }
    if(d.startsWith('mppweb-src:')){ try{ src=JSON.parse(d.slice(11)); }catch(e){} }
  }
  const metaInFile = !!meta;
  if(!meta){ try{ meta=JSON.parse(localStorage.getItem('mppweb-meta:'+st.title)||'null') || JSON.parse(localStorage.getItem('mppweb-tl:'+st.title)||'null'); }catch(e){} }
  const live=new Set(raw.map(t=>t.uid));
  st.ui = (meta && meta.ui) || null;
  if(st.ui && Array.isArray(st.ui.collapsed)){ const c=new Set(st.ui.collapsed); for(const t of raw) if(c.has(t.uid)) t.collapsed=true; }
  st.tl = { boxes:[], active:null };
  const projTl = src && Array.isArray(src.tlbars) && src.tlbars.some(b=>(b.items||[]).length);   // Project's own Timeline view, read from the .mpp
  if(meta && meta.v===2 && Array.isArray(meta.boxes) && meta.boxes.length && (metaInFile || !projTl)){
    for(const b of meta.boxes) st.tl.boxes.push({ id:newBoxId(), name:b.name||'Timeline', from:fromInput(b.from), to:fromInput(b.to),
      items:(b.items||[]).filter(i=>live.has(i[0])).map(i=>{ const o={uid:i[0], callout:!!i[1]}; if(i[2]!=null) o.lane=i[2]; if(i[3]) o.color=i[3]; return o; }) });
    st.tl.active = (st.tl.boxes[meta.active||0]||st.tl.boxes[0]).id;
  } else if(projTl){
    for(const b of src.tlbars) st.tl.boxes.push({ id:newBoxId(), name:b.name||'Timeline', from:fromInput(b.from), to:fromInput(b.to),
      items:(b.items||[]).filter(i=>live.has(i[0])).map(i=>{ const o={uid:i[0], callout:!!i[1]}; if(i[2]!=null) o.lane=i[2]; if(i[3]) o.color=i[3]; return o; }) });
    st.tl.active = st.tl.boxes[0].id;
  } else {
    let items;
    if(meta && (meta.timeline||meta.callouts)){                               // version-1 files
      const co=new Set(meta.callouts||[]); items=(meta.timeline||[]).filter(u=>live.has(u)).map(u=>({uid:u, callout:co.has(u)}));
    } else if(src && Array.isArray(src.timeline) && src.timeline.length){   // "Display on Timeline" read from the .mpp
      items=src.timeline.filter(u=>live.has(u)).map(u=>({uid:u, callout:false}));
    } else {                                                                // default: top-level phases + milestones
      const hasKids = new Set(); raw.forEach((t,i)=>{ if(raw[i+1] && raw[i+1].level>t.level) hasKids.add(t.uid); });
      items = raw.filter(t=>(t.level===1 && hasKids.has(t.uid)) || (t.milestone && t.level<=3)).map(t=>({uid:t.uid, callout:false}));
      if(!items.length) items = raw.slice(0,8).map(t=>({uid:t.uid, callout:false}));
    }
    const b={id:newBoxId(), name:'Timeline', from:null, to:null, items}; st.tl.boxes.push(b); st.tl.active=b.id;
  }
  // the file's own timeline colours (shown under the standard swatches): saved list, else the imported items' colours
  st.tl.colours = (metaInFile && meta.v===2 && Array.isArray(meta.tlColours)) ? meta.tlColours.filter(c=>/^#[0-9a-f]{6}$/i.test(c))
    : [...new Set(st.tl.boxes.flatMap(b=>b.items.map(i=>i.color)).filter(Boolean).map(c=>c.toLowerCase()))];
  // formatting and column layout: saved by this app in the file, else read from the .mpp, else this browser's cache
  const fileMeta = metaInFile && meta.v===2 ? meta : null, cache = !metaInFile && meta && meta.v===2 ? meta : null;
  const fmtSrc = fileMeta ? fileMeta.fmt : (src && src.fmt) ? src.fmt : cache ? cache.fmt : null;
  const byUid = new Map(raw.map(t=>[t.uid,t]));
  for(const [u,f] of Object.entries(fmtSrc||{})){ const t=byUid.get(+u); if(t) t.fmt=structuredClone(f); }
  // split tasks: pauses saved by this app, or the parts Project has stored (read as [startISO, endISO] pairs)
  if(fileMeta || (!(src && src.splits) && cache)){
    for(const [u,list] of Object.entries((fileMeta||cache).splits||{})){ const t=byUid.get(+u); if(t) t.splits=list.map(([at,gap])=>({at,gap})); }
  } else if(src && src.splits){
    for(const [u,parts] of Object.entries(src.splits)){ const t=byUid.get(+u); if(!t) continue;
      const p=pausesFromParts(t, parts.map(([a,b])=>[fromInput(a),fromInput(b)])); if(p) t.splits=p; }
  }
  st.mspView = (fileMeta && fileMeta.mspView) || (src && src.view) || (cache && cache.mspView) || null;   // Project view the formatting belongs to
  if(fileMeta && Array.isArray(fileMeta.cols)) st.fileCols = {list:fileMeta.cols, imported:false};     // layout saved by this app
  else if(src && Array.isArray(src.cols)) st.fileCols = {list:src.cols, imported:true};             // layout read from the .mpp
  return st;
}
function snapOrig(t){ return { s:t.s, f:t.f, dur:t.dur, pct:t.pct, res:[...t.res].sort().join(','), atEnd:t.atEnd, ctype:t.ctype, cdate:t.cdate }; }

/* =========================================================================
   INDEX (hierarchy) + SCHEDULING
   ========================================================================= */
function rebuildIndex(){
  const byUid=new Map(), idx=new Map(), parent=new Map(), children=new Map(), summary=new Set(), stack=[];
  const T=S.tasks;
  // normalise outline levels
  for(let i=0;i<T.length;i++){
    const prev = i ? T[i-1].level : 0;
    if(T[i].level > prev+1) T[i].level = prev+1;
    if(T[i].level < 1) T[i].level = 1;
  }
  T.forEach((t,i)=>{
    byUid.set(t.uid,t); idx.set(t.uid,i);
    while(stack.length && stack[stack.length-1].level >= t.level) stack.pop();
    const p = stack.length ? stack[stack.length-1] : null;
    parent.set(t.uid, p ? p.uid : null);
    if(p){ summary.add(p.uid); if(!children.has(p.uid)) children.set(p.uid,[]); children.get(p.uid).push(t.uid); }
    stack.push(t);
  });
  const succ=new Map();
  for(const t of T) for(const p of t.preds){ if(!succ.has(p.uid)) succ.set(p.uid,[]); succ.get(p.uid).push(t.uid); }
  const wbs=new Map(), ctr=[];
  for(const t of T){ ctr.length=t.level; ctr[t.level-1]=(ctr[t.level-1]||0)+1; for(let k=0;k<t.level-1;k++) if(!ctr[k]) ctr[k]=1; wbs.set(t.uid, ctr.join('.')); }
  IX = {byUid, idx, parent, children, summary, succ, wbs};
  // a task that stops being a summary gets back the duration it had before it became one
  for(const t of T){ if(summary.has(t.uid)){ if(t.ownDur===undefined) t.ownDur=t.dur; } else if(t.ownDur!==undefined){ t.dur=t.ownDur; delete t.ownDur; pendingRestore.push(t.uid); } }
}
const isSum = t => IX.summary.has(t.uid);
const isMs  = t => !isSum(t) && (t.dur===0);
function ancestors(t){ const a=[]; let p=IX.parent.get(t.uid); while(p!=null){ a.push(IX.byUid.get(p)); p=IX.parent.get(p); } return a; }
function isAncestor(a,b){ let p=IX.parent.get(b.uid); while(p!=null){ if(p===a.uid) return true; p=IX.parent.get(p); } return false; }
const linkAllowed = (P,t) => P && P!==t && !isAncestor(P,t) && !isAncestor(t,P);
function descendants(t){ const out=[]; const i=IX.idx.get(t.uid); for(let j=i+1;j<S.tasks.length && S.tasks[j].level>t.level;j++) out.push(S.tasks[j]); return out; }

// boundaries in calendar days: a task occupies [startB, endB)
const startB = t => (isMs(t) || t.elapsed) && t.atEnd ? t.s+1 : t.s;
const endB   = t => isMs(t) ? startB(t) : t.f+1;
// positions in working-day space of a calendar (project calendar by default)
const startPt = (t, C=PCAL) => C.wCeil(startB(t));
const endPt   = (t, C=PCAL) => C.wCeil(endB(t));
/* ---------- split tasks ----------
   A split task is one task whose work pauses and resumes later. t.splits = [{at, gap}]: after `at` working days
   of work the task pauses for `gap` working days (so Finish moves later by the gaps; Duration stays the same). */
const gapTotal = t => t.splits ? t.splits.reduce((a,p)=>a+p.gap,0) : 0;
function normSplits(t){
  if(!t.splits) return;
  const n=Math.ceil(t.dur - 1e-9);
  if(t.elapsed || n<2){ delete t.splits; return; }
  const out=[];
  for(const p of t.splits.filter(p=>p.gap>=1 && p.at>=1 && p.at<n).sort((a,b)=>a.at-b.at)) if(!out.length || out[out.length-1].at!==p.at) out.push({at:p.at, gap:Math.round(p.gap)});
  if(out.length) t.splits=out; else delete t.splits;
}
/** Pauses {at,gap} from the parts Project has stored for a task ([startDay,endDay] pairs). Parts that touch, or are
 *  only a lunch break apart, are one part. Returns null if the parts don't add up to the task's own dates. */
function pausesFromParts(t, parts){
  if(t.elapsed || t.dur<2 || parts.length<2 || parts.some(p=>p[0]==null||p[1]==null)) return null;
  const C=calOf(t), w=parts.map(([a,b])=>[C.wCeil(a),C.wFloor(b)]).filter(x=>x[1]>=x[0]), merged=[];
  for(const x of w){ const last=merged[merged.length-1]; if(last && x[0]<=last[1]+1) last[1]=Math.max(last[1],x[1]); else merged.push(x.slice()); }
  if(merged.length<2) return null;
  const out=[]; let at=0;
  for(let k=0;k<merged.length-1;k++){ at+=merged[k][1]-merged[k][0]+1; out.push({at, gap:merged[k+1][0]-merged[k][1]-1}); }
  const save=t.splits; t.splits=out; normSplits(t);
  const ok = t.splits && t.splits.length===out.length && (sg=>sg[sg.length-1][1])(splitSegments(t))===t.f;   // must reproduce the file's own finish
  const res=ok?t.splits:null; if(save) t.splits=save; else delete t.splits; return res;
}
/** The parts of a task as [startDay, endDay] pairs (one pair if it isn't split). */
function splitSegments(t){
  normSplits(t);
  if(!t.splits) return [[t.s,t.f]];
  const C=calOf(t), n=Math.ceil(t.dur - 1e-9); let pos=C.wCeil(t.s), done=0; const out=[];
  for(const p of t.splits){ const len=p.at-done; out.push([C.wDate(pos), C.wDate(pos+len-1)]); pos+=len+p.gap; done=p.at; }
  out.push([C.wDate(pos), C.wDate(pos+(n-done)-1)]);
  return out;
}
/** Put a task at a start day: snapped to its calendar's working time, or exact for elapsed durations */
function place(t, day, atEnd){
  normSplits(t);
  const C=calOf(t), n=Math.ceil(t.dur - 1e-9);
  if(n<=0){
    // a milestone that follows a finish sits at the end of that day — unless that day isn't a
    // working day (e.g. after an elapsed task ending on a Sunday): then it moves on, never back
    if(atEnd && C.isWork(day-1)){ t.atEnd=true; t.s=t.f=day-1; }
    else { t.atEnd=false; t.s=t.f=C.wDate(C.wCeil(day)); }
  }
  else if(t.elapsed){
    // edays: every calendar day counts; after an FS predecessor finishing at 17:00, MS Project starts immediately at 17:00 on that same day
    if(atEnd){ t.atEnd=true; t.s=day-1; t.f=day-1+n; }
    else { t.atEnd=false; t.s=day; t.f=day+n-1; }
  }
  else { t.atEnd=false; const w=C.wCeil(day); t.s=C.wDate(w); t.f=C.wDate(w+n-1+gapTotal(t)); }
}
/** Work out a task's dates from its predecessors / constraints (forward pass for one task). */
function scheduleTask(t){
  const C=calOf(t);
  normSplits(t);
  const n = Math.max(0, Math.ceil(t.dur - 1e-9)), span = n + gapTotal(t);   // span: working days from start to finish, pauses included
  const ms = n===0;
  if(t.external){ return; }
  if(t.manual || (t.pct>0 && !ms)){ place(t, startB(t), t.atEnd); return; }
  const shiftW = (day,k) => k ? C.wDate(C.wCeil(day)+k) : day;                 // move by k working days
  const fromFinish = endDay => ms ? endDay : t.elapsed ? endDay-n : C.wDate(C.wCeil(endDay)-span);
  let es=null, atEnd=false;
  const links=[...t.preds]; for(const a of ancestors(t)) links.push(...a.preds);
  for(const L of links){
    const P=IX.byUid.get(L.uid); if(!linkAllowed(P,t)) continue;
    const fromEnd = L.type===1 || L.type===0, toEnd = L.type===0 || L.type===2;
    const base = fromEnd ? endB(P) : startB(P);
    let d;
    if(L.unit==='ed') d = base + Math.round(L.lag||0);                          // elapsed lag: calendar days
    else if(L.unit==='%') d = shiftW(base, Math.round(Math.max(0,P.dur)*(L.lag||0)/100));
    else d = shiftW(base, Math.round(L.lag||0));
    const need = toEnd ? fromFinish(d) : d;
    const predEndsAtEod = fromEnd && (!isMs(P) || P.atEnd);
    if(es===null || need>es || (need===es && fromEnd)){ es=need; atEnd=fromEnd && (ms || (t.elapsed && predEndsAtEod)); }
  }
  if(t.cdate!=null){
    const cs=t.cdate, cf=fromFinish(t.cdate+1);
    if(t.ctype===4 && (es===null || cs>es)){ es=cs; atEnd=false; }
    if(t.ctype===2){ es=cs; atEnd=false; }
    if(t.ctype===6 && (es===null || cf>es)){ es=cf; atEnd=ms; }
    if(t.ctype===3){ es=cf; atEnd=ms; }
  }
  if(es===null){ es = startB(t); atEnd = t.atEnd; }
  place(t, es, atEnd);
}
function rollup(t){
  const ch = (IX.children.get(t.uid)||[]).map(u=>IX.byUid.get(u));
  if(!ch.length) return;
  const s=Math.min(...ch.map(c=>c.s)), f=Math.max(...ch.map(c=>c.f));
  t.s=s; t.f=f; t.atEnd=false;
  const allMs = ch.every(c=>isMs(c) || (isSum(c) && c.dur===0));
  t.dur = allMs && s===f ? 0 : Math.max(1, workDaysBetween(s,f));
  let w=0, done=0; for(const c of ch){ const d=Math.max(c.dur, isMs(c)?0.0001:0); w+=d; done+=d*c.pct; }
  t.pct = ch.every(c=>c.pct>=100) ? 100 : (w ? Math.min(99, Math.round(done/w)) : 0);
}
function rollupAll(){ for(let i=S.tasks.length-1;i>=0;i--){ const t=S.tasks[i]; if(isSum(t)) rollup(t); } }
/** Re-schedule the given tasks and everything downstream of them. */
function reschedule(seeds){
  rebuildIndex();
  seeds=[...seeds, ...pendingRestore]; pendingRestore=[];
  const q=[...seeds], seedSet=new Set(seeds); let guard=0;
  while(q.length && guard++ < 20000){
    const uid=q.shift(); const t=IX.byUid.get(uid); if(!t) continue;
    if(isSum(t)){ for(const c of IX.children.get(uid)||[]) q.push(c); continue; }
    const os=t.s, of=t.f, oa=t.atEnd;
    scheduleTask(t);
    const changed = t.s!==os || t.f!==of || t.atEnd!==oa || seedSet.delete(uid);
    if(!changed) continue;
    for(const s of IX.succ.get(uid)||[]) q.push(s);
    for(const a of ancestors(t)){
      const as=a.s, af=a.f; rollup(a);
      if(a.s!==as || a.f!==af) for(const s of IX.succ.get(a.uid)||[]) q.push(s);
    }
  }
  if(guard>=20000) toast('Scheduling stopped early — check for circular links.');
  rollupAll();
}

/* =========================================================================
   UNDO / CHANGE TRACKING
   ========================================================================= */
function snapshot(){ return structuredClone({tasks:S.tasks, resources:S.resources, nextUid:S.nextUid, nextResUid:S.nextResUid, title:S.title, tl:S.tl, statusDate:S.statusDate, cals:S.cals, projCal:S.projCal}); }
function pushUndo(){ undoStack.push(snapshot()); if(undoStack.length>150) undoStack.shift(); redoStack.length=0; }
function restore(sn){ Object.assign(S, sn); installCals(S.cals, S.projCal, S.projStart); markDirty(); rebuildIndex(); render(); }
function undo(){ if(!undoStack.length) return; redoStack.push(snapshot()); restore(undoStack.pop()); }
function redo(){ if(!redoStack.length) return; undoStack.push(snapshot()); restore(redoStack.pop()); }
function markDirty(){ S.dirty=true; updateStatus(); saveTimelinePrefs(); }

