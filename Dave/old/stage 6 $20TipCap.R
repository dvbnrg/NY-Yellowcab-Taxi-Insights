# DS 6306 - Linear model with $20 tip cap

library(dplyr)
library(arrow)

# ---- 1. Load & prepare ----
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
    is_airport = factor(PULocationID %in% c(132, 138), levels = c(FALSE, TRUE)),
    log_distance = log(pmax(trip_distance, 0.1)),
    hour_f = factor(hour),
    PUBorough = factor(if_else(is.na(PUBorough) | PUBorough == "", "Unknown", as.character(PUBorough)))
  ) %>%
  select(
    tip_amount, log_distance, is_airport, hour_f,
    passenger_count, duration_min, PUBorough
  ) %>%
  na.omit()

# ---- 2. Train/test split & factor alignment ----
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

# Cap training target at $20; keep both capped and raw test targets for comparison
cap_val <- 20
train_w <- train %>% mutate(tip_amount = pmin(tip_amount, cap_val))
test_w  <- test  %>% mutate(tip_amount = pmin(tip_amount, cap_val))

cat("Train rows:", nrow(train_w), "  Test rows:", nrow(test_w), "\n")

# ---- 3. Fit & evaluate ----
m <- lm(
  tip_amount ~ poly(log_distance, 2, raw = TRUE) + duration_min + is_airport +
    hour_f + PUBorough + passenger_count,
  data = train_w
)

preds <- predict(m, newdata = test_w)

calc_metrics <- function(actual, predicted) {
  valid <- !is.na(actual) & !is.na(predicted)
  err <- actual[valid] - predicted[valid]
  c(
    rmse = sqrt(mean(err^2)),
    mae  = mean(abs(err))
  )
}

m_capped <- calc_metrics(test_w$tip_amount, preds)
m_raw    <- calc_metrics(test$tip_amount, preds)

cat(sprintf("\n$20 cap model (evaluated on $20-capped test y)\n  RMSE: %.3f\n  MAE:  %.3f\n",
            m_capped["rmse"], m_capped["mae"]))
cat(sprintf("\n$20 cap model (evaluated on uncapped raw test y)\n  RMSE: %.3f\n  MAE:  %.3f\n",
            m_raw["rmse"], m_raw["mae"]))
cat("Train R2:", round(summary(m)$r.squared, 4), "\n")
cat("Target: RMSE <= 2.000   MAE <= 1.500\n")

# ---- 4. Residual check ----
cat("\nResidual summary (train_w):\n")
print(summary(residuals(m)))