import assert from "node:assert/strict";
import { chromium } from "playwright-core";

const browser = await chromium.launch(
  process.env.KINISI_CHROME_PATH
    ? { executablePath: process.env.KINISI_CHROME_PATH }
    : { channel: "chrome" },
);
try {
  const page = await browser.newPage();
  page.setDefaultTimeout(8000);
  const url = process.argv[2];
  await page.goto(url);
  const date = await page.evaluate(() => {
    const d = new Date();
    return [
      d.getFullYear(),
      String(d.getMonth() + 1).padStart(2, "0"),
      String(d.getDate()).padStart(2, "0"),
    ].join("-");
  });
  const original = {
    date,
    title: "Reordered lift",
    notes: "Preserve the session's notes",
    sets: [
      {
        exercise: "Press",
        reps: 8,
        weight: 42.5,
        unit: "kg",
        completed: true,
        rir: 1,
      },
      {
        exercise: "Press",
        reps: 6,
        weight: 45,
        unit: "kg",
        completed: false,
        starts_card: true,
      },
      { exercise: "Press", reps: 6, weight: 45, unit: "kg", completed: false },
    ],
  };
  const created = await page.request.post(url + "/api/workouts", {
    data: original,
  });
  assert.equal(created.status(), 201);
  await page.reload();
  const workout = page.locator(".workout").filter({ hasText: original.title });
  await workout.click();
  const editor = page.locator("#editor");
  const cards = editor.locator(".exercise-card");
  assert.equal(await cards.count(), 2);
  assert.equal(await cards.nth(0).locator(".set-row").count(), 1);
  assert.equal(await cards.nth(1).locator(".set-row").count(), 2);

  // Even a title-only edit must not merge adjacent matching cards or alter sets.
  const title = "Renamed reordered lift";
  await editor.locator("[name=title]").fill(title);
  const updated = page.waitForResponse(
    (response) =>
      response.url().includes("/api/workouts/") &&
      response.request().method() === "PUT",
  );
  await editor.locator("[type=submit]").click();
  assert.equal((await updated).status(), 200);
  await editor.locator("#save-state").filter({ hasText: "Saved" }).waitFor();
  await editor.locator("#close-editor").click();
  await page.reload();
  await page.locator(".workout").filter({ hasText: title }).click();
  assert.equal(await cards.count(), 2);
  assert.equal(await cards.nth(0).locator(".set-row").count(), 1);
  assert.equal(await cards.nth(1).locator(".set-row").count(), 2);
  const listed = await page.request.get(
    url + "/api/workouts?from=" + date + "&to=" + date,
  );
  const persisted = (await listed.json()).find(
    (entry) => entry.title === title,
  );
  assert.deepEqual(persisted.sets, original.sets);
  assert.equal(persisted.notes, original.notes);
  console.log("Workout card boundary round-trip passed");
} finally {
  await browser.close();
}
