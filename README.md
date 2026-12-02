# NY-Yellowcab-Taxi-Insights

SMU MS DS 6306 Final Project — Predicting NYC Yellow Taxi Tips (Fall 2026)

## Overview

Analysis of NYC Yellow Taxi credit-card trips (Jan–Mar 2024 sample) focused on tip prediction and behavioral insights.

**Year selected:** 2024  
**Sample:** ~199k credit-card trips  
**Official model (non-airport trips, tips capped at $25):**  
`lm(tip_amount ~ poly(log_distance, 2) + duration_min + hour_f + PUBorough + passenger_count)`  
**Held-out performance:** RMSE 1.974 | MAE 1.172 (targets met)

## Locked Insights

1. Airport trips → higher absolute tips, lower tip rates.  
2. Longer trips → higher absolute tips, lower tip rates.

## Files

- [`DS_6306_Final_TAXI_Project.md`](DS_6306_Final_TAXI_Project.md) — Assignment brief  
- [`Insights_and_Diagnostics.md`](Insights_and_Diagnostics.md) — Key insights, model, and residual diagnostics  

## Data

Source dataset: [NY-Yellow-Cab-Taxi on Hugging Face](https://huggingface.co/datasets/oddzilla/NY-Yellow-Cab-Taxi)  
(Monthly parquet files, 2009–2026; schema varies by era.)

## Next Steps

- Formal write-up of insights  
- Residual diagnostics (complete)  
- RShiny app + natural language component  
