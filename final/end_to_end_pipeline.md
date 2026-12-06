# End-to-End Pipeline: NYC Yellow Taxi Tips (2024)

One ordered path from raw data to the chat app and presentation. Each step names the workstream that does it (Part 1, YJ or Part 2), the script or report that runs it, its output, and its status. Part 1 is the reference for data and modeling; YJ is an alternative, narrower model; Part 2 consumes the written results.

Status key: **Done** = runs and is reported; **Partial** = runs but a dependency or result is missing; **Open** = not done.

## Step 0: Environment and inputs

| | |
|---|---|
| Source | All |
| Needs | R with `arrow`, `dplyr`, `lubridate`, `ggplot2`, `knitr`, `rmarkdown`, `lmtest`, `sandwich`, `car` (Part 1); `ragnar`, `ellmer`, `shiny`, `shinychat`, `bslib`, `DBI`, `duckdb` (Part 2); `openxlsx` (YJ) |
| Secrets | `GEMINI_API_KEY` in `~/.Renviron` (Part 2 only) |
| Status | Done (documented in README) |

## Step 1: Acquire raw data

| | |
|---|---|
| Part 1 | Downloads 2024 monthly Parquet files from Hugging Face on first run (`taxi-tips.rmd`, `stage 1 eda.R`) |
| YJ | Expects `yellow_tripdata_2024-01…12.parquet` and `taxi_zone_lookup.csv` in its working folder; does not download |
| Repo | `taxi_data/` holds only January–March Parquet files and the older `sample_2024_credit.*` |
| Output | 12 monthly files |
| Status | **Partial**: YJ cannot run until its 12 files are present |

## Step 2: Clean and filter

| Filter | Part 1 | YJ | Part 2 (January deck) |
|---|---|---|---|
| Pickup year and month match file | — | Yes | — |
| Credit card (`payment_type = 1`) | Yes | Yes | Yes |
| Standard metered rate (`RatecodeID = 1`) | — | Yes | — |
| Required fields complete | — | Yes | — |
| Duration | 1–120 min | — | ≤ 180 min |
| Fare > 0, distance > 0 | — | — | Yes |

Output: a cleaned trip table. YJ writes an audit of removed records per step.
Status: **Done** for Part 1 and Part 2; **Done** for YJ (run-time audit is in its script).

## Step 3: Sample

| | Part 1 | YJ | Part 2 |
|---|---|---|---|
| Size | 200,000 | 300,000 (25k per month) | 100,000 |
| Method | Equal per month, seed 42 | Stratified by month, sampling-weighted | Random |
| Output | `sample_2024_v2_m01-12.parquet` (not in repo) | `train.rds`, `valid.rds`, `sealed_test.rds`, `eda_audit.rds` (not in repo) | — |
| Status | **Partial**: the 12-month sample must be rebuilt | **Partial**: cache not in repo | — |

## Step 4: Features

| Feature | Part 1 | YJ |
|---|---|---|
| Distance | `log_distance`, quadratic | Not used |
| Airport flag | Yes (JFK, LaGuardia) | Descriptive only |
| Hour and day | Yes | Descriptive; not a model input |
| Borough | Yes (`PUBorough`) | Not used |
| Duration | Yes | Not used |
| Pre-tip total | Yes (fare + surcharges + tolls) | Yes; the only model predictor |
| Leakage check | Pre-tip total never below fare: 0 of 200,004 trips violate | Pre-tip fare reconstructed and verified against components |

Status: **Done** for both. YJ's fare reconstruction is checked in code.

## Step 5: Exploratory insights

| Insight | Source | Output |
|---|---|---|
| Airport vs non-airport | Part 1 §4.1; YJ slide 4 | Table and boxplot |
| Distance: dollars vs rate | Part 1 §4.2 | Bar + line chart |
| Fare-level tip rate | YJ slide 3 | Weighted table |
| Late-night zero tips | YJ slide 4 | Weighted rates |
| Hour and borough | Part 1 §4.3 | Table and line plot |

Status: **Done**. The reconciled figures are in `combined/combined_insights.md`.

## Step 6: Baseline and model progression (Part 1)

| Model | Test RMSE | Test MAE |
|---|---|---|
| 1. Baseline | 2.739 | 1.554 |
| 2. + hour factor, borough | 2.662 | 1.501 |
| 3. + quadratic distance | 2.539 | 1.451 |
| 4. Non-airport only | 2.174 | 1.257 |
| 5. + fare | 1.995 | 1.179 |
| 6. + pre-tip total (final) | 1.949 | 1.155 |

Source: Part 1 §4 ("Models"). Status: **Done**. Note that each step was compared on the test split.

## Step 7: Variable selection and stability (Part 1)

- Stepwise AIC on training trips only, using the same split and $25 cap. Passenger count was excluded on purpose.
- Stability over 10 random 80/20 splits. Status: **Done**.

## Step 8: Final model and diagnostics

- **Part 1 final:** non-airport, tips capped at $25 in training, `poly(log_distance, 2) + hour_f + PUBorough + passenger_count + duration_min + pre_tip`.
  - Diagnostics: residuals, normality, Cook's distance (refit without flagged trips, scored on the same test trips), Breusch-Pagan, RESET, HC3 robust errors, VIF. Status: **Done**.
- **YJ final:** `tip_amount ~ pre_tip_amount`, scope pre-tip fare ≤ $20.
  - Validation: RMSE 1.274, MAE 0.714; repeated five-fold cross-validation on training data; Cook's distance sensitivity; outputs in `output_DS6306_Final_Simple_Regression/`.
  - Final test: **Open**. The report says no independent holdout has been supplied.

## Step 9: Final numbers and claims

| | Part 1 | YJ |
|---|---|---|
| Headline | RMSE 1.949, MAE 1.155 (non-airport, all fares) | RMSE 1.274, MAE 0.714 (fares ≤ $20, validation) |
| Caveat | Steps compared on test split | Scope chosen during exploration; no independent holdout |

Do not compare these two headline numbers directly. Status: **Done**, with caveats stated.

## Step 10: Knowledge base for the chat app (Part 2)

1. Source files: `Insights_and_Diagnostics.md` and `DS6306_NYC_Taxi_Final_Presentation.pptx`.
2. `rebuild_and_verify_store.R` chunks them by heading or slide, calls `gemini-embedding-001`, and writes `nyc_taxi_insights.ragnar.duckdb`.
3. `app.R` serves hybrid search (vector + BM25), top four chunks per question, answered by Gemini.

Status: **Partial**. The sources are out of date: the deck is January-only and the Markdown is an older run. Rebuild from `combined/combined_insights.md` plus the Part 1 final numbers.

## Step 11: Presentation and report

| Artifact | Status |
|---|---|
| `taxi-tips.rmd` / `taxi-tips.html` (Part 1 report) | Done |
| `DS6306_NYC_Taxi_Final_Presentation.pptx` (Part 2) | Open: January 2024, older numbers |
| `DS6306_Final_Project_Final.pptx` (YJ) | Done, with the caveats above |
| Video (8 min) | Not in repo |

## Step 12: Repository hygiene

- Duplicate root `Insights_and_Diagnostics.md` and `project.Rproj`. Keep one copy.
- `old/` is left as is by decision.
- Untracked `.claude/settings.json` and `combined/` need a commit and push; see the hook message. Status: **Open**, waiting on permission.

## Open items, in order

1. Confirm the 12-month YJ input and Part 1 sample are available, or document where they come from. (Step 1, 3)
2. Get YJ's independent holdout before quoting its RMSE as final. (Step 8)
3. Rebuild the Part 2 knowledge base from current sources. (Step 10)
4. Replace the January deck with an updated presentation. (Step 11)
5. Choose one canonical YJ script (`.R` or `.Rmd`). (Step 8)
6. Commit and push `combined/` and `.claude/`. (Step 12)
