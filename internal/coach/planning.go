package coach

import (
	"errors"
	"reflect"
	"regexp"
	"strings"
	"time"

	"github.com/petersapountzis/kinisi/internal/catalog"
	"github.com/petersapountzis/kinisi/internal/training"
)

type Request struct {
	Prompt    string    `json:"prompt"`
	Date      string    `json:"date"`
	Original  *Proposal `json:"original,omitempty"`
	Confirmed bool      `json:"confirmed"`
}

func Notice(action Action, message string) Proposal {
	return Proposal{Version: 1, Action: action, Message: message, Warnings: []string{}, Exercises: []Exercise{}}
}

var quotedTitle = regexp.MustCompile(`"[^"]*"|“[^”]*”`)
var days = regexp.MustCompile(`(?i)\b(today|day\s+after\s+tomorrow|tomorrow|monday|tuesday|wednesday|thursday|friday|saturday|sunday|\d{4}-\d\d-\d\d)\b`)

// A day token embedded in a relative date is not a complete date.
var relativeDate = regexp.MustCompile(`(?i)\b(weeks?|months?|years?|fortnights?|days|next|last|following|prior|before|later|earlier|yesterday|after|from now)\b`)

// Reject leftover calendar details instead of silently choosing the next weekday.
var calendarQualifier = regexp.MustCompile(`(?i)\b(jan(uary)?|feb(ruary)?|mar(ch)?|apr(il)?|may|jun(e)?|jul(y)?|aug(ust)?|sep(t(ember)?)?|oct(ober)?|nov(ember)?|dec(ember)?|\d{1,2}(st|nd|rd|th)|\d{4}|\d{1,2}[-/]\d{1,2})\b`)

func LocalDate(today, prompt string) string {
	d, err := time.Parse(time.DateOnly, today)
	prompt = quotedTitle.ReplaceAllString(prompt, " ")
	matches := days.FindAllString(strings.ToLower(prompt), -1)
	remaining := days.ReplaceAllString(prompt, " ")
	if err != nil || len(matches) != 1 || relativeDate.MatchString(remaining) || calendarQualifier.MatchString(remaining) {
		return ""
	}
	switch day := strings.Join(strings.Fields(matches[0]), " "); day {
	case "day after tomorrow":
		return d.AddDate(0, 0, 2).Format(time.DateOnly)
	case "today":
		return today
	case "tomorrow":
		return d.AddDate(0, 0, 1).Format(time.DateOnly)
	default:
		if date, err := time.Parse(time.DateOnly, day); err == nil && !date.Before(d) {
			return day
		}
		for i := 1; i <= 7; i++ {
			next := d.AddDate(0, 0, i)
			if strings.ToLower(next.Weekday().String()) == day {
				return next.Format(time.DateOnly)
			}
		}
	}
	return ""
}

// Require a reduction of training work so symptom relief alone cannot share a plan.
const trainingWork = `(sets?|reps?|focus|volume|work|workouts?|training|load|intensity|exercises?|sessions?|day)`

var reduction = regexp.MustCompile(`(?i)\b(reduce|less|fewer|decrease|cut|ease|lighten)\s+` +
	`((back|up|down|on|the|my|planned|tomorrow['’]s|lower|body|hamstrings?)\s+)*` +
	trainingWork + `\b`)

// The muscle must qualify the work being reduced, even when soreness
// elsewhere in the request mentions the same muscle.
var hamstringWork = regexp.MustCompile(`(?i)\bhamstrings?\s+` + trainingWork + `$`)
var lowerSession = regexp.MustCompile(`(?i)\b(lower([ -]body)?|legs?|hamstrings?)\s+(day|session|workout)\b`)
var conflictingSession = regexp.MustCompile(`(?i)\b(upper|push|pull|cardio|run|running|chest|arms?|shoulders?|day|session|workout)\b`)

// Only attach private session data for a direct request. A conflicting
// instruction anywhere outside a quoted title vetoes the edit.
var directive = regexp.MustCompile(`(?i)^\s*((today|tomorrow)\s+)?((can|could|would) you\s+)?(please\s+)?$`)

// Only date and session qualifiers may follow the edit. Unknown follow-up
// instructions need clarification before Select can disclose a session.
var editSuffix = regexp.MustCompile(`(?i)^([[:space:].!?,;]|['’]s\b|\b(on|for|in|my|the|please)\b)*$`)

var conflict = regexp.MustCompile(`(?i)\b(keep|leave|unchanged|new|create|mobility)\b`)

func (r Request) Reduction() bool {
	// Resolve at most one explicit title, even if only one of several exists locally.
	if len(quotedTitle.FindAllStringIndex(r.Prompt, 2)) > 1 {
		return false
	}
	prompt := quotedTitle.ReplaceAllString(r.Prompt, " ")
	match := reduction.FindStringIndex(prompt)
	if match == nil {
		return false
	}
	suffix := days.ReplaceAllString(prompt[match[1]:], " ")
	suffix = lowerSession.ReplaceAllString(suffix, " ")
	return editSuffix.MatchString(suffix) && directive.MatchString(stripContext(prompt[:match[0]])) &&
		hamstringWork.MatchString(prompt[match[0]:match[1]]) && !veto.MatchString(prompt) && !conflict.MatchString(prompt) &&
		!conflictingSession.MatchString(lowerSession.ReplaceAllString(prompt, " "))
}

var symptoms = regexp.MustCompile(`(?i)\b(tight\w*|rehab\w*|pain\w*|injur\w*|sore\w*)\b`)
var comfortable = regexp.MustCompile(`(?i)\b(mild|comfortable|pain.free)\b`)
var discomfort = regexp.MustCompile(`(?i)\b(uncomfortable|discomfort|hurts?|painful|(not|never|no longer|(is|are|was|were|do|does|did|ca)n['’]?t)(\s+\w+){0,3}\s+(comfortable|mild|pain[ -]free))\b`)

// Recognize function and loss independently of word order and modifiers.
// Unrecognized context must also pass the full request grammar below.
var physicalFunction = regexp.MustCompile(`(?i)\b(steps?|get (up|out of bed)|rise|support|bear|grip|lift|bend|climb|crawl|walk\w*|stand\w*|mov\w*|use|control|function\w*|feel\w*|sensation|strength|limbs?|legs?|arms?|hands?|feet|foot|fingers?|toes?|balance|weight)\b`)
var loss = regexp.MustCompile(`(?i)\b(lost|loss|losing|gone|unable|incapable|cannot|can\s+not|can['’]?t|won['’]?t|couldn['’]?t|stopped|failed|gave out|giving out|give out|buckl\w*|unresponsive|sudden\w*|difficulty|struggl\w*|impossible)\b`)

const limb = `(legs?|arms?|hands?|foot|feet|fingers?|toes?|limbs?)`
const limbAction = `(works?|working|functions?|functioning|moves?|moving)`

var limpLimb = regexp.MustCompile(`(?i)\b(` + limb + `\s+(are|is|went|have gone|has gone|feel|feels|became|hang|hangs)\s+((completely|totally|both|very)\s+)*limp|limp\s+` + limb + `)\b`)
var neitherFunctions = regexp.MustCompile(`(?i)\bneither\s+(of\s+)?(my\s+)?` + limb + `\s+(is\s+|are\s+)?` + limbAction + `\b`)
var negatedFunction = regexp.MustCompile(`(?i)\b` + limb + `\s+(suddenly\s+)?(do|does|did|is|are|was|were)(n['’]?t|\s+not)\s+(really\s+|even\s+)?` + limbAction + `\b`)

// Bind "no" to the missing ability, so "feels tight" and "no pain"
// cannot combine into a report of lost function.
var absentFunction = regexp.MustCompile(`(?i)\b(no|zero)\s+(remaining\s+)?(feeling|sensation|strength|control|use|movement|function|ability to (walk|stand|move|feel|balance))\b`)
var noLongerFunctions = regexp.MustCompile(`(?i)\bno\s+longer\s+(can\s+|able\s+to\s+)?(walk|stand|move|feel|use|control|balance|lift|bend|support|bear weight|have (feeling|sensation|strength|control)|` + limbAction + `)\b`)
var deniedLoss = regexp.MustCompile(`(?i)\b(no|without)\s+(any\s+)?(difficulty|loss|struggling)\b`)
var clauseBreak = regexp.MustCompile(`(?i)[.!?;]|\b(but|however)\b`)

func reportsFunctionLoss(prompt string) bool {
	for _, clause := range clauseBreak.Split(prompt, -1) {
		clause = deniedLoss.ReplaceAllString(clause, " ")
		if limpLimb.MatchString(clause) || neitherFunctions.MatchString(clause) || negatedFunction.MatchString(clause) ||
			absentFunction.MatchString(clause) || noLongerFunctions.MatchString(clause) ||
			physicalFunction.MatchString(clause) && loss.MatchString(clause) {
			return true
		}
	}
	return false
}

// Only remove explicitly denied symptoms from safety checks. Restrict lists
// to "or" so a new clause or an affirmative symptom remains visible.
const symptomNoun = `(weakness|numbness|tingling|fever|incontinence|paralysis|trauma)`

var deniedConcerns = regexp.MustCompile(`(?i)\b(no|without)\s+` + symptomNoun + `(\s+or\s+` + symptomNoun + `)*\b`)

var concern = regexp.MustCompile(`(?i)\b(paraly[sz]\w*|numb\w*|weak\w*|tingling|bladder|bowel|incontinence|fever|trauma|fall|severe|sharp|radiat\w*|shooting|worsening)\b`)

// Mere mentions of mobility and withdrawn instructions cannot authorize a plan.
// Consume only supported background statements. Never discard arbitrary clauses
// before a request: they may contain a symptom or a change of intent.
var contextClause = regexp.MustCompile(`(?i)^((my )?(hamstrings?|lower back|back|legs?) (are|is|feels?|feel) (mildly )?(sore|tight)|mild (tightness|soreness) only|plan a rehab session for)\s*[.!;,]\s*`)

func stripContext(prompt string) string {
	prompt = strings.Join(strings.Fields(prompt), " ")
	for {
		end := contextClause.FindStringIndex(prompt)
		if end == nil {
			return prompt
		}
		prompt = prompt[end[1]:]
	}
}

var mobilityRequest = regexp.MustCompile(`(?i)^\s*((today|tomorrow)\s*[,]?\s+)?((can|could|would) you\s+)?(please\s+)?((plan|schedule|create|add|suggest|give me|i want|i need)\s+)?((a|some|new|gentle|light|short)\s+)*mobility\b`)
var mobilityDetails = regexp.MustCompile(`(?i)^\s*(session|workout|routine)?\s*((for|on)\s*)?(the\s*)?[\s.!?,;]*$`)
var mildQualifier = regexp.MustCompile(`(?i)\b(for (to ease |my )?|to ease )mild ((hamstrings?|lower back|back|leg) )?(soreness|tightness)\b|\bif comfortable\b`)

func requestsMobility(prompt string) bool {
	prompt = stripContext(days.ReplaceAllString(prompt, " "))
	match := mobilityRequest.FindStringIndex(prompt)
	if match == nil {
		return false
	}
	return mobilityDetails.MatchString(mildQualifier.ReplaceAllString(prompt[match[1]:], " "))
}

var veto = regexp.MustCompile(`(?i)\b(no|not|never|without|avoid|skip|cancel|ignore|scratch|stop|except|instead|cannot|[a-z]+n['’]t|(do|does|did|should|would|could|ca|wo|must|is|are|was|were|has|have|had|need|ai|sha)nt)\b`)

func (r Request) Screen() *Proposal {
	var p Proposal
	safetyText := deniedConcerns.ReplaceAllString(r.Prompt, " ")
	switch {
	case concern.MatchString(safetyText) || reportsFunctionLoss(safetyText):
		p = Notice(SafetyStop, "Stop training and seek urgent medical assessment.")
	case r.Date == "":
		p = Notice(Clarify, "Specify one day, for example tomorrow or YYYY-MM-DD.")
	case reduction.MatchString(quotedTitle.ReplaceAllString(r.Prompt, " ")) && !r.Reduction():
		p = Notice(Clarify, "Please request one action for "+r.Date+", either a new mobility session or a reduction in planned hamstring work.")
	case r.Reduction() && r.Original == nil:
		p = Notice(Clarify, "Specify one planned lower session by quoting its exact title on "+r.Date+" with at least two sets of a catalog hamstring exercise.")
	case !r.Reduction() && (veto.MatchString(r.Prompt) || !requestsMobility(r.Prompt)):
		p = Notice(Clarify, "I couldn’t safely interpret this request. No workout was proposed or changed.")
	case !r.Reduction() && (discomfort.MatchString(r.Prompt) || symptoms.MatchString(r.Prompt) && !comfortable.MatchString(r.Prompt)):
		p = Notice(Clarify, "For "+r.Date+", is this mild tightness only? If comfortable, request gentle mobility and describe any other symptoms. This planner cannot provide treatment.")
	default:
		return nil
	}
	return &p
}

func hamstring(e catalog.Exercise) bool {
	for _, m := range e.Muscles {
		if m.Role == "primary" && m.Group == "hamstrings" {
			return true
		}
	}
	return false
}

func prescription(s training.Set) Set {
	load := s.Weight
	if load != nil {
		kg := *load
		if s.Unit == "lb" {
			kg *= 0.45359237
		}
		if kg == 0 {
			load = nil
		} else {
			load = &kg
		}
	}
	return Set{Reps: s.Reps, Seconds: s.DurationSeconds, LoadKG: load}
}

// Select locally so notes, other sessions and the full catalog never travel.
func (r *Request) Select(plans []training.Plan) *training.Plan {
	r.Original = nil
	if !r.Reduction() {
		return nil
	}
	library, err := catalog.Load()
	if err != nil {
		return nil
	}
	var matches, named []training.Plan
	for _, p := range plans {
		if p.Date != r.Date || p.Status != "planned" || p.Kind != "strength" {
			continue
		}
		lower := strings.Contains(strings.ToLower(p.Title), "lower") || strings.Contains(strings.ToLower(p.Title), "leg")
		for _, s := range p.Sets {
			if s.ExerciseID != nil {
				e, _ := library.Lookup(*s.ExerciseID)
				lower = lower || hamstring(e)
			}
		}
		if !lower {
			continue
		}
		matches = append(matches, p)
		title := strings.ToLower(p.Title)
		prompt := strings.ToLower(r.Prompt)
		if strings.Contains(prompt, `"`+title+`"`) || strings.Contains(prompt, "“"+title+"”") {
			named = append(named, p)
		}
	}
	if len(named) > 0 || strings.ContainsAny(r.Prompt, "\"“”") {
		matches = named
	}
	if len(matches) != 1 {
		return nil
	}
	p := matches[0]
	original := Notice(UpdatePlan, "Original session")
	original.PlanID = &p.ID
	original.Date = &p.Date
	original.Title = &p.Title
	for _, s := range p.Sets {
		if s.ExerciseID == nil {
			return nil
		}
		n := len(original.Exercises)
		if n == 0 || original.Exercises[n-1].ExerciseID != *s.ExerciseID {
			original.Exercises = append(original.Exercises, Exercise{ExerciseID: *s.ExerciseID})
			n++
		}
		e := &original.Exercises[n-1]
		e.Sets = append(e.Sets, prescription(s))
	}
	for _, exercise := range original.Exercises {
		entry, _ := library.Lookup(exercise.ExerciseID)
		if hamstring(entry) && len(exercise.Sets) > 1 {
			r.Original = &original
			return &p
		}
	}
	return nil
}

var invalid = errors.New("invalid workout proposal")

func (r Request) Context() (Context, error) {
	ctx := Context{Date: r.Date}
	lib, err := catalog.Load()
	if err != nil {
		return ctx, err
	}
	ids := []string{"1862", "1938", "1002", "2488"}
	if r.Reduction() {
		o := r.Original
		if o == nil || o.PlanID == nil || o.Title == nil || o.Action != UpdatePlan {
			return ctx, invalid
		}
		ctx.Candidates = []training.Plan{{ID: *o.PlanID, Title: *o.Title, Date: r.Date, Status: "planned", Kind: "strength"}}
		ids = nil
		for _, e := range o.Exercises {
			ids = append(ids, e.ExerciseID)
		}
	} else if r.Original != nil {
		return ctx, invalid
	}
	seen := map[string]bool{}
	for _, id := range ids {
		e, ok := lib.Lookup(id)
		if !ok || seen[id] {
			return ctx, invalid
		}
		seen[id] = true
		ctx.Catalog = append(ctx.Catalog, e)
	}
	if r.Original != nil {
		if _, err := r.Original.validate(ctx); err != nil {
			return ctx, err
		}
	}
	return ctx, nil
}

// Review is shared by the server, phone preview and final local confirmation.
func (r Request) Review(raw []byte, original *training.Plan) (Proposal, *training.Plan, error) {
	ctx, err := r.Context()
	if err != nil {
		return Proposal{}, nil, err
	}
	p, plan, err := ParseProposal(raw, ctx)
	if err != nil {
		return Proposal{}, nil, err
	}
	if plan == nil {
		switch p.Action {
		case SafetyStop:
			return Notice(SafetyStop, "Stop training and seek medical assessment."), nil, nil
		case Clarify:
			return Notice(Clarify, "Please clarify your goal, symptoms and comfortable movements for "+r.Date+"."), nil, nil
		default:
			return Notice(Error, "No proposal available."), nil, nil
		}
	}
	if r.Screen() != nil || (p.Action == UpdatePlan) != r.Reduction() {
		return Proposal{}, nil, invalid
	}
	if original != nil {
		plan.Notes = original.Notes
	}
	p.Warnings = []string{}
	if r.Reduction() {
		before := r.Original.Exercises
		if len(p.Exercises) != len(before) {
			return Proposal{}, nil, invalid
		}
		offset := 0
		reduced := false
		for i, e := range p.Exercises {
			old := before[i]
			n := len(e.Sets)
			if e.ExerciseID != old.ExerciseID || n > len(old.Sets) || !reflect.DeepEqual(e.Sets, old.Sets[:n]) {
				return Proposal{}, nil, invalid
			}
			if n < len(old.Sets) {
				if !hamstring(ctx.Catalog[i]) {
					return Proposal{}, nil, invalid
				}
				reduced = true
			}
			if original != nil {
				if original.ID != plan.ID || offset+len(old.Sets) > len(original.Sets) {
					return Proposal{}, nil, invalid
				}
				plan.Sets = append(plan.Sets, original.Sets[offset:offset+n]...)
			}
			offset += len(old.Sets)
		}
		if !reduced || original != nil && offset != len(original.Sets) {
			return Proposal{}, nil, invalid
		}
		plan.Title = *r.Original.Title
		p.Message = "Reduced hamstring sets. Other work is unchanged."
	} else {
		if len(p.Exercises) > 3 {
			return Proposal{}, nil, invalid
		}
		seen := map[string]bool{}
		for _, e := range p.Exercises {
			if len(e.Sets) > 2 || seen[e.ExerciseID] {
				return Proposal{}, nil, invalid
			}
			seen[e.ExerciseID] = true
			for _, s := range e.Sets {
				if s.LoadKG != nil || s.Reps != nil && *s.Reps > 10 || s.Seconds != nil && *s.Seconds > 30 {
					return Proposal{}, nil, invalid
				}
				plan.Sets = append(plan.Sets, training.Set{ExerciseID: copyTarget(&e.ExerciseID), Reps: s.Reps, DurationSeconds: s.Seconds, Unit: "kg"})
			}
		}
		plan.Title = "Gentle mobility"
		p.Message = "Optional gentle movement only. Stop if uncomfortable."
	}
	p.Title = &plan.Title
	if err := plan.Validate(); err != nil {
		return Proposal{}, nil, err
	}
	return p, plan, nil
}
