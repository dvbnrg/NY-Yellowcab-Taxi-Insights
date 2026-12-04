# DS 6306 - Diagnostics for final non-airport model (fast diagnostics)

library(dplyr)
library(arrow)
library(car)       # for VIF
library(ggplot2)

# ---- 1. Load & prepare (same filters as final model) ----
cat("=== 1. Load & prepare ===\n")
data_dir <- "taxi_data"
parquet_path <- file.path(data_dir, "sample_2024_credit.parquet")
rds_path     <- file.path(data_dir, "sample_2024_credit.rds")

sample_taxi <- if (file.exists(parquet_path)) {
  read_parquet(parquet_path)
} else if (file.exists(rds_path)) {
  readRDS(rds_path)
} else {
  stop("No sample file found in ", data_dir, ". Run the data prep script first.")
}

sample_taxi <- sample_taxi %>%
  mutate(
    is_airport = PULocationID %in% c(132, 138),
    log_distance = log(pmax(trip_distance, 0.1)),
    hour_f = factor(hour),
    PUBorough = factor(if_else(is.na(PUBorough) | PUBorough == "", "Unknown", as.character(PUBorough)))
  ) %>%
  filter(!is_airport) %>%
  select(tip_amount, log_distance, hour_f, passenger_count, duration_min, PUBorough) %>%
  na.omit() %>%
  mutate(tip_amount = pmin(tip_amount, 25))   # $25 cap

# ---- 2. Train/test split & factor alignment ----
cat("=== 2. Split data ===\n")
set.seed(42)
train_idx <- sample(seq_len(nrow(sample_taxi)), size = floor(0.8 * nrow(sample_taxi)))
train <- sample_taxi[train_idx, , drop = FALSE]
test  <- sample_taxi[-train_idx, , drop = FALSE]

factor_cols <- names(Filter(is.factor, train))
for (col in factor_cols) {
  lvls <- levels(train[[col]])
  test[[col]] <- factor(as.character(test[[col]]), levels = lvls)
}
test <- na.omit(test)

# ---- 3. Fit final model & test metrics ----
cat("=== 3. Fit model & evaluate ===\n")
m <- lm(
  tip_amount ~ poly(log_distance, 2, raw = TRUE) + duration_min +
    hour_f + PUBorough + passenger_count,
  data = train
)

preds <- predict(m, newdata = test)
valid <- !is.na(test$tip_amount) & !is.na(preds)
err   <- test$tip_amount[valid] - preds[valid]
rmse  <- sqrt(mean(err^2))
mae   <- mean(abs(err))

cat(sprintf("Final non-airport model ($25 cap)  RMSE: %.3f   MAE: %.3f\n\n", rmse, mae))

# ---- 4. Residual diagnostics (subsampled for fast rendering) ----
cat("=== 4. Residual diagnostics ===\n")
print(summary(residuals(m)))

set.seed(42)
diag_full <- data.frame(
  fitted = fitted(m),
  resid  = residuals(m)
)
diag_plot <- if (nrow(diag_full) > 25000L) {
  dplyr::slice_sample(diag_full, n = 25000L)
} else {
  diag_full
}

p_resid <- ggplot(diag_plot, aes(x = fitted, y = resid)) +
  geom_point(alpha = 0.15, size = 0.6, color = "gray35") +
  geom_hline(yintercept = 0, color = "firebrick", linewidth = 0.8) +
  geom_smooth(method = "gam", formula = y ~ s(x, bs = "cs"), se = FALSE,
              color = "steelblue", linewidth = 0.9) +
  labs(
    title = "Residuals vs. Fitted (25k Diagnostic Sample)",
    x = "Fitted Tip Amount ($)",
    y = "Residuals ($)"
  ) +
  theme_minimal()
print(p_resid)

p_qq <- ggplot(diag_plot, aes(sample = resid)) +
  geom_qq(alpha = 0.25, size = 0.7) +
  geom_qq_line(color = "firebrick", linewidth = 0.8) +
  labs(
    title = "Normal Q-Q Plot of Residuals (25k Diagnostic Sample)",
    x = "Theoretical Quantiles",
    y = "Sample Quantiles"
  ) +
  theme_minimal()
print(p_qq)

# ---- 5. Multicollinearity ----
cat("\n=== 5. VIF (predictor level) ===\n")
print(vif(m, type = "predictor"))

# ---- 6. Model summary (for write-up) ----
cat("\n=== 6. Model summary ===\n")
print(summary(m))