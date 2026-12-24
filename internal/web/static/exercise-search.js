/* Common names come first; the complete catalog and custom names remain available. */
(function (root) {
 const common = [
  'Bench Press','Dumbbell Bench Press','Incline Dumbbell Bench Press','Barbell Incline Bench Press',
  'Barbell Full Squat','Dumbbell Goblet Squat','Bulgarian Split Squat with Dumbbells','Leg Press',
  'Conventional Deadlift','Barbell Romanian Deadlift (RDL)','Dumbbell Romanian Deadlift','Trap Bar Deadlift',
  'Barbell Shoulder Press','Dumbbell Shoulder Press','Seated Cable Row','Lat Pulldown',
  'Triceps Pushdown','Dumbbell Biceps Curl','Leg Curl','Standing Calf Raises'
 ];
 const priority = new Map(common.map((name,i)=>[name.toLowerCase(),i]));
 function words(value) {
  return value.toLowerCase().replace(/\bdbs?\b/g,'dumbbell').replace(/\bbb\b/g,'barbell').replace(/\brdl\b/g,'romanian deadlift').replace(/[^a-z0-9]+/g,' ').trim().split(/\s+/).filter(Boolean);
 }
 function search(exercises, input, category='') {
  const terms=words(input);
  return exercises.map(exercise=>{
   if(category && !exercise.categories.includes(category))return null;
   const name=words(exercise.name), haystack=[...name,...words(exercise.muscles.map(m=>m.name).join(' '))];
   if(!terms.every(term=>haystack.some(word=>word.startsWith(term))))return null;
   const exact=terms.length && terms.every(term=>name.includes(term));
   const rank=priority.get(exercise.name.toLowerCase());
   return {exercise,score:(exact?1000:0)+(rank===undefined?0:500-rank)-name.length};
  }).filter(Boolean).sort((a,b)=>b.score-a.score||a.exercise.name.localeCompare(b.exercise.name)).map(item=>item.exercise);
 }
 root.searchExercises=search;
 if(typeof module!=='undefined')module.exports={searchExercises:search};
})(typeof globalThis==='undefined'?this:globalThis);
