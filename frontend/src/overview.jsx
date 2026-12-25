import { Review } from "./Review";
import { useState } from "react";
import { createRoot } from "react-dom/client";

function sport(activity) {
  const key = activity.activityType?.typeKey || "";
  if (/run/i.test(key)) return "run";
  return /strength|fitness_equipment/i.test(key) ? "strength" : "other";
}
const sports = { run: "Run", strength: "Strength", other: "Other" };

function trainingDays(start, activities, workouts) {
  const days = Array.from({ length: 7 }, (_, i) => {
    const date = new Date(start);
    date.setDate(date.getDate() + i);
    return {
      date,
      key: localDate(date),
      run: 0,
      strength: 0,
      other: 0,
      total: 0,
      missing: new Set(),
    };
  });
  // Garmin is the only duration source. A linked lift is already represented.
  const ids = new Set(activities.map((a) => a.activityId));
  for (const activity of activities) {
    const day = days.find(
      (d) => d.key === activity.startTimeLocal?.slice(0, 10),
    );
    if (!day) continue;
    const kind = sport(activity);
    if (Number.isFinite(activity.duration) && activity.duration >= 0) {
      day[kind] += activity.duration;
      day.total += activity.duration;
    } else day.missing.add(kind);
  }
  for (const w of workouts) {
    if (
      !ids.has(w.garmin_activity_id) &&
      w.sets.some(window.kinisiDashboard.isComplete)
    ) {
      days.find((d) => d.key === w.date)?.missing.add("strength");
    }
  }
  return days;
}
function minutes(seconds) {
  return seconds < 30 ? "<1" : Math.round(seconds / 60);
}
function DayChart({ start, activities, workouts, onSelectDay }) {
  const [selection, setSelection] = useState(null);
  const days = trainingDays(start, activities, workouts);
  const max = Math.max(...days.map((day) => day.total));
  const kinds = Object.keys(sports).filter(
    (kind) =>
      kind !== "other" ||
      days.some((day) => day.other || day.missing.has(kind)),
  );
  const today = localDate(new Date());
  return (
    <section className="week-chart" aria-label="Recorded training time by day">
      <div className="chart-key" aria-live="polite">
        {selection && (
          <button
            className="reset-day"
            onClick={() => {
              setSelection(null);
              onSelectDay(null);
            }}
          >
            All days
          </button>
        )}
        {selection ? (
          <>
            <strong>
              {selection.date.toLocaleDateString(undefined, {
                weekday: "short",
                day: "numeric",
                month: "short",
              })}
            </strong>
            {kinds
              .filter((kind) => selection[kind] > 0)
              .map((kind) => (
                <span data-kind={kind} key={kind}>
                  {sports[kind]} {minutes(selection[kind])}m
                </span>
              ))}
            {selection.missing.size > 0 ? (
              <span>
                {Array.from(selection.missing, (k) => sports[k]).join(", ")} ·
                time unavailable
              </span>
            ) : (
              !selection.total && <span>No recorded time</span>
            )}
          </>
        ) : (
          <>
            <strong>Minutes</strong>
            {kinds.map((kind) => (
              <span key={kind} data-kind={kind}>
                {sports[kind]}
              </span>
            ))}
          </>
        )}
      </div>
      <div className="chart-days">
        {days.map((day) => {
          const selected = selection?.key === day.key;
          const info = kinds
            .filter((kind) => day[kind] > 0)
            .map(
              (kind) => sports[kind] + " " + minutes(day[kind]) + " minutes",
            );
          for (const kind of day.missing)
            info.push(sports[kind] + " time unavailable");
          return (
            <button
              key={day.key}
              type="button"
              aria-current={today === day.key ? "date" : undefined}
              aria-pressed={selected}
              aria-label={
                day.date.toLocaleDateString(undefined, {
                  weekday: "long",
                  month: "long",
                  day: "numeric",
                }) +
                ", " +
                (info.join(", ") || "No recorded time")
              }
              onClick={() => {
                setSelection(selected ? null : day);
                onSelectDay(selected ? null : day.date);
              }}
            >
              <span className="chart-track">
                {day.total > 0 && (
                  <span
                    className="chart-height"
                    style={{ height: (day.total / max) * 100 + "%" }}
                  >
                    <span className="chart-value">{minutes(day.total)}</span>
                    {kinds.map(
                      (kind) =>
                        day[kind] > 0 && (
                          <span
                            key={kind}
                            data-kind={kind}
                            style={{ flexGrow: day[kind] }}
                          />
                        ),
                    )}
                  </span>
                )}
                {!day.total && day.missing.size > 0 && (
                  <span className="chart-value">—</span>
                )}
              </span>
              <span className="chart-label">
                {day.date.toLocaleDateString(undefined, { weekday: "short" })}
              </span>
            </button>
          );
        })}
      </div>
    </section>
  );
}
function Summary({
  time,
  miles,
  volume,
  sets,
  onSelectDay,
  start,
  activities,
  workouts,
  view,
}) {
  return (
    <>
      <div className="summary" aria-label="Training totals">
        <div>
          <strong>{time}</strong>
          <span>Time</span>
        </div>
        <div>
          <strong>{miles}</strong>
          <span>miles run</span>
        </div>
        <div>
          <strong>{volume}</strong>
          <span>lb lifted</span>
        </div>
        <div>
          <strong>{sets}</strong>
          <span>sets</span>
        </div>
      </div>
      {view === "week" && (
        <DayChart
          key={localDate(start)}
          onSelectDay={onSelectDay}
          start={start}
          activities={activities}
          workouts={workouts}
        />
      )}
    </>
  );
}
function localDate(d) {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}
function Week({
  start,
  end,
  view,
  workouts,
  activities,
  plans,
  suggestions = [],
  onReview,
  onWorkout,
  onActivity,
  onPlan,
  activitySummary,
  duration,
  isComplete,
}) {
  const linked = new Set(
    workouts.map((w) => w.garmin_activity_id).filter(Boolean),
  );
  const allDays = [];
  for (
    let date = new Date(start);
    date <= end;
    date.setDate(date.getDate() + 1)
  ) {
    const day = new Date(date),
      key = localDate(day),
      draft = suggestions.find((item) => item.date === key),
      dayWorkouts = workouts.filter((w) => w.date === key),
      dayPlans = plans.filter((p) => p.date === key),
      dayActivities = activities.filter(
        (a) =>
          a.startTimeLocal?.slice(0, 10) === key && !linked.has(a.activityId),
      );
    if (
      view === "month" &&
      !dayWorkouts.length &&
      !dayPlans.length &&
      !dayActivities.length
    )
      continue;
    allDays.push(
      <div className="day" key={key}>
        <div className="day-meta">
          {day
            .toLocaleDateString(undefined, { weekday: "short" })
            .toUpperCase()}
          <span className="day-date">{day.getDate()}</span>
        </div>
        <div className="day-items">
          {draft && (
            <button
              type="button"
              className="suggestion"
              onClick={() => onReview(draft)}
            >
              <span>Suggested</span>
              <strong>{draft.title}</strong>
              <small>
                {draft.exercises.length} exercises ·{" "}
                {draft.exercises.reduce((n, e) => n + e.sets.length, 0)} sets
              </small>
              <b>Review ›</b>
            </button>
          )}
          {!draft &&
            !dayWorkouts.length &&
            !dayPlans.length &&
            !dayActivities.length && (
              <div className="empty">
                {view === "forecast" ? "Open day" : "No activity logged"}
              </div>
            )}
          {dayPlans.map((plan) => (
            <button
              type="button"
              className="planned-session"
              key={`p${plan.id}`}
              onClick={() => onPlan(plan)}
            >
              {plan.title}
              <small>
                Plan ·{" "}
                {plan.status.charAt(0).toUpperCase() + plan.status.slice(1)} ·{" "}
                {plan.kind === "run" ? "Run" : "Strength"}
              </small>
            </button>
          ))}
          {dayWorkouts.map((workout) => {
            const activity = activities.find(
              (a) => a.activityId === workout.garmin_activity_id,
            );
            const completed = workout.sets.filter(isComplete).length;
            const summary = [
              workout.sets.length
                ? completed === workout.sets.length
                  ? `Strength · ${completed} ${completed === 1 ? "set" : "sets"}`
                  : `Strength · ${completed}/${workout.sets.length} sets`
                : "Workout · no sets yet",
              activity ? duration(activity) : null,
              activity?.averageHR != null
                ? `${Math.round(activity.averageHR)} bpm`
                : null,
            ]
              .filter(Boolean)
              .join(" · ");
            return (
              <div key={`w${workout.id}`}>
                <button
                  type="button"
                  className="workout"
                  data-sport="strength"
                  onClick={() => onWorkout(workout)}
                >
                  {workout.title}
                  <small>{summary}</small>
                </button>
                {activity && (
                  <button
                    type="button"
                    className="linked-detail"
                    onClick={() => onActivity(activity)}
                  >
                    Garmin details
                  </button>
                )}
              </div>
            );
          })}
          {dayActivities.map((activity) => (
            <button
              type="button"
              className="workout"
              data-sport={sport(activity)}
              key={`a${activity.activityId}`}
              onClick={() => onActivity(activity)}
            >
              {activity.activityName || "Garmin activity"}
              <small>{activitySummary(activity)}</small>
            </button>
          ))}
        </div>
      </div>,
    );
  }
  return allDays.length ? (
    allDays
  ) : (
    <p className="empty">No sessions or activities this month.</p>
  );
}
const summaryRoot = createRoot(document.getElementById("react-summary"));
const weekRoot = createRoot(document.getElementById("days"));
const reviewRoot = createRoot(document.getElementById("review-root"));
window.KinisiReact = {
  review: (draft, accepted) =>
    reviewRoot.render(
      <Review
        draft={draft}
        accepted={accepted}
        close={() => reviewRoot.render(null)}
      />,
    ),
  renderSummary: (values) => summaryRoot.render(<Summary {...values} />),
  renderWeek: (values) => weekRoot.render(<Week {...values} />),
  clearWeek: () => weekRoot.render(null),
};
