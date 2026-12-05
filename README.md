# NY-Yellowcab-Taxi-Insights

SMU MS DS 6306 Final Project: Predicting NYC Yellow Taxi Tips (Fall 2026)

**Question:** can we predict how much a rider tips, and what drives tipping in NYC Yellow Taxis?

## Status

| Part | Folder | Status |
|------|--------|--------|
| 1. EDA and modeling | `Part 1 EDA and Modeling/` | Done. Final report is `taxi-tips.rmd` (rendered as `taxi-tips.html`). |
| 2. RAG chat | `Part 2 RAG and Chat/` | Chat app runs. Needs a dashboard, RAG evaluation metrics, and a knowledge base refresh (see [Known gaps](#known-gaps)). |
| Presentation | `Part 2 RAG and Chat/DS6306_NYC_Taxi_Final_Presentation.pptx` | Outdated. Covers January 2024 only, with older numbers. |
| Video | not in repo | 8 minutes, both members present (about 3 to 3.5 minutes each). |

The assignment brief is [`DS_6306_Final_TAXI_Project.md`](DS_6306_Final_TAXI_Project.md).

## Repository Layout

```
Part 1 EDA and Modeling/   EDA, models, final report (taxi-tips.rmd)
Part 2 RAG and Chat/       Shiny + Gemini chat over the project write-up and deck
taxi_data/                 Raw monthly files kept at the root (not read by the Part 1 report)
old/                       Earlier scripts and report draft, kept for history
Insights_and_Diagnostics.md  Older write-up (same file as in Part 2; superseded)
```

## Part 1: EDA and Modeling

### Run

From the `Part 1 EDA and Modeling/` folder:

```bash
cd "Part 1 EDA and Modeling"
Rscript -e 'rmarkdown::render("taxi-tips.rmd")'
```

- First run downloads the 12 monthly 2024 files from Hugging Face (about 50 MB each) into `Part 1 EDA and Modeling/taxi_data/`, then builds a cached sample. Later runs reuse the sample.
- knitr runs from the folder that holds the `.rmd`, so run the command from that folder, not from the project root.
- Packages: `arrow`, `dplyr`, `lubridate`, `ggplot2`, `knitr`, `rmarkdown`, `lmtest`, `sandwich`, `car`.

### Setup

- Data: 2024 Yellow Taxi trips, credit card only (cash tips are not recorded). Source: [NY-Yellow-Cab-Taxi on Hugging Face](https://huggingface.co/datasets/oddzilla/NY-Yellow-Cab-Taxi), from NYC TLC monthly parquet files.
- Sample: about 200,000 trips, an equal number per month (not weighted by monthly volume), seed 42.
- Split: 80/20 train/test.
- Targets: RMSE ≤ 2 and MAE ≤ 1.5.

### Final Model

Non-airport pickups only. Training tips capped at $25. Predictions below zero set to zero.

```r
tip_amount ~ poly(log_distance, 2, raw = TRUE) + hour_f + PUBorough +
             passenger_count + duration_min + pre_tip
```

`pre_tip` is the bill before tip (fare, surcharges, tolls). The report's leakage check confirms it does not reveal the tip.

**Held-out result (raw test tips): RMSE 1.949, MAE 1.155. Both targets met.**

Across ten other 80/20 splits, RMSE ranges from 1.92 to 2.01. The RMSE target holds on average but with little margin.

### Model Progression (raw test tips)

| Model | RMSE | MAE |
|-------|------|-----|
| 1. Baseline | 2.739 | 1.554 |
| 2. + hour factor, borough | 2.662 | 1.501 |
| 3. + quadratic distance | 2.539 | 1.451 |
| 4. Non-airport only | 2.174 | 1.257 |
| 5. + fare | 1.995 | 1.179 |
| 6. + pre-tip total (final) | 1.949 | 1.155 |

### Key Insights

1. **Airport trips** carry higher tips but lower tip rates. Mean tip $11.48 (airport) vs. $3.69 (non-airport). Mean tip rate (tip ÷ fare) 21.2% vs. 26.3%.
2. **Longer trips** carry higher tips but lower tip rates. Mean tip rises from $2.29 (0 to 1 mile) to $15.08 (20+ miles). Mean tip rate falls from 35.5% to 17.9%.

### What the Report Covers

- **Data:** sample build, filters, feature engineering, leakage check
- **Insights:** airport vs. non-airport, distance (dollars vs. rate), hour and borough
- **Models:** six-step progression, stepwise (AIC) check, stability across splits
- **Diagnostics:** residuals, Q-Q plot, Cook's distance, Shapiro-Wilk, Breusch-Pagan, Ramsey RESET, robust (HC3) standard errors, VIF

### Other Files in Part 1

- `taxi-tips.r`: consolidated script version of the report (the `.rmd` is the reference).
- `stage 1` to `stage 9` `.R` files: earlier working scripts. `stage 9 rshiny.R` is an early chat-UI draft that Part 2's `app.R` replaces.

## Part 2: RAG Chat

A Shiny chat app (`shinychat` + `ellmer`) that answers questions about the study. It retrieves from a local DuckDB store with hybrid search (vector + BM25) and answers with Gemini.

- **Chat model:** Google Gemini via `ellmer::chat_google_gemini()`
- **Embeddings:** `gemini-embedding-001` via `ragnar`
- **Knowledge base:** `Insights_and_Diagnostics.md` and `DS6306_NYC_Taxi_Final_Presentation.pptx`, chunked by heading or slide, top 4 retrieved per question

### Setup

1. Add your key to `~/.Renviron`:
   ```
   GEMINI_API_KEY=your-key-here
   ```
   `GOOGLE_API_KEY` is accepted as a fallback.
2. Install packages: `shiny`, `bslib`, `shinychat`, `ellmer`, `ragnar`, `DBI`, `duckdb`, `S7`, `dplyr`, `stringr`, `tibble`.

### Run

From the `Part 2 RAG and Chat/` folder. The app opens files by relative path, so the working folder matters.

```bash
cd "Part 2 RAG and Chat"
Rscript rebuild_and_verify_store.R
Rscript -e 'shiny::runApp("app.R")'
```

Rebuild the store after any change to the knowledge-base files. The build calls the Gemini embedding API.

### Scripts

| File | Purpose |
|------|---------|
| `app.R` | The Shiny chat app |
| `rebuild_and_verify_store.R` | **Canonical build.** Rebuilds `nyc_taxi_insights.ragnar.duckdb` and runs a retrieval check |
| `build_knowledge_store.R` | Earlier build variant. Same output; prefer `rebuild_and_verify_store.R` |
| `check_filter_step.R`, `debug_chunks_and_store.R`, `debug_ragnar_store.R` | Chunking and store diagnostics. Not needed to run the app |

## Known Gaps

- **Stale numbers in the knowledge base.** `Insights_and_Diagnostics.md` describes the earlier model (RMSE 1.974, MAE 1.172, R² 0.465). The app's system prompt repeats these numbers. The final model is RMSE 1.949 and MAE 1.155.
- **Presentation deck is January 2024 only.** It uses a 77,401-trip sample and a fare-only model (test RMSE about $2.32, MAE about $1.31). It conflicts with the full-year report and is indexed in the RAG store.
- **No RAG evaluation metrics.** The brief requires two or more. No evaluation code exists yet.
- **No dashboard yet.** `app.R` is chat only. It has no plots, filters, or controls. The brief requires an interactive dashboard.
- **Root `taxi_data/` is incomplete.** The March 2024 file is a Git LFS pointer, not the data. The Part 1 report does not read this folder.

## Remaining Work

1. Refresh the knowledge base and deck to the final full-year model. Rebuild the store.
2. Add RAG evaluation with at least two metrics, such as retrieval hit rate and answer groundedness.
3. Add dashboard views (airport and distance plots, model summary) and controls to the Shiny app.
4. Record the 8-minute video.
5. Optional cleanup: remove the duplicate root `Insights_and_Diagnostics.md` and the unused root `taxi_data/` files.

## Data

- Source: NYC TLC trip records, via [NY-Yellow-Cab-Taxi on Hugging Face](https://huggingface.co/datasets/oddzilla/NY-Yellow-Cab-Taxi).
- Zone lookup: NYC TLC taxi zone table, downloaded by the Part 1 report.
- The Part 1 report downloads its data on first run. Part 2 needs no raw data, only the knowledge-base files.
