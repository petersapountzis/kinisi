// Package catalog provides a pinned exercise and muscle vocabulary.
package catalog

import (
	_ "embed"
	"encoding/json"
	"fmt"
	"sort"
	"strings"
	"sync"
)

//go:embed data/exercises.json
var exerciseJSON []byte

//go:embed data/muscles.json
var muscleJSON []byte

type Muscle struct {
	ID     string  `json:"id"`
	Name   string  `json:"name"`
	Group  string  `json:"group"`
	Parent *string `json:"parent"`
}
type Target struct {
	ID    string `json:"id"`
	Role  string `json:"role"`
	Name  string `json:"name"`
	Group string `json:"group"`
}
type Exercise struct {
	ID         string   `json:"id"`
	Name       string   `json:"name"`
	Categories []string `json:"categories"`
	Equipment  []string `json:"equipment"`
	Muscles    []Target `json:"muscles"`
}
type Catalog struct {
	Version   string     `json:"version"`
	Exercises []Exercise `json:"exercises"`
	Muscles   []Muscle   `json:"muscles"`
	byID      map[string]Exercise
}

var once sync.Once
var cached *Catalog
var loadErr error

// Load returns a shared read-only catalog. Callers must not mutate it.
func Load() (*Catalog, error) {
	once.Do(func() { cached, loadErr = parse(exerciseJSON, muscleJSON) })
	return cached, loadErr
}
func (c *Catalog) Lookup(id string) (Exercise, bool) { v, ok := c.byID[id]; return v, ok }
func parse(exercises, muscles []byte) (*Catalog, error) {
	var input struct {
		Version string `json:"version"`
		Records []struct {
			ID        string `json:"id"`
			Name      string `json:"name"`
			Status    string `json:"status"`
			Modality  string `json:"modality"`
			Equipment []struct {
				ID string `json:"id"`
			} `json:"equipment"`
			Muscles []struct {
				ID   string `json:"id"`
				Role string `json:"role"`
			} `json:"muscles"`
		} `json:"records"`
	}
	if err := json.Unmarshal(exercises, &input); err != nil {
		return nil, err
	}
	var anatomy []Muscle
	if err := json.Unmarshal(muscles, &anatomy); err != nil {
		return nil, err
	}
	names := make(map[string]Muscle, len(anatomy))
	for _, m := range anatomy {
		if m.ID == "" || m.Name == "" {
			return nil, fmt.Errorf("invalid muscle")
		}
		if _, exists := names[m.ID]; exists {
			return nil, fmt.Errorf("duplicate muscle %s", m.ID)
		}
		names[m.ID] = m
	}
	result := &Catalog{Version: input.Version, Muscles: anatomy, Exercises: []Exercise{}, byID: make(map[string]Exercise)}
	for _, r := range input.Records {
		if r.Status != "active" {
			continue
		}
		if strings.TrimSpace(r.ID) == "" || strings.TrimSpace(r.Name) == "" {
			return nil, fmt.Errorf("invalid exercise")
		}
		if _, exists := result.byID[r.ID]; exists {
			return nil, fmt.Errorf("duplicate exercise %s", r.ID)
		}
		entry := Exercise{ID: r.ID, Name: r.Name, Categories: []string{}, Equipment: []string{}, Muscles: []Target{}}
		categories := map[string]bool{}
		if r.Modality == "cardio" {
			categories["Cardio"] = true
		}
		for _, e := range r.Equipment {
			entry.Equipment = append(entry.Equipment, e.ID)
		}
		for _, m := range r.Muscles {
			node, ok := names[m.ID]
			if !ok {
				return nil, fmt.Errorf("unknown muscle %s", m.ID)
			}
			entry.Muscles = append(entry.Muscles, Target{ID: node.ID, Name: node.Name, Group: node.Group, Role: m.Role})
			if m.Role == "primary" {
				group, ok := names[node.Group]
				if !ok {
					return nil, fmt.Errorf("unknown muscle group %s", node.Group)
				}
				categories[group.Name] = true
			}
		}
		for category := range categories {
			entry.Categories = append(entry.Categories, category)
		}
		if len(entry.Categories) == 0 {
			entry.Categories = append(entry.Categories, "Other")
		}
		sort.Strings(entry.Categories)
		result.Exercises = append(result.Exercises, entry)
		result.byID[entry.ID] = entry
	}
	sort.Slice(result.Exercises, func(i, j int) bool {
		return strings.ToLower(result.Exercises[i].Name) < strings.ToLower(result.Exercises[j].Name)
	})
	return result, nil
}
