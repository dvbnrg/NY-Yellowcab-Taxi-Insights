# NYC Yellow Taxi tips, 2024: Bronson's findings

From Bronson's archived run (old ideas/Bronson/, exported 2026-12-11): all 12 months of 2024, credit card trips only (cash tips are not recorded). Bronson's zero-tip model: trained on January-September, tested on every November-December card trip. The next pipeline knit replaces this file with its own refit.

## Bronson zero-tip model

- Question: does a credit card trip record a tip of $0? Logistic regression, not tip dollars.
- Inputs: trip distance, fare, passenger count, duration, airport trip (EWR, JFK or LaGuardia at pickup or dropoff), hour, weekday and month as sine and cosine.
- Split by month: trained on all 21,714,145 January-September trips; threshold chosen on October (0.1); tested on all 5,359,780 November-December trips.
- Test: ROC AUC 0.625, PR AUC 0.146 (2.5 times the 5.7% share of $0 tips), precision 26.4%, recall 17.8%, calibration error 0.95 percentage points.
- Accuracy 92.4% is below the 94.3% of always predicting a tip, because $0 tips are rare.
- Airport trips have 0.23 times the odds of a $0 tip of other trips.
- By pickup hour, the odds of a $0 tip peak around 06:00 and are lowest 12 hours later (2.11 times the odds at the peak vs the low).
- These are his original full-data numbers (with month terms). The pipeline refit drops the month terms and uses a training sample, so its numbers will differ slightly.
- A recorded $0 may still hide a cash tip. Odds ratios are associations, not causes.
