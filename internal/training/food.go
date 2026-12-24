package training

import (
	"errors"
	"math"
	"strings"
	"time"
)

// FoodEntry is optional; missing entries have no special meaning.
type FoodEntry struct {
	ID          int64    `json:"id"`
	Date        string   `json:"date"`
	Description string   `json:"description"`
	ProteinG    *float64 `json:"protein_g"`
}

func (f *FoodEntry) Validate() error {
	f.Description = strings.TrimSpace(f.Description)
	if _, err := time.Parse("2006-01-02", f.Date); err != nil {
		return errors.New("enter a valid date")
	}
	if len(f.Description) == 0 || len(f.Description) > 1000 {
		return errors.New("meal note must be between 1 and 1000 characters")
	}
	if f.ProteinG != nil && (math.IsNaN(*f.ProteinG) || math.IsInf(*f.ProteinG, 0) || *f.ProteinG < 0 || *f.ProteinG > 10000) {
		return errors.New("enter a valid protein amount")
	}
	return nil
}
