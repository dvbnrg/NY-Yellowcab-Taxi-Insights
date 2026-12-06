# NYC Yellow Taxi 2024: Combined Insights

Merges the findings from Part 1 (EDA and modeling), Part 2 (RAG chat knowledge base) and YJ (EDA and regression). Where the sources disagree, the rendered Part 1 report (`Part 1 EDA and Modeling/taxi-tips.html`) is treated as the primary source, because it is the only full-year run with rendered output. The January deck and the older `Insights_and_Diagnostics.md` are kept only as history.

## 1. Headline insights

1. **Airport trips pay much more in dollars, but a smaller share of the fare.**
   - Non-airport: mean tip $3.69, mean tip rate 26.3%
   - Airport (JFK/LGA): mean tip $11.48, mean tip rate 21.2%
   - Source: Part 1, section 4.1 (n = 183,564 non-airport; 16,440 airport).
2. **Longer trips tip more dollars and a smaller share.**
   - 0–1 mi: mean tip $2.29, tip rate 35.5%
   - 20+ mi: mean tip $15.08, tip rate 17.9%
   - Source: Part 1, section 4.2.
3. **Tip rate falls as fare rises (YJ, broad weighted EDA).**
   - Mean tip $1.81 at the lowest fare band, $16.23 at the highest
   - Mean tip rate 19.9% down to 14.8% across the same bands
   - Reading: a flat percentage would misstate expected tips across fare levels.
4. **Late-night trips record more zero tips (YJ).**
   - Weekday late-night zero-tip share is 7.67%, against 3.19% at midday (about 2.4×).
   - Recorded zero does not rule out cash tips, which are not recorded at all.
5. **Time of day and borough move the average only modestly (Part 1).**
   - Hourly mean tip ranges from about $3.50 (2 a.m.) to $5.54 (5 a.m.). Midnight has an unusually high mean tip rate (0.660 against about 0.24 for other hours), so treat that hour with care.
   - Borough is a model input in the final model; Part 1 shows its effect in a plot only.

## 2. Prediction models

| Source | Scope | Model | Evaluation | RMSE | MAE | Targets met? |
|---|---|---|---|---|---|---|
| Part 1 (final) | Non-airport, all fares, tips capped at $25 in training | Quadratic log-distance, hour, borough, passengers, duration, pre-tip total | 20% held-out test split (steps also compared on test) | 1.949 | 1.155 | Yes (RMSE ≤ 2, MAE ≤ 1.5) |
| Part 1 (older draft) | Jan–Mar sample | Similar to final | Held-out (capped test) | 1.974 | 1.172 | Yes (historical only) |
| YJ | Pre-tip fare ≤ $20, about 61% of weighted trips | tip ~ pre-tip fare (OLS) | Validation split (36,539 trips) | 1.274 | 0.714 | Yes |
| Part 2 (January deck) | January 2024, all fares | tip ~ fare (OLS) | 15,481 test trips | 2.316 | 1.305 | RMSE fails (historical only) |

**Read these carefully**

- YJ's RMSE is on a narrower, lower-fare population. It is not a better model than Part 1's on the same trips.
- YJ's $20 cutoff was chosen during exploration, and its report states that no independent holdout has been used yet.
- Part 1's test split was used to compare model steps, so its 1.949 is slightly optimistic too.
- Neither number is a final out-of-sample result for the whole city.

**Coefficient for a simple view (YJ):** predicted tip = $0.29 + $0.161 × pre-tip fare. A $10 higher pre-tip fare means about $1.61 more predicted tip.

## 3. Reconciling conflicting numbers

| Item | Part 1 rendered report | Insights doc (older run) | README | Used here |
|---|---|---|---|---|
| Non-airport mean tip | $3.686 | $3.57 | $3.69 | $3.69 (Part 1) |
| Airport mean tip | $11.482 | $11.60 | $11.48 | $11.48 (Part 1) |
| Non-airport tip rate (mean of trip rates) | 0.263 | 0.255 | 26.3% | 26.3% (Part 1) |
| Airport tip rate | 0.212 | 0.216 | 21.2% | 21.2% (Part 1) |
| 0–1 mi mean tip | $2.292 | ≈ $2.26 | — | $2.29 (Part 1) |
| 20+ mi mean tip | $15.083 | ≈ $14.60 | — | $15.08 (Part 1) |

The older `Insights_and_Diagnostics.md` should be replaced, not edited, because it comes from a different run.

**Definitions differ across sources.** YJ's "tip rate" is a weighted mean (17.9%). Part 1's "mean_rate" is an unweighted mean of trip rates (about 26% non-airport). Compare numbers only within one source, or check the definition first.

## 4. Data and scope comparison

| | Part 1 | YJ | Part 2 |
|---|---|---|---|
| Period | Full 2024 | Full 2024 | January 2024 |
| Filter | Card, 1–120 min | Card, standard rate (RatecodeID = 1), required fields | Card, positive fare and distance, duration ≤ 180 min |
| Sample | 200,004 trips, equal per month | 300,000 trips, 25k per month, sampling-weighted | 100,000 sampled, 77,401 cleaned |
| Split | Random 80/20 | 180k train / 60k validation, test not opened | Random 80/20 |

## 5. Open items

1. Rebuild the Part 2 knowledge base from this file, with the Part 1 numbers, not the January deck.
2. Pick one canonical YJ script (`.R` or `.Rmd`); they are the same analysis in two formats.
3. Get YJ's independent holdout before quoting its RMSE as a final result.
4. Put the 12 monthly Parquet files, or the EDA cache, in the repo or document where they come from, so YJ can run.
5. Make the root `Insights_and_Diagnostics.md` and Part 2 copy the same file, or remove the root copy.

## Sources

- `Part 1 EDA and Modeling/taxi-tips.html` (rendered tables in sections 4.1–4.3 and the models)
- `Part 1 EDA and Modeling/taxi-tips.rmd` and `README.md` (method and targets)
- `Part 2 RAG and Chat/Insights_and_Diagnostics.md` (older run, superseded)
- `Part 2 RAG and Chat/DS6306_NYC_Taxi_Final_Presentation.pptx` (January 2024 only)
- `YJ/DS6306_Final_Project_Final.pptx` (slides 2–5, 8–9)
- `YJ/DS6306_Final_Simple_Regression.R` and `YJ/DS6306_Final_Project_Regression.Rmd` (model and targets)
