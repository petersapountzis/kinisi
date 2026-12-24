import { createRoot } from "react-dom/client";

function Summary({ time, miles, volume, sets }) {
  return (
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
          {!dayWorkouts.length && !dayPlans.length && !dayActivities.length && (
            <div className="empty">No activity logged</div>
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
              workout.garmin_activity_id ? "Garmin linked" : null,
            ]
              .filter(Boolean)
              .join(" · ");
            return (
              <div key={`w${workout.id}`}>
                <button
                  type="button"
                  className="workout"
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
                    View Garmin details
                  </button>
                )}
              </div>
            );
          })}
          {dayActivities.map((activity) => (
            <button
              type="button"
              className="workout"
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
window.KinisiReact = {
  renderSummary: (values) => summaryRoot.render(<Summary {...values} />),
  renderWeek: (values) => weekRoot.render(<Week {...values} />),
  clearWeek: () => weekRoot.render(null),
};
