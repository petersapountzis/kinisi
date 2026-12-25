import { useEffect, useRef, useState } from "react";

function Exercise({ item, change, remove, catalog }) {
  const [query, setQuery] = useState(null);
  const first = item.sets[0];
  const basis = window.kinisiDashboard.loadBasis(item.exercise);
  const same = item.sets.every(
    (s) =>
      s.weight === first.weight &&
      s.reps === first.reps &&
      s.unit === first.unit,
  );
  const [individual, setIndividual] = useState(!same);
  const results = query?.trim()
    ? window.searchExercises(catalog, query, "").slice(0, 6)
    : [];
  function swap(name, id) {
    setQuery(null);
    setIndividual(false);
    change({
      ...item,
      exercise: name,
      exercise_id: id,
      min_reps: null,
      increment: 0,
      reason: "Exercise changed. Choose new targets.",
      sets: item.sets.map(() => ({
        exercise: name,
        exercise_id: id,
        completed: false,
        reps: null,
        weight: null,
        unit: first.unit,
      })),
    });
  }
  function update(i, field, v) {
    change({
      ...item,
      sets: item.sets.map((s, j) =>
        individual && i !== j ? s : { ...s, [field]: v },
      ),
    });
  }
  return (
    <section className="proposal">
      <div className="review-head">
        <h3>{item.exercise}</h3>
        <button
          type="button"
          onClick={() => setQuery(query === null ? "" : null)}
        >
          {query === null ? "Swap" : "Cancel"}
        </button>
        <button
          type="button"
          aria-label={"Remove " + item.exercise}
          onClick={remove}
        >
          ×
        </button>
      </div>
      {query !== null && (
        <div className="swap-options">
          <input
            type="search"
            autoFocus
            maxLength={100}
            aria-label="Replacement exercise"
            placeholder="Search or enter an exercise"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === "Enter") e.preventDefault();
            }}
          />
          {results.map((ex) => (
            <button
              key={ex.id}
              type="button"
              onClick={() => swap(ex.name, ex.id)}
            >
              {ex.name}
            </button>
          ))}
          {query.trim() && (
            <button type="button" onClick={() => swap(query.trim(), null)}>
              Use “{query.trim()}”
            </button>
          )}
        </div>
      )}
      <p>{item.reason}</p>
      {item.min_reps > 0 && (
        <small>
          Target {item.min_reps}–{item.max_reps} reps
        </small>
      )}
      {(individual ? item.sets : [first]).map((s, i) => (
        <div className="target-fields" key={i}>
          <span>
            {individual
              ? "Set " + (i + 1)
              : item.sets.length === 1
                ? "1 set"
                : item.sets.length + " sets"}
          </span>
          <label>
            Reps
            <input
              type="number"
              min="1"
              max="1000"
              inputMode="numeric"
              placeholder="—"
              value={s.reps ?? ""}
              onChange={(e) => update(i, "reps", e.target.value || null)}
            />
          </label>
          <label>
            {basis === "per hand"
              ? "Per hand"
              : basis === "combined"
                ? "Combined"
                : "Weight"}{" "}
            ({s.unit})
            <input
              type="number"
              inputMode="decimal"
              min="0"
              max="10000"
              step="any"
              placeholder="—"
              value={s.weight ?? ""}
              onChange={(e) => update(i, "weight", e.target.value || null)}
            />
          </label>
        </div>
      ))}
      <div className="adjustments">
        {!individual && item.sets.length > 1 && (
          <button type="button" onClick={() => setIndividual(true)}>
            Edit each set
          </button>
        )}
        {!individual &&
          item.increment > 0 &&
          first.weight != null &&
          [-1, 1].map((sign) => (
            <button
              key={sign}
              type="button"
              disabled={Number(first.weight) + sign * item.increment < 0}
              onClick={() =>
                update(
                  0,
                  "weight",
                  Number(first.weight) + sign * item.increment,
                )
              }
            >
              {sign < 0 ? "−" : "+"}
              {item.increment} {first.unit}
            </button>
          ))}
      </div>
    </section>
  );
}

export function Review({ draft, close, accepted }) {
  const dialog = useRef(null);
  const [items, setItems] = useState(() =>
    draft.exercises.map((e, index) => ({ ...e, index })),
  );
  const [catalog, setCatalog] = useState([]);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const saving = useRef(false);
  useEffect(() => {
    const el = dialog.current;
    el.showModal();
    window
      .getCatalog()
      .then((lib) => setCatalog(lib.exercises))
      .catch(() => {});
    return () => el.close();
  }, []);
  async function save(event) {
    event.preventDefault();
    if (saving.current || !items.length) return;
    const sets = items.flatMap((item) =>
      item.sets.map((s) => ({
        ...s,
        reps: s.reps == null ? null : Number(s.reps),
        weight: s.weight == null ? null : Number(s.weight),
        completed: false,
      })),
    );
    saving.current = true;
    setBusy(true);
    setError("");
    try {
      const response = await fetch("/api/workouts", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ title: draft.title, date: draft.date, sets }),
      });
      if (!response.ok) throw Error(await response.text());
      close();
      accepted(draft.date);
    } catch (err) {
      setError(err.message);
      saving.current = false;
      setBusy(false);
    }
  }
  return (
    <dialog
      className="review"
      ref={dialog}
      aria-labelledby="draft-title"
      onCancel={(e) => {
        e.preventDefault();
        if (!saving.current) close();
      }}
    >
      <form onSubmit={save}>
        <div className="review-head">
          <div>
            <small>
              Suggested ·{" "}
              {new Date(draft.date + "T12:00:00").toLocaleDateString(
                undefined,
                { weekday: "short", month: "short", day: "numeric" },
              )}
            </small>
            <h2 id="draft-title">{draft.title}</h2>
          </div>
          <button
            type="button"
            aria-label="Close suggestion"
            disabled={busy}
            onClick={close}
          >
            ×
          </button>
        </div>
        <div className="review-scroll">
          <fieldset disabled={busy}>
            <p>{draft.reason}</p>
            {items.map((item) => (
              <Exercise
                key={item.index}
                item={item}
                catalog={catalog}
                change={(next) =>
                  setItems(items.map((e) => (e === item ? next : e)))
                }
                remove={() => setItems(items.filter((e) => e !== item))}
              />
            ))}
            {!items.length && (
              <button
                type="button"
                onClick={() =>
                  setItems(draft.exercises.map((e, index) => ({ ...e, index })))
                }
              >
                Restore exercises
              </button>
            )}
          </fieldset>
        </div>
        <footer>
          {error && <p role="alert">{error}</p>}
          <div className="review-head">
            <span>
              {items.length} exercises
              <br />
              All sets start unchecked
            </span>
            <button
              type="submit"
              className="primary"
              disabled={busy || !items.length}
            >
              {busy ? "Saving…" : "Accept workout"}
            </button>
          </div>
        </footer>
      </form>
    </dialog>
  );
}
