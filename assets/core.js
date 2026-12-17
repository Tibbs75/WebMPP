"use strict";
/* =========================================================================
   WebMPP — Zero-install Microsoft Project viewer / editor in your browser
   Data flows:  .mpp --(local WebAssembly MPPWriter)--> Project XML --(this page)--> model
                model --(this page)--> Project XML --(local WebAssembly MPPWriter)--> .mpp
   ========================================================================= */
const APP_VERSION = 17;
const DEV_BUILD = '1.0.0';
const DEV_NOTES = 'v1.0.0: Zero-install in-browser Microsoft Project (.mpp / .xml) editor powered by local WebAssembly (MPPWriter) — zero files ever leave your device';
const IS_MAC = /Mac|iPhone|iPad|iPod/i.test(navigator.platform || navigator.userAgent || '');
const NS = 'http://schemas.microsoft.com/project';
const DAYMS = 86400000;
const DOW = ['Sun','Mon','Tue','Wed','Thu','Fri','Sat'];
const MON = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
const LINK = {0:'FF',1:'FS',2:'SF',3:'SS'};
const LINKNAME = {1:'Finish-to-Start (FS)',3:'Start-to-Start (SS)',0:'Finish-to-Finish (FF)',2:'Start-to-Finish (SF)'};
const CTYPE = ['As Soon As Possible','As Late As Possible','Must Start On','Must Finish On','Start No Earlier Than','Start No Later Than','Finish No Earlier Than','Finish No Later Than'];
const $ = s => document.querySelector(s);
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const pad = n => String(n).padStart(2,'0');

/* ---------- dates as integer day numbers (UTC based, no DST issues) ---------- */
const dn = (y,m,d) => Math.round(Date.UTC(y,m,d)/DAYMS);
const toDate = n => new Date(n*DAYMS);
function todayDn(){ const d=new Date(); return dn(d.getFullYear(), d.getMonth(), d.getDate()); }
function parseDT(s){
  if(!s) return null;
  const m = String(s).match(/(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2}))?/);
  if(!m) return null;
  return { d: dn(+m[1], m[2]-1, +m[3]), min: (+(m[4]||0))*60 + (+(m[5]||0)) };
}
function isoDate(n){ const d=toDate(n); return `${d.getUTCFullYear()}-${pad(d.getUTCMonth()+1)}-${pad(d.getUTCDate())}`; }
function isoDT(n, min){ return `${isoDate(n)}T${pad(Math.floor(min/60))}:${pad(min%60)}:00`; }
function fmtD(n){ if(n==null) return ''; const d=toDate(n); return `${DOW[d.getUTCDay()]} ${pad(d.getUTCDate())}/${pad(d.getUTCMonth()+1)}/${String(d.getUTCFullYear()).slice(2)}`; }
function fmtShort(n){ const d=toDate(n); return `${pad(d.getUTCDate())} ${MON[d.getUTCMonth()]}`; }
function fmtLong(n){ const d=toDate(n); return `${DOW[d.getUTCDay()]} ${d.getUTCDate()} ${MON[d.getUTCMonth()]} ${d.getUTCFullYear()}`; }
function fromInput(v){ const m=/^(\d{4})-(\d{2})-(\d{2})$/.exec(v||''); return m ? dn(+m[1],m[2]-1,+m[3]) : null; }
const dowOf = n => ((n % 7) + 7 + 4) % 7;  // 1970-01-01 was a Thursday

/* ---------- ISO 8601 durations used by Project XML ---------- */
function parseIsoDur(s){
  if(!s) return 0;
  const m = String(s).match(/^-?P(?:([\d.]+)Y)?(?:([\d.]+)M)?(?:([\d.]+)D)?(?:T(?:([\d.]+)H)?(?:([\d.]+)M)?(?:([\d.]+)S)?)?$/);
  if(!m) return 0;
  const [,y,mo,d,h,mi,se] = m.map(x => x===undefined ? 0 : +x);
  return { days:d, minutes: h*60 + mi + se/60, y, mo };
}
function isoDur(minutes){
  minutes = Math.max(0, Math.round(minutes));
  return `PT${Math.floor(minutes/60)}H${minutes%60}M0S`;
}

/* ---------- dependency links ----------
   lag units: 'd' working days (also used for h/w/mo lags), 'ed' elapsed (calendar) days, '%' percent of predecessor duration.
   Links the user hasn't changed are written back byte-for-byte (keeps elapsed/% formats, cross-project names, etc.). */
const ELAPSED_FMT = new Set([4,6,8,10,12]);
const linkKey = pl => [txt(pl,'PredecessorUID'), txt(pl,'Type')||'1', txt(pl,'LinkLag')||'0', txt(pl,'LagFormat'), txt(pl,'CrossProject')||'0', txt(pl,'CrossProjectName')].join('|');
function linkFromXml(pl, mpd){
  const raw=+txt(pl,'LinkLag')||0; let fmt=+txt(pl,'LagFormat')||7; if(fmt>=35) fmt-=32;   // 35+ = estimated variants
  let unit='d', lag;
  if(fmt===19 || fmt===20){ unit='%'; lag=raw; }                     // percentage lags (stored as whole percent by MPXJ)
  else if(ELAPSED_FMT.has(fmt)){ unit='ed'; lag=raw/10/1440; }       // elapsed: 24h calendar days
  else lag=raw/10/mpd;                                              // working time, in project days
  const cross = txt(pl,'CrossProject')==='1';
  return { uid:+txt(pl,'PredecessorUID'), type: txt(pl,'Type')==='' ? 1 : +txt(pl,'Type'), lag:Math.round(lag*100)/100, unit,
           ext:cross, extName: cross ? (txt(pl,'CrossProjectName')||'another project') : '', rawKey: linkKey(pl) };
}
function lagText(p){ const l=Math.round((p.lag||0)*100)/100; if(!l) return ''; return (l>0?'+':'')+l+(p.unit==='%'?'%':p.unit==='ed'?'ed':'d'); }
function parseLag(sign, num, unitTxt){
  let v=(+num)*(sign==='-'?-1:1), u=(unitTxt||'D').toUpperCase(), unit='d';
  if(u==='%') unit='%';
  else if(u==='E%'){ unit='%'; }
  else if(/^E(D|DAY|DAYS)?$/.test(u)) unit='ed';
  else if(/^E(W|WK|WKS|WEEK|WEEKS)$/.test(u)){ unit='ed'; v*=7; }
  else if(/^E(H|HR|HRS)$/.test(u)){ unit='ed'; v/=24; }
  else if(/^(W|WK|WKS|WEEK|WEEKS)$/.test(u)) v*=S.mpw/S.mpd;
  else if(/^(H|HR|HRS|HOUR|HOURS)$/.test(u)) v=v*60/S.mpd;
  else if(/^(MO|MON|MONTH|MONTHS)$/.test(u)) v*=S.dpm;
  return {lag:Math.round(v*100)/100, unit};
}
/** keep the original XML identity of links that are unchanged */
function carryLinks(newPreds, oldPreds){
  for(const p of newPreds){
    const o=oldPreds.find(o=>o.uid===p.uid && o.type===p.type && o.unit===p.unit && Math.abs((o.lag||0)-(p.lag||0))<0.005);
    if(o){ p.rawKey=o.rawKey; p.ext=o.ext; p.extName=o.extName; }
  }
  return newPreds;
}
const LAG_RE = '(?:([+-])\\s*(\\d+(?:\\.\\d+)?)\\s*(%|E%|ED|EDAY|EDAYS|E|EW|EWK|EWKS|EWEEK|EWEEKS|EH|EHR|EHRS|D|DAY|DAYS|W|WK|WKS|WEEK|WEEKS|H|HR|HRS|HOUR|HOURS|MO|MON|MONTH|MONTHS)?)?';

let _bid=0; const newBoxId = () => 'b'+(++_bid)+'_'+Math.random().toString(36).slice(2,6);
/* =========================================================================
   STATE
   ========================================================================= */
const S = {
  xml:null, fileName:'', title:'', projStart:todayDn(), mpd:480, mpw:2400, dpm:20,
  dayStart:480, dayFinish:1020,
  tasks:[], resources:[], nextUid:1, nextResUid:1,
  tl:{ boxes:[], active:null },   // timeline bars: [{id,name,from,to,items:[{uid,callout}]}]
  cols:[], curCol:null, statusDate:null, showPLine:false,
  origAsg:new Map(),       // taskUid -> [{res, units}]
  sel:new Set(), anchor:null,
  zoom:'week', dirty:false, showTL:true, loaded:false, view:'split', showCrit:false,
};
let IX = null;
let pendingRestore = [];             // derived index, rebuilt after every change
const undoStack=[], redoStack=[];

/* =========================================================================
   WORKING-DAY CALENDAR
   W-index = position in the list of working days; scheduling happens in W space.
   ========================================================================= */
class WorkCal{
  constructor(workDow, off, on, center){
    this.workDow = workDow.some(Boolean) ? workDow : [false,true,true,true,true,true,false];
    this.off=off; this.on=on;
    this.lo = center - 5000; const N = 15000; this.hi = this.lo + N;
    this.cum = new Int32Array(N+1); this.wd = [];
    for(let i=0;i<N;i++){ this.cum[i]=this.wd.length; if(this.isWork(this.lo+i)) this.wd.push(this.lo+i); }
    this.cum[N]=this.wd.length;
    if(!this.wd.length) this.wd.push(center);
  }
  isWork(n){ if(this.off.has(n)) return false; if(this.on.has(n)) return true; return this.workDow[dowOf(n)]; }
  clamp(n){ return Math.max(this.lo, Math.min(this.hi-1, n)); }
  wCeil(n){ return this.cum[this.clamp(n)-this.lo]; }          // index of first working day >= n
  wFloor(n){ return this.cum[this.clamp(n)-this.lo+1]-1; }     // index of last working day <= n
  wDate(k){ return this.wd[Math.max(0, Math.min(this.wd.length-1, k))]; }
  between(a,b){ return this.wFloor(b) - this.wCeil(a) + 1; }   // working days from a to b inclusive
}
const DEFAULT_WEEK=[false,true,true,true,true,true,false];
let CALS=[], PROJCAL=-1, CAL_CENTER=todayDn(), PCAL=new WorkCal(DEFAULT_WEEK.slice(), new Set(), new Set(), CAL_CENTER);
const calCache=new Map();
/** Calendar definitions: {uid,name,isBase,base,weekDays[7] (true/false/null=inherit),wt{},exc:[{name,from,to,working,type,raw}]} */
function expandExc(e, off, on){
  const add=d=>{ (e.working?on:off).add(d); (e.working?off:on).delete(d); };
  if(e.type===7 || e.type===8){ const y=toDate(e.from); for(let d=e.from; d<=e.to && d-e.from<40000; d++){ const x=toDate(d); if(x.getUTCDate()===y.getUTCDate() && x.getUTCMonth()===y.getUTCMonth()) add(d); } }
  else if(e.type===1 || !e.raw){ for(let d=e.from; d<=e.to && d-e.from<4000; d++) add(d); }
}
function calFor(uid){
  if(calCache.has(uid)) return calCache.get(uid);
  const byU=new Map(CALS.map(c=>[c.uid,c]));
  if(!byU.has(uid)) return null;
  const chain=[]; let c=byU.get(uid), g=0;
  while(c && g++<8){ chain.unshift(c); c=byU.get(c.base); }
  const workDow=DEFAULT_WEEK.slice(), off=new Set(), on=new Set();
  for(const x of chain){ x.weekDays.forEach((v,i)=>{ if(v!=null) workDow[i]=v; }); for(const e of x.exc) expandExc(e, off, on); }
  const w=new WorkCal(workDow, off, on, CAL_CENTER); calCache.set(uid, w); return w;
}
function installCals(cals, projUid, center){
  CALS=cals||[]; CAL_CENTER=center??todayDn(); calCache.clear();
  if(!CALS.some(c=>c.uid===projUid)){ const b=CALS.find(c=>c.isBase); projUid = b ? b.uid : -1; }
  PROJCAL=projUid;
  PCAL = calFor(projUid) || new WorkCal(DEFAULT_WEEK.slice(), new Set(), new Set(), CAL_CENTER);
  return projUid;
}
const calName = uid => (CALS.find(c=>c.uid===uid)||{}).name || '';
const hasCal = uid => uid!=null && uid>=0 && CALS.some(c=>c.uid===uid);
/** the calendar a task is scheduled on: its own if set, otherwise the project calendar */
const calOf = t => (t && hasCal(t.cal) ? calFor(t.cal) : PCAL);
// project-calendar shortcuts
const isWork = n => PCAL.isWork(n);
const wCeil  = n => PCAL.wCeil(n);
const wFloor = n => PCAL.wFloor(n);
const wDate  = k => PCAL.wDate(k);
const workDaysBetween = (a,b) => PCAL.between(a,b);
function parseCalendar(c){
  const ser=new XMLSerializer();
  const cal={uid:+txt(c,'UID'), name:txt(c,'Name')||('Calendar '+txt(c,'UID')), isBase:txt(c,'IsBaseCalendar')==='1',
             base:txt(c,'BaseCalendarUID')===''?-1:+txt(c,'BaseCalendarUID'), weekDays:[null,null,null,null,null,null,null], wt:{}, exc:[], edited:false};
  for(const wd of kids(kid(c,'WeekDays'),'WeekDay')){
    const type=+txt(wd,'DayType'), working=txt(wd,'DayWorking')==='1';
    if(type>=1 && type<=7){ cal.weekDays[type-1]=working; const w=kid(wd,'WorkingTimes'); if(w) cal.wt[type]=ser.serializeToString(w); }
    else if(type===0){ const tp=kid(wd,'TimePeriod'); const a=parseDT(txt(tp,'FromDate')), b=parseDT(txt(tp,'ToDate')); if(a&&b) cal.exc.push({name:'', from:a.d, to:b.d, working, type:1}); }
  }
  for(const ex of kids(kid(c,'Exceptions'),'Exception')){
    const tp=kid(ex,'TimePeriod'); const a=parseDT(txt(tp,'FromDate')), b=parseDT(txt(tp,'ToDate')); if(!a||!b) continue;
    const type=+txt(ex,'Type')||1, working=txt(ex,'DayWorking')==='1', occ=+txt(ex,'Occurrences')||1;
    const e={name:txt(ex,'Name'), from:a.d, to:b.d, working, type};
    if(type!==1 || occ>1) e.raw=ser.serializeToString(ex);
    const dup=cal.exc.find(x=>!x.name && x.from===e.from && x.to===e.to && x.working===e.working);
    if(dup) Object.assign(dup, e); else cal.exc.push(e);
  }
  return cal;
}
// a few holiday rules (generated, so they should be checked against the official lists)
function easter(y){ const a=y%19,b=Math.floor(y/100),c=y%100,d=Math.floor(b/4),e=b%4,f=Math.floor((b+8)/25),g=Math.floor((b-f+1)/3),h=(19*a+b-d-g+15)%30,i=Math.floor(c/4),k=c%4,l=(32+2*e+2*i-h-k)%7,m=Math.floor((a+11*h+22*l)/451); const mo=Math.floor((h+l-7*m+114)/31), da=((h+l-7*m+114)%31)+1; return dn(y,mo-1,da); }
const nthDow=(y,m,dow,n)=>{ let d=dn(y,m,1); while(dowOf(d)!==dow) d++; return d+7*(n-1); };
const lastDow=(y,m,dow)=>{ let d=dn(y,m+1,1)-1; while(dowOf(d)!==dow) d--; return d; };
const monOnOrAfter=d=>{ while(dowOf(d)!==1) d++; return d; };
const subMon=d=>{ const w=dowOf(d); return w===6?d+2:w===0?d+1:d; };   // weekend -> following Monday
function xmasPair(y){   // Christmas + Boxing Day with UK/AU style substitutes
  const c=dn(y,11,25), w=dowOf(c);
  if(w===5) return [[c,'Christmas Day'],[c+3,'Boxing Day (substitute)']];
  if(w===6) return [[c+2,'Christmas Day (substitute)'],[c+3,'Boxing Day (substitute)']];
  if(w===0) return [[c+1,'Boxing Day'],[c+2,'Christmas Day (substitute)']];
  return [[c,'Christmas Day'],[c+1,'Boxing Day']];
}
const HOL_REGIONS={ 'UK-ENG':'England & Wales', 'UK-SCT':'Scotland', 'UK-NIR':'Northern Ireland', 'AU':'Australia — national days',
  'AU-NSW':'Australia — New South Wales', 'AU-VIC':'Australia — Victoria', 'AU-QLD':'Australia — Queensland', 'AU-WA':'Australia — Western Australia',
  'AU-SA':'Australia — South Australia', 'AU-TAS':'Australia — Tasmania', 'AU-ACT':'Australia — ACT', 'AU-NT':'Australia — Northern Territory' };
function holidays(region, y){
  const H=[]; const add=(d,n)=>H.push([d,n]); const E=easter(y);
  if(region.startsWith('UK')){
    add(subMon(dn(y,0,1)),"New Year's Day");
    if(region==='UK-SCT'){ const j1=dn(y,0,1), w=dowOf(j1); add(w===5?j1+3: w===6?j1+3: w===0?j1+2 : j1+1, '2nd January'); }
    add(E-2,'Good Friday');
    if(region!=='UK-SCT') add(E+1,'Easter Monday');
    if(region==='UK-NIR'){ add(subMon(dn(y,2,17)),"St Patrick's Day"); add(subMon(dn(y,6,12)),'Battle of the Boyne'); }
    add(nthDow(y,4,1,1),'Early May bank holiday'); add(lastDow(y,4,1),'Spring bank holiday');
    add(region==='UK-SCT'?nthDow(y,7,1,1):lastDow(y,7,1),'Summer bank holiday');
    if(region==='UK-SCT') add(subMon(dn(y,10,30)),"St Andrew's Day");
    for(const [d,n] of xmasPair(y)) add(d,n);
  } else {
    const st=region.split('-')[1]||'';
    add(subMon(dn(y,0,1)),"New Year's Day"); add(subMon(dn(y,0,26)),'Australia Day');
    add(E-2,'Good Friday'); add(E+1,'Easter Monday');
    const anzac=dn(y,3,25); add(st==='WA'?subMon(anzac):anzac,'Anzac Day');
    if(st==='QLD') add(nthDow(y,9,1,1),"King's Birthday");
    else if(st==='WA') add(lastDow(y,8,1),"King's Birthday (proclaimed — check)");
    else add(nthDow(y,5,1,2),"King's Birthday");
    if(st==='NSW'||st==='SA'||st==='ACT') add(nthDow(y,9,1,1),'Labour Day');
    if(st==='VIC'){ add(nthDow(y,2,1,2),'Labour Day'); add(nthDow(y,10,2,1),'Melbourne Cup Day'); }
    if(st==='QLD'||st==='NT') add(nthDow(y,4,1,1), st==='NT'?'May Day':'Labour Day');
    if(st==='WA'){ add(nthDow(y,2,1,1),'Labour Day'); add(nthDow(y,5,1,1),'Western Australia Day'); }
    if(st==='SA') add(nthDow(y,2,1,2),'Adelaide Cup Day');
    if(st==='TAS') add(nthDow(y,2,1,2),'Eight Hours Day');
    if(st==='ACT'){ add(nthDow(y,2,1,2),'Canberra Day'); add(monOnOrAfter(dn(y,4,27)),'Reconciliation Day'); }
    if(st==='NT') add(nthDow(y,7,1,1),'Picnic Day');
    for(const [d,n] of xmasPair(y)) add(d, st==='SA' && n.startsWith('Boxing') ? n.replace('Boxing Day','Proclamation Day') : n);
  }
  return H.sort((a,b)=>a[0]-b[0]);
}

