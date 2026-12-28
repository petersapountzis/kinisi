const {test}=require('node:test');
const assert=require('node:assert/strict');
const {totals,activityDays}=require('./dashboard.js');
test('totals use actual Garmin fields and convert kg to pounds',()=>{
 const t=totals([{sets:[{weight:10,reps:5,unit:'kg'},{weight:20,reps:4,unit:'lb'}]}],[{duration:1800,distance:1609.344,activityType:{typeKey:'running'}},{duration:1200,distance:1000,activityType:{typeKey:'cycling'}}]);
 assert.equal(t.seconds,3000);assert.equal(t.meters,1609.344);assert.equal(t.sets,2);assert.ok(Math.abs(t.volume-190.231)<.01);
 assert.equal(totals([],[]).seconds,null);assert.equal(totals([],[]).meters,null);
});
test('calendar excludes empty workouts and deduplicates linked Garmin activity',()=>{
 const counts=activityDays([{date:'2026-12-01',sets:[{reps:5,weight:50}],garmin_activity_id:1},{date:'2026-12-02',sets:[]}],[{activityId:1,startTimeLocal:'2026-12-01 10:00:00'},{activityId:2,startTimeLocal:'2026-12-02 10:00:00'}]);
 assert.equal(counts.get('2026-12-01'),1);assert.equal(counts.get('2026-12-02'),1);
});

test('prepared and partial sets do not count as completed work',()=>{
 const w=[{date:'2026-12-01',sets:[{reps:null,weight:null,unit:'lb'},{reps:8,weight:null,unit:'lb'},{reps:8,weight:0,unit:'lb'}]}];
 assert.equal(totals(w,[]).sets,1);assert.equal(totals(w,[]).volume,0);
 assert.equal(activityDays([{date:'2026-12-01',sets:[{reps:8,weight:null}]}],[]).size,0);
 assert.equal(totals([{sets:[{reps:8,weight:50,unit:'lb',completed:false}]}],[]).sets,0);
 assert.equal(activityDays([{date:'2026-12-01',sets:[{reps:8,weight:50,completed:false}]}],[]).size,0);
});
test('paired dumbbell volume follows the recorded weight convention',()=>{
 const sets=[
  {exercise:'Bulgarian Split Squat with Dumbbells',weight:120,reps:6,unit:'lb'},
  {exercise:'Dumbbell Bench Press',weight:65,reps:9,unit:'lb'},
  {exercise:'Dumbbell Bench Press',weight:65,reps:9,unit:'lb',completed:false}
 ];
 assert.equal(totals([{sets}],[]).volume,120*6+2*65*9);
});
test('only the linked plan folds into the recorded run',()=>{
 const run={activityId:10,distance:7724.8512,activityType:{typeKey:'running'}};
 const matched={matchedActivityId:10,runComparison:'5 mi planned · −0.20 mi'};
 const pending={status:'planned'};
 assert.deepEqual(require('./dashboard.js').visiblePlans([pending,matched],[run]),[pending]);
 assert.equal(run.runComparison,matched.runComparison);
 assert.equal(totals([],[run]).meters,7724.8512);
});
