# Insights on Tipping Behavior & Model Diagnostics

## Insights on Tipping Behavior

### Insight 1: Airport trips produce much higher absolute tips but lower tip rates

Credit-card trips to or from JFK and LGA airports show a substantially higher mean tip amount than non-airport trips:

- Non-airport mean tip: **$3.57**
- Airport (JFK/LGA) mean tip: **$11.60**

However, the tip *rate* (tip ÷ fare) is lower on airport trips:

- Airport tip rate: **0.216**
- Non-airport tip rate: **0.255**

Airport trips are typically longer, higher-fare journeys (many are flat-rate) and serve a different passenger mix—tourists and business travelers. Absolute tips rise with the larger fares, but the percentage of the fare that is tipped declines. This pattern is consistent with riders anchoring to a “reasonable” tip amount rather than applying a fixed percentage to the full fare.

**Supporting visualization:** Boxplot of tip amount by airport vs. non-airport status.

### Insight 2: Longer trips generate higher tip amounts but lower tip percentages

Mean tip amount rises steadily with trip distance:

- 0–1 mile: **≈ $2.26**
- 20+ miles: **≈ $14.60**

Over the same distance bins, the tip rate falls:

- 0–1 mile: **≈ 0.311**
- 20+ miles: **≈ 0.175**

Riders tip more dollars on longer trips, but a smaller share of the fare. This again points to a mental model in which the tip is a percentage of a “reasonable” amount rather than a constant percentage of the full fare.

**Supporting visualization:** Mean tip amount and tip rate by distance bin.

## Prediction Model

The final model is restricted to non-airport credit-card trips with tips capped at $25:

```r
lm(tip_amount ~ poly(log_distance, 2) + duration_min + 
     hour_f + PUBorough + passenger_count)
```

**Performance (held-out evaluation):**
- RMSE: **1.974**
- MAE: **1.172**

Both course targets (RMSE ≤ 2 and MAE ≤ 1.5) are met.

**In-sample fit:**
- Multiple R-squared: 0.465
- Adjusted R-squared: 0.465
- Residual standard error: 1.961

Key predictors are the quadratic term on log distance, trip duration, hour of day, pickup borough, and passenger count. All retain strong statistical significance.

## Model Assumptions and Diagnostics

### Multicollinearity
Variance inflation factors are low across all terms (adjusted GVIF^(1/(2*Df)) ≤ 1.79). Duration and the quadratic log-distance component show the expected mild association but remain well below any threshold of concern. Multicollinearity is not an issue.

### Residual Analysis
- Mean residual = 0
- Median residual ≈ +0.17
- Residual range: −16.5 to +27.1

The wide range is produced by a small number of large residual tips; the central mass of residuals lies between approximately −0.6 and +0.7.

**Residuals versus fitted values**  
The cloud is centered on zero with no remaining systematic curvature after inclusion of the quadratic log-distance term. Spread increases modestly with fitted value, which is expected for tip data (larger fares exhibit greater absolute tip variance).

**Normal Q-Q plot**  
The tails are heavier than a normal distribution, consistent with the observed residual range. With approximately 147,500 observations, the central-limit theorem protects coefficient estimates and prediction intervals. The residual standard error (1.961) is nearly identical to the out-of-sample RMSE (1.974), confirming consistency between in-sample and held-out performance.

### Summary
The model satisfies the practical requirements for linear regression in this setting. It meets the stated prediction targets, shows no multicollinearity, and exhibits residuals that are well-behaved for a large observational dataset of tipping behavior. Roughly half the variance in tip amount remains unexplained; this residual variation reflects the idiosyncratic component of tipping that is not captured by distance, duration, time of day, borough, or passenger count.
