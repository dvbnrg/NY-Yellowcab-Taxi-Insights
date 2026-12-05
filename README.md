# NY-Yellowcab-Taxi-Insights

SMU MS DS 6306 Final Project — Predicting NYC Yellow Taxi Tips (Fall 2026)

## Final Deliverable

**[`taxi-tips.rmd`](taxi-tips.rmd)** is the final analysis. It holds the data prep, insights, models, diagnostics, and session info in one document. Knit it to get the report, [`taxi-tips.html`](taxi-tips.html).

Run from the project root:

```bash
Rscript -e 'rmarkdown::render("taxi-tips.rmd")'
```

Packages: `arrow`, `dplyr`, `lubridate`, `ggplot2`, `knitr`, `lmtest`, `sandwich`, `car`.

## Overview

- **Question:** can we predict how much a rider tips, and what drives tipping in NYC Yellow Taxis?
- **Data:** 2024 Yellow Taxi trips, credit card only (cash tips are not recorded)
- **Sample:** about 200,000 trips, an equal number per month across all 12 months
- **Split:** 80/20 train/test, seed 42
- **Targets:** RMSE ≤ 2 and MAE ≤ 1.5

## Final Model

Non-airport pickups only. Training tips capped at $25. Predictions below zero set to zero.

```r
tip_amount ~ poly(log_distance, 2, raw = TRUE) + hour_f + PUBorough +
             passenger_count + duration_min + pre_tip
```

`pre_tip` is the bill before tip (fare, surcharges, tolls). The rmd's leakage check confirms it is not a back door to the tip amount.

**Held-out performance (raw test tips):** RMSE 1.949 | MAE 1.155. Targets met.

Across ten other 80/20 splits, RMSE ranges from 1.92 to 2.01. The RMSE target holds on average but is tight.

## Key Insights

1. **Airport trips** bring higher absolute tips but lower tip rates.
2. **Longer trips** bring higher tip dollars but lower tip rates.

## What the rmd Covers

- **Data:** sample build, filters, feature engineering, leakage check
- **Insights:** airport vs. non-airport, distance (dollars vs. rate), hour and borough
- **Models:** six-step progression from baseline to final, stepwise (AIC) check, stability across splits
- **Diagnostics:** residuals, Q-Q plot, Cook's distance, Shapiro-Wilk, Breusch-Pagan, Ramsey RESET, robust (HC3) standard errors, VIF

## Data

Source: [NY-Yellow-Cab-Taxi on Hugging Face](https://huggingface.co/datasets/oddzilla/NY-Yellow-Cab-Taxi) (monthly parquet files from NYC TLC).

The rmd downloads the 2024 monthly files into `taxi_data/` on first run, then reuses the cached sample.

## Files

- [`taxi-tips.rmd`](taxi-tips.rmd) — **final deliverable**
- [`taxi-tips.html`](taxi-tips.html) — rendered report
- [`DS_6306_Final_TAXI_Project.md`](DS_6306_Final_TAXI_Project.md) — assignment brief
- [`taxi-tips.r`](taxi-tips.r) — consolidated script version of the analysis (the rmd is the reference)
- `Insights_and_Diagnostics.md` — earlier write-up, superseded by the rmd (it reports the older model, RMSE 1.974)
- `stage 1` to `stage 9` `.R` files and `old/` — earlier working scripts, kept for history

## Remaining Work

- RShiny dashboard with a natural-language feature (RAG or fine-tuned), plus two or more evaluation metrics for it. `stage 9 rshiny.R` exists but is not part of the rmd.
- Presentation deck
- 8-minute video, both members present (about 3 to 3.5 minutes each)
