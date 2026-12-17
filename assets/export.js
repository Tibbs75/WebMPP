/* =========================================================================
   SAVE: write Project XML, preserving everything we didn't touch
   ========================================================================= */
const TASK_ORDER = 'UID ID Name Active Manual Type IsNull CreateDate Contact WBS WBSLevel OutlineNumber OutlineLevel Priority Start Finish Duration ManualStart ManualFinish ManualDuration DurationFormat Work Stop Resume ResumeValid EffortDriven Recurring OverAllocated Estimated Milestone Summary DisplayAsSummary Critical IsSubproject IsSubprojectReadOnly SubprojectName ExternalTask ExternalTaskProject EarlyStart EarlyFinish LateStart LateFinish StartVariance FinishVariance WorkVariance FreeSlack TotalSlack StartSlack FinishSlack FixedCost FixedCostAccrual PercentComplete PercentWorkComplete Cost OvertimeCost OvertimeWork ActualStart ActualFinish ActualDuration ActualCost ActualOvertimeCost ActualWork ActualOvertimeWork RegularWork RemainingDuration RemainingCost RemainingWork RemainingOvertimeCost RemainingOvertimeWork ACWP CV ConstraintType CalendarUID ConstraintDate Deadline LevelAssignments LevelingCanSplit LevelingDelay LevelingDelayFormat PreLeveledStart PreLeveledFinish Hyperlink HyperlinkAddress HyperlinkSubAddress IgnoreResourceCalendar Notes HideBar Rollup BCWS BCWP PhysicalPercentComplete EarnedValueMethod PredecessorLink ActualWorkProtected ActualOvertimeWorkProtected ExtendedAttribute Baseline OutlineCode IsPublished StatusManager CommitmentStart CommitmentFinish CommitmentType TimephasedData'.split(' ');
const PROJ_ORDER = 'SaveVersion BuildNumber Name GUID Title Subject Category Company Manager Author CreationDate Revision LastSaved ScheduleFromStart StartDate FinishDate FYStartDate CriticalSlackLimit CurrencyDigits CurrencySymbol CurrencyCode CurrencySymbolPosition CalendarUID DefaultStartTime DefaultFinishTime MinutesPerDay MinutesPerWeek DaysPerMonth DefaultTaskType DefaultFixedCostAccrual DefaultStandardRate DefaultOvertimeRate DurationFormat WorkFormat EditableActualCosts HonorConstraints EarnedValueMethod InsertedProjectsLikeSummary MultipleCriticalPaths NewTasksEffortDriven NewTasksEstimated SplitsInProgressTasks SpreadActualCost SpreadPercentComplete TaskUpdatesResource FiscalYearStart WeekStartDay MoveCompletedEndsBack MoveRemainingStartsBack MoveRemainingStartsForward MoveCompletedEndsForward BaselineForEarnedValue AutoAddNewResourcesAndTasks StatusDate CurrentDate MicrosoftProjectServerURL Autolink NewTaskStartDate NewTasksAreManual DefaultTaskEVMethod ProjectExternallyEdited ExtendedCreationDate ActualsInSync RemoveFileProperties AdminProject UpdateManuallyScheduledTasksWhenEditingLinks KeepTaskOnNearestWorkingTimeWhenMadeAutoScheduled OutlineCodes WBSMasks ExtendedAttributes Calendars Tasks Resources Assignments'.split(' ');
function setChild(el, name, value, order){
  let c=kid(el,name);
  if(!c){
    c=el.ownerDocument.createElementNS(el.namespaceURI||NS, name);
    const idx=order.indexOf(name); let before=null;
    if(idx>=0) for(const k of el.children){ const j=order.indexOf(k.localName); if(j>idx){ before=k; break; } }
    el.insertBefore(c, before);
  }
  c.textContent=String(value);
  return c;
}
function insertOrdered(el, child, order){
  const idx=order.indexOf(child.localName); let before=null;
  for(const k of el.children){ const j=order.indexOf(k.localName); if(j>idx){ before=k; break; } }
  el.insertBefore(child, before);
}
const removeKids = (el,...names) => { for(const n of names) for(const k of kids(el,n)) k.remove(); };
const mk = (doc,name,children={}) => { const e=doc.createElementNS(NS,name); for(const [k,v] of Object.entries(children)){ const c=doc.createElementNS(NS,k); c.textContent=String(v); e.appendChild(c);} return e; };

function blankXML(title, start){
  const wd = [1,2,3,4,5,6,7].map(d => d===1||d===7 ? `<WeekDay><DayType>${d}</DayType><DayWorking>0</DayWorking></WeekDay>`
    : `<WeekDay><DayType>${d}</DayType><DayWorking>1</DayWorking><WorkingTimes><WorkingTime><FromTime>08:00:00</FromTime><ToTime>12:00:00</ToTime></WorkingTime><WorkingTime><FromTime>13:00:00</FromTime><ToTime>17:00:00</ToTime></WorkingTime></WorkingTimes></WeekDay>`).join('');
  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Project xmlns="${NS}"><SaveVersion>14</SaveVersion><Name>${esc(title)}.xml</Name><Title>${esc(title)}</Title><ScheduleFromStart>1</ScheduleFromStart><StartDate>${isoDT(start,480)}</StartDate><FinishDate>${isoDT(start,1020)}</FinishDate><CalendarUID>1</CalendarUID><DefaultStartTime>08:00:00</DefaultStartTime><DefaultFinishTime>17:00:00</DefaultFinishTime><MinutesPerDay>480</MinutesPerDay><MinutesPerWeek>2400</MinutesPerWeek><DaysPerMonth>20</DaysPerMonth><Calendars><Calendar><UID>1</UID><Name>Standard</Name><IsBaseCalendar>1</IsBaseCalendar><BaseCalendarUID>-1</BaseCalendarUID><WeekDays>${wd}</WeekDays></Calendar></Calendars><Tasks></Tasks><Resources><Resource><UID>0</UID><ID>0</ID><Type>1</Type><IsNull>0</IsNull></Resource></Resources><Assignments></Assignments></Project>`;
}

const CAL_ORDER='UID GUID Name IsBaseCalendar IsBaselineCalendar BaseCalendarUID WeekDays Exceptions WorkWeeks'.split(' ');
const DEFAULT_WT=`<WorkingTimes xmlns="${NS}"><WorkingTime><FromTime>08:00:00</FromTime><ToTime>12:00:00</ToTime></WorkingTime><WorkingTime><FromTime>13:00:00</FromTime><ToTime>17:00:00</ToTime></WorkingTime></WorkingTimes>`;
const importXml = (doc, str) => doc.importNode(new DOMParser().parseFromString(str,'application/xml').documentElement, true);
/** Calendars in Project's own XML format; calendars nobody edited are left exactly as they were */
function writeCalendars(doc, root){
  let calsEl=kid(root,'Calendars'); if(!calsEl){ calsEl=doc.createElementNS(NS,'Calendars'); insertOrdered(root,calsEl,PROJ_ORDER); }
  const els=new Map(kids(calsEl,'Calendar').map(e=>[+txt(e,'UID'),e]));
  const live=new Set(S.cals.map(c=>c.uid));
  for(const [u,e] of els) if(!live.has(u)) e.remove();
  for(const c of S.cals){
    let el=els.get(c.uid);
    if(el && !c.edited) continue;
    if(!el){ el=mk(doc,'Calendar',{UID:c.uid}); calsEl.appendChild(el); }
    setChild(el,'Name',c.name,CAL_ORDER);
    setChild(el,'IsBaseCalendar',c.isBase?1:0,CAL_ORDER);
    setChild(el,'BaseCalendarUID',c.base!=null && c.base>=0 ? c.base : -1,CAL_ORDER);
    removeKids(el,'WeekDays','Exceptions');
    const wds=doc.createElementNS(NS,'WeekDays');
    for(let d=1; d<=7; d++){ const v=c.weekDays[d-1]; if(v==null) continue;
      const w=mk(doc,'WeekDay',{DayType:d, DayWorking:v?1:0}); if(v) w.appendChild(importXml(doc, c.wt[d]||DEFAULT_WT)); wds.appendChild(w); }
    insertOrdered(el,wds,CAL_ORDER);
    if(c.exc.length){
      const exs=doc.createElementNS(NS,'Exceptions');
      for(const e of [...c.exc].sort((a,b)=>a.from-b.from)){
        if(e.raw){ exs.appendChild(importXml(doc,e.raw)); continue; }
        const x=mk(doc,'Exception',{EnteredByOccurrences:0});
        x.appendChild(mk(doc,'TimePeriod',{FromDate:isoDT(e.from,0), ToDate:isoDT(e.to,1439)}));
        for(const [k,v] of [['Occurrences',1],['Name',e.name||'Exception'],['Type',1],['DayWorking',e.working?1:0]]){ const k2=doc.createElementNS(NS,k); k2.textContent=String(v); x.appendChild(k2); }
        if(e.working) x.appendChild(importXml(doc, DEFAULT_WT));
        exs.appendChild(x);
      }
      insertOrdered(el,exs,CAL_ORDER);
    }
  }
  if(S.projCal>=0) setChild(root,'CalendarUID',S.projCal,PROJ_ORDER);
}
/* ---------- information for Microsoft Project ----------
   Project's XML can't hold timelines, colours or collapsed rows, so WebMPP also writes its information into
   Project custom fields (with friendly names), which can be shown as columns or used to filter in Project. */
const PROJECT_FIELDS=[
  {id:188743981, name:'Flag20',   alias:'On WebMPP timeline',     val:t=>S.tl.boxes.some(b=>onBox(b,t.uid)) ? '1' : ''},
  {id:188744016, name:'Text30',   alias:'WebMPP timeline bar',    val:t=>S.tl.boxes.filter(b=>onBox(b,t.uid)).map(b=>b.name).join(', ')},
  {id:188744015, name:'Text29',   alias:'WebMPP progress status', val:t=>{ const p=progStatus(t); return p ? p[0] : ''; }, needsStatus:true},
  {id:188743996, name:'Number20', alias:'WebMPP expected %',      val:t=>{ const e=expectedPct(t); return e==null ? '' : String(e); }, needsStatus:true},
];
const EA_ORDER='FieldID FieldName CFType Guid ElemType MaxMultiValues UserDef Alias SecondaryPID AutoRollDown DefaultGuid Ltuid PhoneticAlias RollupType CalculationType Formula RestrictValues ValuelistSortOrder AppendNewValues Default ValueList'.split(' ');
function writeProjectFields(doc, root, tasksEl){
  const ids=new Set(PROJECT_FIELDS.map(f=>String(f.id)));
  let defs=kid(root,'ExtendedAttributes');
  const ours=new Set(), taken=new Set();
  for(const d of kids(defs,'ExtendedAttribute')){ const id=txt(d,'FieldID'); if(!ids.has(id)) continue; (/MacMPP|WinMPP|WebMPP/.test(txt(d,'Alias')) ? ours : taken).add(id); }
  for(const te of kids(tasksEl,'Task')) for(const ea of kids(te,'ExtendedAttribute')){ const id=txt(ea,'FieldID'); if(ids.has(id) && !ours.has(id)) taken.add(id); }
  const use=PROJECT_FIELDS.filter(f=>!taken.has(String(f.id)) && (!f.needsStatus || S.statusDate!=null));
  if(!use.length) return;
  if(!defs){ defs=doc.createElementNS(NS,'ExtendedAttributes'); insertOrdered(root,defs,PROJ_ORDER); }
  for(const f of use) if(!ours.has(String(f.id))){
    const d=doc.createElementNS(NS,'ExtendedAttribute');
    for(const [k,v] of [['FieldID',f.id],['FieldName',f.name],['Alias',f.alias]]) setChild(d,k,v,EA_ORDER);
    defs.appendChild(d);
  }
  const byUid=new Map(S.tasks.map(t=>[t.uid,t]));
  for(const te of kids(tasksEl,'Task')){
    for(const ea of kids(te,'ExtendedAttribute')) if(ids.has(txt(ea,'FieldID')) && !taken.has(txt(ea,'FieldID'))) ea.remove();
    const t=byUid.get(+txt(te,'UID')); if(!t) continue;
    for(const f of use){ const v=f.val(t); if(v==='' || v==null) continue;
      insertOrdered(te, mk(doc,'ExtendedAttribute',{FieldID:f.id, Value:v}), TASK_ORDER); }
  }
}
function buildXML(){
  rebuildIndex();
  const doc = S.xml.cloneNode(true);
  const root = doc.documentElement;
  const mpd=S.mpd, DS=S.dayStart, DF=S.dayFinish;
  const isoMin = s => { const d = parseIsoDur(s); return d ? (d.days * mpd + d.minutes) : 0; };
  writeCalendars(doc, root);
  let tasksEl = kid(root,'Tasks'); if(!tasksEl){ tasksEl=doc.createElementNS(NS,'Tasks'); insertOrdered(root,tasksEl,PROJ_ORDER); }
  const orig = new Map(kids(tasksEl,'Task').map(e=>[+txt(e,'UID'), e]));
  const zero = orig.get(0);
  for(const e of kids(tasksEl,'Task')) e.remove();
  const timingChanged = t => !t.orig || t.orig.s!==t.s || t.orig.f!==t.f || t.orig.dur!==t.dur || t.orig.atEnd!==t.atEnd;
  // Only roll up summary tasks that are new or have a modified/new descendant, so untouched summaries preserve their exact original Start/Finish/Duration
  const rolledDirty = new Set();
  for(let i=S.tasks.length-1;i>=0;i--){
    const t=S.tasks[i];
    if(!isSum(t)){
      if(!orig.has(t.uid) || timingChanged(t) || !t.orig || t.orig.pct!==t.pct) rolledDirty.add(t.uid);
    } else {
      const ch = IX.children.get(t.uid) || [];
      if(!orig.has(t.uid) || ch.some(u=>rolledDirty.has(u))){ rollup(t); rolledDirty.add(t.uid); }
    }
  }
  let lo=Infinity, hi=-Infinity; for(const t of S.tasks){ lo=Math.min(lo,t.s); hi=Math.max(hi,t.f); }
  if(!isFinite(lo)){ lo=hi=S.projStart; }
  setChild(root,'Title',S.title,PROJ_ORDER);
  if(S.statusDate !== S.origStatusDate){
    if(S.statusDate!=null) setChild(root,'StatusDate',isoDT(S.statusDate,S.dayFinish),PROJ_ORDER); else removeKids(root,'StatusDate');
  }
  // weeks start on Monday in Project's timescale (as in WebMPP); tasks added in Project are auto-scheduled (as in WebMPP)
  if(txt(root,'WeekStartDay')==='' || txt(root,'WeekStartDay')==='0') setChild(root,'WeekStartDay',1,PROJ_ORDER);
  setChild(root,'NewTasksAreManual',0,PROJ_ORDER);
  const anyTimingChanged = S.tasks.some(t => !orig.has(t.uid) || timingChanged(t));
  if(anyTimingChanged){
    if(kid(root,'FinishDate')) setChild(root,'FinishDate',isoDT(hi,DF),PROJ_ORDER);
    if(lo < S.projStart) setChild(root,'StartDate',isoDT(lo,DS),PROJ_ORDER);
  }
  if(zero){
    setChild(zero,'Name',S.title,TASK_ORDER);
    if(anyTimingChanged){
      setChild(zero,'Start',isoDT(lo,DS),TASK_ORDER); setChild(zero,'Finish',isoDT(hi,DF),TASK_ORDER);
      setChild(zero,'Duration',isoDur(workDaysBetween(lo,hi)*mpd),TASK_ORDER);
    }
    tasksEl.appendChild(zero);
  }
  const counters=[];
  const now = isoDT(todayDn(), 480);
  S.tasks.forEach((t,i)=>{
    let el=orig.get(t.uid);
    const fresh=!el;
    if(fresh) el=mk(doc,'Task',{UID:t.uid});
    // outline number
    counters.length=t.level; counters[t.level-1]=(counters[t.level-1]||0)+1;
    for(let k=0;k<t.level-1;k++) if(!counters[k]) counters[k]=1;
    const outline=counters.slice(0,t.level).join('.');
    const sum=isSum(t), ms=isMs(t), changed=timingChanged(t);
    if(t.external && !fresh){   // external (ghost) tasks: only their position in the list changes
      setChild(el,'ID',i+1,TASK_ORDER); setChild(el,'OutlineNumber',outline,TASK_ORDER); setChild(el,'OutlineLevel',t.level,TASK_ORDER);
      tasksEl.appendChild(el); return;
    }
    const sMin = (ms || t.elapsed) && t.atEnd ? DF : DS;
    const isMorningEla = !sum && t.elapsed && !t.atEnd;
    const fMin = ms ? (t.atEnd?DF:DS) : (isMorningEla ? DS : DF);
    const fDay = isMorningEla ? t.f + 1 : t.f;
    const set=(n,v)=>setChild(el,n,v,TASK_ORDER);
    set('ID',i+1); set('Name',t.name);
    if(fresh){ set('Active',1); set('Type',0); set('IsNull',0); set('CreateDate',now); set('WBS',outline); set('Priority',500); set('DurationFormat',7); set('EffortDriven',0); set('Estimated',0); set('FixedCostAccrual',3); }
    else if(txt(el,'WBS')===txt(el,'OutlineNumber')) set('WBS',outline);
    set('Manual', t.manual?1:0);
    set('OutlineNumber',outline); set('OutlineLevel',t.level);
    const ela = !sum && t.elapsed;
    const durMin = sum ? workDaysBetween(t.s,t.f)*mpd : ela ? t.dur*1440 : t.dur*mpd;
    if(changed || fresh){
      set('Start',isoDT(t.s,sMin)); set('Finish',isoDT(fDay,fMin));
      set('Duration', isoDur(durMin));
      const df=+txt(el,'DurationFormat')||7, base=df>=35?df-32:df, isE=[4,6,8,10,12].includes(base);
      if(ela && !isE) set('DurationFormat',8); else if(!ela && isE) set('DurationFormat',7);
      if(t.manual && !sum){ set('ManualStart',isoDT(t.s,sMin)); set('ManualFinish',isoDT(fDay,fMin)); set('ManualDuration',isoDur(durMin)); }
      else removeKids(el,'ManualStart','ManualFinish','ManualDuration');
    }
    set('Milestone', (ms || (t.milestone && !sum))?1:0); set('Summary', sum?1:0);
    if(changed || fresh){
      removeKids(el,'EarlyStart','EarlyFinish','LateStart','LateFinish','StartVariance','FinishVariance','FreeSlack','TotalSlack','StartSlack','FinishSlack','Critical','TimephasedData');
      if(!sum) removeKids(el,'Work','RegularWork','RemainingWork','Cost','RemainingCost','WorkVariance');
    }
    const pct=Math.round(t.pct);
    set('PercentComplete',pct);
    if(!sum && (fresh || changed || !t.orig || t.orig.pct!==t.pct)){
      const act=durMin*pct/100;
      if(pct>0){ set('ActualStart',isoDT(t.s,sMin)); set('ActualDuration',isoDur(act)); set('PercentWorkComplete',pct); } else removeKids(el,'ActualStart','ActualDuration','ActualWork','PercentWorkComplete','Stop','Resume');
      if(pct>=100){ const af=isoDT(fDay,fMin); set('ActualFinish',af); set('Stop',af); set('Resume',af); } else removeKids(el,'ActualFinish');
      set('RemainingDuration',isoDur(durMin-act));
      if(kid(el,'Work') && !changed){
        const wMin=isoMin(txt(el,'Work')) || durMin;
        set('ActualWork', isoDur(wMin*pct/100));
        set('RemainingWork', isoDur(Math.max(0, wMin - wMin*pct/100)));
      }
    }
    set('ConstraintType',t.ctype);
    if(hasCal(t.cal)) set('CalendarUID',t.cal); else if(kid(el,'CalendarUID')) set('CalendarUID',-1);
    if(fresh || !t.orig || t.orig.ctype!==t.ctype || t.orig.cdate!==t.cdate){
      if(t.ctype>1 && t.cdate!=null) set('ConstraintDate', isoDT(t.cdate, [3,5,7].includes(t.ctype)?DF:DS)); else removeKids(el,'ConstraintDate');
    }
    if(t.notes) set('Notes',t.notes); else removeKids(el,'Notes');
    const oldLinks=new Map(kids(el,'PredecessorLink').map(pl=>[linkKey(pl),pl]));
    removeKids(el,'PredecessorLink');
    for(const p of t.preds){
      const keep = p.rawKey && oldLinks.get(p.rawKey);
      if(keep){ insertOrdered(el,keep,TASK_ORDER); continue; }         // unchanged link: written back exactly as read
      const P=IX.byUid.get(p.uid); if(!P) continue;
      let lagMin, fmt;
      if(p.unit==='ed'){ lagMin=p.lag*1440; fmt=8; }
      else if(p.unit==='%'){ lagMin=Math.max(0,P.dur)*p.lag/100*mpd; fmt=7; }   // new % lags are saved as the equivalent working days
      else { lagMin=p.lag*mpd; fmt=7; }
      const pl=mk(doc,'PredecessorLink',{PredecessorUID:p.uid, Type:p.type, CrossProject:p.ext?1:0, LinkLag:Math.round(lagMin*10), LagFormat:fmt});
      insertOrdered(el,pl,TASK_ORDER);
    }
    tasksEl.appendChild(el);
  });

  writeProjectFields(doc, root, tasksEl);
  // ---------- resources ----------
  let resEl=kid(root,'Resources'); if(!resEl){ resEl=doc.createElementNS(NS,'Resources'); insertOrdered(root,resEl,PROJ_ORDER); }
  const existingRes=new Set(kids(resEl,'Resource').map(e=>+txt(e,'UID')));
  let rid=Math.max(0,...kids(resEl,'Resource').map(e=>+txt(e,'ID')||0));
  for(const r of S.resources){ if(!existingRes.has(r.uid)) resEl.appendChild(mk(doc,'Resource',{UID:r.uid, ID:++rid, Name:r.name, Type:1, IsNull:0, Initials:r.name.slice(0,1).toUpperCase(), MaxUnits:'1.00'})); }

  // ---------- assignments ----------
  let asgEl=kid(root,'Assignments'); if(!asgEl){ asgEl=doc.createElementNS(NS,'Assignments'); insertOrdered(root,asgEl,PROJ_ORDER); }
  const allA=kids(asgEl,'Assignment');
  let auid=Math.max(0,...allA.map(e=>+txt(e,'UID')||0));
  const byTask=new Map(); for(const a of allA){ const tu=+txt(a,'TaskUID'); if(!byTask.has(tu)) byTask.set(tu,[]); byTask.get(tu).push(a); }
  const live=new Set(S.tasks.map(t=>t.uid));
  for(const [tu,arr] of byTask){ if(!live.has(tu) && tu!==0) arr.forEach(a=>a.remove()); }
  const ASG_ORDER='UID TaskUID ResourceUID PercentWorkComplete ActualCost ActualFinish ActualOvertimeCost ActualOvertimeWork ActualStart ActualWork ACWP Confirmed Cost CostRateTable CostVariance CV Delay Finish FinishVariance HasFixedRateUnits FixedMaterial LevelingDelay LevelingDelayFormat LinkedFields Milestone Notes Overallocated OvertimeCost OvertimeWork PeakUnits RegularWork RemainingCost RemainingOvertimeCost RemainingOvertimeWork RemainingWork ResponsePending Start Stop Resume StartVariance Summary SV Units UpdateNeeded VAC Work WorkContour BCWS BCWP BookingType ActualWorkProtected ActualOvertimeWorkProtected CreationDate ExtendedAttribute Baseline TimephasedData'.split(' ');
  for(const t of S.tasks){
    const arr=byTask.get(t.uid)||[];
    const resKey=[...t.res].sort().join(',');
    const pctChanged = !t.orig || t.orig.pct !== t.pct;
    const ms=isMs(t), aIsMorningEla=!isSum(t)&&t.elapsed&&!t.atEnd, aSMin=(ms||t.elapsed)&&t.atEnd?DF:DS, aFMin=ms?(t.atEnd?DF:DS):(aIsMorningEla?DS:DF), aFDay=aIsMorningEla?t.f+1:t.f;
    if(t.orig && !timingChanged(t) && t.orig.res===resKey){
      if(ms && arr.length){
        const mIso = isoDT(t.s, aSMin), pct = Math.max(0, Math.min(100, Math.round(t.pct || 0)));
        for(const a of arr){
          if(txt(a,'Start') !== txt(a,'Finish')){
            setChild(a,'Start',mIso,ASG_ORDER); setChild(a,'Finish',mIso,ASG_ORDER);
            if(pct > 0) setChild(a,'ActualStart',mIso,ASG_ORDER);
            if(pct >= 100){ setChild(a,'ActualFinish',mIso,ASG_ORDER); setChild(a,'Stop',mIso,ASG_ORDER); setChild(a,'Resume',mIso,ASG_ORDER); }
            else { setChild(a,'Stop',mIso,ASG_ORDER); setChild(a,'Resume',mIso,ASG_ORDER); }
          }
        }
      }
      if(pctChanged && !isSum(t)){
        const pct = Math.max(0, Math.min(100, Math.round(t.pct || 0)));
        for(const a of arr){
          const u = parseFloat(txt(a,'Units') || '1') || 1;
          const baseWork = isoMin(txt(a,'Work')) || ((t.elapsed ? t.dur * 1440 : t.dur * mpd) * u);
          const actMin = baseWork * pct / 100;
          const remMin = Math.max(0, baseWork - actMin);
          if(baseWork > 0){
            setChild(a,'Work',isoDur(baseWork),ASG_ORDER);
            setChild(a,'RegularWork',isoDur(baseWork),ASG_ORDER);
            setChild(a,'ActualWork',isoDur(actMin),ASG_ORDER);
            setChild(a,'RemainingWork',isoDur(remMin),ASG_ORDER);
          } else {
            removeKids(a,'ActualWork','RemainingWork');
          }
          setChild(a,'PercentWorkComplete',pct,ASG_ORDER);
          if(pct > 0) setChild(a,'ActualStart',txt(a,'Start')||isoDT(t.s,aSMin),ASG_ORDER);
          else removeKids(a,'ActualStart');
          if(pct >= 100){
            const af = txt(a,'Finish')||isoDT(aFDay,aFMin);
            setChild(a,'ActualFinish',af,ASG_ORDER);
            setChild(a,'Stop',af,ASG_ORDER);
            setChild(a,'Resume',af,ASG_ORDER);
          } else {
            removeKids(a,'ActualFinish');
            if(pct === 0){ const st=txt(a,'Start')||isoDT(t.s,aSMin); setChild(a,'Stop',st,ASG_ORDER); setChild(a,'Resume',st,ASG_ORDER); }
          }
        }
      }
      continue;   // untouched dates & resources — preserved existing assignment UIDs
    }
    const units=new Map(arr.map(a=>[+txt(a,'ResourceUID'), txt(a,'Units')||'1']));
    arr.filter(a=>+txt(a,'ResourceUID')>0 || t.res.length).forEach(a=>a.remove());
    if(isSum(t)) continue;
    for(const r of t.res){
      const uStr = units.get(r) || '1', u = parseFloat(uStr) || 1;
      const workMin = ms ? 0 : (t.elapsed ? t.dur * 1440 : t.dur * mpd) * u;
      const pct = Math.max(0, Math.min(100, Math.round(t.pct || 0)));
      const actMin = workMin * pct / 100;
      const remMin = Math.max(0, workMin - actMin);
      const sIso = isoDT(t.s, aSMin), fIso = isoDT(aFDay, aFMin);
      const asgFields = {
        UID:++auid, TaskUID:t.uid, ResourceUID:r, Units:uStr,
        Start:sIso, Finish:fIso,
        Work:isoDur(workMin), RegularWork:isoDur(workMin),
        ActualWork:isoDur(actMin), RemainingWork:isoDur(remMin),
        PercentWorkComplete:pct
      };
      if(pct > 0) asgFields.ActualStart = sIso;
      if(pct >= 100){ asgFields.ActualFinish = fIso; asgFields.Stop = fIso; asgFields.Resume = fIso; }
      asgEl.appendChild(mk(doc,'Assignment', asgFields));
    }
  }

  // ---------- timeline selection (read back by this app) ----------
  for(const n of [...root.childNodes]) if(n.nodeType===8 && n.data.trim().startsWith('mppweb:')) n.remove();
  for(const n of [...root.childNodes]) if(n.nodeType===8 && n.data.trim().startsWith('mppweb-src:')) n.remove();
  // XML comments may not contain "--": escape inside the JSON
  root.insertBefore(doc.createComment('mppweb:'+JSON.stringify(appMeta()).replace(/--/g,'-\\u002d')), root.firstChild);

  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' + new XMLSerializer().serializeToString(root);
}
/* ---------- Windows one-click .mpp converter script (PowerShell + .cmd launcher) ----------
   Project XML has no place for formatting, columns or the timeline, so saving can also write a
   Windows script (.ps1 + double-click .cmd) that opens the XML in Microsoft Project via COM,
   restores columns, colours and timeline bars, saves as native .mpp, and leaves it open for review. */
const MSP_FIELD = { id:'ID', ind:'Indicators', pct:'% Complete', name:'Name', dur:'Duration', start:'Start', finish:'Finish',
  preds:'Predecessors', succs:'Successors', res:'Resource Names', notes:'Notes', slack:'Total Slack', tcal:'Task Calendar',
  wbs:'WBS', mode:'Task Mode', ctype:'Constraint Type', cdate:'Constraint Date' };
function projectConverterScripts(xmlFileName){
  const psStr = v => "'" + String(v ?? '').replace(/'/g, "''").replace(/[\r\n]+/g, ' ') + "'";
  const rgb = h => {
    const m = /^#?([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(h || '');
    return m ? `(Rgb ${parseInt(m[1],16)} ${parseInt(m[2],16)} ${parseInt(m[3],16)})` : null;
  };
  const fontArgs = st => {
    const a = [];
    const c = rgb(st.c), bg = rgb(st.bg);
    if(c) a.push(`Color = ${c}`);
    if(bg) a.push(`CellColor = ${bg}`);
    if(st.b) a.push('Bold = $true');
    if(st.i) a.push('Italic = $true');
    return a.length ? `@{ ${a.join('; ')} }` : null;
  };
  const view = S.mspView || 'Gantt Chart';

  // 1. Columns
  const cols = S.cols.filter(c=>!c.hidden && MSP_FIELD[c.k]);
  const colLines = [];
  if(cols.length){
    cols.forEach((c, i) => {
      const first = i === 0 ? 'Create = $true; OverwriteExisting = $true; LockFirstColumn = $true; ' : '';
      colLines.push(`  Try-Msp 'TableEditEx' @{ Name = 'WinMPP'; TaskTable = $true; ${first}NewFieldName = ${psStr(MSP_FIELD[c.k])}; Width = ${Math.max(4, Math.round(c.w/7.5))}; ShowInMenu = $true }`);
    });
    colLines.push("  Try-Msp 'TableApply' @{ Name = 'WinMPP' }");
  }

  // 2. Text colour, fill, bold, italic & Gantt bar colours
  const fmtLines = [], barLines = [];
  const rowGroups = new Map(), cellGroups = new Map();
  const addTo = (m, key, id) => { if(!m.has(key)) m.set(key, []); m.get(key).push(id); };
  S.tasks.forEach((t, i) => {
    const id = i + 1, f = t.fmt;
    if(!f) return;
    const rowArgs = f.row && fontArgs(f.row);
    if(rowArgs) addTo(rowGroups, rowArgs, id);
    for(const [k, st] of Object.entries(f.cells || {})){
      const fa = MSP_FIELD[k] && fontArgs(st);
      if(fa) addTo(cellGroups, MSP_FIELD[k] + '\t' + fa, id);
    }
    const bar = rgb(f.bar);
    // GanttBarFormatEx's "TaskID" is the task's Unique ID
    if(bar) barLines.push(`  Try-Msp 'GanttBarFormatEx' @{ TaskID = ${t.uid}; ${(t.milestone||isMs(t))?'StartColor':'MiddleColor'} = ${bar} }`);
  });
  const runsOf = ids => { const r=[]; for(const id of ids){ const last=r[r.length-1]; if(last && id===last[1]+1) last[1]=id; else r.push([id,id]); } return r; };
  for(const [fa, ids] of rowGroups) for(const [a, b] of runsOf(ids)){
    fmtLines.push(`  Try-Msp 'SelectRow' @{ Row = (${a} + $rOff); RowRelative = $false }`);
    if(b > a) fmtLines.push(`  Try-Msp 'SelectRow' @{ Row = (${b} + $rOff); RowRelative = $false; Extend = $true }`);
    fmtLines.push(`  Try-Msp 'Font32Ex' ${fa}`);
  }
  for(const [key, ids] of cellGroups){
    const [field, fa] = key.split('\t');
    for(const [a, b] of runsOf(ids)){
      fmtLines.push(`  Try-Msp 'SelectTaskField' @{ Row = (${a} + $rOff); Column = ${psStr(field)}; RowRelative = $false }`);
      if(b > a) fmtLines.push(`  Try-Msp 'SelectTaskField' @{ Row = (${b} + $rOff); Column = ${psStr(field)}; RowRelative = $false; Extend = $true }`);
      fmtLines.push(`  Try-Msp 'Font32Ex' ${fa}`);
    }
  }

  // 3. Timeline bars & items
  const idOf = new Map(S.tasks.map((t, i) => [t.uid, i + 1]));
  const boxes = S.tl.boxes.filter(b => b.items.some(it => idOf.has(it.uid)));
  const dateArg = n => { const [y, m, d] = isoDate(n).split('-').map(Number); return `(Get-Date -Year ${y} -Month ${m} -Day ${d} -Hour 0 -Minute 0 -Second 0)`; };
  const tlBarLines = [], tlItemLines = [];
  if(boxes.length){
    tlBarLines.push(
      "  Try-Msp 'ViewApply' @{ Name = 'Timeline' }",
      "  $tlBase = 1",
      "  try { if (Invoke-Msp $app 'TimelineBarSetLabel' @{ TimelineLable = 'Timeline'; BarIndex = 0 }) { $tlBase = 0 } } catch {}"
    );
    for(let k = 1; k < boxes.length; k++) tlBarLines.push(`  Try-Msp 'InsertTimelineBar' @{ BarIndex = ($tlBase + ${k-1}) }`);
    boxes.forEach((b, k) => {
      tlBarLines.push(`  Try-Msp 'TimelineBarSetLabel' @{ TimelineLable = ${psStr(b.name || 'Timeline')}; BarIndex = ($tlBase + ${k}) }`);
      if(b.from != null && b.to != null) tlBarLines.push(`  Try-Msp 'TimelineBarDateRange' @{ CustomDates = $true; StartDate = ${dateArg(b.from)}; FinishDate = ${dateArg(b.to)}; BarIndex = ($tlBase + ${k}) }`);
    });
    boxes.forEach((b, k) => {
      for(const it of b.items){
        if(idOf.has(it.uid)) tlItemLines.push(`  Add-ToTimeline -Uid ${it.uid} -Bar ${k}`);
      }
    });
  }

  const safeXml = xmlFileName || ((S.fileName || S.title || 'project').replace(/\.[^.]+$/, '') + '.xml');
  const ps = [
    `# WinMPP - One-click converter to native Microsoft Project (.mpp) for: ${String(S.title || '').replace(/[\r\n]+/g, ' ')}`,
    '# Double-click the matching .cmd file on Windows (or right-click this .ps1 -> Run with PowerShell).',
    '$ErrorActionPreference = "Stop"',
    '',
    'function Rgb([int]$r, [int]$g, [int]$b) { return [int]($r + ($g * 256) + ($b * 65536)) }',
    '',
    'function Invoke-Msp {',
    '  param([object]$Target, [string]$Method, [hashtable]$NamedArgs = @{})',
    '  $names = [string[]]@($NamedArgs.Keys)',
    '  $vals  = [object[]]@($names | ForEach-Object { $NamedArgs[$_] })',
    '  return $Target.GetType().InvokeMember($Method, [System.Reflection.BindingFlags]::InvokeMethod, $null, $Target, $vals, $null, $null, $names)',
    '}',
    '',
    'function Try-Msp([string]$Method, [hashtable]$NamedArgs = @{}) {',
    '  try { [void](Invoke-Msp $script:app $Method $NamedArgs) } catch {}',
    '}',
    '',
    `$xmlName = ${psStr(safeXml)}`,
    '$xmlPath = Join-Path $PSScriptRoot $xmlName',
    'if (-not (Test-Path -LiteralPath $xmlPath)) {',
    '  $fallback = ([System.IO.Path]::GetFileNameWithoutExtension($PSCommandPath) -replace " - Convert to MPP$", "") + ".xml"',
    '  $xmlPath = Join-Path $PSScriptRoot $fallback',
    '}',
    'if (-not (Test-Path -LiteralPath $xmlPath)) {',
    '  Write-Error "Could not find $xmlName in $PSScriptRoot"',
    '  exit 1',
    '}',
    '$mppPath = [System.IO.Path]::ChangeExtension($xmlPath, ".mpp")',
    '',
    'function Connect-MsProject {',
    '  try { return [Runtime.InteropServices.Marshal]::GetActiveObject("MSProject.Application") } catch {}',
    '  try { return (New-Object -ComObject MSProject.Application) } catch {}',
    '  Write-Host "Starting Microsoft Project directly (COM activation fallback)..."',
    '  $exe = $null',
    '  foreach ($p in @(',
    '    "$env:ProgramFiles\\Microsoft Office\\root\\Office16\\WINPROJ.EXE",',
    '    "${env:ProgramFiles(x86)}\\Microsoft Office\\root\\Office16\\WINPROJ.EXE",',
    '    "$env:ProgramFiles\\Microsoft Office\\Office16\\WINPROJ.EXE",',
    '    "${env:ProgramFiles(x86)}\\Microsoft Office\\Office16\\WINPROJ.EXE"',
    '  )) { if (Test-Path -LiteralPath $p) { $exe = $p; break } }',
    '  if ($exe) { Start-Process -FilePath $exe } else { Start-Process -FilePath "winproj.exe" }',
    '  for ($i = 0; $i -lt 40; $i++) {',
    '    Start-Sleep -Milliseconds 500',
    '    try { return [Runtime.InteropServices.Marshal]::GetActiveObject("MSProject.Application") } catch {}',
    '  }',
    '  throw "Could not connect to Microsoft Project. Make sure Project is installed, no startup/sign-in dialog is blocking it, and both Project and this script run at the same privilege level (not Administrator)."',
    '}',
    '',
    'Write-Host "Opening $xmlPath in Microsoft Project..."',
    '$script:app = Connect-MsProject',
    '$app.Visible = $true',
    '$app.DisplayAlerts = $false',
    '',
    'try {',
    '  $step = "FileOpenEx"',
    '  try {',
    '    [void](Invoke-Msp $app "FileOpenEx" @{ Name = $xmlPath; FormatID = "MSProject.XML" })',
    '  } catch {',
    '    try { [void](Invoke-Msp $app "FileOpenEx" @{ Name = $xmlPath }) } catch { [void]$app.FileOpen($xmlPath) }',
    '  }',
    '',
    '  $tlBase = 1; $tlTried = 0; $tlFailed = 0; $tlFirstError = ""',
    '  function Add-ToTimeline([int]$Uid, [int]$Bar) {',
    '    $script:tlTried++',
    '    try {',
    '      $ok = Invoke-Msp $script:app "TaskOnTimelineEx" @{ TaskID = $Uid; Remove = $false; TimelineViewName = "Timeline"; ShowDialog = $false; BarIndex = ($script:tlBase + $Bar) }',
    '      if (-not $ok) { $script:tlFailed++; if (-not $script:tlFirstError) { $script:tlFirstError = "unique ID $Uid returned False" } }',
    '    } catch {',
    '      $script:tlFailed++; if (-not $script:tlFirstError) { $script:tlFirstError = "unique ID $Uid`: $($_.Exception.Message)" }',
    '    }',
    '  }',
    '',
    '  function Apply-GanttView {',
    `    try { [void](Invoke-Msp $script:app 'ViewApply' @{ Name = ${psStr(view)} }) } catch { Try-Msp 'ViewApply' @{ Name = 'Gantt Chart' } }`,
    "    Try-Msp 'FilterApply' @{ Name = 'All Tasks' }",
    "    Try-Msp 'GroupApply' @{ Name = 'No Group' }",
    "    Try-Msp 'OutlineShowAllTasks' @{}",
    '  }',
    ''
  ];

  if(tlBarLines.length){
    ps.push(
      '  $app.StatusBar = "WinMPP: restoring timeline bars..."',
      ...tlBarLines,
      "  Try-Msp 'ViewApply' @{ Name = 'Gantt with Timeline' }",
      '  try { if ($app.ActiveWindow.TopPane.View.Name -eq "Timeline") { $app.ActiveWindow.BottomPane.Activate() } else { $app.ActiveWindow.TopPane.Activate() } } catch {}',
      '  Apply-GanttView',
      '  $app.StatusBar = "WinMPP: adding timeline items..."',
      ...tlItemLines,
      ''
    );
  }

  ps.push(
    '  try { $app.OpenUndoTransaction("WinMPP restore look") } catch {}',
    '  try { $app.Calculation = 0 } catch {}', // pjManual
    '  try { $app.ScreenUpdating = $false } catch {}'
  );
  if(!tlBarLines.length) ps.push('  Apply-GanttView');
  ps.push(
    '  $rOff = 0',
    "  Try-Msp 'SelectRow' @{ Row = 1; RowRelative = $false }",
    '  try { if ($app.ActiveSelection.Tasks.Item(1).ID -eq 0) { $rOff = 1 } } catch {}'
  );
  if(colLines.length){
    ps.push('  $app.StatusBar = "WinMPP: applying columns..."', ...colLines);
  }
  if(fmtLines.length){
    ps.push('  $app.StatusBar = "WinMPP: applying text and cell colours..."', ...fmtLines);
  }
  if(barLines.length){
    ps.push('  $app.StatusBar = "WinMPP: applying bar colours..."', ...barLines);
  }
  ps.push(
    '  $app.StatusBar = $false',
    '  try { $app.Calculation = -1 } catch {}', // pjAutomatic
    '  try { $app.ScreenUpdating = $true } catch {}',
    '  try { $app.CloseUndoTransaction() } catch {}',
    "  Try-Msp 'SelectBeginning' @{}",
    '',
    '  $step = "FileSaveAs"',
    '  Write-Host "Saving native Microsoft Project file: $mppPath"',
    '  try {',
    '    [void](Invoke-Msp $app "FileSaveAs" @{ Name = $mppPath; Format = 0 })',
    '  } catch {',
    '    [void]$app.FileSaveAs($mppPath)',
    '  }',
    '  $app.DisplayAlerts = $true',
    '  $app.Visible = $true',
    '  Write-Host "Done! Saved $mppPath and left open in Microsoft Project for review."',
    '  if ($tlTried -gt 0) { Write-Host "Timeline: $($tlTried - $tlFailed) of $tlTried items added." }',
    '} catch {',
    '  try { $app.DisplayAlerts = $true; $app.ScreenUpdating = $true } catch {}',
    '  $detail = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }',
    '  Write-Error "WinMPP conversion failed at $step`: $detail"',
    '  exit 1',
    '}',
    ''
  );

  const cmd = [
    '@echo off',
    'setlocal',
    'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dpn0.ps1"',
    'if errorlevel 1 (',
    '  echo.',
    '  echo Conversion failed. See the error message above.',
    '  pause',
    ')',
    ''
  ].join('\r\n');

  return { ps1: ps.join('\r\n'), cmd };
}

/* ---------- MPPWriter native formatting JSON (colours, bar overrides, Timeline, columns) ---------- */
const MPP_FIELD_ID = {
  id: 0x0B400017, ind: 0x0B4000CD, mode: 0x0B400501, name: 0x0B40000E,
  dur: 0x0B400507, start: 0x0B400505, finish: 0x0B400506, pct: 0x0B400020,
  preds: 0x0B40002F, succs: 0x0B400030, res: 0x0B400031, wbs: 0x0B400010, notes: 0x0B40005E
};
function buildMppStyles(hasTemplate){
  const toStyle = st => {
    const o = {};
    if(st.b) o.bold = true;
    if(st.i) o.italic = true;
    if(st.c) o.textColor = st.c;
    if(st.bg) o.backgroundColor = st.bg;
    return Object.keys(o).length ? o : null;
  };
  const cellStyles = [], taskBarStyles = [], clearedTaskUIDs = [];
  for(const t of S.tasks){
    const newlyCompleted = !isSum(t) && t.pct >= 100 && (!t.orig || t.orig.pct < 100);
    // In template mode, preserve original MS Project binary formatting verbatim unless this task was formatted/added/completed in WinMPP
    if(hasTemplate && !t.fmtDirty && !t.isNew && !newlyCompleted) continue;
    // Purge old template cell/bar formatting records for any task whose formatting was modified or cleared in WinMPP
    if(hasTemplate && t.fmtDirty) clearedTaskUIDs.push(t.uid);
    const f = t.fmt || {};
    const rowSrc = f.row ? {...f.row} : {};
    // Grey out the entire row for 100%-complete leaf tasks (matching WinMPP's UI) unless another text colour is set
    if(!isSum(t) && t.pct >= 100 && !rowSrc.c) rowSrc.c = '#A5A5A5';
    const rs = toStyle(rowSrc);
    if(rs) cellStyles.push({ taskUID: t.uid, fieldID: null, style: rs });
    for(const [k, st] of Object.entries(f.cells || {})){
      const fid = MPP_FIELD_ID[k];
      const cs = fid && toStyle(st);
      if(cs) cellStyles.push({ taskUID: t.uid, fieldID: fid, style: cs });
    }
    if(f.bar){
      if(t.milestone || isMs(t)) taskBarStyles.push({ taskUID: t.uid, startShape: 3, startType: 0, startColor: f.bar });
      else taskBarStyles.push({ taskUID: t.uid, middleColor: f.bar });
    }
  }
  const live = new Set(S.tasks.map(t => t.uid));
  const boxes = (S.tl && S.tl.boxes || []).filter(b => b.items && b.items.some(it => live.has(it.uid)));
  let timeline = null;
  if(boxes.length){
    const items = [];
    boxes.forEach((b, k) => {
      for(const it of b.items){
        if(!live.has(it.uid)) continue;
        const entry = { taskUID: it.uid, displayAsCallout: !!it.callout, barIndex: k + 1 };
        if(it.lane != null && it.lane >= 0) entry.lane = it.lane;
        if(it.color) entry.fillColor = it.color;
        items.push(entry);
      }
    });
    if(items.length){
      timeline = {
        showDates: true, showToday: true, showTaskProgress: true,
        barLabels: boxes.map(b => b.name || 'Timeline'),
        barStartDates: boxes.map(b => b.from != null ? isoDate(b.from).replace(/-/g, '/') : ''),
        barFinishDates: boxes.map(b => b.to != null ? isoDate(b.to).replace(/-/g, '/') : ''),
        items
      };
    }
  }
  let columns = null;
  if(!hasTemplate){
    const visCols = S.cols.filter(c => !c.hidden && MPP_FIELD_ID[c.k]);
    if(visCols.length){
      columns = visCols.map(c => ({
        fieldID: MPP_FIELD_ID[c.k],
        width: Math.max(4, Math.round(c.w / 7.5)),
        title: (COLDEF[c.k] && COLDEF[c.k].t) || c.k
      }));
    }
  }
  const out = { normalizeMacFonts: true, stripBaselineColumns: true };
  if(clearedTaskUIDs.length) out.clearedTaskUIDs = clearedTaskUIDs;
  if(cellStyles.length) out.cellStyles = cellStyles;
  if(taskBarStyles.length) out.taskBarStyles = taskBarStyles;
  if(timeline) out.timeline = timeline;
  if(columns) out.columns = columns;
  return out;
}

