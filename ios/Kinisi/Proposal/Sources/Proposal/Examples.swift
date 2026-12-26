import Foundation

enum Example {
    static let original = """
    {"version":1,"action":"update_plan","plan_id":42,"date":"2027-01-04",
     "title":"Lower body","message":"Original session","warnings":[],
     "exercises":[
       {"exercise_id":"squat","sets":[{"reps":8,"seconds":null,"load_kg":40}]},
       {"exercise_id":"leg_curl","sets":[{"reps":10,"seconds":null,"load_kg":20},
         {"reps":10,"seconds":null,"load_kg":20},{"reps":10,"seconds":null,"load_kg":20}]}]}
    """
    static let lower = """
    {"version":1,"action":"update_plan","plan_id":42,"date":"2027-01-04",
     "title":"Lower body","message":"Reduce hamstring volume by one set.","warnings":[],
     "exercises":[
       {"exercise_id":"squat","sets":[{"reps":8,"seconds":null,"load_kg":40}]},
       {"exercise_id":"leg_curl","sets":[{"reps":10,"seconds":null,"load_kg":20},
         {"reps":10,"seconds":null,"load_kg":20}]}]}
    """
    static let mobility = """
    {"version":1,"action":"create_plan","plan_id":null,"date":"2027-01-05",
     "title":"Tuesday mobility","message":"Add a short mobility session.","warnings":["Use a comfortable range."],
     "exercises":[
       {"exercise_id":"hip_circles","sets":[{"reps":8,"seconds":null,"load_kg":null}]},
       {"exercise_id":"child_pose","sets":[{"reps":null,"seconds":30,"load_kg":null}]}]}
    """

    static func notice(_ action: String, _ message: String) -> String {
        """
        {"version":1,"action":"\(action)","plan_id":null,"date":null,"title":null,
         "exercises":[],"message":"\(message)","warnings":[]}
        """
    }
}
