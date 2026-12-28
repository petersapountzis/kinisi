const $ = (selector, parent = document) => parent.querySelector(selector);
const days = $('#days'), status = $('#status'), editor = $('#editor'), form = $('#workout-form');
let week = monday(new Date()), workouts = [], activities = [], plans = [], editing = null, editingPlan = null, selectedActivity = null, view = 'week', month = new Date(new Date().getFullYear(), new Date().getMonth(), 1), requestSequence = 0, candidateSequence = 0;
function localDate(d) { return `${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,'0')}-${String(d.getDate()).padStart(2,'0')}`; }
function monday(d) { const result = new Date(d.getFullYear(),d.getMonth(),d.getDate()); result.setDate(result.getDate() - (result.getDay()+6)%7); return result; }
function addDays(d,n) { const result = new Date(d); result.setDate(result.getDate()+n); return result; }
function escapeHTML(s) { const e=document.createElement('span');e.textContent=s;return e.innerHTML; }
let anatomyRevision=0;
function selectTrainingDay(date) {
 const suffix=date?' · '+date.toLocaleDateString(undefined,{weekday:'short'}):'';
 $('.muscle-section h2').textContent='Estimated muscle targets'+suffix;
 $('#days-heading').textContent='Sessions'+suffix;
 renderDays(date||week,date||addDays(week,6),'week');
 renderMuscleTargets(requestSequence,date?workouts.filter(w=>w.date===localDate(date)):workouts);
}
let suggestions=[];
async function loadWeek() {
 const requestedView=view, sequence=++requestSequence;
 const today=new Date(), forecast=view==='forecast';
 const start=forecast?today:view==='week'?week:month;
 const end=view==='month'?new Date(month.getFullYear(),month.getMonth()+1,0):addDays(start,6);
 const from=localDate(start),to=localDate(end);
 $('.muscle-section h2').textContent='Estimated muscle targets';
 $('#view-heading').textContent=forecast?'Next seven days':view==='month'?'Monthly history':from===localDate(monday(today))?'This week':'Week view';
 $('#week-range').textContent=view==='month'?start.toLocaleDateString(undefined,{month:'long',year:'numeric'}):
   start.toLocaleDateString(undefined,{month:'short',day:'numeric'})+' – '+end.toLocaleDateString(undefined,{month:'short',day:'numeric',year:'numeric'});
 for(const id of ['week','month','forecast']){
  const tab=$('#view-'+id);
  if(view===id)tab.setAttribute('aria-current','page');else tab.removeAttribute('aria-current');
 }
 $('.training').classList.toggle('forecasting',forecast);
 $('#forecast-note').hidden=!forecast;
 $('#days-heading').textContent=forecast?'Training schedule':'Sessions';
 status.textContent='Loading…';
 window.KinisiReact.clearWeek();
 $('#muscle-list').replaceChildren();$('#body-maps').replaceChildren();$('#muscle-status').textContent='';
 window.KinisiReact.renderSummary({time:'—',miles:'—',volume:'—',sets:'—'});
 const read=async url=>{
  const response=await fetch(url);
  if(!response.ok)throw Error('Could not load activities. Try again.');
  return response.json();
 };
 const showSuggestions=view!=='month' && to>=localDate(today) && from<=localDate(addDays(today,6));
 const prediction=showSuggestions?read('/api/forecast?from='+localDate(today)).catch(()=>null):[];
 try {
  const data=await Promise.all(['workouts','activities','plans'].map(key=>read('/api/'+key+'?from='+from+'&to='+to)));
  if(sequence!==requestSequence)return;
  [workouts,activities,plans]=data;
  plans=kinisiDashboard.visiblePlans(plans,activities);
  suggestions=[];
  if(!forecast){
   renderTotals(workouts,activities);
   renderMuscleTargets(sequence,workouts);
   loadActivityCalendar(sequence);
  }
  const proposed=await prediction;
  if(sequence!==requestSequence)return;
  suggestions=proposed||[];
  renderDays(start,end,requestedView);
  status.textContent=proposed===null?'Suggestions unavailable. Your saved sessions are below.':'';
 }catch(error){if(sequence===requestSequence)status.textContent=error.message;}
}
function reviewSuggestion(draft){
 window.KinisiReact.review(draft,date=>{
  week=monday(new Date(date+'T12:00:00'));
  loadWeek();
 });
}
function renderTotals(workouts,activities){
 const t=kinisiDashboard.totals(workouts,activities),totalMinutes=t.seconds===null?null:Math.round(t.seconds/60),hours=totalMinutes===null?null:Math.floor(totalMinutes/60),minutes=totalMinutes===null?null:totalMinutes%60;
 window.KinisiReact.renderSummary({start:week,view,activities,workouts,onSelectDay:selectTrainingDay,time:t.seconds===null?'—':`${hours}h ${String(minutes).padStart(2,'0')}m`,miles:t.meters===null?'—':(t.meters/1609.344).toFixed(1),volume:Math.round(t.volume).toLocaleString(),sets:t.sets.toLocaleString()});
}
async function loadActivityCalendar(sequence){
 const end=new Date(),start=addDays(end,-363),from=localDate(start),to=localDate(end),grid=$('#calendar-grid'),message=$('#calendar-status');grid.replaceChildren();$('#calendar-summary').textContent='';message.textContent='Loading activity…';
 try{const [wr,ar]=await Promise.all([fetch(`/api/workouts?from=${from}&to=${to}`),fetch(`/api/activities?from=${from}&to=${to}`)]);if(!wr.ok||!ar.ok)throw new Error();const [ws,as]=await Promise.all([wr.json(),ar.json()]);if(sequence!==requestSequence)return;const counts=kinisiDashboard.activityDays(ws,as),offset=(start.getDay()+6)%7,first=addDays(start,-offset),total=offset+364,columns=Math.ceil(total/7);grid.style.gridTemplateColumns=`repeat(${columns}, 10px)`;for(let i=0;i<columns*7;i++){const date=addDays(first,i),key=localDate(date),square=document.createElement('span');square.className='calendar-cell';if(i<offset||i>=total)square.classList.add('outside');else{const n=counts.get(key)||0;square.dataset.level=String(Math.min(n,3));square.title=`${key}: ${n} ${n===1?'activity':'activities'}`;}grid.append(square);}message.textContent='';$('#calendar-summary').textContent=`${counts.size} active ${counts.size===1?'day':'days'} in the last 52 weeks.`;$('.calendar-scroll').scrollLeft=$('.calendar-scroll').scrollWidth;
 }catch{if(sequence===requestSequence)message.textContent='Could not load activity history.';}
}
function renderDays(start,end,requestedView){
 window.KinisiReact.renderWeek({start,end,view:requestedView,suggestions,onReview:reviewSuggestion,workouts,activities,plans,onWorkout:openEditor,onActivity:openActivity,onPlan:openPlan,activitySummary,duration,isComplete:kinisiDashboard.isComplete});
}
let editingFood=null, foodRequest=0;
const foodView=$('#food-view'),foodForm=$('#food-form'),foodDialog=$('#food-dialog');
async function showFood(){view='food';$('#training-actions').hidden=true;++requestSequence;$('.training').hidden=true;$('#view-forecast').removeAttribute('aria-current');foodView.hidden=false;$('#view-week').removeAttribute('aria-current');$('#view-month').removeAttribute('aria-current');$('#view-food').setAttribute('aria-current','page');if(!$('#food-date').value)$('#food-date').value=localDate(new Date());await loadFood();}
async function loadFood(){const seq=++foodRequest,date=$('#food-date').value;$('#food-status').textContent='Loading…';$('#food-list').replaceChildren();try{const response=await fetch(`/api/food?from=${date}&to=${date}`);if(!response.ok)throw new Error('Could not load food notes. Try again.');const items=await response.json();if(seq!==foodRequest)return;$('#food-status').textContent='';if(!items.length){$('#food-status').textContent='No notes for this day.';return;}for(const item of items){const button=document.createElement('button');button.className='food-item';button.type='button';button.textContent=item.description;if(item.protein_g!=null){const detail=document.createElement('small');detail.textContent=`${item.protein_g} g protein`;button.append(detail);}button.onclick=()=>openFood(item);$('#food-list').append(button);}}catch(error){if(seq===foodRequest)$('#food-status').textContent=error.message;}}
function openFood(item=null){editingFood=item;foodForm.reset();$('#food-error').textContent='';$('#food-title').textContent=item?'Edit food note':'Add a food note';$('#delete-food').hidden=!item;foodForm.elements.date.value=item?.date||$('#food-date').value||localDate(new Date());foodForm.elements.description.value=item?.description||'';foodForm.elements.protein_g.value=item?.protein_g??'';foodDialog.showModal();}
$('#new-food').onclick=()=>openFood();$('#close-food').onclick=()=>foodDialog.close();$('#food-date').addEventListener('change',loadFood);
foodForm.addEventListener('submit',async event=>{event.preventDefault();const value=foodForm.elements.protein_g.value;const payload={date:foodForm.elements.date.value,description:foodForm.elements.description.value,protein_g:value===''?null:Number(value)};const button=foodForm.querySelector('[type=submit]');button.disabled=true;$('#food-error').textContent='';try{const response=await fetch(editingFood?`/api/food/${editingFood.id}`:'/api/food',{method:editingFood?'PUT':'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(payload)});if(!response.ok)throw new Error(await response.text());foodDialog.close();$('#food-date').value=payload.date;await loadFood();$('#food-status').textContent='Note saved.';}catch(error){$('#food-error').textContent=error.message||'Could not save note.';}finally{button.disabled=false;}});
$('#delete-food').onclick=async()=>{if(!editingFood||!confirm('Delete this food note?'))return;try{const response=await fetch(`/api/food/${editingFood.id}`,{method:'DELETE'});if(!response.ok)throw new Error('Could not delete note.');foodDialog.close();await loadFood();$('#food-status').textContent='Note deleted.';}catch(error){$('#food-error').textContent=error.message;}};
const planDialog=$('#plan-dialog'), planForm=$('#plan-form');
function openPlan(plan=null){editingPlan=plan;planForm.reset();$('#plan-error').textContent='';$('#plan-title').textContent=plan?'Edit plan':'Plan a session';$('#delete-plan').hidden=!plan;planForm.elements.title.value=plan?.title||'';planForm.elements.date.value=plan?.date||localDate(new Date());planForm.elements.kind.value=plan?.kind||'run';planForm.elements.status.value=plan?.status||'planned';planForm.elements.notes.value=plan?.notes||'';planDialog.showModal();}
$('#new-plan').onclick=()=>openPlan();$('#close-plan').onclick=()=>planDialog.close();
planForm.addEventListener('submit',async event=>{event.preventDefault();const payload={title:planForm.elements.title.value,date:planForm.elements.date.value,kind:planForm.elements.kind.value,status:planForm.elements.status.value,notes:planForm.elements.notes.value};const button=planForm.querySelector('[type=submit]');button.disabled=true;$('#plan-error').textContent='';try{const response=await fetch(editingPlan?`/api/plans/${editingPlan.id}`:'/api/plans',{method:editingPlan?'PUT':'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(payload)});if(!response.ok)throw new Error(await response.text());planDialog.close();week=monday(new Date(`${payload.date}T12:00:00`));month=new Date(Number(payload.date.slice(0,4)),Number(payload.date.slice(5,7))-1,1);await loadWeek();status.textContent='Plan saved.';}catch(error){$('#plan-error').textContent=error.message||'Could not save plan.';}finally{button.disabled=false;}});
$('#delete-plan').onclick=async()=>{if(!editingPlan||!confirm('Delete this planned session?'))return;try{const response=await fetch(`/api/plans/${editingPlan.id}`,{method:'DELETE'});if(!response.ok)throw new Error('Could not delete plan.');planDialog.close();await loadWeek();status.textContent='Plan deleted.';}catch(error){$('#plan-error').textContent=error.message;}};
function isRun(a){return /run/i.test(a.activityType?.typeKey||'');}
function isStrength(a){return /strength|fitness_equipment/i.test(a.activityType?.typeKey||'');}
function distance(a){return a.distance!=null&&a.distance>=0?`${(a.distance/1609.344).toFixed(2)} mi`:null;}
function duration(a){if(a.duration==null||a.duration<0)return null;const secs=Math.round(a.duration),h=Math.floor(secs/3600),m=Math.floor(secs%3600/60),s=secs%60;return h?`${h}:${String(m).padStart(2,'0')}:${String(s).padStart(2,'0')}`:`${m}:${String(s).padStart(2,'0')}`;}
function pace(a){if(!(a.distance>0)||!(a.duration>0))return null;const seconds=Math.round(a.duration/(a.distance/1609.344));return `${Math.floor(seconds/60)}:${String(seconds%60).padStart(2,'0')} /mi`;}
function activitySummary(a){return [isRun(a)?'Run':(a.activityType?.typeKey||'Activity').replaceAll('_',' '),isStrength(a)?null:distance(a),a.runComparison,isRun(a)?pace(a):null,duration(a)].filter(Boolean).join(' · ');}
function openActivity(a){selectedActivity=a;$('#activity-title').textContent=a.activityName||'Garmin activity';$('#activity-date').textContent=`Garmin · ${a.startTimeLocal||'Date unavailable'}`;$('#activity-error').textContent='';$('#activity-notes-form').elements.notes.value=a.notes||'';const stats=$('#activity-stats');stats.replaceChildren();const values=[...(isStrength(a)?[]:[['Distance',distance(a)]]),...(a.runComparison?[['Plan',a.runComparison]]:[]),['Time',duration(a)],...(isRun(a)?[['Pace',pace(a)]]:[]),['Avg heart rate',a.averageHR!=null?`${Math.round(a.averageHR)} bpm`:null],['Max heart rate',a.maxHR!=null?`${Math.round(a.maxHR)} bpm`:null],...(isStrength(a)?[]:[['Elevation gain',a.elevationGain!=null?`${Math.round(a.elevationGain*3.28084)} ft`:null]])];for(const [label,value] of values){const box=document.createElement('div');const dt=document.createElement('dt'),dd=document.createElement('dd');dt.textContent=label;dd.textContent=value||'Not available';box.append(dt,dd);stats.append(box);}$('#activity-dialog').showModal();}
$('#close-activity').onclick=()=>$('#activity-dialog').close();
$('#activity-notes-form').addEventListener('submit',async event=>{event.preventDefault();if(!selectedActivity)return;const button=event.currentTarget.querySelector('[type=submit]');button.disabled=true;try{const response=await fetch(`/api/activities/${selectedActivity.activityId}/notes`,{method:'PUT',headers:{'Content-Type':'application/json'},body:JSON.stringify({notes:event.currentTarget.elements.notes.value})});if(!response.ok)throw new Error('Could not save notes. Try again.');$('#activity-dialog').close();await loadWeek();status.textContent='Notes saved.';}catch(error){$('#activity-error').textContent=error.message;}finally{button.disabled=false;}});
let lastSyncSuccess=null, syncStatusLoaded=false;
const syncToggle=$('#sync-toggle');
function updateSyncIndicator(){
 const message=$('#garmin-status').textContent;
 syncToggle.title=message;
 syncToggle.setAttribute('aria-label','Garmin sync: '+message);
 syncToggle.dataset.state=/failed|unavailable/i.test(message)?'error':message.startsWith('Last synced')?'ready':'waiting';
}
new MutationObserver(updateSyncIndicator).observe($('#garmin-status'),{childList:true});
async function checkGarmin(){
 try{
  const response=await fetch('/api/garmin/status');if(!response.ok)throw new Error();const data=await response.json();const state=data.status||{};
  $('#sync-garmin').hidden=!data.configured;$('#sync-garmin').disabled=!!state.running;
  if(!data.configured)$('#garmin-status').textContent='Garmin not configured';
  else if(state.running)$('#garmin-status').textContent='Syncing Garmin…';
  else if(state.last_outcome==='failed')$('#garmin-status').textContent=state.last_success?`Sync failed · last success ${new Date(state.last_success).toLocaleString()}`:'Garmin sync failed · will retry';
  else if(state.last_success)$('#garmin-status').textContent=`Last synced ${new Date(state.last_success).toLocaleString()}`;
  else $('#garmin-status').textContent='Garmin waiting to sync';
  if(syncStatusLoaded&&state.last_success&&state.last_success!==lastSyncSuccess&&(view!=='food'))await loadWeek();
  lastSyncSuccess=state.last_success||null;syncStatusLoaded=true;
 }catch{$('#garmin-status').textContent='Garmin status unavailable';}
}
$('#sync-garmin').onclick=async event=>{const button=event.currentTarget;button.disabled=true;$('#garmin-status').textContent='Syncing Garmin…';try{const response=await fetch('/api/garmin/sync',{method:'POST'});if(response.status===409){await checkGarmin();return;}if(!response.ok)throw new Error('Garmin sync failed. Check the connection and try again.');await loadWeek();await checkGarmin();}catch(error){$('#garmin-status').textContent=error.message;}finally{button.disabled=false;}};
let catalogPromise;
function getCatalog(){if(!catalogPromise)catalogPromise=fetch('/api/exercises').then(response=>{if(!response.ok)throw new Error('Exercise catalog unavailable');return response.json()}).catch(error=>{catalogPromise=null;throw error});return catalogPromise;}
function setupExercisePicker(card){
 const input=$('[name=exercise]',card),id=$('[name=exercise_id]',card),category=$('[name=category]',card),results=$('.exercise-results',card),detail=$('.muscle-detail',card);
 let library=null;
 const convention=document.createElement('p');
 convention.className='hint load-basis';
 $('.exercise-fields',card).after(convention);
 function showLoadBasis(){
  const basis=kinisiDashboard.loadBasis(input.value);
  convention.hidden=!basis;
  convention.textContent=basis==='per hand'?'Enter weight per dumbbell. Volume includes both hands.':'Enter the combined weight of both dumbbells.';
 }
 showLoadBasis();
 function showDetail(exercise){showLoadBasis();detail.replaceChildren();if(!exercise){detail.textContent=input.value?'Custom exercise · muscle targets not specified.':'Type a custom exercise or choose one from the catalog.';return;}for(const role of ['primary','secondary']){const targets=exercise.muscles.filter(m=>m.role===role);if(!targets.length)continue;const line=document.createElement('span'),label=document.createElement('strong');label.textContent=role==='primary'?'Primary: ':'Secondary: ';line.append(label,document.createTextNode(targets.map(m=>m.name).join(', ')));detail.append(line,document.createElement('br'));}if(!exercise.muscles.length)detail.textContent='No muscle targets available for this exercise.';}
 function render(){results.replaceChildren();if(!library)return;const term=input.value.trim().toLowerCase();if(term.length<2&&category.value==='')return;const matches=searchExercises(library.exercises,term,category.value);for(const exercise of matches.slice(0,12)){const button=document.createElement('button');button.type='button';const name=document.createElement('span');name.textContent=exercise.name;const targets=document.createElement('small');targets.textContent=[exercise.categories.join(' / '),exercise.muscles.filter(m=>m.role==='primary').map(m=>m.name).join(', ')].filter(Boolean).join(' · ');button.append(name,targets);button.addEventListener('click',()=>{input.value=exercise.name;id.value=exercise.id;results.replaceChildren();showDetail(exercise)});results.append(button);}const count=document.createElement('p');count.className='result-count';count.textContent=matches.length?`${matches.length} ${matches.length===1?'match':'matches'}${matches.length>12?' · refine your search':''}`:'No matches. You can use your own name.';results.append(count);}
 input.addEventListener('input',()=>{id.value='';showDetail(null);render()});category.addEventListener('change',render);
 getCatalog().then(data=>{if(!card.isConnected)return;library=data;const categories=[...new Set(data.exercises.flatMap(e=>e.categories).filter(Boolean))].sort();for(const name of categories)category.add(new Option(name,name));showDetail(data.exercises.find(e=>e.id===id.value)||null);if(!id.value)render();}).catch(()=>{detail.textContent='Catalog unavailable. You can still enter a custom exercise.'});
}
let bodyMapPromise;
function getBodyMap(){if(!bodyMapPromise)bodyMapPromise=fetch('/body-map.json').then(response=>{if(!response.ok)throw new Error('Muscle map unavailable');return response.json()}).catch(error=>{bodyMapPromise=null;throw error});return bodyMapPromise;}
const mapTargets={
 chest:['chest-upper','chest-lower'],pectoralis_major:['chest-upper','chest-lower'],pecs_clavicular:['chest-upper'],pecs_sternocostal:['chest-lower'],serratus_anterior:['serratus-anterior'],
 back:['lats-upper','lats-mid','lats-lower','traps-upper','traps-mid','traps-lower'],latissimus_dorsi:['lats-upper','lats-mid','lats-lower'],trapezius:['traps-upper','traps-mid','traps-lower'],traps_upper:['traps-upper'],traps_middle:['traps-mid'],traps_lower:['traps-lower'],
 lower_back:['lower-back-erectors','lower-back-ql'],erector_spinae:['lower-back-erectors'],quadratus_lumborum:['lower-back-ql'],
 shoulders:['shoulder-front','shoulder-side','deltoid-rear'],deltoid:['shoulder-front','shoulder-side','deltoid-rear'],delt_anterior:['shoulder-front'],delt_lateral:['shoulder-side'],delt_posterior:['deltoid-rear'],
 biceps:['biceps'],biceps_brachii:['biceps'],biceps_long_head:['biceps'],biceps_short_head:['biceps'],brachialis:['biceps'],triceps:['triceps-long','triceps-lateral'],triceps_brachii:['triceps-long','triceps-lateral'],triceps_long_head:['triceps-long'],triceps_lateral_head:['triceps-lateral'],
 forearms:['forearm','forearm-flexors','forearm-extensors'],brachioradialis:['forearm'],wrist_flexors:['forearm-flexors'],wrist_extensors:['forearm-extensors'],
 abs:['abs-upper','abs-lower','obliques'],rectus_abdominis:['abs-upper','abs-lower'],obliques:['obliques'],obliques_external:['obliques'],hip_flexors:['hip-flexor'],
 glutes:['gluteus-maximus','gluteus-medius'],gluteus_maximus:['gluteus-maximus'],gluteus_medius:['gluteus-medius'],quads:['quads'],quadriceps:['quads'],rectus_femoris:['quads'],vastus_lateralis:['quads'],vastus_medialis:['quads'],vastus_intermedius:['quads'],
 hamstrings:['hamstrings-medial','hamstrings-lateral'],hamstring_complex:['hamstrings-medial','hamstrings-lateral'],biceps_femoris:['hamstrings-lateral'],semitendinosus:['hamstrings-medial'],semimembranosus:['hamstrings-medial'],adductors:['adductors'],hip_adductors:['adductors'],calves:['calves-gastroc-medial','calves-gastroc-lateral','calves-soleus'],gastrocnemius:['calves-gastroc-medial','calves-gastroc-lateral'],soleus:['calves-soleus'],tibialis_anterior:['tibialis-anterior'],neck:['neck','nape'],neck_flexors:['neck'],neck_extensors:['nape']
};
// Match only explicit exercise names. Leave ambiguous movements unclassified.
const customTargets = new Map([
 ['lat pulldown','latissimus_dorsi'],['incline dumbbell bench press','pecs_clavicular'],
 ['triceps extension','triceps_brachii'],['seated triceps extension','triceps_brachii'],
 ['single-leg lying curl','hamstring_complex'],['kneeling shoulder press','delt_anterior'],
 ['cable fly','pectoralis_major'],['barbell row','back'],['single-arm row','back'],
 ['single-arm low row','back'],['chest-supported row','back']
]);

function makeBodyMap(items,viewName){
 const figure=document.createElement('figure');
 figure.className='body-map';
 const svg=document.createElementNS('http://www.w3.org/2000/svg','svg');
 svg.setAttribute('viewBox',viewName==='Front'?'0 0 35 93':'37 0 35 93');
 svg.setAttribute('aria-label',viewName+' muscle targets');
 for(const item of items){
  const path=document.createElementNS(svg.namespaceURI,'path');
  path.setAttribute('d',item.path);
  path.dataset.part=item.id.replace(/-(left|right)$/,'');
  path.setAttribute('stroke-width','0.08');
  svg.append(path);
 }
 const caption=document.createElement('figcaption');
 caption.textContent=viewName;
 figure.append(svg,caption);
 return figure;
}

function bindBodyMaps(maps,counts){
 const readout=document.createElement('output');
 readout.className='map-readout';
 readout.setAttribute('aria-live','polite');
 maps.append(readout);
 const paths=[...maps.querySelectorAll('path')];
 const regions=new Map();
 let pinned=null;
 const label=region=>region.items.length
  ? region.items.map(item=>item.name+' · '+item.count+(item.count===1?' set':' sets')).join(' / ')
  : region.name+' · 0 mapped sets';
 function show(region){
  for(const entry of regions.values()){
   const selected=region && (entry===region || entry.items.some(item=>region.items.includes(item)));
   for(const path of entry.paths){
    path.classList.toggle('inspected',Boolean(selected));
    path.classList.toggle('dimmed',Boolean(region && !selected && region.items.length));
   }
   entry.paths[0].setAttribute('aria-pressed',String(entry===pinned));
  }
  readout.textContent=region ? label(region) : 'Hover or tap a muscle to see its sets';
 }
 for(const path of paths){
  const key=path.dataset.part;
  if(!regions.has(key)){
   const items=[...counts].filter(([id])=>mapTargets[id]?.includes(key)).map(([,v])=>v);
   const name=key.replaceAll('-',' ').replace(/^./,c=>c.toUpperCase());
   regions.set(key,{items,name,paths:[]});
  }
  const region=regions.get(key);
  const toggle=()=>{ pinned=pinned===region?null:region;show(pinned); };
  path.classList.toggle('targeted',region.items.length>0);
  if(!region.paths.length){
   path.setAttribute('role','button');
   path.setAttribute('aria-label',label(region));
   path.setAttribute('tabindex',region.items.length?'0':'-1');
   path.addEventListener('focus',()=>show(region));
   path.addEventListener('blur',()=>show(pinned));
   path.addEventListener('keydown',event=>{
    if(event.key==='Enter'||event.key===' '){event.preventDefault();toggle();}
   });
  }else path.setAttribute('aria-hidden','true');
  region.paths.push(path);
  path.onpointerenter=e=>{if(e.pointerType!=='touch')show(region);};
  path.onpointerleave=e=>{if(e.pointerType!=='touch')show(pinned);};
  path.onclick=toggle;
 }
 maps.onkeydown=e=>{if(e.key==='Escape'){pinned=null;show(null);}};
 maps.onclick=e=>{if(!e.target.dataset.part){pinned=null;show(null);}};
 show(null);
}

async function renderMuscleTargets(sequence,periodWorkouts){
 const revision=++anatomyRevision;
 const current=()=>revision===anatomyRevision && sequence===requestSequence;
 const list=$('#muscle-list'),maps=$('#body-maps'),message=$('#muscle-status');
 list.replaceChildren();maps.replaceChildren();$('#muscle-note').textContent='';
 message.textContent='Loading muscle targets…';
 let library;
 try{library=await getCatalog();}
 catch{if(current())message.textContent='Muscle targets are unavailable.';return;}
 if(!current())return;
 const exercises=new Map(library.exercises.map(e=>[e.id,e]));
 const muscles=new Map(library.muscles.map(m=>[m.id,m]));
 const counts=new Map(),unknown=new Set();
 let unclassified=0,total=0;
 for(const workout of periodWorkouts)for(const set of workout.sets){
  if(!kinisiDashboard.isComplete(set))continue;
  total++;
  const exercise=exercises.get(set.exercise_id);
  const targets=exercise?exercise.muscles.filter(m=>m.role==='primary').map(m=>m.id)
   :[customTargets.get(set.exercise.trim().toLowerCase())];
  const ids=new Set(targets.filter(id=>muscles.has(id)));
  if(!ids.size){unclassified++;unknown.add(set.exercise);}
  for(const id of ids){
   const item=counts.get(id)||{...muscles.get(id),count:0};
   item.count++;
   counts.set(id,item);
  }
 }
 message.textContent=!total?'No strength sets logged for this period.':unclassified?
   unclassified+(unclassified===1?' set has':' sets have')+' no muscle targets.':'';
 const notes=[];
 if(unknown.size)notes.push('Unclassified exercises include '+[...unknown].join(', ')+'.');
 if([...counts.keys()].some(id=>!mapTargets[id]))notes.push('Some targets appear only in this list.');
 $('#muscle-note').textContent=notes.join(' ');
 const grouped=new Map();
 for(const item of counts.values()){
  const group=muscles.get(item.group)?.name||item.group;
  if(!grouped.has(group))grouped.set(group,[]);
  grouped.get(group).push(item);
 }
 for(const [group,items] of [...grouped].sort((a,b)=>a[0].localeCompare(b[0]))){
  const block=document.createElement('section');
  block.className='muscle-group';
  const heading=document.createElement('h3');heading.textContent=group;block.append(heading);
  for(const item of items.sort((a,b)=>b.count-a.count||a.name.localeCompare(b.name))){
   const line=document.createElement('p');
   const name=document.createElement('strong');name.textContent=item.name;
   line.append(name,document.createTextNode(' · '+item.count+(item.count===1?' set':' sets')));
   block.append(line);
  }
  list.append(block);
 }
 try{
  const paths=await getBodyMap();
  if(!current())return;
  maps.append(makeBodyMap(paths.front,'Front'),makeBodyMap(paths.back,'Back'));
  bindBodyMaps(maps,counts);
 }catch{if(current())message.textContent+=' Diagram unavailable; details are listed below.';}
}
function groupSets(sets) {
 const groups=[];
 for (const set of sets) {
  const last=groups[groups.length-1];
  if (last && !set.starts_card && last.name===set.exercise && last.id===(set.exercise_id||null)) last.sets.push(set);
  else groups.push({name:set.exercise,id:set.exercise_id||null,sets:[set]});
 }
 return groups;
}
function addExercise(group=null) {
 const card=$('#exercise-template').content.firstElementChild.cloneNode(true);
 const first=group?.sets[0];
 $('[name=exercise]',card).value=group?.name||'';
 $('[name=exercise_id]',card).value=group?.id||'';
 for (const field of ['reps','weight','unit']) $(`[name=default-${field}]`,card).value=first?.[field] ?? (field==='unit'?'lb':'');
 function addRow(set=null) {
  const row=$('#set-template').content.firstElementChild.cloneNode(true);
  for(const field of ['reps','weight','unit']) {
   const input=$(`[name=${field}]`,row), defaultValue=$(`[name=default-${field}]`,card).value;
   input.value=set ? (set[field] ?? (field==='unit'?'lb':'')) : defaultValue;
   input.dataset.custom=String((set?.completed===true) || (set != null && String(set[field]??'')!==defaultValue));
   const changed=()=>{const defaults=$(`[name=default-${field}]`,card);if(row===card.querySelector('.set-row')){defaults.value=input.value;input.dataset.custom='false';for(const other of card.querySelectorAll('.set-row')){const target=$(`[name=${field}]`,other);if(other!==row&&!$('[name=completed]',other).checked&&target.dataset.custom!=='true')target.value=input.value;}}else input.dataset.custom=String(input.value!==defaults.value);};
   input.addEventListener('input',changed);
   input.addEventListener('change',changed);
  }
  if(set?.rir != null) row.dataset.rir=String(set.rir);
  const done=$('[name=completed]',row);done.checked=set?.completed===true;const syncRequired=()=>{for(const field of ['reps','weight'])$(`[name=${field}]`,row).required=done.checked};done.addEventListener('change',syncRequired);syncRequired();
  $('.remove-set',row).addEventListener('click',()=>{if(card.querySelectorAll('.set-row').length===1){alert('An exercise needs at least one set. Remove the exercise if needed.');return;}row.remove();numberRows();});
  $('.exercise-sets',card).append(row);
 }
 function numberRows(){[...card.querySelectorAll('.set-row')].forEach((row,i)=>{const label=`Set ${i+1}`;$('.set-label',row).textContent=label;for(const field of ['reps','weight','unit'])$(`[name=${field}]`,row).setAttribute('aria-label',`${label} ${field}`);$('.remove-set',row).setAttribute('aria-label',`Remove ${label.toLowerCase()}`);$('[name=completed]',row).setAttribute('aria-label',`${label} done`);});}
 (group?.sets || [null,null,null]).forEach(addRow);numberRows();
 $('.add-set',card).addEventListener('click',()=>{const rows=card.querySelectorAll('.set-row');if(rows.length>=100)return;const last=rows[rows.length-1];addRow(last?Object.fromEntries(['reps','weight','unit'].map(field=>[field,$(`[name=${field}]`,last).value])):null);numberRows();});
 $('.apply-all',card).onclick=()=>{for(const field of ['reps','weight','unit']){const value=$(`[name=default-${field}]`,card).value;if(value==='')continue;for(const row of card.querySelectorAll('.set-row')){if($('[name=completed]',row).checked)continue;const target=$(`[name=${field}]`,row);target.value=value;target.dataset.custom='false';}}};
 $('.remove-exercise',card).onclick=()=>{if(confirm('Remove this exercise and its sets?'))card.remove()};
 $('#exercises').append(card);
 setupExercisePicker(card);
}
async function loadCandidates(date,selected=null){
 const sequence=++candidateSequence, select=form.elements.garmin_activity_id;select.disabled=true;$('#garmin-link-hint').textContent='Checking Garmin activities…';
 try{const response=await fetch(`/api/activities?from=${date}&to=${date}`);if(!response.ok)throw new Error();const candidates=await response.json();if(sequence!==candidateSequence)return;select.replaceChildren(new Option('Automatic match',''));for(const activity of candidates){if(!/strength|fitness_equipment/i.test(activity.activityType?.typeKey||'')&&activity.activityId!==selected)continue;select.add(new Option(`${activity.activityName||'Garmin strength'} · ${activity.startTimeLocal.slice(11,16)}`,String(activity.activityId)));}if(selected && ![...select.options].some(option=>option.value===String(selected))){select.add(new Option('Previously linked Garmin activity',String(selected)));}select.value=selected?String(selected):'';$('#garmin-link-hint').textContent=select.options.length>1?'A unique same-day strength activity links automatically; choose another if needed.':'No matching Garmin strength activities on this date.';}
 catch{if(sequence!==candidateSequence)return;select.replaceChildren(new Option('Automatic match',''));if(selected){select.add(new Option('Previously linked Garmin activity',String(selected)));select.value=String(selected)};$('#garmin-link-hint').textContent='Could not load Garmin activities; your existing link will be preserved.';}finally{if(sequence===candidateSequence){select.disabled=false;updateEditorState();}}
}
form.elements.date.addEventListener('change',()=>loadCandidates(form.elements.date.value,Number(form.elements.garmin_activity_id.value)||null));
let editorBaseline='',editorOperation='';
function editorSnapshot(){
 const cards=[...$('#exercises').querySelectorAll('.exercise-card')];
 return JSON.stringify({date:form.elements.date.value,title:form.elements.title.value,garmin:form.elements.garmin_activity_id.value,cards:cards.map(card=>({exercise:$('[name=exercise]',card).value,id:$('[name=exercise_id]',card).value,sets:[...card.querySelectorAll('.set-row')].map(row=>({reps:$('[name=reps]',row).value,weight:$('[name=weight]',row).value,unit:$('[name=unit]',row).value,completed:$('[name=completed]',row).checked}))}))});
}
function editorDirty(){return editorSnapshot()!==editorBaseline;}
function updateEditorState(){
 if(!editor.open)return;
 const total=form.querySelectorAll('[name=completed]').length;
 const completed=form.querySelectorAll('[name=completed]:checked').length;
 const progress=$('#set-progress');
 const count=total?`${completed}/${total} done`:'';
 if(progress.textContent!==count){
  progress.textContent=count;
  progress.style.setProperty('--progress',`${total?100*completed/total:0}%`);
 }
 progress.hidden=!total;
 const dirty=editorDirty(), busy=Boolean(editorOperation);
 const state=editorOperation||(dirty?'Unsaved':editing?'Saved':'');
 if($('#save-state').textContent!==state)$('#save-state').textContent=state;
 form.querySelector('[type=submit]').disabled=busy||!dirty||form.elements.garmin_activity_id.disabled;
 $('#close-editor').disabled=busy;
 $('#delete-workout').disabled=busy;
}
function closeEditor(){
 if(editorOperation)return;
 if(editorDirty()&&!confirm('Discard unsaved workout changes?'))return;
 editor.close();
}
function openEditor(workout=null) {
 editing=workout;form.reset();$('#exercises').replaceChildren();$('#form-error').textContent='';$('#save-state').textContent='';$('#form-title').textContent=workout?'Edit workout':'Log a workout';$('#delete-workout').hidden=!workout;form.elements.title.value=workout?.title||'';form.elements.date.value=workout?.date||localDate(new Date());
 const select=form.elements.garmin_activity_id;select.replaceChildren(new Option('Automatic match',''));if(workout?.garmin_activity_id){select.add(new Option('Linked Garmin activity',String(workout.garmin_activity_id)));select.value=String(workout.garmin_activity_id);}
 if(workout)groupSets(workout.sets).forEach(addExercise);editorBaseline=editorSnapshot();loadCandidates(form.elements.date.value,workout?.garmin_activity_id||null);editor.showModal();$('.workout-scroll').scrollTop=0;updateEditorState();
}
$('#new-workout').onclick=()=>{if(view==='food')showTraining('week');openEditor()};$('#close-editor').onclick=closeEditor;$('#add-exercise').onclick=()=>addExercise();
editor.addEventListener('cancel',event=>{event.preventDefault();closeEditor()});
for(const eventName of ['input','change'])form.addEventListener(eventName,updateEditorState);
form.addEventListener('click',()=>queueMicrotask(updateEditorState));
window.addEventListener('beforeunload',event=>{if(editor.open&&(editorOperation||editorDirty())){event.preventDefault();event.returnValue='';}});
$('#previous').onclick=()=>{if(view==='week')week=addDays(week,-7);else month=new Date(month.getFullYear(),month.getMonth()-1,1);loadWeek()};
$('#next').onclick=()=>{if(view==='week')week=addDays(week,7);else month=new Date(month.getFullYear(),month.getMonth()+1,1);loadWeek()};
$('#today').onclick=()=>{week=monday(new Date());month=new Date(new Date().getFullYear(),new Date().getMonth(),1);loadWeek()};
function showTraining(next){view=next;$('#training-actions').hidden=false;$('.training').hidden=false;$('#food-view').hidden=true;$('#view-food').removeAttribute('aria-current');$('#view-forecast').removeAttribute('aria-current');loadWeek();}
$('#view-week').onclick=()=>showTraining('week');$('#view-month').onclick=()=>showTraining('month');$('#view-food').onclick=showFood;$('#view-forecast').onclick=()=>showTraining('forecast');
form.addEventListener('submit',async event=>{
 event.preventDefault();
 if(editorOperation||!editor.open||!editorDirty())return;
 const cards=[...form.querySelectorAll('.exercise-card')];
 const sets=cards.flatMap((card,cardIndex)=>[...card.querySelectorAll('.set-row')].map((row,rowIndex)=>({starts_card:cardIndex>0 && rowIndex===0 ? true : undefined,exercise:$('[name=exercise]',card).value,exercise_id:$('[name=exercise_id]',card).value||null,reps:$('[name=reps]',row).value===''?null:Number($('[name=reps]',row).value),weight:$('[name=weight]',row).value===''?null:Number($('[name=weight]',row).value),unit:$('[name=unit]',row).value,completed:$('[name=completed]',row).checked,rir:row.dataset.rir!==undefined && $('[name=completed]',row).checked ? Number(row.dataset.rir) : undefined})));
 if(sets.length>100){$('#form-error').textContent='A workout can contain at most 100 sets.';return;}
 const payload={date:form.elements.date.value,title:form.elements.title.value,notes:editing?.notes,garmin_activity_id:form.elements.garmin_activity_id.value?Number(form.elements.garmin_activity_id.value):null,sets};
 if(form.elements.garmin_activity_id.disabled){$('#form-error').textContent='Wait for Garmin activities to load.';return;}
 // Keep the submitted version as the baseline even if another set changes in flight.
 const savedSnapshot=editorSnapshot();
 editorOperation='Saving…';
 $('#form-error').textContent='';
 updateEditorState();
 try{
  const response=await fetch(editing?`/api/workouts/${editing.id}`:'/api/workouts',{
   method:editing?'PUT':'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(payload)
  });
  if(!response.ok)throw new Error(await response.text());
  editing=await response.json();
  editorBaseline=savedSnapshot;
  $('#form-title').textContent='Edit workout';
  $('#delete-workout').hidden=false;
  week=monday(new Date(`${payload.date}T12:00:00`));
  month=new Date(Number(payload.date.slice(0,4)),Number(payload.date.slice(5,7))-1,1);
  loadWeek();
 }catch(error){
  $('#form-error').textContent=error.message||'Unable to save workout.';
 }finally{
  editorOperation='';
  updateEditorState();
 }
});
$('#delete-workout').onclick=async()=>{
 if(editorOperation||!editing||!confirm('Delete this workout?'))return;
 editorOperation='Deleting…';
 $('#form-error').textContent='';
 updateEditorState();
 form.inert=true;
 try{
  const response=await fetch(`/api/workouts/${editing.id}`,{method:'DELETE'});
  if(!response.ok)throw new Error('Could not delete workout.');
  editor.close();
  loadWeek().then(()=>{status.textContent='Workout deleted.';});
 }catch(error){
  $('#form-error').textContent=error.message;
 }finally{
  form.inert=false;
  editorOperation='';
  updateEditorState();
 }
};
loadWeek();
checkGarmin();
setInterval(checkGarmin,30000);
