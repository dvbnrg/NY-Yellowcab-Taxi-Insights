# NYC Yellow Taxi 2024: Combined Insights

Merges the findings from Part 1 (EDA and modeling), YJ (EDA and regression), and the Part 2 chat knowledge base. The primary source is the last full pipeline run (`final/taxi-pipeline.rmd`, 2026-12-06, all 12 months of 2024, credit card trips only). Where the pipeline does not reproduce a figure, the Part 1 report's run is cited and labeled. The January 2024 deck and the older `Insights_and_Diagnostics.md` are history only.

## 1. Headline insights

1. **Airport trips pay much more in dollars, but a smaller share of the fare.**
   - Non-airport: mean tip $3.67, mean tip rate 25.1% (183,686 trips)
   - Airport (JFK/LGA): mean tip $11.59, mean tip rate 21.3% (16,318 trips)
   - Source: pipeline run, Step 5.
2. **Longer trips tip more dollars and a smaller share.**
   - 0 to 1 mi: mean tip $2.30, tip rate 30.6%
   - 20+ mi: mean tip $14.81, tip rate 17.5%
   - Tip rate falls at each band: 30.6%, 25.4%, 22.0%, 20.7%, 19.2%, 17.5% (1-2, 2-5, 5-10, 10-20 mi in between).
   - Source: pipeline run, Step 5.
3. **Tip rate falls as fare rises (YJ, weighted).**
   - Pre-tip fare ≤ $10: mean tip $1.82, tip rate 34.5%
   - Pre-tip fare > $75: mean tip $14.12, tip rate 18.8%
   - Not strictly monotone: the $50 to $75 band rises to 22.7% from 20.7% at $30 to $50.
   - Reading: a flat percentage would misstate expected tips across fare levels.
   - Source: pipeline run, Step 5 (YJ).
4. **Late-night trips record more zero tips (YJ).**
   - Weekday late night (0 to 5 a.m.): zero-tip share 7.0%, against 3.2% at weekday midday (about 2.2×).
   - Weekend late night: 8.4%.
   - Recorded zero does not rule out cash tips, which are not recorded at all.
   - Source: pipeline run, Step 5 (YJ).
5. **Time of day and borough move the average only modestly (Part 1 report run).**
   - Hourly mean tip ranges from about $3.50 (2 a.m.) to $5.54 (5 a.m.). Midnight has an unusually high mean tip rate (0.660, against about 0.24 for other hours), so treat that hour with care.
   - Borough is a model input in the final model; the report shows its effect in a plot only.
   - Not reproduced in the pipeline output. Source: Part 1 report run.

## 2. Prediction models

| Source | Scope | Model | Evaluation | RMSE | MAE | Targets met? |
|---|---|---|---|---|---|---|
| Part 1 (pipeline, final) | Non-airport, all fares, tips capped at $25 in training | Quadratic log-distance, hour, borough, passengers, duration, pre-tip total | 20% held-out test split (steps also compared on test) | 1.962 | 1.141 | Yes (RMSE ≤ 2, MAE ≤ 1.5) |
| Part 1 (report run) | Same | Same | Same | 1.949 | 1.155 | Yes |
| YJ (pipeline) | Pre-tip fare ≤ $20, about 61% of weighted trips | tip ~ pre-tip fare (OLS) | Validation split (60,000 trips) | 1.102 | 0.711 | Yes |
| YJ (own script, earlier run) | Same | Same | Validation split (36,539 trips) | 1.274 | 0.714 | Yes |
| Part 2 (January deck) | January 2024, all fares | tip ~ fare (OLS) | 15,481 test trips | 2.316 | 1.305 | RMSE fails (history only) |

**Read these carefully**

- YJ's RMSE is on a narrower, lower-fare population. It is not a better model than Part 1's on the same trips.
- YJ's $20 cutoff was chosen during exploration, and no independent holdout has been used yet.
- Part 1's test split was used to compare model steps, so its test figure is slightly optimistic too.
- Neither number is a final out-of-sample result for the whole city.

**Coefficient for a simple view (YJ, pipeline run):** predicted tip = $0.31 + $0.159 × pre-tip fare. A $10 higher pre-tip fare means about $1.59 more predicted tip.

## 3. Reconciling conflicting numbers

| Item | Pipeline run (used) | Part 1 report run | Older insights doc |
|---|---|---|---|
| Non-airport mean tip | $3.67 | $3.686 | $3.57 |
| Airport mean tip | $11.59 | $11.482 | $11.60 |
| Non-airport tip rate | 25.1% | 26.3% | 25.5% |
| Airport tip rate | 21.3% | 21.2% | 21.6% |
| 0 to 1 mi mean tip | $2.30 | $2.292 | ≈ $2.26 |
| 20+ mi mean tip | $14.81 | $15.083 | ≈ $14.60 |

The differences come from different samples and draws. The pipeline samples in DuckDB, and the Part 1 report samples in R.

**Definitions differ across sources.** YJ's "tip rate" is a weighted mean. Part 1's and the pipeline's "mean rate" is an unweighted mean of trip rates. Compare numbers only within one source, or check the definition first.

## 4. Data and scope comparison

| | Part 1 (pipeline) | YJ (pipeline) |
|---|---|---|
| Period | Full 2024 | Full 2024 |
| Filter | Card, tip < $50, distance 0 to 50 mi, duration 1 to 120 min, 1 to 6 passengers | Card, standard rate (RatecodeID = 1), required fields, fare and total > 0, speed ≤ 100 mph, exact duplicates removed |
| Sample | 200,004 trips, equal per month (16,667 each) | 300,000 trips, 25,000 per month, weighted back to monthly volume |
| Split | Random 80/20 | 240,000 used: 180,000 train and 60,000 validation. The sealed test partition was not kept |

The January deck used a separate 77,401-trip January sample. It is history only.

## 5. Open items

1. Get YJ's independent holdout before quoting its RMSE as a final result.
2. Replace the January deck with one that uses the full-year results.
3. Pick one canonical YJ script (`.R` or `.Rmd`); they are the same analysis in two formats.
4. Commit `.claude/settings.json`, or ignore it. Remove the root duplicate `Insights_and_Diagnostics.md`.
5. Confirm the hour and borough figures (item 5 above) by re-running them in the pipeline, since only the Part 1 report run has them.

## Sources

- `final/taxi-pipeline.rmd` and `final/pipeline_output/` (pipeline run, 2026-12-06): Steps 5, 6 and 8 for Part 1 and YJ, and the knowledge-base file `taxi_insights_kb.md`.
- `old ideas/Dave/Part 1 EDA and Modeling/taxi-tips.html` and `taxi-tips.rmd` (Part 1 report run; hour and borough figures; progression table).
- `old ideas/YJ/DS6306_Final_Project_Final.pptx`, `DS6306_Final_Simple_Regression.R` and `DS6306_Final_Project_Regression.Rmd` (earlier YJ run).
- `old ideas/Dave/Part 2 RAG and Chat/DS6306_NYC_Taxi_Final_Presentation.pptx` (January 2024 only).
