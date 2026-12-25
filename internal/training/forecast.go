package training

import (
	"fmt"
	"slices"
	"strings"
	"time"

	"github.com/petersapountzis/kinisi/internal/catalog"
)

// Suggestion is a preview. Nothing is scheduled or marked complete by Forecast.
type Suggestion struct {
	Date      string           `json:"date"`
	Title     string           `json:"title"`
	Reason    string           `json:"reason"`
	Exercises []Recommendation `json:"exercises"`
}

const (
	upperDay = "Upper body"
	lowerDay = "Lower body"
	fullDay  = "Full body"
)

type liftSession struct {
	date      time.Time
	split     string
	exercises []string
}

// Forecast looks at the next seven calendar dates, including today. A day
// already occupied by a workout, activity or explicit plan stays untouched.
func Forecast(today time.Time, history []Workout, blocked map[string]bool) []Suggestion {
	today, _ = time.Parse(time.DateOnly, today.Format(time.DateOnly))
	result := []Suggestion{}
	lifts := []Workout{}
	sessions := []liftSession{}
	reservations := []liftSession{}
	occupied := make(map[string]bool)
	for _, w := range history {
		occupied[w.Date] = true
		date, err := time.Parse(time.DateOnly, w.Date)
		if err != nil {
			continue
		}
		if isTherapy(w.Title) {
			// Exclude rehab from templates, but stop an older performance
			// from triggering an increase after a more recent rehab lift.
			if !date.After(today) {
				lifts = append(lifts, w)
			}
			continue
		}
		session := classifyLift(date, w)
		if len(session.exercises) == 0 || date.After(today) {
			// An accepted draft reserves its split without teaching the
			// weekday model or becoming a source of loads or exercises.
			if session.split != "" && len(w.Sets) > 0 {
				reservations = append(reservations, liftSession{date: date, split: session.split})
			}
			continue
		}
		lifts = append(lifts, w)
		if session.split != "" {
			sessions = append(sessions, session)
		}
	}
	slices.SortStableFunc(sessions, func(a, b liftSession) int { return a.date.Compare(b.date) })
	schedule := liftWeekdays(sessions)
	balance := slices.Concat(sessions, reservations)
	for offset := 0; offset < 7; offset++ {
		date := today.AddDate(0, 0, offset)
		key := date.Format(time.DateOnly)
		if occupied[key] || blocked[key] || !schedule[date.Weekday()] {
			continue
		}
		split, reason := chooseSplit(date, balance)
		if split == "" {
			continue
		}
		exercises, source := templateFor(date, split, sessions)
		suggestion := Suggestion{Date: key, Title: split, Reason: reason + " " + source}
		// The latest per-exercise histories can come from different
		// workouts. Their combined size may exceed the editor limit.
		remaining := 100
		for _, exercise := range exercises {
			rec := Recommend(exercise, lifts)
			if len(rec.Sets) > remaining {
				suggestion.Reason += " Shortened to the 100-set limit."
				if remaining > 0 {
					rec.Sets = rec.Sets[:remaining]
					suggestion.Exercises = append(suggestion.Exercises, rec)
				}
				break
			}
			suggestion.Exercises = append(suggestion.Exercises, rec)
			remaining -= len(rec.Sets)
		}
		result = append(result, suggestion)
		// Project the balance of the week, never future weights or repetitions.
		balance = append(balance, liftSession{date: date, split: split})
	}
	return result
}

// A recurring training day can displace a default. One unusual workout
// cannot change the cadence, and multiple entries on one date count once.
func liftWeekdays(sessions []liftSession) map[time.Weekday]bool {
	preference := []time.Weekday{time.Monday, time.Tuesday, time.Thursday, time.Friday, time.Wednesday, time.Saturday, time.Sunday}
	var frequency [7]int
	for i, s := range sessions {
		if i == 0 || !s.date.Equal(sessions[i-1].date) {
			frequency[s.date.Weekday()]++
		}
	}
	score := func(day time.Weekday) int { return max(1, frequency[day]) }
	slices.SortStableFunc(preference, func(a, b time.Weekday) int { return score(b) - score(a) })
	days := map[time.Weekday]bool{}
	for _, day := range preference[:4] {
		days[day] = true
	}
	return days
}

func chooseSplit(date time.Time, sessions []liftSession) (string, string) {
	monday := date.AddDate(0, 0, -(int(date.Weekday())+6)%7)
	weekly := map[string]int{}
	prior := map[string]int{}
	nextMonday := monday.AddDate(0, 0, 7)
	pattern := map[string]int{}
	last := ""
	var lastDate time.Time
	for _, s := range sessions {
		if !s.date.Before(monday) && s.date.Before(nextMonday) {
			weekly[s.split]++
			if s.date.Before(date) {
				prior[s.split]++
				if s.date.After(lastDate) {
					last, lastDate = s.split, s.date
				}
			}
		}
		if len(s.exercises) > 0 && s.date.Weekday() == date.Weekday() {
			pattern[s.split]++
		}
	}
	if weekly[upperDay]+weekly[lowerDay]+weekly[fullDay] >= 4 {
		return "", ""
	}
	for _, kind := range []string{upperDay, lowerDay, fullDay} {
		if pattern[kind] >= 2 && 2*pattern[kind] > pattern[upperDay]+pattern[lowerDay]+pattern[fullDay] && (kind == fullDay || weekly[kind] < 2) {
			return kind, fmt.Sprintf("%d previous %ss followed this split.", pattern[kind], date.Weekday())
		}
	}
	// A later reservation should not reshuffle earlier suggestions unless
	// the split is already full. Preserve the chronological alternation.
	if weekly[upperDay] >= 2 {
		return lowerDay, "Two upper days are already accounted for this week."
	}
	if weekly[lowerDay] >= 2 {
		return upperDay, "Two lower days are already accounted for this week."
	}
	kind := upperDay
	if last == "" {
		if date.Weekday() == time.Tuesday || date.Weekday() == time.Friday {
			kind = lowerDay
		}
		return kind, "Starting from two upper and two lower days a week."
	}
	if prior[upperDay] > prior[lowerDay] || (prior[upperDay] == prior[lowerDay] && last == upperDay) {
		kind = lowerDay
	}
	return kind, "Balancing upper and lower days across this week."
}

// Prefer the most recent matching weekday to preserve alternating A/B
// movements. Only sessions with completed sets enter this list.
func templateFor(date time.Time, split string, sessions []liftSession) ([]string, string) {
	var latest *liftSession
	for i := len(sessions) - 1; i >= 0; i-- {
		s := &sessions[i]
		if s.split != split {
			continue
		}
		if latest == nil {
			latest = s
		}
		if s.date.Weekday() == date.Weekday() {
			latest = s
			break
		}
	}
	if latest != nil {
		return latest.exercises, "Exercises from " + latest.date.Format("Jan 2, 2006") + "."
	}
	if split == lowerDay {
		return []string{"Leg Press", "Leg Curl", "Hip Thrust"}, "Starter exercises. Review each target before accepting."
	}
	return []string{"Bench Press", "Seated Cable Row", "Dumbbell Shoulder Press"}, "Starter exercises. Review each target before accepting."
}

func isTherapy(title string) bool {
	t := strings.ToLower(title)
	return strings.Contains(t, "rehab") || strings.Contains(t, "therapy") || strings.Contains(t, "physio")
}

func classifyLift(date time.Time, w Workout) liftSession {
	s := liftSession{date: date}
	seen := map[string]bool{}
	upper, lower := false, false
	for _, set := range w.Sets {
		name := strings.TrimSpace(set.Exercise)
		key := strings.ToLower(name)
		if name == "" || seen[key] || set.Reps == nil || set.Weight == nil || (set.Completed != nil && !*set.Completed) {
			continue
		}
		seen[key] = true
		s.exercises = append(s.exercises, name)
		if set.ExerciseID != nil {
			if library, err := catalog.Load(); err == nil {
				if ex, ok := library.Lookup(*set.ExerciseID); ok {
					for _, muscle := range ex.Muscles {
						if muscle.Role != "primary" {
							continue
						}
						switch muscle.Group {
						case "quads", "hamstrings", "calves", "adductors", "glutes":
							lower = true
						case "biceps", "triceps", "chest", "back", "shoulders", "forearms":
							upper = true
						}
					}
					continue
				}
			}
		}
		for _, part := range []string{"squat", "deadlift", "leg ", "lunge", "calf", "hip thrust", "rdl"} {
			if strings.Contains(key, part) {
				lower = true
			}
		}
		for _, part := range []string{"bench", "row", "pull-up", "pulldown", "shoulder", "bicep", "tricep", "overhead press"} {
			if strings.Contains(key, part) {
				upper = true
			}
		}
	}
	title := " " + strings.Join(strings.FieldsFunc(strings.ToLower(w.Title), func(r rune) bool { return r < 'a' || r > 'z' }), " ") + " "
	up, down := strings.Contains(title, " upper "), strings.Contains(title, " lower ") || strings.Contains(title, " legs ")
	switch {
	case strings.Contains(title, " full body ") || strings.Contains(title, " fullbody ") || (up && down):
		s.split = fullDay
	case up:
		s.split = upperDay
	case down:
		s.split = lowerDay
	case upper && lower:
		s.split = fullDay
	case upper:
		s.split = upperDay
	case lower:
		s.split = lowerDay
	}
	return s
}
