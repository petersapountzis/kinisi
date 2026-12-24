package main

import (
	"errors"
	"os"

	"github.com/joho/godotenv"
)

type config struct{ addr, dbPath, garminKey, openAIKey, openAIModel string }

// readConfig loads optional project settings without logging their contents.
// Process environment variables take precedence over the local .env file.
func readConfig(path string) (config, error) {
	values, err := godotenv.Read(path)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return config{}, errors.New("could not read .env configuration")
	}
	get := func(name string) string {
		if value, ok := os.LookupEnv(name); ok {
			return value
		}
		return values[name]
	}
	c := config{addr: get("KINISI_ADDR"), dbPath: get("KINISI_DB"), garminKey: get("KINISI_GARMIN_KEY"), openAIKey: get("OPENAI_API_KEY"), openAIModel: get("KINISI_OPENAI_MODEL")}
	if c.garminKey == "" {
		c.garminKey = get("GARMIN_KEY")
	}
	if c.addr == "" {
		c.addr = "127.0.0.1:8080"
	}
	if c.dbPath == "" {
		c.dbPath = "kinisi.db"
	}
	return c, nil
}
