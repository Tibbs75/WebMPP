/* =========================================================================
   OPEN / NEW
   ========================================================================= */
let engine={mpp:false, checked:false, error:null};
async function checkEngine(){
  const st=$('#stEngine'), w=$('#wEngine');
  const verEl=$('#stVersion'); if(verEl){ verEl.textContent=`v${DEV_BUILD}`; verEl.title=DEV_NOTES; }
  st.innerHTML=`<span class="dot"></span>Loading .mpp engine…`;
  const res = await initWasmEngine();
  engine = { ...res, serverVersion: APP_VERSION, checked: true };
  if(engine.mpp){
    st.innerHTML=`<span class="dot ok"></span>.mpp support ready`;
    st.title='100% local in-browser WebAssembly .mpp engine — your files never leave your device';
    w.innerHTML='';
  } else {
    st.innerHTML=`<span class="dot warn"></span>.mpp support off — XML only`;
    st.title=engine.error||'';
    w.innerHTML=`<b>.mpp WebAssembly engine unavailable</b> — you can still open and save Project XML (.xml) files locally. ${esc(engine.error||'')}`;
  }
}
async function openFile(file){
  if(!file) return;
  if(S.dirty && !confirm('You have unsaved changes. Open another file anyway?')) return;
  busy(true, `Opening ${file.name}…`);
  try{
    let text, origMppBuf = null;
    if(/\.xml$/i.test(file.name)){ text=await file.text(); }
    else {
      if(!engine.checked) await checkEngine();
      if(!engine.mpp){ throw new Error(`Cannot open ${file.name.split('.').pop().toUpperCase()} files because the local WebAssembly .mpp engine isn't active. (${engine.error||'engine unavailable'})`); }
      const buf = await file.arrayBuffer();
      if(/\.mpp$/i.test(file.name)) origMppBuf = new Uint8Array(buf);
      text = await wasmConvertMpp(file.name, buf);
    }
    loadXMLText(text, file.name);
    S.origMppBuf = origMppBuf;
    S.origMppB64 = null;
  }catch(e){ console.error(e); toast(e.message, 8000); }
  finally{ busy(false); }
}
function loadXMLText(text, fileName){
  const st=parseMSPDI(text, fileName);
  const fileCols=st.fileCols; delete st.fileCols;
  Object.assign(S, st, {sel:new Set(), anchor:null, dirty:false, loaded:true});
  if(fileCols) useFileCols(fileCols.list, fileCols.imported);
  undoStack.length=0; redoStack.length=0;
  rebuildIndex();
  refreshResList();
  $('#welcome').classList.add('hidden');
  if(S.tasks[0]){ S.sel.add(S.tasks[0].uid); S.anchor=S.tasks[0].uid; }
  const ui=st.ui;
  if(ui){   // reopen the file the way it was saved
    if(['split','timeline','gantt'].includes(ui.view)) S.view=ui.view;
    if(ui.px>0) S.px=Math.max(0.15, Math.min(80, +ui.px));
    if(typeof ui.crit==='boolean') S.showCrit=ui.crit;
    if(typeof ui.pline==='boolean') S.showPLine=ui.pline;
  }
  delete S.ui;
  TLVIEW.clear();
  fitGridToFinish();
  render(); updateZoomUI();
  const td=todayDn(); let lo=Infinity,hi=-Infinity; for(const t of S.tasks){lo=Math.min(lo,t.s);hi=Math.max(hi,t.f);}
  const left = ui && fromInput(ui.left);
  if(left!=null){ const gb=$('#ganttBody'); gb.scrollLeft=Math.max(0,gx(left)); $('#ganttHead').scrollLeft=gb.scrollLeft; }
  else scrollToDay(td>=lo && td<=hi ? td-7 : lo);
}
function newProject(title){
  const start=wDateSafe(todayDn());
  loadXMLText(blankXML(title||'New project', start), '');
  S.fileName=''; S.title=title||'New project'; S.origMppBuf=null; S.origMppB64=null;
  S.tasks.length=0; S.tl={boxes:[], active:null}; ensureBox(); render();
}
function wDateSafe(n){ installCals([], -1, n); return wDate(wCeil(n)); }
async function openSample(){
  busy(true,'Opening sample…');
  try{
    const r=await fetch('samples/Mobile-App-Launch.xml'); if(!r.ok) throw new Error('Sample not found');
    loadXMLText(await r.text(), 'Mobile App Launch.xml');
  }catch(e){ toast('Could not load the sample: '+e.message); }
  finally{ busy(false); }
}
function busy(on,msg){ $('#busy').classList.toggle('on',on); if(msg) $('#busyMsg').textContent=msg; }
function toast(msg,ms=3500){ const t=$('#toast'); t.textContent=msg; t.style.display='block'; clearTimeout(t._h); t._h=setTimeout(()=>t.style.display='none',ms); }

/* =========================================================================
   WIRING
   ========================================================================= */
$('#bOpen').onclick=$('#wOpen').onclick=()=>$('#fileIn').click();
$('#fileIn').onchange=e=>{ const f=e.target.files[0]; e.target.value=''; openFile(f); };
$('#wSample').onclick=openSample;
$('#wNew').onclick=()=>{ newProject('New project'); addTask({edit:true}); };
$('#bNew').onclick=()=>{ if(S.dirty && !confirm('Discard unsaved changes and start a new project?')) return; newProject('New project'); addTask({edit:true}); };
$('#bSave').onclick=save;
$('#bSaveMenu').onclick=()=>{
  if(!S.loaded){ toast('Open a project first.'); return; }
  const r=$('#saveSplit').getBoundingClientRect();
  const M = IS_MAC ? '⌘' : 'Ctrl+';
  showCtx({clientX:r.left, clientY:r.bottom+4},[
    ['Save as .mpp', ()=>saveMpp(), M+'S'],
    ['Save as Project XML…', ()=>saveXml(), (IS_MAC?'⇧⌘':'Ctrl+Shift+')+'S'],
    '-',
    ['Export as PDF…', ()=>exportPdfWeb(), M+'P'],
    ['Export Cells as CSV…', ()=>exportCSV()],
    '-',
    ['Project Title…', ()=>openTitleDlg()],
  ]);
};
$('#bUndo').onclick=undo; $('#bRedo').onclick=redo;
$('#bAdd').onclick=()=>addTask({});
$('#bMs').onclick=()=>{ const sel=selectedTasks(); if(sel.length===1 && !isSum(sel[0]) && sel[0].name!=='') toggleMilestone(); else addTask({milestone:true}); };
$('#bDel').onclick=delTasks; $('#bIn').onclick=indent; $('#bOut').onclick=outdent;
$('#bLink').onclick=linkTasks; $('#bUnlink').onclick=unlinkTasks;
$('#bInfo').onclick=()=>openInfo(selectedTasks()[0]);
$('#bFmt').onclick=()=>openFmt(false);
$('#bFill').onclick=()=>quickFill(fillColour);
$('#bFillMenu').onclick=()=>openFillMenu();
$('#bPaint').onclick=()=>{ if(!S.loaded){ toast('Open a project first.'); return; } if(paintMode) setPaintMode(false); else copyFormat(true); };
setFillColour(fillColour);
$('#bTlAdd').onclick=toggleTimeline;
function setView(v, doRender=true){
  S.view=v; try{ localStorage.setItem('mppweb-view', v); }catch(e){}
  if(doRender) render(); else renderTimeline();
}
$('#bTl').onclick=()=>{ setView({split:'timeline', timeline:'gantt', gantt:'split'}[S.view]||'split'); toast({split:'Split view', timeline:'Timeline only', gantt:'Gantt only'}[S.view], 1200); };
try{ const v=localStorage.getItem('mppweb-view'); if(['split','timeline','gantt'].includes(v)) S.view=v; }catch(e){}
try{ S.showCrit = localStorage.getItem('mppweb-crit')==='1'; }catch(e){}
$('#bCrit').onclick=()=>{ S.showCrit=!S.showCrit; try{ localStorage.setItem('mppweb-crit', S.showCrit?'1':''); }catch(e){} render();
  if(S.showCrit && IX.crit){ const n=S.tasks.filter(t=>!isSum(t)&&IX.crit.has(t.uid)).length; toast(n?`${n} task${n>1?'s':''} on the critical path (shown in red).`:'No critical tasks — every remaining task has slack.', 3500); } };
$('#bTheme').onclick=()=>{ const r=$('#bTheme').getBoundingClientRect();
  showCtx({clientX:r.left, clientY:r.bottom+4}, [['System' ,'system'],['Light','light'],['Dark','dark']].map(([l,v])=>[(themePref===v?'✓  ':'     ')+l+(v==='system'?' (follow system)':''), ()=>setTheme(v)])); };
$('#bTlPng').onclick=exportTimelinePNG;
$('#zoom').onchange=e=>{ const l=ZLEVELS[+e.target.value]; if(l) setZoom(l.px); };
$('#bZoomIn').onclick=()=>zoomStep(1); $('#bZoomOut').onclick=()=>zoomStep(-1); $('#bFit').onclick=zoomFit;
(function(){ let pend=null, raf=0;
  $('#ganttBody').addEventListener('wheel',e=>{
    if(!(e.ctrlKey||e.metaKey)) return;              // trackpad pinch arrives as ctrl+wheel on a Mac
    e.preventDefault();
    const f=Math.max(0.8, Math.min(1.25, Math.exp(-e.deltaY*(e.ctrlKey&&!e.metaKey?0.012:0.0025))));
    pend={px:(pend?pend.px:S.px)*f, x:e.clientX};
    if(!raf) raf=requestAnimationFrame(()=>{ raf=0; const p=pend; pend=null; setZoom(p.px,p.x); });
  },{passive:false});
  $('#ganttHead').addEventListener('wheel',e=>{ if(e.ctrlKey||e.metaKey){ e.preventDefault(); setZoom(S.px*Math.max(0.8,Math.min(1.25,Math.exp(-e.deltaY*0.0025))), e.clientX); } },{passive:false});
})();
// pinch / ⌘-scroll on the timeline: zoom ALL timeline bars together (same zoom factor, and the same position under the cursor stays fixed in each)
(function(){ let pend=null, raf=0;
  $('#tlSvgWrap').addEventListener('wheel',e=>{
    if(!(e.ctrlKey||e.metaKey)) return;
    e.preventDefault();
    const svg=e.currentTarget.querySelector('svg'); if(!svg||!S.tasks.length) return;
    const f=Math.exp(e.deltaY*(e.ctrlKey&&!e.metaKey?0.012:0.0025));          // >1 zooms out
    pend={f:(pend?pend.f:1)*f, cx:e.clientX};
    if(!raf) raf=requestAnimationFrame(()=>{ raf=0; const p=pend; pend=null; if(p) zoomTimeline(p.f,p.cx); });
  },{passive:false});
  // two-finger horizontal swipe on a zoomed timeline slides the visible dates
  let panPend=null, panRaf=0;
  $('#tlSvgWrap').addEventListener('wheel',e=>{
    if(e.ctrlKey||e.metaKey||!TLVIEW.size) return;
    if(Math.abs(e.deltaX)<=Math.abs(e.deltaY)) return;     // leave vertical scrolling alone
    e.preventDefault();
    panPend={dx:(panPend?panPend.dx:0)+e.deltaX};
    if(!panRaf) panRaf=requestAnimationFrame(()=>{ panRaf=0; const p=panPend; panPend=null; if(p) panTimeline(p.dx); });
  },{passive:false});
  // slide every bar by the same share of its own visible range
  function panTimeline(dx){
    const svg=$('#tlSvgWrap svg'); if(!svg) return;
    const r=svg.getBoundingClientRect(); if(!r.width) return;
    const GUT=92, share=dx*(TLW/r.width)/(TLW-2*GUT);
    const [plo,phi]=projectSpan(); let changed=false;
    for(const box of S.tl.boxes){
      const [lo,hi]=viewRange(box), span=hi+1-lo, pad=span/2;
      const a=Math.round(Math.max(plo-pad,Math.min(phi+1+pad-span,lo+share*span)));
      if(a===lo) continue;
      TLVIEW.set(box.id,[a,a+span-1]); changed=true;
    }
    if(changed) renderTimeline();
  }
  // zoom every bar by the same factor, keeping the point under the cursor fixed (as a share of each bar's width)
  function zoomTimeline(f,clientX){
    const svg=$('#tlSvgWrap svg'); if(!svg) return;
    const r=svg.getBoundingClientRect(); if(!r.width) return;
    const GUT=92, L=GUT, R=TLW-GUT;
    const x=Math.max(L,Math.min(R,(clientX-r.left)*TLW/r.width)), frac=(x-L)/(R-L);
    const [plo,phi]=projectSpan(), maxSpan=Math.max(30,(phi+1-plo)*4); let changed=false;
    for(const box of S.tl.boxes){
      const [lo,hi]=viewRange(box), span=Math.max(1,hi+1-lo);
      const anchor=lo+frac*span, ns=Math.max(3,Math.min(maxSpan,span*f));
      const a=Math.round(anchor-frac*ns), b=Math.max(a,Math.round(a+ns)-1);
      if(a===lo&&b===hi) continue;
      TLVIEW.set(box.id,[a,b]); changed=true;
    }
    if(changed) renderTimeline();
  }
})();
$('#bColDone').onclick=()=>{
  if(!S.loaded) return; rebuildIndex(); let n=0;
  for(const t of S.tasks) if(isSum(t) && t.pct>=100 && !t.collapsed){ t.collapsed=true; n++; }
  render(); toast(n ? `Collapsed ${n} completed summary task${n>1?'s':''}.` : 'No completed summary tasks to collapse.');
};
$('#bExpAll').onclick=()=>{ for(const t of S.tasks) t.collapsed=false; render(); };
$('#bToday').onclick=()=>scrollToDay(todayDn()-3);
$('#bScrollTask').onclick=()=>scrollToTask(selectedTasks()[0]);

document.addEventListener('keydown',e=>{
  const typing = e.target.closest('input,textarea,select,dialog');
  const mod=e.metaKey||e.ctrlKey;
  if(mod && e.key.toLowerCase()==='s'){ e.preventDefault(); e.shiftKey ? saveXml() : save(); return; }
  if(mod && e.key.toLowerCase()==='o'){ e.preventDefault(); $('#fileIn').click(); return; }
  if(mod && e.key.toLowerCase()==='p'){ e.preventDefault(); exportPdfWeb(); return; }
  if(typing) return;
  if(mod && e.key.toLowerCase()==='z'){ e.preventDefault(); e.shiftKey?redo():undo(); return; }
  if(mod && e.key.toLowerCase()==='y'){ e.preventDefault(); redo(); return; }
  if(!S.loaded) return;
  if(tlFocus){
    if(mod && e.key.toLowerCase()==='a'){ e.preventDefault(); tlSelectAll(); return; }
    if(e.key==='Delete'||e.key==='Backspace'){ e.preventDefault(); tlRemoveSelected(); return; }   // timeline only, never the task
    if(e.key==='Escape'){ TLSEL.clear(); paintTlSel(); return; }
  }
  if(mod && e.altKey && e.key.toLowerCase()==='c' && S.sel.size){ e.preventDefault(); copyFormat(false); return; }
  if(mod && e.altKey && e.key.toLowerCase()==='v' && copiedFmt){ e.preventDefault(); pasteFormat(); return; }
  if(mod && e.key.toLowerCase()==='c' && S.sel.size){ e.preventDefault(); copyTasks(); return; }
  if(mod && e.key.toLowerCase()==='v' && CLIP){ e.preventDefault(); pasteTasks(); return; }
  if(mod && e.key==='Enter'){ e.preventDefault(); addTask({}); return; }
  if(e.key==='Insert'){ e.preventDefault(); addTask({}); return; }
  if((e.key==='Delete'||e.key==='Backspace') && S.sel.size){
    e.preventDefault();
    if(cellMode()){ if(S.cells.size===1){ const c=editCell(selectedTasks()[0]); if(c.editable) startEdit(c.t.uid, c.k, ''); } return; }   // a cell: clear and edit it, never delete the task
    delTasks(); return;
  }
  if(e.altKey && e.shiftKey && e.key==='ArrowRight'){ e.preventDefault(); indent(); return; }
  if(e.altKey && e.shiftKey && e.key==='ArrowLeft'){ e.preventDefault(); outdent(); return; }
  if(e.altKey && e.shiftKey && (e.key==='ArrowUp'||e.key==='ArrowDown')){ e.preventDefault(); if(S.sel.size) moveRows(e.key==='ArrowUp'?-1:1); return; }
  if(e.key==='F2' && S.sel.size){ e.preventDefault(); const t=selectedTasks()[0]; e.shiftKey?openInfo(t):startEdit(t.uid,editCell(t).k); return; }
  if(e.key==='Enter' && S.sel.size){ e.preventDefault(); const t=selectedTasks()[0]; startEdit(t.uid,editCell(t).k); return; }
  // typing a character with a single cell selected starts editing it (replacing its contents)
  if(!mod && !e.altKey && e.key.length===1 && S.sel.size===1 && (!cellMode() || S.cells.size===1)){
    const c=editCell(selectedTasks()[0]); if(c.editable){ e.preventDefault(); startEdit(c.t.uid, c.k, e.key); return; }
  }
  if(e.key==='ArrowDown'||e.key==='ArrowUp'){
    e.preventDefault(); const cur=selectedTasks().pop(); let i=cur?visible.indexOf(cur):-1;
    i = e.key==='ArrowDown' ? Math.min(visible.length-1,i+1) : Math.max(0,i-1);
    if(visible[i]){ select(visible[i].uid, e.shiftKey?{shiftKey:true}:null); const b=$('#ganttBody'); if(i*RH<b.scrollTop) b.scrollTop=i*RH; if((i+1)*RH>b.scrollTop+b.clientHeight) b.scrollTop=(i+1)*RH-b.clientHeight; }
  }
});
window.addEventListener('beforeunload',e=>{ if(S.dirty){ e.preventDefault(); e.returnValue=''; } });
// drag & drop
let dragDepth=0;
window.addEventListener('dragenter',e=>{ if([...e.dataTransfer.types].includes('Files')){ dragDepth++; $('#dropHint').classList.add('on'); } });
window.addEventListener('dragleave',()=>{ if(--dragDepth<=0){ dragDepth=0; $('#dropHint').classList.remove('on'); } });
window.addEventListener('dragover',e=>e.preventDefault());
window.addEventListener('drop',e=>{ e.preventDefault(); dragDepth=0; $('#dropHint').classList.remove('on'); const f=e.dataTransfer.files[0]; if(f) openFile(f); });

installCals([], -1, todayDn());
loadCols(); updateZoomUI();
rebuildIndex(); render(); checkEngine();
if('serviceWorker' in navigator && (location.protocol==='https:' || location.hostname==='localhost')){
  navigator.serviceWorker.register('sw.js').catch(()=>{});
}
