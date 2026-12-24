(function(root){
 function isRun(activity){return /run/i.test(activity.activityType?.typeKey||'');}
 function isComplete(set){return set.completed!==false&&set.reps!=null&&set.weight!=null;}
 function totals(workouts,activities){
  const sets=workouts.flatMap(workout=>workout.sets.filter(isComplete)), valid=(value)=>Number.isFinite(value)&&value>=0;
  const durations=activities.map(a=>a.duration).filter(valid),distances=activities.filter(isRun).map(a=>a.distance).filter(valid);
  return {sets:sets.length,volume:sets.reduce((sum,set)=>sum+set.reps*set.weight*(set.unit==='kg'?2.20462262185:1),0),seconds:durations.length?durations.reduce((a,b)=>a+b,0):null,meters:distances.length?distances.reduce((a,b)=>a+b,0):null};
 }
 function activityDays(workouts,activities){
  const counts=new Map(),linked=new Set();
  function add(date){if(date)counts.set(date,(counts.get(date)||0)+1);}
  for(const workout of workouts){if(!workout.sets.some(isComplete))continue;add(workout.date);if(workout.garmin_activity_id)linked.add(workout.garmin_activity_id);}
  for(const activity of activities)if(!linked.has(activity.activityId))add(activity.startTimeLocal?.slice(0,10));
  return counts;
 }
 root.kinisiDashboard={totals,activityDays,isComplete};
 if(typeof module!=='undefined')module.exports=root.kinisiDashboard;
})(globalThis);
