# NY-Yellowcab-Taxi-Insights

SMU MS DS 6306 Final Project: Predicting NYC Yellow Taxi Tips (2024)

By Dave Banerjee, Yongjoon Cho, Bronson Pada

**Question:** can we predict how much a rider tips, and what drives tipping in NYC Yellow Taxis?

The assignment brief is [`DS_6306_Final_TAXI_Project.md`](DS_6306_Final_TAXI_Project.md).

**Recording:** [project video on Google Drive](https://drive.google.com/file/d/1Xn3xPaOc2_rKDbDFOywKwU_AXFzV3EvX/view?usp=drive_link)

## Status

| Piece | Location | Status |
|-------|----------|--------|
| End-to-end pipeline (data, models, knowledge base) | [`taxi-pipeline.rmd`](taxi-pipeline.rmd) | Done. One self-contained file. Last run output is in `pipeline_output/`. |
| App: chat (RAG + Gemini) and dashboard | `build_store.r`, `chat_app.r`, `rag_config.r` | Runs. Chat on the home page; Insights, Tip estimator, Models, Evaluation and Sources pages beside it. Reads all three insight files (Dave, Yongjoon, Bronson). |
| Dave's report (EDA and modeling) | `old ideas/Dave/Part 1 EDA and Modeling/taxi-tips.rmd` | Done. Its headline figures differ slightly from the pipeline (see [Results](#results)). |
| Yongjoon's analysis (alternative model) | `old ideas/YJ/` | Done, but no independent holdout yet. |
| Bronson zero-tip model (logistic regression) | `old ideas/Bronson/`; refit in the pipeline (`run_bronson`) | Done in his archive. Pipeline refit not yet run on real data; `taxi_insights_bronson.md` holds his archived numbers until then. |
| RAG evaluation | `eval_rag.r`; results on the app's Evaluation page | Done in code: 14 test questions, retrieval hit rate and MRR, answer accuracy, groundedness, out-of-scope refusals, latency. Not yet run against Gemini; run it once to fill the page. |
| Presentation | [`DS6306_Final_Presentation_With_Bronson_Logistic_Model.pdf`](DS6306_Final_Presentation_With_Bronson_Logistic_Model.pdf) | Done. Covers Dave, Yongjoon and Bronson. The editable `.pptx` is in `old ideas/Bronson/`. |
| Video | [Google Drive](https://drive.google.com/file/d/1Xn3xPaOc2_rKDbDFOywKwU_AXFzV3EvX/view?usp=drive_link) | Done. |

## Repository Layout

```
taxi-pipeline.rmd               Download, clean, sample, model, write insight files (the reference)
build_store.r                   Insight files -> retrieval store (calls Gemini embeddings)
chat_app.r                      Shiny app: chat over the store (calls Gemini) + dashboard pages
rag_config.r                    The chat's prompt and retrieval settings, shared by the app and the evaluation
eval_rag.r                      Scores the chat's RAG on test questions -> pipeline_output/rag_eval.csv
pipeline_output/                Last run: log, insight files (taxi_insights_dave/_yongjoon/_bronson.md), retrieval store, RAG evaluation
DS6306_Final_Presentation_With_Bronson_Logistic_Model.pdf   Final deck: all three analyses
DS_6306_Final_TAXI_Project.md   Assignment brief
old ideas/
  Dave/Part 1 EDA and Modeling/ Earlier EDA and model report (taxi-tips.rmd / .html)
  Dave/Part 2 RAG and Chat/     Earlier chat app, store builders, and January-only deck
  Dave/old/                     Early working scripts (stage 0 to 9)
  YJ/                           Yongjoon's EDA and regression scripts, deck, and original Shiny dashboard
  Bronson/                      Bronson's zero-tip logistic regression: script, archived results, decks
```

## Results

Figures are from the last full pipeline run (all 12 months of 2024, credit card trips only, since cash tips are not recorded).

**Airport vs. non-airport**
- Non-airport: mean tip $3.67, mean tip rate 25.1%.
- Airport (JFK, LaGuardia): mean tip $11.59, mean tip rate 21.3%.
- Airport trips tip more dollars but a smaller share of the fare.

**Distance**
- Mean tip rises from $2.30 (0 to 1 mile) to $14.81 (20+ miles).
- Tip rate falls from 30.6% to 17.5% over the same range.

**Dave's model** (non-airport trips, tips capped at $25 in training)
- Held-out test: RMSE 1.962, MAE 1.141. Targets (RMSE ≤ 2, MAE ≤ 1.5) met.
- Ten random 80/20 splits: RMSE 1.906 to 1.984.
- Dave's report's earlier run gave RMSE 1.949, MAE 1.155. The pipeline samples in DuckDB, so it draws a different sample.

**Yongjoon's model** (pre-tip fare of $20 or less, about 61% of weighted trips)
- Validation: RMSE 1.102, MAE 0.711. Repeated 5-fold CV RMSE 1.263.
- No independent holdout has been used yet.

**Bronson model** (does a card trip record a $0 tip? trained Jan-Sep, tested on Nov-Dec)
- His archived full-data run: test ROC AUC 0.625, PR AUC 0.146 (2.5 times the 5.7% share of $0 tips), precision 26%, recall 18% at threshold 0.10.
- Accuracy 92.4% is below the 94.3% of always predicting a tip, because $0 tips are rare. AUC and precision are the useful measures.
- Airport trips (EWR, JFK or LaGuardia, pickup or dropoff) have 0.23 times the odds of a $0 tip.
- By pickup hour, the odds of a $0 tip peak around 06:00 and are lowest 12 hours later (2.11 times higher at the peak).
- The pipeline refits it on a 200,000-trip Jan-Sep sample without the month terms and scores every Oct-Dec trip in DuckDB (`run_bronson: true`, engine `duckdb`). Its numbers will be close to, not equal to, his.
- A recorded $0 may still hide a cash tip, and odds ratios are associations, not causes.

**Do not compare Dave's and Yongjoon's RMSE.** They cover different trips and different splits. Bronson's model is a classifier and has no RMSE.

## Running the Pipeline

From the repository root:

```bash
Rscript -e 'rmarkdown::render("taxi-pipeline.rmd")'
```

- Downloads the 12 monthly 2024 Parquet files from Hugging Face (about 700 MB) into a scratch folder, then deletes that folder when the run ends. It needs about 1 GB free while running.
- Writes the knitted HTML next to the `.rmd`, and a run log plus one insight file per analysis to `pipeline_output/`: `taxi_insights_dave.md` (always), `taxi_insights_yongjoon.md` (`run_yj`) and `taxi_insights_bronson.md` (`run_bronson`). A skipped analysis's file is deleted so the store never picks up stale numbers.
- Needs no API keys. Packages: `DBI`, `duckdb` (default engine), `dplyr`, `lubridate`, `ggplot2`, `knitr`, `rmarkdown`, `lmtest`, `sandwich`, `car`, `vctrs`. Set `engine: "arrow"` to use `arrow` instead.
- For a quick check, set `test_months: 1` or `sample_scale: 0.5` in the YAML params.
- **Low-memory machines (about 1 GB):** knit with `Rscript` as above rather than in RStudio, and set `sample_scale: 0.5`. The models use memory-lean fits that give the same estimates as `lm()`, `step()` and `glm()`, and each step frees its data once done. `pipeline_output/pipeline_log.txt` records R memory at each step; if a run stops, its last lines show where.

## Running the App

The app has six pages:

| Page | What it shows |
|------|---------------|
| Chat (home) | Ask questions about the findings. Answers come only from the retrieval store. |
| Insights | Airport, distance, fare-level and time-of-day charts, plus headline numbers. |
| Tip estimator | Enter a pre-tip fare (up to $20) and get Yongjoon's predicted tip, tip rate and total. |
| Models | Dave's and Yongjoon's accuracy against the course targets, their scope, and a Bronson zero-tip card (AUC, PR AUC) when his file is present. |
| Evaluation | RAG scores from the last `eval_rag.r` run: six metrics, how each is measured, and every test question with its answer. |
| Sources | The insight files every number comes from, with a download button. |

Every number on the pages is read from the insight files in `pipeline_output/`. The Models page shows a Bronson card when his file is present. Nothing is typed into the app, so a new pipeline run updates the pages automatically.

1. Add your key to `~/.Renviron`:
   ```
   GEMINI_API_KEY=your-key-here
   ```
   `GOOGLE_API_KEY` is accepted as a fallback.
2. Install packages: `shiny`, `bslib`, `shinychat` (a recent version, for the extra pages), `ellmer`, `ragnar`, `ggplot2`, `DBI`, `duckdb`, `S7`, `dplyr`, `stringr`, `tibble`.
3. Build the store, score it, and start the app, from the repository root:

```bash
Rscript build_store.r
Rscript eval_rag.r                       # optional: fills the Evaluation page
Rscript -e 'shiny::runApp("chat_app.r")'
```

- `build_store.r` reads all three insight files (Dave's is required, Yongjoon's and Bronson's are used when present) into one store, tags each chunk with its analysis, embeds them with `gemini-embedding-001`, and runs a retrieval check (4 questions, plus one per optional file). It skips the build if the store already matches the exact set of files.
- Rebuild the store after any new pipeline run. The pages update at once, but the chat answers only from the store, so it lags until you rebuild. The app logs a warning at start-up when the two don't match.
- `eval_rag.r` asks the chat 14 test questions (fewer if an insight file is missing) with the same prompt, store and retrieval tool as the app, and writes `pipeline_output/rag_eval.csv`. The expected answers are read from the insight files at run time, so the test never goes stale. A run takes a few minutes and about 30 Gemini calls; it pauses between questions to stay under rate limits. Re-run it after each `build_store.r`; the Evaluation page warns when its results come from an older store.

| Metric | How it is measured |
|--------|--------------------|
| Retrieval hit rate @4 | Share of in-scope questions where a chunk holding the expected fact is among the chunks the chat's retrieval returns. |
| MRR @4 | Mean of 1 / rank of the first chunk holding the expected fact, in vector-similarity order (0 if not in the top 4). |
| Answer accuracy | Share of in-scope answers that state the expected figure (or, for the model-comparison question, decline to compare). |
| Groundedness | Share of answers where every number quoted also appears in the insight files or the question. Catches invented or computed figures. |
| Out-of-scope refusals | Share of questions the files cannot answer (2019 tips, Uber) where the chat says so instead of guessing. |
| Median latency | Middle time from question to full answer, retrieval included. |

- Answer accuracy and refusals use text matching, not a model judge, so they are cheap and repeatable but can miss an answer that is right in unusual wording. Check the answers on the Evaluation page.
- The app stops with a clear message if the insight files are missing a section it needs, for example after a run with `run_yj: false`.

Optional settings (environment variables):

| Variable | Default | Used by |
|----------|---------|---------|
| `TAXI_KB_DIR` | `pipeline_output` | `build_store.r`, `chat_app.r`, `eval_rag.r` (folder holding the insight files) |
| `TAXI_KB_STORE` | `pipeline_output/taxi_insights.ragnar.duckdb` | `build_store.r`, `chat_app.r`, `eval_rag.r` |
| `TAXI_EVAL_PAUSE` | `4` | `eval_rag.r` (seconds between questions) |

## Remaining Work

1. Run `eval_rag.r` against Gemini and commit `pipeline_output/rag_eval.csv`, so the Evaluation page has results.
2. Get Yongjoon's independent holdout before quoting its RMSE as final.
3. Knit the pipeline on real data with Bronson's workstream on, so `taxi_insights_bronson.md` holds the refit instead of his archived numbers.

## Known Issues

- **Store is out of date.** The committed `taxi_insights.ragnar.duckdb` was built from the old single knowledge-base file, so the app warns at start-up and the chat may miss Yongjoon's and Bronson's files. Run `Rscript build_store.r` once to rebuild it from the three insight files.
- **Older docs point to old paths.** `old ideas/Dave/Part 2 RAG and Chat/Insights_and_Diagnostics.md` refers to a single knowledge-base file. Its status claims predate the current run.
- **Unused store file.** `pipeline_output/nyc_taxi_insights_v2.ragnar.duckdb` (12 KB) is not read by any script. It looks like a leftover.
- **Stale root file.** `.gitattributes` still names a `taxi_data/` Git LFS file that was removed in the last reorganization.
- **Old decks in `old ideas/`.** They cover January 2024 or earlier numbers. Use the final PDF in the repository root.
- **Untracked local config.** `.claude/` is not committed.

## Data

- Source: NYC TLC trip records, via [NY-Yellow-Cab-Taxi on Hugging Face](https://huggingface.co/datasets/oddzilla/NY-Yellow-Cab-Taxi).
- Zone lookup: NYC TLC taxi zone table, downloaded by the pipeline.
- Raw data is not stored in the repo. The pipeline downloads it on each run.
