# End-to-End Pipeline: NYC Yellow Taxi Tips (2024)

One ordered path from raw data to the chat app. Each step names the workstream that does it (Part 1, YJ, or Part 2), the file that runs it, its output, and its status. Part 1 is the reference for data and modeling. YJ is an alternative, narrower model. Part 2 is the chat app, which reads the pipeline's knowledge-base file.

Status key: **Done** = runs and is reported; **Partial** = runs but a dependency or result is missing; **Open** = not done.

The current code is `final/taxi-pipeline.rmd`, a single self-contained file. Status below reflects the last full run (2026-12-06, all 12 months of 2024).

## Step 0: Environment and inputs

| | |
|---|---|
| Source | All |
| Needs | R with `DBI` and `duckdb` (default engine; `arrow` also works), `dplyr`, `lubridate`, `ggplot2`, `knitr`, `rmarkdown`, `lmtest`, `sandwich`, `car`, `vctrs`. Chat steps add `ragnar`, `ellmer`, `shiny`, `shinychat`, `bslib`, `S7`, `stringr`, `tibble` |
| Secrets | None for the pipeline. `GEMINI_API_KEY` in `~/.Renviron` for `build_store.r` and `chat_app.r` only |
| Disk | About 1 GB free while the pipeline runs |
| Status | **Done** |

## Step 1: Acquire raw data

| | |
|---|---|
| Source | Hugging Face mirror of the NYC TLC monthly Parquet files, plus the TLC zone lookup |
| Run | Downloads all 12 monthly files into a scratch folder each run, then deletes that folder when the knit ends |
| Repo | No raw data is stored. The root `taxi_data/` folder was removed in the last reorganization |
| Output | 12 monthly files (about 700 MB), checked by a header read |
| Status | **Done** |

## Step 2: Clean and filter

| Filter | Part 1 | YJ |
|---|---|---|
| Pickup year and month match file | — | Yes |
| Credit card (`payment_type = 1`) | Yes | Yes |
| Standard metered rate (`RatecodeID = 1`) | — | Yes |
| Required fields complete | — | Yes |
| Tip ≥ 0, fare > 0, total > 0 | Yes (tip < $50) | Yes |
| Distance | 0 to 50 miles | > 0 |
| Duration | 1 to 120 min | > 0 |
| Passengers | 1 to 6 | 1 to 6 |
| Known zones | Yes | IDs 1 to 263 |
| Pre-tip fare rebuilt from components, > 0 | — | Yes |
| Speed ≤ 100 mph | — | Yes |
| Exact duplicates removed | — | Yes |

YJ is condensed here, not run from its own script. The differences are listed in the pipeline's Step 2 note. The run writes a per-rule audit for YJ's filters.

Status: **Done**.

## Step 3: Sample

| | Part 1 | YJ |
|---|---|---|
| Size | 200,004 (16,667 per month) | 25,000 per month, 300,000 total |
| Method | Equal per month, DuckDB reservoir sample, seed 42 | Weighted back to monthly volume, seed 6306 |
| Use | Model and insights | 240,000 kept for training and validation; the sealed test partition was not kept |
| Output | Not saved (rebuilt each run) | Not saved (rebuilt each run) |
| Status | **Done** | **Done**. No independent holdout yet (see Step 8) |

## Step 4: Features

| Feature | Part 1 | YJ |
|---|---|---|
| Distance | `log_distance`, quadratic | Not used |
| Airport flag | Yes (JFK, LaGuardia) | Descriptive only |
| Hour and day | Yes | Descriptive; not a model input |
| Borough | Yes (`PUBorough`) | Not used |
| Duration | Yes | Not used |
| Pre-tip total | Yes (total minus tip) | Yes, rebuilt from fare components; the only model predictor |

Leakage check: Step 4 compares the pre-tip total with the fare. The check's result is in the knitted HTML, not in `pipeline_output/`.

Status: **Done**.

## Step 5: Exploratory insights

| Insight | Source | Output |
|---|---|---|
| Airport vs non-airport | Pipeline Step 5 | Table and boxplot in the HTML; figures in the KB file |
| Distance: dollars vs rate | Pipeline Step 5 | Table, bar and line chart; bands in the KB file |
| Fare level and late-night zero tips | Pipeline Step 5 (YJ, weighted) | Tables in the HTML; figures in the KB file |
| Hour and borough | Part 1 report only | Not reproduced in the pipeline output |

Status: **Done** for the first three rows. The hour and borough figures come from the Part 1 report run.

## Step 6: Baseline and model progression (Part 1)

The pipeline re-runs the progression, but it does not save the per-step numbers outside the knitted HTML. The table below is the Part 1 report's run, for reference.

| Model | Test RMSE | Test MAE |
|---|---|---|
| 1. Baseline | 2.739 | 1.554 |
| 2. + hour factor, borough | 2.662 | 1.501 |
| 3. + quadratic distance | 2.539 | 1.451 |
| 4. Non-airport only | 2.174 | 1.257 |
| 5. + fare | 1.995 | 1.179 |
| 6. + pre-tip total (final) | 1.949 | 1.155 |

Each step is compared on the test split, so these steps are slightly optimistic.

Status: **Done** (pipeline re-run completed; per-step numbers are in the HTML only).

## Step 7: Variable selection and stability (Part 1)

- Stepwise AIC runs on a 30,000-trip sample of the non-airport training split, with the $25 cap. Test trips play no part.
- Stability over 10 random 80/20 splits: raw test RMSE 1.906 to 1.984.

Status: **Done**.

## Step 8: Final model and diagnostics

- **Part 1 final:** non-airport, tips capped at $25 in training. Formula: `poly(log_distance, 2) + hour_f + PUBorough + passenger_count + duration_min + pre_tip`.
  - Diagnostics use a refit on 40,000 training trips, to fit in memory.
  - Shapiro-Wilk, Breusch-Pagan and Ramsey RESET all reject. Coefficient p-values use HC3 robust errors.
  - Cook's distance: removing 2,318 influential trips moves test RMSE from 1.963 to 1.994.
  - Status: **Done**.
- **YJ final:** `tip_amount ~ pre_tip_amount`, scope pre-tip fare ≤ $20.
  - Validation RMSE 1.102, MAE 0.711. Repeated 5-fold CV RMSE 1.263.
  - Status: **Partial**. No independent holdout has been used, so the validation numbers are not a final result.

## Step 9: Final numbers and claims

| | Part 1 | YJ |
|---|---|---|
| Headline | RMSE 1.962, MAE 1.141 (non-airport, all fares, test split) | RMSE 1.102, MAE 0.711 (fares ≤ $20, validation split) |
| Caveat | Steps compared on the test split | Scope chosen during exploration; no independent holdout |

Do not compare these two headline numbers directly. The Part 1 report's earlier run gave RMSE 1.949 and MAE 1.155 on a different sample.

Status: **Done**, with caveats stated.

## Step 10: Knowledge base for the chat app (Part 2)

1. `final/taxi-pipeline.rmd` writes `pipeline_output/taxi_insights_kb.md` from this run's numbers. It never calls the Gemini API.
2. `final/build_store.r` chunks that file by heading, embeds it with `gemini-embedding-001`, and writes `pipeline_output/taxi_insights.ragnar.duckdb`. It runs a 4-question retrieval check when it builds.
3. `final/chat_app.r` serves hybrid search (vector plus BM25), top four chunks per question, answered by Gemini.

The store's hash matches the current knowledge-base file, so the app is in sync. The old `Insights_and_Diagnostics.md` and the January deck are no longer sources.

Status: **Done**. The retrieval check is the only RAG evaluation so far; there is no answer-quality metric.

## Step 11: Presentation and report

| Artifact | Location | Status |
|---|---|---|
| Part 1 report (`taxi-tips.rmd` / `.html`) | `old ideas/Dave/Part 1 EDA and Modeling/` | Done. The pipeline reproduces its final model |
| Current pipeline report | `final/pipeline_output/` (knitted HTML) | Done |
| Part 2 deck | `old ideas/Dave/Part 2 RAG and Chat/DS6306_NYC_Taxi_Final_Presentation.pptx` | Open. January 2024 only, older numbers |
| YJ deck | `old ideas/YJ/DS6306_Final_Project_Final.pptx` | Done, with the Step 8 caveats |
| Video (8 min) | not in repo | Not done |

Status: **Open** for the deck and video.

## Step 12: Repository hygiene

- Root `Insights_and_Diagnostics.md` and `project.Rproj` duplicate copies under `old ideas/`. Keep one copy.
- `.gitattributes` still names the removed `taxi_data/yellow_tripdata_2024-03.parquet` LFS file.
- `final/pipeline_output/nyc_taxi_insights_v2.ragnar.duckdb` is not read by any script. It looks like a leftover.
- `.claude/settings.json` is untracked. A commit-and-push attempt was denied in this session, so it still needs to be committed.
- `old ideas/` holds earlier work, kept for history.

Status: **Partial**.

## Open items, in order

1. Commit and push `.claude/settings.json`, or add `.claude/` to `.gitignore`. (Step 12)
2. Get YJ's independent holdout before quoting its RMSE as final. (Step 8)
3. Replace the January deck with one that uses the full-year results. (Step 11)
4. Record the video. (Step 11)
5. Remove the root duplicates, the stale `.gitattributes` line, and the unused `_v2` store file. (Step 12)
