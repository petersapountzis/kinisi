const $ = (selector, parent = document) => parent.querySelector(selector);
const days = $('#days'), status = $('#status'), editor = $('#editor'), form = $('#workout-form');
let week = monday(new Date()), workouts = [], activities = [], plans = [], editing = null, editingPlan = null, selectedActivity = null, view = 'week', month = new Date(new Date().getFullYear(), new Date().getMonth(), 1), requestSequence = 0, candidateSequence = 0;
function localDate(d) { return `${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,'0')}-${String(d.getDate()).padStart(2,'0')}`; }
function monday(d) { const result = new Date(d.getFullYear(),d.getMonth(),d.getDate()); result.setDate(result.getDate() - (result.getDay()+6)%7); return result; }
function addDays(d,n) { const result = new Date(d); result.setDate(result.getDate()+n); return result; }
function escapeHTML(s) { const e=document.createElement('span');e.textContent=s;return e.innerHTML; }
async function loadWeek() {
 const requestedView=view, sequence=++requestSequence;
 const start=requestedView==='week'?week:month;
 const end=requestedView==='week'?addDays(week,6):new Date(month.getFullYear(),month.getMonth()+1,0);
 const from=localDate(start),to=localDate(end);
 $('#view-heading').textContent=requestedView==='week'?(localDate(start)===localDate(monday(new Date()))?'This week':'Week view'):'Monthly history';
 $('#week-range').textContent=view==='week'?`${start.toLocaleDateString(undefined,{month:'short',day:'numeric'})} – ${end.toLocaleDateString(undefined,{month:'short',day:'numeric',year:'numeric'})}`:start.toLocaleDateString(undefined,{month:'long',year:'numeric'});
 $('#view-week').toggleAttribute('aria-current',view==='week');$('#view-month').toggleAttribute('aria-current',view==='month');
 if(view==='week')$('#view-week').setAttribute('aria-current','page');else $('#view-month').setAttribute('aria-current','page');
 status.textContent='Loading…';days.replaceChildren();$('#lift-total').textContent='—';$('#set-total').textContent='—';$('#run-total').textContent='—';
 try {const [workoutResponse,activityResponse,planResponse]=await Promise.all([fetch(`/api/workouts?from=${from}&to=${to}`),fetch(`/api/activities?from=${from}&to=${to}`),fetch(`/api/plans?from=${from}&to=${to}`)]);if(!workoutResponse.ok||!activityResponse.ok||!planResponse.ok)throw new Error('Could not load activities. Try again.');const [result,activityResult,planResult]=await Promise.all([workoutResponse.json(),activityResponse.json(),planResponse.json()]);if(sequence!==requestSequence)return;workouts=result;activities=activityResult;plans=planResult;$('#lift-total').textContent=workouts.length;$('#set-total').textContent=workouts.reduce((n,w)=>n+w.sets.length,0);$('#run-total').textContent=activities.length?activities.filter(isRun).length:'—';renderDays(start,end,requestedView);status.textContent='';}catch(error){if(sequence===requestSequence)status.textContent=error.message;}
}
function renderDays(start,end,requestedView){days.replaceChildren();for(let date=new Date(start);date<=end;date=addDays(date,1)){const day=document.createElement('div');day.className='day';const matches=workouts.filter(x=>x.date===localDate(date));const dayPlans=plans.filter(x=>x.date===localDate(date));const linked=new Set(workouts.map(w=>w.garmin_activity_id).filter(Boolean));const imported=activities.filter(x=>x.startTimeLocal?.slice(0,10)===localDate(date)&&!linked.has(x.activityId));if(requestedView==='month'&&!matches.length&&!imported.length&&!dayPlans.length)continue;day.innerHTML=`<div class="day-meta">${date.toLocaleDateString(undefined,{weekday:'short'}).toUpperCase()}<span class="day-date">${date.getDate()}</span></div><div class="day-items"></div>`;const container=$('.day-items',day);if(!matches.length&&!imported.length&&!dayPlans.length)container.innerHTML='<div class="empty">No activity logged</div>';for(const plan of dayPlans){const button=document.createElement('button');button.className='planned-session';button.innerHTML=`${escapeHTML(plan.title)}<small>Plan · ${escapeHTML(plan.status.charAt(0).toUpperCase()+plan.status.slice(1))} · ${plan.kind==='run'?'Run':'Strength'}</small>`;button.addEventListener('click',()=>openPlan(plan));container.append(button);}for(const workout of matches){const button=document.createElement('button');button.className='workout';button.innerHTML=`${escapeHTML(workout.title)}<small>Strength · ${workout.sets.length} ${workout.sets.length===1?'set':'sets'}${workout.garmin_activity_id?' · Garmin linked':''}</small>`;button.addEventListener('click',()=>openEditor(workout));container.append(button);const linkedActivity=activities.find(a=>a.activityId===workout.garmin_activity_id);if(linkedActivity){const detail=document.createElement('button');detail.className='linked-detail';detail.textContent='View Garmin details';detail.addEventListener('click',()=>openActivity(linkedActivity));container.append(detail);}}for(const activity of imported){const button=document.createElement('button');button.className='workout';const summary=activitySummary(activity);button.innerHTML=`${escapeHTML(activity.activityName||'Garmin activity')}<small>${escapeHTML(summary)}</small>`;button.addEventListener('click',()=>openActivity(activity));container.append(button);}days.append(day);}if(requestedView==='month'&&!days.children.length){const empty=document.createElement('p');empty.className='empty';empty.textContent='No sessions or activities this month.';days.append(empty);}}
let coachContextLoaded=false;
async function showCoach(){view='coach';$('#training-actions').hidden=true;++requestSequence;$('.training').hidden=true;$('#food-view').hidden=true;$('#coach-view').hidden=false;for(const id of ['#view-week','#view-month','#view-food'])$(id).removeAttribute('aria-current');$('#view-coach').setAttribute('aria-current','page');try{const response=await fetch('/api/coach/status');if(!response.ok)throw new Error();const result=await response.json();$('#coach-status').textContent=result.configured?'':'OpenAI is not configured. Set an API key to use suggestions.';$('#coach-form button[type=submit]').disabled=!result.configured;}catch{$('#coach-status').textContent='Could not check OpenAI configuration.';$('#coach-form button[type=submit]').disabled=true;}if(!coachContextLoaded)await refreshCoachContext(false);}
async function refreshCoachContext(ask){if(ask&&$('#coach-context').value&&!confirm('Replace the text you have edited with the latest training context?'))return;try{const response=await fetch(`/api/coach/context?date=${localDate(new Date())}`);if(!response.ok)throw new Error('Could not prepare training context. You can enter it yourself.');const data=await response.json();$('#coach-context').value=data.context;coachContextLoaded=true;}catch(error){$('#coach-status').textContent=error.message;}}
$('#refresh-context').onclick=()=>refreshCoachContext(true);
$('#coach-form').addEventListener('submit',async event=>{event.preventDefault();const form=event.currentTarget,button=form.querySelector('[type=submit]');button.disabled=true;$('#coach-status').textContent='Getting suggestion…';try{const response=await fetch('/api/coach/suggest',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({question:form.elements.question.value,context:form.elements.context.value,confirmed:form.elements.confirmed.checked})});if(!response.ok)throw new Error(await response.text());const result=await response.json();$('#suggestion-text').value=result.suggestion;$('#coach-result').hidden=false;$('#coach-status').textContent='Suggestion ready.';}catch(error){$('#coach-status').textContent=error.message||'Could not get a suggestion.';}finally{form.elements.confirmed.checked=false;button.disabled=false;}});
let editingFood=null, foodRequest=0;
const foodView=$('#food-view'),foodForm=$('#food-form'),foodDialog=$('#food-dialog');
async function showFood(){view='food';$('#training-actions').hidden=true;++requestSequence;$('.training').hidden=true;$('#coach-view').hidden=true;$('#view-coach').removeAttribute('aria-current');foodView.hidden=false;$('#view-week').removeAttribute('aria-current');$('#view-month').removeAttribute('aria-current');$('#view-food').setAttribute('aria-current','page');if(!$('#food-date').value)$('#food-date').value=localDate(new Date());await loadFood();}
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
function distance(a){return a.distance!=null&&a.distance>=0?`${(a.distance/1609.344).toFixed(2)} mi`:null;}
function duration(a){if(a.duration==null||a.duration<0)return null;const secs=Math.round(a.duration),h=Math.floor(secs/3600),m=Math.floor(secs%3600/60),s=secs%60;return h?`${h}:${String(m).padStart(2,'0')}:${String(s).padStart(2,'0')}`:`${m}:${String(s).padStart(2,'0')}`;}
function pace(a){if(!(a.distance>0)||!(a.duration>0))return null;const seconds=Math.round(a.duration/(a.distance/1609.344));return `${Math.floor(seconds/60)}:${String(seconds%60).padStart(2,'0')} /mi`;}
function activitySummary(a){return ['Garmin',isRun(a)?'Run':(a.activityType?.typeKey||'Activity').replaceAll('_',' '),distance(a),isRun(a)?pace(a):null,duration(a)].filter(Boolean).join(' · ');}
function openActivity(a){selectedActivity=a;$('#activity-title').textContent=a.activityName||'Garmin activity';$('#activity-date').textContent=`Garmin · ${a.startTimeLocal||'Date unavailable'}`;$('#activity-error').textContent='';$('#activity-notes-form').elements.notes.value=a.notes||'';const stats=$('#activity-stats');stats.replaceChildren();const values=[['Distance',distance(a)],['Time',duration(a)],['Pace',isRun(a)?pace(a):null],['Avg heart rate',a.averageHR!=null?`${Math.round(a.averageHR)} bpm`:null],['Max heart rate',a.maxHR!=null?`${Math.round(a.maxHR)} bpm`:null],['Elevation gain',a.elevationGain!=null?`${Math.round(a.elevationGain*3.28084)} ft`:null]];for(const [label,value] of values){const box=document.createElement('div');const dt=document.createElement('dt'),dd=document.createElement('dd');dt.textContent=label;dd.textContent=value||'Not available';box.append(dt,dd);stats.append(box);}$('#activity-dialog').showModal();}
$('#close-activity').onclick=()=>$('#activity-dialog').close();
$('#activity-notes-form').addEventListener('submit',async event=>{event.preventDefault();if(!selectedActivity)return;const button=event.currentTarget.querySelector('[type=submit]');button.disabled=true;try{const response=await fetch(`/api/activities/${selectedActivity.activityId}/notes`,{method:'PUT',headers:{'Content-Type':'application/json'},body:JSON.stringify({notes:event.currentTarget.elements.notes.value})});if(!response.ok)throw new Error('Could not save notes. Try again.');$('#activity-dialog').close();await loadWeek();status.textContent='Notes saved.';}catch(error){$('#activity-error').textContent=error.message;}finally{button.disabled=false;}});
let lastSyncSuccess=null, syncStatusLoaded=false;
async function checkGarmin(){
 try{
  const response=await fetch('/api/garmin/status');if(!response.ok)throw new Error();const data=await response.json();const state=data.status||{};
  $('#sync-garmin').hidden=!data.configured;$('#sync-garmin').disabled=!!state.running;
  if(!data.configured)$('#garmin-status').textContent='Garmin not configured';
  else if(state.running)$('#garmin-status').textContent='Syncing Garmin…';
  else if(state.last_outcome==='failed')$('#garmin-status').textContent=state.last_success?`Sync failed · last success ${new Date(state.last_success).toLocaleString()}`:'Garmin sync failed · will retry';
  else if(state.last_success)$('#garmin-status').textContent=`Last synced ${new Date(state.last_success).toLocaleString()}`;
  else $('#garmin-status').textContent='Garmin waiting to sync';
  if(syncStatusLoaded&&state.last_success&&state.last_success!==lastSyncSuccess&&(view==='week'||view==='month'))await loadWeek();
  lastSyncSuccess=state.last_success||null;syncStatusLoaded=true;
 }catch{$('#garmin-status').textContent='Garmin status unavailable';}
}
$('#sync-garmin').onclick=async event=>{const button=event.currentTarget;button.disabled=true;$('#garmin-status').textContent='Syncing Garmin…';try{const response=await fetch('/api/garmin/sync',{method:'POST'});if(response.status===409){await checkGarmin();return;}if(!response.ok)throw new Error('Garmin sync failed. Check the connection and try again.');await loadWeek();await checkGarmin();}catch(error){$('#garmin-status').textContent=error.message;}finally{button.disabled=false;}};
let catalogPromise;
function getCatalog(){if(!catalogPromise)catalogPromise=fetch('/api/exercises').then(response=>{if(!response.ok)throw new Error('Exercise catalog unavailable');return response.json()}).catch(error=>{catalogPromise=null;throw error});return catalogPromise;}
function setupExercisePicker(card){
 const input=$('[name=exercise]',card),id=$('[name=exercise_id]',card),category=$('[name=category]',card),results=$('.exercise-results',card),detail=$('.muscle-detail',card);
 let library=null;
 function showDetail(exercise){detail.replaceChildren();if(!exercise){detail.textContent=input.value?'Custom exercise · muscle targets not specified.':'Type a custom exercise or choose one from the catalog.';return;}for(const role of ['primary','secondary']){const targets=exercise.muscles.filter(m=>m.role===role);if(!targets.length)continue;const line=document.createElement('span'),label=document.createElement('strong');label.textContent=role==='primary'?'Primary: ':'Secondary: ';line.append(label,document.createTextNode(targets.map(m=>m.name).join(', ')));detail.append(line,document.createElement('br'));}if(!exercise.muscles.length)detail.textContent='No muscle targets available for this exercise.';}
 function render(){results.replaceChildren();if(!library)return;const term=input.value.trim().toLowerCase();if(term.length<2&&category.value==='')return;const matches=library.exercises.filter(exercise=>(!category.value||exercise.categories.includes(category.value))&&(!term||`${exercise.name} ${exercise.muscles.map(m=>m.name).join(' ')}`.toLowerCase().includes(term)));for(const exercise of matches.slice(0,12)){const button=document.createElement('button');button.type='button';const name=document.createElement('span');name.textContent=exercise.name;const targets=document.createElement('small');targets.textContent=[exercise.categories.join(' / '),exercise.muscles.filter(m=>m.role==='primary').map(m=>m.name).join(', ')].filter(Boolean).join(' · ');button.append(name,targets);button.addEventListener('click',()=>{input.value=exercise.name;id.value=exercise.id;results.replaceChildren();showDetail(exercise)});results.append(button);}const count=document.createElement('p');count.className='result-count';count.textContent=matches.length?`${matches.length} matches${matches.length>12?' · refine your search':''}`:'No matches. You can use your own name.';results.append(count);}
 input.addEventListener('input',()=>{id.value='';showDetail(null);render()});category.addEventListener('change',render);
 getCatalog().then(data=>{if(!card.isConnected)return;library=data;const categories=[...new Set(data.exercises.flatMap(e=>e.categories).filter(Boolean))].sort();for(const name of categories)category.add(new Option(name,name));showDetail(data.exercises.find(e=>e.id===id.value)||null);}).catch(()=>{detail.textContent='Catalog unavailable. You can still enter a custom exercise.'});
}
function groupSets(sets) {
 const groups=[];
 for (const set of sets) {
  const last=groups[groups.length-1];
  if (last && last.name===set.exercise && last.id===(set.exercise_id||null)) last.sets.push(set);
  else groups.push({name:set.exercise,id:set.exercise_id||null,sets:[set]});
 }
 return groups;
}
function addExercise(group=null) {
 const card=$('#exercise-template').content.firstElementChild.cloneNode(true);
 const first=group?.sets[0];
 $('[name=exercise]',card).value=group?.name||'';
 $('[name=exercise_id]',card).value=group?.id||'';
 $('[name=count]',card).value=group ? group.sets.length : 3;
 for (const field of ['reps','weight','unit']) $(`[name=default-${field}]`,card).value=first?.[field] ?? (field==='unit'?'lb':'');
 function addRow(set=null) {
  const row=$('#set-template').content.firstElementChild.cloneNode(true);
  for(const field of ['reps','weight','unit']) {
   const input=$(`[name=${field}]`,row), defaultValue=$(`[name=default-${field}]`,card).value;
   input.value=set?.[field] ?? defaultValue;
   input.dataset.custom=String(set != null && String(set[field])!==defaultValue);
   input.addEventListener('input',()=>{input.dataset.custom=String(input.value!==$(`[name=default-${field}]`,card).value)});
   input.addEventListener('change',()=>{input.dataset.custom=String(input.value!==$(`[name=default-${field}]`,card).value)});
  }
  $('.exercise-sets',card).append(row);
 }
 function numberRows(){[...card.querySelectorAll('.set-row')].forEach((row,i)=>{$('.set-label',row).textContent=`Set ${i+1}`});}
 (group?.sets || [null,null,null]).forEach(addRow);numberRows();
 $('[name=count]',card).addEventListener('change',event=>{
  const count=Number(event.target.value), rows=[...card.querySelectorAll('.set-row')];
  if(!Number.isInteger(count)||count<1||count>100)return;
  if(count<rows.length && !confirm(`Remove ${rows.length-count} set(s) from this exercise?`)){event.target.value=rows.length;return;}
  rows.slice(count).forEach(row=>row.remove());for(let i=rows.length;i<count;i++)addRow();numberRows();
 });
 for(const field of ['reps','weight','unit']) {
  const input=$(`[name=default-${field}]`,card);
  const update=()=>{for(const row of card.querySelectorAll('.set-row')){const target=$(`[name=${field}]`,row);if(target.dataset.custom!=='true')target.value=input.value;}};
  input.addEventListener('input',update);input.addEventListener('change',update);
 }
 $('.remove-exercise',card).onclick=()=>{if(confirm('Remove this exercise and its sets?'))card.remove()};
 $('#exercises').append(card);
 setupExercisePicker(card);
}
async function loadCandidates(date,selected=null){
 const sequence=++candidateSequence, select=form.elements.garmin_activity_id;select.disabled=true;$('#garmin-link-hint').textContent='Checking Garmin activities…';
 try{const response=await fetch(`/api/activities?from=${date}&to=${date}`);if(!response.ok)throw new Error();const candidates=await response.json();if(sequence!==candidateSequence)return;select.replaceChildren(new Option('Not linked',''));for(const activity of candidates){if(!/strength|fitness_equipment/i.test(activity.activityType?.typeKey||'')&&activity.activityId!==selected)continue;select.add(new Option(`${activity.activityName||'Garmin strength'} · ${activity.startTimeLocal.slice(11,16)}`,String(activity.activityId)));}if(selected && ![...select.options].some(option=>option.value===String(selected))){select.add(new Option('Previously linked Garmin activity',String(selected)));}select.value=selected?String(selected):'';$('#garmin-link-hint').textContent=select.options.length>1?'Choose the Garmin activity that matches this lift.':'No matching Garmin strength activities on this date.';}
 catch{if(sequence!==candidateSequence)return;select.replaceChildren(new Option('Not linked',''));if(selected){select.add(new Option('Previously linked Garmin activity',String(selected)));select.value=String(selected)};$('#garmin-link-hint').textContent='Could not load Garmin activities; your existing link will be preserved.';}finally{if(sequence===candidateSequence)select.disabled=false;}
}
form.elements.date.addEventListener('change',()=>loadCandidates(form.elements.date.value,editing?.garmin_activity_id||null));
function openEditor(workout=null) {editing=workout;form.reset();$('#exercises').replaceChildren();$('#form-error').textContent='';$('#form-title').textContent=workout?'Edit workout':'Log a workout';$('#delete-workout').hidden=!workout;form.elements.title.value=workout?.title||'';form.elements.date.value=workout?.date||localDate(new Date());if(workout)groupSets(workout.sets).forEach(addExercise);else addExercise();loadCandidates(form.elements.date.value,workout?.garmin_activity_id||null);editor.showModal();}
$('#new-workout').onclick=()=>openEditor();$('#close-editor').onclick=()=>editor.close();$('#add-exercise').onclick=()=>addExercise();
$('#previous').onclick=()=>{if(view==='week')week=addDays(week,-7);else month=new Date(month.getFullYear(),month.getMonth()-1,1);loadWeek()};
$('#next').onclick=()=>{if(view==='week')week=addDays(week,7);else month=new Date(month.getFullYear(),month.getMonth()+1,1);loadWeek()};
$('#today').onclick=()=>{week=monday(new Date());month=new Date(new Date().getFullYear(),new Date().getMonth(),1);loadWeek()};
function showTraining(next){view=next;$('#training-actions').hidden=false;$('.training').hidden=false;$('#food-view').hidden=true;$('#coach-view').hidden=true;$('#view-food').removeAttribute('aria-current');$('#view-coach').removeAttribute('aria-current');loadWeek();}
$('#view-week').onclick=()=>showTraining('week');$('#view-month').onclick=()=>showTraining('month');$('#view-food').onclick=showFood;$('#view-coach').onclick=showCoach;
form.addEventListener('submit',async event=>{
 event.preventDefault();
 const cards=[...document.querySelectorAll('.exercise-card')];
 if(!cards.length){$('#form-error').textContent='Add at least one exercise.';return;}
 const sets=cards.flatMap(card=>[...card.querySelectorAll('.set-row')].map(row=>({exercise:$('[name=exercise]',card).value,exercise_id:$('[name=exercise_id]',card).value||null,reps:Number($('[name=reps]',row).value),weight:Number($('[name=weight]',row).value),unit:$('[name=unit]',row).value})));
 if(sets.length>100){$('#form-error').textContent='A workout can contain at most 100 sets.';return;}
 const payload={date:form.elements.date.value,title:form.elements.title.value,garmin_activity_id:form.elements.garmin_activity_id.value?Number(form.elements.garmin_activity_id.value):null,sets};
 if(form.elements.garmin_activity_id.disabled){$('#form-error').textContent='Wait for Garmin activities to load.';return;}
 const button=form.querySelector('[type=submit]');button.disabled=true;$('#form-error').textContent='';
 try{const response=await fetch(editing?`/api/workouts/${editing.id}`:'/api/workouts',{method:editing?'PUT':'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(payload)});if(!response.ok)throw new Error(await response.text());editor.close();week=monday(new Date(`${payload.date}T12:00:00`));month=new Date(Number(payload.date.slice(0,4)),Number(payload.date.slice(5,7))-1,1);await loadWeek();status.textContent='Workout saved.';}catch(error){$('#form-error').textContent=error.message||'Unable to save workout.';}finally{button.disabled=false;}
});
$('#delete-workout').onclick=async()=>{if(!editing||!confirm('Delete this workout?'))return;try{const response=await fetch(`/api/workouts/${editing.id}`,{method:'DELETE'});if(!response.ok)throw new Error('Could not delete workout.');editor.close();await loadWeek();status.textContent='Workout deleted.';}catch(error){$('#form-error').textContent=error.message;}};
loadWeek();
checkGarmin();
setInterval(checkGarmin,30000);
