const { test } = require('node:test');
const assert = require('node:assert/strict');
const { searchExercises } = require('./exercise-search.js');
const exercises = [
 {name:'Elbows Tucked DB Bench Press',categories:['Chest'],muscles:[]},
 {name:'Dumbbell Bench Press',categories:['Chest'],muscles:[]},
 {name:'Incline Dumbbell Bench Press',categories:['Chest'],muscles:[]},
 {name:'Barbell Romanian Deadlift (RDL)',categories:['Legs'],muscles:[]},
];
test('common dumbbell bench is first for DB shorthand and word order',()=>{
 for (const query of ['db bench', 'bench dumbbell']) assert.equal(searchExercises(exercises,query,'Chest')[0].name,'Dumbbell Bench Press');
});
test('abbreviations honor category filters',()=>{
 assert.equal(searchExercises(exercises,'bb rdl','Legs')[0].name,'Barbell Romanian Deadlift (RDL)');
 assert.deepEqual(searchExercises(exercises,'db bench','Legs'),[]);
});
