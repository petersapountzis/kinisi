CREATE TABLE food_entries (
 id INTEGER PRIMARY KEY,
 date TEXT NOT NULL,
 description TEXT NOT NULL,
 protein_g REAL CHECK(protein_g IS NULL OR protein_g >= 0)
);
CREATE INDEX food_entries_date ON food_entries(date);
