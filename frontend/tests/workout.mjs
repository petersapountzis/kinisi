import assert from "node:assert/strict";
import { chromium } from "playwright-core";

const browser = await chromium.launch(
  process.env.KINISI_CHROME_PATH
    ? { executablePath: process.env.KINISI_CHROME_PATH }
    : { channel: "chrome" },
);
try {
  const page = await browser.newPage({
    viewport: { width: 375, height: 667 },
    isMobile: true,
    hasTouch: true,
  });
  page.setDefaultTimeout(5000);
  const writes = [];
  page.on("request", (request) => {
    if (request.url().includes("/api/workouts") && request.method() !== "GET") {
      writes.push(request.method());
    }
  });
  await page.emulateMedia({ colorScheme: "dark", reducedMotion: "reduce" });
  await page.goto(process.argv[2]);
  const theme = () => page.locator("html").getAttribute("data-theme");
  assert.equal(await theme(), "dark");
  await page.locator("#theme").tap();
  await page.reload();
  assert.equal(await theme(), "light");
  const chart = page.locator(".chart-days button");
  await chart.first().tap();
  await page.locator("#days .day:only-child").waitFor();
  assert.equal(await chart.first().getAttribute("aria-pressed"), "true");
  await page.locator(".reset-day").tap();
  await page.locator("#days .day:nth-child(7)").waitFor();
  await page.locator(".body-map svg").first().waitFor();
  assert.equal(await page.locator(".body-map svg").count(), 2);
  await page.locator(".calendar-cell[data-level]").first().waitFor();
  assert.equal(await page.locator("#calendar-days").count(), 0);
  const quad = page.locator('[data-part="quads"]').first();
  await quad.tap();
  assert.match(await page.locator(".map-readout").innerText(), /0 mapped sets/);
  await quad.tap();
  assert.match(await page.locator(".map-readout").innerText(), /Hover or tap/);
  await page.emulateMedia({ reducedMotion: "no-preference" });
  const editor = page.locator("#editor");
  const done = editor.locator("[name=completed]");
  const save = editor.locator("[type=submit]");
  const workout = page.locator(".workout");
  const volume = page
    .locator(".summary div")
    .filter({ hasText: "lb lifted" })
    .locator("strong");
  const close = editor.locator("#close-editor");

  await page.locator("#new-workout").tap();
  await editor.locator("[name=title]").fill("Test workout");
  await editor.locator("#add-exercise").tap();
  await editor.locator("[name=exercise]").fill("Custom lift");
  await editor.locator("[name=reps]").first().fill("5");
  await editor.locator("[name=weight]").first().fill("100");
  await save.tap();
  await workout.filter({ hasText: "0/3 sets" }).waitFor();
  assert.equal(await volume.innerText(), "0");
  await close.tap();
  await workout.tap();

  // A tall editor must expose Save even when scrolled to the very top.
  await editor.locator(".workout-scroll").evaluate((el) => (el.scrollTop = 0));
  assert.ok(
    await editor
      .locator(".workout-scroll")
      .evaluate((el) => el.scrollHeight > el.clientHeight),
  );
  const box = await save.boundingBox();
  assert.ok(box.y >= 0 && box.y + box.height <= page.viewportSize().height);
  await done.first().tap();
  assert.match(await editor.locator("#set-progress").innerText(), /1\/3/);
  await editor
    .locator("#save-state")
    .filter({ hasText: /unsaved/i })
    .waitFor();
  const prompt = page.waitForEvent("dialog");
  const closing = close.tap();
  const dialog = await prompt;
  assert.equal(dialog.type(), "confirm");
  await dialog.dismiss();
  await closing;
  assert.ok(await editor.isVisible());
  assert.ok(await done.first().isChecked());

  // Simulate a second submit while the first request is still in flight.
  await page.route(
    "**/api/workouts/*",
    async (route) => {
      await editor.locator("form").evaluate((form) => form.requestSubmit());
      await route.continue();
    },
    { times: 1 },
  );
  await save.tap();
  await workout.filter({ hasText: "1/3 sets" }).waitFor();
  await close.tap();
  await page.reload();
  await workout.filter({ hasText: "1/3 sets" }).waitFor();
  assert.equal(await volume.innerText(), "500");
  await workout.tap();
  assert.equal(await done.count(), 3);
  assert.ok(await done.first().isChecked());
  assert.equal(await editor.locator("[name=completed]:checked").count(), 1);
  // First-set changes and bulk defaults must preserve work already done.
  await done.nth(1).tap();
  const weights = editor.locator("[name=weight]");
  await weights.first().fill("120");
  assert.equal(await weights.nth(1).inputValue(), "100");
  assert.equal(await weights.last().inputValue(), "120");
  await editor.locator(".bulk-values summary").tap();
  await editor.locator("[name=default-weight]").fill("140");
  await editor.locator(".apply-all").tap();
  assert.equal(await weights.first().inputValue(), "120");
  assert.equal(await weights.nth(1).inputValue(), "100");
  assert.equal(await weights.last().inputValue(), "140");
  assert.deepEqual(writes, ["POST", "PUT"]);
  await page.close({ runBeforeUnload: false });
  const forecast = await browser.newPage({
    viewport: { width: 320, height: 740 },
    colorScheme: "dark",
  });
  forecast.setDefaultTimeout(4500);
  // The custom lift above is deliberately unclassified. Seed a known
  // completed upper-body session so forecasting has a real template.
  const previous = new Date();
  previous.setDate(previous.getDate() - 7);
  const historyDate = [
    previous.getFullYear(),
    String(previous.getMonth() + 1).padStart(2, "0"),
    String(previous.getDate()).padStart(2, "0"),
  ].join("-");
  const history = await forecast.request.post(
    process.argv[2] + "/api/workouts",
    {
      data: {
        date: historyDate,
        title: "Upper",
        sets: [
          "Dumbbell Bench Press",
          "Barbell Row",
          "Triceps Pushdown",
        ].flatMap((exercise) =>
          Array.from({ length: 3 }, () => ({
            exercise,
            reps: 8,
            weight: 100,
            unit: "lb",
            completed: true,
          })),
        ),
      },
    },
  );
  assert.equal(history.status(), 201);
  await forecast.goto(process.argv[2]);
  await forecast.locator("#view-forecast").click();
  const drafts = forecast.locator(".suggestion");
  await drafts.first().click();
  const review = forecast.locator(".review");
  await review.getByLabel("Close suggestion").click();
  const initial = await drafts.count();
  assert.ok(initial > 0);
  await drafts.first().click();
  const first = review.locator(".proposal").first();
  await first.getByText("Swap", { exact: true }).click();
  await first.getByLabel("Replacement exercise").fill("Bench Press");
  await first
    .getByRole("button", { name: "Bench Press", exact: true })
    .first()
    .click();
  await first.getByLabel("Weight (lb)").fill("135");
  await first.getByLabel("Reps").fill("8");
  await review
    .locator(".proposal")
    .last()
    .getByRole("button", { name: /Remove / })
    .click();
  assert.ok(await review.evaluate((el) => el.scrollWidth <= el.clientWidth));
  const created = forecast.waitForResponse(
    (r) => r.url().endsWith("/api/workouts") && r.request().method() === "POST",
  );
  await review.getByText("Accept workout").click();
  const response = await created;
  assert.equal(response.status(), 201);
  const saved = response.request().postDataJSON();
  assert.equal(saved.sets.length, 6);
  assert.ok(saved.sets.every((s) => s.completed === false));
  assert.equal(saved.sets[0].weight, 135);
  assert.equal(saved.sets[0].exercise, "Bench Press");
  assert.ok(saved.sets[0].exercise_id);
  await forecast.locator(".workout").filter({ hasText: "0/6 sets" }).waitFor();
  await forecast.reload();
  await forecast.locator("#view-forecast").click();
  await forecast.locator(".workout").filter({ hasText: "0/6 sets" }).waitFor();
  assert.equal(await drafts.count(), initial - 1);
} finally {
  await browser.close();
}
