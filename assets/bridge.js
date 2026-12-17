/* ---------- WebMPP In-Browser WebAssembly Engine & File Save / Export Bridge ----------
   All .mpp reading and writing runs 100% locally inside a Web Worker (xml2mpp.wasm).
   Zero files are ever uploaded to any server. */
const NATIVE = false;
const NATIVE_MPP = false;
const NATIVE_READER = false;

let _wasmWorker = null;
let _wasmReqId = 0;
const _wasmWait = new Map();
let _wasmInitPromise = null;

function _ensureWasmWorker(){
  if(_wasmWorker) return _wasmWorker;
  _wasmWorker = new Worker('assets/wasm-worker.js');
  _wasmWorker.onmessage = (ev) => {
    const m = ev.data || {};
    const cb = _wasmWait.get(m.id);
    if(!cb) return;
    _wasmWait.delete(m.id);
    if(m.type === 'ready') cb.res({ mpp: true, wasm: true, loadMs: m.loadMs || 0 });
    else if(m.ok) cb.res(m);
    else cb.rej(new Error(m.error || 'WebAssembly .mpp engine error'));
  };
  _wasmWorker.onerror = (err) => {
    console.error('WebMPP WASM worker error:', err);
    const detail = err && err.message
      ? `${err.message}${err.lineno ? ` (line ${err.lineno})` : ''}`
      : 'WebAssembly worker failed to load';
    for(const cb of _wasmWait.values()) cb.rej(new Error(detail));
    _wasmWait.clear();
    _wasmWorker = null;
    _wasmInitPromise = null;
  };
  return _wasmWorker;
}

function initWasmEngine(){
  if(_wasmInitPromise) return _wasmInitPromise;
  _wasmInitPromise = new Promise((res) => {
    if(typeof Worker === 'undefined' || typeof WebAssembly === 'undefined'){
      res({ mpp: false, wasm: false, error: 'Browser does not support WebAssembly Workers' });
      return;
    }
    if(location.protocol === 'file:'){
      res({ mpp: false, wasm: false, error: 'Open WebMPP over http(s):// to enable local .mpp WebAssembly support' });
      return;
    }
    try{
      const w = _ensureWasmWorker();
      const id = ++_wasmReqId;
      _wasmWait.set(id, {
        res,
        rej: (err) => res({ mpp: false, wasm: false, error: err.message || String(err) })
      });
      w.postMessage({ id, type: 'init' });
    }catch(e){
      res({ mpp: false, wasm: false, error: e.message || String(e) });
    }
  });
  return _wasmInitPromise;
}

function wasmConvertMpp(name, arrayBuffer){
  return new Promise((res, rej) => {
    const w = _ensureWasmWorker();
    const id = ++_wasmReqId;
    _wasmWait.set(id, { res: m => res(m.xml), rej });
    // Copy so the caller can retain the original template bytes cleanly
    const copy = arrayBuffer.slice(0);
    w.postMessage({ id, type: 'read', name, data: copy }, [copy]);
  });
}

function wasmSaveMpp(xml, stylesJson, templateBuf){
  return new Promise((res, rej) => {
    const w = _ensureWasmWorker();
    const id = ++_wasmReqId;
    _wasmWait.set(id, { res: m => res(new Uint8Array(m.data)), rej });
    let tplCopy = null;
    const transfers = [];
    if(templateBuf && templateBuf.byteLength){
      tplCopy = templateBuf.slice(0).buffer;
      transfers.push(tplCopy);
    }
    w.postMessage({ id, type: 'write', xml, stylesJson, templateData: tplCopy }, transfers);
  });
}

function blobToB64(blob){ return new Promise(res=>{ const fr=new FileReader(); fr.onload=()=>res(String(fr.result).split(',')[1]||''); fr.readAsDataURL(blob); }); }

async function saveBlobToUser(name, blob, description, mime, ext){
  if(window.showSaveFilePicker){
    try{
      const h = await showSaveFilePicker({
        suggestedName: name,
        types: [{ description, accept: { [mime]: [ext] } }]
      });
      const w = await h.createWritable();
      await w.write(blob);
      await w.close();
      return h.name || name;
    }catch(e){
      if(e.name === 'AbortError') return '';
    }
  }
  const a = document.createElement('a');
  const url = URL.createObjectURL(blob);
  a.href = url;
  a.download = name;
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 4000);
  return name;
}

/* ---------- PDF / Print Export ---------- */
let _pdfPrev = null;
window.__getPdfExportState=()=>{
  if(!S.loaded){ toast('Open a project first.'); return { loaded:false, view:S.view }; }
  return { loaded:true, view:S.view };
};
window.__preparePdfExport=(mode)=>{
  if(!S.loaded){ toast('Open a project first.'); return null; }
  const target = (mode === 'timeline' || mode === 'gantt') ? mode : (S.view === 'timeline' ? 'timeline' : 'gantt');
  const gb = $('#ganttBody'), grb = $('#gridBody');
  _pdfPrev = {
    view: S.view, px: S.px,
    cols: S.cols.map(c => ({...c})),
    gLeft: gb.scrollLeft, gTop: gb.scrollTop, rLeft: grb.scrollLeft, rTop: grb.scrollTop
  };
  S.view = target;
  $('#pdfTitle').textContent = (S.fileName ? S.fileName.replace(/\.[^.]+$/,'') : '') || S.title || 'Project';
  const dateLabel = S.statusDate!=null ? `Status date: ${fmtLong(S.statusDate)}` : `Exported: ${fmtLong(todayDn())}`;
  const viewLabel = target === 'timeline' ? 'Timeline' : 'Gantt chart';
  $('#pdfMeta').textContent = `${dateLabel} · ${viewLabel}`;
  document.body.classList.add('pdf-export', target === 'timeline' ? 'pdf-timeline' : 'pdf-gantt');
  if(target === 'gantt'){
    let cutIdx = -1;
    S.cols.forEach((c, i) => { if(!c.hidden && (c.k === 'start' || c.k === 'finish')) cutIdx = i; });
    if(cutIdx >= 0){
      S.cols = S.cols.map((c, i) => i > cutIdx ? {...c, hidden: true} : c);
      applyCols(false);
    }
    const [lo, hi] = projectSpan();
    const span = Math.max(10, hi - lo + 1);
    const minPx = 1200 / span, maxPx = 3200 / span;
    S.px = Math.max(0.15, Math.min(24, Math.max(minPx, Math.min(maxPx, S.px))));
    render();
    gb.scrollLeft = 0; gb.scrollTop = 0; grb.scrollLeft = 0; grb.scrollTop = 0;
    $('#ganttHead').scrollLeft = 0; $('#gridHead').scrollLeft = 0;
  } else {
    renderTimeline();
  }
  const app = $('#app');
  const width = Math.ceil(Math.max(app.scrollWidth, document.documentElement.scrollWidth));
  const height = Math.ceil(Math.max(app.scrollHeight, 200));
  const base=(S.fileName||S.title||'project').replace(/\.[^.]+$/,'');
  const suffix = target === 'timeline' ? ' - Timeline.pdf' : ' - Gantt.pdf';
  return { fileName: base + suffix, width, height };
};
window.__finishPdfExport=(savedName)=>{
  document.body.classList.remove('pdf-export', 'pdf-timeline', 'pdf-gantt');
  if(_pdfPrev && S.loaded){
    const prev = _pdfPrev; _pdfPrev = null;
    S.view = prev.view; S.px = prev.px;
    if(prev.cols){ S.cols = prev.cols; applyCols(false); }
    render(); updateZoomUI();
    const gb = $('#ganttBody'), grb = $('#gridBody');
    gb.scrollLeft = prev.gLeft; gb.scrollTop = prev.gTop;
    grb.scrollLeft = prev.rLeft; grb.scrollTop = prev.rTop;
    syncScroll();
  } else {
    _pdfPrev = null;
  }
  if(savedName) toast(`Exported PDF to ${savedName}`);
};

function _runBrowserPrint(mode){
  const prep = window.__preparePdfExport(mode);
  if(!prep) return;
  const origTitle = document.title;
  document.title = prep.fileName.replace(/\.pdf$/i, '');
  let cleaned = false;
  const cleanup = () => {
    if(cleaned) return;
    cleaned = true;
    document.title = origTitle;
    window.__finishPdfExport();
  };
  window.addEventListener('afterprint', cleanup, { once: true });
  setTimeout(() => {
    window.print();
    // Fallback for browsers that don't fire afterprint reliably
    setTimeout(cleanup, 1000);
  }, 120);
}

function exportPdfWeb(mode){
  if(!S.loaded){ toast('Open a project first.'); return; }
  if(mode === 'gantt' || mode === 'timeline'){ _runBrowserPrint(mode); return; }
  if(S.view === 'split'){
    const dlg = $('#pdfDlg');
    if(dlg){ dlg.showModal(); return; }
  }
  _runBrowserPrint(S.view === 'timeline' ? 'timeline' : 'gantt');
}
$('#pdfDlg')?.addEventListener('close', () => {
  if($('#pdfDlg').returnValue !== 'ok') return;
  const picked = document.querySelector('input[name="pdfMode"]:checked')?.value || 'gantt';
  _runBrowserPrint(picked);
});

/* ---------- Save (.mpp via local WASM / .xml) ---------- */
async function save(){
  if(!S.loaded) return;
  if(engine.mpp){ await saveMpp(); return; }
  await saveXml();
}
async function saveMpp(){
  if(!S.loaded) return;
  if(!engine.mpp){
    toast('Local .mpp WebAssembly engine is not ready yet — saving as Project XML instead.', 5000);
    await saveXml();
    return;
  }
  let xml, stylesJson;
  const hasTpl = !!(S.origMppBuf && S.origMppBuf.byteLength);
  try{
    xml = buildXML();
    stylesJson = JSON.stringify(buildMppStyles(hasTpl));
  }catch(e){ console.error(e); toast('Could not build the file: '+e.message); return; }
  const base=(S.fileName||S.title||'project').replace(/\.[^.]+$/,'');
  const name=base+'.mpp';
  busy(true, `Building ${name} locally…`);
  let mppBytes = null;
  try{
    mppBytes = await wasmSaveMpp(xml, stylesJson, S.origMppBuf || null);
  }catch(e){
    console.error(e);
    toast('Could not write .mpp file: '+e.message, 8000);
    return;
  }finally{
    busy(false);
  }
  const blob = new Blob([mppBytes], { type: 'application/vnd.ms-project' });
  const saved = await saveBlobToUser(name, blob, 'Microsoft Project (.mpp)', 'application/vnd.ms-project', '.mpp');
  if(saved) afterSave(saved, false);
}
async function saveXml(){
  if(!S.loaded) return;
  let xml;
  try{ xml=buildXML(); }catch(e){ console.error(e); toast('Could not build the file: '+e.message); return; }
  const base=(S.fileName||S.title||'project').replace(/\.[^.]+$/,'');
  const name=base+'.xml';
  const blob=new Blob([xml],{type:'application/xml'});
  const saved = await saveBlobToUser(name, blob, 'Microsoft Project XML (.xml)', 'application/xml', '.xml');
  if(saved) afterSave(saved, false);
}
function afterSave(name, converterSaved=false){
  // the saved file becomes the new baseline
  const hasTpl = !!(S.origMppBuf || S.origMppB64);
  const xml=buildXML();
  S.xml=new DOMParser().parseFromString(xml,'application/xml');
  const saved=new Map(kids(kid(S.xml.documentElement,'Tasks'),'Task').map(e=>[+txt(e,'UID'),e]));
  for(const t of S.tasks){ t.orig=snapOrig(t); if(t.isNew && t.fmt && hasTpl) t.fmtDirty=true; t.isNew=false; if(!hasTpl) t.fmtDirty=false;
    const e=saved.get(t.uid); if(e){ const fresh=kids(e,'PredecessorLink').map(pl=>linkFromXml(pl,S.mpd)); carryLinks(fresh,t.preds); t.preds=t.preds.map(p=>{ const f=fresh.find(f=>f.uid===p.uid&&f.type===p.type); return f? {...p, rawKey:f.rawKey} : p; }); } }
  for(const r of S.resources) r.isNew=false;
  for(const c of S.cals) c.edited=false;
  S.origAsg=new Map(S.tasks.map(t=>[t.uid,t.res.map(r=>({res:r,units:'1'}))]));
  S.origStatusDate=S.statusDate;
  S.fileName=name; S.dirty=false; updateStatus();
  toast(`Saved ${name}`, 4000);
}

/* ---------- export the task table (CSV file) ---------- */
function tableRows(){
  const cols=COLS.filter(c=>c.k!=='ind'), div=document.createElement('div');
  const STRUCT=['Level','Outline Number','Type','Parent ID'];
  const counters=[], struct=S.tasks.map((t,i)=>{
    counters.length=t.level; counters[t.level-1]=(counters[t.level-1]||0)+1;
    for(let k=0;k<t.level-1;k++) if(!counters[k]) counters[k]=1;
    const par=IX.parent.get(t.uid);
    return [t.level, counters.slice(0,t.level).join('.'), isSum(t)?'Parent task':(isMs(t)||t.milestone)?'Milestone':'Task', par!=null?IX.idx.get(par)+1:''];
  });
  const idPos=cols.findIndex(c=>c.k==='id')+1;
  const head=cols.map(c=>c.k==='id'?'ID':(COLDEF[c.k].t||c.k));
  head.splice(idPos,0,...STRUCT);
  const rows=S.tasks.map((t,i)=>{ const r=cols.map(c=>{
    switch(c.k){
      case 'id': return i+1;
      case 'name': return '  '.repeat(t.level-1)+t.name;
      case 'dur': return fmtDur(t);
      case 'start': return isoDate(t.s);
      case 'finish': return isoDate(t.f);
      case 'pct': return Math.round(t.pct);
      case 'preds': return predText(t);
      case 'succs': return succText(t);
      case 'res': return t.res.map(resName).join(', ');
      case 'notes': return t.notes||'';
      default: div.innerHTML=cellHTML(t,c,i); return div.textContent.replace(/\s+/g,' ').trim();
    }
  }); r.splice(idPos,0,...struct[i]); return r; });
  return [head, ...rows];
}
const csvCell = v => { v=String(v??''); return /[",\r\n]/.test(v) ? '"'+v.replace(/"/g,'""')+'"' : v; };
function csvText(){ return '\ufeff' + tableRows().map(r=>r.map(csvCell).join(',')).join('\r\n') + '\r\n'; }
async function exportCSV(){
  if(!S.loaded){ toast('Open a project first.'); return; }
  const base=(S.fileName||S.title||'project').replace(/\.[^.]+$/,'');
  const name=base+'.csv', blob=new Blob([csvText()],{type:'text/csv'});
  const saved = await saveBlobToUser(name, blob, 'CSV Spreadsheet (.csv)', 'text/csv', '.csv');
  if(saved) toast(`Exported ${S.tasks.length} tasks to ${saved}`);
}

/* ---------- export timeline image (PNG) ---------- */
async function exportTimelinePNG(){
  if(!S.loaded) return;
  const W=Math.max(1100, TLW);
  const svg=timelineSVG(W, true);
  const m=svg.match(/height="(\d+(?:\.\d+)?)"/); const H=m?+m[1]:200;
  const img=new Image(); const scale=2;
  const url=URL.createObjectURL(new Blob([svg],{type:'image/svg+xml'}));
  await new Promise((res,rej)=>{ img.onload=res; img.onerror=rej; img.src=url; });
  const c=document.createElement('canvas'); c.width=W*scale; c.height=H*scale;
  const ctx=c.getContext('2d'); ctx.scale(scale,scale); ctx.drawImage(img,0,0,W,H);
  URL.revokeObjectURL(url);
  const base=(S.fileName||S.title||'Project').replace(/\.[^.]+$/,'');
  c.toBlob(async b => {
    const saved = await saveBlobToUser(`${base} - Timeline.png`, b, 'PNG Image (.png)', 'image/png', '.png');
    if(saved) toast('Timeline image saved');
  }, 'image/png');
}
