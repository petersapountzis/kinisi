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
			if !date.Before(today) && session.split != "" && len(w.Sets) > 0 {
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
	schedule := liftWeekdays(today, sessions)
	balance := slices.Concat(sessions, reservations)
	for offset := 0; offset < 7; offset++ {
		date := today.AddDate(0, 0, offset)
		key := date.Format(time.DateOnly)
		if occupied[key] || blocked[key] || !schedule[date.Weekday()] {
			continue
		}
		split, reason := chooseSplit(date, balance, len(schedule))
		if split == "" {
			continue
		}
		if len(sessions) < 4 {
			reason = "Early estimate from limited history."
		}
		exercises, source := templateFor(date, split, sessions)
		if len(exercises) == 0 {
			continue
		}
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

// Count distinct dates. Learn the frequency from two matching complete
// weeks, with four days as the initial upper/lower cadence. Recent weekday
// choices outweigh older ones, but one off-schedule session cannot displace
// a default day.
func liftWeekdays(today time.Time, sessions []liftSession) map[time.Weekday]bool {
	preference := []time.Weekday{time.Monday, time.Tuesday, time.Thursday, time.Friday, time.Wednesday, time.Saturday, time.Sunday}
	monday := today.AddDate(0, 0, -(int(today.Weekday())+6)%7)
	var frequency, score [7]int
	var weeks [2]int
	for i, s := range sessions {
		if i > 0 && sessions[i-1].date.Equal(s.date) {
			continue
		}
		weekday := s.date.Weekday()
		frequency[weekday]++
		score[weekday]++
		if !s.date.Before(today.AddDate(0, 0, -28)) {
			score[weekday] += 3
		}
		if s.date.Before(monday) && !s.date.Before(monday.AddDate(0, 0, -14)) {
			if s.date.Before(monday.AddDate(0, 0, -7)) {
				weeks[0]++
			} else {
				weeks[1]++
			}
		}
	}
	count := 4
	if weeks[0] > 0 && weeks[0] == weeks[1] {
		count = weeks[0]
	}
	for day, n := range frequency {
		if n < 2 {
			score[day] = 0
		}
	}
	slices.SortStableFunc(preference, func(a, b time.Weekday) int { return score[b] - score[a] })
	days := map[time.Weekday]bool{}
	for _, day := range preference[:count] {
		days[day] = true
	}
	return days
}

func chooseSplit(date time.Time, sessions []liftSession, weeklyLimit int) (string, string) {
	monday := date.AddDate(0, 0, -(int(date.Weekday())+6)%7)
	weekly := map[string]int{}
	prior := map[string]int{}
	days := map[time.Time]bool{}
	pattern := map[string]int{}
	known := map[string]bool{}
	recovering := map[string]bool{}
	var last liftSession
	for _, s := range sessions {
		if !s.date.Before(monday) && s.date.Before(monday.AddDate(0, 0, 7)) {
			days[s.date] = true
			weekly[s.split]++
			if s.date.Before(date) {
				prior[s.split]++
			}
		}
		if s.date.Before(date) && s.date.After(last.date) {
			last = s
		}
		// Include adjacent accepted sessions even across a week boundary.
		if s.date.Equal(date.AddDate(0, 0, -1)) || s.date.Equal(date.AddDate(0, 0, 1)) {
			recovering[s.split] = true
		}
		if len(s.exercises) > 0 {
			known[s.split] = true
			if s.date.Weekday() == date.Weekday() && !s.date.Before(date.AddDate(0, 0, -42)) {
				pattern[s.split]++
			}
		}
	}
	if len(days) >= weeklyLimit || recovering[fullDay] {
		return "", ""
	}
	allowed := func(kind string) bool {
		if !known[kind] || recovering[kind] {
			return false
		}
		if kind == fullDay {
			return len(recovering) == 0
		}
		return weekly[kind] < (weeklyLimit+1)/2
	}
	for _, kind := range []string{upperDay, lowerDay, fullDay} {
		if allowed(kind) && pattern[kind] >= 2 && 2*pattern[kind] > pattern[upperDay]+pattern[lowerDay]+pattern[fullDay] {
			return kind, fmt.Sprintf("Based on %d recent %ss.", pattern[kind], date.Weekday())
		}
	}
	// The last split carries across Sunday. Later accepted workouts reserve
	// capacity without changing the order of an earlier pair.
	a, b := upperDay, lowerDay
	if prior[upperDay] > prior[lowerDay] || (prior[upperDay] == prior[lowerDay] && last.split == upperDay) {
		a, b = b, a
	}
	for _, kind := range []string{a, b, fullDay} {
		if !allowed(kind) {
			continue
		}
		if len(recovering) > 0 {
			return kind, "Alternating muscle groups on consecutive days."
		}
		if kind == fullDay {
			return kind, "Following your full-body routine."
		}
		return kind, "Following your recent lifting rotation."
	}
	return "", ""
}

// Prefer the most recent matching weekday to preserve alternating A/B
// movements. Only sessions with completed sets enter this list.
func templateFor(date time.Time, split string, sessions []liftSession) ([]string, string) {
	var latest *liftSession
	var secondDay time.Time
	for i := len(sessions) - 1; i >= 0; i-- {
		s := &sessions[i]
		if s.split != split {
			continue
		}
		// Stop using an old weekday template after two newer sessions
		// of the same split. A/B rotations still match the prior week.
		if latest == nil {
			latest = s
		} else if !s.date.Equal(latest.date) {
			if !secondDay.IsZero() && !s.date.Equal(secondDay) {
				break
			}
			secondDay = s.date
		}
		if s.date.Weekday() == date.Weekday() && !s.date.Before(date.AddDate(0, 0, -21)) {
			latest = s
			break
		}
	}
	if latest != nil {
		return latest.exercises, "Exercises from " + latest.date.Format("Jan 2, 2006") + "."
	}
	return nil, ""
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
		for _, part := range []string{"squat", "deadlift", "leg ", "lunge", "calf", "hip thrust", "rdl", "bss", "hamstring", "glute"} {
			if strings.Contains(key, part) {
				lower = true
			}
		}
		for _, part := range []string{"bench", "row", "pull-up", "pullup", "pull up", "chin-up", "dips", "pulldown", "shoulder", "bicep", "tricep", "overhead press"} {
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
