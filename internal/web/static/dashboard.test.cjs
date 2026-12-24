const {test}=require('node:test');
const assert=require('node:assert/strict');
const {totals,activityDays}=require('./dashboard.js');
test('totals use actual Garmin fields and convert kg to pounds',()=>{
 const t=totals([{sets:[{weight:10,reps:5,unit:'kg'},{weight:20,reps:4,unit:'lb'}]}],[{duration:1800,distance:1609.344,activityType:{typeKey:'running'}},{duration:1200,distance:1000,activityType:{typeKey:'cycling'}}]);
 assert.equal(t.seconds,3000);assert.equal(t.meters,1609.344);assert.equal(t.sets,2);assert.ok(Math.abs(t.volume-190.231)<.01);
 assert.equal(totals([],[]).seconds,null);assert.equal(totals([],[]).meters,null);
});
test('calendar excludes empty workouts and deduplicates linked Garmin activity',()=>{
 const counts=activityDays([{date:'2026-12-01',sets:[{}],garmin_activity_id:1},{date:'2026-12-02',sets:[]}],[{activityId:1,startTimeLocal:'2026-12-01 10:00:00'},{activityId:2,startTimeLocal:'2026-12-02 10:00:00'}]);
 assert.equal(counts.get('2026-12-01'),1);assert.equal(counts.get('2026-12-02'),1);
});
